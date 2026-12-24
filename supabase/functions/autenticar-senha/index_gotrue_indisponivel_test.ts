import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type AutenticarSenhaDb, tratarAutenticarSenha } from "./index.ts";

// Falhas do GoTrue: 5xx ou 200 sem sessão legível viram 503 indisponivel; 429 do GoTrue vira 429 limite_excedido.

function fakeJwt(sessionId: string): string {
  const header = btoa(JSON.stringify({ alg: "HS256", typ: "JWT" })).replace(/=/g, "");
  const payload = btoa(JSON.stringify({ sub: "user-1", session_id: sessionId })).replace(/=/g, "");
  return `${header}.${payload}.sig`;
}

function sessaoFake() {
  return {
    access_token: fakeJwt("sess-1"),
    token_type: "bearer",
    expires_in: 3600,
    refresh_token: "ref-sess-1",
    user: { id: "user-1", email: "ana@frila.test" },
  };
}

function dbStub(chamadas: string[]): AutenticarSenhaDb {
  return {
    consumirRateLimit: () => Promise.resolve(true),
    validarEMarcarDispositivo: () => Promise.resolve({ valido: false }),
    criarDesafio: () => {
      chamadas.push("criarDesafio");
      return Promise.resolve({ desafio_id: "11111111-1111-4111-8111-111111111111", expira_em: "2026-11-25T00:10:00Z" });
    },
    revogarSessaoPontual: () => Promise.resolve(),
  };
}

function requisicao(): Request {
  return new Request("https://local/functions/v1/autenticar-senha", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ email: "ana@frila.test", senha: "SenhaForte123!", plataforma: "ios" }),
  });
}

async function chamar(fetchFn: typeof fetch, chamadas: string[]): Promise<Response> {
  return await tratarAutenticarSenha(requisicao(), {
    fetchFn,
    supabaseUrl: "https://proj.supabase.co",
    anonKey: "anon-test",
    pepper: "pepper-teste",
    db: dbStub(chamadas),
  });
}

for (const statusGoTrue of [500, 502, 503]) {
  Deno.test(`autenticar-senha: GoTrue ${statusGoTrue} no login por senha responde 503 indisponivel`, async () => {
    const chamadas: string[] = [];
    const res = await chamar(() => Promise.resolve(Response.json({}, { status: statusGoTrue })), chamadas);

    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
    assertEquals(chamadas, []);
  });
}

Deno.test("autenticar-senha: GoTrue 429 no login por senha responde 429 limite_excedido", async () => {
  const chamadas: string[] = [];
  const res = await chamar(() => Promise.resolve(Response.json({}, { status: 429 })), chamadas);

  assertEquals(res.status, 429);
  assertEquals((await res.json()).code, "limite_excedido");
});

Deno.test("autenticar-senha: GoTrue 200 sem sessão legível responde 503 indisponivel", async () => {
  const chamadas: string[] = [];
  const res = await chamar(() => Promise.resolve(Response.json({})), chamadas);

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(chamadas, []);
});

function fetchComOtp(statusOtp: number): typeof fetch {
  return (entrada) => {
    const url = String(entrada);
    if (url.includes("grant_type=password")) return Promise.resolve(Response.json(sessaoFake()));
    if (url.includes("/auth/v1/logout?scope=local")) return Promise.resolve(new Response(null, { status: 204 }));
    if (url.includes("/auth/v1/otp")) return Promise.resolve(Response.json({}, { status: statusOtp }));
    throw new Error(`URL inesperada: ${url}`);
  };
}

Deno.test("autenticar-senha: envio do OTP com 500 responde 503 indisponivel sem criar desafio", async () => {
  const chamadas: string[] = [];
  const res = await chamar(fetchComOtp(500), chamadas);

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(chamadas, []);
});

for (const statusOtp of [400, 422]) {
  Deno.test(`autenticar-senha: envio do OTP com ${statusOtp} responde 503 indisponivel sem criar desafio`, async () => {
    const chamadas: string[] = [];
    const res = await chamar(fetchComOtp(statusOtp), chamadas);

    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
    assertEquals(chamadas, []);
  });
}

Deno.test("autenticar-senha: envio do OTP com 429 responde 429 limite_excedido sem criar desafio", async () => {
  const chamadas: string[] = [];
  const res = await chamar(fetchComOtp(429), chamadas);

  assertEquals(res.status, 429);
  assertEquals((await res.json()).code, "limite_excedido");
  assertEquals(chamadas, []);
});
