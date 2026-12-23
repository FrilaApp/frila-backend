import { assertEquals } from "jsr:@std/assert@1.0.19";
import { type Conclusao, handler, type PedidoEstorno, type SqlClient } from "./index.ts";

const SEGREDO = "segredo-agendador-teste-08b";
const env = (extra: Record<string, string> = {}) => (nome: string) =>
  ({
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_ESTORNO_LIGADO: "sim",
    ASAAS_AMBIENTE: "sandbox",
    ASAAS_CHAVE_EMISSORA: "$aact_hmlg_chave_falsa_emissora_01",
    ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_chave_falsa_principal_01",
    ASAAS_CONTA_EMISSORA_ID: "emissora",
    ASAAS_CARTEIRA_EMISSORA_ID: "wal_emissora",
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
/** `saldo` responde a `finance/balance`; `responder` cobre as demais chamadas. */
function cenario(
  pedidos: PedidoEstorno[],
  responder: (metodo: string, n: number, id: string) => Resposta,
  saldo: () => Resposta = () => [200, { balance: 1000 }],
  carteiras: () => Resposta = () => [200, { hasMore: false, data: [{ id: "wal_emissora" }] }],
) {
  const fila = [...pedidos];
  const conclusoes: Conclusao[] = [];
  const chamadas: { metodo: string; corpo: string | null }[] = [];
  const saldosLidos: number[] = [];
  const credenciais: number[] = [];
  const anotacoes: (string | null)[] = [];
  const devolucoes = { pendentes: 0, chamadas: 0 };
  let leiturasDeSaldo = 0;
  let leiturasDeCarteira = 0;
  const tirar = (acao: string) => fila[0]?.acao === acao ? fila.shift()! : null;
  const sql: SqlClient = {
    processarDevolucao: () => {
      devolucoes.chamadas++;
      return Promise.resolve(devolucoes.pendentes-- > 0);
    },
    reivindicar: () => Promise.resolve(tirar("consultar")),
    situacaoEnvio: () => Promise.resolve(fila.some((p) => p.acao === "enviar") ? "ler_saldo" : "sem_envio"),
    reivindicarEnvio: (_, centavos) => {
      saldosLidos.push(centavos);
      return Promise.resolve(tirar("enviar"));
    },
    recusarCredencial: (_, http) => {
      if (http !== null) credenciais.push(http);
      return Promise.resolve();
    },
    anotarCarteira: (_, motivo) => {
      anotacoes.push(motivo);
      return Promise.resolve();
    },
    concluir: (_, c) => {
      conclusoes.push(c);
      return Promise.resolve();
    },
  };
  const responderCom = (r: Resposta) =>
    r === "rede"
      ? Promise.reject(new TypeError("sem rede"))
      : Promise.resolve(new Response(JSON.stringify(r[1]), { status: r[0] }));
  const falso = ((url: string, init: RequestInit) => {
    if (url.endsWith("/wallets/")) {
      leiturasDeCarteira++;
      return responderCom(carteiras());
    }
    if (url.endsWith("/finance/balance")) {
      leiturasDeSaldo++;
      return responderCom(saldo());
    }
    const metodo = init.method!;
    chamadas.push({ metodo, corpo: (init.body as string) ?? null });
    const id = /payments\/(pay_[0-9]+)/.exec(url)?.[1] ?? "";
    return responderCom(responder(metodo, chamadas.filter((c) => c.metodo === metodo).length, id));
  }) as typeof fetch;
  const rodar = async (lerEnv = env()) => {
    const req = new Request("http://localhost/x", { method: "POST", headers: { "x-agendador-secret": SEGREDO } });
    const res = await handler(req, { lerEnv, sqlClient: sql, fetch: falso });
    return { status: res.status, corpo: await res.json() };
  };
  return {
    rodar,
    conclusoes,
    chamadas,
    saldosLidos,
    credenciais,
    anotacoes,
    devolucoes,
    leiturasDeSaldo: () => leiturasDeSaldo,
    leiturasDeCarteira: () => leiturasDeCarteira,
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
    assertEquals(c.conclusoes.map((x) => x.resultado), ["revisao_sem_envio"]);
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
    (m, n) => m === "POST" ? [400, outra] : n > 2 ? [503, {}] : [200, cobranca()],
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
  const cinco = () => Array.from({ length: 5 }, () => pedido({ acao: "consultar" }));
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
    (m, n) => m === "POST" ? [400, outra] : [200, n > 2 ? cobranca([estorno("PENDING")]) : cobranca()],
  );
  await c.rodar();
  assertEquals(c.conclusoes.map((x) => x.resultado), ["em_processamento"]);
});

// Uma cobrança por pedido: o cliente guarda o resultado de cada intenção durante a rodada.
const varios = (n: number) => Array.from({ length: n }, (_, i) => pedido({ provedor_cobranca_id: `pay_${i + 1}` }));

Deno.test("lê o saldo antes de cada envio e entrega o valor ao banco em centavos", async () => {
  let n = 0;
  const c = cenario(
    varios(2),
    (m, _, id) => [200, { ...cobranca(m === "POST" ? [estorno("DONE")] : []), id }],
    () => [200, { balance: n++ === 0 ? 300.5 : 157.5 }],
  );
  await c.rodar();
  assertEquals(c.saldosLidos, [30050, 15750]);
  assertEquals(c.leiturasDeCarteira(), 1);
  assertEquals(c.posts().length, 2);
});

Deno.test("saldo fora do ar, inválido ou recusado: não envia; 401 para a geração", async () => {
  for (
    const [r, credenciais] of [
      ["rede", []],
      [[503, {}], []],
      [[200, { balance: "100" }], []],
      [[200, {}], []],
      [[401, {}], [401]],
    ] as [Resposta, number[]][]
  ) {
    const c = cenario([pedido()], () => [200, cobranca()], () => r);
    const res = await c.rodar();
    assertEquals(res.corpo.semEnvio, "saldo_nao_lido");
    assertEquals([c.chamadas.length, c.saldosLidos.length, c.fila.length], [0, 0, 1]);
    assertEquals(c.credenciais, credenciais);
  }
});

Deno.test("sem conta emissora configurada não lê saldo nem envia", async () => {
  const c = cenario([pedido()], () => [200, cobranca()]);
  const res = await c.rodar(env({ ASAAS_CONTA_EMISSORA_ID: "" }));
  assertEquals(res.corpo.semEnvio, "sem_conta_emissora");
  assertEquals([c.leiturasDeSaldo(), c.chamadas.length], [0, 0]);
});

Deno.test("401 ou 403 na consulta depois da recusa: para na hora e o pedido segue incerto", async () => {
  const outra = { errors: [{ code: "invalid_value", description: "Valor inválido." }] };
  for (const http of [401, 403]) {
    const c = cenario(
      varios(2),
      (m, n, id) => m === "POST" ? [400, outra] : n > 2 ? [http, {}] : [200, { ...cobranca(), id }],
    );
    await c.rodar();
    assertEquals(c.conclusoes.map((x) => x.resultado), ["credencial_na_conferencia"]);
    assertEquals([c.posts().length, c.fila.length], [1, 1]);
  }
});

Deno.test("consulta depois da recusa fora do ar conta como falha do provedor", async () => {
  const outra = { errors: [{ code: "invalid_value", description: "Valor inválido." }] };
  // Cada pedido faz duas consultas boas, o POST recusado e a conferência que falha.
  const c = cenario(
    varios(5),
    (m, n, id) => m === "POST" ? [400, outra] : n % 3 === 0 ? [503, {}] : [200, { ...cobranca(), id }],
  );
  await c.rodar();
  assertEquals(c.conclusoes.map((x) => x.falhaProvedor), [true, true, true]);
  assertEquals(c.fila.length, 2);
});

Deno.test("chave de outra conta, resposta ruim ou carteira não configurada: não lê saldo nem envia", async () => {
  const lista = (...ids: string[]): Resposta => [200, { hasMore: false, data: ids.map((id) => ({ id })) }];
  const casos: [Resposta, string, number[]][] = [
    [lista("wal_outra"), "chave_de_outra_conta", []],
    [lista(), "chave_de_outra_conta", []],
    [lista("wal_emissora", "wal_outra"), "chave_de_outra_conta", []],
    [[200, { hasMore: true, data: [{ id: "wal_emissora" }] }], "carteira_nao_conferida", []],
    [[200, { id: "wal_emissora" }], "carteira_nao_conferida", []],
    [[503, {}], "carteira_nao_conferida", []],
    ["rede", "carteira_nao_conferida", []],
    [[401, {}], "carteira_nao_conferida", [401]],
    [[403, {}], "carteira_nao_conferida", [403]],
  ];
  for (const [resposta, motivo, credenciais] of casos) {
    const c = cenario([pedido()], () => [200, cobranca()], undefined, () => resposta);
    const res = await c.rodar();
    assertEquals(res.corpo.semEnvio, motivo, JSON.stringify(resposta));
    assertEquals([c.leiturasDeSaldo(), c.posts().length, c.fila.length], [0, 0, 1]);
    assertEquals(c.credenciais, credenciais);
  }
  const semCarteira = cenario([pedido()], () => [200, cobranca()]);
  const res = await semCarteira.rodar(env({ ASAAS_CARTEIRA_EMISSORA_ID: "" }));
  assertEquals(res.corpo.semEnvio, "sem_carteira_configurada");
  assertEquals([semCarteira.leiturasDeCarteira(), semCarteira.chamadas.length], [0, 0]);
});

Deno.test("a conferência da conta é anotada no banco, com o motivo ou nulo", async () => {
  const outra = cenario([pedido({ acao: "enviar" })], () => [200, cobranca()], undefined, () => [200, {
    hasMore: false,
    data: [{ id: "wal_outra" }],
  }]);
  await outra.rodar();
  assertEquals(outra.anotacoes, ["chave_de_outra_conta"]);

  const certa = cenario([pedido({ acao: "enviar" })], () => [200, cobranca()]);
  await certa.rodar();
  assertEquals(certa.anotacoes, [null]);
});

Deno.test("404 numa cobrança não conta nas três falhas nem zera a contagem", async () => {
  const pedidos = () => Array.from({ length: 6 }, () => pedido({ acao: "consultar" }));
  const so404 = cenario(pedidos(), () => [404, {}]);
  await so404.rodar();
  assertEquals(so404.conclusoes.length, 6);

  const respostas: Resposta[] = [[500, {}], [500, {}], [404, {}], [500, {}], [500, {}]];
  const misto = cenario(pedidos(), (_, n) => respostas[n - 1] ?? [500, {}]);
  await misto.rodar();
  assertEquals(misto.conclusoes.length, 4);
});

Deno.test("envio de estorno desligado: não lê saldo nem envia, mas acompanha o que já saiu", async () => {
  for (const valor of [undefined, "nao"]) {
    const c = cenario([pedido({ acao: "consultar" }), pedido({ acao: "enviar" })], () => [200, cobranca()]);
    const r = await c.rodar(env({ ASAAS_ESTORNO_LIGADO: valor as string }));
    assertEquals(r.corpo.semEnvio, "estorno_desligado");
    assertEquals(c.conclusoes.length, 1);
    assertEquals([c.leiturasDeSaldo(), c.leiturasDeCarteira(), c.posts().length], [0, 1, 0]);
  }
});

Deno.test("devoluções registradas viram pedido antes das reivindicações, até acabar", async () => {
  const c = cenario([], () => [200, cobranca()]);
  c.devolucoes.pendentes = 3;
  await c.rodar(env({ ASAAS_ESTORNO_LIGADO: "nao" }));
  assertEquals(c.devolucoes.chamadas, 4);
  assertEquals(c.chamadas.length, 0);
});

Deno.test("desligado: nenhuma devolução vira pedido", async () => {
  const c = cenario([], () => [200, cobranca()]);
  c.devolucoes.pendentes = 3;
  await c.rodar(env({ ASAAS_LIGADO: "nao" }));
  assertEquals(c.devolucoes.chamadas, 0);
});

Deno.test("automático: só envia cobrança paga, sem disputa, com valor e divisão exatos", async () => {
  const exata = { ...cobranca(), split: [{ id: "spl_1", walletId: "wal_prof_0001", status: "DONE", totalValue: 130 }] };
  const casos: [string, unknown][] = [
    ["disputa", { ...exata, status: "CHARGEBACK_REQUESTED" }],
    ["removida", { ...exata, deleted: true }],
    ["só confirmada", { ...exata, status: "CONFIRMED" }],
    ["um centavo a menos", { ...exata, value: 142.99 }],
    ["outra divisão", { ...exata, split: [{ ...exata.split[0], totalValue: 129.99 }] }],
    ["duas divisões", {
      ...exata,
      split: [...exata.split, { ...exata.split[0], id: "spl_2", walletId: "wal_x_0002", totalValue: 1 }],
    }],
  ];
  const automatico = () => pedido({ acao: "enviar", automatico: true, valor_centavos: 14300, repasse_centavos: 13000 });
  for (const [nome, resposta] of casos) {
    const c = cenario([automatico()], () => [200, resposta]);
    await c.rodar(env());
    assertEquals(c.posts().length, 0, nome);
    assertEquals(c.conclusoes[0].motivo, "releitura_divergente", nome);
  }
  const c = cenario([automatico()], () => [200, exata]);
  await c.rodar(env());
  assertEquals(c.posts().length, 1);
});

Deno.test("o provedor devolve outra cobrança: não envia", async () => {
  const c = cenario([pedido()], () => [200, { ...cobranca(), id: "pay_999999" }]);
  await c.rodar();
  assertEquals(c.conclusoes.map((x) => x.resultado), ["revisao_sem_envio"]);
  assertEquals(c.posts().length, 0);
});

Deno.test("A10: carteira de outra conta bloqueia ANTES da 1ª consulta (sem GET /payments nem revisao_manual)", async () => {
  const c = cenario(
    [pedido({ acao: "consultar" }), pedido({ acao: "enviar" })],
    () => [404, {}],
    undefined,
    () => [200, { hasMore: false, data: [{ id: "wal_outra" }] }],
  );
  const r = await c.rodar();
  assertEquals(r.corpo.semEnvio, "chave_de_outra_conta");
  assertEquals(c.leiturasDeCarteira(), 1);
  assertEquals(c.chamadas.length, 0);
  assertEquals(c.conclusoes.length, 0);
  assertEquals(c.anotacoes, ["chave_de_outra_conta"]);
});

Deno.test("A10: sem ASAAS_CONTA_EMISSORA_ID ou ASAAS_CARTEIRA_EMISSORA_ID não consulta nem envia", async () => {
  const casos: Record<string, string>[] = [
    { ASAAS_CONTA_EMISSORA_ID: "" },
    { ASAAS_CARTEIRA_EMISSORA_ID: "" },
  ];
  for (const extra of casos) {
    const c = cenario([pedido({ acao: "consultar" })], () => [200, cobranca()]);
    await c.rodar(env(extra));
    assertEquals(c.leiturasDeCarteira(), 0);
    assertEquals(c.chamadas.length, 0);
    assertEquals(c.conclusoes.length, 0);
  }
});
