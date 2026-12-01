import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type ConfirmarDispositivoDeps, tratarConfirmarDispositivoOtp } from "./index.ts";

// Ramos 422 de validação do corpo. Rodam antes de qualquer dependência, então o espião prova que nada foi chamado.

function depsEspionadas(chamadas: string[]): ConfirmarDispositivoDeps {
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
    dbUrl: "postgres://teste",
    pepper: "pepper-teste",
    db: db as NonNullable<ConfirmarDispositivoDeps["db"]>,
  };
}

const DESAFIO = "11111111-1111-4111-8111-111111111111";

const CASOS: Array<[string, string, string]> = [
  ["corpo JSON array", "[]", "corpo"],
  ["corpo JSON string", '"x"', "corpo"],
  ["corpo que não é JSON", "{nao-json", "corpo"],
  ["tipo desconhecido", JSON.stringify({ tipo: "x", codigo: "123456", plataforma: "android" }), "tipo"],
  [
    "codigo curto",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "12", plataforma: "android" }),
    "codigo",
  ],
  [
    "codigo com letras",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "12345a", plataforma: "android" }),
    "codigo",
  ],
  [
    "codigo com 7 dígitos",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "1234567", plataforma: "android" }),
    "codigo",
  ],
  [
    "codigo com lixo depois dos 6 dígitos",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "123456a", plataforma: "android" }),
    "codigo",
  ],
  [
    "codigo com lixo antes dos 6 dígitos",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "a123456", plataforma: "android" }),
    "codigo",
  ],
  [
    "plataforma inválida",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: "123456", plataforma: "web2" }),
    "plataforma",
  ],
  [
    "desafio_id fora do UUID no login_dispositivo",
    JSON.stringify({ tipo: "login_dispositivo", desafio_id: "nao-uuid", codigo: "123456", plataforma: "android" }),
    "desafio_id",
  ],
  [
    "email inválido no cadastro",
    JSON.stringify({ tipo: "cadastro", email: "sem-arroba", codigo: "123456", plataforma: "android" }),
    "email",
  ],
  [
    "email ausente na recuperação",
    JSON.stringify({ tipo: "recuperacao", codigo: "123456", plataforma: "ios" }),
    "email",
  ],
];

for (const [nome, corpo, campo] of CASOS) {
  Deno.test(`confirmar-dispositivo-otp: ${nome} responde 422 campo_invalido (${campo}) sem chamar dependência`, async () => {
    const chamadas: string[] = [];
    const req = new Request("https://local/functions/v1/confirmar-dispositivo-otp", {
      method: "POST",
      headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.1" },
      body: corpo,
    });

    const res = await tratarConfirmarDispositivoOtp(req, depsEspionadas(chamadas));

    assertEquals(res.status, 422);
    const body = await res.json();
    assertEquals(body.code, "campo_invalido");
    assertEquals(body.details, campo);
    assertEquals(chamadas, []);
  });
}

Deno.test("confirmar-dispositivo-otp: codigo com espaços nas pontas é aparado e passa da validação (segue para o limite por IP)", async () => {
  const corpo = JSON.stringify({ tipo: "login_dispositivo", desafio_id: DESAFIO, codigo: " 123456 ", plataforma: "android" });
  const req = new Request("https://local/functions/v1/confirmar-dispositivo-otp", {
    method: "POST",
    headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.1" },
    body: corpo,
  });

  const res = await tratarConfirmarDispositivoOtp(req, {
    fetchFn: () => Promise.reject(new Error("fetch não deveria ser chamado")),
    supabaseUrl: "https://proj.supabase.co",
    anonKey: "anon-teste",
    pepper: "pepper-teste",
    db: {
      consumirRateLimit: () => Promise.resolve(false),
    } as unknown as NonNullable<ConfirmarDispositivoDeps["db"]>,
  });

  assertEquals(res.status, 429);
  assertEquals((await res.json()).code, "limite_excedido");
});
