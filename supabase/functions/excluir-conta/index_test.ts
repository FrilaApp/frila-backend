import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.19";
import { handler, HandlerDeps, tratarErroBanco } from "./index.ts";

const MOCK_USER_ID = "a1111111-1111-4000-8000-000000000001";
const MOCK_URL = "http://127.0.0.1:54321";
const MOCK_ANON = "anon-key-mock";
const MOCK_DB_URL = "postgresql://mock:mock@localhost:5432/mock";

function mockDeps(opcoes: {
  authOk?: boolean;
  dbErro?: { code: string; message: string; detail?: string };
  dbRetorno?: Record<string, unknown>;
  ordem?: string[];
  erroAoRegistrar?: { code: string; message: string };
  timeoutMs?: number;
}): HandlerDeps {
  const authOk = opcoes.authOk ?? true;

  const fetchFn = (input: string | URL | Request): Promise<Response> => {
    const urlStr = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;

    if (urlStr.includes("/auth/v1/user")) {
      if (!authOk) {
        return Promise.resolve(new Response(JSON.stringify({ error: "invalid_jwt" }), { status: 401 }));
      }
      return Promise.resolve(new Response(JSON.stringify({ id: MOCK_USER_ID }), { status: 200 }));
    }

    // A credencial sai pelo banco, na mesma transação dos dados. Voltar à Admin API traria de volta o
    // segundo passo que podia falhar com a conta já anonimizada.
    if (urlStr.includes("/auth/v1/admin/")) throw new Error("a exclusão não chama a Admin API");

    return Promise.resolve(new Response("Not Found", { status: 404 }));
  };

  const sqlClient = {
    // `ordem` registra a sequência das chamadas ao banco. O cartão SHUDSozj é sobre ordem:
    // registrar o pedido **depois** de tentar a exclusão não deixa rastro de nada.
    registrarPedido: (_userId: string) => {
      opcoes.ordem?.push("registrar");
      if (opcoes.erroAoRegistrar) {
        return Promise.reject(opcoes.erroAoRegistrar);
      }
      return Promise.resolve();
    },
    query: (_userId: string) => {
      opcoes.ordem?.push("excluir");
      if (opcoes.dbErro) {
        return Promise.reject(opcoes.dbErro);
      }
      return Promise.resolve({
        dados: opcoes.dbRetorno ?? {
          perfil_removido_em: "2026-09-26T12:00:00Z",
          dados_apagados_ate: "2026-10-11",
          turnos_cancelados: 1,
        },
      });
    },
    registrarFalhaDaApple: () => Promise.resolve(),
  };

  return {
    fetchFn: fetchFn as typeof fetch,
    sqlClient,
    supabaseUrl: MOCK_URL,
    anonKey: MOCK_ANON,
    dbUrl: MOCK_DB_URL,
    timeoutMs: opcoes.timeoutMs,
  };
}

Deno.test("recusa método que não seja POST (405)", async () => {
  const resposta = await handler(new Request("http://localhost", { method: "GET" }));
  assertEquals(resposta.status, 405);
  const corpo = await resposta.json();
  assertEquals(corpo.code, "metodo_nao_permitido");
});

Deno.test("recusa POST sem token Bearer (401)", async () => {
  const resposta = await handler(new Request("http://localhost", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ confirmar: true }),
  }));
  assertEquals(resposta.status, 401);
  const corpo = await resposta.json();
  assertEquals(corpo.code, "nao_autenticado");
});

Deno.test("exige campo confirmar como true (422)", async () => {
  const respostaFalso = await handler(new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-teste",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ confirmar: false }),
  }));
  assertEquals(respostaFalso.status, 422);

  const respostaSemCorpo = await handler(new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-teste",
      "Content-Type": "application/json",
    },
    body: "{}",
  }));
  assertEquals(respostaSemCorpo.status, 422);
});

Deno.test("recusa token rejeitado pelo Supabase Auth (401)", async () => {
  const deps = mockDeps({ authOk: false });
  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-expirado",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );
  assertEquals(resposta.status, 401);
  const corpo = await resposta.json();
  assertEquals(corpo.code, "nao_autenticado");
});

Deno.test("propaga conflito 409 administrador_unico", async () => {
  const deps = mockDeps({
    dbErro: {
      code: "PGRST",
      message: JSON.stringify({
        code: "administrador_unico",
        message: "administrador_unico",
        details: null,
      }),
      detail: JSON.stringify({ status: 409, headers: {} }),
    },
  });

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 409);
  const corpo = await resposta.json();
  assertEquals(corpo.code, "administrador_unico");
});

Deno.test("sucesso: a exclusão no banco responde 202 com o resumo, sem chamar a Admin API", async () => {
  const deps = mockDeps({
    dbRetorno: {
      perfil_removido_em: "2026-09-26T12:00:00Z",
      dados_apagados_ate: "2026-10-11",
      turnos_cancelados: 2,
    },
  });

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 202);
  const corpo = await resposta.json();
  assertEquals(corpo.turnos_cancelados, 2);
  assertEquals(corpo.dados_apagados_ate, "2026-10-11");
  assertEquals(corpo.perfil_removido_em, "2026-09-26T12:00:00Z");
});

Deno.test("idempotência: conta autenticada sem registro em public.usuario retorna 202", async () => {
  const deps = mockDeps({
    dbRetorno: {
      perfil_removido_em: "2026-09-26T12:00:00Z",
      dados_apagados_ate: "2026-10-11",
      turnos_cancelados: 0,
    },
  });

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 202);
  const corpo = await resposta.json();
  assertEquals(corpo.turnos_cancelados, 0);
});

Deno.test("falha fechado sem variáveis de ambiente obrigatórias", async () => {
  await assertRejects(
    () =>
      handler(
        new Request("http://localhost", {
          method: "POST",
          headers: {
            Authorization: "Bearer token-valido",
            "Content-Type": "application/json",
          },
          body: JSON.stringify({ confirmar: true }),
        }),
        {
          fetchFn: (() => Promise.resolve(new Response("ok"))) as typeof fetch,
          supabaseUrl: "",
        },
      ),
    Error,
    "SUPABASE_URL é obrigatório",
  );
});

Deno.test("mapeamento de erros do banco: tratarErroBanco lida com PGRST e erros genéricos", async () => {
  // 1. Erro PGRST com status 409
  const erroPg409 = {
    code: "PGRST",
    message: JSON.stringify({ code: "administrador_unico", message: "administrador_unico", details: null }),
    detail: JSON.stringify({ status: 409, headers: {} }),
  };
  const resp409 = tratarErroBanco(erroPg409);
  assertEquals(resp409.status, 409);
  const corpo409 = await resp409.json();
  assertEquals(corpo409.code, "administrador_unico");

  // 2. Erro PGRST sem detail numérico cai no default 400
  const erroPgSemStatus = {
    code: "PGRST",
    message: JSON.stringify({ code: "invalido", message: "invalido", details: null }),
    detail: "not a json",
  };
  const respSemStatus = tratarErroBanco(erroPgSemStatus);
  assertEquals(respSemStatus.status, 400);

  // 3. Erro genérico de conexão/banco devolve 500 erro_interno
  const erroGenerico = new Error("Connection terminated");
  const resp500 = tratarErroBanco(erroGenerico);
  assertEquals(resp500.status, 500);
  const corpo500 = await resp500.json();
  assertEquals(corpo500.code, "erro_interno");

  // 4. Erro PGRST com mensagem que não é JSON devolve 500 erro_interno sem ecoar mensagem crua (RN15 / AUDITORIA-EDGE-SEG.md)
  const erroPgNaoJson = {
    code: "PGRST",
    message: "syntax error at or near 'SELECT table_name FROM ...'",
    detail: "internal database schema info",
  };
  const respNaoJson = tratarErroBanco(erroPgNaoJson);
  assertEquals(respNaoJson.status, 500);
  const corpoNaoJson = await respNaoJson.json();
  assertEquals(corpoNaoJson.code, "erro_interno");
  assertEquals(corpoNaoJson.message, "erro_interno");
  assertEquals(corpoNaoJson.details, null);
});

// ── SHUDSozj: o pedido de exclusão deixa rastro ───────────────────────────────
//
// O rastro só existe se o registro vier antes. `privado.excluir_conta` roda numa transação
// só; quando ela volta atrás — 40P01, medido em 6 de 50 rodadas do cenário 9 do
// corrida-ciclo.sh —, tudo que ela escreveu volta junto. Registrar depois, ou registrar
// dentro, não resolve: o pedido tem de estar comitado antes de a exclusão ser tentada.

Deno.test("SHUDSozj: o pedido é registrado antes de a exclusão ser tentada", async () => {
  const ordem: string[] = [];
  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
      body: JSON.stringify({ confirmar: true }),
    }),
    mockDeps({ ordem }),
  );
  assertEquals(resposta.status, 202);
  assertEquals(ordem, ["registrar", "excluir"]);
});

Deno.test("SHUDSozj: exclusão que volta atrás não desfaz o registro do pedido", async () => {
  const ordem: string[] = [];
  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
      body: JSON.stringify({ confirmar: true }),
    }),
    mockDeps({ ordem, dbErro: { code: "40P01", message: "deadlock detected" } }),
  );
  // O titular recebe erro, como antes. A diferença é que o pedido já ficou registrado.
  assertEquals(resposta.status >= 400, true);
  assertEquals(ordem, ["registrar", "excluir"]);
});

Deno.test("SHUDSozj: sem conseguir registrar o pedido, a exclusão não é tentada", async () => {
  const ordem: string[] = [];
  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
      body: JSON.stringify({ confirmar: true }),
    }),
    mockDeps({ ordem, erroAoRegistrar: { code: "53300", message: "too many connections" } }),
  );
  // Falha fechado de propósito: excluir sem rastro é o defeito que este cartão conserta.
  assertEquals(resposta.status, 500);
  assertEquals((await resposta.json()).code, "erro_interno");
  assertEquals(ordem, ["registrar"]);
});

// ── Lacuna 2: Resiliência a timeout e falhas de rede no Auth ───────

Deno.test("resiliência: timeout ao validar token em /auth/v1/user retorna 502 erro_interno", async () => {
  let chamouRegistrar = false;
  const deps = mockDeps({
    timeoutMs: 20,
  });
  deps.sqlClient = {
    ...deps.sqlClient!,
    registrarPedido: (_id) => {
      chamouRegistrar = true;
      return Promise.resolve();
    },
  };
  deps.fetchFn = (input, init) => {
    const urlStr = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (urlStr.includes("/auth/v1/user")) {
      return new Promise<Response>((resolve, reject) => {
        // Se a mutação remover signal: AbortSignal.timeout(timeoutMs), resolve com 200 retornando usuário válido
        if (!init?.signal) {
          resolve(new Response(JSON.stringify({ id: MOCK_USER_ID }), { status: 200 }));
          return;
        }
        if (init.signal.aborted) {
          reject(new DOMException("The signal has been aborted due to timeout.", "TimeoutError"));
          return;
        }
        init.signal.addEventListener("abort", () => {
          reject(new DOMException("The signal has been aborted due to timeout.", "TimeoutError"));
        });
      });
    }
    return Promise.resolve(new Response("Not Found", { status: 404 }));
  };

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 502);
  const corpo = await resposta.json();
  assertEquals(corpo, { code: "erro_interno", message: "erro_interno", details: null });
  assertEquals(chamouRegistrar, false, "Sob timeout em /auth/v1/user, a execução não deve chegar ao registrarPedido");
});

Deno.test("resiliência: erro de rede ao validar token em /auth/v1/user retorna 502 erro_interno", async () => {
  let chamouRegistrar = false;
  const deps = mockDeps({});
  deps.sqlClient = {
    ...deps.sqlClient!,
    registrarPedido: (_id) => {
      chamouRegistrar = true;
      return Promise.resolve();
    },
  };
  deps.fetchFn = (input, _init) => {
    const urlStr = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (urlStr.includes("/auth/v1/user")) {
      return Promise.reject(new TypeError("fetch failed: DNS lookup failed"));
    }
    return Promise.resolve(new Response("Not Found", { status: 404 }));
  };

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 502);
  const corpo = await resposta.json();
  assertEquals(corpo, { code: "erro_interno", message: "erro_interno", details: null });
  assertEquals(chamouRegistrar, false, "Sob erro de rede em /auth/v1/user, não deve registrar pedido");
});

Deno.test("resiliência: resposta malformada (JSON inválido) em /auth/v1/user retorna 502 erro_interno", async () => {
  const deps = mockDeps({});
  deps.fetchFn = (input, _init) => {
    const urlStr = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (urlStr.includes("/auth/v1/user")) {
      return Promise.resolve(
        new Response("<html>Bad Gateway from upstream proxy</html>", {
          status: 200,
          headers: { "Content-Type": "text/html" },
        }),
      );
    }
    return Promise.resolve(new Response("Not Found", { status: 404 }));
  };

  const resposta = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "Bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    deps,
  );

  assertEquals(resposta.status, 502);
  const corpo = await resposta.json();
  assertEquals(corpo, { code: "erro_interno", message: "erro_interno", details: null });
});

// Cartão C3o9kjC3 (item 112): o Auth fora do ar (5xx em /auth/v1/user) não é "token inválido". Dizer 401 faz o app derrubar a sessão de
// quem só pegou o Auth num momento ruim; o certo é o mesmo 502 erro_interno que a função já devolve para timeout, falha de rede e
// corpo ilegível do mesmo /auth/v1/user. Só 4xx do Auth (token recusado) continua 401.
function depsComAuthRespondendo(status: number, ordem: string[]): HandlerDeps {
  const deps = mockDeps({ ordem });
  deps.fetchFn = (input, _init) => {
    const urlStr = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (urlStr.includes("/auth/v1/user")) {
      return Promise.resolve(new Response(JSON.stringify({ message: "x" }), { status, headers: { "Content-Type": "application/json" } }));
    }
    return Promise.resolve(new Response("Not Found", { status: 404 }));
  };
  return deps;
}

function pedido(): Request {
  return new Request("http://localhost", {
    method: "POST",
    headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
    body: JSON.stringify({ confirmar: true }),
  });
}

Deno.test("C3o9kjC3: 5xx do Auth em /auth/v1/user devolve 502 erro_interno, não 401, e não toca no banco", async () => {
  for (const statusDoAuth of [500, 502, 503, 504, 599]) {
    const ordem: string[] = [];
    const resposta = await handler(pedido(), depsComAuthRespondendo(statusDoAuth, ordem));

    assertEquals(resposta.status, 502, `Auth ${statusDoAuth}`);
    assertEquals(await resposta.json(), { code: "erro_interno", message: "erro_interno", details: null }, `Auth ${statusDoAuth}`);
    assertEquals(ordem, [], `Auth ${statusDoAuth}: nada pode ser registrado nem excluído`);
  }
});

Deno.test("C3o9kjC3: 4xx do Auth continua 401 nao_autenticado (token recusado), e não toca no banco", async () => {
  for (const statusDoAuth of [400, 401, 403, 404, 499]) {
    const ordem: string[] = [];
    const resposta = await handler(pedido(), depsComAuthRespondendo(statusDoAuth, ordem));

    assertEquals(resposta.status, 401, `Auth ${statusDoAuth}`);
    assertEquals(await resposta.json(), { code: "nao_autenticado", message: "nao_autenticado", details: null }, `Auth ${statusDoAuth}`);
    assertEquals(ordem, [], `Auth ${statusDoAuth}: nada pode ser registrado nem excluído`);
  }
});

Deno.test("porta: validacao estrita do formato Authorization Bearer rejeita malformados e aceita case-insensitive", async () => {
  const esquemasInvalidos = [
    "Basic dXNlcjpwYXNz",
    "Token token-valido",
    "Digest username=abc",
    "Bearer",
    "Bearer ",
    "X Bearer token-valido",
    "Bearer token-valido extra",
    "Bearertoken-valido",
  ];

  for (const auth of esquemasInvalidos) {
    let chamouFetch = false;
    let chamouDb = false;

    const deps = mockDeps({});
    deps.fetchFn = () => {
      chamouFetch = true;
      return Promise.resolve(new Response("{}", { status: 200 }));
    };
    deps.sqlClient = {
      registrarPedido: () => {
        chamouDb = true;
        return Promise.resolve();
      },
      query: () => {
        chamouDb = true;
        return Promise.resolve({ dados: {} });
      },
      registrarFalhaDaApple: () => Promise.resolve(),
    };

    const resposta = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: {
          Authorization: auth,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ confirmar: true }),
      }),
      deps,
    );

    assertEquals(resposta.status, 401, `Esquema '${auth}' deveria ser recusado com 401`);
    const corpo = await resposta.json();
    assertEquals(corpo.code, "nao_autenticado");
    assertEquals(chamouFetch, false, `Esquema '${auth}' não deve chamar Auth`);
    assertEquals(chamouDb, false, `Esquema '${auth}' não deve tocar no banco`);
  }

  // Caso positivo com flag case-insensitive ("bearer token-valido")
  let chamouFetchPositivo = false;
  const depsPositivo = mockDeps({});
  depsPositivo.fetchFn = () => {
    chamouFetchPositivo = true;
    return Promise.resolve(new Response(JSON.stringify({ id: MOCK_USER_ID }), { status: 200 }));
  };

  const respostaPositiva = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: {
        Authorization: "bearer token-valido",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ confirmar: true }),
    }),
    depsPositivo,
  );
  assertEquals(respostaPositiva.status, 202, "bearer em minúsculo deve ser aceito na porta pela flag /i");
  assertEquals(chamouFetchPositivo, true);
});

const ORIGEM_PERMITIDA = "https://painel.exemplo.test";
const ORIGEM_FORA = "https://site-malicioso.com";

function requisicaoComOrigem(origem: string, metodo = "POST"): Request {
  const init: RequestInit = {
    method: metodo,
    headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json", Origin: origem },
  };
  if (metodo === "POST") init.body = JSON.stringify({ confirmar: true });
  return new Request("http://localhost/functions/v1/excluir-conta", init);
}

function depsComCors(origensCors: string, opcoes: Parameters<typeof mockDeps>[0] = {}): HandlerDeps {
  return { ...mockDeps(opcoes), origensCors };
}

Deno.test("seguranca CORS / lista vazia: requisicao OPTIONS recebe 405 metodo_nao_permitido e nao expoe Access-Control-Allow-Origin", async () => {
  const res = await handler(requisicaoComOrigem(ORIGEM_FORA, "OPTIONS"), depsComCors(""));

  assertEquals(res.status, 405);
  const corpo = await res.json();
  assertEquals(corpo.code, "metodo_nao_permitido");
  assertEquals(res.headers.get("Access-Control-Allow-Origin"), null, "nao deve refletir nem conceder CORS curinga");
  assertEquals(res.headers.get("Vary"), null, "lista vazia preserva o comportamento anterior");
});

Deno.test("cors excluir-conta: preflight de origem na lista devolve 204 com ACAO igual a origem, Vary e sem tocar em Auth nem banco", async () => {
  const ordem: string[] = [];
  let chamouFetch = false;
  const deps = depsComCors(ORIGEM_PERMITIDA, { ordem });
  const fetchOriginal = deps.fetchFn!;
  deps.fetchFn = ((...args: Parameters<typeof fetch>) => {
    chamouFetch = true;
    return fetchOriginal(...args);
  }) as typeof fetch;

  const res = await handler(requisicaoComOrigem(ORIGEM_PERMITIDA, "OPTIONS"), deps);

  assertEquals(res.status, 204);
  assertEquals(res.headers.get("Access-Control-Allow-Origin"), ORIGEM_PERMITIDA);
  assertEquals(res.headers.get("Access-Control-Allow-Methods"), "POST, OPTIONS");
  assertEquals(res.headers.get("Access-Control-Allow-Headers"), "authorization, content-type, apikey, x-client-info");
  assertEquals(res.headers.get("Vary"), "Origin");
  assertEquals(res.headers.get("Access-Control-Allow-Credentials"), null);
  assertEquals(ordem, [], "preflight nao deve tocar no banco");
  assertEquals(chamouFetch, false, "preflight nao deve chamar Auth");
});

Deno.test("cors excluir-conta: preflight de origem fora da lista nao recebe ACAO", async () => {
  const res = await handler(requisicaoComOrigem(ORIGEM_FORA, "OPTIONS"), depsComCors(ORIGEM_PERMITIDA));

  assertEquals(res.status, 405);
  assertEquals((await res.json()).code, "metodo_nao_permitido");
  assertEquals(res.headers.get("Access-Control-Allow-Origin"), null);
  assertEquals(res.headers.get("Vary"), "Origin");
});

Deno.test("cors excluir-conta: POST real de origem na lista leva ACAO e Vary", async () => {
  const res = await handler(requisicaoComOrigem(ORIGEM_PERMITIDA), depsComCors(ORIGEM_PERMITIDA));

  assertEquals(res.status, 202);
  assertEquals(res.headers.get("Access-Control-Allow-Origin"), ORIGEM_PERMITIDA);
  assertEquals(res.headers.get("Vary"), "Origin");
});

Deno.test("cors excluir-conta: POST real de origem fora da lista nao leva ACAO", async () => {
  const res = await handler(requisicaoComOrigem(ORIGEM_FORA), depsComCors(ORIGEM_PERMITIDA));

  assertEquals(res.status, 202);
  assertEquals(res.headers.get("Access-Control-Allow-Origin"), null);
  assertEquals(res.headers.get("Vary"), "Origin");
});

Deno.test("cors excluir-conta: 401, 422 e 500 de origem na lista tambem levam ACAO", async () => {
  const r401 = await handler(requisicaoComOrigem(ORIGEM_PERMITIDA), depsComCors(ORIGEM_PERMITIDA, { authOk: false }));
  assertEquals(r401.status, 401);
  assertEquals(r401.headers.get("Access-Control-Allow-Origin"), ORIGEM_PERMITIDA);

  const semConfirmar = new Request("http://localhost/functions/v1/excluir-conta", {
    method: "POST",
    headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json", Origin: ORIGEM_PERMITIDA },
    body: JSON.stringify({}),
  });
  const r422 = await handler(semConfirmar, depsComCors(ORIGEM_PERMITIDA));
  assertEquals(r422.status, 422);
  assertEquals(r422.headers.get("Access-Control-Allow-Origin"), ORIGEM_PERMITIDA);

  const r500 = await handler(
    requisicaoComOrigem(ORIGEM_PERMITIDA),
    depsComCors(ORIGEM_PERMITIDA, { erroAoRegistrar: { code: "XX000", message: "falha" } }),
  );
  assertEquals(r500.status, 500);
  assertEquals(r500.headers.get("Access-Control-Allow-Origin"), ORIGEM_PERMITIDA);
});

Deno.test("cors excluir-conta: asterisco na configuracao nao vira curinga", async () => {
  const original = console.warn;
  console.warn = () => {};
  try {
    const res = await handler(requisicaoComOrigem(ORIGEM_FORA), depsComCors("*"));
    assertEquals(res.headers.get("Access-Control-Allow-Origin"), null);
    const pre = await handler(requisicaoComOrigem(ORIGEM_FORA, "OPTIONS"), depsComCors("*"));
    assertEquals(pre.status, 405);
    assertEquals(pre.headers.get("Access-Control-Allow-Origin"), null);
  } finally {
    console.warn = original;
  }
});

Deno.test("excluir-conta: corpo com JSON quebrado ou invalido retorna 422 campo_obrigatorio confirmar", async () => {
  const deps = mockDeps({});
  const req = new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-valido",
      "Content-Type": "application/json",
    },
    body: "{ json-quebrado",
  });
  const res = await handler(req, deps);
  assertEquals(res.status, 422);
  const json = await res.json();
  assertEquals(json.code, "campo_obrigatorio");
  assertEquals(json.details, "confirmar");
});

Deno.test("excluir-conta: usuario sem campo id string em auth/v1/user retorna 401 nao_autenticado", async () => {
  const deps = mockDeps({});
  deps.fetchFn = () => Promise.resolve(new Response(JSON.stringify({ id: 12345 }), { status: 200 }));

  const req = new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-valido",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ confirmar: true }),
  });
  const res = await handler(req, deps);
  assertEquals(res.status, 401);
  const json = await res.json();
  assertEquals(json.code, "nao_autenticado");
});

Deno.test("excluir-conta: falha em registrarPedido retorna 500 erro_interno", async () => {
  const deps = mockDeps({});
  deps.sqlClient = {
    registrarPedido: () => Promise.reject(new Error("Falha no banco ao registrar pedido")),
    query: () => Promise.resolve({ dados: {} }),
    registrarFalhaDaApple: () => Promise.resolve(),
  };

  const req = new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-valido",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ confirmar: true }),
  });
  const res = await handler(req, deps);
  assertEquals(res.status, 500);
  const json = await res.json();
  assertEquals(json.code, "erro_interno");
});

Deno.test("excluir-conta: falha de rede em auth/v1/user retorna 502 erro_interno", async () => {
  const depsAuthErro = mockDeps({});
  depsAuthErro.fetchFn = () => Promise.reject(new TypeError("Failed to fetch auth"));

  const req = new Request("http://localhost", {
    method: "POST",
    headers: {
      Authorization: "Bearer token-valido",
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ confirmar: true }),
  });
  const resAuthErro = await handler(req, depsAuthErro);
  assertEquals(resAuthErro.status, 502);
});
