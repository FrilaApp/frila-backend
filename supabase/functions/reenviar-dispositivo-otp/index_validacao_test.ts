import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type ReenviarDesafioDeps, tratarReenviarDispositivoOtp } from "./index.ts";

// Validação do corpo (422), configuração ausente (503) e reserva ok sem dados do desafio (410).

function depsEspionadas(chamadas: string[], sobrescritas: Partial<ReenviarDesafioDeps> = {}): ReenviarDesafioDeps {
  const db = new Proxy({}, {
    get: (_alvo, nome) =>
      nome === "then" ? undefined : (..._args: unknown[]) => {
        chamadas.push(`db.${String(nome)}`);
        throw new Error(`db.${String(nome)} não deveria ser chamado`);
      },
  });
  return {
    fetchFn: (entrada: string | URL | Request) => {
      chamadas.push(`fetch ${entrada instanceof Request ? entrada.url : String(entrada)}`);
      return Promise.reject(new Error("fetch não deveria ser chamado"));
    },
    supabaseUrl: "https://proj.supabase.co",
    anonKey: "anon-teste",
    db: db as NonNullable<ReenviarDesafioDeps["db"]>,
    ...sobrescritas,
  };
}

function requisicao(corpo: string): Request {
  return new Request("https://local/functions/v1/reenviar-dispositivo-otp", {
    method: "POST",
    headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.1" },
    body: corpo,
  });
}

const CASOS: Array<[string, string, string]> = [
  ["corpo JSON array", "[]", "corpo"],
  ["corpo JSON string", '"x"', "corpo"],
  ["corpo que não é JSON", "{nao-json", "corpo"],
  ["desafio_id fora do UUID", JSON.stringify({ desafio_id: "abc" }), "desafio_id"],
  ["desafio_id ausente", JSON.stringify({}), "desafio_id"],
];

for (const [nome, corpo, campo] of CASOS) {
  Deno.test(`reenviar-dispositivo-otp: ${nome} responde 422 campo_invalido (${campo}) sem chamar dependência`, async () => {
    const chamadas: string[] = [];

    const res = await tratarReenviarDispositivoOtp(requisicao(corpo), depsEspionadas(chamadas));

    assertEquals(res.status, 422);
    const body = await res.json();
    assertEquals(body.code, "campo_invalido");
    assertEquals(body.details, campo);
    assertEquals(chamadas, []);
  });
}

Deno.test("reenviar-dispositivo-otp: anonKey vazia responde 503 indisponivel sem chamar dependência", async () => {
  const chamadas: string[] = [];
  const corpo = JSON.stringify({ desafio_id: "11111111-1111-4111-8111-111111111111" });

  const res = await tratarReenviarDispositivoOtp(requisicao(corpo), depsEspionadas(chamadas, { anonKey: "" }));

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(chamadas, []);
});

Deno.test("reenviar-dispositivo-otp: supabaseUrl vazia responde 503 indisponivel sem chamar dependência", async () => {
  const chamadas: string[] = [];
  const corpo = JSON.stringify({ desafio_id: "11111111-1111-4111-8111-111111111111" });

  const res = await tratarReenviarDispositivoOtp(requisicao(corpo), depsEspionadas(chamadas, { supabaseUrl: "" }));

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(chamadas, []);
});

Deno.test("reenviar-dispositivo-otp: sem db e sem dbUrl responde 503 indisponivel sem chamar dependência", async () => {
  const chamadas: string[] = [];
  const corpo = JSON.stringify({ desafio_id: "11111111-1111-4111-8111-111111111111" });

  const res = await tratarReenviarDispositivoOtp(
    requisicao(corpo),
    { ...depsEspionadas(chamadas), db: undefined, dbUrl: "" },
  );

  assertEquals(res.status, 503);
  assertEquals((await res.json()).code, "indisponivel");
  assertEquals(chamadas, []);
});

Deno.test("reenviar-dispositivo-otp: desafio_id com espaços nas pontas é aparado e passa da validação (segue para o limite por IP)", async () => {
  const corpo = JSON.stringify({ desafio_id: " 11111111-1111-4111-8111-111111111111 " });

  const res = await tratarReenviarDispositivoOtp(requisicao(corpo), {
    fetchFn: () => Promise.reject(new Error("fetch não deveria ser chamado")),
    supabaseUrl: "https://proj.supabase.co",
    anonKey: "anon-teste",
    db: {
      consumirRateLimit: () => Promise.resolve(false),
    } as unknown as NonNullable<ReenviarDesafioDeps["db"]>,
  });

  assertEquals(res.status, 429);
  assertEquals((await res.json()).code, "limite_excedido");
});

const RESERVA_COMPLETA = {
  status: "ok" as const,
  email_normalizado: "ana@frila.test",
  email_hash: "hash-do-email",
  expira_em: "2026-11-25T00:10:00Z",
};

for (const campoFaltando of ["email_normalizado", "email_hash", "expira_em"] as const) {
  Deno.test(`reenviar-dispositivo-otp: reserva ok sem ${campoFaltando} responde 410 desafio_expirado sem enviar e-mail`, async () => {
    const chamadas: string[] = [];
    const corpo = JSON.stringify({ desafio_id: "11111111-1111-4111-8111-111111111111" });
    const reserva: Record<string, unknown> = { ...RESERVA_COMPLETA };
    delete reserva[campoFaltando];

    const res = await tratarReenviarDispositivoOtp(requisicao(corpo), {
      fetchFn: (entrada) => {
        chamadas.push(`fetch ${String(entrada)}`);
        return Promise.resolve(Response.json({}));
      },
      supabaseUrl: "https://proj.supabase.co",
      anonKey: "anon-teste",
      db: {
        consumirRateLimit: () => Promise.resolve(true),
        reservarReenvioDesafio: () => Promise.resolve(reserva as { status: "ok" }),
      },
    });

    assertEquals(res.status, 410);
    assertEquals((await res.json()).code, "desafio_expirado");
    assertEquals(chamadas, []);
  });
}
