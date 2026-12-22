// Edge Function webhook-asaas (PR-09a — desligada por padrão, não implantada).
//
// Recebe avisos (webhooks) do Asaas, valida `asaas-access-token` em tempo constante e registra
// os campos mínimos em `privado.pagamento_aviso_recebido` sem duplicar por `(provedor, id)`.
//
// Regras:
// 1. Fail-closed: sem `ASAAS_WEBHOOK_TOKEN` configurado no ambiente, recusa com 503 sem gravar.
// 2. Autenticação: exige header `asaas-access-token` válido em tempo constante (401 se ausente/inválido),
//    sem nunca registrar ou devolver o token esperado.
// 3. Apenas registra: não altera cobrança, posição nem turno e não confia na ordem de chegada.
// 4. Privacidade: descarta CPF, nome, e-mail, telefone, descrição e demais dados pessoais.
// 5. Idempotência: repetição do mesmo evento retorna 200 sem segunda linha. Falha ao gravar retorna 500.
// 6. Webhook de autorização de estorno (PIX_REFUND) é outro endpoint e fica fora deste escopo.
//
// Formato oficial de referência (não testado no sandbox do Asaas — URL pública proibida):
// - https://docs.asaas.com/docs/sobre-os-webhooks
// - https://docs.asaas.com/docs/receba-eventos-do-asaas-no-seu-endpoint-de-webhook

import postgres from "npm:postgres@3.4.4";
import { igualEmTempoConstante } from "../_compartilhado/auth.ts";

export interface AvisoAsaasNormalizado {
  provedor: "asaas";
  provedorEventoId: string;
  tipoEvento: string;
  recursoId: string | null;
  referenciaExterna: string | null;
  statusRecurso: string | null;
  valorCentavos: number | null;
  eventoCriadoEm: string | null;
}

export interface DependenciasWebhookAsaas {
  env?: (chave: string) => string | undefined;
  /** Grava o aviso de forma idempotente; retorna `true` se novo, `false` se duplicado. */
  registrarAviso?: (aviso: AvisoAsaasNormalizado) => Promise<boolean>;
}

const TAMANHO_MAXIMO_CORPO_BYTES = 64 * 1024;
const EVENTOS_FORA_DE_ESCOPO = new Set(["PIX_REFUND", "TRANSFER_VALIDATION"]);

function respostaJson(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });
}

function textoNaoVazio(valor: unknown, tamanhoMaximo = 160): string | null {
  if (typeof valor !== "string") return null;
  const limpo = valor.trim();
  if (limpo.length === 0 || limpo.length > tamanhoMaximo) return null;
  return limpo;
}

/**
 * Converte valor monetário decimal do payload Asaas (ex.: `143.00`, `142.01` ou `"143.00"`)
 * para centavos inteiros sem erro de ponto flutuante. Rejeita negativos, NaN ou > 2 casas decimais.
 */
export function converterValorParaCentavos(valor: unknown): number | null {
  if (valor === undefined || valor === null) return null;
  const texto = typeof valor === "number"
    ? (Number.isFinite(valor) ? valor.toFixed(2) : null)
    : typeof valor === "string"
    ? valor.trim()
    : null;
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
 * Extrai somente os campos operacionais necessários do payload JSON do Asaas.
 * Ignora explicitamente `customer`, `description`, nome, CPF, endereço e demais campos pessoais.
 */
export function extrairAvisoAsaas(
  payload: unknown,
): { ok: true; aviso: AvisoAsaasNormalizado } | { ok: false; motivo: string } {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return { ok: false, motivo: "payload_invalido" };
  }
  const raiz = payload as Record<string, unknown>;
  const provedorEventoId = textoNaoVazio(raiz.id, 128);
  const tipoEvento = textoNaoVazio(raiz.event, 80);
  if (!provedorEventoId || !tipoEvento) {
    return { ok: false, motivo: "campos_obrigatorios_ausentes" };
  }
  if (EVENTOS_FORA_DE_ESCOPO.has(tipoEvento)) {
    return { ok: false, motivo: "evento_fora_de_escopo" };
  }

  const payment = raiz.payment && typeof raiz.payment === "object" && !Array.isArray(raiz.payment)
    ? (raiz.payment as Record<string, unknown>)
    : null;

  const valorCentavos = payment && payment.value !== undefined && payment.value !== null
    ? converterValorParaCentavos(payment.value)
    : null;
  if (payment && payment.value !== undefined && payment.value !== null && valorCentavos === null) {
    return { ok: false, motivo: "valor_invalido" };
  }

  return {
    ok: true,
    aviso: {
      provedor: "asaas",
      provedorEventoId,
      tipoEvento,
      recursoId: payment ? textoNaoVazio(payment.id, 128) : null,
      referenciaExterna: payment ? textoNaoVazio(payment.externalReference, 128) : null,
      statusRecurso: payment ? textoNaoVazio(payment.status, 64) : null,
      valorCentavos,
      eventoCriadoEm: normalizarDataEvento(raiz.dateCreated),
    },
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
        ${aviso.eventoCriadoEm}::timestamptz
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

  let textoBruto: string;
  try {
    const bytes = new Uint8Array(await req.arrayBuffer());
    if (bytes.byteLength === 0 || bytes.byteLength > TAMANHO_MAXIMO_CORPO_BYTES) {
      return respostaJson(400, { code: "payload_invalido", message: "payload_invalido" });
    }
    textoBruto = new TextDecoder().decode(bytes);
  } catch {
    return respostaJson(400, { code: "payload_invalido", message: "payload_invalido" });
  }

  let json: unknown;
  try {
    json = JSON.parse(textoBruto);
  } catch {
    return respostaJson(400, { code: "payload_invalido", message: "payload_invalido" });
  }

  const extraido = extrairAvisoAsaas(json);
  if (!extraido.ok) {
    return respostaJson(400, { code: extraido.motivo, message: extraido.motivo });
  }

  const registrar = deps.registrarAviso ?? (async (aviso: AvisoAsaasNormalizado) => {
    const dbUrl = lerEnv("SUPABASE_DB_URL")?.trim() ?? "";
    if (!dbUrl) throw new Error("SUPABASE_DB_URL ausente");
    return await registrarAvisoNoBanco(aviso, dbUrl);
  });

  try {
    const inserido = await registrar(extraido.aviso);
    return respostaJson(200, { ok: true, duplicado: !inserido });
  } catch {
    // Falha ao gravar: retorna 500 para o Asaas reenviar o aviso, sem vazar dados internos/pessoais.
    return respostaJson(500, { code: "erro_interno", message: "erro_interno" });
  }
}

if (import.meta.main) {
  Deno.serve((req: Request) => handler(req));
}
