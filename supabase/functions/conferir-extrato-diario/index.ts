// Edge Function conferir-extrato-diario (PR-11b).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim", ASAAS_PROCESSAMENTO_LIGADO="sim", conta e carteira
// configuradas, zero chamadas externas e zero consultas ao banco.
//
// Regras:
// 1. Somente leitura (GET) no provedor: carteira da emissora e `financialTransactions` (inteiro ou nada).
// 2. Nenhuma descrição do extrato entra no banco, alerta, log ou resposta HTTP (ajuste 1).
// 3. Confere a carteira da emissora uma vez por rodada antes do 1º GET do extrato (ajuste 3).
// 4. Revê D-2, D-1 e D (em Brasília) por padrão; repetir o dia não duplica.
// 5. Nunca altera cobrança nem move dinheiro. 401/403 para na 1ª resposta; 3 falhas seguidas param.
// 6. O banco recusar um dia não derruba os outros: o dia fica pendente com `gravacao_falhou`. Se nem a
//    pendência puder ser gravada, a rodada termina em 500, para o dia não sumir.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import {
  type ClienteAsaas,
  criarClienteAsaas,
  ErroAsaasDesligado,
  type LinhaExtrato,
} from "../_compartilhado/asaas.ts";

export const MAX_DIAS_POR_RODADA = 7;
export const FALHAS_QUE_PARAM = 3;

export interface LinhaExtratoSanitizada {
  id: string;
  tipo: string;
  valor_centavos: number;
  data: string | null;
  cobranca_id: string | null;
  fatura: string | null;
}

export type MotivoFalhaConferencia =
  | "extrato_falhou"
  | "extrato_incompleto"
  | "carteira_nao_conferida"
  | "chave_de_outra_conta"
  | "credencial_recusada"
  | "gravacao_falhou";

export interface ResumoDiaConferencia {
  dia: string;
  linhas_total: number;
  linhas_novas: number;
  diferencas_novas: number;
  alertas_novos: number;
}

export interface SqlClient {
  conferirDia: (
    contaEmissoraId: string,
    dia: string,
    linhas: LinhaExtratoSanitizada[],
  ) => Promise<ResumoDiaConferencia>;
  registrarFalhaDia: (
    contaEmissoraId: string,
    dia: string,
    motivo: MotivoFalhaConferencia,
  ) => Promise<void>;
  recusarCredencial: (http: number) => Promise<void>;
  anotarCarteira: (contaEmissoraId: string, motivo: string | null) => Promise<void>;
}

export interface Dependencias {
  agendadorSecret?: string;
  lerEnv?: (nome: string) => string | undefined;
  clienteAsaas?: ClienteAsaas;
  sqlClient?: SqlClient;
  dbUrl?: string;
  agora?: () => Date;
  fetch?: typeof fetch;
}

function dataValida(ymd: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(ymd)) return false;
  const d = new Date(`${ymd}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().slice(0, 10) === ymd;
}

/** Calcula [D, D-1, D-2] no fuso de Brasília (-03:00), do mais recente ao mais antigo. */
export function diasPadraoBrasilia(agora: Date): string[] {
  const brasiliaMs = agora.getTime() - 3 * 60 * 60 * 1000;
  const base = new Date(brasiliaMs);
  const dias: string[] = [];
  for (const offset of [0, -1, -2]) {
    const d = new Date(Date.UTC(base.getUTCFullYear(), base.getUTCMonth(), base.getUTCDate() + offset));
    dias.push(d.toISOString().slice(0, 10));
  }
  return dias;
}

/** Converte `LinhaExtrato` para o conjunto estrito permitido no banco (zero descrição). */
export function sanitizarLinhaExtrato(l: LinhaExtrato): LinhaExtratoSanitizada {
  const tipoLimpo = l.tipo.trim().toUpperCase().replace(/[^A-Z0-9_]/g, "_").slice(0, 80) || "DESCONHECIDO";
  const dataLimpa = l.data && dataValida(l.data.slice(0, 10)) ? l.data.slice(0, 10) : null;
  const cobLimpa = l.cobrancaId && /^[A-Za-z0-9_-]{1,120}$/.test(l.cobrancaId) ? l.cobrancaId : null;
  const faturaLimpa = l.fatura && /^[A-Za-z0-9_-]{1,60}$/.test(l.fatura) ? l.fatura : null;
  return {
    id: l.id.slice(0, 120),
    tipo: tipoLimpo,
    valor_centavos: l.valorCentavos,
    data: dataLimpa,
    cobranca_id: cobLimpa,
    fatura: faturaLimpa,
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
    async conferirDia(
      contaEmissoraId: string,
      dia: string,
      linhas: LinhaExtratoSanitizada[],
    ): Promise<ResumoDiaConferencia> {
      return await com(async (sql) => {
        const rows = await sql`
          select privado.registrar_extrato_e_conferir_dia(
            ${contaEmissoraId},
            ${dia}::date,
            ${sql.json(linhas.map((l) => ({ ...l })))}
          ) as resumo
        `;
        const r = (rows[0]?.resumo ?? {}) as Record<string, unknown>;
        return {
          dia: String(r.dia ?? dia),
          linhas_total: Number(r.linhas_total ?? 0),
          linhas_novas: Number(r.linhas_novas ?? 0),
          diferencas_novas: Number(r.diferencas_novas ?? 0),
          alertas_novos: Number(r.alertas_novos ?? 0),
        };
      });
    },
    async registrarFalhaDia(
      contaEmissoraId: string,
      dia: string,
      motivo: MotivoFalhaConferencia,
    ): Promise<void> {
      await com(async (sql) => {
        await sql`
          select privado.registrar_falha_conferencia_dia(${contaEmissoraId}, ${dia}::date, ${motivo})
        `;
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

async function conferirCarteira(
  asaas: ClienteAsaas,
  sql: SqlClient,
  esperada: string,
): Promise<MotivoFalhaConferencia | null> {
  const r = await asaas.consultarCarteiras();
  if (r.tipo !== "ok") {
    if (r.http !== null && credencial(r.http)) {
      await sql.recusarCredencial(r.http);
      return "credencial_recusada";
    }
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
  if (!segredo) return json(503, { ok: false, erro: "servico_indisponivel" });
  if (!segredoAgendadorValido(req, segredo)) {
    return json(401, { ok: false, erro: "nao_autorizado" });
  }

  const desligado = () => json(200, { ok: true, desligado: true, dias_conferidos: 0 });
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

  let dias = diasPadraoBrasilia((deps.agora ?? (() => new Date()))());
  try {
    const texto = await req.text();
    if (texto.trim() !== "") {
      const corpo = JSON.parse(texto) as Record<string, unknown>;
      if (corpo.dias !== undefined) {
        if (
          !Array.isArray(corpo.dias) ||
          corpo.dias.length === 0 ||
          corpo.dias.length > MAX_DIAS_POR_RODADA ||
          !corpo.dias.every((d): d is string => typeof d === "string" && dataValida(d))
        ) {
          return json(400, { ok: false, erro: "dias_invalidos" });
        }
        dias = [...new Set(corpo.dias)].sort().reverse();
      }
    }
  } catch {
    return json(400, { ok: false, erro: "corpo_invalido" });
  }

  const sql = criarSqlClient(deps);

  const erroCarteira = await conferirCarteira(asaas, sql, carteiraEmissoraId);
  await sql.anotarCarteira(
    contaEmissoraId,
    erroCarteira === "credencial_recusada" ? "carteira_nao_conferida" : erroCarteira,
  );
  if (erroCarteira) {
    for (const dia of dias) {
      await sql.registrarFalhaDia(contaEmissoraId, dia, erroCarteira);
    }
    return json(200, {
      ok: true,
      desligado: false,
      dias_conferidos: 0,
      semLeitura: erroCarteira,
    });
  }

  const resultados: ResumoDiaConferencia[] = [];
  const pendentes: string[] = [];
  const semRegistro: string[] = [];
  let falhasSeguidas = 0;

  for (const dia of dias) {
    const r = await asaas.consultarExtrato("emissora", dia, dia);
    if (r.tipo === "ok") {
      falhasSeguidas = 0;
      const linhas = r.valor.map(sanitizarLinhaExtrato);
      try {
        resultados.push(await sql.conferirDia(contaEmissoraId, dia, linhas));
      } catch {
        // O erro do banco pode citar a linha recusada: não vai para log nem resposta.
        pendentes.push(dia);
        try {
          await sql.registrarFalhaDia(contaEmissoraId, dia, "gravacao_falhou");
        } catch {
          semRegistro.push(dia);
        }
      }
      continue;
    }

    pendentes.push(dia);
    if (r.http !== null && credencial(r.http)) {
      await sql.recusarCredencial(r.http);
      await sql.registrarFalhaDia(contaEmissoraId, dia, "credencial_recusada");
      break;
    }

    const motivo: MotivoFalhaConferencia =
      r.tipo === "indisponivel" && r.motivo === "resposta" && r.http === 200
        ? "extrato_incompleto"
        : "extrato_falhou";
    await sql.registrarFalhaDia(contaEmissoraId, dia, motivo);
    falhasSeguidas++;
    if (falhasSeguidas >= FALHAS_QUE_PARAM) {
      break;
    }
  }

  if (semRegistro.length > 0) {
    return json(500, {
      ok: false,
      erro: "falha_sem_registro",
      dias_conferidos: resultados.length,
      pendentes,
      semRegistro,
    });
  }

  return json(200, {
    ok: true,
    desligado: false,
    dias_conferidos: resultados.length,
    pendentes,
    resultados,
  });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
