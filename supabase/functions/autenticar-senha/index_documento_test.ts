import { assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.19";
import { hashSha256Hex } from "../_compartilhado/dispositivo_auth.ts";
import {
  OPCOES_DO_BANCO,
  ORCAMENTO_GOTRUE_DOCUMENTO_MS,
  PISO_LOGIN_DOCUMENTO_MS,
  TIMEOUT_GOTRUE_CHAMADA_DOCUMENTO_MS,
  type AutenticarSenhaDb,
  tratarAutenticarSenha,
} from "./index.ts";

const DOCUMENTO = "12ABC34501DE35";
const SENHA = "senha-sintetica-do-teste";
const URL = "https://proj.supabase.co";
const DEPS = { supabaseUrl: URL, anonKey: "anon-test", pepper: "pepper-test" };

type Candidata = { usuario_id: string; email: string };

function jwt(sessionId: string): string {
  const header = btoa(JSON.stringify({ alg: "HS256", typ: "JWT" })).replace(/=/g, "");
  const payload = btoa(JSON.stringify({ session_id: sessionId })).replace(/=/g, "");
  return `${header}.${payload}.assinatura-falsa`;
}

function sessao(candidata: Candidata, sessionId: string) {
  return {
    access_token: jwt(sessionId),
    token_type: "bearer",
    expires_in: 3600,
    refresh_token: `refresh-${sessionId}`,
    user: { id: candidata.usuario_id, email: candidata.email },
  };
}

function req(identifier = DOCUMENTO, extra: Record<string, unknown> = {}, ip = "198.51.100.44"): Request {
  return new Request("https://local/functions/v1/autenticar-senha", {
    method: "POST",
    headers: { "Content-Type": "application/json", "cf-connecting-ip": ip },
    body: JSON.stringify({ identificador: identifier, senha: SENHA, plataforma: "ios", ...extra }),
  });
}

function ambiente(
  candidatas: Candidata[],
  responderGoTrue: (email: string, n: number) => Response | Promise<Response>,
  statusResolucao = 200,
  dispositivoValido = false,
  duracaoGoTrueMs = 40,
) {
  let agora = 0;
  const avancos: number[] = [];
  const chamadasGoTrue: string[] = [];
  const chamadasLogout: string[] = [];
  const chamadasResolucao: Array<{ documento: string; ipHash: string }> = [];
  const limites: Array<{ chave: string; limite: number; janela: number }> = [];
  const timeoutsGoTrue: number[] = [];
  const revogacoesDb: Array<{ sessionId: string | null; usuarioId: string }> = [];
  const timeoutsPorSinal = new WeakMap<AbortSignal, number>();
  let numeroGoTrue = 0;
  const db: AutenticarSenhaDb = {
    consumirRateLimit: (chave, limite, janela) => {
      agora += 10;
      limites.push({ chave, limite, janela });
      return Promise.resolve(true);
    },
    resolverCandidatasDocumento: (documento, ipHash) => {
      agora += 25;
      chamadasResolucao.push({ documento, ipHash });
      return Promise.resolve(statusResolucao === 200
        ? { status: 200, candidatas }
        : { status: statusResolucao, code: statusResolucao === 429 ? "limite_excedido" : "indisponivel" });
    },
    validarEMarcarDispositivo: () => Promise.resolve({ valido: dispositivoValido, expira_em: "2026-12-24T00:00:00Z" }),
    criarDesafio: () => Promise.resolve({
      desafio_id: "11111111-1111-4111-8111-111111111111",
      expira_em: "2026-12-16T12:10:00Z",
    }),
    revogarSessaoPontual: (sessionId, usuarioId) => {
      revogacoesDb.push({ sessionId, usuarioId });
      return Promise.resolve();
    },
  };
  const fetchFn: typeof fetch = async (input, init) => {
    const url = String(input);
    if (url.includes("grant_type=password")) {
      const body = typeof init?.body === "string" ? JSON.parse(init.body) : {};
      chamadasGoTrue.push(url);
      const ordinal = ++numeroGoTrue;
      const signal = init?.signal;
      const timeoutMs = signal instanceof AbortSignal ? timeoutsPorSinal.get(signal) : undefined;
      if (timeoutMs !== undefined) timeoutsGoTrue.push(timeoutMs);
      if (timeoutMs !== undefined && timeoutMs < duracaoGoTrueMs) {
        agora += timeoutMs;
        throw new DOMException("tempo limite simulado", "TimeoutError");
      }
      agora += duracaoGoTrueMs;
      return responderGoTrue(String(body.email), ordinal);
    }
    if (url.includes("/auth/v1/logout?scope=local")) {
      chamadasLogout.push(url);
      return new Response(null, { status: 204 });
    }
    if (url.includes("grant_type=refresh_token")) {
      const titular = candidatas[0];
      return titular ? Response.json(sessao(titular, "sess-final")) : Response.json({});
    }
    if (url.includes("/auth/v1/otp")) return Response.json({});
    throw new Error("endpoint inesperado");
  };
  return {
    deps: {
      ...DEPS,
      db,
      fetchFn,
      agoraMonotonicaMs: () => agora,
      esperar: async (ms: number) => {
        avancos.push(ms);
        agora += ms;
      },
      criarSinalTimeout: (ms: number) => {
        const signal = new AbortController().signal;
        timeoutsPorSinal.set(signal, ms);
        return signal;
      },
    },
    avancos,
    chamadasGoTrue,
    chamadasLogout,
    chamadasResolucao,
    limites,
    timeoutsGoTrue,
    revogacoesDb,
    get agora() { return agora; },
  };
}

function candidatas(qtd: number): Candidata[] {
  return Array.from({ length: qtd }, (_, i) => ({
    usuario_id: `00000000-0000-4000-8000-${String(i + 1).padStart(12, "0")}`,
    email: `pessoa${i + 1}@frila.test`,
  }));
}

Deno.test("autenticar-senha: payload aceita email legado ou identificador, mas exige exatamente um", async () => {
  const sem = await tratarAutenticarSenha(new Request("https://local", {
    method: "POST", body: JSON.stringify({ senha: "x", plataforma: "ios" }),
  }), {});
  assertEquals([sem.status, (await sem.json()).code, (await Promise.resolve(sem.headers.get("cache-control")))], [422, "campo_obrigatorio", "no-store"]);

  const ambos = await tratarAutenticarSenha(req(DOCUMENTO, { email: "ana@frila.test" }), {});
  assertEquals(ambos.status, 422);
  assertEquals((await ambos.json()).code, "campo_invalido");
});

Deno.test("autenticar-senha: identificador em formato de email preserva o caminho atual", async () => {
  const env = ambiente([], () => new Response("{}", { status: 400 }));
  const res = await tratarAutenticarSenha(req("Ana@Frila.test"), env.deps);
  assertEquals(res.status, 401);
  assertEquals(env.chamadasResolucao, []);
  assertEquals(env.chamadasGoTrue.length, 1);
  assertEquals(env.limites.some((limite) => limite.chave.startsWith("auth:senha:email:")), true);
});

Deno.test("autenticar-senha: inexistente, uma e K candidatas têm um lookup, piso e 401 idênticos", async () => {
  const resultados: Array<{ status: number; corpo: string; cabecalhos: string[]; chamadas: number; limites: number }> = [];
  for (const quantidade of [0, 1, 5]) {
    const pessoas = candidatas(quantidade);
    const env = ambiente(pessoas, () => new Response("{}", { status: 400 }));
    const res = await tratarAutenticarSenha(req(), env.deps);
    resultados.push({
      status: res.status,
      corpo: await res.text(),
      cabecalhos: [res.headers.get("content-type") ?? "", res.headers.get("cache-control") ?? ""],
      chamadas: env.chamadasGoTrue.length,
      limites: env.limites.length,
    });
    assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
    assertEquals(env.avancos, [PISO_LOGIN_DOCUMENTO_MS - (35 + quantidade * 50)]);
    assertEquals(env.chamadasResolucao.length, 1);
    assertEquals(env.chamadasResolucao[0].documento, DOCUMENTO);
    assertEquals(env.limites.length, quantidade + 1);
    assertEquals(env.limites[0].chave.startsWith("auth:senha:ip:"), true);
  }
  assertEquals(resultados[0].status, 401);
  assertEquals(resultados[0].corpo, JSON.stringify({ code: "credenciais_invalidas", message: "credenciais_invalidas", details: null }));
  assertEquals(resultados[1].corpo, resultados[0].corpo);
  assertEquals(resultados[2].corpo, resultados[0].corpo);
  assertEquals(resultados[1].cabecalhos, resultados[0].cabecalhos);
  assertEquals(resultados[2].cabecalhos, resultados[0].cabecalhos);
  assertEquals(resultados.map((r) => r.chamadas), [0, 1, 5]);
});

Deno.test("autenticar-senha: identificador documento inválido falha sem banco, GoTrue ou eco", async () => {
  const env = ambiente([], () => new Response("{}", { status: 400 }));
  const res = await tratarAutenticarSenha(req("52998224724"), env.deps);
  const texto = await res.text();
  assertEquals(res.status, 422);
  assertStringIncludes(texto, "documento_invalido");
  assertEquals(texto.includes("52998224724"), false);
  assertEquals(env.chamadasResolucao.length, 0);
  assertEquals(env.chamadasGoTrue.length, 0);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
});

Deno.test("autenticar-senha: limite de documento devolve 429 com o mesmo piso", async () => {
  const env = ambiente([], () => new Response("{}", { status: 400 }), 429);
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 429);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
  assertEquals(env.chamadasResolucao.length, 1);
  assertEquals(env.chamadasGoTrue, []);
});

Deno.test("autenticar-senha: cota documental da candidata é pulada e mantém 401 neutro", async () => {
  const env = ambiente(candidatas(1), () => new Response("{}", { status: 400 }));
  env.deps.db!.consumirRateLimit = (chave) => {
    env.limites.push({ chave, limite: 10, janela: 600 });
    return Promise.resolve(chave.startsWith("auth:senha:ip:"));
  };
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 401);
  assertEquals((await res.json()).code, "credenciais_invalidas");
  assertEquals(env.chamadasGoTrue, []);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
  assertEquals(env.limites.some((x) => x.chave.startsWith("auth:senha:email:")), false);
});

Deno.test("autenticar-senha: baldes de conta e e-mail são independentes nos dois sentidos", async () => {
  const pessoa = candidatas(1)[0];
  let permitirEmail = true;
  let permitirConta = false;
  const env = ambiente([pessoa], () => new Response("{}", { status: 400 }));
  env.deps.db!.consumirRateLimit = (chave) => {
    env.limites.push({ chave, limite: 10, janela: 600 });
    if (chave.startsWith("auth:senha:ip:")) return Promise.resolve(true);
    if (chave.startsWith("auth:senha:documento-conta:")) return Promise.resolve(permitirConta);
    if (chave.startsWith("auth:senha:email:")) return Promise.resolve(permitirEmail);
    return Promise.resolve(true);
  };

  const documentoComContaSemCota = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(documentoComContaSemCota.status, 401);
  assertEquals((await documentoComContaSemCota.json()).code, "credenciais_invalidas");
  permitirEmail = true;
  const emailComCota = await tratarAutenticarSenha(req(pessoa.email), env.deps);
  assertEquals(emailComCota.status, 401);
  assertEquals(env.chamadasGoTrue.length, 1);

  permitirEmail = false;
  const emailSemCota = await tratarAutenticarSenha(req(pessoa.email), env.deps);
  assertEquals(emailSemCota.status, 429);
  permitirConta = true;
  const documentoMesmoComEmailSemCota = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(documentoMesmoComEmailSemCota.status, 401);
  assertEquals((await documentoMesmoComEmailSemCota.json()).code, "credenciais_invalidas");
  assertEquals(env.chamadasResolucao.length, 2);
  assertEquals(env.chamadasGoTrue.length, 2);
});

Deno.test("autenticar-senha: existente e inexistente têm a mesma sequência neutra em dois IPs", async () => {
  async function sequencia(documento: string, ip: string, pessoas: Candidata[]) {
    const env = ambiente(pessoas, () => new Response("{}", { status: 400 }));
    let documentoIp = 0;
    let global = 0;
    env.deps.db!.resolverCandidatasDocumento = (valor, ipHash) => {
      env.chamadasResolucao.push({ documento: valor, ipHash });
      documentoIp += 1;
      if (documentoIp > 10) return Promise.resolve({ status: 429, code: "limite_excedido" });
      global += 1;
      return Promise.resolve({ status: 200, candidatas: pessoas });
    };
    const respostas: Array<{ status: number; corpo: string }> = [];
    for (let i = 0; i < 11; i++) {
      const response = await tratarAutenticarSenha(req(documento, {}, ip), env.deps);
      respostas.push({ status: response.status, corpo: await response.text() });
    }
    return { respostas, global, env };
  }

  const existente = await sequencia(DOCUMENTO, "198.51.100.10", candidatas(1));
  const inexistente = await sequencia("52998224725", "198.51.100.11", []);
  assertEquals(existente.respostas.map((r) => [r.status, r.corpo]), inexistente.respostas.map((r) => [r.status, r.corpo]));
  assertEquals(existente.respostas.map((r) => r.status), [...Array(10).fill(401), 429]);
  assertEquals(existente.global, 10);
  assertEquals(inexistente.global, 10);
});

Deno.test("autenticar-senha: IP compartilhado bloqueia antes da resolução e não consome o global", async () => {
  const env = ambiente([], () => new Response("{}", { status: 400 }));
  env.deps.db!.consumirRateLimit = (chave) => {
    env.limites.push({ chave, limite: 20, janela: 600 });
    return Promise.resolve(false);
  };
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 429);
  assertEquals(env.chamadasResolucao, []);
  assertEquals(env.limites.map((x) => x.chave.startsWith("auth:senha:ip:")), [true]);
});

Deno.test("autenticar-senha: AbortSignal limita cada fetch e o total; timeout revoga matches abertos", async () => {
  const pessoas = candidatas(5);
  const env = ambiente(pessoas, (_email, n) => n <= 2
    ? Response.json(sessao(pessoas[n - 1], `00000000-0000-4000-8000-00000000010${n}`))
    : new Response("{}", { status: 400 }), 200, false, TIMEOUT_GOTRUE_CHAMADA_DOCUMENTO_MS);
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(env.chamadasGoTrue.length, 3);
  assertEquals(env.timeoutsGoTrue, [2_500, 2_500, 980]);
  assertEquals(ORCAMENTO_GOTRUE_DOCUMENTO_MS, 6_000);
  assertEquals(env.revogacoesDb.map((x) => x.sessionId), [
    "00000000-0000-4000-8000-000000000101",
    "00000000-0000-4000-8000-000000000102",
  ]);
});

Deno.test("autenticar-senha: empate revoga todas as sessões e mantém 401 neutro com piso", async () => {
  const pessoas = candidatas(2);
  const env = ambiente(pessoas, (_email, n) => Response.json(sessao(pessoas[n - 1], `sess-${n}`)));
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 401);
  const body = await res.text();
  assertEquals(body, JSON.stringify({ code: "credenciais_invalidas", message: "credenciais_invalidas", details: null }));
  assertEquals(res.headers.get("content-type"), "application/json");
  assertEquals(res.headers.get("cache-control"), "no-store");
  assertEquals(env.chamadasLogout.length, 2);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
});

Deno.test("autenticar-senha: um match com dispositivo novo conclui OTP sem ecoar documento ou email", async () => {
  const pessoa = candidatas(1)[0];
  const env = ambiente([pessoa], () => Response.json(sessao(pessoa, "sess-unico")));
  const res = await tratarAutenticarSenha(req(), env.deps);
  const texto = await res.text();
  assertEquals(res.status, 200);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
  assertEquals(texto.includes(DOCUMENTO), false);
  assertEquals(texto.includes(pessoa.email), false);
  assertStringIncludes(texto, "desafio_otp");
});

Deno.test("autenticar-senha: login documental autenticado com device também respeita o piso", async () => {
  const pessoa = candidatas(1)[0];
  const env = ambiente([pessoa], () => Response.json(sessao(pessoa, "sess-login")), 200, true);
  const res = await tratarAutenticarSenha(req(DOCUMENTO, { device_token: "token-opaco" }), env.deps);
  assertEquals(res.status, 200);
  assertEquals((await res.json()).status, "autenticado");
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
});

Deno.test("autenticar-senha: GoTrue indisponível após match revoga sessão e responde 503 com piso", async () => {
  const pessoas = candidatas(2);
  const env = ambiente(pessoas, (_email, n) => n === 1
    ? Response.json(sessao(pessoas[0], "sess-primeira"))
    : new Response("{}", { status: 503 }));
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 503);
  assertEquals(env.chamadasLogout.length, 1);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
});

Deno.test("autenticar-senha: cada comando ao banco tem prazo menor que o do registro de comando lento (10 s)", () => {
  assertEquals(OPCOES_DO_BANCO.connection.statement_timeout, 8_000);
});

// Número reservado de teste (família de noves, dígito que não confere): não é de ninguém.
const DE_TESTE = "99999999900";

/** Uma entrada com o relógio próprio, em que a pergunta sobre a lista custa 300 ms. */
async function entradaMedida(identificador: string, naLista: () => Promise<boolean>, extra: Record<string, unknown> = {}) {
  const env = ambiente(candidatas(1), () => new Response("{}", { status: 400 }));
  let agora = 0;
  const perguntas: string[] = [];
  env.deps.db.documentoDeTesteAceito = (documento) => {
    perguntas.push(documento);
    agora += 300;
    return naLista();
  };
  env.deps.agoraMonotonicaMs = () => agora;
  env.deps.esperar = (ms) => {
    agora += ms;
    return Promise.resolve();
  };
  const res = await tratarAutenticarSenha(req(identificador, extra), env.deps);
  return {
    resposta: [res.status, await res.text(), res.headers.get("content-type"), res.headers.get("cache-control")],
    duracao: agora,
    efeitos: [env.limites.length, env.chamadasResolucao.length, env.chamadasGoTrue.length],
    perguntas,
  };
}

Deno.test("autenticar-senha: número de teste fora da lista responde como qualquer número inválido", async () => {
  for (const extra of [{}, { senha: "" }, { plataforma: "outra" }]) {
    const invalido = await entradaMedida("00000000000", () => Promise.resolve(false), extra);
    assertEquals(invalido.resposta[0], 422);
    assertStringIncludes(String(invalido.resposta[1]), "documento_invalido");
    assertEquals([invalido.duracao, invalido.efeitos, invalido.perguntas], [PISO_LOGIN_DOCUMENTO_MS, [0, 0, 0], []]);

    for (const deTeste of [DE_TESTE, "999.999.999-00", "99999999999900"]) {
      const fora = await entradaMedida(deTeste, () => Promise.resolve(false), extra);
      assertEquals(fora.resposta, invalido.resposta, deTeste);
      assertEquals([fora.duracao, fora.efeitos], [invalido.duracao, invalido.efeitos], deTeste);
      assertEquals(fora.perguntas, [deTeste.replace(/[.\-/]/g, "")]);
    }
    // Banco sem a função, ou fora do ar: vale como fora da lista.
    const semBanco = await entradaMedida(DE_TESTE, () => Promise.reject(new Error("function does not exist")), extra);
    assertEquals([semBanco.resposta, semBanco.duracao, semBanco.efeitos], [invalido.resposta, invalido.duracao, [0, 0, 0]]);
  }
});

Deno.test("autenticar-senha: número de teste na lista gasta os mesmos limites de um documento", async () => {
  const limitesDe = async (identificador: string) => {
    const env = ambiente(candidatas(1), (email) => Response.json(sessao({ ...candidatas(1)[0], email }, "sess-provisoria")));
    env.deps.db.documentoDeTesteAceito = () => Promise.resolve(true);
    const res = await tratarAutenticarSenha(req(identificador), env.deps);
    return { status: res.status, limites: env.limites, resolvido: env.chamadasResolucao.map((c) => c.documento) };
  };
  const comum = await limitesDe(DOCUMENTO);
  const deTeste = await limitesDe("999.999.999-00");
  assertEquals([comum.status, deTeste.status], [200, 200]);
  assertEquals(deTeste.limites, comum.limites);
  assertEquals(deTeste.resolvido, [DE_TESTE]);
});

Deno.test("autenticar-senha: número de teste na lista para no teto por endereço", async () => {
  const env = ambiente(candidatas(1), () => new Response("{}", { status: 400 }));
  env.deps.db.documentoDeTesteAceito = () => Promise.resolve(true);
  env.deps.db.consumirRateLimit = () => Promise.resolve(false);
  const res = await tratarAutenticarSenha(req(DE_TESTE), env.deps);
  assertEquals([res.status, env.chamadasResolucao.length, env.chamadasGoTrue.length], [429, 0, 0]);
});
