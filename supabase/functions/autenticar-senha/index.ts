// Edge Function: POST /functions/v1/autenticar-senha
//
// Login habitual por senha com verificação server-side de dispositivo confiável (30 dias).
// - Valida credenciais no GoTrue; qualquer 4xx de credencial vira `401 credenciais_invalidas` (anti-enumeração).
// - Se `device_token` for válido no relógio do Postgres (`expira_em > now()` e `revogado_em IS NULL` para o mesmo `usuario_id`),
//   registra `session_id` em `privado.sessoes_verificadas`, renova o JWT via `grant_type=refresh_token` para o
//   `custom_access_token_hook` emitir `dispositivo_verificado = true` e devolve `{ status: "autenticado", sessao, ... }`.
// - Caso contrário, revoga APENAS a sessão provisória (`scope=local` + fallback pontual por `session_id`),
//   cria desafio de 10 minutos em `privado.desafios_dispositivo` (persistindo `email_normalizado` server-side),
//   dispara OTP com `create_user: false` e devolve `{ status: "desafio_otp", desafio_id, expira_em, descartar_device_token }`.

import postgres from "npm:postgres@3.4.4";
import { comCors } from "../_compartilhado/cors.ts";
import { normalizarDocumentoDeTeste, normalizarDocumentoFiscal } from "../_compartilhado/documento.ts";
import {
  ehPlataformaValida,
  extrairSessionIdDoJwt,
  hashSha256Hex,
  hashTokenDispositivo,
  normalizarEmail,
  type OpcoesIpVisitante,
  type PlataformaAuth,
  recusa,
  renovarSessaoGoTrue,
  resolverIpParaRateLimit,
  responderJson,
  revogarSessaoLocalGoTrue,
  validarSessaoGoTrue,
} from "../_compartilhado/dispositivo_auth.ts";

export interface AutenticarSenhaDb {
  consumirRateLimit(chave: string, limite: number, janelaSegundos: number): Promise<boolean>;
  resolverCandidatasDocumento?(documento: string, ipHash: string): Promise<{
    status: number;
    code?: string;
    details?: string;
    candidatas?: Array<{ usuario_id: string; email: string }>;
  }>;
  /** Diz se um número reservado está na lista de teste do banco. */
  documentoDeTesteAceito?(documento: string): Promise<boolean>;
  validarEMarcarDispositivo(usuarioId: string, sessionId: string | null, tokenHash: string): Promise<{
    valido: boolean;
    expira_em?: string;
    precisa_definir_senha?: boolean;
  }>;
  criarDesafio(usuarioId: string, email: string, emailHash: string, plataforma: PlataformaAuth): Promise<{
    desafio_id: string;
    expira_em: string;
    cooldown_segundos?: number;
  }>;
  revogarSessaoPontual(sessionId: string | null, usuarioId: string): Promise<void>;
}

export interface AutenticarSenhaDeps {
  fetchFn?: typeof fetch;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
  pepper?: string;
  origensCors?: string;
  opcoesIp?: OpcoesIpVisitante;
  db?: AutenticarSenhaDb;
  /** Relógio monotônico e espera injetáveis para provar o piso anti-enumeração em testes. */
  agoraMonotonicaMs?: () => number;
  esperar?: (milissegundos: number) => Promise<void>;
  criarSinalTimeout?: (milissegundos: number) => AbortSignal;
}

// [HIP] Piso inicial aproximando cinco verificações sequenciais de senha; medir p50/p95
// com GoTrue em frila-dev (HUM-01) antes de considerar qualquer ajuste.
export const PISO_LOGIN_DOCUMENTO_MS = 1_000;
export const TIMEOUT_GOTRUE_CHAMADA_DOCUMENTO_MS = 2_500;
export const ORCAMENTO_GOTRUE_DOCUMENTO_MS = 6_000;

// Oito segundos por comando, como nas RPCs: abaixo do tempo em que o banco registra comando lento com os valores.
export const OPCOES_DO_BANCO = { max: 1, connect_timeout: 5, idle_timeout: 10, connection: { statement_timeout: 8_000 } };

function criarDbSql(dbUrl: string): AutenticarSenhaDb & { fechar(): Promise<void> } {
  const sql = postgres(dbUrl, OPCOES_DO_BANCO);
  return {
    async consumirRateLimit(chave, limite, janelaSegundos) {
      const [row] = await sql`select privado.consumir_rate_limit_auth(${chave}, ${limite}, ${janelaSegundos}) as permitido`;
      return Boolean(row?.permitido);
    },
    async resolverCandidatasDocumento(documento, ipHash) {
      const [row] = await sql`select privado.resolver_login_por_documento(${documento}, ${ipHash}) as res`;
      return row.res as {
        status: number;
        code?: string;
        details?: string;
        candidatas?: Array<{ usuario_id: string; email: string }>;
      };
    },
    async documentoDeTesteAceito(documento) {
      const [row] = await sql`select privado.documento_aceito(${documento}) as aceito`;
      return Boolean(row?.aceito);
    },
    async validarEMarcarDispositivo(usuarioId, sessionId, tokenHash) {
      const [row] = await sql`select privado.validar_e_marcar_dispositivo(${usuarioId}::uuid, ${sessionId}::uuid, ${tokenHash}) as res`;
      return (row?.res ?? { valido: false }) as { valido: boolean; expira_em?: string; precisa_definir_senha?: boolean };
    },
    async criarDesafio(usuarioId, email, emailHash, plataforma) {
      const [row] = await sql`select privado.criar_desafio_dispositivo(${usuarioId}::uuid, ${email}, ${emailHash}, ${plataforma}) as res`;
      return row.res as { desafio_id: string; expira_em: string; cooldown_segundos?: number };
    },
    async revogarSessaoPontual(sessionId, usuarioId) {
      if (!sessionId) return;
      await sql`select privado.revogar_sessao_pontual(${sessionId}::uuid, ${usuarioId}::uuid)`;
    },
    async fechar() {
      await sql.end({ timeout: 2 }).catch(() => {});
    },
  };
}

// O número reservado só segue se estiver na lista. Qualquer falha nesta pergunta vale como fora dela.
async function documentoDeTesteNaLista(valor: unknown, deps: AutenticarSenhaDeps): Promise<string | null> {
  const documento = normalizarDocumentoDeTeste(valor);
  if (!documento) return null;
  const dbUrl = deps.dbUrl ?? Deno.env.get("SUPABASE_DB_URL") ?? "";
  if (!deps.db && !dbUrl) return null;
  const sqlDb = deps.db ? null : criarDbSql(dbUrl);
  try {
    return await (deps.db ?? sqlDb!).documentoDeTesteAceito?.(documento) ? documento : null;
  } catch {
    return null;
  } finally {
    await sqlDb?.fechar();
  }
}

export async function tratarAutenticarSenha(req: Request, deps: AutenticarSenhaDeps = {}): Promise<Response> {
  if (req.method !== "POST") return recusa(405, "metodo_nao_permitido");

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

  const temIdentificador = Object.prototype.hasOwnProperty.call(corpo, "identificador");
  const temEmailLegado = Object.prototype.hasOwnProperty.call(corpo, "email");
  const valorIdentificador = temIdentificador ? corpo.identificador : corpo.email;
  const documentoEmEntrada = temIdentificador && typeof valorIdentificador === "string"
    && valorIdentificador.trim().length > 0
    && !valorIdentificador.includes("@");
  let documentoNormalizado = documentoEmEntrada ? normalizarDocumentoFiscal(valorIdentificador) : null;
  const relogio = deps.agoraMonotonicaMs ?? (() => performance.now());
  const dormir = deps.esperar ?? ((ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)));
  const inicioDocumento = documentoEmEntrada ? relogio() : 0;
  const responder = async (res: Response): Promise<Response> => {
    if (documentoEmEntrada) {
      const restante = PISO_LOGIN_DOCUMENTO_MS - (relogio() - inicioDocumento);
      if (restante > 0) await dormir(restante);
    }
    return res;
  };

  if (temIdentificador === temEmailLegado) {
    return responder(recusa(
      422,
      temIdentificador ? "campo_invalido" : "campo_obrigatorio",
      "identificador",
    ));
  }

  if (documentoEmEntrada && !documentoNormalizado) {
    documentoNormalizado = await documentoDeTesteNaLista(valorIdentificador, deps);
  }
  if (documentoEmEntrada && !documentoNormalizado) {
    return responder(recusa(422, "documento_invalido", "identificador"));
  }

  const email = documentoEmEntrada ? null : normalizarEmail(valorIdentificador);
  if (!documentoEmEntrada && !email) {
    return responder(recusa(422, "campo_invalido", temIdentificador ? "identificador" : "email"));
  }

  const senha = typeof corpo.senha === "string" ? corpo.senha : "";
  if (!senha) return responder(recusa(422, "campo_obrigatorio", "senha"));

  if (!ehPlataformaValida(corpo.plataforma)) {
    return responder(recusa(422, "campo_invalido", "plataforma"));
  }
  const plataforma = corpo.plataforma;

  const deviceToken = typeof corpo.device_token === "string" && corpo.device_token.trim().length > 0
    ? corpo.device_token.trim()
    : null;

  const fetchFn = deps.fetchFn ?? fetch;
  let inicioOrcamentoGoTrueDocumento: number | null = null;
  const fetchGoTrueDocumento: typeof fetch = async (input, init = {}) => {
    if (inicioOrcamentoGoTrueDocumento === null) inicioOrcamentoGoTrueDocumento = relogio();
    const restante = ORCAMENTO_GOTRUE_DOCUMENTO_MS - (relogio() - inicioOrcamentoGoTrueDocumento);
    if (restante <= 0) throw new DOMException("Orçamento GoTrue excedido", "TimeoutError");
    const timeoutMs = Math.ceil(Math.min(TIMEOUT_GOTRUE_CHAMADA_DOCUMENTO_MS, restante));
    const signal = deps.criarSinalTimeout?.(timeoutMs) ?? AbortSignal.timeout(timeoutMs);
    return await fetchFn(input, { ...init, signal });
  };
  const fetchAutenticacao: typeof fetch = documentoEmEntrada ? fetchGoTrueDocumento : fetchFn;
  const supabaseUrl = (deps.supabaseUrl ?? Deno.env.get("SUPABASE_URL") ?? "").replace(/\/$/, "");
  const anonKey = deps.anonKey ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  const pepper = deps.pepper ?? Deno.env.get("DISPOSITIVO_TOKEN_PEPPER") ?? "";
  const dbUrl = deps.dbUrl ?? Deno.env.get("SUPABASE_DB_URL") ?? "";

  if (!supabaseUrl || !anonKey || (!deps.db && !dbUrl)) {
    return responder(recusa(503, "indisponivel"));
  }
  // Fail-closed: nunca degradar silenciosamente validação de device_token sem pepper configurado.
  if (deviceToken && !pepper) {
    return responder(recusa(503, "indisponivel"));
  }

  const sqlDb = deps.db ? null : criarDbSql(dbUrl);
  const db: AutenticarSenhaDb = deps.db ?? sqlDb!;

  try {
    const resultadoIp = await resolverIpParaRateLimit(req, plataforma, deps.opcoesIp);
    if (!resultadoIp.ok) return responder(recusa(resultadoIp.status, resultadoIp.code));

    let sessaoProvisoria: ReturnType<typeof validarSessaoGoTrue>;
    let emailAutenticado: string;

    if (documentoEmEntrada) {
      if (!resultadoIp.ip || !db.resolverCandidatasDocumento) {
        return responder(recusa(503, "indisponivel"));
      }
      const ipHash = await hashSha256Hex(resultadoIp.ip);
      const okIp = await db.consumirRateLimit(`auth:senha:ip:${ipHash}`, 20, 600);
      if (!okIp) return responder(recusa(429, "limite_excedido"));

      const resolucao = await db.resolverCandidatasDocumento(documentoNormalizado!, ipHash);
      if (resolucao.status !== 200) {
        return responder(recusa(resolucao.status, resolucao.code ?? "indisponivel", resolucao.details ?? null));
      }

      const correspondencias: Array<{ sessao: NonNullable<typeof sessaoProvisoria>; email: string }> = [];
      const revogarCorrespondencias = async () => {
        for (const item of correspondencias) {
          const sessionId = extrairSessionIdDoJwt(item.sessao.access_token);
          try {
            const revogouHttp = await revogarSessaoLocalGoTrue(
              supabaseUrl,
              anonKey,
              item.sessao.access_token,
              fetchAutenticacao,
            );
            if (!revogouHttp) await db.revogarSessaoPontual(sessionId, item.sessao.user.id);
          } catch {
            await db.revogarSessaoPontual(sessionId, item.sessao.user.id).catch(() => {});
          }
        }
      };

      try {
        for (const candidata of resolucao.candidatas ?? []) {
          const emailCandidata = normalizarEmail(candidata.email);
          if (!emailCandidata) continue;
          const okConta = await db.consumirRateLimit(`auth:senha:documento-conta:${candidata.usuario_id}`, 10, 600);
          if (!okConta) continue;

          const resAuth = await fetchAutenticacao(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
            method: "POST",
            headers: { "Content-Type": "application/json", "apikey": anonKey },
            body: JSON.stringify({ email: emailCandidata, password: senha }),
          });
          if (resAuth.status === 429) {
            await revogarCorrespondencias();
            return responder(recusa(429, "limite_excedido"));
          }
          if (resAuth.status >= 500) {
            await revogarCorrespondencias();
            return responder(recusa(503, "indisponivel"));
          }
          if (!resAuth.ok) continue;

          const sessao = validarSessaoGoTrue(await resAuth.json().catch(() => null));
          if (!sessao) {
            await revogarCorrespondencias();
            return responder(recusa(503, "indisponivel"));
          }
          if (sessao.user.id !== candidata.usuario_id) {
            correspondencias.push({ sessao, email: emailCandidata });
            await revogarCorrespondencias();
            return responder(recusa(503, "indisponivel"));
          }
          correspondencias.push({ sessao, email: emailCandidata });
        }
      } catch {
        await revogarCorrespondencias();
        return responder(recusa(503, "indisponivel"));
      }

      if (correspondencias.length !== 1) {
        if (correspondencias.length > 0) await revogarCorrespondencias();
        return responder(recusa(401, "credenciais_invalidas"));
      }
      sessaoProvisoria = correspondencias[0].sessao;
      emailAutenticado = correspondencias[0].email;
    } else {
      const emailNormalizado = email!;
      const emailHash = await hashSha256Hex(emailNormalizado);
      const okEmail = await db.consumirRateLimit(`auth:senha:email:${emailHash}`, 10, 600);
      if (!okEmail) return recusa(429, "limite_excedido");

      if (resultadoIp.ip) {
        const ipHash = await hashSha256Hex(resultadoIp.ip);
        const okIp = await db.consumirRateLimit(`auth:senha:ip:${ipHash}`, 20, 600);
        if (!okIp) return recusa(429, "limite_excedido");
      }

      const resAuth = await fetchFn(`${supabaseUrl}/auth/v1/token?grant_type=password`, {
        method: "POST",
        headers: { "Content-Type": "application/json", "apikey": anonKey },
        body: JSON.stringify({ email: emailNormalizado, password: senha }),
      });

      if (resAuth.status === 429) return recusa(429, "limite_excedido");
      if (resAuth.status >= 500) return recusa(503, "indisponivel");
      if (!resAuth.ok) {
        return recusa(401, "credenciais_invalidas");
      }
      sessaoProvisoria = validarSessaoGoTrue(await resAuth.json().catch(() => null));
      if (!sessaoProvisoria) return recusa(503, "indisponivel");
      emailAutenticado = emailNormalizado;
    }

    if (!sessaoProvisoria) return responder(recusa(503, "indisponivel"));

    const usuarioId = sessaoProvisoria.user.id;
    const sessionId = extrairSessionIdDoJwt(sessaoProvisoria.access_token);

    if (deviceToken && pepper) {
      const tokenHash = await hashTokenDispositivo(deviceToken, pepper);
      const validacao = await db.validarEMarcarDispositivo(usuarioId, sessionId, tokenHash);
      if (validacao.valido) {
        // Obriga refresh_token grant para que o custom_access_token_hook emita o JWT final
        // com app_metadata.dispositivo_verificado = true após o registro em sessoes_verificadas.
        let sessaoFinal: ReturnType<typeof validarSessaoGoTrue>;
        try {
          sessaoFinal = await renovarSessaoGoTrue(
            supabaseUrl,
            anonKey,
            sessaoProvisoria.refresh_token,
            fetchAutenticacao,
          );
        } catch {
          const revogouHttp = await revogarSessaoLocalGoTrue(
            supabaseUrl,
            anonKey,
            sessaoProvisoria.access_token,
            fetchAutenticacao,
          );
          if (!revogouHttp) await db.revogarSessaoPontual(sessionId, usuarioId).catch(() => {});
          return responder(recusa(503, "indisponivel"));
        }
        if (!sessaoFinal) {
          const revogouHttp = await revogarSessaoLocalGoTrue(supabaseUrl, anonKey, sessaoProvisoria.access_token, fetchAutenticacao);
          if (!revogouHttp) await db.revogarSessaoPontual(sessionId, usuarioId).catch(() => {});
          return responder(recusa(503, "indisponivel"));
        }
        return responder(responderJson(200, {
          status: "autenticado",
          sessao: sessaoFinal,
          precisa_definir_senha: Boolean(validacao.precisa_definir_senha),
          dispositivo_expira_em: validacao.expira_em ?? null,
        }));
      }
    }

    // Dispositivo ausente, novo, de outra conta, revogado ou vencido:
    // 1. Revoga SOMENTE a sessão provisória (scope=local + fallback pontual), preservando outros aparelhos.
    const revogouHttp = await revogarSessaoLocalGoTrue(supabaseUrl, anonKey, sessaoProvisoria.access_token, fetchAutenticacao);
    if (!revogouHttp) {
      await db.revogarSessaoPontual(sessionId, usuarioId);
    }

    // 2. Rate limit específico de disparo de OTP por e-mail.
    const emailOtpHash = await hashSha256Hex(emailAutenticado);
    const okOtp = await db.consumirRateLimit(`auth:otp:email:${emailOtpHash}`, 5, 600);
    if (!okOtp) return responder(recusa(429, "limite_excedido"));

    // 3. Dispara OTP por e-mail com create_user: false.
    const resOtp = await fetchAutenticacao(`${supabaseUrl}/auth/v1/otp`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "apikey": anonKey,
      },
      body: JSON.stringify({ email: emailAutenticado, create_user: false }),
    });
    if (resOtp.status === 429) return responder(recusa(429, "limite_excedido"));
    if (!resOtp.ok) return responder(recusa(503, "indisponivel"));

    // 4. Cria desafio de curta duração (10 min) persistindo email_normalizado no servidor.
    const desafio = await db.criarDesafio(usuarioId, emailAutenticado, emailOtpHash, plataforma);
    const reenviarEmSegundos = desafio.cooldown_segundos === 30 || desafio.cooldown_segundos === 60
      ? desafio.cooldown_segundos
      : 60;

    return responder(responderJson(200, {
      status: "desafio_otp",
      desafio_id: desafio.desafio_id,
      expira_em: desafio.expira_em,
      descartar_device_token: deviceToken !== null,
      reenviar_em_segundos: reenviarEmSegundos,
    }));
  } catch {
    return responder(recusa(503, "indisponivel"));
  } finally {
    await sqlDb?.fechar();
  }
}

if (import.meta.main) {
  Deno.serve((req) => comCors(req, undefined, () => tratarAutenticarSenha(req)));
}
