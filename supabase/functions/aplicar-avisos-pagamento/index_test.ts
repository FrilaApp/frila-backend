import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type AvisoReivindicado,
  classificarHoraProvedor,
  type CobrancaParaReconciliacao,
  handler,
  type ParametrosAplicacao,
  type SqlClient,
} from "./index.ts";

const SEGREDO = "segredo-agendador-teste-09b";
const EMISSORA = "wallet_emissora_teste";

function envLigado(extra: Record<string, string> = {}): (nome: string) => string | undefined {
  const mapa: Record<string, string> = {
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_PROCESSAMENTO_LIGADO: "sim",
    ASAAS_AMBIENTE: "sandbox",
    ASAAS_CHAVE_EMISSORA: "$aact_hmlg_chave_falsa_emissora_01",
    ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_chave_falsa_principal_01",
    ASAAS_CONTA_EMISSORA_ID: EMISSORA,
    ASAAS_CHAVE_EMISSORA_VINCULO: EMISSORA,
    ...extra,
  };
  return (nome) => mapa[nome];
}

function reqPost(body: unknown = {}, segredo: string | null = SEGREDO): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (segredo !== null) headers.set("x-agendador-secret", segredo);
  return new Request("http://localhost/aplicar-avisos-pagamento", {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

function avisoBase(overrides: Partial<AvisoReivindicado> = {}): AvisoReivindicado {
  return {
    aviso_id: 101,
    provedor: "asaas",
    tipo_evento: "PAYMENT_RECEIVED",
    recurso_id: "pay_000099",
    referencia_externa: "98000000-0000-4000-8000-000000000041",
    tentativas: 0,
    cobranca_id: "98000000-0000-4000-8000-000000000041",
    cobranca_provedor_id: "pay_000099",
    cobranca_referencia: "98000000-0000-4000-8000-000000000041",
    cobranca_conta_emissora_id: EMISSORA,
    ...overrides,
  };
}

function cobrancaAsaasJson(overrides: Record<string, unknown> = {}) {
  return {
    id: "pay_000099",
    externalReference: "98000000-0000-4000-8000-000000000041",
    customer: "cus_000001",
    billingType: "PIX",
    dueDate: "2026-12-25",
    originalDueDate: "2026-12-25",
    invoiceNumber: "554433",
    status: "RECEIVED",
    deleted: false,
    value: 134.88,
    netValue: 134.88,
    split: [
      {
        id: "spl_0001",
        walletId: "wal_prof_a",
        status: "DONE",
        fixedValue: 130.00,
      },
    ],
    refunds: [],
    ...overrides,
  };
}

function mockSql(
  avisos: AvisoReivindicado[],
  reconciliaveis: CobrancaParaReconciliacao[] = [],
) {
  const fila = [...avisos];
  const aplicacoes: ParametrosAplicacao[] = [];
  let reivindicacoes = 0;
  let listagens = 0;

  const client: SqlClient = {
    reivindicarAviso: () => {
      reivindicacoes++;
      return Promise.resolve(fila.shift() ?? null);
    },
    listarCobrancasParaReconciliacao: () => {
      listagens++;
      return Promise.resolve(reconciliaveis);
    },
    aplicarConsulta: (params) => {
      aplicacoes.push(params);
      return Promise.resolve(params.statusProvedor.toLowerCase());
    },
  };

  return {
    client,
    aplicacoes,
    getReivindicacoes: () => reivindicacoes,
    getListagens: () => listagens,
  };
}

function respostaJson(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

Deno.test("desligado por padrão: zero consultas no banco e zero chamadas HTTP ao Asaas", async () => {
  let chamadasFetch = 0;
  const mock = mockSql([avisoBase()]);
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: (n) => (n === "AGENDADOR_SECRET" ? SEGREDO : undefined),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    ok: true,
    desligado: true,
    avisos_processados: 0,
    reconciliadas: 0,
  });
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.getReivindicacoes(), 0);
  assertEquals(mock.getListagens(), 0);
});

Deno.test("recusa requisição sem segredo válido com 401", async () => {
  const mock = mockSql([]);
  const res = await handler(reqPost({}, "errado"), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
  });
  assertEquals(res.status, 401);
});

Deno.test("aviso RECEIVED só decide via GET: envia RECEIVED com valor e split conferidos, zero POST", async () => {
  const mock = mockSql([avisoBase()]);
  const metodos: string[] = [];
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (_input, init) => {
      metodos.push(init?.method ?? "GET");
      return Promise.resolve(respostaJson(200, cobrancaAsaasJson()));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(metodos, ["GET"]);
  assertEquals(mock.aplicacoes.length, 1);
  assertEquals(mock.aplicacoes[0].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[0].valorCentavos, 13488);
  assertEquals(mock.aplicacoes[0].splitCarteiraId, "wal_prof_a");
  assertEquals(mock.aplicacoes[0].splitValorCentavos, 13000);
  assertEquals(mock.aplicacoes[0].contaEmissoraId, EMISSORA);
});

Deno.test("aviso falso (PAYMENT_RECEIVED) com cobrança PENDING no Asaas envia PENDING e não avança", async () => {
  const mock = mockSql([avisoBase()]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson({ status: "PENDING" }))),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes[0].statusProvedor, "PENDING");
});

Deno.test("CONFIRMED e status desconhecido NÃO são tratados como RECEIVED", async () => {
  for (const [statusAsaas, esperado] of [
    ["CONFIRMED", "CONFIRMED"],
    ["NOVO_STATUS_FUTURO", "DESCONHECIDO"],
  ] as const) {
    const mock = mockSql([avisoBase()]);
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson({ status: statusAsaas }))),
    });
    assertEquals(res.status, 200);
    assertEquals(mock.aplicacoes[0].statusProvedor, esperado);
  }
});

Deno.test("estornado, em disputa ou removida viram ESTORNO_OU_DISPUTA / REMOVIDA (revisao_manual)", async () => {
  for (const [override, esperado] of [
    [{ status: "REFUNDED" }, "ESTORNO_OU_DISPUTA"],
    [{ status: "CHARGEBACK_REQUESTED" }, "ESTORNO_OU_DISPUTA"],
    [{ status: "PENDING", deleted: true }, "REMOVIDA"],
  ] as const) {
    const mock = mockSql([avisoBase()]);
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson(override))),
    });
    assertEquals(res.status, 200);
    assertEquals(mock.aplicacoes[0].statusProvedor, esperado);
  }
});

Deno.test("RECEIVED com 0, 1 ou 2 splits (e removida) mantém status RECEIVED; só 1 split preenche splitCarteiraId", async () => {
  const a0 = avisoBase({ aviso_id: 110, recurso_id: "pay_s0", cobranca_provedor_id: "pay_s0" });
  const a1 = avisoBase({ aviso_id: 111, recurso_id: "pay_s1", cobranca_provedor_id: "pay_s1" });
  const a2 = avisoBase({ aviso_id: 112, recurso_id: "pay_s2", cobranca_provedor_id: "pay_s2" });
  const aRem = avisoBase({ aviso_id: 113, recurso_id: "pay_srem", cobranca_provedor_id: "pay_srem" });
  const mock = mockSql([a0, a1, a2, aRem]);
  const respostas = [
    cobrancaAsaasJson({ id: "pay_s0", paymentDate: "2026-12-22", split: [] }),
    cobrancaAsaasJson({ id: "pay_s1", paymentDate: "2026-12-22" }),
    cobrancaAsaasJson({
      id: "pay_s2",
      paymentDate: "2026-12-22",
      split: [
        { id: "spl_1", walletId: "wal_prof_a", status: "DONE", fixedValue: 100.00 },
        { id: "spl_2", walletId: "wal_prof_b", status: "DONE", fixedValue: 30.00 },
      ],
    }),
    cobrancaAsaasJson({ id: "pay_srem", paymentDate: "2026-12-22", deleted: true }),
  ];
  let idx = 0;
  const res = await handler(reqPost({ limite: 4 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, respostas[idx++])),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 4);

  // 0 splits: mantém RECEIVED com split nulo -> SQL grava recebimento e joga para revisao_manual_divergente
  assertEquals(mock.aplicacoes[0].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[0].splitCarteiraId, null);
  assertEquals(mock.aplicacoes[0].splitValorCentavos, null);
  assertEquals(mock.aplicacoes[0].valorCentavos, 13488);
  assertEquals(mock.aplicacoes[0].recebimentoProvedorPrecisao, "so_data");
  assertEquals(mock.aplicacoes[0].motivo, "splits_divergentes");

  // 1 split: mantém RECEIVED com split preenchido
  assertEquals(mock.aplicacoes[1].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[1].splitCarteiraId, "wal_prof_a");
  assertEquals(mock.aplicacoes[1].splitValorCentavos, 13000);

  // 2 splits: mantém RECEIVED com split nulo -> SQL grava recebimento e joga para revisao_manual_divergente
  assertEquals(mock.aplicacoes[2].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[2].splitCarteiraId, null);
  assertEquals(mock.aplicacoes[2].splitValorCentavos, null);
  assertEquals(mock.aplicacoes[2].valorCentavos, 13488);
  assertEquals(mock.aplicacoes[2].motivo, "splits_divergentes");

  // RECEIVED com deleted=true: mantém RECEIVED com split nulo -> SQL grava recebimento e joga para revisao_manual_divergente
  assertEquals(mock.aplicacoes[3].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[3].splitCarteiraId, null);
  assertEquals(mock.aplicacoes[3].valorCentavos, 13488);
  assertEquals(mock.aplicacoes[3].motivo, "recebida_removida");
});

Deno.test("consulta que falha (503 ou timeout) envia CONSULTA_FALHOU (nunca pago nem não pago)", async () => {
  const mock = mockSql([avisoBase()]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(503, {})),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
});

Deno.test("aviso antes da resposta do POST (sem recurso_id) consulta por externalReference", async () => {
  const mock = mockSql([
    avisoBase({
      recurso_id: null,
      cobranca_provedor_id: null,
      referencia_externa: "98000000-0000-4000-8000-000000000041",
      cobranca_referencia: "98000000-0000-4000-8000-000000000041",
    }),
  ]);
  const urls: string[] = [];
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      urls.push(String(input));
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [cobrancaAsaasJson()] }));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(urls[0].includes("externalReference=98000000-0000-4000-8000-000000000041"), true);
  assertEquals(mock.aplicacoes[0].statusProvedor, "RECEIVED");
});

Deno.test("varredura de aviso perdido (reconciliar=true): consulta via GET e aplica resultado", async () => {
  const cob: CobrancaParaReconciliacao = {
    cobranca_id: "98000000-0000-4000-8000-000000000041",
    provedor_cobranca_id: "pay_000099",
    referencia_externa: "98000000-0000-4000-8000-000000000041",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  };
  const mock = mockSql([], [cob]);
  const res = await handler(reqPost({ reconciliar: true, limite_reconciliacao: 5 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson())),
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.reconciliadas, 1);
  assertEquals(mock.aplicacoes[0].cobrancaId, cob.cobranca_id);
  assertEquals(mock.aplicacoes[0].statusProvedor, "RECEIVED");
  assertEquals(mock.aplicacoes[0].etapaEsperada, 0);
});

Deno.test("reconciliação com cobrança não encontrada no provedor registra NAO_ENCONTRADA para avançar etapa", async () => {
  const cob: CobrancaParaReconciliacao = {
    cobranca_id: "98000000-0000-4000-8000-000000000042",
    provedor_cobranca_id: null,
    referencia_externa: "98000000-0000-4000-8000-000000000042",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 1,
  };
  const mock = mockSql([], [cob]);
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, { hasMore: false, data: [] })),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 1);
  assertEquals(mock.aplicacoes[0].statusProvedor, "NAO_ENCONTRADA");
  assertEquals(mock.aplicacoes[0].etapaEsperada, 1);
});

Deno.test("três falhas seguidas do provedor param a rodada imediatamente (não consulta a 4ª nem a 5ª)", async () => {
  const cobs: CobrancaParaReconciliacao[] = [1, 2, 3, 4, 5].map((n) => ({
    cobranca_id: `98000000-0000-4000-8000-00000000004${n}`,
    provedor_cobranca_id: `pay_fail_${n}`,
    referencia_externa: `98000000-0000-4000-8000-00000000004${n}`,
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  }));
  const mock = mockSql([], cobs);
  let gets = 0;
  const res = await handler(reqPost({ reconciliar: true, limite_reconciliacao: 5 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      gets++;
      return Promise.resolve(respostaJson(503, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.reconciliadas, 3);
  assertEquals(gets, 3);
  assertEquals(mock.aplicacoes.length, 3);
});

Deno.test("5 avisos + 5 conferências com 401 param na 1ª chamada sem reivindicar próximo nem listar", async () => {
  const avisos = [1, 2, 3, 4, 5].map((n) => avisoBase({ aviso_id: 200 + n, recurso_id: `pay_401_${n}`, cobranca_provedor_id: `pay_401_${n}` }));
  const cobs: CobrancaParaReconciliacao[] = [1, 2, 3, 4, 5].map((n) => ({
    cobranca_id: `98000000-0000-4000-8000-00000000005${n}`,
    provedor_cobranca_id: `pay_rec_401_${n}`,
    referencia_externa: `98000000-0000-4000-8000-00000000005${n}`,
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  }));
  const mock = mockSql(avisos, cobs);
  let gets = 0;
  const res = await handler(reqPost({ limite: 5, reconciliar: true, limite_reconciliacao: 5 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      gets++;
      return Promise.resolve(respostaJson(401, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(gets, 1);
  assertEquals(body.avisos_processados, 1);
  assertEquals(body.reconciliadas, 0);
  assertEquals(mock.getReivindicacoes(), 1);
  assertEquals(mock.getListagens(), 0);
  assertEquals(mock.aplicacoes.length, 1);
  assertEquals(mock.aplicacoes[0].avisoId, 201);
  assertEquals(mock.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(mock.aplicacoes[0].motivo, "credencial_recusada");
});

Deno.test("5 avisos + 5 conferências com 503 param na 3ª chamada sem reivindicar 4º nem listar", async () => {
  const avisos = [1, 2, 3, 4, 5].map((n) => avisoBase({ aviso_id: 300 + n, recurso_id: `pay_503_${n}`, cobranca_provedor_id: `pay_503_${n}` }));
  const cobs: CobrancaParaReconciliacao[] = [1, 2, 3, 4, 5].map((n) => ({
    cobranca_id: `98000000-0000-4000-8000-00000000006${n}`,
    provedor_cobranca_id: `pay_rec_503_${n}`,
    referencia_externa: `98000000-0000-4000-8000-00000000006${n}`,
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  }));
  const mock = mockSql(avisos, cobs);
  let gets = 0;
  const res = await handler(reqPost({ limite: 5, reconciliar: true, limite_reconciliacao: 5 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      gets++;
      return Promise.resolve(respostaJson(503, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(gets, 3);
  assertEquals(body.avisos_processados, 3);
  assertEquals(body.reconciliadas, 0);
  assertEquals(mock.getReivindicacoes(), 3);
  assertEquals(mock.getListagens(), 0);
  assertEquals(mock.aplicacoes.length, 3);
  assertEquals(mock.aplicacoes.every((a) => a.statusProvedor === "CONSULTA_FALHOU"), true);
});

Deno.test("falha, falha, sucesso, falha não para a rodada (resposta boa zera a conta)", async () => {
  const avisos = [1, 2, 3, 4].map((n) => avisoBase({ aviso_id: 400 + n, recurso_id: `pay_mix_${n}`, cobranca_provedor_id: `pay_mix_${n}` }));
  const cobs: CobrancaParaReconciliacao[] = [{
    cobranca_id: "98000000-0000-4000-8000-000000000071",
    provedor_cobranca_id: "pay_mix_rec_1",
    referencia_externa: "98000000-0000-4000-8000-000000000071",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  }];
  const mock = mockSql(avisos, cobs);
  const sequencia = [503, 503, 200, 503, 200];
  let idx = 0;
  const res = await handler(reqPost({ limite: 4, reconciliar: true, limite_reconciliacao: 1 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      const st = sequencia[idx++];
      return Promise.resolve(st === 200 ? respostaJson(200, cobrancaAsaasJson()) : respostaJson(st, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(idx, 5);
  assertEquals(body.avisos_processados, 4);
  assertEquals(body.reconciliadas, 1);
  assertEquals(mock.getListagens(), 1);
});

Deno.test("interruptor de processamento (ASAAS_PROCESSAMENTO_LIGADO) nasce desligado mesmo com ASAAS_LIGADO=sim e geração ligada", async () => {
  const mock = mockSql([avisoBase()]);
  let chamadasFetch = 0;
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado({ ASAAS_PROCESSAMENTO_LIGADO: "nao", ASAAS_GERACAO_LIGADA: "sim" }),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    ok: true,
    desligado: true,
    avisos_processados: 0,
    reconciliadas: 0,
  });
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.getReivindicacoes(), 0);
  assertEquals(mock.getListagens(), 0);
});

Deno.test("desligar geração (ASAAS_GERACAO_LIGADA=nao) NÃO para leitura de avisos nem conferência", async () => {
  const cob: CobrancaParaReconciliacao = {
    cobranca_id: "98000000-0000-4000-8000-000000000081",
    provedor_cobranca_id: "pay_000099",
    referencia_externa: "98000000-0000-4000-8000-000000000041",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
  };
  const mock = mockSql([avisoBase()], [cob]);
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado({ ASAAS_GERACAO_LIGADA: "nao" }),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson({ paymentDate: "2026-12-22" }))),
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.desligado, false);
  assertEquals(body.avisos_processados, 1);
  assertEquals(body.reconciliadas, 1);
  assertEquals(mock.aplicacoes.length, 2);
});

Deno.test("classificarHoraProvedor distingue instante, só data e ausente sem nunca inventar hora", () => {
  assertEquals(classificarHoraProvedor(null), { precisao: "ausente", instanteIso: null, data: null });
  assertEquals(classificarHoraProvedor(""), { precisao: "ausente", instanteIso: null, data: null });
  assertEquals(classificarHoraProvedor("2026-02-30"), { precisao: "ausente", instanteIso: null, data: null });
  assertEquals(classificarHoraProvedor("amanha"), { precisao: "ausente", instanteIso: null, data: null });

  assertEquals(classificarHoraProvedor("2026-12-22"), {
    precisao: "so_data",
    instanteIso: null,
    data: "2026-12-22",
  });

  assertEquals(classificarHoraProvedor("2026-12-22T13:05:12Z"), {
    precisao: "instante",
    instanteIso: "2026-12-22T13:05:12.000Z",
    data: null,
  });

  assertEquals(classificarHoraProvedor("2026-12-22 10:05:12"), {
    precisao: "instante",
    instanteIso: "2026-12-22T13:05:12.000Z",
    data: null,
  });
});

Deno.test("RECEIVED envia hora do provedor classificada (instante, só data e ausente) ao SQL", async () => {
  const a1 = avisoBase({ aviso_id: 501, recurso_id: "pay_h1", cobranca_provedor_id: "pay_h1" });
  const a2 = avisoBase({ aviso_id: 502, recurso_id: "pay_h2", cobranca_provedor_id: "pay_h2" });
  const a3 = avisoBase({ aviso_id: 503, recurso_id: "pay_h3", cobranca_provedor_id: "pay_h3" });
  const mock = mockSql([a1, a2, a3]);
  const respostas = [
    cobrancaAsaasJson({ id: "pay_h1", clientPaymentDate: "2026-12-22 07:05:12" }),
    cobrancaAsaasJson({ id: "pay_h2", paymentDate: "2026-12-22" }),
    cobrancaAsaasJson({ id: "pay_h3" }),
  ];
  let i = 0;
  const res = await handler(reqPost({ limite: 3 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, respostas[i++])),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 3);

  assertEquals(mock.aplicacoes[0].recebimentoProvedorPrecisao, "instante");
  assertEquals(mock.aplicacoes[0].recebimentoProvedorEm, "2026-12-22T10:05:12.000Z");
  assertEquals(mock.aplicacoes[0].recebimentoProvedorData, null);

  assertEquals(mock.aplicacoes[1].recebimentoProvedorPrecisao, "so_data");
  assertEquals(mock.aplicacoes[1].recebimentoProvedorEm, null);
  assertEquals(mock.aplicacoes[1].recebimentoProvedorData, "2026-12-22");

  assertEquals(mock.aplicacoes[2].recebimentoProvedorPrecisao, "ausente");
  assertEquals(mock.aplicacoes[2].recebimentoProvedorEm, null);
  assertEquals(mock.aplicacoes[2].recebimentoProvedorData, null);
});

Deno.test("401/403 envia credencialRecusada=true para o SQL parar envios e alertar, e interrompe a rodada", async () => {
  const mock = mockSql([avisoBase({ aviso_id: 601 }), avisoBase({ aviso_id: 602 })]);
  const res = await handler(reqPost({ limite: 2 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(401, { errors: [{ code: "unauthorized" }] })),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 1);
  assertEquals(mock.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(mock.aplicacoes[0].credencialRecusada, true);
  assertEquals(mock.aplicacoes[0].falhaProvedor, true);
  assertEquals(mock.getReivindicacoes(), 1);
});

Deno.test("429, 503 e falha de rede marcam falhaProvedor=true; 400 (do aviso) marca falhaProvedor=false", async () => {
  // 429
  const m429 = mockSql([avisoBase({ aviso_id: 701 })]);
  await handler(reqPost({ limite: 1 }), {
    lerEnv: envLigado(),
    sqlClient: m429.client,
    fetch: () => Promise.resolve(respostaJson(429, {})),
  });
  assertEquals(m429.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(m429.aplicacoes[0].falhaProvedor, true);

  // 503
  const m503 = mockSql([avisoBase({ aviso_id: 702 })]);
  await handler(reqPost({ limite: 1 }), {
    lerEnv: envLigado(),
    sqlClient: m503.client,
    fetch: () => Promise.resolve(respostaJson(503, {})),
  });
  assertEquals(m503.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(m503.aplicacoes[0].falhaProvedor, true);

  // Rede
  const mRede = mockSql([avisoBase({ aviso_id: 703 })]);
  await handler(reqPost({ limite: 1 }), {
    lerEnv: envLigado(),
    sqlClient: mRede.client,
    fetch: () => Promise.reject(new TypeError("network down")),
  });
  assertEquals(mRede.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(mRede.aplicacoes[0].falhaProvedor, true);

  // 400 (erro do próprio aviso, não do provedor)
  const m400 = mockSql([avisoBase({ aviso_id: 704 })]);
  await handler(reqPost({ limite: 1 }), {
    lerEnv: envLigado(),
    sqlClient: m400.client,
    fetch: () => Promise.resolve(respostaJson(400, { errors: [{ code: "invalid_request" }] })),
  });
  assertEquals(m400.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(m400.aplicacoes[0].falhaProvedor, false);
});

Deno.test("PR-09e: reconciliarUmaCobranca repassa consulta_marca da T1 para a T2 (nunca inventa hora)", async () => {
  const marca = "98700000-0000-4000-8000-000000000999";
  const cob: CobrancaParaReconciliacao = {
    cobranca_id: "98700000-0000-4000-8000-000000000041",
    provedor_cobranca_id: "pay_09e_1",
    referencia_externa: "98700000-0000-4000-8000-000000000041",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: EMISSORA,
    etapa: 0,
    consulta_marca: marca,
  };
  const mock = mockSql([], [cob]);
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson({ status: "PENDING" }))),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 1);
  assertEquals(mock.aplicacoes[0].statusProvedor, "PENDING");
  assertEquals(mock.aplicacoes[0].consultaMarca, marca);
});

Deno.test("IDs > 64 chars (webhook aceita 128) viram CONSULTA_FALHOU id_invalido sem derrubar o lote", async () => {
  const a1 = avisoBase({ aviso_id: 1, recurso_id: "pay_" + "a".repeat(80), cobranca_provedor_id: null });
  const a2 = avisoBase({ aviso_id: 2 });
  const mock = mockSql([a1, a2]);
  const res = await handler(reqPost({ limite: 2 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson())),
  });
  assertEquals(res.status, 200);
  assertEquals(mock.aplicacoes.length, 2);
  assertEquals(mock.aplicacoes[0].statusProvedor, "CONSULTA_FALHOU");
  assertEquals(mock.aplicacoes[0].motivo, "id_invalido");
  assertEquals(mock.aplicacoes[1].statusProvedor, "RECEIVED");
});

Deno.test("erro isolado em um aviso não interrompe processamento do próximo aviso do lote", async () => {
  const a1 = avisoBase({ aviso_id: 10 });
  const a2 = avisoBase({ aviso_id: 11 });
  const fila = [a1, a2];
  const resultados: number[] = [];
  const client: SqlClient = {
    reivindicarAviso: () => Promise.resolve(fila.shift() ?? null),
    listarCobrancasParaReconciliacao: () => Promise.resolve([]),
    aplicarConsulta: (params) => {
      if (params.avisoId === 10) return Promise.reject(new Error("falha_transitoria"));
      resultados.push(params.avisoId ?? -1);
      return Promise.resolve("received");
    },
  };
  const res = await handler(reqPost({ limite: 2 }), {
    lerEnv: envLigado(),
    sqlClient: client,
    fetch: () => Promise.resolve(respostaJson(200, cobrancaAsaasJson())),
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.avisos_processados, 2);
  assertEquals(body.resultados_avisos.erro_interno, 1);
  assertEquals(resultados, [11]);
});

Deno.test("reconciliarUmaCobranca preserva reserva com CONSULTA_FALHOU quando emissora diverge ou é NULL (#756)", async () => {
  const cobDiv: CobrancaParaReconciliacao = {
    cobranca_id: "98700000-0000-4000-8000-000000000042",
    provedor_cobranca_id: "pay_emissora_outra",
    referencia_externa: "98700000-0000-4000-8000-000000000042",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    conta_emissora_id: "wal_outra_emissora",
    etapa: 0,
  };
  const cobNull: CobrancaParaReconciliacao = {
    ...cobDiv,
    cobranca_id: "98700000-0000-4000-8000-000000000043",
    referencia_externa: "98700000-0000-4000-8000-000000000043",
    conta_emissora_id: null,
  };
  let chamadasFetch = 0;
  const mock = mockSql([], [cobDiv, cobNull]);
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(404, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.aplicacoes.length, 2);
  for (const a of mock.aplicacoes) {
    assertEquals(a.statusProvedor, "CONSULTA_FALHOU");
    assertEquals(a.motivo, "emissora_divergente_reconciliacao");
    assertEquals(a.falhaProvedor, false);
    assertEquals(a.credencialRecusada, false);
  }
});

Deno.test("aviso com emissora divergente, NULL ou par ambíguo sem referência falha fechado com 0 GET (#754)", async () => {
  const aDiv = avisoBase({ aviso_id: 21, cobranca_conta_emissora_id: "wal_outra" });
  const aNull = avisoBase({ aviso_id: 22, cobranca_conta_emissora_id: null });
  const aAmbiguo = avisoBase({
    aviso_id: 23,
    referencia_externa: null,
    cobranca_id: null,
    cobranca_referencia: null,
    cobranca_conta_emissora_id: null,
  });
  let chamadasFetch = 0;
  const mock = mockSql([aDiv, aNull, aAmbiguo]);
  const res = await handler(reqPost({ limite: 3 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(404, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.aplicacoes.length, 3);
  for (const a of mock.aplicacoes) {
    assertEquals(a.statusProvedor, "CONSULTA_FALHOU");
    assertEquals(a.motivo, "emissora_divergente_reconciliacao");
  }
});

Deno.test("vínculo ASAAS_CHAVE_EMISSORA_VINCULO ausente ou divergente desliga handler com alerta operacional e 0 GET/reivindicação (#754/#756)", async () => {
  for (const extra of [{ ASAAS_CHAVE_EMISSORA_VINCULO: "" }, { ASAAS_CHAVE_EMISSORA_VINCULO: "wal_outra" }]) {
    const mock = mockSql([avisoBase()]);
    const alertas: { codigo: string; detalhes: Record<string, unknown> }[] = [];
    const client: SqlClient = {
      ...mock.client,
      registrarAlertaOperacional: (codigo, detalhes) => {
        alertas.push({ codigo, detalhes });
        return Promise.resolve();
      },
    };
    let chamadasFetch = 0;
    const res = await handler(reqPost({ reconciliar: true }), {
      lerEnv: envLigado(extra),
      sqlClient: client,
      fetch: () => {
        chamadasFetch++;
        return Promise.resolve(respostaJson(200, cobrancaAsaasJson()));
      },
    });
    assertEquals(res.status, 200);
    assertEquals(await res.json(), { ok: true, desligado: true, avisos_processados: 0, reconciliadas: 0 });
    assertEquals(chamadasFetch, 0);
    assertEquals(mock.getReivindicacoes(), 0);
    assertEquals(mock.getListagens(), 0);
    assertEquals(alertas.length, 1);
    assertEquals(alertas[0].codigo, "vinculo_emissora_ausente_ou_divergente");
  }
});

Deno.test("item com emissora ausente ou divergente não faz GET nem afeta o disjuntor do provedor (#756)", async () => {
  const base = {
    cobranca_estado: "revisao_manual",
    pix_expira_em: "2026-12-22T10:10:00Z",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    carteira_destino_id: "wal_prof_a",
    etapa: 1,
  };
  const cobrancas = [
    {
      ...base,
      cobranca_id: "00000000-0000-0000-0000-000000000601",
      provedor_cobranca_id: "pay_601",
      referencia_externa: "ref_601",
      conta_emissora_id: null,
      consulta_marca: "marca_601",
    },
    {
      ...base,
      cobranca_id: "00000000-0000-0000-0000-000000000602",
      provedor_cobranca_id: "pay_602",
      referencia_externa: "ref_602",
      conta_emissora_id: "wal_outra",
      consulta_marca: "marca_602",
    },
    {
      ...base,
      cobranca_id: "00000000-0000-0000-0000-000000000603",
      provedor_cobranca_id: "pay_603",
      referencia_externa: "ref_603",
      conta_emissora_id: "wal_emissora",
      consulta_marca: "marca_603",
    },
  ];
  const mock = mockSql([], cobrancas);
  let chamadasFetch = 0;
  const res = await handler(reqPost({ reconciliar: true }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, cobrancaAsaasJson({ id: "pay_603", externalReference: "ref_603" })));
    },
  });
  assertEquals(res.status, 200);
  // Só o 3º item (emissora válida) consulta o Asaas; os 2 primeiros não acionam disjuntor nem param o lote.
  assertEquals(chamadasFetch, 1);
  assertEquals(mock.aplicacoes.length, 3);
  assertEquals(mock.aplicacoes[0].falhaProvedor, false);
  assertEquals(mock.aplicacoes[0].motivo, "emissora_divergente_reconciliacao");
  assertEquals(mock.aplicacoes[1].falhaProvedor, false);
  assertEquals(mock.aplicacoes[1].motivo, "emissora_divergente_reconciliacao");
  assertEquals(mock.aplicacoes[2].statusProvedor, "RECEIVED");
});
