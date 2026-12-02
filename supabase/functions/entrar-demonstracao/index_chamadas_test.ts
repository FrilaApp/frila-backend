// As chamadas que o ramo do código correto faz: o que vai em cada URL, cabeçalho e corpo. O mock do index_test.ts devolve o token e a
// sessão sem olhar o que recebeu; aqui o fetch registra tudo, então trocar o token, a apikey ou o corpo derruba o teste.

import { assertEquals } from "jsr:@std/assert@1.0.19";
import { handler, HandlerDeps } from "./index.ts";

const ORIGEM = "http://127.0.0.1:54321";
const SERVICE_ROLE = "mock-service-role-key";
const ANON = "mock-anon-key";
const CODIGO = "123456";
const EMAIL = "revisor@frila.app";
const SESSAO = { access_token: "mock-access-token", token_type: "bearer", expires_in: 3600, refresh_token: "mock-refresh-token" };

interface Chamada {
  url: string;
  metodo: string;
  headers: Record<string, string>;
  corpo: unknown;
}

function fetchQueRegistra(chamadas: Chamada[]): typeof fetch {
  return ((input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    chamadas.push({
      url,
      metodo: init?.method ?? "GET",
      headers: { ...(init?.headers as Record<string, string> ?? {}) },
      corpo: init?.body ? JSON.parse(String(init.body)) : null,
    });
    if (url.endsWith("/auth/v1/admin/generate_link")) return Promise.resolve(Response.json({ email_otp: "999888" }));
    if (url.endsWith("/auth/v1/verify")) return Promise.resolve(Response.json(SESSAO));
    return Promise.resolve(Response.json([{ id: 1 }], { status: 201 }));
  }) as typeof fetch;
}

function deps(chamadas: Chamada[], sobrescritas: Partial<HandlerDeps> = {}): HandlerDeps {
  return {
    fetchFn: fetchQueRegistra(chamadas),
    supabaseUrl: ORIGEM,
    serviceRoleKey: SERVICE_ROLE,
    anonKey: ANON,
    emailsDeclarados: [EMAIL],
    codigoEsperado: CODIGO,
    ativaAte: "2030-01-01T00:00:00Z",
    ...sobrescritas,
  };
}

function pedido(corpo: unknown): Request {
  return new Request("http://localhost/functions/v1/entrar-demonstracao", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(corpo),
  });
}

Deno.test("entrar-demonstracao: o código correto faz generate_link, verify e a gravação, nessa ordem e com o que cada um exige", async () => {
  const chamadas: Chamada[] = [];

  const res = await handler(pedido({ email: "  Revisor@Frila.App ", codigo: CODIGO }), deps(chamadas));

  assertEquals(res.status, 200);
  assertEquals(await res.json(), SESSAO);
  assertEquals(chamadas.map((c) => c.url), [
    `${ORIGEM}/auth/v1/admin/generate_link`,
    `${ORIGEM}/auth/v1/verify`,
    `${ORIGEM}/rest/v1/entrada_demonstracao`,
  ]);

  const [link, verify, gravacao] = chamadas;

  assertEquals(link.metodo, "POST");
  assertEquals(link.corpo, { type: "magiclink", email: EMAIL });
  assertEquals(link.headers["apikey"], SERVICE_ROLE);
  assertEquals(link.headers["Authorization"], `Bearer ${SERVICE_ROLE}`);

  assertEquals(verify.metodo, "POST");
  assertEquals(verify.corpo, { type: "magiclink", email: EMAIL, token: "999888" });
  assertEquals(verify.headers["apikey"], ANON);
  assertEquals(verify.headers["Authorization"], undefined);

  assertEquals(gravacao.metodo, "POST");
  assertEquals(gravacao.corpo, { email: EMAIL, aceita: true });
  assertEquals(gravacao.headers["apikey"], SERVICE_ROLE);
  assertEquals(gravacao.headers["Authorization"], `Bearer ${SERVICE_ROLE}`);
});

Deno.test("entrar-demonstracao: código numérico no JSON vira texto e entra", async () => {
  const chamadas: Chamada[] = [];

  const res = await handler(pedido({ email: EMAIL, codigo: 123456 }), deps(chamadas));

  assertEquals(res.status, 200);
  assertEquals(chamadas.length, 3);
});

Deno.test("entrar-demonstracao: código numérico errado continua recusado", async () => {
  const chamadas: Chamada[] = [];

  const res = await handler(pedido({ email: EMAIL, codigo: 654321 }), deps(chamadas));

  assertEquals(res.status, 404);
  assertEquals(chamadas.some((c) => c.url.includes("/auth/v1/")), false);
});

Deno.test("entrar-demonstracao: barras no fim do supabaseUrl não duplicam as barras das URLs", async () => {
  const chamadas: Chamada[] = [];

  const res = await handler(pedido({ email: EMAIL, codigo: CODIGO }), deps(chamadas, { supabaseUrl: `${ORIGEM}///` }));

  assertEquals(res.status, 200);
  assertEquals(chamadas.map((c) => c.url), [
    `${ORIGEM}/auth/v1/admin/generate_link`,
    `${ORIGEM}/auth/v1/verify`,
    `${ORIGEM}/rest/v1/entrada_demonstracao`,
  ]);
});
