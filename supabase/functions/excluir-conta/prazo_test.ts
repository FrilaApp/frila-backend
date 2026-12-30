// O prazo único da exclusão: a conta sai inteira dentro dele ou não sai, e a resposta chega antes de os
// apps desistirem.
//
// O serviço de contas é simulado por HTTP, e os prazos são os de produção. Os casos de cada teste correm
// juntos, para a espera ser a do mais lento e não a soma.

import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { FOLGA_DO_COMMIT_MS, handler, HandlerDeps, Prazo, TIMEOUT_PADRAO_MS } from "./index.ts";

const USER_ID = "a1111111-1111-4000-8000-000000000001";
// iPhone (`timeoutIntervalForRequest`), Android (`TIMEOUT_REQUISICAO_MS`) e web (`conta/dados.ts`).
const PRAZO_DO_APP_MS = 15_000;
const RESUMO = { perfil_removido_em: "2026-12-24T12:00:00Z", dados_apagados_ate: "2027-01-08", turnos_cancelados: 0 };

/** Espera `ms`, ou menos se `sinal` abortar. */
const esperar = (ms: number, sinal?: AbortSignal) =>
  new Promise<void>((seguir) => {
    const relogio = setTimeout(seguir, ms);
    sinal?.addEventListener("abort", () => {
      clearTimeout(relogio);
      seguir();
    });
  });

interface Cenario {
  /** Quanto o serviço de contas leva para responder quem é a pessoa. */
  authMs?: number;
  /** O que o banco faz na exclusão; sem isto, confirma na hora. */
  banco?: (prazo: Prazo) => Promise<void>;
  registro?: (prazo: Prazo) => Promise<void>;
}

/** Pede a exclusão como um app: por HTTP, desistindo em 15 s. */
async function pedir({ authMs = 0, banco, registro }: Cenario) {
  let registrada = false;
  let excluida = false;
  const fim = new AbortController();
  const local = { port: 0, hostname: "127.0.0.1", onListen: () => {} };
  const auth = Deno.serve({ ...local, signal: fim.signal }, async () => {
    await esperar(authMs, fim.signal);
    return Response.json({ id: USER_ID });
  });
  const deps: HandlerDeps = {
    supabaseUrl: `http://127.0.0.1:${auth.addr.port}`,
    anonKey: "anon-mock",
    sqlClient: {
      registrarPedido: async (_id, prazo) => {
        await registro?.(prazo);
        registrada = true;
      },
      query: async (_id, prazo) => {
        await banco?.(prazo);
        excluida = true;
        return { dados: RESUMO };
      },
      registrarFalhaDaApple: () => Promise.resolve(),
    },
  };
  const funcao = Deno.serve(local, (req) => handler(req, deps));
  try {
    const inicio = performance.now();
    const res = await fetch(`http://127.0.0.1:${funcao.addr.port}`, {
      method: "POST",
      headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
      body: JSON.stringify({ confirmar: true }),
      signal: AbortSignal.timeout(PRAZO_DO_APP_MS),
    });
    const corpo = await res.json();
    return { status: res.status, corpo, ms: performance.now() - inicio, registrada, excluida };
  } finally {
    fim.abort();
    await Promise.all([funcao.shutdown(), auth.finished]);
  }
}

const assertNoPrazo = (r: { ms: number }, ate: number) =>
  assert(r.ms < ate && r.ms < PRAZO_DO_APP_MS, `respondeu em ${Math.round(r.ms)} ms`);

Deno.test("prazo: a resposta mais demorada ainda deixa 3 s de folga para a rede do app", () => {
  assert(TIMEOUT_PADRAO_MS + FOLGA_DO_COMMIT_MS <= PRAZO_DO_APP_MS - 3_000);
});

Deno.test("prazo: com a dependência lenta, a exclusão termina ou falha por inteiro antes de o app desistir", async (t) => {
  // Como o Postgres com `statement_timeout`: leva `ms`, e o que passa do prazo volta atrás com erro.
  const bancoDe = (ms: number) => async (prazo: Prazo) => {
    await esperar(Math.min(ms, prazo.restanteMs()));
    if (ms > prazo.restanteMs()) throw { code: "57014", message: "canceling statement due to statement timeout" };
  };
  const mudo = () => new Promise<void>(() => {});

  const [contas12, contas30, contas9, somaEstoura, bancoMudo, registroMudo] = await Promise.all([
    pedir({ authMs: 12_000 }),
    pedir({ authMs: 30_000 }),
    pedir({ authMs: 9_000 }),
    pedir({ authMs: 6_000, banco: bancoDe(6_000) }),
    pedir({ banco: mudo }),
    pedir({ registro: mudo }),
  ]);

  await t.step("serviço de contas em 12 s e em 30 s: erro no prazo, e o banco nem é tocado", () => {
    for (const r of [contas12, contas30]) {
      assertEquals(r.status, 502);
      assertEquals(r.corpo.code, "erro_interno");
      assertEquals([r.registrada, r.excluida], [false, false]);
      assertNoPrazo(r, 11_000);
    }
  });
  await t.step("serviço de contas em 9 s: ainda dá tempo, e a conta sai", () => {
    assertEquals(contas9.status, 202);
    assertEquals(contas9.corpo, RESUMO);
    assertNoPrazo(contas9, 11_000);
  });
  await t.step("cada um cabe no prazo e a soma não: falha por inteiro", () => {
    assertEquals(somaEstoura.status, 500);
    assertEquals([somaEstoura.registrada, somaEstoura.excluida], [true, false]);
    assertNoPrazo(somaEstoura, 11_000);
  });
  await t.step("banco que não responde nunca: a resposta sai mesmo assim", () => {
    for (const r of [bancoMudo, registroMudo]) {
      assertEquals(r.status, 500);
      assertEquals(r.excluida, false);
      assertNoPrazo(r, 13_000);
    }
  });
});
