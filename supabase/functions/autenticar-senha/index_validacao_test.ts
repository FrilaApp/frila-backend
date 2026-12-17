import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type AutenticarSenhaDeps, tratarAutenticarSenha } from "./index.ts";

// Ramos 422 de validação do corpo. Rodam antes de qualquer dependência, então o espião prova que nem o banco nem o
// GoTrue foram chamados.

function depsEspionadas(chamadas: string[]): AutenticarSenhaDeps {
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
    db: db as NonNullable<AutenticarSenhaDeps["db"]>,
  };
}

const CASOS: Array<[string, string, string, string]> = [
  ["corpo JSON array", "[]", "campo_invalido", "corpo"],
  ["corpo JSON string", '"x"', "campo_invalido", "corpo"],
  ["corpo que não é JSON", "{nao-json", "campo_invalido", "corpo"],
  ["identificador ausente", JSON.stringify({ senha: "x", plataforma: "android" }), "campo_obrigatorio", "identificador"],
  ["ambos email e identificador", JSON.stringify({ email: "ana@frila.test", identificador: "52998224725", senha: "x", plataforma: "android" }), "campo_invalido", "identificador"],
  ["email sem arroba", JSON.stringify({ email: "ana", senha: "x", plataforma: "android" }), "campo_invalido", "email"],
  ["documento inválido", JSON.stringify({ identificador: "52998224724", senha: "x", plataforma: "android" }), "documento_invalido", "identificador"],
  [
    "senha vazia",
    JSON.stringify({ email: "ana@frila.test", senha: "", plataforma: "android" }),
    "campo_obrigatorio",
    "senha",
  ],
  [
    "senha que não é texto",
    JSON.stringify({ email: "ana@frila.test", senha: 123, plataforma: "android" }),
    "campo_obrigatorio",
    "senha",
  ],
  [
    "plataforma inválida",
    JSON.stringify({ email: "ana@frila.test", senha: "x", plataforma: "web2" }),
    "campo_invalido",
    "plataforma",
  ],
];

for (const [nome, corpo, code, campo] of CASOS) {
  Deno.test(`autenticar-senha: ${nome} responde 422 ${code} (${campo}) sem chamar dependência`, async () => {
    const chamadas: string[] = [];
    const req = new Request("https://local/functions/v1/autenticar-senha", {
      method: "POST",
      headers: { "Content-Type": "application/json", "cf-connecting-ip": "198.51.100.1" },
      body: corpo,
    });

    const res = await tratarAutenticarSenha(req, depsEspionadas(chamadas));

    assertEquals(res.status, 422);
    const body = await res.json();
    assertEquals(body.code, code);
    assertEquals(body.details, campo);
    assertEquals(chamadas, []);
  });
}
