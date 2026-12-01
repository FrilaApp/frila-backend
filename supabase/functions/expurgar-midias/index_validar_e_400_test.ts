// Ramos do expurgar-midias sem teste no handler: validarExpurgo (409), o 400 do Storage e o tamanho do lote.
//
// O que mais importa: 400 InvalidRequest MANTÉM a mensagem na fila. Se alguém trocar a regra para "todo 400 é ausente",
// o arquivo sairia da fila sem ter saído do bucket, e o registro de conformidade seria sobre foto que continua lá.

import { assertEquals } from "jsr:@std/assert@1.0.19";
import { handler, HandlerDeps, MensagemExpurgo } from "./index.ts";

const MOCK_URL = "http://127.0.0.1:54321";
const MOCK_SERVICE_ROLE = "service-role-key-mock";
const MOCK_SECRET = "segredo-agendador-mock";
const MOCK_DB_URL = "postgresql://mock:mock@localhost:5432/mock";
const VERIF = "ad000000-0000-4000-8000-000000000001";

const MENSAGEM: MensagemExpurgo = {
  msg_id: 7,
  read_ct: 1,
  verificacao_id: VERIF,
  bucket: "documentos-identidade",
  caminhos: [`${VERIF}/frente.jpg`],
};

interface Visto {
  deletes: string[];
  confirmados: string[];
  removidosDaFila: number[];
  loteLido: number[];
}

function montar(opcoes: {
  validarExpurgo?: () => Promise<boolean>;
  respostaDoStorage?: () => Response;
}): { deps: HandlerDeps; visto: Visto } {
  const visto: Visto = { deletes: [], confirmados: [], removidosDaFila: [], loteLido: [] };
  const deps: HandlerDeps = {
    fetchFn: ((input: string | URL | Request, init?: RequestInit) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
      if (init?.method === "DELETE") visto.deletes.push(url);
      return Promise.resolve(opcoes.respostaDoStorage ? opcoes.respostaDoStorage() : new Response("{}", { status: 200 }));
    }) as unknown as typeof fetch,
    supabaseUrl: MOCK_URL,
    serviceRoleKey: MOCK_SERVICE_ROLE,
    agendadorSecret: MOCK_SECRET,
    dbUrl: MOCK_DB_URL,
    sqlClient: {
      lerLote: (quantidade: number) => {
        visto.loteLido.push(quantidade);
        return Promise.resolve([MENSAGEM]);
      },
      ...(opcoes.validarExpurgo ? { validarExpurgo: opcoes.validarExpurgo } : {}),
      confirmarExpurgo: (id: string) => {
        visto.confirmados.push(id);
        return Promise.resolve(true);
      },
      removerDaFila: (msgId: number) => {
        visto.removidosDaFila.push(msgId);
        return Promise.resolve();
      },
    },
  };
  return { deps, visto };
}

function pedido(corpo: unknown = {}): Request {
  return new Request(`${MOCK_URL}/functions/v1/expurgar-midias`, {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-agendador-secret": MOCK_SECRET },
    body: JSON.stringify(corpo),
  });
}

for (const [nome, validar] of [
  ["devolve false", () => Promise.resolve(false)],
  ["lança erro", () => Promise.reject(new Error("banco fora"))],
] as const) {
  Deno.test(`validarExpurgo que ${nome} deixa pendente com 409, sem DELETE, sem confirmar e sem tirar da fila`, async () => {
    const { deps, visto } = montar({ validarExpurgo: validar });

    const resp = await handler(pedido(), deps);

    assertEquals(resp.status, 200);
    const corpo = await resp.json();
    assertEquals(corpo.pendentes, [{ verificacao_id: VERIF, msg_id: 7, status: 409, read_ct: 1 }]);
    assertEquals(corpo.verificacoes_confirmadas, 0);
    assertEquals(visto.deletes, []);
    assertEquals(visto.confirmados, []);
    assertEquals(visto.removidosDaFila, []);
  });
}

Deno.test("validarExpurgo que devolve true segue para o Storage e confirma", async () => {
  const { deps, visto } = montar({ validarExpurgo: () => Promise.resolve(true) });

  const resp = await handler(pedido(), deps);

  assertEquals((await resp.json()).verificacoes_confirmadas, 1);
  assertEquals(visto.deletes.length, 1);
  assertEquals(visto.confirmados, [VERIF]);
  assertEquals(visto.removidosDaFila, [7]);
});

for (const corpoDoStorage of [{ error: "not_found" }, { error: "NoSuchKey" }, { message: "Object not found" }]) {
  Deno.test(`Storage 400 com corpo ${JSON.stringify(corpoDoStorage)} conta como ausente e confirma`, async () => {
    const { deps, visto } = montar({
      respostaDoStorage: () => new Response(JSON.stringify(corpoDoStorage), { status: 400 }),
    });

    const resp = await handler(pedido(), deps);

    const corpo = await resp.json();
    assertEquals(corpo.pendentes, []);
    assertEquals(corpo.verificacoes_confirmadas, 1);
    assertEquals(visto.confirmados, [VERIF]);
    assertEquals(visto.removidosDaFila, [7]);
  });
}

Deno.test("Storage 400 InvalidRequest NAO comprova ausencia: fica pendente com 400 e a mensagem segue na fila", async () => {
  const { deps, visto } = montar({
    respostaDoStorage: () => new Response(JSON.stringify({ error: "InvalidRequest" }), { status: 400 }),
  });

  const resp = await handler(pedido(), deps);

  const corpo = await resp.json();
  assertEquals(corpo.pendentes, [{ verificacao_id: VERIF, msg_id: 7, status: 400, read_ct: 1 }]);
  assertEquals(corpo.verificacoes_confirmadas, 0);
  assertEquals(visto.confirmados, []);
  assertEquals(visto.removidosDaFila, []);
});

Deno.test("Storage 400 com corpo ilegivel NAO comprova ausencia: fica pendente com 400", async () => {
  const { deps, visto } = montar({ respostaDoStorage: () => new Response("isto nao e json", { status: 400 }) });

  const resp = await handler(pedido(), deps);

  const corpo = await resp.json();
  assertEquals(corpo.pendentes, [{ verificacao_id: VERIF, msg_id: 7, status: 400, read_ct: 1 }]);
  assertEquals(visto.confirmados, []);
  assertEquals(visto.removidosDaFila, []);
});

for (const [corpo, esperado] of [
  [{ lote: 0 }, 1],
  [{ lote: -5 }, 1],
  [{ lote: "dez" }, 20],
  [{}, 20],
  [{ lote: 2.9 }, 2],
  [{ lote: 500 }, 100],
] as const) {
  Deno.test(`lote ${JSON.stringify(corpo)} le ${esperado} da fila`, async () => {
    const { deps, visto } = montar({});

    await handler(pedido(corpo), deps);

    assertEquals(visto.loteLido, [esperado]);
  });
}
