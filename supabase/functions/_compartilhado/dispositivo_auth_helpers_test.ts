// Testes diretos dos helpers de `dispositivo_auth.ts` que até aqui só os handlers exercitavam: e-mail, plataforma,
// token opaco, hashes e as duas chamadas ao GoTrue (renovar e revogar a sessão local). Os valores esperados são
// literais conhecidos (vetores públicos de SHA-256 e HMAC-SHA256), não o retorno da própria função.
import { assert, assertEquals, assertMatch, assertNotEquals } from "jsr:@std/assert@1.0.19";
import {
  ehPlataformaValida,
  gerarTokenOpaco,
  hashSha256Hex,
  hashTokenDispositivo,
  normalizarEmail,
  renovarSessaoGoTrue,
  revogarSessaoLocalGoTrue,
} from "./dispositivo_auth.ts";

// ── normalizarEmail ───────────────────────────────────────────────────────────

Deno.test("normalizarEmail: 254 caracteres passa e 255 devolve null", () => {
  const com254 = "a".repeat(252) + "@b";
  const com255 = "a".repeat(253) + "@b";
  assertEquals(com254.length, 254);
  assertEquals(com255.length, 255);
  assertEquals(normalizarEmail(com254), com254);
  assertEquals(normalizarEmail(com255), null);
});

Deno.test("normalizarEmail: apara os espaços e põe em minúsculas", () => {
  assertEquals(normalizarEmail(" A@B.com "), "a@b.com");
  assertEquals(normalizarEmail("Ana.Silva@Frila.TEST"), "ana.silva@frila.test");
});

Deno.test("normalizarEmail: o limite de 254 vale depois de aparar", () => {
  const com254 = "a".repeat(252) + "@b";
  assertEquals(normalizarEmail(`  ${com254}  `), com254);
});

Deno.test("normalizarEmail: sem @, vazio ou só espaços devolve null", () => {
  assertEquals(normalizarEmail("semarroba"), null);
  assertEquals(normalizarEmail(""), null);
  assertEquals(normalizarEmail("   "), null);
});

Deno.test("normalizarEmail: valor que não é texto devolve null", () => {
  for (const valor of [42, null, undefined, {}, ["a@b.com"], true]) {
    assertEquals(normalizarEmail(valor), null, String(valor));
  }
});

// ── ehPlataformaValida ────────────────────────────────────────────────────────

Deno.test("ehPlataformaValida: só ios, android e web", () => {
  for (const ok of ["ios", "android", "web"]) assertEquals(ehPlataformaValida(ok), true, ok);
  for (const ruim of ["IOS", "Android", "windows", "", " web", null, undefined, 1, {}]) {
    assertEquals(ehPlataformaValida(ruim), false, String(ruim));
  }
});

// ── gerarTokenOpaco ───────────────────────────────────────────────────────────

Deno.test("gerarTokenOpaco: 43 caracteres base64url, sem +, / nem =, e dois tokens seguidos diferem", () => {
  const a = gerarTokenOpaco();
  const b = gerarTokenOpaco();
  assertMatch(a, /^[A-Za-z0-9_-]{43}$/);
  assertMatch(b, /^[A-Za-z0-9_-]{43}$/);
  assertNotEquals(a, b);
});

Deno.test("gerarTokenOpaco: + vira -, / vira _ e o preenchimento = some (bytes fixos 0xfb)", () => {
  const original = crypto.getRandomValues.bind(crypto);
  // deno-lint-ignore no-explicit-any
  (crypto as any).getRandomValues = (a: Uint8Array) => {
    a.fill(0xfb);
    return a;
  };
  try {
    // base64 de 32 bytes 0xfb: "+/v7" dez vezes e "+/s=" no fim.
    assertEquals(gerarTokenOpaco(), "-_v7".repeat(10) + "-_s");
  } finally {
    // deno-lint-ignore no-explicit-any
    (crypto as any).getRandomValues = original;
  }
});

// ── hashSha256Hex e hashTokenDispositivo ──────────────────────────────────────

Deno.test("hashSha256Hex: vetores conhecidos de SHA-256", async () => {
  assertEquals(await hashSha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
  assertEquals(await hashSha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
});

Deno.test("hashTokenDispositivo: vetor conhecido de HMAC-SHA256 (chave = pepper, mensagem = token)", async () => {
  assertEquals(
    await hashTokenDispositivo("The quick brown fox jumps over the lazy dog", "key"),
    "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8",
  );
});

Deno.test("hashTokenDispositivo: determinístico, 64 hex, e muda com o pepper e com o token", async () => {
  const base = await hashTokenDispositivo("token-1", "pepper-1");
  assertEquals(await hashTokenDispositivo("token-1", "pepper-1"), base);
  assertMatch(base, /^[0-9a-f]{64}$/);
  assertNotEquals(await hashTokenDispositivo("token-1", "pepper-2"), base);
  assertNotEquals(await hashTokenDispositivo("token-2", "pepper-1"), base);
});

// ── renovarSessaoGoTrue ───────────────────────────────────────────────────────

const URL_BASE = "https://proj.supabase.co";
const ANON = "anon-test";
const SESSAO_OK = {
  access_token: "acc-novo",
  token_type: "bearer",
  expires_in: 3600,
  refresh_token: "ref-novo",
  user: { id: "11111111-1111-4111-8111-111111111111", email: "ana@frila.test" },
};

interface Chamada {
  url: string;
  metodo?: string;
  headers: Record<string, string>;
  corpo?: string;
}

function fetchComResposta(resposta: () => Response | Promise<Response>) {
  const chamadas: Chamada[] = [];
  const fetchFn: typeof fetch = async (input, init) => {
    chamadas.push({
      url: String(input),
      metodo: init?.method,
      headers: { ...(init?.headers as Record<string, string> | undefined) },
      corpo: init?.body as string | undefined,
    });
    return await resposta();
  };
  return { fetchFn, chamadas };
}

Deno.test("renovarSessaoGoTrue: POST em /auth/v1/token?grant_type=refresh_token com apikey e o refresh_token no corpo", async () => {
  const { fetchFn, chamadas } = fetchComResposta(() => Response.json(SESSAO_OK));

  const sessao = await renovarSessaoGoTrue(URL_BASE, ANON, "ref-velho", fetchFn);

  assertEquals(chamadas.length, 1);
  assertEquals(chamadas[0].url, "https://proj.supabase.co/auth/v1/token?grant_type=refresh_token");
  assertEquals(chamadas[0].metodo, "POST");
  assertEquals(chamadas[0].headers["apikey"], "anon-test");
  assertEquals(chamadas[0].headers["Content-Type"], "application/json");
  assertEquals(JSON.parse(chamadas[0].corpo!), { refresh_token: "ref-velho" });
  assertEquals(sessao, SESSAO_OK);
});

Deno.test("renovarSessaoGoTrue: resposta !ok devolve null mesmo com um corpo de sessão válido", async () => {
  const { fetchFn } = fetchComResposta(() => Response.json(SESSAO_OK, { status: 401 }));

  assertEquals(await renovarSessaoGoTrue(URL_BASE, ANON, "r", fetchFn), null);
});

Deno.test("renovarSessaoGoTrue: JSON quebrado e sessão incompleta devolvem null", async () => {
  const quebrado = fetchComResposta(() => new Response("<html>gateway</html>", { status: 200 }));
  assertEquals(await renovarSessaoGoTrue(URL_BASE, ANON, "r", quebrado.fetchFn), null);

  const semRefresh = fetchComResposta(() => Response.json({ ...SESSAO_OK, refresh_token: "" }));
  assertEquals(await renovarSessaoGoTrue(URL_BASE, ANON, "r", semRefresh.fetchFn), null);

  const semUsuario = fetchComResposta(() => Response.json({ access_token: "a", refresh_token: "r", expires_in: 1 }));
  assertEquals(await renovarSessaoGoTrue(URL_BASE, ANON, "r", semUsuario.fetchFn), null);
});

// ── revogarSessaoLocalGoTrue ──────────────────────────────────────────────────

Deno.test("revogarSessaoLocalGoTrue: POST em /auth/v1/logout?scope=local (nunca global) com Bearer e apikey", async () => {
  const { fetchFn, chamadas } = fetchComResposta(() => new Response(null, { status: 204 }));

  const ok = await revogarSessaoLocalGoTrue(URL_BASE, ANON, "acc-1", fetchFn);

  assertEquals(ok, true);
  assertEquals(chamadas.length, 1);
  assertEquals(chamadas[0].url, "https://proj.supabase.co/auth/v1/logout?scope=local");
  assert(!chamadas[0].url.includes("global"));
  assertEquals(chamadas[0].metodo, "POST");
  assertEquals(chamadas[0].headers["Authorization"], "Bearer acc-1");
  assertEquals(chamadas[0].headers["apikey"], "anon-test");
});

Deno.test("revogarSessaoLocalGoTrue: 401 devolve false", async () => {
  const { fetchFn } = fetchComResposta(() => new Response("{}", { status: 401 }));

  assertEquals(await revogarSessaoLocalGoTrue(URL_BASE, ANON, "acc-1", fetchFn), false);
});

Deno.test("revogarSessaoLocalGoTrue: fetch que lança devolve false, sem propagar o erro", async () => {
  const fetchFn: typeof fetch = () => Promise.reject(new TypeError("sem rede"));

  assertEquals(await revogarSessaoLocalGoTrue(URL_BASE, ANON, "acc-1", fetchFn), false);
});
