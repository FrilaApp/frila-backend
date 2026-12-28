// A exclusão que para porque a guarda da apuração não se gravou: a pessoa recebe a mesma resposta de qualquer outra falha, e a
// equipe é avisada por e-mail, fora do banco, só com o código da conta e o tipo da peça.

import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import type { Email, ResultadoEnvio } from "../enviar-email/provedor.ts";
import { pecaSemGuarda } from "./aviso.ts";
import { handler } from "./index.ts";

const CONTA = "a1111111-1111-4000-8000-000000000001";
const DA_GUARDA = { code: "ZG001", message: "guarda_nao_gravada", detail: "vaga", hint: "ligacao_verificada", where: "Rua Sintética 38", query: "select 1" };
const DA_GUARDA_NV = { ...DA_GUARDA, hint: "ligacao_nao_verificada" };
type Global = { EdgeRuntime?: { waitUntil(t: Promise<unknown>): void } };

/** Pede a exclusão com o banco falhando com `erro`. `enviar` faz o papel do SMTP. */
async function pedir(
  erro: unknown,
  enviar?: (email: Email) => Promise<ResultadoEnvio>,
  segundoPlano = false,
  contar: () => Promise<void> = () => Promise.resolve(),
) {
  const emails: Email[] = [];
  const contados: string[] = [];
  const log: string[] = [];
  const tarefas: Promise<unknown>[] = [];
  const original = console.error;
  console.error = (...x: unknown[]) => void log.push(x.join(" "));
  if (segundoPlano) (globalThis as Global).EdgeRuntime = { waitUntil: (t) => void tarefas.push(t) };
  try {
    const res = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { Authorization: "Bearer token-valido", "Content-Type": "application/json" },
        body: JSON.stringify({ confirmar: true }),
      }),
      {
        supabaseUrl: "http://127.0.0.1:1",
        anonKey: "anon-mock",
        fetchFn: (() => Promise.resolve(Response.json({ id: CONTA }))) as typeof fetch,
        sqlClient: {
          registrarPedido: () => Promise.resolve(),
          query: () => Promise.reject(erro),
          registrarFalhaDaApple: () => Promise.resolve(),
          contarEmail: (classe: string) => {
            contados.push(classe);
            return contar();
          },
        },
        enviar: (email) => {
          emails.push(email);
          return enviar?.(email) ?? Promise.resolve({ ok: true });
        },
      },
    );
    const resposta = { status: res.status, corpo: await res.text(), cabecalhos: [...res.headers] };
    return { resposta, emails, contados, log, tarefas };
  } finally {
    console.error = original;
    delete (globalThis as Global).EdgeRuntime;
  }
}

Deno.test("guarda: a resposta é igual à das outras falhas da exclusão, no status, no corpo e nos cabeçalhos", async () => {
  const daGuarda = await pedir(DA_GUARDA);
  assertEquals(daGuarda.resposta.status, 500);
  assertEquals(daGuarda.resposta.corpo, '{"code":"erro_interno","message":"erro_interno","details":null}');
  for (const outra of [{ code: "40P01", message: "deadlock detected" }, { code: "57014", message: "timeout" }, new Error("caiu")]) {
    const r = await pedir(outra);
    assertEquals(r.resposta, daGuarda.resposta);
    assertEquals(r.log, daGuarda.log);
    assertEquals(r.emails, []);
  }
});

Deno.test("guarda: o aviso leva o código da conta e o tipo da peça, sem conteúdo, para a caixa dos casos", async () => {
  Deno.env.set("EMAIL_CASOS", "casos@frila.test");
  Deno.env.set("EMAIL_EQUIPE", "alertas@frila.test");
  try {
    const { emails } = await pedir(DA_GUARDA);
    assertEquals(emails.length, 1);
    assertEquals(emails[0].para, "casos@frila.test");
    assertEquals(emails[0].assunto, "[Frila] Exclusão de conta não concluída");
    assert(emails[0].texto.includes(`Conta: ${CONTA}\nTipo da peça: vaga\n`));
    assert(!emails[0].texto.includes("não verificada"), "ligação conferida não leva a linha de não verificada");
    assert(!/Sintética|select|guarda_nao_gravada/.test(JSON.stringify(emails)));
    Deno.env.set("EMAIL_CASOS", "não é e-mail");
    assertEquals((await pedir(DA_GUARDA)).emails[0].para, "suporte@frilabr.com");
  } finally {
    Deno.env.delete("EMAIL_CASOS");
    Deno.env.delete("EMAIL_EQUIPE");
  }
});

Deno.test("guarda: consulta de caso/ordem falhou — o aviso diz 'ligação não verificada', e a resposta ao app é a mesma", async () => {
  const verificada = await pedir(DA_GUARDA);
  const naoVerif = await pedir(DA_GUARDA_NV);
  assertEquals(naoVerif.resposta, verificada.resposta);
  assert(naoVerif.emails[0].texto.includes("Ligação não verificada"));
  assert(naoVerif.emails[0].texto.includes("Conta: ") && naoVerif.emails[0].texto.includes("Tipo da peça: vaga"));
  assert(!JSON.stringify(naoVerif.emails).toLowerCase().includes("select 1"), "o aviso não leva o conteúdo do erro");
});

Deno.test("guarda: a resposta não espera o aviso", async () => {
  let soltar = () => {};
  const preso = new Promise<ResultadoEnvio>((r) => (soltar = () => r({ ok: true })));
  const { resposta, emails, tarefas } = await pedir(DA_GUARDA, () => preso, true);
  assertEquals([resposta.status, emails.length, tarefas.length], [500, 1, 1]);
  soltar();
  await Promise.all(tarefas);
});

Deno.test("guarda: o aviso que falha tenta mais uma vez, não muda a resposta, e o log não diz a conta nem a peça", async () => {
  const falhas: [() => Promise<ResultadoEnvio>, number, string][] = [
    [() => Promise.resolve({ ok: false, codigo: "falha_de_conexao", transitorio: true }), 2, "falha_de_conexao"],
    [() => Promise.resolve({ ok: false, codigo: "smtp_550", transitorio: false }), 1, "smtp_550"],
    [() => Promise.reject(new Error(`caiu com ${CONTA}`)), 1, "erro_inesperado"],
  ];
  for (const [enviar, vezes, codigo] of falhas) {
    const { resposta, emails, log } = await pedir(DA_GUARDA, enviar);
    assertEquals([resposta.status, emails.length], [500, vezes]);
    assert(log.some((l) => l.includes(`não saiu (${codigo})`)));
    assert(!log.join("\n").includes(CONTA) && !log.join("\n").includes("vaga"));
  }
});

Deno.test("guarda: só o ZG001 é da guarda, e um tipo de peça fora do formato não vai para o e-mail", () => {
  assertEquals(pecaSemGuarda(DA_GUARDA), { peca: "vaga", verificada: true });
  assertEquals(pecaSemGuarda(DA_GUARDA_NV), { peca: "vaga", verificada: false });
  assertEquals(pecaSemGuarda({ code: "ZG001", detail: "Rua Sintética 38" }), { peca: "desconhecida", verificada: true });
  assertEquals([{ code: "PGRST" }, { code: "40P01", detail: "vaga" }, null, new Error("x")].map(pecaSemGuarda), [null, null, null, null]);
});

Deno.test("guarda: o aviso à equipe conta no dia depois de sair; o que não saiu não conta", async () => {
  assertEquals((await pedir(DA_GUARDA)).contados, ["critico"]);
  const recusa = () => Promise.resolve<ResultadoEnvio>({ ok: false, codigo: "smtp_550", transitorio: false });
  assertEquals((await pedir(DA_GUARDA, recusa)).contados, []);
});

Deno.test("guarda: a falha da contagem não muda o aviso, e o registro não leva dado", async () => {
  const r = await pedir(DA_GUARDA, undefined, false, () => Promise.reject(new Error("Rua Sintética 38")));
  assertEquals(r.emails.length, 1);
  assertEquals(r.log.filter((l) => l.includes("Sintética")), []);
  assert(r.log.includes("excluir-conta: o aviso à equipe saiu e não foi contado"));
});
