// Edge Function: POST /functions/v1/definir-senha
//
// Define ou altera a senha na sessão ativa (via PUT /auth/v1/user), limpa a trava server-authoritative
// `privado.contas_senha_pendente` e revoga dispositivos confiáveis / outras sessões ativas.
//
// O Auth pode gravar a senha e a resposta não chegar (prazo vencido, rede, 5xx). Por isso a troca é aberta no banco antes do PUT
// (`privado.abrir_troca_de_senha`). Sem resposta, a função confere se a senha mudou: se mudou, conclui; se não dá para saber,
// responde 503 e deixa a troca aberta. O pedido seguinte com a mesma senha recebe `same_password` do Auth e conclui o que faltou.

import postgres from "npm:postgres@3.4.4";
import { extrairBearerToken } from "../_compartilhado/auth.ts";
import { comCors } from "../_compartilhado/cors.ts";
import {
  extrairSessionIdDoJwt,
  hashTokenDispositivo,
  recusa,
  renovarSessaoGoTrue,
  responderJson,
  TIMEOUT_AUTH_MS,
} from "../_compartilhado/dispositivo_auth.ts";

export interface DefinirSenhaDb {
  verificarSessaoOnline(usuarioId: string, sessionId: string | null): Promise<boolean>;
  /** Guarda a impressão da senha de agora, antes de pedir a troca ao Auth. */
  abrirTrocaDeSenha(usuarioId: string): Promise<void>;
  /** A senha de agora já não é a de antes da troca aberta. */
  senhaMudouNaTroca(usuarioId: string): Promise<boolean>;
  concluirDefinicaoSenha(
    usuarioId: string,
    sessionId: string | null,
    manterTokenHash: string | null,
  ): Promise<{ dispositivos_revogados: number }>;
}

export interface DefinirSenhaDeps {
  fetchFn?: typeof fetch;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
  pepper?: string;
  db?: DefinirSenhaDb;
  /** Prazo de cada chamada a `/auth/v1/user`; padrão `TIMEOUT_AUTH_MS`. */
  timeoutMs?: number;
}

function criarDbSql(dbUrl: string): DefinirSenhaDb & { fechar(): Promise<void> } {
  const sql = postgres(dbUrl, { max: 1, connect_timeout: 5, idle_timeout: 10 });
  return {
    async verificarSessaoOnline(usuarioId, sessionId) {
      const [row] = await sql`
        select privado.verificar_sessao_dispositivo_online(${usuarioId}::uuid, ${sessionId}::uuid) as permitido
      `;
      return Boolean(row?.permitido);
    },
    async abrirTrocaDeSenha(usuarioId) {
      await sql`select privado.abrir_troca_de_senha(${usuarioId}::uuid)`;
    },
    async senhaMudouNaTroca(usuarioId) {
      const [row] = await sql`select privado.senha_mudou_na_troca(${usuarioId}::uuid) as mudou`;
      return row?.mudou === true;
    },
    async concluirDefinicaoSenha(usuarioId, sessionId, manterTokenHash) {
      const [row] = await sql`
        select privado.concluir_definicao_senha(
          ${usuarioId}::uuid,
          ${sessionId}::uuid,
          ${manterTokenHash}
        ) as res
      `;
      return { dispositivos_revogados: Number(row?.res?.dispositivos_revogados ?? 0) };
    },
    async fechar() {
      await sql.end({ timeout: 2 }).catch(() => {});
    },
  };
}

/** Se a senha entrou na troca aberta; `null` quando o banco não respondeu. */
async function senhaEntrou(db: DefinirSenhaDb, usuarioId: string): Promise<boolean | null> {
  try {
    return await db.senhaMudouNaTroca(usuarioId);
  } catch {
    return null;
  }
}

/** 503 do contrato, com o convite a repetir o mesmo pedido. */
function tentarDeNovo(): Response {
  const res = recusa(503, "indisponivel");
  res.headers.set("Retry-After", "5");
  return res;
}

export async function tratarDefinirSenha(req: Request, deps: DefinirSenhaDeps = {}): Promise<Response> {
  if (req.method !== "POST") return recusa(405, "metodo_nao_permitido");

  const accessToken = extrairBearerToken(req.headers.get("Authorization"));
  if (!accessToken) return recusa(401, "nao_autenticado");

  let corpo: Record<string, unknown>;
  try {
    const parsed = await req.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return recusa(422, "campo_invalido", "corpo");
    }
    corpo = parsed as Record<string, unknown>;
  } catch {
    return recusa(422, "campo_invalido", "corpo");
  }

  // Contrato: `nova_senha` é obrigatória (`campo_obrigatorio`); presente e com menos de 8 caracteres é `senha_fraca`.
  if (corpo.nova_senha === undefined || corpo.nova_senha === null) {
    return recusa(422, "campo_obrigatorio", "nova_senha");
  }
  // `nova_senha` é `type: string` no contrato: número, lista, booleano e objeto são `campo_invalido`, não `senha_fraca`.
  if (typeof corpo.nova_senha !== "string") {
    return recusa(422, "campo_invalido", "nova_senha");
  }
  const novaSenha = corpo.nova_senha;
  if (novaSenha.length < 8) {
    return recusa(422, "senha_fraca", "nova_senha");
  }

  const manterDispositivoAtual = corpo.manter_dispositivo_atual === true;
  const deviceTokenAtual = typeof corpo.device_token_atual === "string" && corpo.device_token_atual.trim().length > 0
    ? corpo.device_token_atual.trim()
    : null;
  const refreshToken = typeof corpo.refresh_token === "string" && corpo.refresh_token.trim().length > 0
    ? corpo.refresh_token.trim()
    : null;

  const fetchFn = deps.fetchFn ?? fetch;
  const timeoutMs = deps.timeoutMs ?? TIMEOUT_AUTH_MS;
  const supabaseUrl = (deps.supabaseUrl ?? Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
  const anonKey = deps.anonKey ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const pepper = deps.pepper ?? Deno.env.get("DISPOSITIVO_TOKEN_PEPPER") ?? "";
  const dbUrl = deps.dbUrl ?? Deno.env.get("SUPABASE_DB_URL") ?? "";

  if (!supabaseUrl || !anonKey || (!deps.db && !dbUrl)) {
    return recusa(503, "indisponivel");
  }
  // Fail-closed: manter_dispositivo_atual sem DISPOSITIVO_TOKEN_PEPPER nunca degrada para revogar o token atual.
  if (manterDispositivoAtual && !pepper) {
    return recusa(503, "indisponivel");
  }

  // Confirma identidade e guarda online de dispositivo_verificado ANTES de alterar senha no GoTrue.
  // Falha de rede (ou timeout) aqui responde como o 5xx logo abaixo: 503 indisponivel, sem lançar.
  let resUser: Response;
  try {
    resUser = await fetchFn(`${supabaseUrl}/auth/v1/user`, {
      method: "GET",
      headers: {
        "Authorization": `Bearer ${accessToken}`,
        "apikey": anonKey,
      },
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch {
    return recusa(503, "indisponivel");
  }
  if (resUser.status === 429) return recusa(429, "limite_excedido");
  if (resUser.status >= 500) return recusa(503, "indisponivel");
  if (!resUser.ok) return recusa(401, "nao_autenticado");

  const user = await resUser.json().catch(() => null) as { id?: string } | null;
  if (!user?.id) return recusa(401, "nao_autenticado");

  const sessionId = extrairSessionIdDoJwt(accessToken);
  const sqlDb = deps.db ? null : criarDbSql(dbUrl);
  const db: DefinirSenhaDb = deps.db ?? sqlDb!;

  try {
    const sessaoOk = await db.verificarSessaoOnline(user.id, sessionId);
    if (!sessaoOk) {
      return recusa(401, "dispositivo_nao_verificado");
    }

    try {
      await db.abrirTrocaDeSenha(user.id);
    } catch {
      // Sem a troca aberta, um PUT sem resposta não poderia ser concluído depois: melhor não pedir.
      return tentarDeNovo();
    }

    let resPut: Response | null;
    try {
      resPut = await fetchFn(`${supabaseUrl}/auth/v1/user`, {
        method: "PUT",
        headers: {
          "Content-Type": "application/json",
          "Authorization": `Bearer ${accessToken}`,
          "apikey": anonKey,
        },
        body: JSON.stringify({ password: novaSenha }),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch {
      resPut = null;
    }

    if (resPut?.status === 429) return recusa(429, "limite_excedido");
    if (!resPut || resPut.status >= 500) {
      // Sem desfecho: a senha pode ter entrado ou não.
      if (!await senhaEntrou(db, user.id)) return tentarDeNovo();
    } else if (!resPut.ok) {
      const bodyPut = await resPut.json().catch(() => ({})) as Record<string, unknown>;
      const code = String(bodyPut.error_code ?? bodyPut.code ?? "").toLowerCase();
      if (code === "reauthentication_needed") return recusa(401, "reautenticacao_necessaria");
      if (resPut.status === 401 || resPut.status === 403) return recusa(401, "nao_autenticado");
      if (code === "same_password") {
        // A mesma senha é recusa, menos quando ela entrou numa troca que ficou sem conclusão.
        const entrou = await senhaEntrou(db, user.id);
        if (entrou === null) return tentarDeNovo();
        if (!entrou) return recusa(422, "senha_igual", "nova_senha");
      } else if (code === "weak_password") {
        return recusa(422, "senha_fraca", "nova_senha");
      } else {
        return recusa(422, "campo_invalido", "nova_senha");
      }
    }

    const manterTokenHash = manterDispositivoAtual && deviceTokenAtual && pepper
      ? await hashTokenDispositivo(deviceTokenAtual, pepper)
      : null;

    let resDb: { dispositivos_revogados: number };
    try {
      resDb = await db.concluirDefinicaoSenha(user.id, sessionId, manterTokenHash);
    } catch {
      // A senha entrou e o resto não: a troca segue aberta, e o próximo pedido conclui.
      return tentarDeNovo();
    }

    // Opcionalmente renova a sessão para já entregar o JWT com precisa_definir_senha = false.
    // Daqui em diante a troca está concluída: se a renovação falhar, a resposta é a mesma, sem a sessão.
    const comPrazo: typeof fetch = (url, init) => fetchFn(url, { ...init, signal: AbortSignal.timeout(timeoutMs) });
    const sessaoRenovada = refreshToken
      ? await renovarSessaoGoTrue(supabaseUrl, anonKey, refreshToken, comPrazo).catch(() => null)
      : null;

    return responderJson(200, {
      ok: true,
      precisa_definir_senha: false,
      dispositivos_revogados: resDb.dispositivos_revogados,
      sessao: sessaoRenovada,
    });
  } finally {
    await sqlDb?.fechar();
  }
}

if (import.meta.main) {
  Deno.serve((req) => comCors(req, undefined, () => tratarDefinirSenha(req)));
}
