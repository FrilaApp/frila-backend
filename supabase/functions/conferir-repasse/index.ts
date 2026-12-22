// Edge Function conferir-repasse (PR-11a).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim", ASAAS_PROCESSAMENTO_LIGADO="sim" e configuração
// válida (incluindo conta e carteira da emissora), zero chamadas externas e zero consultas ao banco.
//
// Regras:
// 1. Somente leitura (GET) no provedor: consulta carteira da emissora e `payments/{id}/escrow`.
// 2. Nenhuma trava ou transação fica aberta durante o GET.
// 3. Confere a carteira da emissora uma vez por rodada antes do primeiro GET de garantia (ajuste 3).
// 4. 401/403 para a rodada na primeira resposta; 3 falhas seguidas do provedor também.
// 5. Protegida por x-agendador-secret; nada de dado pessoal ou texto livre do provedor em banco/log/resposta.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import {
  type ClienteAsaas,
  criarClienteAsaas,
  ErroAsaasDesligado,
  type Garantia,
} from "../_compartilhado/asaas.ts";

export const LIMITE_PADRAO = 10;
export const LIMITE_MAXIMO = 50;
export const FALHAS_QUE_PARAM = 3;

export type ResultadoConsultaGarantia =
  | "active"
  | "done"
  | "ausente_404"
  | "desconhecido"
  | "consulta_falhou";

export type MotivoGarantiaNormalizado =
  | "garantia_expirada"
  | "garantia_encerrada"
  | "garantia_encerrada_outro_motivo";

export interface CobrancaParaRepasse {
  cobranca_id: string;
  provedor_cobranca_id: string;
  conta_emissora_id: string;
}

export interface AplicacaoGarantia {
  cobrancaId: string;
  resultado: ResultadoConsultaGarantia;
  garantiaId?: string | null;
  garantiaVenceEm?: string | null;
  encerradaEm?: string | null;
  motivoGarantia?: MotivoGarantiaNormalizado | null;
}

export interface SqlClient {
  reivindicar: (contaEmissoraId: string, limite: number) => Promise<CobrancaParaRepasse[]>;
  aplicar: (params: AplicacaoGarantia) => Promise<string>;
  recusarCredencial: (http: number) => Promise<void>;
  anotarCarteira: (contaEmissoraId: string, motivo: string | null) => Promise<void>;
}

export interface Dependencias {
  agendadorSecret?: string;
  lerEnv?: (nome: string) => string | undefined;
  clienteAsaas?: ClienteAsaas;
  sqlClient?: SqlClient;
  dbUrl?: string;
  fetch?: typeof fetch;
}

function dataCalendarioValida(ymd: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return false;
  const d = new Date(`${ymd}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === ymd;
}

export function normalizarDataHoraGarantia(bruto: string | null | undefined): string | null {
  if (typeof bruto !== "string") return null;
  const limpo = bruto.trim();
  if (limpo === "") return null;

  if (/^\d{4}-\d{2}-\d{2}$/.test(limpo)) {
    if (!dataCalendarioValida(limpo)) return null;
    const ms = Date.parse(`${limpo}T00:00:00-03:00`);
    return Number.isNaN(ms) ? null : new Date(ms).toISOString();
  }

  const m = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?(Z|[+-]\d{2}:?\d{2})?$/.exec(limpo);
  if (!m) return null;
  const [, ymd, hh, mm, ss, frac, fuso] = m;
  if (!dataCalendarioValida(ymd) || Number(hh) > 23 || Number(mm) > 59 || Number(ss) > 59) {
    return null;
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
  return Number.isNaN(ms) ? null : new Date(ms).toISOString();
}

export function classificarMotivoGarantia(motivo: string | null | undefined): MotivoGarantiaNormalizado {
  const normalizado = typeof motivo === "string" ? motivo.trim().toUpperCase() : "";
  if (normalizado === "EXPIRED") return "garantia_expirada";
  if (normalizado === "FINISHED" || normalizado === "MANUALLY_FINISHED") {
    return "garantia_encerrada";
  }
  return "garantia_encerrada_outro_motivo";
}

export function classificarGarantiaAsaas(
  cobrancaId: string,
  garantia: Garantia | null,
): AplicacaoGarantia {
  if (garantia === null) {
    return { cobrancaId, resultado: "ausente_404" };
  }
  const garantiaVenceEm = normalizarDataHoraGarantia(garantia.venceEm);
  if (garantia.estado === "ACTIVE") {
    return {
      cobrancaId,
      resultado: "active",
      garantiaId: garantia.id,
      garantiaVenceEm,
    };
  }
  if (garantia.estado === "DONE") {
    return {
      cobrancaId,
      resultado: "done",
      garantiaId: garantia.id,
      garantiaVenceEm,
      encerradaEm: normalizarDataHoraGarantia(garantia.encerradaEm),
      motivoGarantia: classificarMotivoGarantia(garantia.motivo),
    };
  }
  return {
    cobrancaId,
    resultado: "desconhecido",
    garantiaId: garantia.id,
    garantiaVenceEm,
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
    async reivindicar(contaEmissoraId: string, limite: number): Promise<CobrancaParaRepasse[]> {
      return await com(async (sql) => {
        const rows = await sql`
          select * from privado.reivindicar_repasse_para_consulta(${contaEmissoraId}, ${limite}::integer)
        `;
        return rows.map((r) => ({
          cobranca_id: String(r.cobranca_id),
          provedor_cobranca_id: String(r.provedor_cobranca_id),
          conta_emissora_id: String(r.conta_emissora_id),
        }));
      });
    },
    async aplicar(params: AplicacaoGarantia): Promise<string> {
      return await com(async (sql) => {
        const rows = await sql`
          select situacao from privado.aplicar_consulta_garantia_repasse(
            ${params.cobrancaId}::uuid,
            ${params.resultado},
            ${params.garantiaId ?? null},
            ${params.garantiaVenceEm ?? null}::timestamptz,
            ${params.encerradaEm ?? null}::timestamptz,
            ${params.motivoGarantia ?? null}
          )
        `;
        return String(rows[0]?.situacao ?? "");
      });
    },
    async recusarCredencial(http: number): Promise<void> {
      await com(async (sql) => {
        await sql`select privado.recusar_credencial_repasse(${http}::integer)`;
      });
    },
    async anotarCarteira(contaEmissoraId: string, motivo: string | null): Promise<void> {
      await com(async (sql) => {
        await sql`select privado.anotar_carteira_estorno(${contaEmissoraId}, ${motivo})`;
      });
    },
  };
}

const credencial = (http: number | null) => http === 401 || http === 403;
const falhaDoProvedor = (http: number | null) => http === null || http === 429 || http >= 500;

async function conferirCarteira(
  asaas: ClienteAsaas,
  sql: SqlClient,
  esperada: string,
): Promise<string | null> {
  const r = await asaas.consultarCarteiras();
  if (r.tipo !== "ok") {
    if (r.http !== null && credencial(r.http)) await sql.recusarCredencial(r.http);
    return "carteira_nao_conferida";
  }
  return r.valor.length === 1 && r.valor[0] === esperada ? null : "chave_de_outra_conta";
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
  const segredo = (deps.agendadorSecret ?? ler("AGENDADOR_SECRET"))?.trim();
  if (!segredo) {
    return json(503, { ok: false, erro: "servico_indisponivel" });
  }
  if (!segredoAgendadorValido(req, segredo)) {
    return json(401, { ok: false, erro: "nao_autorizado" });
  }

  const desligado = () => json(200, { ok: true, desligado: true, consultadas: 0 });

  if (ler("ASAAS_PROCESSAMENTO_LIGADO") !== "sim") {
    return desligado();
  }

  let asaas: ClienteAsaas;
  if (deps.clienteAsaas) {
    if (ler("ASAAS_LIGADO") !== "sim") return desligado();
    asaas = deps.clienteAsaas;
  } else {
    try {
      asaas = criarClienteAsaas(ler, { fetch: deps.fetch });
    } catch (e) {
      if (e instanceof ErroAsaasDesligado) return desligado();
      throw e;
    }
  }

  const contaEmissoraId = ler("ASAAS_CONTA_EMISSORA_ID")?.trim();
  const carteiraEmissoraId = ler("ASAAS_CARTEIRA_EMISSORA_ID")?.trim();
  if (!contaEmissoraId || !carteiraEmissoraId) {
    return desligado();
  }

  let limite = LIMITE_PADRAO;
  try {
    const texto = await req.text();
    if (texto.trim() !== "") {
      const corpo = JSON.parse(texto) as Record<string, unknown>;
      if (typeof corpo.limite === "number" && Number.isInteger(corpo.limite)) {
        limite = Math.min(Math.max(corpo.limite, 1), LIMITE_MAXIMO);
      }
    }
  } catch {
    return json(400, { ok: false, erro: "corpo_invalido" });
  }

  const sql = criarSqlClient(deps);
  const candidatas = await sql.reivindicar(contaEmissoraId, limite);
  if (candidatas.length === 0) {
    return json(200, { ok: true, desligado: false, consultadas: 0, resumo: {} });
  }

  const erroCarteira = await conferirCarteira(asaas, sql, carteiraEmissoraId);
  await sql.anotarCarteira(contaEmissoraId, erroCarteira);
  if (erroCarteira) {
    for (const cob of candidatas) {
      await sql.aplicar({ cobrancaId: cob.cobranca_id, resultado: "consulta_falhou" });
    }
    return json(200, {
      ok: true,
      desligado: false,
      consultadas: 0,
      resumo: {},
      semLeitura: erroCarteira,
    });
  }

  const resumo: Record<string, number> = {};
  let consultadas = 0;
  let falhasSeguidas = 0;
  let parar = false;

  for (const cob of candidatas) {
    if (parar) {
      await sql.aplicar({ cobrancaId: cob.cobranca_id, resultado: "consulta_falhou" });
      continue;
    }

    const r = await asaas.consultarGarantia(cob.provedor_cobranca_id);
    if (r.tipo === "ok") {
      falhasSeguidas = 0;
      const aplicacao = classificarGarantiaAsaas(cob.cobranca_id, r.valor);
      const situacao = await sql.aplicar(aplicacao);
      const chave = situacao || aplicacao.resultado;
      resumo[chave] = (resumo[chave] ?? 0) + 1;
      consultadas++;
      continue;
    }

    await sql.aplicar({ cobrancaId: cob.cobranca_id, resultado: "consulta_falhou" });
    resumo.consulta_falhou = (resumo.consulta_falhou ?? 0) + 1;
    consultadas++;

    if (credencial(r.http)) {
      await sql.recusarCredencial(r.http!);
      parar = true;
      continue;
    }

    if (r.tipo === "indisponivel" || falhaDoProvedor(r.http)) {
      falhasSeguidas++;
      if (falhasSeguidas >= FALHAS_QUE_PARAM) {
        parar = true;
      }
    }
  }

  return json(200, { ok: true, desligado: false, consultadas, resumo });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
