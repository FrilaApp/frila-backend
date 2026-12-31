// Testes unitários (mock) da Edge Function webhook-asaas (PR-09a).
// Cobre F-WH1 (duplicata), F-WH2 (fora de ordem), F-WH3 (atrasado), F-WH4 (token inválido/ausente),
// desligamento fail-closed (503), falha de banco (500), sanitização (sem CPF/nome/descrição/corpo),
// e todos os 7 motivos de revisão retornando 200 sem duplicar (regra do Asaas: nunca 400).

import { assertEquals } from "jsr:@std/assert@1.0.19";
import {
  type AvisoAsaasNormalizado,
  converterValorParaCentavos,
  handler,
  type MotivoRevisaoAviso,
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

function criarBancoEmMemoria() {
  const linhas = new Map<string, AvisoAsaasNormalizado>();
  return {
    linhas,
    deps: {
      env: criarEnv(),
      registrarAviso: (aviso: AvisoAsaasNormalizado) => {
        const chave = `${aviso.provedor}:${aviso.provedorEventoId}`;
        if (linhas.has(chave)) return Promise.resolve(false);
        linhas.set(chave, aviso);
        return Promise.resolve(true);
      },
    },
  };
}

Deno.test("desligado por padrão: sem ASAAS_WEBHOOK_TOKEN recusa com 503 e não grava", async () => {
  let gravou = 0;
  const resp = await handler(
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED", payment: { id: "pay_1" } }),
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
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED", payment: { id: "pay_1" } }, { token: null }),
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
    criarRequisicao({ id: "evt_1", event: "PAYMENT_RECEIVED", payment: { id: "pay_1" } }, { token: "token_errado" }),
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

Deno.test("F-WH1: mesmo evento entregue 3 vezes retorna 200 e grava apenas uma linha sem PII", async () => {
  const { linhas, deps } = criarBancoEmMemoria();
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
  assertEquals(linhas.size, 1);

  const salvo = linhas.get("asaas:evt_dup_001")!;
  assertEquals(salvo.motivoRevisao, null);
  assertEquals(salvo.valorCentavos, 14300);
  assertEquals(salvo.recursoId, "pay_001");
  assertEquals(salvo.referenciaExterna, "pos_uuid_001");
  assertEquals(salvo.statusRecurso, "RECEIVED");
  const serializado = JSON.stringify(salvo);
  assertEquals(serializado.includes("Maria"), false);
  assertEquals(serializado.includes("123.456.789-00"), false);
  assertEquals(serializado.includes("cus_pessoal"), false);
});

Deno.test("F-WH2 e F-WH3: eventos fora de ordem ou atrasados são registrados com 200 sem erro", async () => {
  const { linhas, deps } = criarBancoEmMemoria();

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
  assertEquals(linhas.size, 3);
  assertEquals(linhas.get("asaas:evt_ordem_1")!.motivoRevisao, null);
  assertEquals(linhas.get("asaas:evt_ordem_1")!.valorCentavos, 14201);
});

Deno.test("falha ao gravar no banco retorna 500 para o Asaas reenviar sem vazar detalhes", async () => {
  const resp = await handler(
    criarRequisicao({ id: "evt_erro_db", event: "PAYMENT_RECEIVED", payment: { id: "pay_3" } }),
    {
      env: criarEnv(),
      registrarAviso: () => Promise.reject(new Error("senha_secreta_db_nao_vazar")),
    },
  );
  const texto = await resp.text();
  assertEquals(resp.status, 500);
  assertEquals(texto.includes("senha_secreta"), false);
});

Deno.test("falha na leitura do corpo no meio da conexão retorna 500 sem gravar", async () => {
  let gravou = 0;
  const streamComErro = new ReadableStream<Uint8Array>({
    pull(controller) {
      controller.error(new Error("conexao_interrompida_no_meio"));
    },
  });
  const reqQuebrada = new Request("https://local.invalid/functions/v1/webhook-asaas", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "asaas-access-token": TOKEN_SINTETICO,
    },
    body: streamComErro,
  });

  const resp = await handler(reqQuebrada, {
    env: criarEnv(),
    registrarAviso: () => {
      gravou++;
      return Promise.resolve(true);
    },
  });
  const texto = await resp.text();
  assertEquals(resp.status, 500);
  assertEquals(gravou, 0);
  assertEquals(texto.includes("conexao_interrompida"), false);
});

Deno.test("aviso autêntico nunca recebe 400: 6 motivos de revisão gravam 1 linha com 200 e deduplicam na repetição", async () => {
  const casos: Array<{ nome: string; corpo: unknown; motivoEsperado: MotivoRevisaoAviso; exigeSemId?: boolean }> = [
    {
      nome: "valor_invalido (número 143.005 não arredonda)",
      corpo: { id: "evt_m1", event: "PAYMENT_RECEIVED", payment: { id: "pay_m1", value: 143.005 } },
      motivoEsperado: "valor_invalido",
    },
    {
      nome: "cobranca_sem_id",
      corpo: { id: "evt_m2", event: "PAYMENT_RECEIVED", payment: { value: 143.0 } },
      motivoEsperado: "cobranca_sem_id",
    },
    {
      nome: "evento_fora_de_escopo (PIX_REFUND)",
      corpo: { id: "evt_m3", event: "PIX_REFUND" },
      motivoEsperado: "evento_fora_de_escopo",
    },
    {
      nome: "evento_desconhecido",
      corpo: { id: "evt_m4", event: "EVENTO_NOVO_DO_PROVEDOR" },
      motivoEsperado: "evento_desconhecido",
    },
    {
      nome: "campo_obrigatorio_ausente (sem id)",
      corpo: { event: "PAYMENT_RECEIVED", payment: { id: "pay_m5" } },
      motivoEsperado: "campo_obrigatorio_ausente",
      exigeSemId: true,
    },
    {
      nome: "corpo_ilegivel (JSON quebrado)",
      corpo: "{nao-eh-json-valido-CPF-123.456.789-00",
      motivoEsperado: "corpo_ilegivel",
      exigeSemId: true,
    },
  ];

  for (const caso of casos) {
    const { linhas, deps } = criarBancoEmMemoria();
    const r1 = await handler(criarRequisicao(caso.corpo), deps);
    const r2 = await handler(criarRequisicao(caso.corpo), deps);

    assertEquals(r1.status, 200, `${caso.nome}: 1ª entrega deve responder 200`);
    assertEquals(await r1.json(), { ok: true, duplicado: false });
    assertEquals(r2.status, 200, `${caso.nome}: repetição deve responder 200`);
    assertEquals(await r2.json(), { ok: true, duplicado: true });
    assertEquals(linhas.size, 1, `${caso.nome}: repetição não pode criar 2ª linha`);

    const salvo = Array.from(linhas.values())[0];
    assertEquals(salvo.motivoRevisao, caso.motivoEsperado, `${caso.nome}: motivo_revisao divergente`);
    if (caso.exigeSemId) {
      assertEquals(/^sem_id:[0-9a-f]{64}$/.test(salvo.provedorEventoId), true, `${caso.nome}: chave deve ser sem_id:<sha256>`);
    }
    // Nunca guarda o corpo bruto
    assertEquals(JSON.stringify(salvo).includes("123.456.789-00"), false);
  }
});

Deno.test("143.005 (número ou string) nunca vira 14300 nem 14301: fica null com motivo valor_invalido", async () => {
  assertEquals(converterValorParaCentavos(143.005), null);
  assertEquals(converterValorParaCentavos("143.005"), null);
  assertEquals(converterValorParaCentavos(10.123), null);
  assertEquals(converterValorParaCentavos("10.123"), null);
  assertEquals(converterValorParaCentavos(142.01), 14201);
  assertEquals(converterValorParaCentavos(0.99), 99);
  assertEquals(converterValorParaCentavos("143.00"), 14300);
  assertEquals(converterValorParaCentavos(143), 14300);
  assertEquals(converterValorParaCentavos(0), 0);
  assertEquals(converterValorParaCentavos(-10), null);
  assertEquals(converterValorParaCentavos(Number.NaN), null);

  const { linhas, deps } = criarBancoEmMemoria();
  const rNum = await handler(
    criarRequisicao({ id: "evt_num_3casas", event: "PAYMENT_RECEIVED", payment: { id: "pay_n", value: 143.005 } }),
    deps,
  );
  const rStr = await handler(
    criarRequisicao({ id: "evt_str_3casas", event: "PAYMENT_RECEIVED", payment: { id: "pay_s", value: "143.005" } }),
    deps,
  );
  assertEquals(rNum.status, 200);
  assertEquals(rStr.status, 200);
  assertEquals(linhas.get("asaas:evt_num_3casas")!.valorCentavos, null);
  assertEquals(linhas.get("asaas:evt_num_3casas")!.motivoRevisao, "valor_invalido");
  assertEquals(linhas.get("asaas:evt_str_3casas")!.valorCentavos, null);
  assertEquals(linhas.get("asaas:evt_str_3casas")!.motivoRevisao, "valor_invalido");
});

Deno.test("U+0000 em qualquer campo texto JSON é descartado antes do SQL e retorna 200 sem retry", async () => {
  const { linhas, deps } = criarBancoEmMemoria();
  const payload = {
    id: "evt_nul\u0000_1",
    event: "PAYMENT_\u0000RECEIVED",
    dateCreated: "2026-12-21 19:30:00\u0000",
    payment: {
      id: "pay_\u00001",
      externalReference: "ref_\u00001",
      status: "REC\u0000EIVED",
      value: 143.0,
    },
  };
  const r1 = await handler(criarRequisicao(payload), deps);
  const r2 = await handler(criarRequisicao(payload), deps);
  assertEquals(r1.status, 200);
  assertEquals(await r1.json(), { ok: true, duplicado: false });
  assertEquals(r2.status, 200);
  assertEquals(await r2.json(), { ok: true, duplicado: true });
  assertEquals(linhas.size, 1);

  const salvo = Array.from(linhas.values())[0];
  assertEquals(salvo.motivoRevisao, "campo_obrigatorio_ausente");
  assertEquals(/^sem_id:[0-9a-f]{64}$/.test(salvo.provedorEventoId), true);
  assertEquals(salvo.tipoEvento, "desconhecido");
  assertEquals(salvo.recursoId, null);
  assertEquals(salvo.referenciaExterna, null);
  assertEquals(salvo.statusRecurso, null);
  assertEquals(salvo.eventoCriadoEm, null);
  assertEquals(JSON.stringify(salvo).includes("\\u0000"), false);
});

Deno.test("limite de 64 KiB cancela o stream, retorna 413 sem gravar e nunca marca sufixo distinto como duplicado", async () => {
  const { linhas, deps } = criarBancoEmMemoria();
  const criarStreamComSufixo = (sufixo: string) => {
    const chunk = new Uint8Array(16 * 1024).fill(0x61); // 16 KiB de 'a' (4 chunks = 64 KiB de prefixo idêntico)
    const cauda = new TextEncoder().encode(sufixo);
    const estado = { chunksPuxados: 0, cancelado: false };
    const stream = new ReadableStream<Uint8Array>({
      pull(controller) {
        estado.chunksPuxados++;
        if (estado.chunksPuxados <= 4) {
          controller.enqueue(chunk);
        } else if (estado.chunksPuxados === 5) {
          controller.enqueue(cauda);
        } else {
          controller.enqueue(chunk);
          if (estado.chunksPuxados > 20) controller.close();
        }
      },
      cancel() {
        estado.cancelado = true;
      },
    });
    return { stream, estado };
  };

  const s1 = criarStreamComSufixo("EVENTO_A");
  const s2 = criarStreamComSufixo("EVENTO_B");
  const req1 = new Request("https://local.invalid/functions/v1/webhook-asaas", {
    method: "POST",
    headers: { "Content-Type": "application/json", "asaas-access-token": TOKEN_SINTETICO },
    body: s1.stream,
  });
  const req2 = new Request("https://local.invalid/functions/v1/webhook-asaas", {
    method: "POST",
    headers: { "Content-Type": "application/json", "asaas-access-token": TOKEN_SINTETICO },
    body: s2.stream,
  });

  const r1 = await handler(req1, deps);
  const r2 = await handler(req2, deps);

  assertEquals(r1.status, 413);
  assertEquals(await r1.json(), { code: "corpo_grande_demais", message: "corpo_grande_demais" });
  assertEquals(r2.status, 413, "segunda requisição com mesmo prefixo 64 KiB e sufixo distinto não pode receber 200 duplicado");
  assertEquals(await r2.json(), { code: "corpo_grande_demais", message: "corpo_grande_demais" });
  assertEquals(s1.estado.cancelado, true, "stream 1 deve ser cancelado ao exceder 64 KiB");
  assertEquals(s2.estado.cancelado, true, "stream 2 deve ser cancelado ao exceder 64 KiB");
  assertEquals(s1.estado.chunksPuxados <= 6, true, `stream 1 puxou ${s1.estado.chunksPuxados} chunks`);
  assertEquals(s2.estado.chunksPuxados <= 6, true, `stream 2 puxou ${s2.estado.chunksPuxados} chunks`);
  assertEquals(linhas.size, 0, "payload > 64 KiB não deve ser gravado nem deduplicado por prefixo");
});

Deno.test("externalReference com e-mail ou texto livre é descartado (null) e marcado para revisão", async () => {
  const { linhas, deps } = criarBancoEmMemoria();
  const casos = [
    ["email", "evt_ref_email", "maria.silva@exemplo.com"],
    ["texto_livre", "evt_ref_texto", "Diária de Maria Silva"],
    ["longo", "evt_ref_longo", "a".repeat(65)],
    ["vazio", "evt_ref_vazio", ""],
    ["espacos", "evt_ref_espacos", "   "],
  ];
  for (const [nome, id, ref] of casos) {
    const resp = await handler(
      criarRequisicao({ id, event: "PAYMENT_RECEIVED", payment: { id: "pay_ref", externalReference: ref } }),
      deps,
    );
    assertEquals(resp.status, 200, nome);
    const salvo = linhas.get(`asaas:${id}`)!;
    assertEquals(salvo.referenciaExterna, null, `${nome}: externalReference deve ser descartado`);
    assertEquals(salvo.motivoRevisao, "campo_obrigatorio_ausente", `${nome}: aviso com externalReference inválida não pode passar como normal`);
  }
  const ok = await handler(
    criarRequisicao({ id: "evt_ref_ok", event: "PAYMENT_RECEIVED", payment: { id: "pay_ref", externalReference: "pos_uuid_001-a" } }),
    deps,
  );
  assertEquals(ok.status, 200);
  assertEquals(linhas.get("asaas:evt_ref_ok")!.referenciaExterna, "pos_uuid_001-a");
  assertEquals(linhas.get("asaas:evt_ref_ok")!.motivoRevisao, null);
});
