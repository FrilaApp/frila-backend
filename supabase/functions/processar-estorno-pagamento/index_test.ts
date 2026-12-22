import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type Conclusao,
  handler,
  type PedidoEstorno,
  type SqlClient,
} from "./index.ts";

const SEGREDO = "segredo-agendador-teste-08b";
const env = (extra: Record<string, string> = {}) => (nome: string) =>
  ({
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_AMBIENTE: "sandbox",
    ASAAS_CHAVE_EMISSORA: "$aact_hmlg_chave_falsa_emissora_01",
    ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_chave_falsa_principal_01",
    ...extra,
  } as Record<string, string>)[nome];

const pedido = (o: Partial<PedidoEstorno> = {}): PedidoEstorno => ({
  pedido_id: "97000000-0000-4000-8000-000000000001",
  acao: "enviar",
  provedor_cobranca_id: "pay_000001",
  carteira_destino_id: "wal_prof_0001",
  valor_centavos: 14300,
  repasse_centavos: 13000,
  estornos_conhecidos: 0,
  concluidos_mesmo_valor: 0,
  cancelados_mesmo_valor: 0,
  ...o,
});

const estorno = (status: string, value = 143) => ({ status, value });
const cobranca = (refunds: unknown[] = []) => ({
  id: "pay_000001",
  externalReference: "ref_1",
  customer: "cus_1",
  dueDate: "2026-12-25",
  status: "RECEIVED",
  value: 143,
  split: [{
    id: "spl_1",
    walletId: "wal_prof_0001",
    status: "DONE",
    fixedValue: 130,
  }],
  refunds,
});

type Resposta = [number, unknown] | "rede";
function cenario(
  pedidos: PedidoEstorno[],
  responder: (metodo: string, n: number) => Resposta,
) {
  const fila = [...pedidos];
  const conclusoes: Conclusao[] = [];
  const chamadas: { metodo: string; corpo: string | null }[] = [];
  const sql: SqlClient = {
    reivindicar: () => Promise.resolve(fila.shift() ?? null),
    concluir: (_, c) => {
      conclusoes.push(c);
      return Promise.resolve();
    },
  };
  const falso = ((_: string, init: RequestInit) => {
    const metodo = init.method!;
    chamadas.push({ metodo, corpo: (init.body as string) ?? null });
    const r = responder(
      metodo,
      chamadas.filter((c) => c.metodo === metodo).length,
    );
    if (r === "rede") return Promise.reject(new TypeError("sem rede"));
    return Promise.resolve(
      new Response(JSON.stringify(r[1]), { status: r[0] }),
    );
  }) as typeof fetch;
  const rodar = async (lerEnv = env()) => {
    const req = new Request("http://localhost/x", {
      method: "POST",
      headers: { "x-agendador-secret": SEGREDO },
    });
    const res = await handler(req, { lerEnv, sqlClient: sql, fetch: falso });
    return { status: res.status, corpo: await res.json() };
  };
  return {
    rodar,
    conclusoes,
    chamadas,
    posts: () => chamadas.filter((c) => c.metodo === "POST"),
    fila,
  };
}

Deno.test("desligado: nada é reivindicado nem chamado", async () => {
  const c = cenario([pedido()], () => [200, cobranca()]);
  const r = await c.rodar(env({ ASAAS_LIGADO: "nao" }));
  assertEquals(r.corpo, { ok: true, desligado: true, processados: 0 });
  assertEquals([c.chamadas.length, c.fila.length], [0, 1]);
});

Deno.test("sem segredo do agendador: 401 e nada acontece", async () => {
  const c = cenario([pedido()], () => [200, cobranca()]);
  const res = await handler(
    new Request("http://localhost/x", { method: "POST" }),
    {
      lerEnv: env(),
      fetch: () => Promise.reject(new Error("não devia chamar")),
    },
  );
  assertEquals(res.status, 401);
  assertEquals(c.fila.length, 1);
});

Deno.test("estorno total: um POST com o valor e o split; aceito aguardando autorização não conclui", async () => {
  const aguardando = cobranca([
    estorno("AWAITING_CRITICAL_ACTION_AUTHORIZATION"),
  ]);
  const c = cenario(
    [pedido()],
    (m) => [200, m === "POST" ? aguardando : cobranca()],
  );
  await c.rodar();
  assertEquals(c.posts().map((p) => p.corpo), [
    '{"value":143,"splitRefunds":[{"id":"spl_1","value":130}]}',
  ]);
  assertEquals(c.conclusoes.map((x) => x.resultado), [
    "aguardando_autorizacao",
  ]);
});

Deno.test("consultar nunca envia e só DONE conclui", async () => {
  const casos: [string, string][] = [
    ["DONE", "concluido"],
    ["CANCELLED", "cancelado"],
    ["PENDING", "em_processamento"],
    ["AWAITING_CUSTOMER_EXTERNAL_AUTHORIZATION", "aguardando_autorizacao"],
    ["ESTADO_NOVO", "estado_desconhecido"],
  ];
  for (const [status, esperado] of casos) {
    const c = cenario(
      [pedido({ acao: "consultar" })],
      () => [200, cobranca([estorno(status)])],
    );
    await c.rodar();
    assertEquals(c.conclusoes.map((x) => x.resultado), [esperado], status);
    assertEquals(c.posts().length, 0);
  }
});

Deno.test("parcial repetido: distingue o novo do já conhecido", async () => {
  const p = pedido({
    acao: "consultar",
    valor_centavos: 5000,
    estornos_conhecidos: 1,
    concluidos_mesmo_valor: 1,
  });
  const rodar = async (refunds: unknown[]) => {
    const c = cenario([p], () => [200, cobranca(refunds)]);
    await c.rodar();
    return c.conclusoes[0].resultado;
  };
  assertEquals(await rodar([estorno("DONE", 50)]), "ausente");
  assertEquals(
    await rodar([estorno("DONE", 50), estorno("PENDING", 50)]),
    "em_processamento",
  );
  assertEquals(
    await rodar([estorno("DONE", 50), estorno("DONE", 50)]),
    "concluido",
  );
  assertEquals(
    await rodar([estorno("DONE", 50), estorno("DONE", 40)]),
    "revisao_manual",
  );
  assertEquals(
    await rodar([
      estorno("DONE", 50),
      estorno("DONE", 50),
      estorno("DONE", 50),
    ]),
    "revisao_manual",
  );
});

Deno.test("resposta incerta do POST vira incerto, sem segundo POST", async () => {
  for (const r of [[500, {}], "rede", [200, { lixo: true }]] as Resposta[]) {
    const c = cenario([pedido()], (m) => m === "POST" ? r : [200, cobranca()]);
    await c.rodar();
    assertEquals(c.conclusoes.map((x) => x.resultado), ["incerto"]);
    assertEquals(c.posts().length, 1);
  }
});

Deno.test("consulta que falha antes do envio não envia", async () => {
  const c = cenario([pedido()], () => [503, {}]);
  await c.rodar();
  assertEquals(c.conclusoes.map((x) => x.resultado), ["nao_enviado"]);
  assertEquals(c.posts().length, 0);
});

Deno.test("estorno feito por fora ou split que não bate: não envia", async () => {
  for (
    const corpo of [cobranca([estorno("DONE", 10)]), {
      ...cobranca(),
      split: [],
    }]
  ) {
    const c = cenario([pedido()], () => [200, corpo]);
    await c.rodar();
    assertEquals(c.conclusoes.map((x) => x.resultado), ["revisao_manual"]);
    assertEquals(c.posts().length, 0);
  }
});

Deno.test("recusa: saldo espera; outra só vale com prova de que nada foi criado", async () => {
  const semSaldo = {
    errors: [{ code: "invalid_action", description: "Saldo insuficiente." }],
  };
  const a = cenario(
    [pedido()],
    (m) => m === "POST" ? [400, semSaldo] : [200, cobranca()],
  );
  await a.rodar();
  assertEquals(a.conclusoes.map((x) => x.resultado), ["saldo_insuficiente"]);

  const outra = {
    errors: [{ code: "invalid_value", description: "Valor inválido." }],
  };
  const b = cenario(
    [pedido()],
    (m) => m === "POST" ? [400, outra] : [200, cobranca()],
  );
  await b.rodar();
  assertEquals(b.conclusoes.map((x) => x.resultado), ["recusado"]);

  const d = cenario(
    [pedido()],
    (m, n) =>
      m === "POST" ? [400, outra] : n > 2 ? [503, {}] : [200, cobranca()],
  );
  await d.rodar();
  assertEquals(d.conclusoes.map((x) => x.resultado), ["incerto"]);
});

Deno.test("401 ou 403 para a rodada na primeira resposta", async () => {
  for (const http of [401, 403]) {
    const c = cenario([pedido(), pedido()], () => [http, {}]);
    await c.rodar();
    assertEquals(c.conclusoes.map((x) => x.resultado), ["credencial_recusada"]);
    assertEquals([c.chamadas.length, c.fila.length], [1, 1]);
  }
});

Deno.test("três falhas seguidas param a rodada; resposta boa zera a conta", async () => {
  const cinco = () =>
    Array.from({ length: 5 }, () => pedido({ acao: "consultar" }));
  const a = cenario(cinco(), () => [503, {}]);
  await a.rodar();
  assertEquals([a.chamadas.length, a.fila.length], [3, 2]);

  const b = cenario(cinco(), (_, n) => n === 3 ? [200, cobranca()] : [503, {}]);
  await b.rodar();
  assertEquals(b.chamadas.length, 5);
});

Deno.test("recusa em que o estorno aparece na consulta seguinte não vira recusado", async () => {
  const outra = {
    errors: [{ code: "invalid_value", description: "Valor inválido." }],
  };
  const c = cenario(
    [pedido()],
    (m, n) =>
      m === "POST"
        ? [400, outra]
        : [200, n > 2 ? cobranca([estorno("PENDING")]) : cobranca()],
  );
  await c.rodar();
  assertEquals(c.conclusoes.map((x) => x.resultado), ["em_processamento"]);
});
