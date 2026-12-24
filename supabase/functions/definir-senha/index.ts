// Edge Function: POST /functions/v1/definir-senha
//
// Define ou altera a senha na sessão ativa (via PUT /auth/v1/user), limpa a trava server-authoritative
// `privado.contas_senha_pendente` e revoga dispositivos confiáveis / outras sessões ativas.
//
// O Auth pode gravar a senha e a resposta não chegar (prazo vencido, rede, 5xx). Por isso a troca é aberta no banco antes do PUT
// (`privado.abrir_troca_de_senha`), com a impressão da senha daquele momento. Sem resposta:
//   - se a senha não mudou desde o começo deste pedido, responde 503 e deixa a troca aberta;
//   - se mudou, a mudança pode ser de outro pedido. A função pergunta ao Auth com o mesmo PUT: só conclui se ele aceitar a
//     senha ou disser que ela já é a atual (`same_password`).
// O pedido seguinte com a mesma senha também recebe `same_password` e conclui o que faltou.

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

export interface TrocaAberta {
  /** Impressão da senha no começo deste pedido. */
  impressao: string;
  /** Falso quando a troca já estava aberta por um pedido anterior sem desfecho. */
  abertaAgora: boolean;
}

export interface DefinirSenhaDb {
  verificarSessaoOnline(usuarioId: string, sessionId: string | null): Promise<boolean>;
  /** Guarda a impressão da senha de agora, antes de pedir a troca ao Auth, e a devolve. */
  abrirTrocaDeSenha(usuarioId: string): Promise<TrocaAberta>;
  /** Fecha a troca que este pedido abriu, quando o Auth recusou de vez. */
  desistirDaTrocaDeSenha(usuarioId: string, impressao: string): Promise<void>;
  /** A senha de agora já não é a da impressão. */
  senhaMudouDesde(usuarioId: string, impressao: string): Promise<boolean>;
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
      const [row] = await sql`select privado.abrir_troca_de_senha(${usuarioId}::uuid) as res`;
      return { impressao: String(row.res.impressao), abertaAgora: row.res.aberta_agora === true };
    },
    async desistirDaTrocaDeSenha(usuarioId, impressao) {
      await sql`select privado.desistir_da_troca_de_senha(${usuarioId}::uuid, ${impressao})`;
    },
    async senhaMudouDesde(usuarioId, impressao) {
      const [row] = await sql`select privado.senha_mudou_desde(${usuarioId}::uuid, ${impressao}) as mudou`;
      return row?.mudou === true;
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

/** A resposta do banco, ou `null` quando ele não respondeu. */
async function ouNulo<T>(consulta: () => Promise<T>): Promise<T | null> {
  try {
    return await consulta();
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

    // Sem a troca aberta, um PUT sem resposta não poderia ser concluído depois: melhor não pedir.
    const troca = await ouNulo(() => db.abrirTrocaDeSenha(user.id!));
    if (!troca) return tentarDeNovo();

    const pedirAoAuth = async (): Promise<Response | null> => {
      try {
        const res = await fetchFn(`${supabaseUrl}/auth/v1/user`, {
          method: "PUT",
          headers: {
            "Content-Type": "application/json",
            "Authorization": `Bearer ${accessToken}`,
            "apikey": anonKey,
          },
          body: JSON.stringify({ password: novaSenha }),
          signal: AbortSignal.timeout(timeoutMs),
        });
        return res.status >= 500 ? null : res;
      } catch {
        return null;
      }
    };
    // Recusa definitiva: fecha a troca deste pedido. A de um pedido anterior fica, porque a senha dele ainda pode ter entrado.
    const recusar = async (resposta: Response): Promise<Response> => {
      if (troca.abertaAgora) await ouNulo(() => db.desistirDaTrocaDeSenha(user.id!, troca.impressao));
      return resposta;
    };

    let resPut = await pedirAoAuth();
    const semDesfecho = !resPut;
    if (!resPut) {
      if (!await ouNulo(() => db.senhaMudouDesde(user.id!, troca.impressao))) return tentarDeNovo();
      // A senha mudou, mas pode ter sido por outro pedido: só o Auth diz se é esta.
      resPut = await pedirAoAuth();
      if (!resPut) return tentarDeNovo();
    }

    if (!resPut.ok) {
      const bodyPut = await resPut.json().catch(() => ({})) as Record<string, unknown>;
      const code = String(bodyPut.error_code ?? bodyPut.code ?? "").toLowerCase();
      if (code === "same_password") {
        // A senha atual é a pedida. É recusa, menos quando ela entrou numa troca que ficou sem conclusão.
        const entrou = await ouNulo(() => db.senhaMudouNaTroca(user.id!));
        if (entrou === null) return tentarDeNovo();
        if (!entrou) return await recusar(recusa(422, "senha_igual", "nova_senha"));
      } else if (semDesfecho) {
        // O Auth recusou a pergunta, e não o pedido: o desfecho dele continua desconhecido.
        return tentarDeNovo();
      } else if (resPut.status === 429) {
        return await recusar(recusa(429, "limite_excedido"));
      } else if (code === "reauthentication_needed") {
        return await recusar(recusa(401, "reautenticacao_necessaria"));
      } else if (resPut.status === 401 || resPut.status === 403) {
        return await recusar(recusa(401, "nao_autenticado"));
      } else if (code === "weak_password") {
        return await recusar(recusa(422, "senha_fraca", "nova_senha"));
      } else {
        return await recusar(recusa(422, "campo_invalido", "nova_senha"));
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
