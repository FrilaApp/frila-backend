// Edge Function excluir-conta (cartão OrS9gEfU).
//
// Obrigatória na App Store (5.1.1(v)).
// 1. Valida a confirmação explícita no corpo ({ confirmar: true }).
// 2. Valida o token JWT em auth/v1/user.
// 3. Executa a anonimização e cancelamento de turnos no Postgres via privado.excluir_conta(uuid).
// 4. Se veio o código do "Entrar com a Apple", revoga os tokens (ver apple.ts).
// 5. Apaga a credencial em auth.users via Admin API com service_role.

import postgres from "npm:postgres@3.4.4";
import { validarFormatoBearer } from "../_compartilhado/auth.ts";
import { comCors } from "../_compartilhado/cors.ts";
import { ConfigApple, identidadesApple, PRAZO_APPLE_MS, revogarApple } from "./apple.ts";

export interface Erro {
  code: string;
  message: string;
  details: string | null;
}

export interface SqlClient {
  // Registra o pedido de exclusão numa transação própria, antes de `query`. É chamada
  // separada de propósito: `privado.excluir_conta` roda inteira numa transação, e quando ela
  // volta atrás leva junto tudo que escreveu. Registrar dentro dela não deixaria rastro
  // nenhum (cartão SHUDSozj, RF25).
  registrarPedido: (userId: string) => Promise<void>;
  query: (userId: string) => Promise<{ dados: Record<string, unknown> }>;
}

export const TIMEOUT_PADRAO_MS = 10_000;

// Orçamento da função, com folga para a rede: Android e web desistem da chamada em 15 s (o iPhone,
// em 60 s). A exclusão vem primeiro: dele sai a reserva da Admin API, e a Apple só usa a sobra.
export const ORCAMENTO_MS = 12_000;

export interface HandlerDeps {
  // Lista de origens aceitas pelo CORS; ausente, vale CORS_ORIGENS_PERMITIDAS do ambiente.
  origensCors?: string;
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  supabaseUrl?: string;
  anonKey?: string;
  serviceRoleKey?: string;
  dbUrl?: string;
  timeoutMs?: number;
  apple?: ConfigApple;
  prazoAppleMs?: number;
  orcamentoMs?: number;
}

function resposta(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function obterVariavel(nome: string, injetada?: string): string {
  const valor = (injetada ?? Deno.env.get(nome))?.trim();
  if (!valor) {
    throw new Error(`${nome} é obrigatório e deve estar configurado no ambiente.`);
  }
  return valor;
}

export function tratarErroBanco(err: unknown): Response {
  const erroPg = err as { code?: string; message?: string; detail?: string };
  if (erroPg?.code === "PGRST" && erroPg.message) {
    try {
      const corpoErro = JSON.parse(erroPg.message) as Erro;
      let status = 400;
      if (erroPg.detail) {
        try {
          const detailObj = JSON.parse(erroPg.detail) as { status?: number };
          if (typeof detailObj.status === "number") {
            status = detailObj.status;
          }
        } catch {
          // Mantém 400 se o JSON do detail não contiver status numérico
        }
      }
      return resposta(status, corpoErro);
    } catch {
      // Mensagem não é JSON: trata como erro interno sem ecoar texto cru do banco (RN15 / AUDITORIA-EDGE-SEG.md)
      console.error("excluir-conta: erro interno ao executar operacao no banco");
      return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
    }
  }
  console.error("excluir-conta: erro interno ao executar operacao no banco");
  return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
}

function criarSqlClient(deps?: HandlerDeps): SqlClient {
  if (deps?.sqlClient) {
    return deps.sqlClient;
  }
  const dbUrl = obterVariavel("SUPABASE_DB_URL", deps?.dbUrl);
  return {
    // Conexão própria, e portanto transação própria: é isso que faz o registro sobreviver ao
    // rollback da exclusão. Se as duas chamadas dividissem a transação, o rastro voltaria
    // atrás com ela e nada teria mudado.
    async registrarPedido(id: string) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        await sql`
          select privado.registrar_pedido_de_exclusao(${id}::uuid)
        `;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async query(id: string) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.excluir_conta(${id}::uuid) as dados
        `;
        return { dados: (res[0]?.dados ?? {}) as Record<string, unknown> };
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
  };
}

export function handler(req: Request, deps?: HandlerDeps): Promise<Response> {
  return comCors(req, deps?.origensCors, () => tratar(req, deps));
}

async function tratar(req: Request, deps?: HandlerDeps): Promise<Response> {
  const inicio = performance.now();
  if (req.method !== "POST") {
    return resposta(405, { code: "metodo_nao_permitido", message: "metodo_nao_permitido", details: null });
  }

  const autorizacao = req.headers.get("Authorization") ?? "";
  if (!validarFormatoBearer(autorizacao)) {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }

  let corpo: { confirmar?: unknown; apple_authorization_code?: unknown; apple_origem?: unknown };
  try {
    corpo = await req.json();
  } catch {
    return resposta(422, { code: "campo_obrigatorio", message: "campo_obrigatorio", details: "confirmar" });
  }
  if (corpo?.confirmar !== true) {
    return resposta(422, { code: "campo_obrigatorio", message: "campo_obrigatorio", details: "confirmar" });
  }

  const fetchFn = deps?.fetchFn ?? fetch;
  const timeoutMs = deps?.timeoutMs ?? TIMEOUT_PADRAO_MS;
  const origem = obterVariavel("SUPABASE_URL", deps?.supabaseUrl);
  const anon = obterVariavel("SUPABASE_ANON_KEY", deps?.anonKey);
  const serviceRole = obterVariavel("SUPABASE_SERVICE_ROLE_KEY", deps?.serviceRoleKey);
  const sqlClient = criarSqlClient(deps);

  // 1. Valida o token e obtém identidade do usuário no Supabase Auth
  let usuarioRes: Response;
  try {
    usuarioRes = await fetchFn(`${origem}/auth/v1/user`, {
      headers: {
        apikey: anon,
        Authorization: autorizacao,
        "Content-Type": "application/json",
      },
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (_err) {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  if (!usuarioRes.ok) {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }

  // As identidades são lidas aqui, antes de a conta ser anonimizada ou apagada.
  let usuario: { id?: unknown; identities?: unknown };
  try {
    usuario = (await usuarioRes.json()) as { id?: unknown; identities?: unknown };
  } catch {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  if (typeof usuario.id !== "string") {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }
  const userId = usuario.id;

  // 2. Registra o pedido antes de tentar a exclusão, em transação própria.
  //
  // Falha fechado: sem conseguir registrar, a exclusão não é tentada. Excluir sem rastro é
  // exatamente o defeito que o cartão SHUDSozj conserta, e trocá-lo por "excluiu e ninguém
  // soube" seria manter o problema com outra aparência. O titular pode repetir a chamada; o
  // registro é idempotente por conta.
  try {
    await sqlClient.registrarPedido(userId);
  } catch {
    return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
  }

  // 3. Executa privado.excluir_conta(userId) no banco através do cliente unificado
  let dadosExclusao: Record<string, unknown>;
  try {
    const res = await sqlClient.query(userId);
    dadosExclusao = res.dados;
  } catch (err: unknown) {
    return tratarErroBanco(err);
  }

  // 4. Desfaz a ligação com a Apple. Vem depois da anonimização, que é o ponto sem volta: exclusão
  // recusada (409) não gasta o código nem revoga. Vem antes da Admin API para que uma falha nela não
  // deixe a autorização de pé. Nunca lança e tem prazo curto (ver apple.ts).
  //
  // O prazo da Apple é o que sobra do orçamento depois do que já passou e da reserva da Admin API.
  const sobraMs = (deps?.orcamentoMs ?? ORCAMENTO_MS) - (performance.now() - inicio) - timeoutMs;
  await revogarApple(
    {
      codigo: corpo.apple_authorization_code,
      origem: corpo.apple_origem,
      identidades: identidadesApple(usuario.identities),
    },
    { fetchFn, config: deps?.apple, prazoMs: Math.floor(Math.min(deps?.prazoAppleMs ?? PRAZO_APPLE_MS, sobraMs)) },
  );

  // 5. Remove credencial do auth.users via Admin API usando service_role
  let deleteRes: Response;
  try {
    deleteRes = await fetchFn(`${origem}/auth/v1/admin/users/${encodeURIComponent(userId)}`, {
      method: "DELETE",
      headers: {
        apikey: serviceRole,
        Authorization: `Bearer ${serviceRole}`,
      },
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (_err) {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  if (!deleteRes.ok) {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  return resposta(202, dadosExclusao);
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    return await handler(req);
  });
}
