// Edge Function buscar-pix-cobranca (PR-10).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim" e configuração válida, zero chamadas externas.
//
// Regras:
// 1. A reivindicação é confirmada no Postgres antes do HTTP; nenhuma trava atravessa a chamada.
// 2. Só GET: nunca cria nem altera cobrança. Falha tenta de novo depois (5 s, 15 s, 30 s, 60 s).
// 3. 401/403 param a rodada e desligam a geração. Três falhas seguidas do provedor (429, 5xx, rede)
//    também param; 404 e outras recusas são problema daquela cobrança e não contam.
// 4. O código Pix nunca vai para resposta, log ou mensagem de erro. O erro do `postgres.js` leva os
//    parâmetros da consulta, por isso nenhuma exceção sai daqui.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import { type ClienteAsaas, criarClienteAsaas, ErroAsaasDesligado } from "../_compartilhado/asaas.ts";

export const LIMITE_PADRAO = 10;
export const LIMITE_MAXIMO = 50;
export const FALHAS_QUE_PARAM = 3;

export type ResultadoBusca = "guardado" | "falha" | "validade_passada" | "descartado" | "marca_vencida";

export interface BuscaReivindicada {
  cobranca_id: string;
  provedor_cobranca_id: string;
  marca: string;
}

export interface Conclusao {
  copiaECola?: string;
  validade?: string | null;
  credencialRecusada?: boolean;
}

export interface SqlClient {
  reivindicar: (contaEmissoraId: string) => Promise<BuscaReivindicada | null>;
  concluir: (busca: BuscaReivindicada, dados: Conclusao) => Promise<ResultadoBusca>;
}

export interface Dependencias {
  agendadorSecret?: string;
  lerEnv?: (nome: string) => string | undefined;
  clienteAsaas?: ClienteAsaas;
  sqlClient?: SqlClient;
  dbUrl?: string;
  fetch?: typeof fetch;
}

export function criarSqlClient(deps?: Dependencias): SqlClient {
  if (deps?.sqlClient) return deps.sqlClient;
  const ler = deps?.lerEnv ?? ((n: string) => Deno.env.get(n));
  const url = (deps?.dbUrl || ler("SUPABASE_DB_URL") || ler("DATABASE_URL"))?.trim();
  if (!url) {
    throw new Error("SUPABASE_DB_URL ou DATABASE_URL é obrigatório.");
  }

  const com = async <T>(fn: (sql: ReturnType<typeof postgres>) => Promise<T>): Promise<T> => {
    const sql = postgres(url, { max: 1, connect_timeout: 5 });
    try {
      return await fn(sql);
    } finally {
      await sql.end({ timeout: 2 });
    }
  };

  return {
    async reivindicar(contaEmissoraId) {
      return await com(async (sql) => {
        const [r] = await sql`
          select cobranca_id, provedor_cobranca_id, marca from privado.reivindicar_busca_pix(${contaEmissoraId})
        `;
        return r
          ? {
            cobranca_id: String(r.cobranca_id),
            provedor_cobranca_id: String(r.provedor_cobranca_id),
            marca: String(r.marca),
          }
          : null;
      });
    },
    async concluir(busca, dados) {
      return await com(async (sql) => {
        const [r] = await sql`
          select privado.concluir_busca_pix(
            ${busca.cobranca_id}::uuid,
            ${busca.marca}::uuid,
            ${dados.copiaECola ?? null},
            ${dados.validade ?? null},
            ${dados.credencialRecusada ?? false}::boolean
          ) as resultado
        `;
        return String(r.resultado) as ResultadoBusca;
      });
    },
  };
}

async function buscarUm(busca: BuscaReivindicada, asaas: ClienteAsaas) {
  try {
    return await asaas.consultarPixQrCode(busca.provedor_cobranca_id);
  } catch {
    return null;
  }
}

/** 429, 5xx e rede. Recusa de um pedido (404, 422) ou resposta ilegível é da cobrança, não do provedor. */
function provedorFalhou(l: Awaited<ReturnType<typeof buscarUm>>): boolean {
  return l?.tipo === "indisponivel" && (l.motivo !== "resposta" || l.http === 429 || (l.http ?? 0) >= 500);
}

function json(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } });
}

export async function handler(req: Request, deps: Dependencias = {}): Promise<Response> {
  if (req.method !== "POST") return json(405, { ok: false, erro: "metodo_nao_permitido" });

  const ler = deps.lerEnv ?? ((n: string) => Deno.env.get(n));
  const segredo = (deps.agendadorSecret ?? ler("AGENDADOR_SECRET"))?.trim();
  if (!segredo) return json(503, { ok: false, erro: "servico_indisponivel" });
  if (!segredoAgendadorValido(req, segredo)) return json(401, { ok: false, erro: "nao_autorizado" });

  const desligado = () => json(200, { ok: true, desligado: true, processados: 0 });
  const contaEmissoraId = ler("ASAAS_CONTA_EMISSORA_ID")?.trim();
  if (ler("ASAAS_LIGADO") !== "sim" || !contaEmissoraId) return desligado();
  let asaas: ClienteAsaas;
  try {
    asaas = deps.clienteAsaas ?? criarClienteAsaas(ler, { fetch: deps.fetch });
  } catch (e) {
    if (e instanceof ErroAsaasDesligado) return desligado();
    throw e;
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

  const resumo: Record<ResultadoBusca, number> = {
    guardado: 0,
    falha: 0,
    validade_passada: 0,
    descartado: 0,
    marca_vencida: 0,
  };
  let processados = 0;
  try {
    const sql = criarSqlClient(deps);
    let falhasSeguidas = 0;
    while (processados < limite) {
      const busca = await sql.reivindicar(contaEmissoraId);
      if (!busca) break;
      const leitura = await buscarUm(busca, asaas);
      const credencialRecusada = leitura?.tipo === "recusado" && (leitura.http === 401 || leitura.http === 403);
      const dados: Conclusao = leitura?.tipo === "ok"
        ? { copiaECola: leitura.valor.copiaECola, validade: leitura.valor.validade }
        : { credencialRecusada };
      resumo[await sql.concluir(busca, dados)]++;
      processados++;
      if (leitura?.tipo === "ok") falhasSeguidas = 0;
      else if (provedorFalhou(leitura)) falhasSeguidas++;
      if (credencialRecusada || falhasSeguidas >= FALHAS_QUE_PARAM) break;
    }
  } catch {
    return json(500, { ok: false, erro: "falha_interna", processados });
  }

  return json(200, { ok: true, desligado: false, processados, resumo });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
