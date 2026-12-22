// Testes unitários (mock) da Edge Function webhook-asaas (PR-09a).
// Cobre F-WH1 (duplicata), F-WH2 (fora de ordem), F-WH3 (atrasado), F-WH4 (token inválido/ausente),
// desligamento fail-closed, sanitização (sem CPF/nome/descrição) e erro de banco (500 para retry).

import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type AvisoAsaasNormalizado,
  converterValorParaCentavos,
  extrairAvisoAsaas,
  handler,
} from "./index.ts";

const TOKEN_SINTETICO = "whsec_teste_sintetico_nao_real_999";

function criarEnv(token: string | null = TOKEN_SINTETICO) {
  return (chave: string) => (chave === "ASAAS_WEBHOOK_TOKEN" ? (token ?? undefined) : undefined);
}

function criarRequisicao(
  corpo: unknown,
  opcoes: { method?: string; token?: string | null } = {},
): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (opcoes.token !== null) {
    headers.set("asaas-access-token", opcoes.token ?? TOKEN_SINTETICO);
  }
  return new Request("https://local.invalid/functions/v1/webhook-asaas", {
    method: opcoes.method ?? "POST",
    headers,
    body: typeof corpo === "string" ? corpo : JSON.stringify(corpo),
  });
}

Deno.test("desligado por padrão: sem ASAAS_WEBHOOK_TOKEN recusa com 503 e não grava", async () => {
  let gravou = 0;
  const resp = await handler(
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED" }),
    {
      env: criarEnv(null),
      registrarAviso: () => {
        gravou++;
        return Promise.resolve(true);
      },
    },
  );
  assertEquals(resp.status, 503);
  assertEquals(gravou, 0);
});

Deno.test("F-WH4: sem header asaas-access-token retorna 401, sem gravar e sem vazar token", async () => {
  let gravou = 0;
  const resp = await handler(
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED" }, { token: null }),
    {
      env: criarEnv(),
      registrarAviso: () => {
        gravou++;
        return Promise.resolve(true);
      },
    },
  );
  const texto = await resp.text();
  assertEquals(resp.status, 401);
  assertEquals(gravou, 0);
  assertEquals(texto.includes(TOKEN_SINTETICO), false);
});

Deno.test("F-WH4: header asaas-access-token incorreto retorna 401, sem gravar e sem vazar token", async () => {
  let gravou = 0;
  const resp = await handler(
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED" }, { token: "token_errado" }),
    {
      env: criarEnv(),
      registrarAviso: () => {
        gravou++;
        return Promise.resolve(true);
      },
    },
  );
  const texto = await resp.text();
  assertEquals(resp.status, 401);
  assertEquals(gravou, 0);
  assertEquals(texto.includes(TOKEN_SINTETICO), false);
});

Deno.test("método GET retorna 405 sem gravar", async () => {
  let gravou = 0;
  const resp = await handler(
    new Request("https://local.invalid/functions/v1/webhook-asaas", { method: "GET" }),
    {
      env: criarEnv(),
      registrarAviso: () => {
        gravou++;
        return Promise.resolve(true);
      },
    },
  );
  assertEquals(resp.status, 405);
  assertEquals(gravou, 0);
});

Deno.test("F-WH1: mesmo evento entregue 3 vezes retorna 200 e grava apenas uma linha", async () => {
  const recebidos = new Map<string, AvisoAsaasNormalizado>();
  const deps = {
    env: criarEnv(),
    registrarAviso: (aviso: AvisoAsaasNormalizado) => {
      const chave = `${aviso.provedor}:${aviso.provedorEventoId}`;
      if (recebidos.has(chave)) return Promise.resolve(false);
      recebidos.set(chave, aviso);
      return Promise.resolve(true);
    },
  };

  const payload = {
    id: "evt_dup_001",
    event: "PAYMENT_RECEIVED",
    dateCreated: "2026-12-21 19:30:00",
    payment: {
      id: "pay_001",
      customer: "cus_pessoal_ignorar",
      description: "Diária de Maria Silva CPF 123.456.789-00",
      externalReference: "pos_uuid_001",
      status: "RECEIVED",
      value: 143.0,
    },
  };

  const r1 = await handler(criarRequisicao(payload), deps);
  const r2 = await handler(criarRequisicao(payload), deps);
  const r3 = await handler(criarRequisicao(payload), deps);

  assertEquals(r1.status, 200);
  assertEquals(await r1.json(), { ok: true, duplicado: false });
  assertEquals(r2.status, 200);
  assertEquals(await r2.json(), { ok: true, duplicado: true });
  assertEquals(r3.status, 200);
  assertEquals(await r3.json(), { ok: true, duplicado: true });
  assertEquals(recebidos.size, 1);

  const salvo = recebidos.get("asaas:evt_dup_001")!;
  assertEquals(salvo.valorCentavos, 14300);
  assertEquals(salvo.recursoId, "pay_001");
  assertEquals(salvo.referenciaExterna, "pos_uuid_001");
  assertEquals(salvo.statusRecurso, "RECEIVED");
  // Nenhum dado pessoal (CPF, nome, descrição, customer) pode aparecer no objeto persistido
  const serializado = JSON.stringify(salvo);
  assertEquals(serializado.includes("Maria"), false);
  assertEquals(serializado.includes("123.456.789-00"), false);
  assertEquals(serializado.includes("cus_pessoal"), false);
});

Deno.test("F-WH2 e F-WH3: eventos fora de ordem ou atrasados são registrados com 200 sem erro", async () => {
  const tipos: string[] = [];
  const deps = {
    env: criarEnv(),
    registrarAviso: (aviso: AvisoAsaasNormalizado) => {
      tipos.push(aviso.tipoEvento);
      return Promise.resolve(true);
    },
  };

  const rSplit = await handler(
    criarRequisicao({ id: "evt_ordem_1", event: "PAYMENT_SPLIT_DONE", payment: { id: "pay_2", value: 142.01 } }),
    deps,
  );
  const rRec = await handler(
    criarRequisicao({ id: "evt_ordem_2", event: "PAYMENT_RECEIVED", payment: { id: "pay_2", value: 142.01 } }),
    deps,
  );
  const rAntigo = await handler(
    criarRequisicao({ id: "evt_ordem_3", event: "PAYMENT_CREATED", payment: { id: "pay_2", value: 142.01 } }),
    deps,
  );

  assertEquals(rSplit.status, 200);
  assertEquals(rRec.status, 200);
  assertEquals(rAntigo.status, 200);
  assertEquals(tipos, ["PAYMENT_SPLIT_DONE", "PAYMENT_RECEIVED", "PAYMENT_CREATED"]);
});

Deno.test("falha ao gravar no banco retorna 500 para o Asaas reenviar sem vazar detalhes", async () => {
  const resp = await handler(
    criarRequisicao({ id: "evt_erro_db", event: "PAYMENT_RECEIVED" }),
    {
      env: criarEnv(),
      registrarAviso: () => Promise.reject(new Error("senha_secreta_db_nao_vazar")),
    },
  );
  const texto = await resp.text();
  assertEquals(resp.status, 500);
  assertEquals(texto.includes("senha_secreta"), false);
});

Deno.test("payload inválido ou evento fora de escopo (PIX_REFUND) retorna 400 sem gravar", async () => {
  let gravou = 0;
  const deps = {
    env: criarEnv(),
    registrarAviso: () => {
      gravou++;
      return Promise.resolve(true);
    },
  };

  assertEquals((await handler(criarRequisicao("nao-json"), deps)).status, 400);
  assertEquals((await handler(criarRequisicao({ event: "PAYMENT_RECEIVED" }), deps)).status, 400);
  assertEquals((await handler(criarRequisicao({ id: "evt_pix_ref", event: "PIX_REFUND" }), deps)).status, 400);
  assertEquals(gravou, 0);
});

Deno.test("converterValorParaCentavos evita erro de ponto flutuante e rejeita inválidos", () => {
  assertEquals(converterValorParaCentavos(142.01), 14201);
  assertEquals(converterValorParaCentavos(0.99), 99);
  assertEquals(converterValorParaCentavos("143.00"), 14300);
  assertEquals(converterValorParaCentavos(0), 0);
  assertEquals(converterValorParaCentavos(-10), null);
  assertEquals(converterValorParaCentavos("10.123"), null);
  assertEquals(converterValorParaCentavos(Number.NaN), null);
  assertEquals(extrairAvisoAsaas({ id: "e1", event: "PAYMENT_RECEIVED", payment: { value: -5 } }).ok, false);
});
