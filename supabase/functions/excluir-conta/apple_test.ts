// Revogação do "Entrar com a Apple" na exclusão de conta (App Review 5.1.1(v)).
//
// A regra que todos os casos abaixo repetem: aconteça o que acontecer com a Apple, a conta é
// excluída. Nada aqui fala com a Apple de verdade; a chave ES256 é gerada na hora.

import { assert, assertEquals, assertMatch } from "jsr:@std/assert@1.0.19";
import { FOLGA_DO_COMMIT_MS, handler, HandlerDeps } from "./index.ts";

const USER_ID = "a1111111-1111-4000-8000-000000000001";
const CODIGO = "codigo-sintetico-da-apple";
const REFRESH = "refresh-token-sintetico";
const BUNDLE = "br.exemplo.app";
const SERVICES = "br.exemplo.web";
const REDIRECT = "https://web.exemplo.test/conta/apple-exclusao";
const RESUMO = { perfil_removido_em: "2026-12-19T12:00:00Z", dados_apagados_ate: "2027-01-03", turnos_cancelados: 1 };

const par = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", par.privateKey));
const PEM = [
  "-----BEGIN PRIVATE KEY-----",
  ...btoa(String.fromCharCode(...pkcs8)).match(/.{1,64}/g)!,
  "-----END PRIVATE KEY-----",
].join("\n");

const SUB = "000111.sub-sintetico.a";
const SUB_DE_OUTRA = "000222.sub-sintetico.b";
const IDENTIDADE_APPLE = { provider: "apple", id: SUB, identity_data: { sub: SUB } };

const CONFIG = {
  teamId: "TIME123456",
  keyId: "CHAVE12345",
  chavePrivada: PEM,
  bundleId: BUNDLE,
  servicesId: SERVICES,
  redirectUriWeb: REDIRECT,
};

type Rota = (init: RequestInit) => Promise<Response>;

const json = (status: number, corpo: unknown): Rota => () =>
  Promise.resolve(new Response(JSON.stringify(corpo), { status }));
const b64url = (dados: unknown) =>
  btoa(JSON.stringify(dados)).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
// Como a Apple: `aud` é o `client_id` que pediu a troca. `claims` sobrescreve o que o caso quiser estragar.
function idToken(init: RequestInit, claims: Record<string, unknown> = {}): string {
  const aud = new URLSearchParams(String(init.body)).get("client_id");
  const carga = { iss: "https://appleid.apple.com", aud, sub: SUB, exp: Math.floor(Date.now() / 1000) + 600, ...claims };
  return `${b64url({ alg: "RS256" })}.${b64url(carga)}.assinatura-sintetica`;
}
const tokenDe = (
  claims: Record<string, unknown> = {},
  tokens: Record<string, unknown> = { access_token: "acesso-sintetico", refresh_token: REFRESH },
): Rota =>
(init) => json(200, { token_type: "Bearer", id_token: idToken(init, claims), ...tokens })(init);
const tokenOk = tokenDe();
const revogacaoOk: Rota = () => Promise.resolve(new Response(null, { status: 200 }));
const semRede: Rota = () => Promise.reject(new TypeError("fetch failed"));
// Só termina pelo sinal de abortar. Sem sinal responde 200, para o teste falhar em vez de travar.
const pendurada: Rota = (init) =>
  new Promise((resolve, reject) => {
    if (!init.signal) return resolve(new Response("{}", { status: 200 }));
    if (init.signal.aborted) return reject(init.signal.reason);
    init.signal.addEventListener("abort", () => reject(init.signal!.reason));
  });

const esperar = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
/** Responde como `rota` depois de `ms`, a não ser que o sinal aborte antes, como o `fetch` de verdade. */
const lenta = (ms: number, rota: Rota): Rota => (init) =>
  new Promise((resolve, reject) => {
    const relogio = setTimeout(() => resolve(rota(init)), ms);
    init.signal?.addEventListener("abort", () => {
      clearTimeout(relogio);
      reject(init.signal!.reason);
    });
  });
/** Uma resposta por chamada, na ordem; a última se repete. */
const emSequencia = (...rotas: Rota[]): Rota => {
  let n = 0;
  return (init) => rotas[Math.min(n++, rotas.length - 1)](init);
};

type ComEdgeRuntime = { EdgeRuntime?: { waitUntil(tarefa: Promise<unknown>): void } };

interface Cenario {
  corpo?: Record<string, unknown>;
  token?: Rota;
  revogacao?: Rota;
  config?: HandlerDeps["apple"];
  prazoAppleMs?: number;
  auth?: number;
  erroNoBanco?: unknown;
  identidades?: unknown;
  timeoutMs?: number;
  demoraNoBancoMs?: number;
  /** Como na Supabase: existe `EdgeRuntime.waitUntil`, e o que ele recebe termina depois da resposta. */
  segundoPlano?: boolean;
  erroAoGravarFalha?: boolean;
  /** Como o pedido chega à função; sem isto, é chamada direta, sem rede. */
  entregar?: (req: Request, deps: HandlerDeps) => Promise<Response>;
}

async function excluir(cenario: Cenario = {}) {
  const passos: string[] = [];
  const logs: string[] = [];
  const formularios: Record<string, URLSearchParams> = {};
  const redirecionamentos: (string | undefined)[] = [];
  /** O que foi para `privado.falha_execucao`. */
  const gravadas: Record<string, unknown>[] = [];
  const tarefas: Promise<unknown>[] = [];

  const fetchFn = ((input: string | URL | Request, init: RequestInit = {}) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      passos.push("ler_sessao");
      const identities = "identidades" in cenario ? cenario.identidades : [IDENTIDADE_APPLE];
      return json(cenario.auth ?? 200, { id: USER_ID, identities })(init);
    }
    if (url.startsWith("https://appleid.apple.com/")) redirecionamentos.push(init.redirect);
    if (url === "https://appleid.apple.com/auth/token") {
      passos.push("apple_token");
      assertEquals((init.headers as Record<string, string>)["Content-Type"], "application/x-www-form-urlencoded");
      formularios.token = new URLSearchParams(String(init.body));
      return (cenario.token ?? tokenOk)(init);
    }
    if (url === "https://appleid.apple.com/auth/revoke") {
      passos.push("apple_revoke");
      formularios.revoke = new URLSearchParams(String(init.body));
      return (cenario.revogacao ?? revogacaoOk)(init);
    }
    throw new Error(`URL inesperada: ${url}`);
  }) as typeof fetch;

  const deps: HandlerDeps = {
    fetchFn,
    supabaseUrl: "http://127.0.0.1:54321",
    anonKey: "anon-mock",
    apple: cenario.config ?? CONFIG,
    prazoAppleMs: cenario.prazoAppleMs,
    timeoutMs: cenario.timeoutMs,
    sqlClient: {
      registrarPedido: () => {
        passos.push("registrar");
        return Promise.resolve();
      },
      query: async () => {
        passos.push("excluir");
        if (cenario.demoraNoBancoMs) await esperar(cenario.demoraNoBancoMs);
        if (cenario.erroNoBanco) throw cenario.erroNoBanco;
        return { dados: RESUMO };
      },
      registrarFalhaDaApple: (detalhes) => {
        gravadas.push({ ...detalhes });
        return cenario.erroAoGravarFalha ? Promise.reject(new Error("banco fora")) : Promise.resolve();
      },
    },
  };

  const originais = { warn: console.warn, info: console.info, error: console.error, log: console.log };
  const captura = (...args: unknown[]) => void logs.push(args.map(String).join(" "));
  Object.assign(console, { warn: captura, info: captura, error: captura, log: captura });
  const global = globalThis as ComEdgeRuntime;
  if (cenario.segundoPlano) global.EdgeRuntime = { waitUntil: (tarefa) => void tarefas.push(tarefa) };
  try {
    const inicio = performance.now();
    const res = await (cenario.entregar ?? handler)(
      new Request("http://localhost", {
        method: "POST",
        headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
        body: JSON.stringify({ confirmar: true, ...(cenario.corpo ?? { apple_authorization_code: CODIGO }) }),
      }),
      deps,
    );
    const respostaMs = performance.now() - inicio;
    const logsNaResposta = [...logs];
    await Promise.all(tarefas);
    return {
      status: res.status,
      corpo: await res.json(),
      passos,
      logs,
      logsNaResposta,
      respostaMs,
      emSegundoPlano: tarefas.length,
      gravadas,
      formularios,
      redirecionamentos,
    };
  } finally {
    delete global.EdgeRuntime;
    Object.assign(console, originais);
  }
}

// `excluir` é a transação que anonimiza os dados e apaga a credencial.
const EXCLUSAO = ["ler_sessao", "registrar", "excluir"];
const COM_REVOGACAO = [...EXCLUSAO, "apple_token", "apple_revoke"];
const vezes = (passos: string[], passo: string) => passos.filter((p) => p === passo).length;

/** A conta saiu inteira: 202 com o mesmo resumo, depois da transação da exclusão. */
function assertExcluida(r: Awaited<ReturnType<typeof excluir>>) {
  assertEquals(r.status, 202);
  assertEquals(r.corpo, RESUMO);
  for (const passo of EXCLUSAO) assert(r.passos.includes(passo), `faltou o passo ${passo}`);
}

/** Uma linha só, começando por `esperado`; o que sobra são os tempos e as tentativas. */
function assertRegistro(logs: string[], esperado: string) {
  assertEquals(logs.length, 1, logs.join("\n"));
  assert(`${logs[0]} `.startsWith(`excluir-conta: ${esperado} `), logs[0]);
}

async function lerJwt(jwt: string) {
  const [cabecalho, carga, assinatura] = jwt.split(".");
  const bytes = (s: string) => Uint8Array.from(atob(s.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
  const assinaturaConfere = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" },
    par.publicKey,
    bytes(assinatura),
    new TextEncoder().encode(`${cabecalho}.${carga}`),
  );
  const ler = (s: string) => JSON.parse(new TextDecoder().decode(bytes(s)));
  return { cabecalho: ler(cabecalho), carga: ler(carga), assinaturaConfere };
}

Deno.test("apple: código do iPhone é trocado e o refresh token revogado, depois da exclusão", async () => {
  const r = await excluir();

  assertExcluida(r);
  assertEquals(r.passos, COM_REVOGACAO);
  const { token, revoke } = r.formularios;
  assertEquals(token.get("grant_type"), "authorization_code");
  assertEquals(token.get("code"), CODIGO);
  assertEquals(token.get("client_id"), BUNDLE);
  assertEquals(token.has("redirect_uri"), false, "o app nativo não manda redirect_uri na autorização");
  assertEquals(revoke.get("client_id"), BUNDLE);
  assertEquals(revoke.get("token"), REFRESH);
  assertEquals(revoke.get("token_type_hint"), "refresh_token");
  assertRegistro(r.logs, "apple_revogada");

  const segredo = await lerJwt(token.get("client_secret")!);
  assertEquals(revoke.get("client_secret"), token.get("client_secret"));
  assertEquals(segredo.assinaturaConfere, true);
  assertEquals(segredo.cabecalho, { alg: "ES256", kid: "CHAVE12345" });
  assertEquals(segredo.carga.iss, "TIME123456");
  assertEquals(segredo.carga.sub, BUNDLE);
  assertEquals(segredo.carga.aud, "https://appleid.apple.com");
  assertEquals(segredo.carga.exp - segredo.carga.iat, 300);
});

Deno.test("apple: código da web usa o Services ID e o redirect_uri configurado", async () => {
  const r = await excluir({ corpo: { apple_authorization_code: CODIGO, apple_origem: "web" } });

  assertExcluida(r);
  assertEquals(r.formularios.token.get("client_id"), SERVICES);
  assertEquals(r.formularios.token.get("redirect_uri"), REDIRECT);
  assertEquals(r.formularios.revoke.get("client_id"), SERVICES);
  assertEquals((await lerJwt(r.formularios.token.get("client_secret")!)).carga.sub, SERVICES);
});

Deno.test("apple: chave em uma linha com \\n literal também assina", async () => {
  const r = await excluir({ config: { ...CONFIG, chavePrivada: PEM.replaceAll("\n", "\\n") } });

  assertExcluida(r);
  assertEquals((await lerJwt(r.formularios.token.get("client_secret")!)).assinaturaConfere, true);
});

Deno.test("apple: sem código (conta sem Apple e apps antigos) nada muda", async () => {
  for (const corpo of [{}, { apple_authorization_code: null }, { apple_origem: "web" }]) {
    const r = await excluir({ corpo });

    assertExcluida(r);
    assertEquals(r.passos, EXCLUSAO);
    assertEquals(r.logs, []);
    assertEquals(r.gravadas, []);
  }
});

Deno.test("apple: código ou origem malformados não recusam o pedido nem chamam a Apple", async () => {
  for (
    const corpo of [
      { apple_authorization_code: 123 },
      { apple_authorization_code: "" },
      { apple_authorization_code: { codigo: CODIGO } },
      { apple_authorization_code: CODIGO, apple_origem: "android" },
    ]
  ) {
    const r = await excluir({ corpo });

    assertExcluida(r);
    assertEquals(r.passos, EXCLUSAO);
    assertRegistro(r.logs, "apple_nao_revogada motivo=pedido_invalido");
    assertEquals(r.gravadas, []);
  }
});

Deno.test("apple: fora do ar (rede e 5xx), a conta é excluída", async () => {
  const casos: [Cenario, string, number][] = [
    [{ token: semRede }, "motivo=apple_fora_do_ar passo=troca", 0],
    [{ token: json(503, "indisponível") }, "motivo=token_recusado status=503 passo=troca", 0],
    [{ revogacao: semRede }, "motivo=apple_fora_do_ar passo=revogacao", 3],
    [{ revogacao: json(500, {}) }, "motivo=revogacao_recusada status=500 passo=revogacao", 3],
  ];
  for (const [cenario, registro, revogacoes] of casos) {
    const r = await excluir({ ...cenario, prazoAppleMs: 400 });

    assertExcluida(r);
    assertRegistro(r.logs, `apple_nao_revogada ${registro}`);
    assertEquals(vezes(r.passos, "apple_token"), 1);
    assertEquals(vezes(r.passos, "apple_revoke"), revogacoes);
    assertEquals(r.gravadas.length, 1);
  }
});

Deno.test("apple: recusando o código ou a revogação, a conta é excluída", async () => {
  const semToken = await excluir({ token: json(400, { error: "invalid_grant" }) });
  assertExcluida(semToken);
  assertEquals(semToken.passos.includes("apple_revoke"), false);
  assertRegistro(semToken.logs, "apple_nao_revogada motivo=token_recusado status=400 erro=invalid_grant");

  const semRevogar = await excluir({ revogacao: json(400, { error: "invalid_client" }) });
  assertExcluida(semRevogar);
  assertRegistro(semRevogar.logs, "apple_nao_revogada motivo=revogacao_recusada status=400 erro=invalid_client");
  assertEquals(vezes(semRevogar.passos, "apple_revoke"), 1, "recusa não é passageira: não se repete");

  // Só código de erro conhecido entra no log: o corpo da Apple não é ecoado.
  const estranho = await excluir({ token: json(400, { error: "pessoa@exemplo.test" }) });
  assertExcluida(estranho);
  assertRegistro(estranho.logs, "apple_nao_revogada motivo=token_recusado status=400");
});

Deno.test("apple: resposta 200 sem token ou ilegível não tenta revogar", async () => {
  for (const token of [json(200, {}), () => Promise.resolve(new Response("<html>", { status: 200 }))]) {
    const r = await excluir({ token });

    assertExcluida(r);
    assertEquals(r.passos.includes("apple_revoke"), false);
    assertRegistro(r.logs, "apple_nao_revogada motivo=resposta_invalida");
  }
});

Deno.test("apple: sem refresh token, revoga o access token", async () => {
  const r = await excluir({ token: tokenDe({}, { access_token: "acesso-sintetico" }) });

  assertExcluida(r);
  assertEquals(r.formularios.revoke.get("token"), "acesso-sintetico");
  assertEquals(r.formularios.revoke.get("token_type_hint"), "access_token");
});

Deno.test("apple: prazo estourado na troca ou na revogação não segura a exclusão", async () => {
  const casos: [Cenario, string][] = [
    [{ token: pendurada }, "motivo=prazo_estourado passo=troca"],
    [{ revogacao: pendurada }, "motivo=prazo_estourado_sem_resposta passo=revogacao"],
  ];
  for (const [cenario, registro] of casos) {
    const inicio = performance.now();
    const r = await excluir({ ...cenario, prazoAppleMs: 600 });

    assertExcluida(r);
    assert(performance.now() - inicio < 2_000, "o prazo não foi aplicado");
    assertRegistro(r.logs, `apple_nao_revogada ${registro}`);
    assertEquals(r.gravadas.length, 1);
  }
});

Deno.test("apple: servidor sem a configuração (ou com ela pela metade) exclui sem chamar a Apple", async () => {
  const vazia = { teamId: "", keyId: "", chavePrivada: "", bundleId: "", servicesId: "", redirectUriWeb: "" };
  const web = { apple_authorization_code: CODIGO, apple_origem: "web" };
  for (
    const cenario of [
      { config: vazia },
      { config: { ...CONFIG, chavePrivada: "" } },
      { config: { ...CONFIG, bundleId: "" } },
      { config: { ...CONFIG, redirectUriWeb: "" }, corpo: web },
      { config: { ...CONFIG, servicesId: "" }, corpo: web },
    ]
  ) {
    const r = await excluir(cenario);

    assertExcluida(r);
    assertEquals(r.passos, EXCLUSAO);
    assertRegistro(r.logs, "apple_nao_revogada motivo=nao_configurada");
  }
});

Deno.test("apple: chave privada ilegível não impede a exclusão", async () => {
  const r = await excluir({ config: { ...CONFIG, chavePrivada: "isto não é uma chave" } });

  assertExcluida(r);
  assertEquals(r.passos, EXCLUSAO);
  assertRegistro(r.logs, "apple_nao_revogada motivo=chave_invalida");
});

Deno.test("apple: exclusão recusada (401, 409) não gasta o código nem revoga", async () => {
  const semSessao = await excluir({ auth: 401 });
  assertEquals(semSessao.status, 401);
  assertEquals(semSessao.passos, ["ler_sessao"]);

  const unico = await excluir({
    erroNoBanco: {
      code: "PGRST",
      message: JSON.stringify({ code: "administrador_unico", message: "administrador_unico", details: null }),
      detail: JSON.stringify({ status: 409 }),
    },
  });
  assertEquals(unico.status, 409);
  assertEquals(unico.passos, EXCLUSAO);
  assertEquals(unico.gravadas, []);
});

Deno.test("apple: exclusão que falhou no banco não gasta o código nem revoga, com ou sem segundo plano", async () => {
  for (const segundoPlano of [true, false]) {
    const r = await excluir({ erroNoBanco: { code: "57014", message: "canceling statement due to statement timeout" }, segundoPlano });

    assertEquals(r.status, 500);
    assertEquals(r.passos, EXCLUSAO, "a conta ficou intacta, e a ligação com a Apple também");
    assertEquals(r.emSegundoPlano, 0);
  }
});

Deno.test("apple: resposta que saiu por falta de prazo ainda revoga, mas só se a exclusão se concluir depois", async (t) => {
  // O banco passa do teto (prazo mais a folga do COMMIT) e responde em seguida.
  const depoisDoTeto = { timeoutMs: 100, demoraNoBancoMs: 100 + FOLGA_DO_COMMIT_MS + 300, segundoPlano: true };

  await t.step("a transação valeu: o erro sai no teto, e a revogação corre em segundo plano", async () => {
    const r = await excluir(depoisDoTeto);

    assertEquals([r.status, r.corpo.code], [500, "erro_interno"]);
    assert(r.respostaMs < depoisDoTeto.demoraNoBancoMs, `respondeu em ${Math.round(r.respostaMs)} ms`);
    assertEquals(r.passos, COM_REVOGACAO);
    assertEquals(r.logsNaResposta.some((l) => l.includes("apple")), false);
    assertRegistro(r.logs.filter((l) => l.includes("apple")), "apple_revogada");
  });
  await t.step("a transação voltou atrás: a Apple nem é chamada, e nada vai para o alerta", async () => {
    const r = await excluir({ ...depoisDoTeto, erroNoBanco: { code: "57014", message: "canceling statement" } });

    assertEquals(r.status, 500);
    assertEquals(r.passos, EXCLUSAO);
    assertEquals(r.gravadas, []);
  });
});

Deno.test("apple: nem o log nem o alerta levam código, token, segredo ou id da conta", async () => {
  for (const cenario of [{}, { token: semRede }, { revogacao: json(400, { error: "invalid_request" }) }]) {
    const r = await excluir(cenario);
    const tudo = `${r.logs.join("\n")} ${JSON.stringify(r.gravadas)}`;

    for (const proibido of [CODIGO, REFRESH, USER_ID, SUB, r.formularios.token.get("client_secret")!]) {
      assertEquals(tudo.includes(proibido), false);
    }
  }
});

// ── O código tem de ser da mesma pessoa que está excluindo ────────────────────

Deno.test("apple: código de outra pessoa não revoga nada, e a conta da sessão é excluída", async () => {
  for (
    const cenario of [
      { token: tokenDe({ sub: SUB_DE_OUTRA }) },
      // Quem vale é o `id` da identidade (o provider_id), não o que estiver em identity_data.
      { identidades: [{ provider: "apple", id: SUB_DE_OUTRA, identity_data: { sub: SUB } }] },
    ]
  ) {
    const r = await excluir(cenario);

    assertExcluida(r);
    assertEquals(r.passos.includes("apple_revoke"), false);
    assertRegistro(r.logs, "apple_nao_revogada motivo=outra_conta_apple");
    assertEquals(r.logs.join().includes(SUB_DE_OUTRA), false);
  }
});

Deno.test("apple: conta sem identidade apple não gasta o código nem chama a Apple", async () => {
  for (
    const identidades of [
      undefined,
      [],
      [{ provider: "google", id: SUB }],
      [{ provider: "apple", identity_data: { sub: SUB } }],
    ]
  ) {
    const r = await excluir({ identidades });

    assertExcluida(r);
    assertEquals(r.passos, EXCLUSAO);
    assertRegistro(r.logs, "apple_nao_revogada motivo=sem_identidade_apple");
  }
});

Deno.test("apple: entre várias identidades, a apple que bate é revogada", async () => {
  const r = await excluir({
    identidades: [{ provider: "google", id: "g" }, { provider: "apple", id: SUB_DE_OUTRA }, IDENTIDADE_APPLE],
  });

  assertExcluida(r);
  assertEquals(r.passos, COM_REVOGACAO);
});

Deno.test("apple: id_token com emissor, público, validade ou formato errado não revoga", async () => {
  const semIdToken = json(200, { refresh_token: REFRESH });
  const ilegivel = json(200, { refresh_token: REFRESH, id_token: "nao-e-um-jwt" });
  for (
    const token of [
      tokenDe({ iss: "https://impostor.exemplo.test" }),
      tokenDe({ aud: SERVICES }), // o código é do iPhone: o público tem de ser o bundle id
      tokenDe({ exp: Math.floor(Date.now() / 1000) - 1 }),
      tokenDe({ exp: undefined }),
      tokenDe({ sub: undefined }),
      semIdToken,
      ilegivel,
    ]
  ) {
    const r = await excluir({ token });

    assertExcluida(r);
    assertEquals(r.passos.includes("apple_revoke"), false);
    assertRegistro(r.logs, "apple_nao_revogada motivo=id_token_invalido");
  }
});

Deno.test("apple: as chamadas à Apple não seguem redirecionamento", async () => {
  const r = await excluir();

  assertEquals(r.redirecionamentos, ["error", "error"]);
});

// ── A Apple não disputa tempo com a exclusão ──────────────────────────────────

Deno.test("apple: lenta (3 s por chamada) é revogada em segundo plano, e o 202 sai sem esperar", async () => {
  const r = await excluir({ token: lenta(3_000, tokenOk), revogacao: lenta(3_000, revogacaoOk), segundoPlano: true });

  assertExcluida(r);
  assert(r.respostaMs < 1_000, `a resposta esperou a Apple: ${Math.round(r.respostaMs)} ms`);
  assertEquals(r.logsNaResposta, []);
  assertEquals(r.emSegundoPlano, 1);
  assertMatch(r.logs.join("\n"), /^excluir-conta: apple_revogada troca_ms=3\d{3} revogacao_ms=3\d{3} revogacao=ok$/);
  assertEquals(r.gravadas, []);
});

Deno.test("apple: revogação que falha uma vez (rede, 503 ou sem resposta) passa na segunda", async () => {
  const casos: [Rota, string][] = [
    [semRede, "apple_fora_do_ar"],
    [json(503, {}), "revogacao_recusada"],
    // A Apple recebeu e não respondeu: na segunda, o 200 vale para token já inválido.
    [pendurada, "revogacao_sem_resposta"],
  ];
  for (const [primeira, desfecho] of casos) {
    const r = await excluir({ revogacao: emSequencia(primeira, revogacaoOk), prazoAppleMs: 300 });

    assertExcluida(r);
    assertEquals(vezes(r.passos, "apple_token"), 1, "o código é de uso único");
    assertEquals(vezes(r.passos, "apple_revoke"), 2);
    assertMatch(r.logs.join("\n"), new RegExp(`^excluir-conta: apple_revogada troca_ms=\\d+ revogacao_ms=\\d+,\\d+ revogacao=${desfecho},ok$`));
    assertEquals(r.gravadas, []);
  }
});

Deno.test("apple: erro depois de uma tentativa sem resposta não vira sucesso, e o registro mostra as duas", async () => {
  const recusa = json(400, { error: "invalid_grant" });
  const r = await excluir({ revogacao: emSequencia(pendurada, recusa), prazoAppleMs: 300 });

  assertExcluida(r);
  assertEquals(vezes(r.passos, "apple_revoke"), 2);
  assertRegistro(r.logs, "apple_nao_revogada motivo=revogacao_recusada status=400 erro=invalid_grant passo=revogacao");
  assertEquals(r.gravadas.length, 1);
  assertEquals(r.gravadas[0].passo, "revogacao");
  assertEquals(r.gravadas[0].revogacao, ["revogacao_sem_resposta", "revogacao_recusada"]);
  assertEquals((r.gravadas[0].revogacao_ms as number[]).length, 2);
});

Deno.test("apple: falha ao gravar o rastro não muda a resposta", async () => {
  for (const segundoPlano of [true, false]) {
    const r = await excluir({ token: semRede, erroAoGravarFalha: true, segundoPlano });

    assertExcluida(r);
    assertEquals(r.logs.length, 2);
    assertEquals(r.logs[1], "excluir-conta: não gravei o rastro da falha da Apple");
  }
});

// Ponta a ponta: HTTP de verdade, com os prazos de produção e sem nada injetado neles. A Apple não
// responde nunca, então o teste dura o prazo dela (20 s).
Deno.test("apple: muda até o prazo, a resposta chega antes de o app desistir, e a falha é registrada", async () => {
  const PRAZO_DO_APP_MS = 15_000; // Android (`TIMEOUT_REQUISICAO_MS`) e web (`conta/dados.ts`)
  const IDA_MS = 150; // e o mesmo na volta: 300 ms de ida e volta
  let noServidorMs = 0;

  const entregar = async (pedido: Request, deps: HandlerDeps) => {
    const servidor = Deno.serve({ port: 0, hostname: "127.0.0.1", onListen: () => {} }, async (req) => {
      await esperar(IDA_MS);
      const inicio = performance.now();
      const res = await handler(req, deps);
      noServidorMs = performance.now() - inicio;
      await esperar(IDA_MS);
      return res;
    });
    try {
      const res = await fetch(`http://127.0.0.1:${servidor.addr.port}`, {
        method: pedido.method,
        headers: pedido.headers,
        body: await pedido.text(),
        signal: AbortSignal.timeout(PRAZO_DO_APP_MS),
      });
      return new Response(await res.text(), res);
    } finally {
      await servidor.shutdown();
    }
  };

  // O banco quase no prazo único (10 s): é o pior caso que ainda responde 202.
  const r = await excluir({ token: pendurada, demoraNoBancoMs: 9_800, segundoPlano: true, entregar });

  assertExcluida(r);
  assert(noServidorMs < 10_500, `a Apple atrasou a resposta: ${Math.round(noServidorMs)} ms`);
  assertEquals(r.logsNaResposta, [], "a Apple ainda não tinha terminado quando a resposta saiu");
  assertRegistro(r.logs, "apple_nao_revogada motivo=prazo_estourado passo=troca");
  assertEquals(r.gravadas.length, 1);
  const { troca_ms, ...resto } = r.gravadas[0];
  assertEquals(resto, { motivo: "prazo_estourado", passo: "troca" });
  assert((troca_ms as number) >= 19_000 && (troca_ms as number) < 22_000, `prazo aplicado: ${troca_ms} ms`);
});

// ── Cada passo com o seu prazo ────────────────────────────────────────────────

Deno.test("apple: troca que quase esgota o prazo dela não encurta o da revogação", async () => {
  // Juntas passam de 1,2 s; cada uma cabe no seu passo.
  const r = await excluir({ token: lenta(1_000, tokenOk), revogacao: lenta(300, revogacaoOk), prazoAppleMs: 1_200 });

  assertExcluida(r);
  assertEquals(vezes(r.passos, "apple_revoke"), 1);
  assertRegistro(r.logs, "apple_revogada");
});

Deno.test("apple: o rótulo diz quando o prazo do passo cortou uma tentativa no meio", async () => {
  // Três tentativas de um terço cada, mais as pausas: a terceira é cortada pelo prazo do passo.
  const r = await excluir({ revogacao: pendurada, prazoAppleMs: 600 });

  assertExcluida(r);
  assertEquals(r.gravadas.length, 1);
  assertEquals(r.gravadas[0].motivo, "prazo_estourado_sem_resposta");
  assertEquals(r.gravadas[0].revogacao, [
    "revogacao_sem_resposta",
    "revogacao_sem_resposta",
    "prazo_estourado_sem_resposta",
  ]);
});

// ── Alerta só para o que é do nosso lado ou da Apple ──────────────────────────

Deno.test("apple: falha do servidor, da rede ou da Apple vai para o alerta", async () => {
  const casos: [string, Cenario][] = [
    ["nao_configurada", { config: { ...CONFIG, bundleId: "" } }],
    ["chave_invalida", { config: { ...CONFIG, chavePrivada: "isto não é uma chave" } }],
    ["token_recusado", { token: json(400, { error: "invalid_client" }) }],
    ["token_recusado", { token: json(400, { error: "unauthorized_client" }) }],
    ["token_recusado", { token: json(400, {}) }],
    ["token_recusado", { token: json(503, {}) }],
    ["apple_fora_do_ar", { token: semRede }],
    ["prazo_estourado", { token: pendurada }],
    ["resposta_invalida", { token: json(200, {}) }],
    ["id_token_invalido", { token: tokenDe({ iss: "https://impostor.exemplo.test" }) }],
    ["revogacao_recusada", { revogacao: json(400, { error: "invalid_grant" }) }],
    ["prazo_estourado_sem_resposta", { revogacao: pendurada }],
  ];
  for (const [motivo, cenario] of casos) {
    const r = await excluir({ ...cenario, prazoAppleMs: 300 });

    assertExcluida(r);
    assertEquals(r.gravadas.map((g) => g.motivo), [motivo]);
  }
});

Deno.test("apple: o que depende só do que o app ou a pessoa mandou fica no log, sem alerta", async () => {
  const casos: [string, Cenario][] = [
    ["pedido_invalido", { corpo: { apple_authorization_code: 123 } }],
    ["sem_identidade_apple", { identidades: [] }],
    ["outra_conta_apple", { token: tokenDe({ sub: SUB_DE_OUTRA }) }],
    ["token_recusado status=400 erro=invalid_grant", { token: json(400, { error: "invalid_grant" }) }],
  ];
  for (const [registro, cenario] of casos) {
    const r = await excluir(cenario);

    assertExcluida(r);
    assertRegistro(r.logs, `apple_nao_revogada motivo=${registro}`);
    assertEquals(r.gravadas, []);
  }
});

Deno.test("apple: dois pedidos com o mesmo código, o segundo não alerta", async () => {
  // A Apple aceita o código uma vez só.
  const token = emSequencia(tokenOk, json(400, { error: "invalid_grant" }));

  const primeira = await excluir({ token });
  const segunda = await excluir({ token });

  assertExcluida(primeira);
  assertRegistro(primeira.logs, "apple_revogada");
  assertExcluida(segunda);
  assertEquals([...primeira.gravadas, ...segunda.gravadas], []);
});

// ── Nada daqui lança ──────────────────────────────────────────────────────────

Deno.test("apple: erro ao montar o sinal da tentativa vira falha registrada, não exceção", async () => {
  const original = AbortSignal.any;
  AbortSignal.any = () => {
    throw new TypeError("sinal indisponível");
  };
  try {
    const r = await excluir({ prazoAppleMs: 300 });

    assertExcluida(r);
    assertRegistro(r.logs, "apple_nao_revogada motivo=apple_fora_do_ar passo=revogacao");
    assertEquals(r.gravadas.length, 1);
  } finally {
    AbortSignal.any = original;
  }
});

Deno.test("apple: erro inesperado na revogação não muda a resposta, com ou sem segundo plano", async () => {
  const config = Object.defineProperty({ ...CONFIG }, "teamId", {
    get(): string {
      throw new Error("inesperado");
    },
  });
  for (const segundoPlano of [true, false]) {
    const r = await excluir({ config, segundoPlano });

    assertExcluida(r);
    assertEquals(r.logs, ["excluir-conta: a revogação da Apple parou num erro inesperado"]);
  }
});
