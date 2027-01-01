// Edge Function processar-pedido-cobranca (PR-08a / PR-09d).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim", ASAAS_GERACAO_LIGADA="sim" e configuração válida,
// zero chamadas externas. Desligar ASAAS_GERACAO_LIGADA não para a leitura de avisos nem a conferência.
//
// Regras:
// 1. Intenção e parâmetros já estão gravados e confirmados no Postgres ANTES de qualquer HTTP.
// 2. Usa o cliente Asaas do #746 (`_compartilhado/asaas.ts`), sem copiar nem reescrever.
// 3. No máximo UM POST de criação por cobrança (`acao === "criar"`).
//    Resultado incerto (timeout, rede, 409, 429, 5xx, resposta ilegível) NUNCA reenvia POST:
//    só consulta por referência externa em +15 s, +45 s e +120 s; sem resposta -> `revisao_manual`.
// 4. Recusa definitiva (400/422, ou 401/403 com pausa global de envios):
//    ANTES de liberar a cobrança para `expirada`, consulta por referência externa para provar
//    que nada foi criado. Achou igual -> adota (`confirmado`); achou divergente/duplicada ->
//    `revisao_manual`; consulta falhou -> trata como `incerto` (+15/+45/+120 s -> `revisao_manual`).
// 5. Protegida por x-agendador-secret; nunca grava nem registra dados pessoais (RN15).

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import {
  type ClienteAsaas,
  type Cobranca,
  criarClienteAsaas,
  ErroAsaasDesligado,
} from "../_compartilhado/asaas.ts";

export const LIMITE_PADRAO_PEDIDOS = 10;
export const LIMITE_MAXIMO_PEDIDOS = 50;

export type AcaoPedido = "criar" | "consultar";
export type ResultadoConclusao =
  | "confirmado"
  | "incerto"
  | "nao_enviado"
  | "recusado"
  | "credencial_recusada"
  | "revisao_manual";

export interface PedidoReivindicado {
  pedido_id: string;
  cobranca_id: string;
  acao: AcaoPedido;
  referencia_externa: string;
  cliente_externo_id: string;
  carteira_destino_id: string;
  vencimento: string;
  valor_total_centavos: number;
  repasse_centavos: number;
  tentativas_consulta: number;
  conta_emissora_id?: string | null;
}

export interface DadosConclusao {
  contaEmissoraId?: string | null;
  provedorCobrancaId?: string | null;
  numeroFaturaProvedor?: string | null;
  http?: number | null;
  motivo?: string | null;
  pausarEnvios?: boolean;
}

export interface SqlClient {
  /** Reivindica NO MÁXIMO UM pedido por chamada, imediatamente antes de cada HTTP. */
  reivindicarProximoPedido: (contaEmissoraId?: string) => Promise<PedidoReivindicado | null>;
  concluirPedido: (
    pedidoId: string,
    resultado: ResultadoConclusao,
    dados?: DadosConclusao,
  ) => Promise<void>;
}

export interface Dependencias {
  agendadorSecret?: string;
  lerEnv?: (nome: string) => string | undefined;
  clienteAsaas?: ClienteAsaas;
  sqlClient?: SqlClient;
  dbUrl?: string;
  contaEmissoraId?: string;
  fetch?: typeof fetch;
}

const HTTP_RECUSA_CRIACAO = new Set([400, 422]);
const HTTP_CREDENCIAL = new Set([401, 403]);

export function cobrancaBateComPedido(c: Cobranca, p: PedidoReivindicado): boolean {
  if (c.removida) return false;
  if (c.billingType !== "PIX") return false;
  if (c.referencia !== p.referencia_externa) return false;
  if (c.clienteId !== p.cliente_externo_id) return false;
  if (c.valorCentavos !== p.valor_total_centavos) return false;
  if (c.venciaEm !== p.vencimento) return false;
  if (c.splits.length !== 1) return false;
  const split = c.splits[0];
  return split.carteiraId === p.carteira_destino_id && split.valorCentavos === p.repasse_centavos;
}

function sanitizarMotivo(codigos: string[], fallback: string): string {
  const primeiro = codigos[0];
  const bruto = primeiro && primeiro.trim() !== "" ? primeiro : fallback;
  return bruto.toLowerCase().replace(/[^a-z0-9_.:-]/g, "_").slice(0, 120) || fallback;
}

export function criarSqlClient(deps?: Dependencias): SqlClient {
  if (deps?.sqlClient) return deps.sqlClient;
  const ler = deps?.lerEnv ?? ((n: string) => Deno.env.get(n));
  const url = (deps?.dbUrl || ler("SUPABASE_DB_URL") || ler("DATABASE_URL"))?.trim();
  if (!url) {
    throw new Error("SUPABASE_DB_URL ou DATABASE_URL é obrigatório.");
  }

  const com = async <T>(fn: (sql: ReturnType<typeof postgres>) => Promise<T>): Promise<T> => {
    const sql = postgres(url, { max: 3, connect_timeout: 5 });
    try {
      return await fn(sql);
    } finally {
      await sql.end({ timeout: 2 });
    }
  };

  return {
    async reivindicarProximoPedido(contaEmissoraId?: string): Promise<PedidoReivindicado | null> {
      return await com(async (sql) => {
        const rows = await sql`
          select pedido_id, cobranca_id, acao, referencia_externa, cliente_externo_id,
                 carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos,
                 tentativas_consulta, conta_emissora_id
            from privado.reivindicar_pedidos_cobranca(1, ${contaEmissoraId ?? null})
        `;
        const r = rows[0];
        if (!r) return null;
        return {
          pedido_id: String(r.pedido_id),
          cobranca_id: String(r.cobranca_id),
          acao: r.acao === "consultar" ? "consultar" : "criar",
          referencia_externa: String(r.referencia_externa),
          cliente_externo_id: String(r.cliente_externo_id),
          carteira_destino_id: String(r.carteira_destino_id),
          vencimento: String(r.vencimento),
          valor_total_centavos: Number(r.valor_total_centavos),
          repasse_centavos: Number(r.repasse_centavos),
          tentativas_consulta: Number(r.tentativas_consulta),
          conta_emissora_id: r.conta_emissora_id ? String(r.conta_emissora_id) : null,
        };
      });
    },
    async concluirPedido(
      pedidoId: string,
      resultado: ResultadoConclusao,
      dados: DadosConclusao = {},
    ): Promise<void> {
      await com(async (sql) => {
        await sql`
          select privado.concluir_pedido_cobranca(
            ${pedidoId}::uuid,
            ${resultado},
            ${dados.contaEmissoraId ?? null},
            ${dados.provedorCobrancaId ?? null},
            ${dados.numeroFaturaProvedor ?? null},
            ${dados.http ?? null}::integer,
            ${dados.motivo ?? null},
            ${dados.pausarEnvios ?? false}::boolean
          )
        `;
      });
    },
  };
}

export interface ResultadoProcessamento {
  resultado: ResultadoConclusao;
  pausouEnvios: boolean;
}

class ErroPersistenciaPausa extends Error {
  constructor(causa: unknown) {
    super(causa instanceof Error ? causa.message : "falha_persistir_pausa");
    this.name = "ErroPersistenciaPausa";
  }
}

async function concluirComSeguranca(
  sqlClient: SqlClient,
  pedidoId: string,
  resultado: ResultadoConclusao,
  dados: DadosConclusao = {},
): Promise<void> {
  const exigePausa = resultado === "credencial_recusada" || dados.pausarEnvios === true;
  try {
    await sqlClient.concluirPedido(pedidoId, resultado, dados);
  } catch (e) {
    if (exigePausa) throw new ErroPersistenciaPausa(e);
    throw e;
  }
}

export async function processarUmPedido(
  pedido: PedidoReivindicado,
  asaas: ClienteAsaas,
  sqlClient: SqlClient,
  contaEmissoraId: string,
): Promise<ResultadoProcessamento> {
  // D1: sem GET/POST quando conta_emissora_id local for NULL ou divergir do provisionado.
  if (!pedido.conta_emissora_id || pedido.conta_emissora_id !== contaEmissoraId) {
    await sqlClient.concluirPedido(pedido.pedido_id, "revisao_manual", {
      motivo: "emissora_divergente",
    });
    return { resultado: "revisao_manual", pausouEnvios: false };
  }

  if (pedido.acao === "consultar") {
    const leitura = await asaas.consultarPorReferencia(pedido.referencia_externa);
    if (leitura.tipo === "ok") {
      if (leitura.valor.length === 0) {
        await sqlClient.concluirPedido(pedido.pedido_id, "incerto", {
          http: 200,
          motivo: "nao_encontrada_consulta",
        });
        return { resultado: "incerto", pausouEnvios: false };
      }
      if (leitura.valor.length > 1) {
        await sqlClient.concluirPedido(pedido.pedido_id, "revisao_manual", {
          http: 200,
          motivo: "duplicada_consulta",
        });
        return { resultado: "revisao_manual", pausouEnvios: false };
      }
      const achada = leitura.valor[0];
      if (cobrancaBateComPedido(achada, pedido)) {
        await sqlClient.concluirPedido(pedido.pedido_id, "confirmado", {
          contaEmissoraId,
          provedorCobrancaId: achada.id,
          numeroFaturaProvedor: achada.fatura,
          http: 200,
          motivo: "confirmada_por_consulta",
        });
        return { resultado: "confirmado", pausouEnvios: false };
      }
      await sqlClient.concluirPedido(pedido.pedido_id, "revisao_manual", {
        contaEmissoraId,
        provedorCobrancaId: achada.id,
        numeroFaturaProvedor: achada.fatura,
        http: 200,
        motivo: "divergente_consulta",
      });
      return { resultado: "revisao_manual", pausouEnvios: false };
    }

    const pausar = leitura.tipo === "recusado" && HTTP_CREDENCIAL.has(leitura.http);
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "incerto", {
      http: leitura.http,
      motivo: leitura.tipo === "recusado"
        ? sanitizarMotivo(leitura.codigos, leitura.motivo)
        : `consulta_${leitura.motivo}`,
      pausarEnvios: pausar,
    });
    return { resultado: "incerto", pausouEnvios: pausar };
  }

  // acao === "criar": no máximo UM POST de criação.
  const escrita = await asaas.criarCobrancaPix({
    referencia: pedido.referencia_externa,
    clienteId: pedido.cliente_externo_id,
    valorCentavos: pedido.valor_total_centavos,
    vencimento: pedido.vencimento,
    splits: [{ carteiraId: pedido.carteira_destino_id, valorCentavos: pedido.repasse_centavos }],
  });

  if (escrita.tipo === "aceito") {
    await sqlClient.concluirPedido(pedido.pedido_id, "confirmado", {
      contaEmissoraId,
      provedorCobrancaId: escrita.valor.id,
      numeroFaturaProvedor: escrita.valor.fatura,
      http: 200,
      motivo: "criada",
    });
    return { resultado: "confirmado", pausouEnvios: false };
  }

  if (escrita.tipo === "conferencia") {
    await sqlClient.concluirPedido(pedido.pedido_id, "revisao_manual", {
      motivo: escrita.motivo,
    });
    return { resultado: "revisao_manual", pausouEnvios: false };
  }

  // D2: retry com teto/backoff apenas quando há prova de zero POST (`nao_enviado`).
  if (escrita.tipo === "nao_enviado") {
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "nao_enviado", {
      http: null,
      motivo: escrita.motivo,
    });
    return { resultado: "nao_enviado", pausouEnvios: false };
  }

  // POST incerto NUNCA volta para `pendente` nem repete POST: segue para reconciliação.
  if (escrita.tipo === "incerto") {
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "incerto", {
      http: escrita.http,
      motivo: escrita.motivo,
    });
    return { resultado: "incerto", pausouEnvios: false };
  }

  // escrita.tipo === "recusado"
  const isCredencial = HTTP_CREDENCIAL.has(escrita.http);
  const isRecusaCriacao = HTTP_RECUSA_CRIACAO.has(escrita.http);
  const motivoRecusa = sanitizarMotivo(escrita.codigos, escrita.motivo);

  // Só 400, 422, 401 ou 403 podem liberar após confirmação por consulta; qualquer outro fica incerto.
  if (!isCredencial && !isRecusaCriacao) {
    await sqlClient.concluirPedido(pedido.pedido_id, "incerto", {
      http: escrita.http,
      motivo: motivoRecusa,
    });
    return { resultado: "incerto", pausouEnvios: false };
  }

  // Condição obrigatória: uma consulta pela referência externa confirma que nada existe antes de liberar.
  const conferencia = await asaas.consultarPorReferencia(pedido.referencia_externa);
  if (conferencia.tipo !== "ok") {
    const credencialNaConsulta = conferencia.tipo === "recusado" && HTTP_CREDENCIAL.has(conferencia.http);
    const devePausar = isCredencial || credencialNaConsulta;
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "incerto", {
      http: credencialNaConsulta ? conferencia.http : escrita.http,
      motivo: "consulta_pos_recusa_falhou",
      pausarEnvios: devePausar,
    });
    return { resultado: "incerto", pausouEnvios: devePausar };
  }

  if (conferencia.valor.length === 0) {
    const res: ResultadoConclusao = isCredencial ? "credencial_recusada" : "recusado";
    await concluirComSeguranca(sqlClient, pedido.pedido_id, res, {
      http: escrita.http,
      motivo: motivoRecusa,
      pausarEnvios: isCredencial,
    });
    return { resultado: res, pausouEnvios: isCredencial };
  }

  if (conferencia.valor.length > 1) {
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "revisao_manual", {
      http: escrita.http,
      motivo: "duplicada_pos_recusa",
      pausarEnvios: isCredencial,
    });
    return { resultado: "revisao_manual", pausouEnvios: isCredencial };
  }

  const achada = conferencia.valor[0];
  if (cobrancaBateComPedido(achada, pedido)) {
    await concluirComSeguranca(sqlClient, pedido.pedido_id, "confirmado", {
      contaEmissoraId,
      provedorCobrancaId: achada.id,
      numeroFaturaProvedor: achada.fatura,
      http: escrita.http,
      motivo: "adotada_pos_recusa",
      pausarEnvios: isCredencial,
    });
    return { resultado: "confirmado", pausouEnvios: isCredencial };
  }

  await concluirComSeguranca(sqlClient, pedido.pedido_id, "revisao_manual", {
    contaEmissoraId,
    provedorCobrancaId: achada.id,
    numeroFaturaProvedor: achada.fatura,
    http: escrita.http,
    motivo: "divergente_pos_recusa",
    pausarEnvios: isCredencial,
  });
  return { resultado: "revisao_manual", pausouEnvios: isCredencial };
}

function json(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

export async function handler(req: Request, deps: Dependencias = {}): Promise<Response> {
  if (req.method !== "POST") {
    return json(405, { ok: false, erro: "metodo_nao_permitido" });
  }

  const ler = deps.lerEnv ?? ((n: string) => Deno.env.get(n));
  const secretEsperado = (deps.agendadorSecret ?? ler("AGENDADOR_SECRET"))?.trim();
  if (!secretEsperado) {
    return json(503, { ok: false, erro: "servico_indisponivel" });
  }
  if (!segredoAgendadorValido(req, secretEsperado)) {
    return json(401, { ok: false, erro: "nao_autorizado" });
  }

  // Interruptor 1 (geração/envio): nasce desligado, separado do processamento de avisos.
  if (ler("ASAAS_GERACAO_LIGADA") !== "sim") {
    return json(200, { ok: true, desligado: true, processados: 0 });
  }

  // Desligado por padrão: sem ASAAS_LIGADO="sim", zero reivindicação e zero chamada externa.
  let asaas: ClienteAsaas;
  if (deps.clienteAsaas) {
    if (ler("ASAAS_LIGADO") !== "sim") {
      return json(200, { ok: true, desligado: true, processados: 0 });
    }
    asaas = deps.clienteAsaas;
  } else {
    try {
      asaas = criarClienteAsaas(ler, { fetch: deps.fetch });
    } catch (e) {
      if (e instanceof ErroAsaasDesligado) {
        return json(200, { ok: true, desligado: true, processados: 0 });
      }
      throw e;
    }
  }

  const contaEmissoraId = (deps.contaEmissoraId ?? ler("ASAAS_CONTA_EMISSORA_ID"))?.trim();
  const vinculoEmissora = ler("ASAAS_CHAVE_EMISSORA_VINCULO")?.trim();
  if (!contaEmissoraId || !vinculoEmissora || vinculoEmissora !== contaEmissoraId) {
    return json(200, { ok: true, desligado: true, processados: 0 });
  }

  let limite = LIMITE_PADRAO_PEDIDOS;
  try {
    const texto = await req.text();
    if (texto.trim() !== "") {
      const corpo = JSON.parse(texto) as Record<string, unknown>;
      if (typeof corpo.limite === "number" && Number.isInteger(corpo.limite)) {
        limite = Math.min(Math.max(corpo.limite, 1), LIMITE_MAXIMO_PEDIDOS);
      }
    }
  } catch {
    return json(400, { ok: false, erro: "corpo_invalido" });
  }

  const sqlClient = criarSqlClient(deps);
  const resumo: Record<ResultadoConclusao, number> = {
    confirmado: 0,
    incerto: 0,
    nao_enviado: 0,
    recusado: 0,
    credencial_recusada: 0,
    revisao_manual: 0,
  };

  // Um pedido por vez: reivindica imediatamente antes de cada chamada externa,
  // para que 401/403 nunca deixe outros pedidos já reivindicados em `enviando`/`incerto`.
  let processados = 0;
  let errosInternos = 0;
  for (let i = 0; i < limite; i++) {
    const pedido = await sqlClient.reivindicarProximoPedido(contaEmissoraId);
    if (!pedido) break;
    let r: { resultado: ResultadoConclusao; pausouEnvios: boolean };
    try {
      r = await processarUmPedido(pedido, asaas, sqlClient, contaEmissoraId);
    } catch (e) {
      errosInternos++;
      processados++;
      if (e instanceof ErroPersistenciaPausa) break;
      continue;
    }
    resumo[r.resultado]++;
    processados++;
    if (r.pausouEnvios) break;
  }

  return json(200, {
    ok: true,
    desligado: false,
    processados,
    resumo,
    ...(errosInternos > 0 ? { erros_internos: errosInternos } : {}),
  });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
