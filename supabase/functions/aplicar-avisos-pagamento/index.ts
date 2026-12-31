// Edge Function aplicar-avisos-pagamento (PR-09b / PR-09d).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim", ASAAS_PROCESSAMENTO_LIGADO="sim" e configuração
// válida, zero consultas. Desligar ASAAS_GERACAO_LIGADA não para esta função.
//
// Regra central: o aviso só acorda o processo; quem decide é a CONSULTA (GET) ao Asaas
// usando o cliente do #746 (`_compartilhado/asaas.ts`). Nenhuma trava ou transação fica
// aberta durante o GET. Não confirma turno, não faz repasse e não estorna.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import {
  type ClienteAsaas,
  type Cobranca,
  criarClienteAsaas,
  ErroAsaasDesligado,
} from "../_compartilhado/asaas.ts";

export const LIMITE_PADRAO_AVISOS = 10;
export const LIMITE_MAXIMO_AVISOS = 50;
export const LIMITE_PADRAO_RECONCILIACAO = 10;
export const LIMITE_MAXIMO_RECONCILIACAO = 50;

export type StatusProvedorAplicacao =
  | "RECEIVED"
  | "CONFIRMED"
  | "PENDING"
  | "OVERDUE"
  | "DESCONHECIDO"
  | "ESTORNO_OU_DISPUTA"
  | "REMOVIDA"
  | "DIVERGENTE"
  | "DUPLICADA"
  | "NAO_ENCONTRADA"
  | "CONSULTA_FALHOU";

export interface AvisoReivindicado {
  aviso_id: number;
  provedor: string;
  tipo_evento: string;
  recurso_id: string | null;
  referencia_externa: string | null;
  tentativas: number;
  cobranca_id: string | null;
  cobranca_provedor_id: string | null;
  cobranca_referencia: string | null;
  cobranca_conta_emissora_id?: string | null;
}

export interface CobrancaParaReconciliacao {
  cobranca_id: string;
  provedor_cobranca_id: string | null;
  referencia_externa: string;
  pix_expira_em: string;
  valor_total_centavos: number;
  repasse_centavos: number;
  carteira_destino_id: string;
  conta_emissora_id: string | null;
  etapa: number;
  consulta_marca?: string | null;
}

export type PrecisaoHoraProvedor = "instante" | "so_data" | "ausente";

export interface HoraProvedorClassificada {
  precisao: PrecisaoHoraProvedor;
  instanteIso: string | null;
  data: string | null;
}

function dataCalendarioValida(ymd: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return false;
  const d = new Date(`${ymd}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === ymd;
}

/**
 * Classifica a data/hora de pagamento informada pelo provedor sem nunca inventar hora:
 * - somente data (`YYYY-MM-DD`) -> `so_data` (instanteIso = null, data = YYYY-MM-DD);
 * - data e hora válidas (ISO com fuso ou `YYYY-MM-DD HH:mm:ss` do Asaas em -03:00) -> `instante`;
 * - ausente ou inválida -> `ausente` (instanteIso = null, data = null).
 */
export function classificarHoraProvedor(bruto: string | null | undefined): HoraProvedorClassificada {
  if (typeof bruto !== "string") {
    return { precisao: "ausente", instanteIso: null, data: null };
  }
  const limpo = bruto.trim();
  if (limpo === "") {
    return { precisao: "ausente", instanteIso: null, data: null };
  }
  if (/^\d{4}-\d{2}-\d{2}$/.test(limpo)) {
    return dataCalendarioValida(limpo)
      ? { precisao: "so_data", instanteIso: null, data: limpo }
      : { precisao: "ausente", instanteIso: null, data: null };
  }

  const mDataHora = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:?\d{2})?$/.exec(limpo);
  if (!mDataHora) {
    return { precisao: "ausente", instanteIso: null, data: null };
  }
  const [, ymd, hh, mm, ss, frac, fuso] = mDataHora;
  if (!dataCalendarioValida(ymd) || Number(hh) > 23 || Number(mm) > 59 || Number(ss) > 59) {
    return { precisao: "ausente", instanteIso: null, data: null };
  }
  const fusoNormalizado = !fuso
    ? "-03:00"
    : fuso === "Z"
    ? "Z"
    : fuso.includes(":")
    ? fuso
    : `${fuso.slice(0, 3)}:${fuso.slice(3)}`;
  const iso = `${ymd}T${hh}:${mm}:${ss}${frac ? `.${frac.slice(0, 3)}` : ""}${fusoNormalizado}`;
  const ms = Date.parse(iso);
  if (Number.isNaN(ms)) {
    return { precisao: "ausente", instanteIso: null, data: null };
  }
  return { precisao: "instante", instanteIso: new Date(ms).toISOString(), data: null };
}

export interface ParametrosAplicacao {
  avisoId?: number | null;
  cobrancaId?: string | null;
  recursoId?: string | null;
  referenciaExterna?: string | null;
  contaEmissoraId?: string | null;
  numeroFaturaProvedor?: string | null;
  statusProvedor: StatusProvedorAplicacao;
  valorCentavos?: number | null;
  splitCarteiraId?: string | null;
  splitValorCentavos?: number | null;
  motivo?: string | null;
  etapaEsperada?: number | null;
  recebimentoProvedorPrecisao?: PrecisaoHoraProvedor | null;
  recebimentoProvedorEm?: string | null;
  recebimentoProvedorData?: string | null;
  credencialRecusada?: boolean;
  falhaProvedor?: boolean;
  consultaMarca?: string | null;
}

export interface SqlClient {
  reivindicarAviso: () => Promise<AvisoReivindicado | null>;
  listarCobrancasParaReconciliacao: (limite: number) => Promise<CobrancaParaReconciliacao[]>;
  aplicarConsulta: (params: ParametrosAplicacao) => Promise<string>;
  registrarAlertaOperacional?: (codigo: string, detalhes: Record<string, unknown>) => Promise<void>;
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

const ESTADOS_ESTORNO_OU_DISPUTA = new Set([
  "REFUNDED",
  "REFUND_REQUESTED",
  "REFUND_IN_PROGRESS",
  "CHARGEBACK_REQUESTED",
  "CHARGEBACK_DISPUTE",
  "AWAITING_CHARGEBACK_REVERSAL",
  "DUNNING_REQUESTED",
  "DUNNING_RECEIVED",
]);

export function classificarCobrancaAsaas(c: Cobranca): {
  status: StatusProvedorAplicacao;
  splitCarteiraId: string | null;
  splitValorCentavos: number | null;
  motivo: string | null;
} {
  // Cobrança paga (RECEIVED) NUNCA perde o status RECEIVED no TS (nem com 0/2+ splits nem removida):
  // manda split vazio quando não há exatamente 1 split ou quando removida; o SQL trata como divergente
  // (revisao_manual) e SEMPRE grava o recebimento se identidade e valor baterem.
  if (c.estado === "RECEIVED") {
    if (c.billingType !== "PIX") {
      return {
        status: "DIVERGENTE",
        splitCarteiraId: null,
        splitValorCentavos: null,
        motivo: "billing_type_divergente",
      };
    }
    if (c.removida) {
      return {
        status: "RECEIVED",
        splitCarteiraId: null,
        splitValorCentavos: null,
        motivo: "recebida_removida",
      };
    }
    if (c.splits.length !== 1) {
      return {
        status: "RECEIVED",
        splitCarteiraId: null,
        splitValorCentavos: null,
        motivo: "splits_divergentes",
      };
    }
    const split = c.splits[0];
    return {
      status: "RECEIVED",
      splitCarteiraId: split.carteiraId,
      splitValorCentavos: split.valorCentavos,
      motivo: "received",
    };
  }
  if (c.removida) {
    return { status: "REMOVIDA", splitCarteiraId: null, splitValorCentavos: null, motivo: "removida" };
  }
  if (ESTADOS_ESTORNO_OU_DISPUTA.has(c.estado)) {
    return {
      status: "ESTORNO_OU_DISPUTA",
      splitCarteiraId: null,
      splitValorCentavos: null,
      motivo: c.estado.toLowerCase(),
    };
  }
  if (c.estado === "CONFIRMED") {
    return { status: "CONFIRMED", splitCarteiraId: null, splitValorCentavos: null, motivo: "confirmed" };
  }
  if (c.estado === "PENDING") {
    return { status: "PENDING", splitCarteiraId: null, splitValorCentavos: null, motivo: "pending" };
  }
  if (c.estado === "OVERDUE") {
    return { status: "OVERDUE", splitCarteiraId: null, splitValorCentavos: null, motivo: "overdue" };
  }
  return {
    status: "DESCONHECIDO",
    splitCarteiraId: null,
    splitValorCentavos: null,
    motivo: "status_desconhecido",
  };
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
    async registrarAlertaOperacional(codigo: string, detalhes: Record<string, unknown>): Promise<void> {
      await com(async (sql) => {
        await sql`
          select privado.registrar_alerta_em_janela(
            'aplicar_avisos',
            ${codigo},
            ${sql.json(detalhes as never)},
            interval '1 hour'
          )
        `;
      });
    },
    async reivindicarAviso(): Promise<AvisoReivindicado | null> {
      return await com(async (sql) => {
        const rows = await sql`select * from privado.reivindicar_aviso_pagamento()`;
        const r = rows[0];
        if (!r) return null;
        return {
          aviso_id: Number(r.aviso_id),
          provedor: String(r.provedor),
          tipo_evento: String(r.tipo_evento),
          recurso_id: r.recurso_id ? String(r.recurso_id) : null,
          referencia_externa: r.referencia_externa ? String(r.referencia_externa) : null,
          tentativas: Number(r.tentativas),
          cobranca_id: r.cobranca_id ? String(r.cobranca_id) : null,
          cobranca_provedor_id: r.cobranca_provedor_id ? String(r.cobranca_provedor_id) : null,
          cobranca_referencia: r.cobranca_referencia ? String(r.cobranca_referencia) : null,
          cobranca_conta_emissora_id: r.cobranca_conta_emissora_id ? String(r.cobranca_conta_emissora_id) : null,
        };
      });
    },
    async listarCobrancasParaReconciliacao(limite: number): Promise<CobrancaParaReconciliacao[]> {
      return await com(async (sql) => {
        const rows = await sql`
          select * from privado.listar_cobrancas_para_reconciliacao(${limite})
        `;
        return rows.map((r) => ({
          cobranca_id: String(r.cobranca_id),
          provedor_cobranca_id: r.provedor_cobranca_id ? String(r.provedor_cobranca_id) : null,
          referencia_externa: String(r.referencia_externa),
          pix_expira_em: String(r.pix_expira_em),
          valor_total_centavos: Number(r.valor_total_centavos),
          repasse_centavos: Number(r.repasse_centavos),
          carteira_destino_id: String(r.carteira_destino_id),
          conta_emissora_id: r.conta_emissora_id ? String(r.conta_emissora_id) : null,
          etapa: Number(r.etapa ?? 0),
          consulta_marca: r.consulta_marca ? String(r.consulta_marca) : null,
        }));
      });
    },
    async aplicarConsulta(params: ParametrosAplicacao): Promise<string> {
      return await com(async (sql) => {
        const rows = await sql`
          select privado.aplicar_consulta_cobranca_pagamento(
            ${params.avisoId ?? null}::bigint,
            ${params.cobrancaId ?? null}::uuid,
            ${params.recursoId ?? null},
            ${params.referenciaExterna ?? null},
            ${params.contaEmissoraId ?? null},
            ${params.numeroFaturaProvedor ?? null},
            ${params.statusProvedor},
            ${params.valorCentavos ?? null}::bigint,
            ${params.splitCarteiraId ?? null},
            ${params.splitValorCentavos ?? null}::bigint,
            ${params.motivo ?? null},
            ${params.etapaEsperada ?? null}::integer,
            ${params.recebimentoProvedorPrecisao ?? null},
            ${params.recebimentoProvedorEm ?? null}::timestamptz,
            ${params.recebimentoProvedorData ?? null}::date,
            ${params.credencialRecusada ?? false}::boolean,
            ${params.falhaProvedor ?? false}::boolean,
            ${params.consultaMarca ?? null}::uuid
          ) as resultado
        `;
        return String(rows[0]?.resultado ?? "");
      });
    },
  };
}

async function consultarNoAsaas(
  asaas: ClienteAsaas,
  recursoId: string | null,
  referencia: string | null,
): Promise<
  | { tipo: "encontrada"; cobranca: Cobranca }
  | { tipo: "nao_encontrada" }
  | { tipo: "duplicada" }
  | { tipo: "falhou"; motivo: string; credencialRecusada: boolean; falhaProvedor: boolean }
> {
  if (recursoId) {
    let r;
    try {
      r = await asaas.consultarCobranca(recursoId);
    } catch {
      return { tipo: "falhou", motivo: "id_invalido", credencialRecusada: false, falhaProvedor: false };
    }
    if (r.tipo === "ok") return { tipo: "encontrada", cobranca: r.valor };
    if (r.tipo === "recusado" && r.http === 404) return { tipo: "nao_encontrada" };
    if (r.tipo === "recusado" && (r.http === 401 || r.http === 403)) {
      return { tipo: "falhou", motivo: "credencial_recusada", credencialRecusada: true, falhaProvedor: true };
    }
    if (r.tipo === "indisponivel") {
      return { tipo: "falhou", motivo: r.motivo, credencialRecusada: false, falhaProvedor: true };
    }
    return { tipo: "falhou", motivo: r.motivo, credencialRecusada: false, falhaProvedor: false };
  }
  if (referencia) {
    let r;
    try {
      r = await asaas.consultarPorReferencia(referencia);
    } catch {
      return { tipo: "falhou", motivo: "referencia_invalida", credencialRecusada: false, falhaProvedor: false };
    }
    if (r.tipo !== "ok") {
      if (r.tipo === "recusado" && (r.http === 401 || r.http === 403)) {
        return { tipo: "falhou", motivo: "credencial_recusada", credencialRecusada: true, falhaProvedor: true };
      }
      if (r.tipo === "indisponivel") {
        return { tipo: "falhou", motivo: r.motivo, credencialRecusada: false, falhaProvedor: true };
      }
      return { tipo: "falhou", motivo: r.motivo, credencialRecusada: false, falhaProvedor: false };
    }
    if (r.valor.length === 0) return { tipo: "nao_encontrada" };
    if (r.valor.length > 1) return { tipo: "duplicada" };
    return { tipo: "encontrada", cobranca: r.valor[0] };
  }
  return { tipo: "nao_encontrada" };
}

export interface ResultadoProcessamento {
  resultado: string;
  consultouProvedor: boolean;
  credencialRecusada: boolean;
  falhaProvedor: boolean;
}

class ErroPersistenciaPausa extends Error {
  constructor(causa: unknown) {
    super(causa instanceof Error ? causa.message : "falha_persistir_pausa");
    this.name = "ErroPersistenciaPausa";
  }
}

export async function processarUmAviso(
  aviso: AvisoReivindicado,
  asaas: ClienteAsaas,
  sqlClient: SqlClient,
  contaEmissoraId: string,
): Promise<ResultadoProcessamento> {
  // Sem par local conhecido ainda: deixa o SQL reagendar ou alertar (nunca cria cobrança de aviso).
  if (!aviso.cobranca_id && !aviso.recurso_id && !aviso.referencia_externa) {
    const resultado = await sqlClient.aplicarConsulta({
      avisoId: aviso.aviso_id,
      statusProvedor: "NAO_ENCONTRADA",
      motivo: "aviso_sem_identificador",
    });
    return { resultado, consultouProvedor: false, credencialRecusada: false, falhaProvedor: false };
  }

  // Guarda de emissora antes do 1º GET no caminho de aviso: fail-closed para emissora
  // divergente, NULL ou par ambíguo sem referência (evita 404 falso sob chave errada).
  if (!aviso.cobranca_conta_emissora_id || aviso.cobranca_conta_emissora_id !== contaEmissoraId) {
    const resultado = await sqlClient.aplicarConsulta({
      avisoId: aviso.aviso_id,
      cobrancaId: aviso.cobranca_id,
      recursoId: aviso.recurso_id,
      referenciaExterna: aviso.referencia_externa,
      contaEmissoraId: aviso.cobranca_conta_emissora_id ?? null,
      statusProvedor: "CONSULTA_FALHOU",
      motivo: "emissora_divergente_reconciliacao",
    });
    return { resultado, consultouProvedor: false, credencialRecusada: false, falhaProvedor: false };
  }

  const consulta = await consultarNoAsaas(
    asaas,
    aviso.cobranca_provedor_id ?? aviso.recurso_id,
    aviso.cobranca_referencia ?? aviso.referencia_externa,
  );

  if (consulta.tipo === "falhou") {
    let resultado: string;
    try {
      resultado = await sqlClient.aplicarConsulta({
        avisoId: aviso.aviso_id,
        cobrancaId: aviso.cobranca_id,
        recursoId: aviso.recurso_id,
        referenciaExterna: aviso.referencia_externa,
        contaEmissoraId,
        statusProvedor: "CONSULTA_FALHOU",
        motivo: consulta.motivo,
        credencialRecusada: consulta.credencialRecusada,
        falhaProvedor: consulta.falhaProvedor,
      });
    } catch (e) {
      if (consulta.credencialRecusada) throw new ErroPersistenciaPausa(e);
      throw e;
    }
    return {
      resultado,
      consultouProvedor: true,
      credencialRecusada: consulta.credencialRecusada,
      falhaProvedor: consulta.falhaProvedor,
    };
  }

  if (consulta.tipo === "nao_encontrada") {
    const resultado = await sqlClient.aplicarConsulta({
      avisoId: aviso.aviso_id,
      cobrancaId: aviso.cobranca_id,
      recursoId: aviso.recurso_id,
      referenciaExterna: aviso.referencia_externa,
      contaEmissoraId,
      statusProvedor: "NAO_ENCONTRADA",
      motivo: "nao_encontrada_no_provedor",
    });
    return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
  }

  if (consulta.tipo === "duplicada") {
    const resultado = await sqlClient.aplicarConsulta({
      avisoId: aviso.aviso_id,
      cobrancaId: aviso.cobranca_id,
      recursoId: aviso.recurso_id,
      referenciaExterna: aviso.referencia_externa,
      contaEmissoraId,
      statusProvedor: "DUPLICADA",
      motivo: "duplicada_no_provedor",
    });
    return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
  }

  const c = consulta.cobranca;
  const classif = classificarCobrancaAsaas(c);
  const horaProvedor = classif.status === "RECEIVED" ? classificarHoraProvedor(c.pagoEm) : null;
  const resultado = await sqlClient.aplicarConsulta({
    avisoId: aviso.aviso_id,
    cobrancaId: aviso.cobranca_id,
    recursoId: c.id,
    referenciaExterna: c.referencia,
    contaEmissoraId,
    numeroFaturaProvedor: c.fatura,
    statusProvedor: classif.status,
    valorCentavos: c.valorCentavos,
    splitCarteiraId: classif.splitCarteiraId,
    splitValorCentavos: classif.splitValorCentavos,
    motivo: classif.motivo,
    recebimentoProvedorPrecisao: horaProvedor?.precisao ?? null,
    recebimentoProvedorEm: horaProvedor?.instanteIso ?? null,
    recebimentoProvedorData: horaProvedor?.data ?? null,
  });
  return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
}

export async function reconciliarUmaCobranca(
  cob: CobrancaParaReconciliacao,
  asaas: ClienteAsaas,
  sqlClient: SqlClient,
  contaEmissoraId: string,
): Promise<ResultadoProcessamento> {
  // Divergência ou ausência de emissora não pode mover cobrança ativa para revisão nem liberar agenda:
  // registra CONSULTA_FALHOU (sem consumir disjuntor de provedor) preservando a reserva.
  if (!cob.conta_emissora_id || cob.conta_emissora_id !== contaEmissoraId) {
    const resultado = await sqlClient.aplicarConsulta({
      cobrancaId: cob.cobranca_id,
      contaEmissoraId: cob.conta_emissora_id ?? null,
      statusProvedor: "CONSULTA_FALHOU",
      motivo: "emissora_divergente_reconciliacao",
      etapaEsperada: cob.etapa,
      credencialRecusada: false,
      falhaProvedor: false,
      consultaMarca: cob.consulta_marca ?? null,
    });
    return { resultado, consultouProvedor: false, credencialRecusada: false, falhaProvedor: false };
  }

  const consulta = await consultarNoAsaas(asaas, cob.provedor_cobranca_id, cob.referencia_externa);
  const emissora = cob.conta_emissora_id ?? contaEmissoraId;

  if (consulta.tipo === "falhou") {
    // Consulta falha nunca vira pago nem não pago e conta para o disjuntor do provedor.
    let resultado: string;
    try {
      resultado = await sqlClient.aplicarConsulta({
        cobrancaId: cob.cobranca_id,
        contaEmissoraId: emissora,
        statusProvedor: "CONSULTA_FALHOU",
        motivo: consulta.motivo,
        etapaEsperada: cob.etapa,
        credencialRecusada: consulta.credencialRecusada,
        falhaProvedor: consulta.falhaProvedor,
        consultaMarca: cob.consulta_marca ?? null,
      });
    } catch (e) {
      if (consulta.credencialRecusada) throw new ErroPersistenciaPausa(e);
      throw e;
    }
    return {
      resultado,
      consultouProvedor: true,
      credencialRecusada: consulta.credencialRecusada,
      falhaProvedor: consulta.falhaProvedor,
    };
  }

  if (consulta.tipo === "nao_encontrada") {
    const resultado = await sqlClient.aplicarConsulta({
      cobrancaId: cob.cobranca_id,
      contaEmissoraId: emissora,
      statusProvedor: "NAO_ENCONTRADA",
      motivo: "nao_encontrada_reconciliacao",
      etapaEsperada: cob.etapa,
      consultaMarca: cob.consulta_marca ?? null,
    });
    return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
  }

  if (consulta.tipo === "duplicada") {
    const resultado = await sqlClient.aplicarConsulta({
      cobrancaId: cob.cobranca_id,
      contaEmissoraId: emissora,
      statusProvedor: "DUPLICADA",
      motivo: "duplicada_reconciliacao",
      etapaEsperada: cob.etapa,
      consultaMarca: cob.consulta_marca ?? null,
    });
    return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
  }

  const c = consulta.cobranca;
  const classif = classificarCobrancaAsaas(c);
  const horaProvedor = classif.status === "RECEIVED" ? classificarHoraProvedor(c.pagoEm) : null;
  const resultado = await sqlClient.aplicarConsulta({
    cobrancaId: cob.cobranca_id,
    recursoId: c.id,
    referenciaExterna: c.referencia,
    contaEmissoraId: emissora,
    numeroFaturaProvedor: c.fatura,
    statusProvedor: classif.status,
    valorCentavos: c.valorCentavos,
    splitCarteiraId: classif.splitCarteiraId,
    splitValorCentavos: classif.splitValorCentavos,
    motivo: classif.motivo,
    etapaEsperada: cob.etapa,
    recebimentoProvedorPrecisao: horaProvedor?.precisao ?? null,
    recebimentoProvedorEm: horaProvedor?.instanteIso ?? null,
    recebimentoProvedorData: horaProvedor?.data ?? null,
    consultaMarca: cob.consulta_marca ?? null,
  });
  return { resultado, consultouProvedor: true, credencialRecusada: false, falhaProvedor: false };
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

  // Interruptor 2 (processamento): nasce desligado. Desligar ASAAS_GERACAO_LIGADA não para aqui.
  if (ler("ASAAS_PROCESSAMENTO_LIGADO") !== "sim") {
    return json(200, { ok: true, desligado: true, avisos_processados: 0, reconciliadas: 0 });
  }

  // Desligado por padrão: zero consultas ao banco ou ao Asaas.
  let asaas: ClienteAsaas;
  if (deps.clienteAsaas) {
    if (ler("ASAAS_LIGADO") !== "sim") {
      return json(200, { ok: true, desligado: true, avisos_processados: 0, reconciliadas: 0 });
    }
    asaas = deps.clienteAsaas;
  } else {
    try {
      asaas = criarClienteAsaas(ler, { fetch: deps.fetch });
    } catch (e) {
      if (e instanceof ErroAsaasDesligado) {
        return json(200, { ok: true, desligado: true, avisos_processados: 0, reconciliadas: 0 });
      }
      throw e;
    }
  }

  const contaEmissoraId = (deps.contaEmissoraId ?? ler("ASAAS_CONTA_EMISSORA_ID"))?.trim();
  const vinculoEmissora = ler("ASAAS_CHAVE_EMISSORA_VINCULO")?.trim();
  if (!contaEmissoraId || !vinculoEmissora || vinculoEmissora !== contaEmissoraId) {
    const motivoVinculo = !contaEmissoraId
      ? "emissora_ausente"
      : !vinculoEmissora
      ? "vinculo_ausente"
      : "vinculo_divergente";
    try {
      const alertaClient = deps.sqlClient ??
        (deps.dbUrl || ler("SUPABASE_DB_URL") || ler("DATABASE_URL") ? criarSqlClient(deps) : null);
      await alertaClient?.registrarAlertaOperacional?.("vinculo_emissora_ausente_ou_divergente", {
        motivo: motivoVinculo,
      });
    } catch {
      // Falha ao registrar alerta não altera o comportamento fail-closed.
    }
    return json(200, { ok: true, desligado: true, avisos_processados: 0, reconciliadas: 0 });
  }

  let limiteAvisos = LIMITE_PADRAO_AVISOS;
  let limiteReconciliacao = LIMITE_PADRAO_RECONCILIACAO;
  let reconciliar = false;
  try {
    const texto = await req.text();
    if (texto.trim() !== "") {
      const corpo = JSON.parse(texto) as Record<string, unknown>;
      if (typeof corpo.limite === "number" && Number.isInteger(corpo.limite)) {
        limiteAvisos = Math.min(Math.max(corpo.limite, 1), LIMITE_MAXIMO_AVISOS);
      }
      if (typeof corpo.limite_reconciliacao === "number" && Number.isInteger(corpo.limite_reconciliacao)) {
        limiteReconciliacao = Math.min(Math.max(corpo.limite_reconciliacao, 1), LIMITE_MAXIMO_RECONCILIACAO);
      }
      if (corpo.reconciliar === true) {
        reconciliar = true;
      }
    }
  } catch {
    return json(400, { ok: false, erro: "corpo_invalido" });
  }

  const sqlClient = criarSqlClient(deps);
  const resultadosAvisos: Record<string, number> = {};
  let avisosProcessados = 0;

  // Regra única para a rodada inteira (avisos + conferência):
  // - 401/403 para tudo na primeira resposta;
  // - 3 falhas seguidas do provedor (5xx, 429, tempo esgotado/rede) param tudo;
  // - resposta boa zera a contagem.
  let falhasSeguidasProvedor = 0;
  let pararRodada = false;

  for (let i = 0; i < limiteAvisos; i++) {
    if (pararRodada) break;
    const aviso = await sqlClient.reivindicarAviso();
    if (!aviso) break;
    let r: ResultadoProcessamento;
    try {
      r = await processarUmAviso(aviso, asaas, sqlClient, contaEmissoraId);
    } catch (e) {
      resultadosAvisos["erro_interno"] = (resultadosAvisos["erro_interno"] ?? 0) + 1;
      avisosProcessados++;
      if (e instanceof ErroPersistenciaPausa) {
        pararRodada = true;
        break;
      }
      continue;
    }
    resultadosAvisos[r.resultado] = (resultadosAvisos[r.resultado] ?? 0) + 1;
    avisosProcessados++;
    if (r.credencialRecusada) {
      pararRodada = true;
      break;
    }
    if (r.consultouProvedor) {
      if (r.falhaProvedor) {
        falhasSeguidasProvedor++;
        if (falhasSeguidasProvedor >= 3) {
          pararRodada = true;
          break;
        }
      } else {
        falhasSeguidasProvedor = 0;
      }
    }
  }

  const resultadosReconciliacao: Record<string, number> = {};
  let reconciliadas = 0;
  if (reconciliar && !pararRodada) {
    const candidatas = await sqlClient.listarCobrancasParaReconciliacao(limiteReconciliacao);
    for (const cob of candidatas) {
      let r: ResultadoProcessamento;
      try {
        r = await reconciliarUmaCobranca(cob, asaas, sqlClient, contaEmissoraId);
      } catch (e) {
        resultadosReconciliacao["erro_interno"] = (resultadosReconciliacao["erro_interno"] ?? 0) + 1;
        reconciliadas++;
        if (e instanceof ErroPersistenciaPausa) {
          pararRodada = true;
          break;
        }
        continue;
      }
      resultadosReconciliacao[r.resultado] = (resultadosReconciliacao[r.resultado] ?? 0) + 1;
      reconciliadas++;
      if (r.credencialRecusada) {
        pararRodada = true;
        break;
      }
      if (r.falhaProvedor) {
        falhasSeguidasProvedor++;
        if (falhasSeguidasProvedor >= 3) {
          pararRodada = true;
          break;
        }
      } else {
        falhasSeguidasProvedor = 0;
      }
    }
  }

  return json(200, {
    ok: true,
    desligado: false,
    avisos_processados: avisosProcessados,
    reconciliadas,
    resultados_avisos: resultadosAvisos,
    resultados_reconciliacao: resultadosReconciliacao,
  });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
