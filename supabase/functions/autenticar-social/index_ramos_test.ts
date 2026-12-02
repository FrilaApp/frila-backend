// Ramos do autenticar-social que nenhum outro teste afirma: transação que não abre (409/503), sessão malformada do GoTrue (503),
// configuração vazia (503 antes do banco), precisa_definir_senha verdadeiro e motivo desconhecido ao consumir a transação (401).
// Onde a recusa vem antes da conclusão, o stub de concluirLoginSocial prova que ela NÃO foi chamada.

import { assertEquals } from "jsr:@std/assert@1.0.19";
import { hashTokenDispositivo } from "../_compartilhado/dispositivo_auth.ts";
import { type AutenticarSocialDb, tratarAutenticarSocial } from "./index.ts";

const SEGREDO_B116 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
const CARIMBO = 1764030000;
const OPCOES_IP = { chavesBrutas: `a1:${SEGREDO_B116}`, agoraSegundos: CARIMBO + 5 };
const TX_ID = "33333333-3333-4333-8333-333333333333";
const USUARIO = "11111111-1111-4111-8111-111111111111";

function fakeJwt(sessionId: string): string {
  const header = btoa(JSON.stringify({ alg: "HS256", typ: "JWT" })).replace(/=/g, "");
  const payload = btoa(JSON.stringify({ sub: USUARIO, session_id: sessionId })).replace(/=/g, "");
  return `${header}.${payload}.sig`;
}

function sessaoFake(sessionId = "22222222-2222-4222-8222-222222222222") {
  return {
    access_token: fakeJwt(sessionId),
    token_type: "bearer",
    expires_in: 3600,
    refresh_token: `ref-${sessionId}`,
    user: { id: USUARIO, email: "ana@frila.test" },
  };
}

async function cabecalhosWeb(ip = "203.0.113.42"): Promise<Record<string, string>> {
  const hmac = await hashTokenDispositivo(`v1|${ip}|${CARIMBO}|anon`, SEGREDO_B116);
  return {
    "Content-Type": "application/json",
    "cf-connecting-ip": "198.51.100.1",
    "x-frila-ip-visitante": ip,
    "x-frila-ip-carimbo": String(CARIMBO),
    "x-frila-ip-assinatura": `v1;k=a1;${hmac}`,
  };
}

interface Visto {
  concluiu: number;
  tocouNoBanco: number;
}

function dbEspiao(visto: Visto, overrides: Partial<AutenticarSocialDb> = {}): AutenticarSocialDb {
  return {
    consumirRateLimit: () => {
      visto.tocouNoBanco += 1;
      return Promise.resolve(true);
    },
    criarTransacaoOauth: () => Promise.resolve({ ok: true, transacao_id: TX_ID, expira_em: "2026-11-25T21:10:00Z" }),
    consumirTransacaoOauth: () => Promise.resolve({ ok: true, provedor: "apple" }),
    concluirLoginSocial: () => {
      visto.concluiu += 1;
      return Promise.resolve({ ok: true, precisa_definir_senha: false });
    },
    revogarSessaoPontual: () => Promise.resolve(),
    ...overrides,
  };
}

async function pedido(fluxo: "iniciar_pkce" | "pkce"): Promise<Request> {
  const corpo = fluxo === "iniciar_pkce"
    ? {
      provedor: "apple",
      fluxo,
      plataforma: "web",
      code_challenge: "c".repeat(43),
      redirect_to: "https://frila-web-dev.frilabr.workers.dev/app/entrar/apple/retorno",
    }
    : {
      provedor: "apple",
      fluxo,
      plataforma: "web",
      transacao_id: TX_ID,
      codigo: "cod-oauth-1234",
      code_verifier: "v".repeat(43),
    };
  return new Request("https://local/functions/v1/autenticar-social", {
    method: "POST",
    headers: await cabecalhosWeb("203.0.113.77"),
    body: JSON.stringify(corpo),
  });
}

const BASE = { supabaseUrl: "https://proj.supabase.co", anonKey: "anon-test", opcoesIp: OPCOES_IP, loginSocialAtivo: true };

Deno.test("autenticar-social: criarTransacaoOauth recusada com desafio_ja_usado responde 409", async () => {
  const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
  const db = dbEspiao(visto, { criarTransacaoOauth: () => Promise.resolve({ ok: false, motivo: "desafio_ja_usado" }) });

  const res = await tratarAutenticarSocial(await pedido("iniciar_pkce"), { ...BASE, db });

  assertEquals(res.status, 409);
  assertEquals((await res.json()).code, "desafio_ja_usado");
});

for (
  const [nome, criada] of [
    ["outro motivo", { ok: false, motivo: "qualquer_outro" }],
    ["sem motivo", { ok: false }],
    ["ok falso mesmo com ids", { ok: false, transacao_id: TX_ID, expira_em: "2026-11-25T21:10:00Z", motivo: "x" }],
    ["ok sem transacao_id", { ok: true, expira_em: "2026-11-25T21:10:00Z" }],
    ["ok sem expira_em", { ok: true, transacao_id: TX_ID }],
  ] as const
) {
  Deno.test(`autenticar-social: criarTransacaoOauth com ${nome} responde 503 indisponivel`, async () => {
    const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
    const db = dbEspiao(visto, { criarTransacaoOauth: () => Promise.resolve(criada) });

    const res = await tratarAutenticarSocial(await pedido("iniciar_pkce"), { ...BASE, db });

    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
  });
}

Deno.test("autenticar-social: GoTrue 200 com sessão malformada responde 503 e não conclui o login", async () => {
  const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
  const fetchFn: typeof fetch = () => Promise.resolve(Response.json({ access_token: "so-isto" }));

  const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, fetchFn, db: dbEspiao(visto) });

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(visto.concluiu, 0);
});

for (
  const [nome, deps] of [
    ["supabaseUrl vazia", { supabaseUrl: "" }],
    ["anonKey vazia", { anonKey: "" }],
  ] as const
) {
  Deno.test(`autenticar-social: ${nome} responde 503 antes de abrir o banco`, async () => {
    const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };

    const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, ...deps, db: dbEspiao(visto) });

    assertEquals(res.status, 503);
    assertEquals((await res.json()).code, "indisponivel");
    assertEquals(visto.tocouNoBanco, 0);
    assertEquals(visto.concluiu, 0);
  });
}

Deno.test("autenticar-social: sem db e sem dbUrl responde 503 antes de abrir o banco", async () => {
  const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, dbUrl: "" });

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
});

Deno.test("autenticar-social: precisa_definir_senha verdadeiro chega como true na resposta", async () => {
  const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
  const fetchFn: typeof fetch = (input) => {
    const url = String(input);
    if (url.includes("grant_type=pkce")) return Promise.resolve(Response.json(sessaoFake("sess-prov")));
    if (url.includes("grant_type=refresh_token")) return Promise.resolve(Response.json(sessaoFake("sess-final")));
    throw new Error(`URL inesperada: ${url}`);
  };
  const db = dbEspiao(visto, {
    concluirLoginSocial: () => {
      visto.concluiu += 1;
      return Promise.resolve({ ok: true, precisa_definir_senha: true });
    },
  });

  const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, fetchFn, db });

  assertEquals(res.status, 200);
  assertEquals((await res.json()).precisa_definir_senha, true);
  assertEquals(visto.concluiu, 1);
});

for (
  const [nome, conclusao] of [
    ["motivo desconhecido", { ok: false, motivo: "qualquer_coisa" }],
    ["sem motivo", { ok: false }],
  ] as const
) {
  Deno.test(`autenticar-social: concluirLoginSocial com ${nome} responde 401 credenciais_invalidas e revoga a sessão provisória`, async () => {
    const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
    const chamadasAoGoTrue: string[] = [];
    const fetchFn: typeof fetch = (input) => {
      const url = String(input);
      chamadasAoGoTrue.push(url);
      if (url.includes("grant_type=pkce")) return Promise.resolve(Response.json(sessaoFake("sess-prov")));
      if (url.includes("/logout")) return Promise.resolve(new Response(null, { status: 204 }));
      throw new Error(`URL inesperada: ${url}`);
    };
    const revogadas: Array<string | null> = [];
    const db = dbEspiao(visto, {
      concluirLoginSocial: () => {
        visto.concluiu += 1;
        return Promise.resolve(conclusao);
      },
      revogarSessaoPontual: (sessionId) => {
        revogadas.push(sessionId);
        return Promise.resolve();
      },
    });

    const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, fetchFn, db });

    // Só o token_ja_usado vira 409; qualquer outro motivo é 401 (não 403 nem 5xx), sem entregar sessão.
    assertEquals(res.status, 401);
    assertEquals((await res.json()).code, "credenciais_invalidas");
    assertEquals(visto.concluiu, 1);
    assertEquals(revogadas, ["sess-prov"]);
    assertEquals(chamadasAoGoTrue.some((u) => u.includes("grant_type=refresh_token")), false);
  });
}

for (
  const [nome, consumo] of [
    ["motivo desconhecido", { ok: false, motivo: "qualquer_coisa" }],
    ["sem motivo", { ok: false }],
  ] as const
) {
  Deno.test(`autenticar-social: consumirTransacaoOauth com ${nome} responde 401 e nem chama o GoTrue nem conclui`, async () => {
    const visto: Visto = { concluiu: 0, tocouNoBanco: 0 };
    let chamouGoTrue = false;
    const fetchFn: typeof fetch = () => {
      chamouGoTrue = true;
      return Promise.resolve(Response.json(sessaoFake()));
    };
    const db = dbEspiao(visto, { consumirTransacaoOauth: () => Promise.resolve(consumo) });

    const res = await tratarAutenticarSocial(await pedido("pkce"), { ...BASE, fetchFn, db });

    assertEquals(res.status, 401);
    assertEquals((await res.json()).code, "credenciais_invalidas");
    assertEquals(chamouGoTrue, false);
    assertEquals(visto.concluiu, 0);
  });
}
