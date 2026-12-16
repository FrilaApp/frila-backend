import { assertEquals, assertStringIncludes } from "jsr:@std/assert@1.0.19";
import { hashSha256Hex } from "../_compartilhado/dispositivo_auth.ts";
import { PISO_LOGIN_DOCUMENTO_MS, type AutenticarSenhaDb, tratarAutenticarSenha } from "./index.ts";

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

function req(identifier = DOCUMENTO, extra: Record<string, unknown> = {}): Request {
  return new Request("https://local/functions/v1/autenticar-senha", {
    method: "POST",
    headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.44" },
    body: JSON.stringify({ identificador: identifier, senha: SENHA, plataforma: "ios", ...extra }),
  });
}

function ambiente(
  candidatas: Candidata[],
  responderGoTrue: (email: string, n: number) => Response | Promise<Response>,
  statusResolucao = 200,
  dispositivoValido = false,
) {
  let agora = 0;
  const avancos: number[] = [];
  const chamadasGoTrue: string[] = [];
  const chamadasLogout: string[] = [];
  const chamadasResolucao: Array<{ documento: string; ipHash: string }> = [];
  const limites: Array<{ chave: string; limite: number; janela: number }> = [];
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
    revogarSessaoPontual: () => Promise.resolve(),
  };
  const fetchFn: typeof fetch = async (input, init) => {
    const url = String(input);
    if (url.includes("grant_type=password")) {
      const body = typeof init?.body === "string" ? JSON.parse(init.body) : {};
      chamadasGoTrue.push(url);
      const ordinal = ++numeroGoTrue;
      agora += 40;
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
    },
    avancos,
    chamadasGoTrue,
    chamadasLogout,
    chamadasResolucao,
    limites,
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
    assertEquals(env.avancos, [PISO_LOGIN_DOCUMENTO_MS - (25 + quantidade * 50)]);
    assertEquals(env.chamadasResolucao.length, 1);
    assertEquals(env.chamadasResolucao[0].documento, DOCUMENTO);
    assertEquals(env.limites.length, quantidade);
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

Deno.test("autenticar-senha: bucket de email da candidata recusa antes do GoTrue com piso", async () => {
  const env = ambiente(candidatas(1), () => new Response("{}", { status: 400 }));
  env.deps.db!.consumirRateLimit = (chave) => {
    env.limites.push({ chave, limite: 10, janela: 600 });
    return Promise.resolve(false);
  };
  const res = await tratarAutenticarSenha(req(), env.deps);
  assertEquals(res.status, 429);
  assertEquals(env.chamadasGoTrue, []);
  assertEquals(env.agora, PISO_LOGIN_DOCUMENTO_MS);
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
