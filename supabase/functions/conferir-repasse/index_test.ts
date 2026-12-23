import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type AplicacaoGarantia,
  classificarMotivoGarantia,
  type CobrancaParaRepasse,
  handler,
  normalizarDataHoraGarantia,
  type SqlClient,
} from "./index.ts";

const SEGREDO = "segredo-repasse-teste-123";
const EMISSORA = "emissora_1";
const CARTEIRA = "wal_emissora_1";

function envLigado(extra: Record<string, string | undefined> = {}) {
  const base: Record<string, string | undefined> = {
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_PROCESSAMENTO_LIGADO: "sim",
    ASAAS_AMBIENTE: "sandbox",
    ASAAS_CHAVE_EMISSORA: "$aact_hmlg_teste_emissora",
    ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_teste_principal",
    ASAAS_CONTA_EMISSORA_ID: EMISSORA,
    ASAAS_CARTEIRA_EMISSORA_ID: CARTEIRA,
    ...extra,
  };
  return (nome: string) => base[nome];
}

function reqPost(corpo?: Record<string, unknown>, segredo = SEGREDO): Request {
  return new Request("http://localhost/conferir-repasse", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "x-agendador-secret": segredo,
    },
    body: corpo ? JSON.stringify(corpo) : "",
  });
}

function respostaJson(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function cobrancaBase(n: number): CobrancaParaRepasse {
  return {
    cobranca_id: `99500000-0000-4000-8000-${String(n).padStart(12, "0")}`,
    provedor_cobranca_id: `pay_${n}`,
    conta_emissora_id: EMISSORA,
  };
}

function mockSql(cobrancas: CobrancaParaRepasse[]) {
  const aplicacoes: AplicacaoGarantia[] = [];
  const credenciaisRecusadas: number[] = [];
  const carteirasAnotadas: { conta: string; motivo: string | null }[] = [];
  let reivindicacoes = 0;

  const client: SqlClient = {
    reivindicar: (_conta, limite) => {
      reivindicacoes++;
      return Promise.resolve(cobrancas.slice(0, limite));
    },
    aplicar: (params) => {
      aplicacoes.push(params);
      const mapa: Record<string, string> = {
        active: "bloqueado",
        done: "livre",
        ausente_404: "desconhecido",
        desconhecido: "desconhecido",
        consulta_falhou: "bloqueado",
      };
      return Promise.resolve(mapa[params.resultado] ?? params.resultado);
    },
    recusarCredencial: (http) => {
      credenciaisRecusadas.push(http);
      return Promise.resolve();
    },
    anotarCarteira: (conta, motivo) => {
      carteirasAnotadas.push({ conta, motivo });
      return Promise.resolve();
    },
  };

  return {
    client,
    aplicacoes,
    credenciaisRecusadas,
    carteirasAnotadas,
    getReivindicacoes: () => reivindicacoes,
  };
}

Deno.test("desligada por padrão: sem ASAAS_LIGADO, ASAAS_PROCESSAMENTO_LIGADO ou carteira faz zero chamadas", async () => {
  for (
    const override of [
      { ASAAS_LIGADO: undefined },
      { ASAAS_PROCESSAMENTO_LIGADO: undefined },
      { ASAAS_CARTEIRA_EMISSORA_ID: undefined },
      { ASAAS_CONTA_EMISSORA_ID: undefined },
    ]
  ) {
    let fetchChamado = false;
    const mock = mockSql([cobrancaBase(1)]);
    const res = await handler(reqPost(), {
      lerEnv: envLigado(override),
      sqlClient: mock.client,
      fetch: () => {
        fetchChamado = true;
        return Promise.resolve(respostaJson(200, {}));
      },
    });
    assertEquals(res.status, 200);
    const body = await res.json();
    assertEquals(body.desligado, true);
    assertEquals(body.consultadas, 0);
    assertEquals(fetchChamado, false);
    assertEquals(mock.getReivindicacoes(), 0);
  }
});

Deno.test("recusa método != POST com 405 e segredo inválido com 401", async () => {
  const rGet = await handler(new Request("http://localhost/conferir-repasse", { method: "GET" }), {
    lerEnv: envLigado(),
  });
  assertEquals(rGet.status, 405);

  const r401 = await handler(reqPost(undefined, "errado"), { lerEnv: envLigado() });
  assertEquals(r401.status, 401);
});

Deno.test("sem cobranças elegíveis não gasta nenhum GET (nem wallets)", async () => {
  let chamadasHttp = 0;
  const mock = mockSql([]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: () => {
      chamadasHttp++;
      return Promise.resolve(respostaJson(200, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.consultadas, 0);
  assertEquals(chamadasHttp, 0);
});

Deno.test("carteira de outra conta para a rodada antes do 1º GET de garantia e solta reservas", async () => {
  const urls: string[] = [];
  const mock = mockSql([cobrancaBase(1), cobrancaBase(2)]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      urls.push(String(input));
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: "wal_outra" }] }));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.consultadas, 0);
  assertEquals(body.semLeitura, "chave_de_outra_conta");
  assertEquals(urls.length, 1);
  assertEquals(mock.carteirasAnotadas, [{ conta: EMISSORA, motivo: "chave_de_outra_conta" }]);
  assertEquals(mock.aplicacoes.map((a) => a.resultado), ["consulta_falhou", "consulta_falhou"]);
});

Deno.test("somente GET no provedor: classifica ACTIVE, DONE (EXPIRED/FINISHED/livre), 404 e desconhecido", async () => {
  const metodos: string[] = [];
  const mock = mockSql([cobrancaBase(1), cobrancaBase(2), cobrancaBase(3), cobrancaBase(4), cobrancaBase(5)]);
  const res = await handler(reqPost({ limite: 5 }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input, init) => {
      metodos.push(init?.method ?? "GET");
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      if (url.includes("pay_1/escrow")) {
        return Promise.resolve(
          respostaJson(200, {
            id: "esc_1",
            status: "ACTIVE",
            expirationDate: "2026-12-25 12:00:00",
          }),
        );
      }
      if (url.includes("pay_2/escrow")) {
        return Promise.resolve(
          respostaJson(200, {
            id: "esc_2",
            status: "DONE",
            expirationDate: "2026-12-25",
            finishDate: "2026-12-25 12:01:00",
            finishReason: "EXPIRED",
          }),
        );
      }
      if (url.includes("pay_3/escrow")) {
        return Promise.resolve(
          respostaJson(200, {
            id: "esc_3",
            status: "DONE",
            finishReason: "Texto livre com Joao Silva",
          }),
        );
      }
      if (url.includes("pay_4/escrow")) {
        return Promise.resolve(respostaJson(404, { errors: [{ code: "not_found" }] }));
      }
      return Promise.resolve(
        respostaJson(200, {
          id: "esc_5",
          status: "STATUS_FUTURO",
        }),
      );
    },
  });

  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.consultadas, 5);
  assertEquals(metodos.every((m) => m === "GET"), true);
  assertEquals(mock.carteirasAnotadas, [{ conta: EMISSORA, motivo: null }]);

  assertEquals(mock.aplicacoes[0], {
    cobrancaId: cobrancaBase(1).cobranca_id,
    resultado: "active",
    garantiaId: "esc_1",
    garantiaVenceEm: "2026-12-25T15:00:00.000Z",
  });
  assertEquals(mock.aplicacoes[1], {
    cobrancaId: cobrancaBase(2).cobranca_id,
    resultado: "done",
    garantiaId: "esc_2",
    garantiaVenceEm: "2026-12-25T03:00:00.000Z",
    encerradaEm: "2026-12-25T15:01:00.000Z",
    motivoGarantia: "garantia_expirada",
  });
  assertEquals(mock.aplicacoes[2].resultado, "done");
  assertEquals(mock.aplicacoes[2].motivoGarantia, "garantia_encerrada_outro_motivo");
  assertEquals(mock.aplicacoes[3], {
    cobrancaId: cobrancaBase(4).cobranca_id,
    resultado: "ausente_404",
  });
  assertEquals(mock.aplicacoes[4].resultado, "desconhecido");
});

Deno.test("401 na consulta da garantia recusa credencial, para imediatamente e solta o restante", async () => {
  let chamadasEscrow = 0;
  const mock = mockSql([cobrancaBase(1), cobrancaBase(2), cobrancaBase(3)]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      chamadasEscrow++;
      return Promise.resolve(respostaJson(401, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.consultadas, 1);
  assertEquals(chamadasEscrow, 1);
  assertEquals(mock.credenciaisRecusadas, [401]);
  assertEquals(mock.aplicacoes.map((a) => a.resultado), [
    "consulta_falhou",
    "consulta_falhou",
    "consulta_falhou",
  ]);
});

Deno.test("3 falhas seguidas (503) param a rodada; resposta boa zera a contagem", async () => {
  let chamadasEscrow = 0;
  const mock = mockSql([
    cobrancaBase(1),
    cobrancaBase(2),
    cobrancaBase(3),
    cobrancaBase(4),
    cobrancaBase(5),
    cobrancaBase(6),
    cobrancaBase(7),
  ]);
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      chamadasEscrow++;
      // 1=503, 2=503, 3=200 (zera!), 4=503, 5=503, 6=503 (para antes da 7!)
      if (chamadasEscrow === 3) {
        return Promise.resolve(respostaJson(200, { id: "esc_3", status: "ACTIVE" }));
      }
      return Promise.resolve(respostaJson(503, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.consultadas, 6);
  assertEquals(chamadasEscrow, 6);
  assertEquals(mock.aplicacoes.length, 7);
  assertEquals(mock.aplicacoes[6].resultado, "consulta_falhou");
});

Deno.test("normalizarDataHoraGarantia e classificarMotivoGarantia rejeitam lixo e nunca vazam texto livre", () => {
  assertEquals(normalizarDataHoraGarantia("2026-12-25"), "2026-12-25T03:00:00.000Z");
  assertEquals(normalizarDataHoraGarantia("2026-12-25 12:00:00"), "2026-12-25T15:00:00.000Z");
  assertEquals(normalizarDataHoraGarantia("2026-02-30"), null);
  assertEquals(normalizarDataHoraGarantia("invalido"), null);
  assertEquals(normalizarDataHoraGarantia(null), null);

  assertEquals(classificarMotivoGarantia("EXPIRED"), "garantia_expirada");
  assertEquals(classificarMotivoGarantia("FINISHED"), "garantia_encerrada");
  assertEquals(classificarMotivoGarantia("MANUALLY_FINISHED"), "garantia_encerrada");
  assertEquals(classificarMotivoGarantia("Maria Silva pediu"), "garantia_encerrada_outro_motivo");
  assertEquals(classificarMotivoGarantia(null), "garantia_encerrada_outro_motivo");
});
