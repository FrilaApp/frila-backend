// Edge Function webhook-asaas (PR-09a — desligada por padrão, não implantada).
//
// Recebe avisos (webhooks) do Asaas, valida `asaas-access-token` em tempo constante e registra
// os campos mínimos em `privado.pagamento_aviso_recebido` sem duplicar por `(provedor, id)`.
//
// Regras:
// 1. Fail-closed: sem `ASAAS_WEBHOOK_TOKEN` configurado no ambiente, recusa com 503 sem gravar.
// 2. Autenticação: exige header `asaas-access-token` válido em tempo constante (401 se ausente/inválido),
//    sem nunca registrar ou devolver o token esperado.
// 3. Regra central do Asaas (https://docs.asaas.com/docs/sobre-os-webhooks): o Asaas aceita
//    estritamente HTTP 200 e pausa a fila após 15 falhas consecutivas. Portanto, aviso com token
//    válido NUNCA recebe 400: se não puder ser usado diretamente, é gravado com `motivo_revisao`
//    (lista fechada) e responde 200. Sem `id`, a chave é `sem_id:<sha256_do_corpo>` (nunca grava o corpo).
// 4. Apenas registra: não altera cobrança, posição nem turno e não confia na ordem de chegada.
// 5. Privacidade: descarta corpo bruto, CPF, nome, e-mail, telefone, descrição e demais dados pessoais.
// 6. Idempotência: repetição do mesmo evento retorna 200 sem segunda linha. Falha ao gravar retorna 500.
// 7. Webhook de autorização de estorno (PIX_REFUND) é outro endpoint e fica fora deste escopo.
//
// Formato oficial de referência (não testado no sandbox do Asaas — URL pública proibida):
// - https://docs.asaas.com/docs/sobre-os-webhooks
// - https://docs.asaas.com/docs/receba-eventos-do-asaas-no-seu-endpoint-de-webhook

import postgres from "npm:postgres@3.4.4";
import { igualEmTempoConstante } from "../_compartilhado/auth.ts";

export type MotivoRevisaoAviso =
  | "valor_invalido"
  | "cobranca_sem_id"
  | "evento_fora_de_escopo"
  | "evento_desconhecido"
  | "campo_obrigatorio_ausente"
  | "corpo_ilegivel"
  | "corpo_grande_demais";

export interface AvisoAsaasNormalizado {
  provedor: "asaas";
  provedorEventoId: string;
  tipoEvento: string;
  recursoId: string | null;
  referenciaExterna: string | null;
  statusRecurso: string | null;
  valorCentavos: number | null;
  eventoCriadoEm: string | null;
  motivoRevisao: MotivoRevisaoAviso | null;
}

export interface DependenciasWebhookAsaas {
  env?: (chave: string) => string | undefined;
  /** Grava o aviso de forma idempotente; retorna `true` se novo, `false` se duplicado. */
  registrarAviso?: (aviso: AvisoAsaasNormalizado) => Promise<boolean>;
}

const TAMANHO_MAXIMO_CORPO_BYTES = 64 * 1024;
const EVENTOS_FORA_DE_ESCOPO = new Set(["PIX_REFUND", "TRANSFER_VALIDATION"]);
const EVENTOS_COBRANCA_CONHECIDOS = new Set([
  "PAYMENT_CREATED",
  "PAYMENT_AWAITING_RISK_ANALYSIS",
  "PAYMENT_APPROVED_BY_RISK_ANALYSIS",
  "PAYMENT_REPROVED_BY_RISK_ANALYSIS",
  "PAYMENT_AUTHORIZED",
  "PAYMENT_UPDATED",
  "PAYMENT_CONFIRMED",
  "PAYMENT_RECEIVED",
  "PAYMENT_CREDIT_CARD_CAPTURE_REFUSED",
  "PAYMENT_ANTICIPATED",
  "PAYMENT_OVERDUE",
  "PAYMENT_DELETED",
  "PAYMENT_RESTORED",
  "PAYMENT_REFUNDED",
  "PAYMENT_PARTIALLY_REFUNDED",
  "PAYMENT_REFUND_IN_PROGRESS",
  "PAYMENT_REFUND_DENIED",
  "PAYMENT_RECEIVED_IN_CASH_UNDONE",
  "PAYMENT_CHARGEBACK_REQUESTED",
  "PAYMENT_CHARGEBACK_DISPUTE",
  "PAYMENT_AWAITING_CHARGEBACK_REVERSAL",
  "PAYMENT_DUNNING_RECEIVED",
  "PAYMENT_DUNNING_REQUESTED",
  "PAYMENT_BANK_SLIP_VIEWED",
  "PAYMENT_CHECKOUT_VIEWED",
  "PAYMENT_SPLIT_CANCELLED",
  "PAYMENT_SPLIT_DIVERGENCE_BLOCK",
  "PAYMENT_SPLIT_DIVERGENCE_BLOCK_FINISHED",
  "PAYMENT_SPLIT_DONE",
]);

function respostaJson(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

const ID_OPACO_RE = /^[A-Za-z0-9_-]{1,64}$/;

function textoNaoVazio(valor: unknown, tamanhoMaximo = 160): string | null {
  if (typeof valor !== "string") return null;
  // PostgreSQL rejeita U+0000 (0x00) em colunas text com SQLSTATE 22021.
  if (valor.includes("\0")) return null;
  const limpo = valor.trim();
  if (limpo.length === 0 || limpo.length > tamanhoMaximo) return null;
  return limpo;
}

/** Referência externa deve ser um identificador opaco (sem espaços, @ ou pontuação livre). */
function referenciaOpaca(valor: unknown): string | null {
  const limpo = textoNaoVazio(valor, 64);
  return limpo && ID_OPACO_RE.test(limpo) ? limpo : null;
}

/**
 * Lê o corpo em stream respeitando `limiteBytes` antes de bufferizar ou calcular o hash.
 * Se ultrapassar o limite, cancela imediatamente o stream e devolve apenas os primeiros
 * `limiteBytes` bytes (memória e CPU limitadas a `limiteBytes`).
 */
export async function lerCorpoLimitado(
  req: Request,
  limiteBytes: number,
): Promise<{ bytes: Uint8Array<ArrayBuffer>; excedeu: boolean }> {
  if (!req.body) {
    return { bytes: new Uint8Array(new ArrayBuffer(0)), excedeu: false };
  }
  const reader = req.body.getReader();
  const buffer = new Uint8Array(new ArrayBuffer(limiteBytes));
  let total = 0;
  let excedeu = false;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (!value || value.byteLength === 0) continue;
      const restante = limiteBytes - total;
      if (value.byteLength > restante) {
        if (restante > 0) {
          buffer.set(value.subarray(0, restante), total);
          total += restante;
        }
        excedeu = true;
        await reader.cancel().catch(() => {});
        break;
      }
      buffer.set(value, total);
      total += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
  return { bytes: buffer.slice(0, total), excedeu };
}

export async function chaveSemIdDoCorpo(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const hashBuffer = await crypto.subtle.digest("SHA-256", bytes);
  const hex = Array.from(new Uint8Array(hashBuffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  return `sem_id:${hex}`;
}

/**
 * Converte valor monetário decimal do payload Asaas (ex.: `143`, `142.01`, `"143.00"`)
 * para centavos inteiros sem arredondar (sem `toFixed`). Rejeita negativos, NaN, notação
 * científica ou mais de 2 casas decimais (ex.: `143.005` e `"143.005"` retornam `null`).
 */
export function converterValorParaCentavos(valor: unknown): number | null {
  if (valor === undefined || valor === null) return null;
  let texto: string | null = null;
  if (typeof valor === "number") {
    if (!Number.isFinite(valor) || valor < 0) return null;
    texto = String(valor);
  } else if (typeof valor === "string") {
    texto = valor.trim();
  }
  if (!texto) return null;
  const match = /^(\d+)(?:\.(\d{1,2}))?$/.exec(texto);
  if (!match) return null;
  const reais = Number(match[1]);
  const centavos = Number((match[2] ?? "").padEnd(2, "0"));
  const total = reais * 100 + centavos;
  return Number.isSafeInteger(total) ? total : null;
}

/** Converte `dateCreated` do Asaas (`YYYY-MM-DD HH:mm:ss` ou ISO 8601) em ISO UTC ou `null`. */
export function normalizarDataEvento(valor: unknown): string | null {
  const texto = textoNaoVazio(valor, 64);
  if (!texto) return null;
  const candidato = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(texto)
    ? texto.replace(" ", "T") + "-03:00"
    : texto;
  const ms = Date.parse(candidato);
  if (Number.isNaN(ms)) return null;
  return new Date(ms).toISOString();
}

/**
 * Normaliza o payload JSON de um aviso autêntico do Asaas em `AvisoAsaasNormalizado`.
 * Nunca descarta aviso autêntico com 400: qualquer anomalia gera `motivoRevisao`.
 * Ignora explicitamente `customer`, `description`, nome, CPF, endereço e demais campos pessoais.
 */
export function extrairAvisoAsaas(
  payload: unknown,
  chaveFallbackSemId: string,
): AvisoAsaasNormalizado {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return {
      provedor: "asaas",
      provedorEventoId: chaveFallbackSemId,
      tipoEvento: "desconhecido",
      recursoId: null,
      referenciaExterna: null,
      statusRecurso: null,
      valorCentavos: null,
      eventoCriadoEm: null,
      motivoRevisao: "corpo_ilegivel",
    };
  }

  const raiz = payload as Record<string, unknown>;
  const idOriginal = textoNaoVazio(raiz.id, 128);
  const tipoOriginal = textoNaoVazio(raiz.event, 80);
  const provedorEventoId = idOriginal ?? chaveFallbackSemId;
  const tipoEvento = tipoOriginal ?? "desconhecido";
  const eventoCriadoEm = normalizarDataEvento(raiz.dateCreated);

  const payment = raiz.payment && typeof raiz.payment === "object" && !Array.isArray(raiz.payment)
    ? (raiz.payment as Record<string, unknown>)
    : null;
  const recursoId = payment ? textoNaoVazio(payment.id, 128) : null;
  const temRefExterna = payment !== null &&
    payment.externalReference !== undefined &&
    payment.externalReference !== null &&
    !(typeof payment.externalReference === "string" && payment.externalReference.trim() === "");
  const referenciaExterna = payment ? referenciaOpaca(payment.externalReference) : null;
  const refExternaInvalida = temRefExterna && referenciaExterna === null;
  const statusRecurso = payment ? textoNaoVazio(payment.status, 64) : null;

  const temValor = payment !== null && payment.value !== undefined && payment.value !== null;
  const valorCentavos = temValor ? converterValorParaCentavos(payment.value) : null;
  const valorInvalido = temValor && valorCentavos === null;

  let motivoRevisao: MotivoRevisaoAviso | null = null;
  if (!idOriginal || !tipoOriginal) {
    motivoRevisao = "campo_obrigatorio_ausente";
  } else if (EVENTOS_FORA_DE_ESCOPO.has(tipoOriginal)) {
    motivoRevisao = "evento_fora_de_escopo";
  } else if (!EVENTOS_COBRANCA_CONHECIDOS.has(tipoOriginal)) {
    motivoRevisao = "evento_desconhecido";
  } else if (!recursoId) {
    motivoRevisao = "cobranca_sem_id";
  } else if (valorInvalido) {
    motivoRevisao = "valor_invalido";
  } else if (refExternaInvalida) {
    // Rejeita sem gravar o texto inválido/PII e impede processamento normal do aviso.
    motivoRevisao = "campo_obrigatorio_ausente";
  }

  return {
    provedor: "asaas",
    provedorEventoId,
    tipoEvento,
    recursoId,
    referenciaExterna,
    statusRecurso,
    valorCentavos,
    eventoCriadoEm,
    motivoRevisao,
  };
}

async function registrarAvisoNoBanco(
  aviso: AvisoAsaasNormalizado,
  dbUrl: string,
): Promise<boolean> {
  const sql = postgres(dbUrl, { max: 1, idle_timeout: 5, connect_timeout: 5 });
  try {
    const linhas = await sql<{ inserido: boolean }[]>`
      select privado.registrar_aviso_pagamento(
        ${aviso.provedor}::text,
        ${aviso.provedorEventoId}::text,
        ${aviso.tipoEvento}::text,
        ${aviso.recursoId}::text,
        ${aviso.referenciaExterna}::text,
        ${aviso.statusRecurso}::text,
        ${aviso.valorCentavos}::bigint,
        ${aviso.eventoCriadoEm}::timestamptz,
        ${aviso.motivoRevisao}::text
      ) as inserido
    `;
    if (!linhas[0]) throw new Error("registrar_aviso_pagamento não devolveu resultado");
    return Boolean(linhas[0].inserido);
  } finally {
    await sql.end({ timeout: 2 }).catch(() => {});
  }
}

export async function handler(
  req: Request,
  deps: DependenciasWebhookAsaas = {},
): Promise<Response> {
  if (req.method !== "POST") {
    return respostaJson(405, { code: "metodo_nao_permitido", message: "metodo_nao_permitido" });
  }

  const lerEnv = deps.env ?? ((k: string) => Deno.env.get(k));
  const tokenEsperado = lerEnv("ASAAS_WEBHOOK_TOKEN")?.trim() ?? "";
  if (tokenEsperado.length === 0) {
    return respostaJson(503, { code: "recurso_desligado", message: "recurso_desligado" });
  }

  const tokenRecebido = req.headers.get("asaas-access-token");
  if (!tokenRecebido || !igualEmTempoConstante(tokenRecebido, tokenEsperado)) {
    return respostaJson(401, { code: "nao_autorizado", message: "nao_autorizado" });
  }

  let leitura: { bytes: Uint8Array<ArrayBuffer>; excedeu: boolean };
  try {
    leitura = await lerCorpoLimitado(req, TAMANHO_MAXIMO_CORPO_BYTES);
  } catch {
    // Falha ao ler o corpo (ex.: conexão interrompida no meio): responde 500 sem gravar,
    // para que o Asaas reenvie o aviso íntegro.
    return respostaJson(500, { code: "erro_leitura_corpo", message: "erro_leitura_corpo" });
  }
  const { bytes, excedeu } = leitura;
  if (excedeu) {
    // Fail-closed: não deduplica por prefixo truncado (dois eventos > 64 KiB distintos
    // com mesmo prefixo não podem virar `200 duplicado`). Não grava nem confirma 200.
    // Tradeoff documentado (docs.asaas.com/docs/sobre-os-webhooks): o Asaas só aceita
    // HTTP 200 e pausa a fila após 15 falhas consecutivas; portanto 413 gera retry até pausa.
    return respostaJson(413, { code: "corpo_grande_demais", message: "corpo_grande_demais" });
  }
  const chaveFallback = await chaveSemIdDoCorpo(bytes);

  let aviso: AvisoAsaasNormalizado;
  if (bytes.byteLength === 0) {
    aviso = {
      provedor: "asaas",
      provedorEventoId: chaveFallback,
      tipoEvento: "desconhecido",
      recursoId: null,
      referenciaExterna: null,
      statusRecurso: null,
      valorCentavos: null,
      eventoCriadoEm: null,
      motivoRevisao: "corpo_ilegivel",
    };
  } else {
    try {
      const textoBruto = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      const json: unknown = JSON.parse(textoBruto);
      aviso = extrairAvisoAsaas(json, chaveFallback);
    } catch {
      aviso = {
        provedor: "asaas",
        provedorEventoId: chaveFallback,
        tipoEvento: "desconhecido",
        recursoId: null,
        referenciaExterna: null,
        statusRecurso: null,
        valorCentavos: null,
        eventoCriadoEm: null,
        motivoRevisao: "corpo_ilegivel",
      };
    }
  }

  const registrar = deps.registrarAviso ?? (async (item: AvisoAsaasNormalizado) => {
    const dbUrl = lerEnv("SUPABASE_DB_URL")?.trim() ?? "";
    if (!dbUrl) throw new Error("SUPABASE_DB_URL ausente");
    return await registrarAvisoNoBanco(item, dbUrl);
  });

  try {
    const inserido = await registrar(aviso);
    return respostaJson(200, { ok: true, duplicado: !inserido });
  } catch {
    // Falha ao gravar: retorna 500 para o Asaas reenviar o aviso, sem vazar dados internos/pessoais.
    return respostaJson(500, { code: "erro_interno", message: "erro_interno" });
  }
}

if (import.meta.main) {
  Deno.serve((req: Request) => handler(req));
}
