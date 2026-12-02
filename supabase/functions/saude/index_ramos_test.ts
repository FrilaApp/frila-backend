// Ramos da função saude sem teste: consultas que voltam vazias, conversão de texto em número, ordem dos registros de falha
// e status vazio vindo dos jobs. As consultas vazias e a conversão passam pelo criarSqlProbe REAL com um cliente SQL falso.

import { assertEquals } from "jsr:@std/assert@1.0.19";
import { criarSqlProbe, encerrarClientes, InfoSaudeCron, InfoSaudeOperacional, processarSaude, SqlProbe } from "./index.ts";

type Linhas = Array<Record<string, unknown>>;

const CRON_SAUDAVEL = {
  saudavel: true,
  status: "saudavel",
  despacho_idade_segundos: 10,
  vigia_idade_segundos: 20,
  despacho_ativo: true,
  vigia_ativo: true,
};

const OPERACIONAL_SAUDAVEL = {
  saudavel: true,
  status: "saudavel",
  entrega_idade_segundos: 10,
  entrega_ativo: true,
  registro_idade_segundos: 10,
  registro_ativo: true,
  fila_idade_segundos: 0,
  transporte_falhas: 0,
  transporte_legivel: true,
  entrega_falhas: 0,
};

interface Banco {
  cron?: Linhas;
  operacional?: Linhas;
  falhas: Array<[string, string]>;
}

/** Um `postgres` falso: devolve as linhas configuradas para cada consulta e anota o que foi registrado como falha. */
function probeComBanco(banco: Banco): SqlProbe {
  const fabrica = (_url: string) => {
    const fn = ((strings: TemplateStringsArray, ...valores: unknown[]) => {
      const q = strings.join(" ");
      if (q.includes("consultar_saude_cron")) return Promise.resolve(banco.cron ?? [CRON_SAUDAVEL]);
      if (q.includes("consultar_saude_operacional")) return Promise.resolve(banco.operacional ?? [OPERACIONAL_SAUDAVEL]);
      if (q.includes("registrar_falha_execucao")) {
        banco.falhas.push([String(valores[0]), String(valores[1])]);
        return Promise.resolve([]);
      }
      return Promise.resolve([{ ping: 1 }]);
    }) as unknown as ReturnType<NonNullable<Parameters<typeof criarSqlProbe>[1]>>;
    (fn as unknown as { end: () => Promise<void> }).end = () => Promise.resolve();
    return fn;
  };
  return criarSqlProbe("postgres://teste:teste@127.0.0.1:54322/saude_ramos_teste", fabrica);
}

async function consultar(banco: Banco, metodo = "GET"): Promise<{ res: Response; log: string }> {
  const linhas: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => {
    linhas.push(args.map(String).join(" "));
  };
  try {
    await encerrarClientes();
    const res = await processarSaude(new Request("http://localhost/functions/v1/saude", { method: metodo }), {
      sqlProbe: probeComBanco(banco),
    });
    return { res, log: linhas.join("\n") };
  } finally {
    console.log = original;
    await encerrarClientes();
  }
}

Deno.test("saude: consultar_saude_cron vazio responde 503 atrasado com idades nulas e registra a falha dos jobs", async () => {
  const banco: Banco = { cron: [], falhas: [] };

  const { res } = await consultar(banco);

  assertEquals(res.status, 503);
  const corpo = await res.json();
  assertEquals(corpo.ok, false);
  assertEquals(corpo.status, "atrasado");
  assertEquals(corpo.despacho_idade_segundos, null);
  assertEquals(corpo.vigia_idade_segundos, null);
  assertEquals(banco.falhas, [["saude", "jobs_cron_atrasados"]]);
});

Deno.test("saude: consultar_saude_operacional vazio responde 503 degradado, registra operacao_degradada e loga o detalhe", async () => {
  const banco: Banco = { operacional: [], falhas: [] };

  const { res, log } = await consultar(banco);

  assertEquals(res.status, 503);
  const corpo = await res.json();
  assertEquals(corpo.ok, false);
  assertEquals(corpo.status, "degradado");
  assertEquals(banco.falhas, [["saude", "operacao_degradada"]]);
  assertEquals(log.includes("saude_operacional_degradada"), true);
});

Deno.test("saude: HEAD com consultar_saude_cron vazio responde 503 sem corpo", async () => {
  const { res } = await consultar({ cron: [], falhas: [] }, "HEAD");

  assertEquals(res.status, 503);
  assertEquals(await res.text(), "");
});

Deno.test("saude: HEAD com consultar_saude_operacional vazio responde 503 sem corpo", async () => {
  const { res } = await consultar({ operacional: [], falhas: [] }, "HEAD");

  assertEquals(res.status, 503);
  assertEquals(await res.text(), "");
});

Deno.test("saude: idade dos jobs que chega como texto vira número, e nulo continua nulo", async () => {
  const comTexto = await consultar({
    cron: [{ ...CRON_SAUDAVEL, despacho_idade_segundos: "12", vigia_idade_segundos: "34" }],
    falhas: [],
  });
  assertEquals(comTexto.res.status, 200);
  const corpo = await comTexto.res.json();
  assertEquals(corpo.despacho_idade_segundos, 12);
  assertEquals(corpo.vigia_idade_segundos, 34);

  const comNulo = await consultar({
    cron: [{ ...CRON_SAUDAVEL, despacho_idade_segundos: null, vigia_idade_segundos: null }],
    falhas: [],
  });
  assertEquals(comNulo.res.status, 200);
  const corpoNulo = await comNulo.res.json();
  assertEquals(corpoNulo.despacho_idade_segundos, null);
  assertEquals(corpoNulo.vigia_idade_segundos, null);
});

Deno.test("saude: números da sonda operacional que chegam como texto viram número no log, e nulo continua nulo", async () => {
  const { log } = await consultar({
    operacional: [{
      ...OPERACIONAL_SAUDAVEL,
      saudavel: false,
      status: "degradado",
      fila_idade_segundos: "1200",
      entrega_idade_segundos: null,
      transporte_falhas: "3",
      entrega_falhas: null,
    }],
    falhas: [],
  });

  assertEquals(log.includes('"fila_idade_segundos":1200'), true);
  assertEquals(log.includes('"entrega_idade_segundos":null'), true);
  assertEquals(log.includes('"transporte_falhas":3'), true);
  assertEquals(log.includes('"entrega_falhas":0'), true);
});

Deno.test("saude: jobs e sonda operacional doentes juntos registram operacao_degradada antes de jobs_cron_atrasados", async () => {
  const falhas: string[] = [];
  const jobsDoentes: InfoSaudeCron = { ...CRON_SAUDAVEL, saudavel: false, status: "atrasado" };
  const operacionalDoente: InfoSaudeOperacional = { ...OPERACIONAL_SAUDAVEL, saudavel: false, status: "degradado" };
  const probe: SqlProbe = {
    ping: () => Promise.resolve(true),
    consultarJobs: () => Promise.resolve(jobsDoentes),
    consultarOperacional: () => Promise.resolve(operacionalDoente),
    registrarFalha: (_origem: string, codigo: string) => {
      falhas.push(codigo);
      return Promise.resolve();
    },
  };
  const original = console.log;
  console.log = () => {};
  let res: Response;
  try {
    res = await processarSaude(new Request("http://localhost/functions/v1/saude", { method: "GET" }), { sqlProbe: probe });
  } finally {
    console.log = original;
  }

  assertEquals(res.status, 503);
  assertEquals((await res.json()).status, "atrasado");
  assertEquals(falhas, ["operacao_degradada", "jobs_cron_atrasados"]);
});

Deno.test("saude: jobs doentes com status vazio caem em atrasado no corpo", async () => {
  const probe: SqlProbe = {
    ping: () => Promise.resolve(true),
    consultarJobs: () => Promise.resolve({ ...CRON_SAUDAVEL, saudavel: false, status: "" }),
  };

  const res = await processarSaude(new Request("http://localhost/functions/v1/saude", { method: "GET" }), { sqlProbe: probe });

  assertEquals(res.status, 503);
  assertEquals((await res.json()).status, "atrasado");
});

Deno.test("saude: jobs doentes com status do banco devolvem esse status", async () => {
  const probe: SqlProbe = {
    ping: () => Promise.resolve(true),
    consultarJobs: () => Promise.resolve({ ...CRON_SAUDAVEL, saudavel: false, status: "parado" }),
  };

  const res = await processarSaude(new Request("http://localhost/functions/v1/saude", { method: "GET" }), { sqlProbe: probe });

  assertEquals(res.status, 503);
  assertEquals((await res.json()).status, "parado");
});
