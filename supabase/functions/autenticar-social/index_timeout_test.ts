import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { revogarSessaoLocalGoTrue, TIMEOUT_AUTH_MS } from "../_compartilhado/dispositivo_auth.ts";
import { aguardarRetrySocial, type AutenticarSocialDb, TIMEOUT_SOCIAL_CHAMADA_MS, TIMEOUT_SOCIAL_TOTAL_MS, tratarAutenticarSocial } from "./index.ts";

const USUARIO = "11111111-1111-4111-8111-111111111111";
const SESSAO = "22222222-2222-4222-8222-222222222222";
const token = `${btoa('{"alg":"HS256"}')}.${btoa(JSON.stringify({ sub: USUARIO, session_id: SESSAO }))}.sig`;
const sessao = { access_token: token, refresh_token: "refresh-sintetico", token_type: "bearer", expires_in: 3600, user: { id: USUARIO } };

function pedido() {
  return new Request("https://local/functions/v1/autenticar-social", {
    method: "POST",
    headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.1" },
    body: JSON.stringify({ provedor: "apple", fluxo: "pkce", plataforma: "ios", transacao_id: "33333333-3333-4333-8333-333333333333", codigo: "codigo-sintetico", code_verifier: "v".repeat(43) }),
  });
}

// A guarda falha o teste se o sinal faltar ou não abortar, em vez de deixá-lo pendurado.
function esperarAborto(init?: RequestInit): Promise<Response> {
  const signal = init?.signal;
  assert(signal instanceof AbortSignal);
  if (signal.aborted) return Promise.reject(signal.reason);
  return new Promise((_resolve, reject) => {
    const guarda = setTimeout(() => { signal.removeEventListener("abort", abortar); reject(new Error("sinal não abortou em 2 s")); }, 2000);
    function abortar() {
      clearTimeout(guarda);
      assertEquals(signal!.reason.name, "TimeoutError");
      reject(signal!.reason);
    }
    signal.addEventListener("abort", abortar, { once: true });
  });
}

for (const etapa of ["troca", "refresh", "logout"] as const) {
  Deno.test(`autenticar-social: timeout em ${etapa} preserva recusa e limpeza pontual`, async () => {
    let concluiu = 0;
    let revogou = 0;
    const sinais: AbortSignal[] = [];
    const rotas: string[] = [];
    const db: AutenticarSocialDb = {
      consumirRateLimit: () => Promise.resolve(true),
      criarTransacaoOauth: () => Promise.resolve({ ok: true }),
      consumirTransacaoOauth: () => Promise.resolve({ ok: true }),
      concluirLoginSocial: () => { concluiu++; return Promise.resolve({ ok: etapa !== "logout" }); },
      revogarSessaoPontual: () => { revogou++; return Promise.resolve(); },
    };
    const fetchFn: typeof fetch = (url, init) => {
      assert(init?.signal instanceof AbortSignal);
      sinais.push(init.signal);
      const rota = String(url);
      rotas.push(rota);
      if ((etapa === "troca" && rota.includes("grant_type=pkce")) ||
        (etapa === "refresh" && rota.includes("grant_type=refresh_token")) ||
        (etapa === "logout" && rota.includes("logout?scope=local"))) return esperarAborto(init);
      return Promise.resolve(Response.json(sessao));
    };
    const res = await tratarAutenticarSocial(pedido(), {
      supabaseUrl: "https://proj.test", anonKey: "anon-sintetica", loginSocialAtivo: true,
      timeoutMs: 20, aguardarMs: () => Promise.resolve(), db, fetchFn,
    });
    assertEquals(res.status, etapa === "logout" ? 401 : 503);
    assertEquals((await res.json()).code, etapa === "logout" ? "credenciais_invalidas" : "indisponivel");
    assertEquals(concluiu, etapa === "troca" ? 0 : 1);
    assertEquals(revogou, etapa === "troca" ? 0 : 1);
    assertEquals(rotas.filter((r) => r.includes("refresh_token")).length, etapa === "refresh" ? 3 : 0);
    assertEquals(rotas.filter((r) => r.includes("logout?scope=local")).length, etapa === "troca" ? 0 : 1);
    assertEquals(new Set(sinais).size, sinais.length); // cada tentativa ganha prazo novo
    assert(sinais.some((s) => s.aborted));
  });
}

Deno.test("revogação local: prazo padrão de 10 s e timeout retorna false", async () => {
  assertEquals(TIMEOUT_AUTH_MS, 10_000);
  assertEquals(TIMEOUT_SOCIAL_CHAMADA_MS, 2500);
  assertEquals(TIMEOUT_SOCIAL_TOTAL_MS, 6000);
  let sinal: AbortSignal | null | undefined;
  const ok = await revogarSessaoLocalGoTrue("https://proj.test", "anon", "token", (_url, init) => {
    sinal = init?.signal;
    return Promise.resolve(new Response(null, { status: 204 }));
  });
  assert(ok);
  assert(sinal instanceof AbortSignal && !sinal.aborted);
  assertEquals(await revogarSessaoLocalGoTrue("https://proj.test", "anon", "token", (_url, init) => esperarAborto(init), 20), false);
});

Deno.test("autenticar-social: orçamento HTTP limita retries e cleanup recebe prazo independente", async () => {
  let revogou = 0;
  let refreshes = 0;
  let logoutAbortado = false;
  const db: AutenticarSocialDb = {
    consumirRateLimit: () => Promise.resolve(true),
    criarTransacaoOauth: () => Promise.resolve({ ok: true }),
    consumirTransacaoOauth: () => Promise.resolve({ ok: true }),
    concluirLoginSocial: () => Promise.resolve({ ok: true }),
    revogarSessaoPontual: () => { revogou++; return Promise.resolve(); },
  };
  const res = await tratarAutenticarSocial(pedido(), {
    supabaseUrl: "https://proj.test", anonKey: "anon", db, loginSocialAtivo: true,
    timeoutMs: 30, timeoutTotalMs: 45, aguardarMs: () => Promise.resolve(),
    fetchFn: (url, init) => {
      if (String(url).includes("pkce")) return Promise.resolve(Response.json(sessao));
      if (String(url).includes("refresh_token")) refreshes++;
      if (String(url).includes("logout")) logoutAbortado = init?.signal?.aborted === true;
      return esperarAborto(init);
    },
  });
  assertEquals(res.status, 503);
  assertEquals(refreshes, 2); // 30ms + saldo de 15ms, sem terceira tentativa com prazo novo
  assertEquals(logoutAbortado, false);
  assertEquals(revogou, 1); // cleanup SQL continua, mesmo com orçamento HTTP esgotado
});

for (const code of ["57014", "CONNECT_TIMEOUT"]) {
  Deno.test(`autenticar-social: timeout SQL ${code} recusa 503 sem chamar GoTrue`, async () => {
    let chamouHttp = false;
    const db: AutenticarSocialDb = {
      consumirRateLimit: () => Promise.reject(Object.assign(new Error("timeout sintético"), { code })),
      criarTransacaoOauth: () => Promise.resolve({ ok: true }),
      consumirTransacaoOauth: () => Promise.resolve({ ok: true }),
      concluirLoginSocial: () => Promise.resolve({ ok: true }),
      revogarSessaoPontual: () => Promise.resolve(),
    };
    const res = await tratarAutenticarSocial(pedido(), {
      supabaseUrl: "https://proj.test", anonKey: "anon", loginSocialAtivo: true, db,
      fetchFn: () => { chamouHttp = true; throw new Error("não deveria chamar"); },
    });
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
    assertEquals(chamouHttp, false);
  });
}


for (const code of ["57014", "CONNECT_TIMEOUT", "ERRO_INESPERADO"]) {
  Deno.test(`autenticar-social: falha na conclusão ${code} limpa sessão mesmo após orçamento expirar`, async () => {
    const chamadas: string[] = [];
    let revogou = 0;
    const db: AutenticarSocialDb = {
      consumirRateLimit: () => Promise.resolve(true),
      criarTransacaoOauth: () => Promise.resolve({ ok: true }),
      consumirTransacaoOauth: () => Promise.resolve({ ok: true }),
      concluirLoginSocial: async () => {
        await new Promise((r) => setTimeout(r, 20));
        throw Object.assign(new Error("falha sintética"), { code });
      },
      revogarSessaoPontual: (sid, uid) => {
        assertEquals(sid, SESSAO); assertEquals(uid, USUARIO); revogou++;
        return Promise.reject(new Error("cleanup SQL também falhou"));
      },
    };
    const res = await tratarAutenticarSocial(pedido(), {
      supabaseUrl: "https://proj.test", anonKey: "anon", loginSocialAtivo: true, db,
      timeoutMs: 30, timeoutTotalMs: 10,
      fetchFn: (url, init) => {
        chamadas.push(String(url));
        if (String(url).includes("logout")) {
          assertEquals(init?.signal?.aborted, false);
          return esperarAborto(init); // SQL precisa ocorrer mesmo se logout expirar
        }
        return Promise.resolve(Response.json(sessao));
      },
    });
    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
    assertEquals(chamadas.length, 2);
    assert(chamadas[1].endsWith("/logout?scope=local"));
    assertEquals(revogou, 1);
  });
}

Deno.test("backoff real termina no abort e limpa timer/listener", async () => {
  const controller = new AbortController();
  setTimeout(() => controller.abort(), 5);
  await aguardarRetrySocial(1000, controller.signal);
  assert(controller.signal.aborted); // sem aborto, esperaria 1000ms; sanitizer detecta timer pendente
  await aguardarRetrySocial(1000, controller.signal); // sinal já abortado não inicia timer
});
