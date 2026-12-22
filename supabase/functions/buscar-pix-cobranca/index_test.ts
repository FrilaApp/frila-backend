import { assert, assertEquals, assertFalse } from "jsr:@std/assert@1.0.19";
import { type BuscaReivindicada, type Conclusao, handler, type SqlClient } from "./index.ts";

const SEGREDO = "segredo-agendador-teste-10";
const CODIGO = "00020126580014br.gov.bcb.pix-codigo-secreto";

function env(extra: Record<string, string | undefined> = {}): (nome: string) => string | undefined {
  const mapa: Record<string, string | undefined> = {
    AGENDADOR_SECRET: SEGREDO,
    ASAAS_LIGADO: "sim",
    ASAAS_AMBIENTE: "sandbox",
    ASAAS_CHAVE_EMISSORA: "$aact_hmlg_chave_falsa_emissora_01",
    ASAAS_CHAVE_PRINCIPAL: "$aact_hmlg_chave_falsa_principal_01",
    ASAAS_CONTA_EMISSORA_ID: "wallet_emissora_teste",
    ...extra,
  };
  return (nome) => mapa[nome];
}

const pedido = (segredo: string | null = SEGREDO) =>
  new Request("http://localhost/buscar-pix-cobranca", {
    method: "POST",
    headers: segredo === null ? {} : { "x-agendador-secret": segredo },
  });

function mundo(quantas: number, respostas: Array<() => Response>) {
  const fila: BuscaReivindicada[] = Array.from(
    { length: quantas },
    (_, i) => ({ cobranca_id: `c${i}`, provedor_cobranca_id: `pay_${i}`, marca: `m${i}` }),
  );
  const conclusoes: Conclusao[] = [];
  const chamadas: { url: string; metodo: string | undefined }[] = [];
  const sqlClient: SqlClient = {
    reivindicar: () => Promise.resolve(fila.shift() ?? null),
    concluir: (_, dados) => {
      conclusoes.push(dados);
      return Promise.resolve(dados.copiaECola ? "guardado" : "falha");
    },
  };
  const fetchFalso: typeof fetch = (url, init) => {
    chamadas.push({ url: String(url), metodo: init?.method });
    return Promise.resolve(respostas[Math.min(chamadas.length - 1, respostas.length - 1)]());
  };
  return { sqlClient, fetch: fetchFalso, conclusoes, chamadas };
}

const ok = () =>
  new Response(JSON.stringify({ encodedImage: "IMAGEM", payload: CODIGO, expirationDate: "2026-12-23 23:59:59" }));
const falha = (status: number) => () => new Response("{}", { status });

Deno.test("buscar-pix: sem segredo certo nada acontece", async () => {
  const m = mundo(1, [ok]);
  const r = await handler(pedido(null), { lerEnv: env(), ...m });
  assertEquals(r.status, 401);
  assertEquals(m.chamadas.length, 0);
});

Deno.test("buscar-pix: desligado ou sem conta emissora não reivindica nem chama", async () => {
  for (const extra of [{ ASAAS_LIGADO: undefined }, { ASAAS_CONTA_EMISSORA_ID: undefined }, { ASAAS_AMBIENTE: "x" }]) {
    const m = mundo(1, [ok]);
    const r = await handler(pedido(), { lerEnv: env(extra), ...m });
    assertEquals(await r.json(), { ok: true, desligado: true, processados: 0 });
    assertEquals(m.chamadas.length, 0);
    assertEquals(m.conclusoes.length, 0);
  }
});

Deno.test("buscar-pix: só GET, guarda código e validade, e a resposta não os repete", async () => {
  const m = mundo(2, [ok]);
  const r = await handler(pedido(), { lerEnv: env(), ...m });
  const corpo = await r.text();
  assertEquals(m.chamadas.map((c) => c.metodo), ["GET", "GET"]);
  assert(m.chamadas[0].url.endsWith("/payments/pay_0/pixQrCode"));
  assertEquals(m.conclusoes[0], { copiaECola: CODIGO, validade: "2026-12-23 23:59:59" });
  assertEquals(JSON.parse(corpo).resumo.guardado, 2);
  assertFalse(corpo.includes(CODIGO));
});

Deno.test("buscar-pix: resposta sem payload é falha", async () => {
  const m = mundo(1, [() => new Response(JSON.stringify({ encodedImage: "x" }))]);
  await handler(pedido(), { lerEnv: env(), ...m });
  assertEquals(m.conclusoes, [{ credencialRecusada: false }]);
});

Deno.test("buscar-pix: 401 e 403 param a rodada na primeira", async () => {
  for (const status of [401, 403]) {
    const m = mundo(5, [falha(status)]);
    await handler(pedido(), { lerEnv: env(), ...m });
    assertEquals(m.chamadas.length, 1);
    assertEquals(m.conclusoes, [{ credencialRecusada: true }]);
  }
});

Deno.test("buscar-pix: três falhas seguidas param a rodada; um acerto zera a conta", async () => {
  const seguidas = mundo(9, [falha(500)]);
  await handler(pedido(), { lerEnv: env(), ...seguidas });
  assertEquals(seguidas.chamadas.length, 3);

  const alternada = mundo(6, [falha(500), falha(429), ok, falha(404), falha(500), ok]);
  await handler(pedido(), { lerEnv: env(), ...alternada });
  assertEquals(alternada.chamadas.length, 6);
});

Deno.test("buscar-pix: erro do banco não leva o código para fora", async () => {
  const m = mundo(1, [ok]);
  m.sqlClient.concluir = (_, dados) => Promise.reject(new Error(`parametros: ${dados.copiaECola}`));
  const r = await handler(pedido(), { lerEnv: env(), ...m });
  const corpo = await r.text();
  assertEquals(r.status, 500);
  assertFalse(corpo.includes(CODIGO));
});
