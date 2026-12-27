// Cliente FCM HTTP v1 (OAuth2 com Conta de Serviço do Google / Firebase).
// Cartão 36fU0CEO: Envio de push pelo FCM, registro do aparelho e estado de entrega.
//
// A credencial NUNCA é lida de arquivo versionado: vem de segredo de ambiente
// (Deno.env.get("FCM_SERVICE_ACCOUNT")).

// Decisão provisória do cartão pCSdUOyB: 24 horas até definição do produto.
const TTL_ANDROID = "86400s";

// Limites de rede nas idas ao Google (cobrindo resposta e leitura do corpo).
export const PRAZO_TOKEN_OAUTH_MS = 10_000;
export const PRAZO_ENVIO_FCM_MS = 15_000;

export interface FcmServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
  token_uri?: string;
}

export interface FcmMessagePayload {
  token: string;
  title: string;
  body: string;
  data?: Record<string, string>;
  plataforma?: string;
}

export interface FcmSendResult {
  ok: boolean;
  status: number;
  messageId?: string;
  unregistered?: boolean;
  transient?: boolean;
  error?: string;
}

function pemToBinary(pem: string): Uint8Array {
  const cleanPem = pem
    .replace(/-----BEGIN [A-Z ]+-----/g, "")
    .replace(/-----END [A-Z ]+-----/g, "")
    .replace(/\s+/g, "");
  const binaryString = atob(cleanPem);
  const bytes = new Uint8Array(binaryString.length);
  for (let i = 0; i < binaryString.length; i++) {
    bytes[i] = binaryString.charCodeAt(i);
  }
  return bytes;
}

function base64UrlEncode(data: Uint8Array | string): string {
  let str: string;
  if (typeof data === "string") {
    str = btoa(data);
  } else {
    let binary = "";
    for (let i = 0; i < data.byteLength; i++) {
      binary += String.fromCharCode(data[i]);
    }
    str = btoa(binary);
  }
  return str.replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function createSignedJwt(
  sa: FcmServiceAccount,
  nowSec = Math.floor(Date.now() / 1000),
): Promise<string> {
  const tokenUri = sa.token_uri || "https://oauth2.googleapis.com/token";
  const header = { alg: "RS256", typ: "JWT" };
  const payload = {
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: tokenUri,
    exp: nowSec + 3600,
    iat: nowSec,
  };

  const encodedHeader = base64UrlEncode(JSON.stringify(header));
  const encodedPayload = base64UrlEncode(JSON.stringify(payload));
  const unsignedToken = `${encodedHeader}.${encodedPayload}`;

  const keyBytes = pemToBinary(sa.private_key);
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes.buffer as ArrayBuffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    new TextEncoder().encode(unsignedToken),
  );

  const encodedSignature = base64UrlEncode(new Uint8Array(signature));
  return `${unsignedToken}.${encodedSignature}`;
}

// A volta OAuth do Google: devolve o token e por quantos segundos ele vale (expires_in).
async function trocarJwtPorToken(
  sa: FcmServiceAccount,
  fetchFn: typeof fetch,
  prazoTokenMs: number = PRAZO_TOKEN_OAUTH_MS,
): Promise<{ token: string; validoPorSegundos: number }> {
  const jwt = await createSignedJwt(sa);
  const tokenUri = sa.token_uri || "https://oauth2.googleapis.com/token";

  // Prazo de 10 s cobrindo resposta e corpo; vencido, cai no tratamento padrão de falha OAuth para tentar de novo.
  const res = await fetchFn(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }).toString(),
    signal: AbortSignal.timeout(prazoTokenMs),
  });

  if (!res.ok) {
    let codigoErro = "";
    try {
      const data = await res.json();
      if (typeof data?.error === "string") {
        codigoErro = data.error.trim();
      }
    } catch {
      // Ignora erro de parse: corpo não-JSON não deve vazar para logs/mensagens
    }
    const detalhe = codigoErro ? `: ${codigoErro}` : "";
    throw new Error(`Falha ao obter token OAuth do Google (${res.status})${detalhe}`);
  }

  const json = await res.json();
  const validoPorSegundos =
    typeof json?.expires_in === "number" && Number.isFinite(json.expires_in)
      ? json.expires_in
      : 3600;
  return { token: json.access_token, validoPorSegundos };
}

export async function getAccessToken(
  sa: FcmServiceAccount,
  fetchFn: typeof fetch = fetch,
  prazoTokenMs: number = PRAZO_TOKEN_OAUTH_MS,
): Promise<string> {
  return (await trocarJwtPorToken(sa, fetchFn, prazoTokenMs)).token;
}

// ── Cache do token de acesso, por instância da função ──────────────────────────
//
// O token do FCM vale ~1 hora. Buscá-lo em toda invocação (e antes de olhar os aparelhos) é a volta de
// rede que estoura o prazo numa instância nova (cartão do push, 24/12/2026). Guardamos o token em módulo —
// uma instância viva da Edge Function reusa até perto de expirar — e só buscamos quando falta ou venceu.
// Numa instância nova o módulo nasce zerado, então o primeiro uso ainda paga a volta, mas os seguintes não.

const MARGEM_PADRAO_MS = 300_000; // 5 min antes de expirar: não usa um token que vence no meio do envio.

interface TokenGuardado {
  token: string;
  expiraEmMs: number;
  // Ressalva 4: o token guardado leva junto a conta (e-mail + projeto) a que pertence, para a segunda
  // conta na mesma instância não usar o token da primeira. Só em memória, nunca em corpo nem log.
  conta: string;
}

let tokenGuardado: TokenGuardado | null = null;
// Ressalva 3: a busca em andamento, por conta. Duas invocações juntas numa instância nova esperam a mesma
// ida ao Google em vez de abrir duas. Uma busca que falha não fica presa (é limpa no finally).
let buscaEmAndamento:
  | { conta: string; promessa: Promise<{ token: string; validoPorSegundos: number }> }
  | null = null;
let instanciaFria = true;

// Identidade da conta de serviço, só para casar o cache (memória; nunca sai em corpo nem log).
function chaveDaConta(sa: FcmServiceAccount): string {
  return `${sa.client_email}\u0000${sa.project_id}`;
}

/** Devolve true na primeira vez na instância (partida fria) e false nas seguintes. */
export function marcarUsoDaInstancia(): boolean {
  const fria = instanciaFria;
  instanciaFria = false;
  return fria;
}

/** Esquece o token guardado (ao renovar depois de um 401). */
export function invalidarTokenDeAcesso(): void {
  tokenGuardado = null;
  buscaEmAndamento = null;
}

/** Zera o cache e a marca de instância fria. Só para os testes simularem uma instância nova. */
export function reiniciarCacheDeToken(): void {
  tokenGuardado = null;
  buscaEmAndamento = null;
  instanciaFria = true;
}

/**
 * O token de acesso do FCM, do cache enquanto valer (com margem), senão buscado e guardado. `agoraMs` e
 * `margemMs` são injetáveis para o teste controlar a expiração.
 */
export async function obterTokenDeAcesso(
  sa: FcmServiceAccount,
  fetchFn: typeof fetch = fetch,
  agoraMs: number = Date.now(),
  margemMs: number = MARGEM_PADRAO_MS,
  prazoTokenMs: number = PRAZO_TOKEN_OAUTH_MS,
): Promise<string> {
  const conta = chaveDaConta(sa);
  // Cache válido só se for da MESMA conta (ressalva 4).
  if (tokenGuardado && tokenGuardado.conta === conta && tokenGuardado.expiraEmMs - margemMs > agoraMs) {
    return tokenGuardado.token;
  }
  // Já há uma busca em andamento para esta conta: espera por ela em vez de abrir outra (ressalva 3).
  if (buscaEmAndamento && buscaEmAndamento.conta === conta) {
    return (await buscaEmAndamento.promessa).token;
  }
  const promessa = trocarJwtPorToken(sa, fetchFn, prazoTokenMs);
  buscaEmAndamento = { conta, promessa };
  let resultado: { token: string; validoPorSegundos: number };
  try {
    resultado = await promessa;
  } finally {
    // Some com a busca em andamento desta conta, dê certo ou falhe: falha não fica presa na memória.
    if (buscaEmAndamento && buscaEmAndamento.promessa === promessa) buscaEmAndamento = null;
  }
  tokenGuardado = { token: resultado.token, expiraEmMs: agoraMs + resultado.validoPorSegundos * 1000, conta };
  return resultado.token;
}

export async function sendFcmMessage(
  projectId: string,
  accessToken: string,
  payload: FcmMessagePayload,
  options?: { apiUrl?: string; fetchFn?: typeof fetch; prazoEnvioMs?: number },
): Promise<FcmSendResult> {
  const fetchFn = options?.fetchFn ?? fetch;
  const prazoEnvioMs = options?.prazoEnvioMs ?? PRAZO_ENVIO_FCM_MS;
  const url =
    options?.apiUrl ??
    `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;

  const data: Record<string, string> = { ...(payload.data ?? {}) };
  if (payload.plataforma === "android") {
    if (payload.title && !data.titulo) {
      data.titulo = payload.title;
    }
    if (payload.body && !data.corpo) {
      data.corpo = payload.body;
    }
  }

  // Aparelho web (B-038): só o bloco webpush (WebpushConfig do FCM v1), sem apns nem android.
  // https://firebase.google.com/docs/reference/fcm/rest/v1/projects.messages#WebpushConfig
  // Sem fcm_options.link: o payload não traz link de destino (a whitelist só deixa UUIDs).
  // B-054: só data (tipo e ids), sem notification nem título/corpo. O sw.js da web mostra texto
  // neutro (#886, decisão A), então o texto não precisa viajar pelo FCM.
  if (payload.plataforma === "web") {
    return await postarMensagem(
      url,
      accessToken,
      fetchFn,
      {
        token: payload.token,
        data,
        webpush: { data },
      },
      prazoEnvioMs,
    );
  }

  const apnsPayload: Record<string, unknown> = {
    aps: {
      alert: {
        title: payload.title,
        body: payload.body,
      },
      sound: "default",
      badge: 1,
      "mutable-content": 1,
    },
  };

  if (data.vinculo_id) {
    apnsPayload.vinculo_id = data.vinculo_id;
  }

  const message: Record<string, unknown> = {
    token: payload.token,
    data,
    android: {
      priority: "high",
      ttl: TTL_ANDROID,
    },
    apns: {
      // Sem estes dois cabeçalhos o APNs trata o push como de baixa prioridade e o aparelho em
      // repouso não acende a tela (medido no TestFlight 1.0.0, hQDlvpHi).
      headers: {
        "apns-priority": "10",
        "apns-push-type": "alert",
      },
      payload: apnsPayload,
    },
  };

  return await postarMensagem(url, accessToken, fetchFn, message, prazoEnvioMs);
}

async function postarMensagem(
  url: string,
  accessToken: string,
  fetchFn: typeof fetch,
  message: Record<string, unknown>,
  prazoEnvioMs: number = PRAZO_ENVIO_FCM_MS,
): Promise<FcmSendResult> {
  const body: Record<string, unknown> = { message };

  try {
    // Prazo de 15 s cobrindo resposta e leitura do corpo. Quando vence antes da resposta chegar, não dá
    // para saber se o Google aceitou: cai no catch abaixo como falha passageira (mesmo backoff de hoje,
    // sem regra nova), e o lote segue para o próximo aviso.
    // Quando o Google já respondeu 200, o envio foi aceito; se a leitura do corpo travar, devolvemos
    // sucesso sem messageId para não repetir o aviso no aparelho. Em 4xx/5xx com corpo travado, a
    // decisão segue o código HTTP da resposta.
    const res = await fetchFn(url, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(prazoEnvioMs),
    });

    if (res.ok) {
      const data = await res.json().catch(() => ({}));
      return { ok: true, status: res.status, messageId: data.name };
    }

    const status = res.status;
    const errText = await res.text().catch(() => "");
    let errCode = "";
    try {
      const parsed = JSON.parse(errText);
      errCode =
        parsed?.error?.details?.[0]?.errorCode ||
        parsed?.error?.status ||
        "";
    } catch {
      // ignore
    }

    // Documentação FCM HTTP v1 (HTTP v1 error codes):
    // 404 puro (NOT_FOUND) ocorre quando o project_id ou a rota está incorreta (falha de configuração).
    // O desregistro de token é identificado estritamente quando errorCode === "UNREGISTERED" nos details (geralmente HTTP 404) ou HTTP 410 Gone.
    // Tokens NUNCA devem ser removidos por 404 genérico sem errorCode "UNREGISTERED", evitando que uma credencial/projeto incorreto apague os tokens de todo o parque.
    const isUnregistered =
      status === 410 ||
      errCode === "UNREGISTERED";

    const isTransient =
      status === 429 ||
      status >= 500 ||
      errCode === "UNAVAILABLE" ||
      errCode === "INTERNAL";

    return {
      ok: false,
      status,
      unregistered: isUnregistered,
      transient: isTransient,
      error: errCode || `HTTP ${status}`,
    };
  } catch (netErr) {
    return {
      ok: false,
      status: 0,
      transient: true,
      error: `Erro de rede: ${String(netErr)}`,
    };
  }
}
