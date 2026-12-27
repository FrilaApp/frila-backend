// Pedido recusado não segura mais a fila de apagar fotos.
//
// A fila entrega as mensagens mais antigas primeiro. A recusada sai da frente por um tempo, sem sair da fila: parte das
// recusas é legítima, e a foto ainda precisa ser apagada depois.

import { assertEquals } from "jsr:@std/assert@1.0.19";
import { handler, HandlerDeps, MensagemExpurgo, SqlClient } from "./index.ts";

const MOCK_URL = "http://127.0.0.1:54321";
const MOCK_SECRET = "segredo-agendador-mock";

function mensagem(msg_id: number, read_ct = 1): MensagemExpurgo {
  const id = `ad000000-0000-4000-8000-${String(msg_id).padStart(12, "0")}`;
  return { msg_id, read_ct, verificacao_id: id, bucket: "documentos-identidade", caminhos: [`${id}/frente.jpg`] };
}

/** Fila em memória: entrega por `msg_id` crescente e esconde o que foi adiado. */
function montar(mensagens: MensagemExpurgo[], opcoes: Partial<SqlClient> = {}) {
  const visto = {
    deletes: [] as string[],
    confirmados: [] as string[],
    removidos: [] as number[],
    adiados: [] as Array<[number, number]>,
  };
  const fila = new Map(mensagens.map((m) => [m.msg_id, m]));
  const escondidas = new Set<number>();
  const deps: HandlerDeps = {
    fetchFn: ((input: string | URL | Request) => {
      visto.deletes.push(String(input));
      return Promise.resolve(new Response("{}", { status: 200 }));
    }) as unknown as typeof fetch,
    supabaseUrl: MOCK_URL,
    serviceRoleKey: "service-role-key-mock",
    agendadorSecret: MOCK_SECRET,
    sqlClient: {
      lerLote: (quantidade) =>
        Promise.resolve(
          [...fila.values()].filter((m) => !escondidas.has(m.msg_id))
            .sort((a, b) => a.msg_id - b.msg_id).slice(0, quantidade),
        ),
      validarExpurgo: () => Promise.resolve(true),
      confirmarExpurgo: (id) => {
        visto.confirmados.push(id);
        return Promise.resolve(true);
      },
      removerDaFila: (msgId) => {
        visto.removidos.push(msgId);
        fila.delete(msgId);
        return Promise.resolve();
      },
      adiarNaFila: (msgId, segundos) => {
        visto.adiados.push([msgId, segundos]);
        escondidas.add(msgId);
        return Promise.resolve();
      },
      ...opcoes,
    },
  };
  return { deps, visto };
}

async function rodada(deps: HandlerDeps) {
  const resp = await handler(
    new Request(`${MOCK_URL}/functions/v1/expurgar-midias`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-agendador-secret": MOCK_SECRET },
      body: "{}",
    }),
    deps,
  );
  assertEquals(resp.status, 200);
  return await resp.json();
}

for (const [nome, recusa] of [
  ["pelo validador", { validarExpurgo: () => Promise.resolve(false) }],
  ["na confirmação", { confirmarExpurgo: () => Promise.resolve(false) }],
] as const) {
  // 5400 s = 90 minutos; 86400 s = 24 horas.
  for (const [leitura, segundos] of [[1, 5400], [3, 5400], [4, 86400]]) {
    Deno.test(`recusada ${nome} na leitura ${leitura} é adiada por ${segundos} s, sem sair da fila`, async () => {
      const { deps, visto } = montar([mensagem(1, leitura)], recusa);

      const corpo = await rodada(deps);

      assertEquals(visto.adiados, [[1, segundos]]);
      assertEquals(visto.removidos, []);
      assertEquals(corpo.pendentes[0].status, 409);
      assertEquals(corpo.alertas, []);
    });
  }

  Deno.test(`recusada ${nome} com read_ct 5 entra em alertas`, async () => {
    const { deps } = montar([mensagem(1, 5)], recusa);

    const corpo = await rodada(deps);

    assertEquals(corpo.alertas, [{ msg_id: 1, read_ct: 5 }]);
  });
}

Deno.test("20 recusadas na frente não impedem a boa de ser apagada na segunda rodada", async () => {
  const boa = mensagem(21);
  const todas = [...Array.from({ length: 20 }, (_, i) => mensagem(i + 1)), boa];
  const { deps, visto } = montar(todas, {
    validarExpurgo: (id) => Promise.resolve(id === boa.verificacao_id),
  });

  await rodada(deps);
  assertEquals(visto.deletes, []);
  await rodada(deps);

  assertEquals(visto.deletes.length, 1);
  assertEquals(visto.confirmados, [boa.verificacao_id]);
  assertEquals(visto.removidos, [21]);
});

Deno.test("erro no validador não adia: volta na próxima rodada", async () => {
  const { deps, visto } = montar([mensagem(1, 5)], {
    validarExpurgo: () => Promise.reject(new Error("banco fora")),
  });

  const corpo = await rodada(deps);

  assertEquals(visto.adiados, []);
  assertEquals(visto.deletes, []);
  assertEquals(visto.removidos, []);
  assertEquals(corpo.pendentes.length, 1);
  assertEquals(corpo.alertas.length, 1);
});

Deno.test("falha ao adiar não derruba o resto do lote", async () => {
  const recusada = mensagem(1, 5);
  const boa = mensagem(2);
  let tentativas = 0;
  const { deps, visto } = montar([recusada, boa], {
    validarExpurgo: (id) => Promise.resolve(id === boa.verificacao_id),
    adiarNaFila: () => {
      tentativas += 1;
      return Promise.reject(new Error("set_vt falhou"));
    },
  });

  const corpo = await rodada(deps);

  assertEquals(tentativas, 1);
  assertEquals(visto.removidos, [2]);
  assertEquals(corpo.verificacoes_confirmadas, 1);
  assertEquals(corpo.alertas.length, 1);
});

Deno.test("caminho normal: apaga, confirma, tira da fila e não adia nada", async () => {
  const msg = mensagem(1);
  const { deps, visto } = montar([msg]);

  const corpo = await rodada(deps);

  assertEquals(visto.deletes.length, 1);
  assertEquals(visto.confirmados, [msg.verificacao_id]);
  assertEquals(visto.removidos, [1]);
  assertEquals(visto.adiados, []);
  assertEquals(corpo.pendentes, []);
  assertEquals(corpo.alertas, []);
});
