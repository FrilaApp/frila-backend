// Edge Function exportar-meus-dados (cartão nUpPFCpM · US25, RF25, RNF08, UC16,
// LGPD art. 18).
//
// Devolve o JSON **no corpo da resposta**, e não um link. O contrato explica por quê: um
// link é mais um lugar onde o dado pessoal fica em repouso, com prazo de validade que
// alguém precisa lembrar de configurar. O corpo da resposta morre com a conexão.
//
//   1. Valida o token no `auth/v1/user` e pega a identidade dali — não do corpo, que é
//      do cliente, nem do `sub` decodificado sem conferir a assinatura.
//   2. Chama `privado.meus_dados(uuid)`, que é `stable` e portanto incapaz de escrever, e lê ao lado dela
//      os registros da entrada na conta (`aparelhos_lembrados` e `pedidos_de_confirmacao`).
//   3. Devolve com `Cache-Control: no-store`.
//
// ── Por que ela não guarda nada, e como isso é verificável ───────────────────
//
// Não há bucket, não há tabela de pedidos, não há arquivo temporário e não há log do
// corpo. O único `console.error` desta função escreve uma constante — nunca o erro do
// banco, que pode trazer dado de linha (RN15). O `no-store` fecha a última porta: sem
// ele, um proxy entre o app e o Supabase poderia guardar a resposta inteira em disco.
//
// ── A conta que o token conhece e o banco não ────────────────────────────────
//
// Token válido de quem nunca chamou `criar_conta` não tem linha em `usuario`. O contrato
// declara só 200 e 401 para esta rota, e nenhum dos dois serve: 200 exigiria `conta`, que
// é obrigatória e não existe, e 401 diria que o token é inválido quando ele não é.
// Responde `404 nao_encontrado`, que é o que toda RPC deste contrato responde para o
// mesmo caso. A lacuna está registrada no PR: é o contrato que precisa declarar o 404.

import postgres from "npm:postgres@3.4.4";
import { extrairBearerToken, validarFormatoBearer } from "../_compartilhado/auth.ts";
import { comCors } from "../_compartilhado/cors.ts";
import { extrairSessionIdDoJwt } from "../_compartilhado/dispositivo_auth.ts";

export interface Erro {
  code: string;
  message: string;
  details: string | null;
}

export interface SqlClient {
  verificarSessaoOnline: (userId: string, sessionId: string | null) => Promise<boolean>;
  meusDados: (userId: string) => Promise<Record<string, unknown> | null>;
}

export interface HandlerDeps {
  // Lista de origens aceitas pelo CORS; ausente, vale CORS_ORIGENS_PERMITIDAS do ambiente.
  origensCors?: string;
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
}

function resposta(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: {
      "Content-Type": "application/json",
      // O corpo é o dado pessoal inteiro do titular. Nenhum intermediário guarda cópia.
      "Cache-Control": "no-store",
    },
  });
}

function erro(status: number, code: string, details: string | null = null): Response {
  return resposta(status, { code, message: code, details } satisfies Erro);
}

function obterVariavel(nome: string, injetada?: string): string {
  const valor = (injetada ?? Deno.env.get(nome))?.trim();
  if (!valor) {
    throw new Error(`${nome} é obrigatório e deve estar configurado no ambiente.`);
  }
  return valor;
}

export function criarSqlClient(deps?: HandlerDeps): SqlClient {
  if (deps?.sqlClient) return deps.sqlClient;
  const dbUrl = obterVariavel("SUPABASE_DB_URL", deps?.dbUrl);
  return {
    async verificarSessaoOnline(userId: string, sessionId: string | null) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.verificar_sessao_dispositivo_online(${userId}::uuid, ${sessionId}::uuid) as permitido
        `;
        return Boolean(res[0]?.permitido);
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async meusDados(userId: string) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        // As colunas são escolhidas uma a uma: `token_hash`, `email_hash` e os ids não saem (contrato 0.2.127).
        const res = await sql`
          select privado.meus_dados(${userId}::uuid) as dados,
                 (select coalesce(jsonb_agg(jsonb_build_object(
                           'plataforma',    d.plataforma,
                           'criado_em',     d.criado_em,
                           'ultimo_uso_em', d.ultimo_uso_em,
                           'expira_em',     d.expira_em,
                           'revogado_em',   d.revogado_em) order by d.criado_em, d.id), '[]'::jsonb)
                    from privado.dispositivos_confiaveis d
                   where d.usuario_id = ${userId}::uuid) as aparelhos_lembrados,
                 (select coalesce(jsonb_agg(jsonb_build_object(
                           'email',             p.email_normalizado,
                           'plataforma',        p.plataforma,
                           'tentativas',        p.tentativas,
                           'reenvios',          p.reenvios,
                           'criado_em',         p.criado_em,
                           'ultimo_reenvio_em', p.ultimo_reenvio_em,
                           'expira_em',         p.expira_em,
                           'usado_em',          p.usado_em) order by p.criado_em, p.id), '[]'::jsonb)
                    from privado.desafios_dispositivo p
                   where p.usuario_id = ${userId}::uuid) as pedidos_de_confirmacao
        `;
        const { dados, aparelhos_lembrados, pedidos_de_confirmacao } = res[0];
        return dados ? { ...dados, aparelhos_lembrados, pedidos_de_confirmacao } : null;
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
  if (req.method !== "POST") {
    return erro(405, "metodo_nao_permitido");
  }

  const autorizacao = req.headers.get("Authorization") ?? "";
  if (!validarFormatoBearer(autorizacao)) {
    return erro(401, "nao_autenticado");
  }

  const fetchFn = deps?.fetchFn ?? fetch;
  const origem = obterVariavel("SUPABASE_URL", deps?.supabaseUrl);
  const anon = obterVariavel("SUPABASE_ANON_KEY", deps?.anonKey);

  // A identidade vem do Supabase Auth, e não de um `sub` lido do token sem conferir a
  // assinatura: quem exporta dado pessoal não adivinha de quem ele é.
  let usuarioRes: Response;
  try {
    usuarioRes = await fetchFn(`${origem}/auth/v1/user`, {
      headers: {
        apikey: anon,
        Authorization: autorizacao,
        "Content-Type": "application/json",
      },
    });
  } catch {
    // Auth inalcançável não é token inválido: 401 desloga a pessoa, 502 pede para tentar de novo.
    console.error("exportar-meus-dados: Auth inalcancavel");
    return erro(502, "erro_interno");
  }
  if (usuarioRes.status >= 500) {
    console.error("exportar-meus-dados: Auth indisponivel");
    return erro(502, "erro_interno");
  }
  if (!usuarioRes.ok) {
    return erro(401, "nao_autenticado");
  }

  const usuario = (await usuarioRes.json()) as { id?: unknown };
  if (typeof usuario.id !== "string") {
    return erro(401, "nao_autenticado");
  }

  const sqlClient = criarSqlClient(deps);
  const accessToken = extrairBearerToken(autorizacao);
  const sessionId = accessToken ? extrairSessionIdDoJwt(accessToken) : null;

  let sessaoOk: boolean;
  try {
    sessaoOk = await sqlClient.verificarSessaoOnline(usuario.id, sessionId);
  } catch {
    // Sem o erro no log: a mensagem do Postgres pode trazer conteúdo de linha (RN15).
    console.error("exportar-meus-dados: falha ao verificar sessao");
    return erro(500, "erro_interno");
  }
  if (!sessaoOk) {
    return erro(401, "dispositivo_nao_verificado");
  }

  let dados: Record<string, unknown> | null;
  try {
    dados = await sqlClient.meusDados(usuario.id);
  } catch {
    // Sem o erro no log: a mensagem do Postgres pode trazer conteúdo de linha (RN15).
    console.error("exportar-meus-dados: falha ao colher os dados");
    return erro(500, "erro_interno");
  }

  if (dados === null) {
    return erro(404, "nao_encontrado");
  }

  return resposta(200, dados);
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => await handler(req));
}
