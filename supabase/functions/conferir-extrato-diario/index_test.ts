import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  diasPadraoBrasilia,
  handler,
  type LinhaExtratoSanitizada,
  type MotivoFalhaConferencia,
  sanitizarLinhaExtrato,
  type SqlClient,
} from "./index.ts";
import type { ClienteAsaas } from "../_compartilhado/asaas.ts";

const SEGREDO = "segredo-extrato-teste-123";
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
  return new Request("http://localhost/conferir-extrato-diario", {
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

function mockSql() {
  const conferidos: { conta: string; dia: string; linhas: LinhaExtratoSanitizada[] }[] = [];
  const falhas: { conta: string; dia: string; motivo: MotivoFalhaConferencia }[] = [];
  const credenciais: number[] = [];
  const carteiras: { conta: string; motivo: string | null }[] = [];

  const client: SqlClient = {
    conferirDia: (conta, dia, linhas) => {
      conferidos.push({ conta, dia, linhas });
      return Promise.resolve({
        dia,
        linhas_total: linhas.length,
        linhas_novas: linhas.length,
        diferencas_novas: 0,
        alertas_novos: 0,
      });
    },
    registrarFalhaDia: (conta, dia, motivo) => {
      falhas.push({ conta, dia, motivo });
      return Promise.resolve();
    },
    recusarCredencial: (http) => {
      credenciais.push(http);
      return Promise.resolve();
    },
    anotarCarteira: (conta, motivo) => {
      carteiras.push({ conta, motivo });
      return Promise.resolve();
    },
  };

  return { client, conferidos, falhas, credenciais, carteiras };
}

Deno.test("desligada por padrão: sem ASAAS_LIGADO, ASAAS_PROCESSAMENTO_LIGADO ou carteira faz zero chamadas", async () => {
  for (
    const override of [
      { ASAAS_LIGADO: undefined },
      { ASAAS_PROCESSAMENTO_LIGADO: undefined },
      { ASAAS_CONTA_EMISSORA_ID: undefined },
      { ASAAS_CARTEIRA_EMISSORA_ID: undefined },
    ]
  ) {
    let fetchChamado = false;
    const mock = mockSql();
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
    assertEquals(body.dias_conferidos, 0);
    assertEquals(fetchChamado, false);
    assertEquals(mock.conferidos.length, 0);
  }
});

Deno.test("recusa método != POST (405), segredo inválido (401) e dias inválidos (400)", async () => {
  const rGet = await handler(new Request("http://localhost/conferir-extrato-diario", { method: "GET" }), {
    lerEnv: envLigado(),
  });
  assertEquals(rGet.status, 405);

  const r401 = await handler(reqPost(undefined, "errado"), { lerEnv: envLigado() });
  assertEquals(r401.status, 401);

  const r400 = await handler(reqPost({ dias: ["2026-02-30"] }), {
    lerEnv: envLigado(),
    sqlClient: mockSql().client,
  });
  assertEquals(r400.status, 400);
});

Deno.test("carteira de outra conta bloqueia antes do 1º GET de extrato e marca dias como pendentes", async () => {
  const urls: string[] = [];
  const mock = mockSql();
  const res = await handler(reqPost({ dias: ["2026-12-20", "2026-12-21"] }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      urls.push(String(input));
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: "wal_errada" }] }));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.dias_conferidos, 0);
  assertEquals(body.semLeitura, "chave_de_outra_conta");
  assertEquals(urls.length, 1);
  assertEquals(mock.carteiras, [{ conta: EMISSORA, motivo: "chave_de_outra_conta" }]);
  assertEquals(mock.falhas, [
    { conta: EMISSORA, dia: "2026-12-21", motivo: "chave_de_outra_conta" },
    { conta: EMISSORA, dia: "2026-12-20", motivo: "chave_de_outra_conta" },
  ]);
});

Deno.test("revê D-2, D-1 e D em Brasília, só GET, e descarta descrição do extrato", async () => {
  const metodos: string[] = [];
  const mock = mockSql();
  // 2026-12-22T22:00:00-03:00 -> 2026-12-23T01:00:00Z -> D em Brasília é 2026-12-22!
  const agora = () => new Date("2026-12-23T01:00:00Z");
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    agora,
    fetch: (input, init) => {
      metodos.push(init?.method ?? "GET");
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      return Promise.resolve(
        respostaJson(200, {
          hasMore: false,
          data: [
            {
              id: "ftn_1",
              type: "PAYMENT_CUSTODY_BLOCK",
              value: -12.01,
              date: "2026-12-20",
              description: "Bloqueio de garantia fatura nr. 123456 de Joao Silva CPF 123.456.789-00",
            },
          ],
        }),
      );
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.dias_conferidos, 3);
  assertEquals(metodos.every((m) => m === "GET"), true);
  assertEquals(mock.conferidos.map((c) => c.dia), ["2026-12-22", "2026-12-21", "2026-12-20"]);
  assertEquals(mock.conferidos[0].linhas[0], {
    id: "ftn_1",
    tipo: "PAYMENT_CUSTODY_BLOCK",
    valor_centavos: -1201,
    data: "2026-12-20",
    cobranca_id: null,
    fatura: "123456",
  });
  // Nenhuma descrição ou nome de pessoa no objeto enviado ao SQL.
  assertEquals(JSON.stringify(mock.conferidos).includes("Joao"), false);
});

Deno.test("extrato falhou (503) deixa dia pendente sem gravar parcial; 401 para imediatamente", async () => {
  const mock = mockSql();
  let n = 0;
  const res = await handler(reqPost({ dias: ["2026-12-20", "2026-12-21", "2026-12-22"] }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    fetch: (input) => {
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      n++;
      if (n === 1) return Promise.resolve(respostaJson(503, {}));
      return Promise.resolve(respostaJson(401, {}));
    },
  });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.dias_conferidos, 0);
  assertEquals(body.pendentes, ["2026-12-22", "2026-12-21"]);
  assertEquals(mock.credenciais, [401]);
  assertEquals(mock.falhas, [
    { conta: EMISSORA, dia: "2026-12-22", motivo: "extrato_falhou" },
    { conta: EMISSORA, dia: "2026-12-21", motivo: "credencial_recusada" },
  ]);
  // Não chamou o 3º dia após 401.
  assertEquals(n, 2);
});

Deno.test("pagamento 23:59 em D-2 com recebimento em D-1: grava D e D-1 antes de conferir D-2", async () => {
  const linhasGravadas = new Set<string>();
  const diasConcluidos = new Set<string>();
  const ordem: string[] = [];
  let diferencasD2 = -1;

  const sqlClient: SqlClient = {
    conferirDia: (_conta, dia, linhas) => {
      ordem.push(dia);
      for (const l of linhas) {
        if (l.tipo === "PAYMENT_RECEIVED" && l.cobranca_id) {
          linhasGravadas.add(l.cobranca_id);
        }
      }
      diasConcluidos.add(dia);
      let difs = 0;
      if (dia === "2026-12-20") {
        // Quando D-2 é conferido, D-1 já deve estar concluído e com pay_2359 gravada.
        if (diasConcluidos.has("2026-12-21") && !linhasGravadas.has("pay_2359")) {
          difs = 1;
        }
        diferencasD2 = difs;
      }
      return Promise.resolve({
        dia,
        linhas_total: linhas.length,
        linhas_novas: linhas.length,
        diferencas_novas: difs,
        alertas_novos: difs,
      });
    },
    registrarFalhaDia: () => Promise.resolve(),
    recusarCredencial: () => Promise.resolve(),
    anotarCarteira: () => Promise.resolve(),
  };

  // 2026-12-22T22:00:00-03:00 -> D=2026-12-22, D-1=2026-12-21, D-2=2026-12-20
  const res = await handler(reqPost(), {
    lerEnv: envLigado(),
    sqlClient,
    agora: () => new Date("2026-12-23T01:00:00Z"),
    fetch: (input) => {
      const url = String(input);
      if (url.endsWith("/wallets/")) {
        return Promise.resolve(respostaJson(200, { hasMore: false, data: [{ id: CARTEIRA }] }));
      }
      if (url.includes("startDate=2026-12-21")) {
        return Promise.resolve(
          respostaJson(200, {
            hasMore: false,
            data: [
              {
                id: "ftn_2359_d1",
                type: "PAYMENT_RECEIVED",
                value: 134.88,
                date: "2026-12-21",
                paymentId: "pay_2359",
              },
            ],
          }),
        );
      }
      return Promise.resolve(respostaJson(200, { hasMore: false, data: [] }));
    },
  });

  assertEquals(res.status, 200);
  assertEquals(ordem, ["2026-12-22", "2026-12-21", "2026-12-20"]);
  assertEquals(diferencasD2, 0);
});

function clienteComExtratoVazio(): ClienteAsaas {
  return {
    consultarCarteiras: () => Promise.resolve({ tipo: "ok", valor: [CARTEIRA] }),
    consultarExtrato: () => Promise.resolve({ tipo: "ok", valor: [] }),
  } as unknown as ClienteAsaas;
}

Deno.test("banco recusa um dia: os outros são conferidos e o dia fica pendente com motivo próprio", async () => {
  const mock = mockSql();
  const original = mock.client.conferirDia;
  mock.client.conferirDia = (conta, dia, linhas) =>
    dia === "2026-12-21" ? Promise.reject(new Error("linha recusada: dado do extrato")) : original(conta, dia, linhas);

  const res = await handler(reqPost({ dias: ["2026-12-20", "2026-12-21", "2026-12-22"] }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    clienteAsaas: clienteComExtratoVazio(),
  });

  assertEquals(res.status, 200);
  const texto = await res.text();
  assertEquals(texto.includes("linha recusada"), false);
  assertEquals(JSON.parse(texto).pendentes, ["2026-12-21"]);
  assertEquals(mock.conferidos.map((c) => c.dia), ["2026-12-22", "2026-12-20"]);
  assertEquals(mock.falhas, [{ conta: EMISSORA, dia: "2026-12-21", motivo: "gravacao_falhou" }]);
});

Deno.test("nem a pendência grava: termina em 500 e ainda confere os outros dias", async () => {
  const mock = mockSql();
  const original = mock.client.conferirDia;
  mock.client.conferirDia = (conta, dia, linhas) =>
    dia === "2026-12-22" ? Promise.reject(new Error("banco")) : original(conta, dia, linhas);
  mock.client.registrarFalhaDia = () => Promise.reject(new Error("banco"));

  const res = await handler(reqPost({ dias: ["2026-12-21", "2026-12-22"] }), {
    lerEnv: envLigado(),
    sqlClient: mock.client,
    clienteAsaas: clienteComExtratoVazio(),
  });

  assertEquals(res.status, 500);
  const corpo = await res.json();
  assertEquals(corpo.erro, "falha_sem_registro");
  assertEquals(corpo.semRegistro, ["2026-12-22"]);
  assertEquals(mock.conferidos.map((c) => c.dia), ["2026-12-21"]);
});

Deno.test("diasPadraoBrasilia e sanitizarLinhaExtrato", () => {
  assertEquals(diasPadraoBrasilia(new Date("2026-12-23T01:30:00Z")), [
    "2026-12-22",
    "2026-12-21",
    "2026-12-20",
  ]);
  assertEquals(
    sanitizarLinhaExtrato({
      id: "ftn_x",
      tipo: "payment_fee",
      valorCentavos: -199,
      data: "2026-12-22",
      cobrancaId: "pay_1",
      splitId: null,
      fatura: "987",
    }),
    {
      id: "ftn_x",
      tipo: "PAYMENT_FEE",
      valor_centavos: -199,
      data: "2026-12-22",
      cobranca_id: "pay_1",
      fatura: "987",
    },
  );
});
