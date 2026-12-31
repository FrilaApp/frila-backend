// Testes do cliente do Asaas (PR-07). Sem rede e com chave falsa.
//
// O Asaas falso guarda estado, e os testes contam os POST que chegaram nele. Um retorno certo com
// dois POST é cobrança em dobro. As respostas imitam as vistas no sandbox em 21/12/2026.

import { assert, assertEquals, assertFalse, assertRejects, assertThrows } from "jsr:@std/assert@1.0.19";
import {
  centavosParaReais,
  criarClienteAsaas,
  ErroAsaasDesligado,
  ErroEntradaAsaas,
  type Escrita,
  type NovaCobranca,
  type NovoEstorno,
  reaisParaCentavos,
} from "./asaas.ts";

const EMISSORA = "$aact_hmlg_emissora-falsa", PRINCIPAL = "$aact_hmlg_principal-falsa";
const AMBIENTE: Record<string, string> = {
  ASAAS_LIGADO: "sim",
  ASAAS_AMBIENTE: "sandbox",
  ASAAS_CHAVE_EMISSORA: EMISSORA,
  ASAAS_CHAVE_PRINCIPAL: PRINCIPAL,
};
const PEDIDO: NovaCobranca = {
  referencia: "intencao-1",
  clienteId: "cus_1",
  valorCentavos: 14300,
  vencimento: "2026-12-24",
  splits: [{ carteiraId: "w-pf", valorCentavos: 13000 }],
};
const ESTORNO: NovoEstorno = {
  cobrancaId: "pay_1",
  valorCentavos: 14300,
  splits: [{ splitId: "s1", valorCentavos: 13000 }],
  estornosConhecidos: 0,
};

// deno-lint-ignore no-explicit-any
type Json = any;
/** `executa`: o efeito aconteceu no Asaas, mesmo que a resposta não chegue. */
type Falha = { executa: boolean; resposta: () => Response };
const responder = (corpo: Json, status = 200) => new Response(JSON.stringify(corpo), { status });
const erro = (status: number, description = "x", code = "invalid_action") =>
  responder({ errors: [{ code, description }] }, status);
const semRede = () => {
  throw new TypeError("error sending request for url https://api-sandbox.asaas.com/v3/payments");
};
const semTempo = () => {
  throw new DOMException("Signal timed out.", "TimeoutError");
};

function mundo(
  x: {
    post?: Falha;
    get?: (rota: string, n: number) => Response | undefined;
    estadoEstorno?: string;
    ambiente?: Record<string, string | undefined>;
  } = {},
) {
  const w = {
    cobrancas: [] as Json[],
    garantia: null as Json,
    chamadas: [] as { metodo: string; url: string; chave: string; corpo: Json; init: RequestInit }[],
  };
  const buscar = ((u: string, init: RequestInit) => {
    const rota = u.replace("https://api-sandbox.asaas.com/v3/", ""), metodo = init.method!;
    w.chamadas.push({
      metodo,
      url: u,
      chave: new Headers(init.headers).get("access_token")!,
      corpo: init.body ? JSON.parse(String(init.body)) : null,
      init,
    });
    try {
      return Promise.resolve(metodo === "POST" ? post(rota, JSON.parse(String(init.body))) : get(rota));
    } catch (e) {
      return Promise.reject(e);
    }
  }) as typeof fetch;
  function post(rota: string, corpo: Json) {
    if (!x.post || x.post.executa) executar(rota, corpo);
    return x.post ? x.post.resposta() : responder(w.cobrancas.at(-1) ?? {});
  }
  function executar(rota: string, corpo: Json) {
    if (rota === "payments") {
      w.cobrancas.push(
        cobranca({
          id: `pay_${w.cobrancas.length + 1}`,
          value: corpo.value,
          externalReference: corpo.externalReference,
          customer: corpo.customer,
          billingType: corpo.billingType,
          dueDate: corpo.dueDate,
          originalDueDate: corpo.dueDate,
          split: corpo.split.map((s: Json, i: number) => ({ id: `s${i + 1}`, status: "PENDING", ...s })),
        }),
      );
    } else if (rota.endsWith("/refund")) {
      const c = w.cobrancas.find((c) => rota.includes(c.id));
      c.refunds = [...c.refunds ?? [], {
        status: x.estadoEstorno ?? "AWAITING_CRITICAL_ACTION_AUTHORIZATION",
        value: corpo.value,
        refundedSplits: (corpo.splitRefunds ?? []).map((s: Json) => ({ ...s, done: true })),
      }];
    } else if (rota.endsWith("/finish")) {
      w.garantia = { ...w.garantia, status: "DONE", finishReason: "REQUESTED_BY_CUSTOMER", finishDate: "2026-12-21" };
    }
  }
  function get(rota: string) {
    const falso = x.get?.(rota, w.chamadas.filter((c) => c.metodo === "GET").length);
    if (falso) return falso;
    if (rota.startsWith("payments?")) {
      const ref = new URLSearchParams(rota.split("?")[1]).get("externalReference");
      return responder({ data: w.cobrancas.filter((c) => c.externalReference === ref) });
    }
    if (rota.endsWith("/escrow")) return w.garantia ? responder(w.garantia) : new Response("", { status: 404 });
    const c = w.cobrancas.find((c) => rota === `payments/${c.id}`);
    return c ? responder(c) : erro(404);
  }
  const cliente = criarClienteAsaas((n) => ({ ...AMBIENTE, ...x.ambiente })[n], { fetch: buscar });
  return { w, cliente, buscar, posts: () => w.chamadas.filter((c) => c.metodo === "POST") };
}
const cobranca = (x: Json = {}): Json => ({
  id: "pay_1",
  externalReference: "intencao-1",
  customer: "cus_1",
  billingType: "PIX",
  dueDate: "2026-12-24",
  originalDueDate: "2026-12-24",
  invoiceNumber: "26382160",
  status: "RECEIVED",
  deleted: false,
  value: 143,
  netValue: 142.01,
  split: [{ id: "s1", walletId: "w-pf", fixedValue: 130, status: "DONE" }],
  refunds: null,
  ...x,
});
const comCobranca = (x: Parameters<typeof mundo>[0] = {}, c: Json = {}) => {
  const m = mundo(x);
  m.w.cobrancas.push(cobranca(c));
  return m;
};
const valor = <T>(r: Escrita<T>): T => {
  assert(r.tipo === "aceito", `esperava aceito, veio ${JSON.stringify(r)}`);
  return r.valor;
};

// --- Desligado -------------------------------------------------------------------------

Deno.test("asaas: configuração ausente ou incoerente falha antes da rede e não mostra a chave", () => {
  const casos: Record<string, string | undefined>[] = [
    { ASAAS_LIGADO: undefined },
    { ASAAS_LIGADO: "true" },
    { ASAAS_AMBIENTE: undefined },
    { ASAAS_AMBIENTE: "prod" },
    { ASAAS_CHAVE_EMISSORA: undefined },
    { ASAAS_CHAVE_PRINCIPAL: "" },
    { ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_" },
    { ASAAS_CHAVE_EMISSORA: "$aact_prod_segredo" },
    { ASAAS_AMBIENTE: "producao" },
    { ASAAS_CHAVE_EMISSORA: "$aact_hmlg_a\nb" },
  ];
  for (const ambiente of casos) {
    const e = assertThrows(() => mundo({ ambiente }), ErroAsaasDesligado);
    assertFalse(/aact|segredo|falsa/.test(e.message), e.message);
  }
  assertThrows(() => criarClienteAsaas(() => undefined), ErroAsaasDesligado);
});

Deno.test("asaas: cada ambiente só fala com o próprio host", async () => {
  const urls: string[] = [];
  const buscar = ((u: string) => {
    urls.push(new URL(u).origin);
    return Promise.resolve(responder(cobranca()));
  }) as unknown as typeof fetch;
  const producao: Record<string, string> = {
    ASAAS_LIGADO: "sim",
    ASAAS_AMBIENTE: "producao",
    ASAAS_CHAVE_EMISSORA: "$aact_prod_a",
    ASAAS_CHAVE_PRINCIPAL: "$aact_prod_b",
  };
  await criarClienteAsaas((n) => AMBIENTE[n], { fetch: buscar }).consultarCobranca("pay_1");
  await criarClienteAsaas((n) => producao[n], { fetch: buscar }).consultarCobranca("pay_1");
  assertEquals(urls, ["https://api-sandbox.asaas.com", "https://api.asaas.com"]);
});

// --- Dinheiro e entrada ----------------------------------------------------------------

Deno.test("asaas: centavos inteiros, sem arredondar o que não é centavo", () => {
  for (const c of [1, 7, 29, 99, 1201, 14201, 14300, 113_005, 999_999_999]) {
    assertEquals(reaisParaCentavos(JSON.parse(JSON.stringify(centavosParaReais(c)))), c);
  }
  assertEquals([reaisParaCentavos(-130), reaisParaCentavos(-0), reaisParaCentavos(0)], [-13000, 0, 0]);
  for (const v of ["143", null, NaN, Infinity, 1.005]) assertEquals(reaisParaCentavos(v), null);
  for (const v of [0, -1, 1.5, NaN, 2 ** 53]) assertThrows(() => centavosParaReais(v), ErroEntradaAsaas);
});

Deno.test("asaas: entrada inválida não chega à rede", async () => {
  const m = comCobranca();
  const ruins: (() => unknown)[] = [
    () => m.cliente.consultarCobranca("pay_1/refund"),
    () => m.cliente.consultarCobranca(".."),
    () => m.cliente.encerrarGarantia("a?b"),
    () => m.cliente.criarCobrancaPix({ ...PEDIDO, referencia: "a&b" }),
    () => m.cliente.criarCobrancaPix({ ...PEDIDO, valorCentavos: 143.5 }),
    () => m.cliente.criarCobrancaPix({ ...PEDIDO, vencimento: "2026-02-30" }),
    () => m.cliente.criarCobrancaPix({ ...PEDIDO, splits: [{ carteiraId: "w", valorCentavos: 14301 }] }),
    () => m.cliente.solicitarEstorno({ ...ESTORNO, valorCentavos: 12999 }),
    () => m.cliente.solicitarEstorno({ ...ESTORNO, estornosConhecidos: -1 }),
    () =>
      m.cliente.solicitarEstorno({ ...ESTORNO, splits: [...ESTORNO.splits, { splitId: "s1", valorCentavos: 100 }] }),
  ];
  for (const f of ruins) {
    let e: unknown;
    try {
      await f();
    } catch (x) {
      e = x;
    }
    assert(e instanceof ErroEntradaAsaas, String(f));
  }
  assertEquals(m.w.chamadas.length, 0);
});

// --- Um POST por intenção --------------------------------------------------------------

Deno.test("asaas: cria com reais na borda, chave da emissora e sem seguir redirecionamento", async () => {
  const m = mundo();
  const c = valor(await m.cliente.criarCobrancaPix(PEDIDO));
  assertEquals([c.id, c.billingType, c.valorCentavos, c.liquidoCentavos, c.fatura], [
    "pay_1",
    "PIX",
    14300,
    14201,
    "26382160",
  ]);
  const [p, ...outros] = m.posts();
  assertEquals(outros.length, 0);
  assertEquals(p.corpo, {
    customer: "cus_1",
    billingType: "PIX",
    value: 143,
    dueDate: "2026-12-24",
    externalReference: "intencao-1",
    split: [{ walletId: "w-pf", fixedValue: 130 }],
  });
  assertEquals([p.chave, p.init.redirect, p.init.signal instanceof AbortSignal], [EMISSORA, "manual", true]);
});

const INCERTAS: [string, () => Response][] = [
  ["queda de rede", semRede],
  ["tempo esgotado", semTempo],
  ["408", () => erro(408)],
  ["409", () => erro(409)],
  ["429", () => erro(429)],
  ["500", () => erro(500)],
  ["302", () => new Response(null, { status: 302, headers: { location: "https://outro.exemplo/" } })],
  ["200 ilegível", () => new Response("<html>")],
  ["200 sem id", () => responder({})],
];
for (const [nome, resposta] of INCERTAS) {
  Deno.test(`asaas: ${nome} no POST consulta e nunca repete`, async () => {
    // Chegou ao Asaas: a consulta acha a cobrança.
    const chegou = mundo({ post: { executa: true, resposta } });
    assertEquals(valor(await chegou.cliente.criarCobrancaPix(PEDIDO)).id, "pay_1");
    assertEquals(chegou.posts().length, 1);
    // Não aparece: fica incerto, e insistir só consulta de novo.
    const sumiu = mundo({ post: { executa: false, resposta } });
    assertEquals((await sumiu.cliente.criarCobrancaPix(PEDIDO)).tipo, "incerto");
    assertEquals((await sumiu.cliente.criarCobrancaPix(PEDIDO)).tipo, "incerto");
    assertEquals(sumiu.posts().length, 1);
    // Apareceu depois: a mesma intenção passa a aceita, ainda com um POST.
    sumiu.w.cobrancas.push(cobranca());
    assertEquals(valor(await sumiu.cliente.criarCobrancaPix(PEDIDO)).id, "pay_1");
    assertEquals(sumiu.posts().length, 1);
  });
}

Deno.test("asaas: recusa definitiva é outro tipo, sem o texto do Asaas", async () => {
  for (
    const [http, texto, motivo] of [
      [400, "Não é possível efetuar o estorno pois não há saldo suficiente.", "saldo_insuficiente"],
      [400, "Saldo insuficiente.", "saldo_insuficiente"],
      [400, "CPF 123.456.789-09 de Fulano inválido", "outro"],
      [401, "x", "sem_permissao"],
      [403, "x", "sem_permissao"],
      [404, "x", "nao_encontrado"],
    ] as const
  ) {
    const m = mundo({ post: { executa: false, resposta: () => erro(http, texto) } });
    const r = await m.cliente.criarCobrancaPix(PEDIDO);
    assertEquals(r, { tipo: "recusado", http, motivo, codigos: ["invalid_action"] });
    await m.cliente.criarCobrancaPix(PEDIDO);
    assertEquals(m.posts().length, 1);
  }
});

Deno.test("asaas: chamadas simultâneas da mesma intenção fazem um POST", async () => {
  const m = mundo();
  const r = await Promise.all([1, 2, 3].map(() => m.cliente.criarCobrancaPix(PEDIDO)));
  assertEquals(r.map((x) => valor(x).id), ["pay_1", "pay_1", "pay_1"]);
  assertEquals(m.posts().length, 1);
});

Deno.test("asaas: cobrança que já existe não é criada de novo; diferente ou em dobro pede conferência", async () => {
  const existe = comCobranca();
  assertEquals(valor(await existe.cliente.criarCobrancaPix(PEDIDO)).id, "pay_1");
  for (
    const c of [{ value: 144 }, { deleted: true }, { split: [] }, {
      split: [{ id: "s1", walletId: "w-outra", fixedValue: 130, status: "DONE" }],
    }]
  ) {
    const m = comCobranca({}, c);
    assertEquals(await m.cliente.criarCobrancaPix(PEDIDO), { tipo: "conferencia", motivo: "divergente" });
    assertEquals(m.posts().length, 0);
  }
  const dobro = comCobranca();
  dobro.w.cobrancas.push(cobranca({ id: "pay_2" }));
  assertEquals(await dobro.cliente.criarCobrancaPix(PEDIDO), { tipo: "conferencia", motivo: "duplicada" });
  assertEquals([existe.posts().length, dobro.posts().length], [0, 0]);
});

Deno.test("asaas: cobrança já existente é comparada também por cliente e vencimento original", async () => {
  const divergente = { tipo: "conferencia", motivo: "divergente" } as const;
  const falhou = { tipo: "nao_enviado", motivo: "consulta_falhou" } as const;
  const casos: [string, Json, Escrita<unknown> | "aceito"][] = [
    ["outro cliente", { customer: "cus_2" }, divergente],
    ["outra modalidade", { billingType: "BOLETO" }, divergente],
    ["outro vencimento", { dueDate: "2026-12-25", originalDueDate: "2026-12-25" }, divergente],
    ["prorrogada depois de criada", { dueDate: "2026-12-30" }, "aceito"],
    ["prorrogada até o vencimento pedido", { originalDueDate: "2026-12-20" }, divergente],
    ["sem o original, vale o atual", { originalDueDate: null }, "aceito"],
    ["sem o original, atual diferente", { originalDueDate: undefined, dueDate: "2026-12-25" }, divergente],
    ["sem cliente", { customer: undefined }, falhou],
    ["cliente nulo", { customer: null }, falhou],
    ["sem modalidade", { billingType: undefined }, falhou],
    ["modalidade nula", { billingType: null }, falhou],
    ["sem vencimento", { dueDate: undefined, originalDueDate: undefined }, falhou],
    ["sem o atual, só o original", { dueDate: null }, falhou],
  ];
  for (const [nome, c, esperado] of casos) {
    // Já existia antes do pedido.
    const antes = comCobranca({}, c);
    const r = await antes.cliente.criarCobrancaPix(PEDIDO);
    if (esperado === "aceito") assertEquals(r.tipo, "aceito", nome);
    else assertEquals(r, esperado, nome);
    assertEquals(antes.posts().length, 0, nome);
    // Só aparece na consulta depois de um POST incerto: campo ausente não confirma nada.
    const depois = mundo({ post: { executa: false, resposta: semTempo } });
    assertEquals((await depois.cliente.criarCobrancaPix(PEDIDO)).tipo, "incerto", nome);
    depois.w.cobrancas.push(cobranca(c));
    const tipo = esperado === "aceito" ? "aceito" : esperado === falhou ? "incerto" : "conferencia";
    assertEquals((await depois.cliente.criarCobrancaPix(PEDIDO)).tipo, tipo, nome);
    assertEquals(depois.posts().length, 1, nome);
  }
});

Deno.test("asaas: retorno do POST com modalidade diferente de PIX pede conferência e não repete", async () => {
  const m = mundo({
    post: { executa: true, resposta: () => responder(cobranca({ billingType: "CREDIT_CARD" })) },
  });
  assertEquals(await m.cliente.criarCobrancaPix(PEDIDO), { tipo: "conferencia", motivo: "divergente" });
  assertEquals(await m.cliente.criarCobrancaPix(PEDIDO), { tipo: "conferencia", motivo: "divergente" });
  assertEquals(m.posts().length, 1);

  const lida = await comCobranca({}, { billingType: "BOLETO" }).cliente.consultarCobranca("pay_1");
  assert(lida.tipo === "ok");
  assertEquals(lida.valor.billingType, "BOLETO");
});

Deno.test("asaas: sem consulta prévia confiável nada é enviado, e a intenção segue livre", async () => {
  const falhas = [
    () => erro(500),
    () => new Response("<html>"),
    () => responder({}),
    () => responder({ data: [cobranca({ externalReference: "de-outra-pessoa" })] }),
    () => responder({ hasMore: true, data: [] }),
  ];
  for (const falha of falhas) {
    const m = mundo({ get: (_r, n) => n === 1 ? falha() : undefined });
    assertEquals(await m.cliente.criarCobrancaPix(PEDIDO), { tipo: "nao_enviado", motivo: "consulta_falhou" });
    assertEquals(m.posts().length, 0);
    valor(await m.cliente.criarCobrancaPix(PEDIDO));
    assertEquals(m.posts().length, 1);
  }
});

Deno.test("asaas: 401/403 na consulta pré-POST propaga recusa sem_permissao e não envia POST", async () => {
  for (const status of [401, 403]) {
    const m = mundo({ get: () => erro(status) });
    assertEquals(await m.cliente.criarCobrancaPix(PEDIDO), {
      tipo: "recusado",
      http: status,
      motivo: "sem_permissao",
      codigos: ["invalid_action"],
    });
    assertEquals(m.posts().length, 0);
  }
});

// --- Estorno ---------------------------------------------------------------------------

Deno.test("asaas: estorno aceito não é concluído; cada estado do Asaas é distinto", async () => {
  for (
    const [bruto, estado] of [
      ["AWAITING_CRITICAL_ACTION_AUTHORIZATION", "aguardando_autorizacao"],
      ["AWAITING_CUSTOMER_EXTERNAL_AUTHORIZATION", "aguardando_cliente"],
      ["PENDING", "em_processamento"],
      ["DONE", "concluido"],
      ["CANCELLED", "cancelado"],
      ["ESTADO_NOVO", "desconhecido"],
      ["toString", "desconhecido"],
    ]
  ) {
    const m = comCobranca({ estadoEstorno: bruto });
    const c = valor(await m.cliente.solicitarEstorno(ESTORNO));
    assertEquals(
      c.estornos,
      [{
        estado,
        valorCentavos: 14300,
        splits: [{ splitId: "s1", valorCentavos: 13000, concluido: true }],
      }] as typeof c.estornos,
    );
  }
});

Deno.test("asaas: split listado no estorno só voltou com done verdadeiro", async () => {
  for (const done of [false, null, undefined, "true"]) {
    const refunds = [{ status: "PENDING", value: 143, refundedSplits: [{ id: "s1", value: 130, done }] }];
    const r = await comCobranca({}, { refunds }).cliente.consultarCobranca("pay_1");
    assert(r.tipo === "ok");
    assertEquals(r.valor.estornos[0].splits[0].concluido, false);
  }
});

Deno.test("asaas: estorno leva o id do split, não a carteira, e a chave da emissora", async () => {
  const m = comCobranca();
  await m.cliente.solicitarEstorno(ESTORNO);
  const [p] = m.posts();
  assertEquals([p.url, p.chave], ["https://api-sandbox.asaas.com/v3/payments/pay_1/refund", EMISSORA]);
  assertEquals(p.corpo, { value: 143, splitRefunds: [{ id: "s1", value: 130 }] });
});

Deno.test("asaas: estorno incerto é procurado na cobrança e nunca repetido", async () => {
  for (const [, resposta] of INCERTAS) {
    const chegou = comCobranca({ post: { executa: true, resposta } });
    assertEquals(valor(await chegou.cliente.solicitarEstorno(ESTORNO)).estornos.length, 1);
    const sumiu = comCobranca({ post: { executa: false, resposta } });
    assertEquals((await sumiu.cliente.solicitarEstorno(ESTORNO)).tipo, "incerto");
    assertEquals((await sumiu.cliente.solicitarEstorno(ESTORNO)).tipo, "incerto");
    assertEquals([chegou.posts().length, sumiu.posts().length], [1, 1]);
  }
});

Deno.test("asaas: estorno que quem chama não conhecia, até cancelado, impede o envio", async () => {
  const anterior = { status: "CANCELLED", value: 143, refundedSplits: [] };
  const m = comCobranca({}, { refunds: [anterior] });
  assertEquals(await m.cliente.solicitarEstorno(ESTORNO), { tipo: "conferencia", motivo: "estornos_mudaram" });
  assertEquals(m.posts().length, 0);
  // Declarado por quem chama, um novo pedido é outra intenção.
  assertEquals(
    valor(await m.cliente.solicitarEstorno({ ...ESTORNO, estornosConhecidos: 1 })).estornos.map((e) => e.estado),
    ["cancelado", "aguardando_autorizacao"],
  );
  assertEquals(m.posts().length, 1);
});

Deno.test("asaas: estorno de outro valor surgido no meio não é tomado pelo nosso", async () => {
  const m = comCobranca({
    post: { executa: false, resposta: semTempo },
    get: (_r, n) =>
      n === 2 ? responder(cobranca({ refunds: [{ status: "DONE", value: 10, refundedSplits: [] }] })) : undefined,
  });
  assertEquals(await m.cliente.solicitarEstorno(ESTORNO), { tipo: "conferencia", motivo: "estornos_mudaram" });
});

Deno.test("asaas: estorno com mesmo total mas splits divergentes ou ausentes pede conferência e bloqueia novo POST", async () => {
  const casos: [string, Json][] = [
    ["splitId diferente", [{ id: "s2", value: 130, done: true }]],
    ["valor do split diferente", [{ id: "s1", value: 120, done: true }]],
    ["splits vazios", []],
    ["splits ausentes", null],
  ];
  for (const [nome, refundedSplits] of casos) {
    const m = comCobranca({
      post: { executa: false, resposta: semTempo },
      get: (_r, n) =>
        n === 2 ? responder(cobranca({ refunds: [{ status: "PENDING", value: 143, refundedSplits }] })) : undefined,
    });
    assertEquals(await m.cliente.solicitarEstorno(ESTORNO), { tipo: "conferencia", motivo: "estornos_mudaram" }, nome);
    assertEquals(await m.cliente.solicitarEstorno(ESTORNO), { tipo: "conferencia", motivo: "estornos_mudaram" }, nome);
    assertEquals(m.posts().length, 1, nome);
  }
});

Deno.test("asaas: estorno anterior que muda splits não valida novo estorno sem rateio ou divergente", async () => {
  const anteriorAntes = { status: "CANCELLED", value: 143, refundedSplits: [] };
  const anteriorMutado = {
    status: "CANCELLED",
    value: 143,
    refundedSplits: [{ id: "s1", value: 130, done: true }],
  };
  const casos: [string, Json][] = [
    ["novo sem rateio", { status: "PENDING", value: 143, refundedSplits: [] }],
    ["novo com s2/R$130", { status: "PENDING", value: 143, refundedSplits: [{ id: "s2", value: 130, done: true }] }],
  ];
  for (const [nome, novo] of casos) {
    const pedido = { ...ESTORNO, estornosConhecidos: 1 };
    const m = comCobranca({
      post: { executa: false, resposta: semTempo },
      get: (_r, n) => n === 2 ? responder(cobranca({ refunds: [anteriorMutado, novo] })) : undefined,
    }, { refunds: [anteriorAntes] });
    assertEquals(await m.cliente.solicitarEstorno(pedido), { tipo: "conferencia", motivo: "estornos_mudaram" }, nome);
    assertEquals(await m.cliente.solicitarEstorno(pedido), { tipo: "conferencia", motivo: "estornos_mudaram" }, nome);
    assertEquals(m.posts().length, 1, nome);
  }
});

// --- Garantia --------------------------------------------------------------------------

const ATIVA = { id: "g1", status: "ACTIVE", expirationDate: "2026-12-22", finishDate: null, finishReason: null };

Deno.test("asaas: garantia se consulta com a emissora e se encerra com a principal", async () => {
  const m = comCobranca();
  m.w.garantia = ATIVA;
  assertEquals(valor(await m.cliente.encerrarGarantia("pay_1")), {
    id: "g1",
    estado: "DONE",
    venceEm: "2026-12-22",
    encerradaEm: "2026-12-21",
    motivo: "REQUESTED_BY_CUSTOMER",
  });
  assertEquals(m.w.chamadas.map((c) => [c.metodo, c.url.split("/v3/")[1], c.chave]), [
    ["GET", "payments/pay_1/escrow", EMISSORA],
    ["POST", "escrow/g1/finish", PRINCIPAL],
    ["GET", "payments/pay_1/escrow", EMISSORA],
  ]);
});

Deno.test("asaas: garantia encerrada ou ausente não recebe POST; 200 sem DONE fica incerto", async () => {
  const pronta = comCobranca(),
    sem = comCobranca(),
    estranha = comCobranca(),
    teimosa = comCobranca({ post: { executa: false, resposta: () => responder(cobranca()) } });
  pronta.w.garantia = { ...ATIVA, status: "DONE", finishReason: "EXPIRED" };
  estranha.w.garantia = { ...ATIVA, status: "NOVO" };
  teimosa.w.garantia = ATIVA;
  assertEquals(valor(await pronta.cliente.encerrarGarantia("pay_1")).motivo, "EXPIRED");
  assertEquals(await sem.cliente.encerrarGarantia("pay_1"), { tipo: "nao_enviado", motivo: "sem_garantia" });
  assertEquals(await estranha.cliente.encerrarGarantia("pay_1"), { tipo: "nao_enviado", motivo: "consulta_falhou" });
  assertEquals((await teimosa.cliente.encerrarGarantia("pay_1")).tipo, "incerto");
  assertEquals([pronta, sem, estranha, teimosa].map((m) => m.posts().length), [0, 0, 0, 1]);
});

// --- Depois do envio, a intenção não se solta -------------------------------------------

/** Resposta cuja leitura estoura com um erro que o cliente não prevê. */
const bomba = () => {
  const r = responder({});
  r.text = () => {
    const original = JSON.parse;
    JSON.parse = () => {
      JSON.parse = original;
      return new Proxy({}, {
        get() {
          throw new Error("defeito inesperado");
        },
      });
    };
    return Promise.resolve("{}");
  };
  return r;
};

Deno.test("asaas: erro inesperado depois do envio fica incerto, e a segunda chamada não envia outro POST", async () => {
  const pedidos: [string, (m: ReturnType<typeof mundo>) => Promise<Escrita<unknown>>][] = [
    ["cobrança", (m) => m.cliente.criarCobrancaPix({ ...PEDIDO, referencia: "outra" })],
    ["estorno", (m) => m.cliente.solicitarEstorno(ESTORNO)],
    ["garantia", (m) => m.cliente.encerrarGarantia("pay_1")],
  ];
  for (const [nome, pedir] of pedidos) {
    // Estoura na resposta do POST e em toda consulta depois dele, inclusive na reconsulta.
    const m = comCobranca({
      post: { executa: false, resposta: bomba },
      get: () => m.posts().length ? bomba() : undefined,
    });
    m.w.garantia = ATIVA;
    assertEquals((await pedir(m)).tipo, "incerto", nome);
    assertEquals((await pedir(m)).tipo, "incerto", nome);
    assertEquals(m.posts().length, 1, nome);
  }
});

Deno.test("asaas: erro inesperado antes do envio libera a intenção", async () => {
  const m = mundo({ get: (_r, n) => n === 1 ? bomba() : undefined });
  await assertRejects(() => m.cliente.criarCobrancaPix(PEDIDO), Error, "defeito inesperado");
  assertEquals(m.posts().length, 0);
  valor(await m.cliente.criarCobrancaPix(PEDIDO));
  assertEquals(m.posts().length, 1);
});

Deno.test("asaas: a reconsulta compara com o que a primeira chamada viu", async () => {
  // Garantia: o efeito aparece só depois da segunda chamada.
  const g = comCobranca({ post: { executa: false, resposta: semTempo } });
  g.w.garantia = ATIVA;
  assertEquals((await g.cliente.encerrarGarantia("pay_1")).tipo, "incerto");
  g.w.garantia = { ...ATIVA, status: "DONE" };
  assertEquals(valor(await g.cliente.encerrarGarantia("pay_1")).estado, "DONE");
  // Estorno: já havia um cancelado, do mesmo valor.
  const cancelado = { status: "CANCELLED", value: 143, refundedSplits: [] };
  const e = comCobranca({ post: { executa: false, resposta: semTempo } }, { refunds: [cancelado] });
  const pedido = { ...ESTORNO, estornosConhecidos: 1 };
  assertEquals((await e.cliente.solicitarEstorno(pedido)).tipo, "incerto");
  e.w.cobrancas[0].refunds = [
    cancelado,
    { status: "PENDING", value: 143, refundedSplits: [{ id: "s1", value: 130, done: false }] },
  ];
  assertEquals(valor(await e.cliente.solicitarEstorno(pedido)).estornos.length, 2);
  assertEquals([g.posts().length, e.posts().length], [1, 1]);
});

Deno.test("asaas: mesma intenção com dados diferentes pede conferência, sem enviar nem mudar a primeira", async () => {
  const splits = [{ carteiraId: "w-pf", valorCentavos: 13000 }, { carteiraId: "w-2", valorCentavos: 100 }];
  const cobrancaBase = { ...PEDIDO, referencia: "outra", splits };
  const estornoBase = { ...ESTORNO, splits: [...ESTORNO.splits, { splitId: "s2", valorCentavos: 100 }] };
  type Mundo = ReturnType<typeof mundo>;
  const casos: [string, (m: Mundo, n: number) => Promise<Escrita<unknown>>, number][] = [
    ["cobrança", (m, n) =>
      m.cliente.criarCobrancaPix(
        [
          cobrancaBase,
          { ...cobrancaBase, splits: splits.toReversed() },
          { ...cobrancaBase, valorCentavos: 15000 },
          { ...cobrancaBase, vencimento: "2026-12-25" },
          { ...cobrancaBase, clienteId: "cus_2" },
          { ...cobrancaBase, splits: splits.slice(0, 1) },
          { ...cobrancaBase, splits: [{ carteiraId: "w-3", valorCentavos: 13000 }, splits[1]] },
          { ...cobrancaBase, splits: [{ carteiraId: "w-pf", valorCentavos: 12999 }, splits[1]] },
        ][n],
      ), 8],
    ["estorno", (m, n) =>
      m.cliente.solicitarEstorno(
        [
          estornoBase,
          { ...estornoBase, splits: estornoBase.splits.toReversed() },
          { ...estornoBase, valorCentavos: 13100 },
          { ...estornoBase, splits: [] },
          { ...estornoBase, splits: [{ splitId: "s1", valorCentavos: 12999 }, estornoBase.splits[1]] },
        ][n],
      ), 5],
  ];
  const divergente = { tipo: "conferencia", motivo: "divergente" } as const;
  const posts: [Parameters<typeof mundo>[0], Escrita<unknown>["tipo"]][] = [
    [{}, "aceito"],
    [{ post: { executa: false, resposta: () => erro(400) } }, "recusado"],
    [{ post: { executa: false, resposta: semTempo } }, "incerto"],
  ];
  for (const [nome, pedir, total] of casos) {
    for (const [x, tipo] of posts) {
      const m = comCobranca(x);
      // A primeira ainda está em andamento quando as outras chegam.
      const r = await Promise.all(Array.from({ length: total }, (_, n) => pedir(m, n)));
      assertEquals(r.map((e) => e.tipo), [tipo, tipo, ...Array(total - 2).fill("conferencia")], nome);
      // E depois de terminada, sem consulta nem envio.
      const antes = m.w.chamadas.length;
      for (let n = 2; n < total; n++) assertEquals(await pedir(m, n), divergente, nome);
      assertEquals(m.w.chamadas.length, antes, nome);
      assertEquals(await pedir(m, 0), r[0], nome);
      assertEquals(m.posts().length, 1, nome);
    }
  }
});

// --- Leitura ---------------------------------------------------------------------------

const linha = (id: string, x: Json = {}) => ({
  id,
  type: "PAYMENT_CUSTODY_BLOCK",
  value: -130,
  date: "2026-12-21",
  description: "Bloqueio de saldo Conta Escrow da fatura nr. 26382160 Fulano de Tal",
  ...x,
});

Deno.test("asaas: extrato lê todas as páginas e liga o bloqueio pela fatura, sem a descrição", async () => {
  const m = mundo({
    get: (rota) =>
      responder(
        rota.includes("offset=0") ? { hasMore: true, data: [linha("f1"), linha("f2")] } : {
          hasMore: false,
          data: [linha("f2"), linha("f3", { value: 130, description: null, paymentId: "pay_1", splitId: "s1" })],
        },
      ),
  });
  const r = await m.cliente.consultarExtrato("principal", "2026-12-20", "2026-12-21");
  assert(r.tipo === "ok");
  assertEquals(r.valor.map((l) => l.id), ["f1", "f2", "f3"]);
  assertEquals(r.valor[0], {
    id: "f1",
    tipo: "PAYMENT_CUSTODY_BLOCK",
    valorCentavos: -13000,
    data: "2026-12-21",
    cobrancaId: null,
    splitId: null,
    fatura: "26382160",
  });
  assertFalse(JSON.stringify(r).includes("Fulano"));
  assertEquals(m.w.chamadas.map((c) => c.chave), [PRINCIPAL, PRINCIPAL]);
});

Deno.test("asaas: extrato pela metade não volta como extrato", async () => {
  for (
    const segunda of [() => erro(500), () => responder({ data: [] }), () => responder({ hasMore: true, data: [] })]
  ) {
    const m = mundo({
      get: (rota) => rota.includes("offset=0") ? responder({ hasMore: true, data: [linha("f1")] }) : segunda(),
    });
    assertEquals((await m.cliente.consultarExtrato("emissora", "2026-12-20", "2026-12-21")).tipo, "indisponivel");
  }
});

Deno.test("asaas: leitura distingue inexistente, falha e valor ilegível", async () => {
  const ler = (get: () => Response) => mundo({ get }).cliente.consultarCobranca("pay_1");
  assertEquals((await ler(() => erro(404))).tipo, "recusado");
  assertEquals(await ler(semTempo), { tipo: "indisponivel", motivo: "tempo", http: null });
  assertEquals(await ler(semRede), { tipo: "indisponivel", motivo: "rede", http: null });
  for (const c of [{ value: "143" }, { value: 1.005 }, { refunds: {} }, { status: null }, { originalDueDate: 5 }]) {
    assertEquals(await ler(() => responder(cobranca(c))), { tipo: "indisponivel", motivo: "resposta", http: 200 });
  }
  const novo = await ler(() => responder(cobranca({ status: "ESTADO_NOVO" })));
  assert(novo.tipo === "ok" && novo.valor.estado === "desconhecido");
});

Deno.test("asaas: nada vai para o log e a chave não aparece em nenhum resultado", async () => {
  const metodos = ["log", "info", "warn", "error", "debug"] as const;
  const originais = metodos.map((k) => console[k]);
  const saida: unknown[] = [];
  for (const k of metodos) console[k] = (...a: unknown[]) => void saida.push(a);
  try {
    for (const [, resposta] of INCERTAS) {
      const m = comCobranca({ post: { executa: false, resposta } });
      const r = [
        await m.cliente.solicitarEstorno(ESTORNO),
        await m.cliente.criarCobrancaPix({ ...PEDIDO, referencia: "outra" }),
      ];
      assertFalse(/aact|falsa|https?:/.test(JSON.stringify(r)), JSON.stringify(r));
    }
  } finally {
    metodos.forEach((k, i) => console[k] = originais[i]);
  }
  assertEquals(saida, []);
});

Deno.test("asaas: pagoEm preserva hora quando existe, data quando só há data, e null quando ausente", async () => {
  const ler = (extras: Record<string, unknown>) =>
    mundo({ get: () => responder(cobranca(extras)) }).cliente.consultarCobranca("pay_1");

  const ausente = await ler({});
  assert(ausente.tipo === "ok" && ausente.valor.pagoEm === null);

  const soData = await ler({ paymentDate: "2026-12-22" });
  assert(soData.tipo === "ok" && soData.valor.pagoEm === "2026-12-22");

  const clienteComHora = await ler({
    clientPaymentDate: "2026-12-22 10:05:12",
    paymentDate: "2026-12-22",
  });
  assert(clienteComHora.tipo === "ok" && clienteComHora.valor.pagoEm === "2026-12-22 10:05:12");

  const provedorComHora = await ler({
    clientPaymentDate: "2026-12-22",
    paymentDate: "2026-12-22T13:05:12Z",
  });
  assert(provedorComHora.tipo === "ok" && provedorComHora.valor.pagoEm === "2026-12-22T13:05:12Z");
});

Deno.test("asaas: mutação do pedido durante GET assíncrono não altera conferência de cobrança nem de estorno", async () => {
  // Cobrança: chamador muta valorCentavos (14300 -> 14400) e splits durante a consulta inicial;
  // cobrança existente com 14400 não pode ser aceita para o pedido original de 14300.
  const pedidoMutavel = { ...PEDIDO, referencia: "ref_mut", splits: [{ carteiraId: "w-pf", valorCentavos: 13000 }] };
  const mc = mundo({
    get: () => {
      pedidoMutavel.valorCentavos = 14400;
      pedidoMutavel.splits[0].valorCentavos = 13100;
      return responder({
        hasMore: false,
        data: [cobranca({
          externalReference: "ref_mut",
          value: 144,
          split: [{ id: "s1", walletId: "w-pf", status: "PENDING", fixedValue: 131, totalValue: 131 }],
        })],
      });
    },
  });
  const rc = await mc.cliente.criarCobrancaPix(pedidoMutavel);
  assertEquals(rc, { tipo: "conferencia", motivo: "divergente" });
  assertEquals(mc.posts().length, 0);

  // Estorno: chamador muta valorCentavos, splits e estornosConhecidos durante o GET inicial;
  // conferência pós-POST usa o snapshot capturado antes do primeiro await.
  const estornoMutavel = {
    ...ESTORNO,
    estornosConhecidos: 0,
    splits: [{ splitId: "s1", valorCentavos: 13000 }],
  };
  const me = comCobranca({
    get: (_r, n) => {
      if (n === 1) {
        estornoMutavel.valorCentavos = 14400;
        estornoMutavel.estornosConhecidos = 5;
        estornoMutavel.splits[0].valorCentavos = 13100;
      }
      return undefined;
    },
  });
  const re = await me.cliente.solicitarEstorno(estornoMutavel);
  assertEquals(re.tipo, "aceito");
  assertEquals(me.posts().length, 1);
});
