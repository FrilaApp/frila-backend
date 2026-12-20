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
// Nada daqui lança exceção: a Apple nunca decide se a conta é excluída. O resultado vira uma
// linha de log com o passo e o tempo de cada chamada, sem código, token, segredo ou id de conta,
// e a falha volta a quem chamou para virar alerta.

const APPLE = "https://appleid.apple.com";

/**
 * Prazo de cada passo: um para a troca e outro, inteiro, para a revogação com as repetições, para uma
 * troca lenta não tirar tempo de revogar. Não é tempo da exclusão: a função responde sem esperar a
 * Apple e os dois correm em segundo plano (ver index.ts), 40 s no pior caso, dentro do limite de
 * duração do worker (150 s no plano Free, 400 s nos pagos).
 *   https://supabase.com/docs/guides/functions/limits
 */
export const PRAZO_APPLE_MS = 20_000;

// Só a revogação se repete: o token já está na mão. O código é de uso único, e /auth/token vai uma vez.
// Cada tentativa leva no máximo um terço do prazo do passo, para uma sem resposta deixar tempo à próxima.
const TENTATIVAS_REVOGACAO = 3;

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

/** O que vai para o log e, quando falha, para `privado.falha_execucao`. Nada pessoal cabe aqui. */
export interface RegistroApple {
  motivo?: string;
  /** Status e código de erro do OAuth que a Apple respondeu. */
  status?: number;
  erro?: string;
  /** Onde parou: na troca do código ou na revogação do token. */
  passo?: "troca" | "revogacao";
  troca_ms?: number;
  /** Uma entrada por tentativa de revogação: quanto durou e como terminou. */
  revogacao_ms?: number[];
  revogacao?: string[];
}

/** A Apple respondeu, e a resposta não serve. */
class Falha extends Error {
  constructor(motivo: string, readonly status?: number, readonly erro?: string) {
    super(motivo);
  }
}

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
  throw new Falha(motivo, res.status, ERROS_CONHECIDOS.includes(erro) ? erro : undefined);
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

/** Troca o código pelo token e confere que ele é da pessoa que está excluindo. */
async function trocar(
  cliente: ClienteApple,
  credencial: Record<string, string>,
  codigo: string,
  identidades: string[],
  fetchFn: typeof fetch,
  sinal: AbortSignal,
): Promise<{ token: string; token_type_hint: string }> {
  const resToken = await chamarApple(fetchFn, "token", {
    ...credencial,
    grant_type: "authorization_code",
    code: codigo,
    ...(cliente.redirectUri ? { redirect_uri: cliente.redirectUri } : {}),
  }, sinal);

  const tokens = await resToken.json().catch(() => null);
  sinal.throwIfAborted(); // o corpo que não chegou a tempo é prazo, não resposta inválida
  const tipo = tokens?.refresh_token ? "refresh_token" : "access_token";
  const token = tokens?.[tipo];
  if (typeof token !== "string" || !token) throw new Falha("resposta_invalida");
  if (!identidades.includes(subDoIdToken(tokens.id_token, cliente.clientId))) throw new Falha("outra_conta_apple");
  return { token, token_type_hint: tipo };
}

/**
 * Repete só o que é passageiro (rede, tempo ou 5xx). Sucesso é o 200, que a Apple também devolve
 * para token já inválido, inclusive o revogado numa tentativa anterior que ficou sem resposta:
 * "revoked successfully or was previously invalid". Erro nenhum conta como sucesso.
 *   https://developer.apple.com/documentation/signinwithapplerestapi/revoke-tokens
 *
 * Anota cada tentativa em `registro`. Devolve `null` quando revogou; senão, o motivo da última.
 */
async function revogar(
  campos: Record<string, string>,
  fetchFn: typeof fetch,
  prazoMs: number,
  registro: RegistroApple,
): Promise<Pick<RegistroApple, "motivo" | "status" | "erro"> | null> {
  const sinal = AbortSignal.timeout(prazoMs);
  const tempos: number[] = [];
  const desfechos: string[] = [];
  let falha: Pick<RegistroApple, "motivo" | "status" | "erro"> = { motivo: "prazo_estourado" };

  // Com o prazo já vencido, nada é enviado: o motivo não pode dizer que ficou sem resposta.
  while (!sinal.aborted && tempos.length < TENTATIVAS_REVOGACAO) {
    const inicio = performance.now();
    let tentativa: AbortSignal | undefined;
    let resposta: Response | undefined;
    try {
      tentativa = AbortSignal.any([sinal, AbortSignal.timeout(Math.ceil(prazoMs / TENTATIVAS_REVOGACAO))]);
      resposta = await chamarApple(fetchFn, "revoke", campos, tentativa);
    } catch (err) {
      const semResposta = sinal.aborted ? "prazo_estourado_sem_resposta" : "revogacao_sem_resposta";
      falha = err instanceof Falha
        ? { motivo: err.message, status: err.status, erro: err.erro }
        : { motivo: tentativa?.aborted ? semResposta : "apple_fora_do_ar" };
    }
    tempos.push(desde(inicio));
    desfechos.push(resposta ? "ok" : falha.motivo!);
    registro.revogacao_ms = tempos;
    registro.revogacao = desfechos;

    if (resposta) {
      // A Apple já confirmou: descartar o corpo não pode virar erro.
      await resposta.body?.cancel().catch(() => {});
      return null;
    }
    if (falha.status !== undefined && falha.status < 500) break;
    if (tempos.length < TENTATIVAS_REVOGACAO) await new Promise((seguir) => setTimeout(seguir, prazoMs / 40));
  }
  return falha;
}

const desde = (inicio: number) => Math.round(performance.now() - inicio);

const linha = (registro: RegistroApple) =>
  Object.entries(registro).filter(([, v]) => v !== undefined).map(([k, v]) => ` ${k}=${v}`).join("");

/**
 * Sem código, não faz nada. Com código, tenta revogar dentro do prazo e registra o resultado.
 * Devolve `null` quando não há o que avisar; senão, o registro da falha.
 */
export async function revogarApple(pedido: PedidoApple, opcoes: OpcoesApple): Promise<RegistroApple | null> {
  if (pedido.codigo === undefined || pedido.codigo === null) return null;

  const falhar = (registro: RegistroApple) => {
    console.warn(`excluir-conta: apple_nao_revogada${linha(registro)}`);
    return registro;
  };
  const origem = pedido.origem ?? "ios";
  if (typeof pedido.codigo !== "string" || !pedido.codigo || (origem !== "ios" && origem !== "web")) {
    return falhar({ motivo: "pedido_invalido" });
  }
  if (pedido.identidades.length === 0) return falhar({ motivo: "sem_identidade_apple" });
  const cliente = clienteDaOrigem(origem, opcoes.config);
  if (!cliente) return falhar({ motivo: "nao_configurada" });

  let credencial: Record<string, string>;
  try {
    credencial = { client_id: cliente.clientId, client_secret: await gerarClientSecret(cliente) };
  } catch {
    return falhar({ motivo: "chave_invalida" });
  }

  const sinal = AbortSignal.timeout(opcoes.prazoMs);
  const inicio = performance.now();
  let token: Awaited<ReturnType<typeof trocar>>;
  try {
    token = await trocar(cliente, credencial, pedido.codigo, pedido.identidades, opcoes.fetchFn, sinal);
  } catch (err) {
    const falha = err instanceof Falha
      ? { motivo: err.message, status: err.status, erro: err.erro }
      : { motivo: sinal.aborted ? "prazo_estourado" : "apple_fora_do_ar" };
    return falhar({ ...falha, passo: "troca", troca_ms: desde(inicio) });
  }

  const registro: RegistroApple = { passo: "revogacao", troca_ms: desde(inicio) };
  const falha = await revogar({ ...credencial, ...token }, opcoes.fetchFn, opcoes.prazoMs, registro);
  if (falha) return falhar({ ...falha, ...registro });

  console.info(`excluir-conta: apple_revogada${linha({ ...registro, passo: undefined })}`);
  return null;
}
