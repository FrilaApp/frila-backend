import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type DadosConclusao,
  handler,
  type PedidoReivindicado,
  type ResultadoConclusao,
  type SqlClient,
} from "./index.ts";

const SEGREDO = "segredo-agendador-teste-08a";
const EMISSORA = "wallet_emissora_teste";

function envLigado(extra: Record<string, string> = {}): (nome: string) => string | undefined {
  const mapa: Record<string, string> = {
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_GERACAO_LIGADA: "sim",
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
  return new Request("http://localhost/processar-pedido-cobranca", {
    method: "POST",
    headers,
    body: JSON.stringify(body),
  });
}

function pedidoBase(overrides: Partial<PedidoReivindicado> = {}): PedidoReivindicado {
  // Taxa configurável de exemplo: 3,75% (375 bps), nunca 10% fixo.
  return {
    pedido_id: "96000000-0000-4000-8000-000000000001",
    cobranca_id: "96000000-0000-4000-8000-000000000011",
    acao: "criar",
    referencia_externa: "96000000-0000-4000-8000-000000000011",
    cliente_externo_id: "cus_000001",
    carteira_destino_id: "wal_prof_0001",
    vencimento: "2026-12-25",
    valor_total_centavos: 13488,
    repasse_centavos: 13000,
    tentativas_consulta: 0,
    conta_emissora_id: EMISSORA,
    ...overrides,
  };
}

function cobrancaAsaasJson(p: PedidoReivindicado, overrides: Record<string, unknown> = {}) {
  return {
    id: "pay_000001",
    externalReference: p.referencia_externa,
    customer: p.cliente_externo_id,
    billingType: "PIX",
    dueDate: p.vencimento,
    originalDueDate: p.vencimento,
    invoiceNumber: "123456",
    status: "PENDING",
    deleted: false,
    value: p.valor_total_centavos / 100,
    netValue: p.valor_total_centavos / 100,
    split: [
      {
        id: "spl_0001",
        walletId: p.carteira_destino_id,
        status: "PENDING",
        fixedValue: p.repasse_centavos / 100,
      },
    ],
    refunds: [],
    ...overrides,
  };
}

function mockSql(pedidos: PedidoReivindicado[]) {
  const fila = [...pedidos];
  const conclusoes: Array<{
    pedidoId: string;
    resultado: ResultadoConclusao;
    dados: DadosConclusao;
  }> = [];
  let reivindicacoes = 0;

  const client: SqlClient = {
    reivindicarProximoPedido: () => {
      reivindicacoes++;
      return Promise.resolve(fila.shift() ?? null);
    },
    concluirPedido: (pedidoId, resultado, dados = {}) => {
      conclusoes.push({ pedidoId, resultado, dados });
      return Promise.resolve();
    },
  };
  return {
    client,
    conclusoes,
    getReivindicacoes: () => reivindicacoes,
    restantesPendentes: () => fila.length,
  };
}

function respostaJson(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

Deno.test("desligado por padrão: zero reivindicações no banco e zero chamadas externas", async () => {
  let chamadasFetch = 0;
  const mock = mockSql([pedidoBase()]);
  const res = await handler(reqPost(), {
    lerEnv: (n) => (n === "AGENDADOR_SECRET" ? SEGREDO : undefined),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body, { ok: true, desligado: true, processados: 0 });
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.getReivindicacoes(), 0);
});

Deno.test("recusa requisição sem segredo válido do agendador com 401", async () => {
  const mock = mockSql([]);
  const res = await handler(reqPost({}, "errado"), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
  });
  assertEquals(res.status, 401);
  assertEquals(mock.getReivindicacoes(), 0);
});

Deno.test("criação feliz: envia exatamente 1 POST com valores da cotação (taxa configurável) e confirma", async () => {
  const p = pedidoBase({ valor_total_centavos: 13488, repasse_centavos: 13000 });
  const mock = mockSql([p]);
  const chamadas: Array<{ metodo: string; url: string; body?: Record<string, unknown> }> = [];

  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input, init) => {
      const url = String(input);
      const metodo = init?.method ?? "GET";
      const body = typeof init?.body === "string" ? JSON.parse(init.body) : undefined;
      chamadas.push({ metodo, url, body });
      if (metodo === "GET") {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      }
      return Promise.resolve(respostaJson(200, cobrancaAsaasJson(p)));
    },
  });

  assertEquals(res.status, 200);
  const json = await res.json();
  assertEquals(json.resumo.confirmado, 1);
  assertEquals(chamadas.filter((c) => c.metodo === "POST").length, 1);
  assertEquals(chamadas[1].body?.value, 134.88);
  assertEquals(
    (chamadas[1].body?.split as Array<Record<string, unknown>>)[0].fixedValue,
    130,
  );
  assertEquals(mock.conclusoes.length, 1);
  assertEquals(mock.conclusoes[0].resultado, "confirmado");
  assertEquals(mock.conclusoes[0].dados.provedorCobrancaId, "pay_000001");
  assertEquals(mock.conclusoes[0].dados.numeroFaturaProvedor, "123456");
  assertEquals(mock.conclusoes[0].dados.contaEmissoraId, EMISSORA);
});

Deno.test("timeout/5xx/429/409/corpo ilegível no POST são sempre incertos, nunca recusa e nunca 2º POST", async () => {
  for (const status of [409, 429, 500, 503]) {
    const p = pedidoBase();
    const mock = mockSql([p]);
    let posts = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") {
          posts++;
          return Promise.resolve(respostaJson(status, { errors: [{ code: "erro_temp" }] }));
        }
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      },
    });
    assertEquals(res.status, 200);
    assertEquals(posts, 1);
    assertEquals(mock.conclusoes[0].resultado, "incerto");
  }

  // Timeout no POST
  {
    const p = pedidoBase();
    const mock = mockSql([p]);
    let posts = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") {
          posts++;
          return Promise.reject(new DOMException("timeout", "TimeoutError"));
        }
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      },
    });
    assertEquals(res.status, 200);
    assertEquals(posts, 1);
    assertEquals(mock.conclusoes[0].resultado, "incerto");
  }
});

Deno.test("consulta de pedido incerto (+15/+45/+120s): zero POST; encontra igual -> confirma; divergente -> revisao_manual; vazia -> incerto", async () => {
  // 1) Consulta encontra cobrança igual -> confirma sem nenhum POST
  {
    const p = pedidoBase({ acao: "consultar", tentativas_consulta: 1 });
    const mock = mockSql([p]);
    let posts = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") posts++;
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [cobrancaAsaasJson(p)] }));
      },
    });
    assertEquals(res.status, 200);
    assertEquals(posts, 0);
    assertEquals(mock.conclusoes[0].resultado, "confirmado");
  }

  // 2) Consulta encontra cobrança divergente (valor diferente) -> revisao_manual
  {
    const p = pedidoBase({ acao: "consultar", tentativas_consulta: 1 });
    const mock = mockSql([p]);
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: () =>
        Promise.resolve(
          respostaJson(200, {
            hasMore: false,
            data: [cobrancaAsaasJson(p, { value: 999.99 })],
          }),
        ),
    });
    assertEquals(res.status, 200);
    assertEquals(mock.conclusoes[0].resultado, "revisao_manual");
  }

  // 3) Consulta retorna vazia -> permanece incerto (DB controla +15/+45/+120s -> revisao_manual)
  {
    const p = pedidoBase({ acao: "consultar", tentativas_consulta: 2 });
    const mock = mockSql([p]);
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: () => Promise.resolve(respostaJson(200, { hasMore: false, data: [] })),
    });
    assertEquals(res.status, 200);
    assertEquals(mock.conclusoes[0].resultado, "incerto");
  }
});

Deno.test("recusa definitiva 400/422: consulta confirma vazia -> recusado (libera posição e agenda)", async () => {
  for (const status of [400, 422]) {
    const p = pedidoBase();
    const mock = mockSql([p]);
    let gets = 0;
    let posts = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") {
          posts++;
          return Promise.resolve(
            respostaJson(status, { errors: [{ code: "invalid_customer", description: "CPF 123.456.789-00 inválido" }] }),
          );
        }
        gets++;
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      },
    });
    assertEquals(res.status, 200);
    assertEquals(posts, 1);
    assertEquals(gets, 2); // 1 GET antes do POST + 1 GET obrigatório após a recusa
    assertEquals(mock.conclusoes[0].resultado, "recusado");
    assertEquals(mock.conclusoes[0].dados.http, status);
    assertEquals(mock.conclusoes[0].dados.motivo, "invalid_customer");
  }
});

Deno.test("recusa 400 com cobrança encontrada na consulta: adota igual (não libera) e manda divergente para revisao_manual", async () => {
  // 1) Encontra igual -> adota (confirmado)
  {
    const p = pedidoBase();
    const mock = mockSql([p]);
    let gets = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") {
          return Promise.resolve(respostaJson(400, { errors: [{ code: "duplicate_request" }] }));
        }
        gets++;
        // 1º GET antes do POST: vazio; 2º GET após recusa: cobrança apareceu
        return Promise.resolve(
          respostaJson(200, { hasMore: false, data: gets === 1 ? [] : [cobrancaAsaasJson(p)] }),
        );
      },
    });
    assertEquals(res.status, 200);
    assertEquals(mock.conclusoes[0].resultado, "confirmado");
    assertEquals(mock.conclusoes[0].dados.motivo, "adotada_pos_recusa");
  }

  // 2) Encontra divergente -> revisao_manual (não libera)
  {
    const p = pedidoBase();
    const mock = mockSql([p]);
    let gets = 0;
    const res = await handler(reqPost(), {
      lerEnv: envLigado(),
      sqlClient: mock.client,
      fetch: (_input, init) => {
        if ((init?.method ?? "GET") === "POST") {
          return Promise.resolve(respostaJson(400, { errors: [{ code: "invalid_value" }] }));
        }
        gets++;
        return Promise.resolve(
          respostaJson(200, {
            hasMore: false,
            data: gets === 1 ? [] : [cobrancaAsaasJson(p, { value: 500.00 })],
          }),
        );
      },
    });
    assertEquals(res.status, 200);
    assertEquals(mock.conclusoes[0].resultado, "revisao_manual");
    assertEquals(mock.conclusoes[0].dados.motivo, "divergente_pos_recusa");
  }
});

Deno.test("recusa 400 cuja consulta pós-recusa falha: NÃO libera, vira incerto", async () => {
  const p = pedidoBase();
  const mock = mockSql([p]);
  let gets = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (_input, init) => {
      if ((init?.method ?? "GET") === "POST") {
        return Promise.resolve(respostaJson(400, { errors: [{ code: "invalid_object" }] }));
      }
      gets++;
      if (gets === 1) return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      return Promise.resolve(respostaJson(503, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(mock.conclusoes[0].resultado, "incerto");
  assertEquals(mock.conclusoes[0].dados.motivo, "consulta_pos_recusa_falhou");
});

Deno.test("401/403 no 1º de 3 pedidos para a fila imediatamente e os outros 2 seguem pendentes sem reivindicação", async () => {
  const p1 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000001" });
  const p2 = pedidoBase({
    pedido_id: "96000000-0000-4000-8000-000000000002",
    cobranca_id: "96000000-0000-4000-8000-000000000012",
    referencia_externa: "96000000-0000-4000-8000-000000000012",
  });
  const p3 = pedidoBase({
    pedido_id: "96000000-0000-4000-8000-000000000003",
    cobranca_id: "96000000-0000-4000-8000-000000000013",
    referencia_externa: "96000000-0000-4000-8000-000000000013",
  });
  const mock = mockSql([p1, p2, p3]);
  let posts = 0;
  let gets = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (_input, init) => {
      if ((init?.method ?? "GET") === "POST") {
        posts++;
        return Promise.resolve(respostaJson(401, { errors: [{ code: "unauthorized" }] }));
      }
      gets++;
      // 1º GET antes do POST ok, 2º GET após 401 confirma vazia
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.processados, 1);
  assertEquals(mock.getReivindicacoes(), 1); // Só reivindicou o 1º!
  assertEquals(mock.restantesPendentes(), 2); // Os outros 2 seguem pendentes!
  assertEquals(posts, 1);
  assertEquals(gets, 2);
  assertEquals(mock.conclusoes.length, 1);
  assertEquals(mock.conclusoes[0].resultado, "credencial_recusada");
  assertEquals(mock.conclusoes[0].dados.pausarEnvios, true);
});

Deno.test("interruptor de geração (ASAAS_GERACAO_LIGADA) nasce desligado mesmo com ASAAS_LIGADO=sim e processamento ligado", async () => {
  const mock = mockSql([pedidoBase()]);
  let chamadasFetch = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado({ ASAAS_GERACAO_LIGADA: "nao", ASAAS_PROCESSAMENTO_LIGADO: "sim" }),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, desligado: true, processados: 0 });
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.getReivindicacoes(), 0);
});

Deno.test("divergente: cobrança com billingType diferente de PIX vai para revisao_manual na consulta e no criar", async () => {
  const pConsulta = pedidoBase({ acao: "consultar" });
  const m1 = mockSql([pConsulta]);
  const r1 = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: m1.client,
    fetch: () => Promise.resolve(respostaJson(200, { hasMore: false, data: [cobrancaAsaasJson(pConsulta, { billingType: "BOLETO" })] })),
  });
  assertEquals(r1.status, 200);
  assertEquals(m1.conclusoes[0].resultado, "revisao_manual");
  assertEquals(m1.conclusoes[0].dados.motivo, "divergente_consulta");

  const pCriar = pedidoBase({ acao: "criar" });
  const m2 = mockSql([pCriar]);
  const r2 = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: m2.client,
    fetch: (_input, init) =>
      Promise.resolve(
        (init?.method ?? "GET") === "POST"
          ? respostaJson(200, cobrancaAsaasJson(pCriar, { billingType: "CREDIT_CARD" }))
          : respostaJson(200, { hasMore: false, data: [] }),
      ),
  });
  assertEquals(r2.status, 200);
  assertEquals(m2.conclusoes[0].resultado, "revisao_manual");
  assertEquals(m2.conclusoes[0].dados.motivo, "divergente");
});

Deno.test("401 no GET pré-POST para a fila sem enviar POST", async () => {
  const p1 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000021" });
  const p2 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000022" });
  const mock = mockSql([p1, p2]);
  let posts = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (_input, init) => {
      if ((init?.method ?? "GET") === "POST") {
        posts++;
        return Promise.resolve(respostaJson(200, cobrancaAsaasJson(p1)));
      }
      return Promise.resolve(respostaJson(401, { errors: [{ code: "unauthorized" }] }));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(posts, 0);
  assertEquals(mock.getReivindicacoes(), 1);
  assertEquals(mock.restantesPendentes(), 1);
  // Sem prova do GET de confirmação (que também devolve 401), o pedido fica `incerto`
  // com `pausarEnvios: true` para parar a fila sem liberar a reserva sem evidência.
  assertEquals(mock.conclusoes[0].resultado, "incerto");
  assertEquals(mock.conclusoes[0].dados.motivo, "consulta_pos_recusa_falhou");
  assertEquals(mock.conclusoes[0].dados.pausarEnvios, true);
});

Deno.test("pós-POST 400 + GET 401 persiste pausa e interrompe lote (#753)", async () => {
  const p1 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000031" });
  const p2 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000032" });
  const mock = mockSql([p1, p2]);
  let gets = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (_input, init) => {
      if ((init?.method ?? "GET") === "POST") {
        return Promise.resolve(respostaJson(400, { errors: [{ code: "invalid_action" }] }));
      }
      gets++;
      if (gets === 1) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
      }
      return Promise.resolve(respostaJson(401, { errors: [{ code: "unauthorized" }] }));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(mock.getReivindicacoes(), 1);
  assertEquals(mock.restantesPendentes(), 1);
  assertEquals(mock.conclusoes[0].resultado, "incerto");
  assertEquals(mock.conclusoes[0].dados.pausarEnvios, true);
});

Deno.test("falha ao persistir pausa 401/403 interrompe lote (#753)", async () => {
  const p1 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000033" });
  const p2 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000034" });
  let reivindicacoes = 0;
  const fila = [p1, p2];
  const client: SqlClient = {
    reivindicarProximoPedido: () => {
      const next = fila.shift() ?? null;
      if (next) reivindicacoes++;
      return Promise.resolve(next);
    },
    concluirPedido: () => Promise.reject(new Error("db_indisponivel")),
  };
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: client,
    fetch: () => Promise.resolve(respostaJson(401, { errors: [{ code: "unauthorized" }] })),
  });
  assertEquals(res.status, 200);
  assertEquals(reivindicacoes, 1);
  assertEquals(fila.length, 1);
});

Deno.test("emissora divergente no pedido é rejeitada antes do 1º GET/POST (#753)", async () => {
  const p1 = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000035", conta_emissora_id: "wal_outra" });
  const mock = mockSql([p1]);
  let chamadasFetch = 0;
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      chamadasFetch++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  assertEquals(chamadasFetch, 0);
  assertEquals(mock.conclusoes[0].resultado, "revisao_manual");
  assertEquals(mock.conclusoes[0].dados.motivo, "emissora_divergente");
});

Deno.test("D1: emissora NULL ou vínculo ausente/divergente impedem GET/POST (#753)", async () => {
  const pNull = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000036", conta_emissora_id: null });
  const mNull = mockSql([pNull]);
  let fetchNull = 0;
  const rNull = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mNull.client,
    fetch: () => {
      fetchNull++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(rNull.status, 200);
  assertEquals(fetchNull, 0);
  assertEquals(mNull.conclusoes[0].resultado, "revisao_manual");
  assertEquals(mNull.conclusoes[0].dados.motivo, "emissora_divergente");

  const mVinculo = mockSql([pedidoBase()]);
  let fetchVinculo = 0;
  const rVinculo = await handler(reqPost(), {
    lerEnv: envLigado({ ASAAS_CHAVE_EMISSORA_VINCULO: "wal_outra" }),
    sqlClient: mVinculo.client,
    fetch: () => {
      fetchVinculo++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(rVinculo.status, 200);
  assertEquals(await rVinculo.json(), { ok: true, desligado: true, processados: 0 });
  assertEquals(fetchVinculo, 0);
  assertEquals(mVinculo.getReivindicacoes(), 0);
});

Deno.test("D2: GET pré-POST 500 vira nao_enviado (0 POST) e POST timeout vira incerto (1 POST) (#753)", async () => {
  const pNaoEnv = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000037" });
  const mNaoEnv = mockSql([pNaoEnv]);
  let posts1 = 0;
  await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mNaoEnv.client,
    fetch: (_u, init) => {
      if ((init?.method ?? "GET") === "POST") posts1++;
      return Promise.resolve(respostaJson(500, {}));
    },
  });
  assertEquals(posts1, 0);
  assertEquals(mNaoEnv.conclusoes[0].resultado, "nao_enviado");
  assertEquals(mNaoEnv.conclusoes[0].dados.http, null);

  const pIncerto = pedidoBase({ pedido_id: "96000000-0000-4000-8000-000000000038" });
  const mIncerto = mockSql([pIncerto]);
  let posts2 = 0;
  await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mIncerto.client,
    fetch: (_u, init) => {
      if ((init?.method ?? "GET") === "POST") {
        posts2++;
        return Promise.resolve(respostaJson(504, {}));
      }
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
    },
  });
  assertEquals(posts2, 1);
  assertEquals(mIncerto.conclusoes[0].resultado, "incerto");
});
