// Revogação dos tokens do "Entrar com a Apple" na exclusão de conta (App Review 5.1.1(v)).
//
// O Frila não guarda token da Apple. Quem exclui a conta autoriza de novo no aparelho, o
// cliente manda o `authorization_code`, e aqui ele é trocado em /auth/token e o token que
// volta é revogado em /auth/revoke.
//
// O código vem do cliente, então pode ser de outra pessoa. Só revoga se o `sub` do `id_token`
// que a Apple devolve for o da identidade `apple` da conta da sessão.
//   https://developer.apple.com/documentation/signinwithapplerestapi/generate-and-validate-tokens
//   https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens
//
// Nada daqui lança exceção: a Apple nunca decide se a conta é excluída. O que dá errado vira
// uma linha de log com o motivo, sem código, token, segredo ou id de conta.

const APPLE = "https://appleid.apple.com";

/** Prazo único para as duas chamadas juntas: é o máximo que a exclusão espera pela Apple. */
export const PRAZO_APPLE_MS = 5_000;

// Códigos de erro do OAuth 2.0 que a Apple devolve. Só eles vão para o log: o resto do corpo não.
const ERROS_CONHECIDOS = [
  "invalid_request",
  "invalid_client",
  "invalid_grant",
  "unauthorized_client",
  "unsupported_grant_type",
  "invalid_scope",
];

/** Cada campo ausente vem da variável de ambiente `APPLE_*` correspondente. */
export interface ConfigApple {
  teamId?: string;
  keyId?: string;
  /** Conteúdo do .p8 da chave "Sign in with Apple" (PEM PKCS#8). */
  chavePrivada?: string;
  bundleId?: string;
  servicesId?: string;
  redirectUriWeb?: string;
}

export interface PedidoApple {
  codigo: unknown;
  origem: unknown;
  /** Os `provider_id` das identidades `apple` da conta da sessão (ver `identidadesApple`). */
  identidades: string[];
}

export interface OpcoesApple {
  fetchFn: typeof fetch;
  config?: ConfigApple;
  prazoMs: number;
}

interface ClienteApple {
  teamId: string;
  keyId: string;
  chavePrivada: string;
  clientId: string;
  /** Só na web: a Apple exige o mesmo `redirect_uri` usado na autorização. */
  redirectUri?: string;
}

class Falha extends Error {}

/**
 * Os `provider_id` das identidades `apple` em `identities` de GET /auth/v1/user. Nessa resposta o
 * GoTrue chama o `provider_id` de `id`; `identity_id` é a chave da linha.
 */
export function identidadesApple(identities: unknown): string[] {
  if (!Array.isArray(identities)) return [];
  return identities.flatMap((i) => i?.provider === "apple" && typeof i.id === "string" && i.id ? [i.id] : []);
}

/** `null` se o servidor não tem tudo o que a origem precisa. */
function clienteDaOrigem(origem: "ios" | "web", config: ConfigApple = {}): ClienteApple | null {
  const ler = (injetado: string | undefined, nome: string) => (injetado ?? Deno.env.get(nome) ?? "").trim();
  const teamId = ler(config.teamId, "APPLE_TEAM_ID");
  const keyId = ler(config.keyId, "APPLE_KEY_ID");
  const chavePrivada = ler(config.chavePrivada, "APPLE_PRIVATE_KEY");
  const clientId = origem === "web"
    ? ler(config.servicesId, "APPLE_SERVICES_ID")
    : ler(config.bundleId, "APPLE_BUNDLE_ID");
  const redirectUri = origem === "web" ? ler(config.redirectUriWeb, "APPLE_WEB_REDIRECT_URI") : undefined;

  if (!teamId || !keyId || !chavePrivada || !clientId || redirectUri === "") return null;
  return { teamId, keyId, chavePrivada, clientId, redirectUri };
}

function base64Url(dados: Uint8Array | string): string {
  const bytes = typeof dados === "string" ? new TextEncoder().encode(dados) : dados;
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

// O `client_secret` da Apple é um JWT ES256 assinado com a chave .p8. Vale só o necessário
// para estas duas chamadas.
//   https://developer.apple.com/documentation/accountorganizationaldatasharing/creating-a-client-secret
async function gerarClientSecret(cliente: ClienteApple): Promise<string> {
  // O secret pode chegar em uma linha só, com `\n` escrito.
  const corpo = cliente.chavePrivada.replace(/-----[^-]+-----/g, "").replace(/\\n|\s/g, "");
  const chave = await crypto.subtle.importKey(
    "pkcs8",
    Uint8Array.from(atob(corpo), (c) => c.charCodeAt(0)),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const agora = Math.floor(Date.now() / 1000);
  const semAssinatura = [
    base64Url(JSON.stringify({ alg: "ES256", kid: cliente.keyId })),
    base64Url(JSON.stringify({
      iss: cliente.teamId,
      iat: agora,
      exp: agora + 300,
      aud: APPLE,
      sub: cliente.clientId,
    })),
  ].join(".");
  const assinatura = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    chave,
    new TextEncoder().encode(semAssinatura),
  );
  return `${semAssinatura}.${base64Url(new Uint8Array(assinatura))}`;
}

async function chamarApple(
  fetchFn: typeof fetch,
  caminho: "token" | "revoke",
  campos: Record<string, string>,
  sinal: AbortSignal,
): Promise<Response> {
  const res = await fetchFn(`${APPLE}/auth/${caminho}`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams(campos).toString(),
    // O corpo leva o `client_secret`: não segue para outro endereço.
    redirect: "error",
    signal: sinal,
  });
  if (res.ok) return res;

  const erro = await res.json().then((c) => c?.error).catch(() => undefined);
  const motivo = caminho === "token" ? "token_recusado" : "revogacao_recusada";
  throw new Falha(`${motivo} status=${res.status}${ERROS_CONHECIDOS.includes(erro) ? ` erro=${erro}` : ""}`);
}

// Devolve o `sub` de um `id_token` emitido pela Apple, para este cliente e dentro da validade.
// Sem conferir a assinatura: o token acabou de chegar direto da Apple, por TLS e sem
// redirecionamento (OpenID Connect Core, 3.1.3.7, item 6).
function subDoIdToken(idToken: unknown, clientId: string): string {
  try {
    const carga = (idToken as string).split(".")[1].replaceAll("-", "+").replaceAll("_", "/");
    const { iss, aud, exp, sub } = JSON.parse(atob(carga));
    if (iss === APPLE && aud === clientId && exp > Date.now() / 1000 && typeof sub === "string" && sub) return sub;
  } catch {
    // Ilegível é tão inválido quanto errado.
  }
  throw new Falha("id_token_invalido");
}

async function trocarERevogar(
  cliente: ClienteApple,
  codigo: string,
  identidades: string[],
  fetchFn: typeof fetch,
  sinal: AbortSignal,
): Promise<void> {
  let clientSecret: string;
  try {
    clientSecret = await gerarClientSecret(cliente);
  } catch {
    throw new Falha("chave_invalida");
  }
  const credencial = { client_id: cliente.clientId, client_secret: clientSecret };

  const resToken = await chamarApple(fetchFn, "token", {
    ...credencial,
    grant_type: "authorization_code",
    code: codigo,
    ...(cliente.redirectUri ? { redirect_uri: cliente.redirectUri } : {}),
  }, sinal);

  const tokens = await resToken.json().catch(() => null);
  const tipo = tokens?.refresh_token ? "refresh_token" : "access_token";
  const token = tokens?.[tipo];
  if (typeof token !== "string" || !token) throw new Falha("resposta_invalida");
  if (!identidades.includes(subDoIdToken(tokens.id_token, cliente.clientId))) throw new Falha("outra_conta_apple");

  const resRevogacao = await chamarApple(fetchFn, "revoke", { ...credencial, token, token_type_hint: tipo }, sinal);
  await resRevogacao.body?.cancel();
}

/**
 * Sem código, não faz nada. Com código, tenta revogar dentro do prazo e registra o resultado.
 * `prazoMs` zero ou negativo quer dizer que não sobrou tempo: a Apple é pulada.
 */
export async function revogarApple(pedido: PedidoApple, opcoes: OpcoesApple): Promise<void> {
  if (pedido.codigo === undefined || pedido.codigo === null) return;

  const registrarFalha = (motivo: string) => console.warn(`excluir-conta: apple_nao_revogada motivo=${motivo}`);
  const origem = pedido.origem ?? "ios";
  if (typeof pedido.codigo !== "string" || !pedido.codigo || (origem !== "ios" && origem !== "web")) {
    return registrarFalha("pedido_invalido");
  }
  if (pedido.identidades.length === 0) return registrarFalha("sem_identidade_apple");
  const cliente = clienteDaOrigem(origem, opcoes.config);
  if (!cliente) return registrarFalha("nao_configurada");
  if (opcoes.prazoMs <= 0) return registrarFalha("sem_tempo");

  const sinal = AbortSignal.timeout(opcoes.prazoMs);
  try {
    await trocarERevogar(cliente, pedido.codigo, pedido.identidades, opcoes.fetchFn, sinal);
    console.info("excluir-conta: apple_revogada");
  } catch (err) {
    if (sinal.aborted) return registrarFalha("prazo_estourado");
    registrarFalha(err instanceof Falha ? err.message : "apple_fora_do_ar");
  }
}
