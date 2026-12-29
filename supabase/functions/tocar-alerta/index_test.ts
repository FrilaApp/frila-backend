import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { handler, HandlerDeps, montarTexto } from "./index.ts";

const SEGREDO = "segredo-agendador-mock";
const CHAVE = "chave-sintetica-da-funcao";
const PEDIDO = {
  quantos: 3,
  casos: [
    { prazo: "11/02 14:00", protocolo: "aaaaa201" },
    { prazo: null, protocolo: "aaaaa202" },
  ],
};

function chamar(
  corpo: unknown = PEDIDO,
  opcoes: { slack?: () => Response | Promise<Response>; deps?: HandlerDeps; segredo?: string } = {},
) {
  const enviados: { url: string; init: RequestInit }[] = [];
  const deps: HandlerDeps = {
    agendadorSecret: SEGREDO,
    slackToken: CHAVE,
    lerConfiguracao: () => Promise.resolve({ canal: "C0000000001", membros: ["U0000000001"] }),
    fetchFn: ((url: string, init: RequestInit) => {
      enviados.push({ url, init });
      return Promise.resolve((opcoes.slack ?? (() => Response.json({ ok: true })))());
    }) as typeof fetch,
    ...opcoes.deps,
  };
  const req = new Request("http://local/tocar-alerta", {
    method: "POST",
    headers: { "x-agendador-secret": opcoes.segredo ?? SEGREDO },
    body: JSON.stringify(corpo),
  });
  return handler(req, deps).then(async (r) => ({
    status: r.status,
    texto: await r.text(),
    enviados,
  }));
}

Deno.test("sem o segredo do agendador: 401 e nada vai ao Slack", async () => {
  const r = await chamar(PEDIDO, { segredo: "outro" });
  assertEquals(r.status, 401);
  assertEquals(r.enviados.length, 0);
});

Deno.test("canal, texto, menção ou campo a mais no pedido são recusados", async () => {
  for (
    const corpo of [
      { ...PEDIDO, canal: "C0000000009" },
      { ...PEDIDO, texto: "recado" },
      { quantos: 1, casos: [{ prazo: null, protocolo: "aaaaa201", tipo: "x" }] },
      { quantos: 1, casos: [{ prazo: "amanhã <!channel>", protocolo: "aaaaa201" }] },
      { quantos: 1, casos: [{ prazo: null, protocolo: "<@U1>" }] },
      { quantos: 0, casos: [] },
    ]
  ) {
    const r = await chamar(corpo);
    assertEquals(r.status, 400, JSON.stringify(corpo));
    assertEquals(r.enviados.length, 0);
  }
});

Deno.test("sem chave, canal ou destinatário: bloqueado, sem chamar o Slack", async () => {
  for (
    const deps of [
      { slackToken: "" },
      { lerConfiguracao: () => Promise.resolve({ canal: null, membros: ["U0000000001"] }) },
      { lerConfiguracao: () => Promise.resolve({ canal: "C0000000001", membros: [] }) },
    ]
  ) {
    const r = await chamar(PEDIDO, { deps });
    assertEquals(JSON.parse(r.texto), { resultado: "bloqueado" });
    assertEquals(r.enviados.length, 0);
  }
});

Deno.test("enviado: endereço fixo, canal da configuração, uma chamada só, e a resposta sem corpo nem chave", async () => {
  const r = await chamar();
  assertEquals(JSON.parse(r.texto), { resultado: "enviado" });
  assertEquals(r.enviados.length, 1);
  assertEquals(r.enviados[0].url, "https://slack.com/api/chat.postMessage");
  const corpo = JSON.parse(r.enviados[0].init.body as string);
  assertEquals(corpo.channel, "C0000000001");
  assert(!corpo.text.includes(CHAVE));
});

Deno.test("cada linha é a mesma, fora o prazo e o protocolo", () => {
  const linhas = montarTexto(PEDIDO, ["U0000000001"]).split("\n");
  assertEquals(linhas, [
    "<@U0000000001>",
    "URGENTE sem dono (3)",
    "caso urgente · decidir até 11/02 14:00 · protocolo aaaaa201",
    "caso urgente · decidir até sem prazo · protocolo aaaaa202",
    "e mais 1",
  ]);
});

Deno.test('só "ok": true é envio; o resto é falha com código curto, sem o corpo do Slack', async () => {
  const casos: [() => Response | Promise<Response>, string][] = [
    [() => Response.json({ ok: false, error: "not_in_channel" }), "not_in_channel"],
    [() => Response.json({ ok: false, error: "Segredo vazado: xyz 123" }), "recusado"],
    [() => new Response("<html>segredo</html>", { status: 200 }), "resposta_invalida"],
    [() => new Response("erro", { status: 503 }), "http_503"],
    [() => Promise.reject(new Error("rede com " + CHAVE)), "sem_resposta"],
  ];
  for (const [slack, codigo] of casos) {
    const r = await chamar(PEDIDO, { slack });
    assertEquals(JSON.parse(r.texto), { resultado: "falhou", codigo });
    assertEquals(r.enviados.length, 1, "não repete sozinha");
    assert(!r.texto.includes(CHAVE));
  }
});

Deno.test('SLACK_TOQUE_AVISO="teste" põe a linha fixa na frente; ausente ou outro valor não muda nada', async () => {
  const texto = async (aviso?: string) => {
    const r = await chamar(PEDIDO, { deps: { aviso } });
    return (JSON.parse(r.enviados[0].init.body as string).text as string).split("\n");
  };
  const normal = montarTexto(PEDIDO, ["U0000000001"]).split("\n");
  assertEquals(await texto("teste"), ["TESTE, pode ignorar", ...normal]);
  for (const outro of [undefined, "", "TESTE", "sim", "teste <!channel>", "recado qualquer"]) {
    assertEquals(await texto(outro), normal, `valor: ${outro}`);
  }
});

Deno.test("conferir: pergunta ao Slack se a chave vale, não posta, e só registra quando ele aceita", async () => {
  const conferir = async (slack?: () => Response | Promise<Response>, deps: HandlerDeps = {}) => {
    let registros = 0;
    const r = await chamar({ conferir: true }, {
      slack,
      deps: { confirmar: () => Promise.resolve(void registros++), ...deps },
    });
    return { corpo: JSON.parse(r.texto), urls: r.enviados.map((e) => e.url), registros };
  };
  const url = "https://slack.com/api/auth.test";
  assertEquals(await conferir(), { corpo: { resultado: "conferido" }, urls: [url], registros: 1 });
  assertEquals(await conferir(() => Response.json({ ok: false, error: "invalid_auth" })), {
    corpo: { resultado: "falhou", codigo: "invalid_auth" },
    urls: [url],
    registros: 0,
  });
  for (
    const deps of [
      { slackToken: "" },
      { lerConfiguracao: () => Promise.resolve({ canal: null, membros: ["U0000000001"] }) },
      { lerConfiguracao: () => Promise.resolve({ canal: "C0000000001", membros: [] }) },
    ]
  ) {
    assertEquals(await conferir(undefined, deps), { corpo: { resultado: "bloqueado" }, urls: [], registros: 0 });
  }
  assertEquals((await conferir(undefined, { confirmar: () => Promise.reject(new Error("banco")) })).corpo, {
    resultado: "falhou",
    codigo: "banco",
  });
});

Deno.test("conferir com outro valor ou campo a mais é recusado", async () => {
  for (const corpo of [{ conferir: false }, { conferir: "sim" }, { conferir: true, canal: "C0000000009" }]) {
    const r = await chamar(corpo);
    assertEquals([r.status, r.enviados.length], [400, 0], JSON.stringify(corpo));
  }
});

Deno.test("aviso de apagamento sem confirmação: sem menção, sem urgência, só prazo e protocolo", async () => {
  const r = await chamar({ tipo: "aviso_sem_confirmacao", ...PEDIDO });
  assertEquals(r.status, 200);
  assertEquals(r.enviados.length, 1);
  const { channel, text } = JSON.parse(r.enviados[0].init.body as string);
  assertEquals(channel, "C0000000001");
  assertEquals(
    text,
    [
      "aviso de apagamento sem confirmação (3)",
      "• vence em 11/02 14:00 · protocolo aaaaa201",
      "• vence em sem prazo · protocolo aaaaa202",
      "e mais 1",
    ].join("\n"),
  );
});

Deno.test("aviso sem confirmação: outro tipo ou campo a mais é recusado, e o pedido urgente não muda", async () => {
  for (
    const corpo of [
      { tipo: "urgente", ...PEDIDO },
      { tipo: "aviso_sem_confirmacao", ...PEDIDO, texto: "recado" },
      { tipo: "aviso_sem_confirmacao", quantos: 1, casos: [{ prazo: null, protocolo: "aaaaa201", nome: "x" }] },
    ]
  ) {
    const r = await chamar(corpo);
    assertEquals(r.status, 400, JSON.stringify(corpo));
    assertEquals(r.enviados.length, 0);
  }
  assert(montarTexto(PEDIDO, ["U0000000001"]).startsWith("<@U0000000001>\nURGENTE sem dono (3)"));
});
