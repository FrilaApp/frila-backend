import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { emailDoCodigo, Funcao, handler, Resultado, rotaDe, ROTAS, sessaoDoToken, SqlClient } from "./index.ts";

const SESSAO = "11111111-1111-4111-8111-111111111111";
const CONTA = "22222222-2222-4222-8222-222222222222";

function token(sessao: string | null = SESSAO): string {
  const b64 = (o: unknown) => btoa(JSON.stringify(o)).replace(/=/g, "");
  return `${b64({ alg: "none" })}.${b64(sessao ? { session_id: sessao } : {})}.sig`;
}

interface Chamada {
  funcao: Funcao;
  conta: string;
  sessao: string;
  corpo: string;
}

function ambiente(resultado: Resultado | ((c: Chamada) => Resultado), opcoes: { auth?: number; envio?: boolean } = {}) {
  const chamadas: Chamada[] = [];
  const naoSairam: string[] = [];
  const enviados: { para: string; assunto: string; texto: string }[] = [];
  const contados: string[] = [];
  const sqlClient: SqlClient = {
    contarEmail: (classe) => {
      contados.push(classe);
      return Promise.resolve();
    },
    chamar: (funcao, conta, sessao, corpo) => {
      const c = { funcao, conta, sessao, corpo };
      chamadas.push(c);
      return Promise.resolve(typeof resultado === "function" ? resultado(c) : resultado);
    },
    codigoNaoSaiu: (conta) => {
      naoSairam.push(conta);
      return Promise.resolve();
    },
  };
  const fetchFn = (() =>
    Promise.resolve(
      new Response(JSON.stringify({ id: CONTA }), { status: opcoes.auth ?? 200 }),
    )) as typeof fetch;
  const enviar = (email: { para: string; assunto: string; texto: string }) => {
    enviados.push(email);
    return Promise.resolve({ ok: opcoes.envio ?? true });
  };
  return { chamadas, naoSairam, enviados, contados, deps: { sqlClient, fetchFn, enviar, supabaseUrl: "http://local", anonKey: "anon" } };
}

function pedido(rota: string, corpo = "{}", opcoes: { metodo?: string; token?: string | null } = {}): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  const t = opcoes.token === undefined ? token() : opcoes.token;
  if (t !== null) headers.set("Authorization", `Bearer ${t}`);
  const metodo = opcoes.metodo ?? "POST";
  return new Request(`http://local/equipe/${rota}`, { method: metodo, headers, body: metodo === "GET" ? undefined : corpo });
}

/** Status, cabeçalhos e corpo, para comparar uma resposta com outra byte a byte. */
async function retrato(r: Response) {
  return { status: r.status, cabecalhos: [...r.headers.entries()].sort(), corpo: await r.text() };
}

const FORA = {
  status: 404,
  cabecalhos: [["content-type", "application/json"], ["sb-error-code", "NOT_FOUND"]],
  corpo: '{"code":"NOT_FOUND","message":"Requested function was not found"}',
};

Deno.test("equipe: cada rota do contrato chama a sua função com a conta e a sessão do token", async () => {
  for (const [rota, funcao] of Object.entries(ROTAS)) {
    const a = ambiente({ status: 200, corpo: { ok: rota } });
    const r = await handler(pedido(rota, '{"id":"x"}'), a.deps);
    assertEquals(r.status, 200);
    assertEquals(r.headers.get("Cache-Control"), "no-store");
    assertEquals(await r.json(), { ok: rota });
    assertEquals(a.chamadas, [{ funcao, conta: CONTA, sessao: SESSAO, corpo: '{"id":"x"}' }]);
  }
});

Deno.test("equipe: rota, método, sessão e lista erradas dão a mesma resposta, igual à de função inexistente", async () => {
  const casos: [string, Request, ReturnType<typeof ambiente>][] = [
    ["sem token", pedido("fila", "{}", { token: null }), ambiente({ status: 200, corpo: {} })],
    ["token malformado", new Request("http://local/equipe/fila", { method: "POST", headers: { Authorization: "Basic abc" } }), ambiente({ status: 200, corpo: {} })],
    ["sessão vencida", pedido("fila"), ambiente({ status: 200, corpo: {} }, { auth: 401 })],
    ["sessão recusada", pedido("fila"), ambiente({ status: 200, corpo: {} }, { auth: 403 })],
    ["token sem sessão", pedido("fila", "{}", { token: token(null) }), ambiente({ status: 200, corpo: {} })],
    ["rota que não existe", pedido("caso/apagar"), ambiente({ status: 200, corpo: {} })],
    ["nome de objeto", pedido("constructor"), ambiente({ status: 200, corpo: {} })],
    ["sem rota", new Request("http://local/equipe", { method: "POST" }), ambiente({ status: 200, corpo: {} })],
    ["GET", pedido("fila", "", { metodo: "GET" }), ambiente({ status: 200, corpo: {} })],
    ["OPTIONS", pedido("fila", "", { metodo: "OPTIONS" }), ambiente({ status: 200, corpo: {} })],
    ["fora da lista", pedido("fila"), ambiente({ status: 404, fora: true })],
    ["fora da lista, corpo ruim", pedido("caso", "nao e json"), ambiente({ status: 404, fora: true })],
  ];
  for (const [nome, req, a] of casos) {
    assertEquals(await retrato(await handler(req, a.deps)), FORA, nome);
    assertEquals(a.enviados, [], nome);
  }
});

Deno.test("equipe: corpo que não é JSON, ou grande demais, chega ao banco como null, depois de conferir quem chama", async () => {
  for (const corpo of ["nao e json", `{"texto":"${"a".repeat(5_000)}"}`]) {
    const a = ambiente({ status: 422, code: "campo_invalido", details: "corpo" });
    const r = await handler(pedido("caso/passar", corpo), a.deps);
    assertEquals(a.chamadas[0].corpo, "null");
    assertEquals(await r.json(), { code: "campo_invalido", message: "campo_invalido", details: "corpo", hint: null });
  }
  const vazio = ambiente({ status: 200, corpo: {} });
  await handler(pedido("entrada", ""), vazio.deps);
  assertEquals(vazio.chamadas[0].corpo, "{}");
});

Deno.test("equipe: texto que o jsonb recusa (NUL ou meio par substituto) segue como null, e quem está fora recebe o 404 de sempre", async () => {
  const corpos = [
    '{"codigo":"\\u0000"}',
    '{"texto":"\\udc00"}',
    '{"texto":"\\ud800 solto"}',
    '{"a\\u0000b":1}',
    '{"\\udfff":1}',
    '{"lista":[{"x":"\\u0000"}]}',
    '"\\u0000"',
  ];
  for (const corpo of corpos) {
    // Como o banco: o `::jsonb` estoura antes de a porta conferir a lista.
    const a = ambiente((c) => {
      if (/\\u(0000|d[89a-f][0-9a-f]{2})/i.test(c.corpo)) throw Object.assign(new Error("jsonb"), { code: "22P05" });
      return { status: 404, fora: true };
    });
    assertEquals(await retrato(await handler(pedido("caso", corpo), a.deps)), FORA, corpo);
    assertEquals(a.chamadas.map((c) => c.corpo), ["null"], corpo);
  }
  // Par substituto inteiro e barra escrita por extenso são texto comum.
  for (const corpo of ['{"texto":"\\ud83d\\ude00"}', '{"texto":"\\\\u0000"}']) {
    const a = ambiente({ status: 200, corpo: {} });
    await handler(pedido("caso/passar", corpo), a.deps);
    assertEquals(a.chamadas[0].corpo, JSON.stringify(JSON.parse(corpo)), corpo);
  }
});

Deno.test("equipe: recusa de estado leva o caso como está agora, e caso inexistente é 404 de regra", async () => {
  const caso = { situacao: "antes_de_assumir", id: "x" };
  const a = ambiente({ status: 409, code: "caso_mudou", details: null, caso });
  const r = await handler(pedido("caso/assumir"), a.deps);
  assertEquals(r.status, 409);
  assertEquals(await r.json(), { code: "caso_mudou", message: "caso_mudou", details: null, hint: null, caso });

  const b = ambiente({ status: 404, code: "nao_encontrado" });
  const s = await handler(pedido("caso"), b.deps);
  assertEquals(s.status, 404);
  assertEquals((await s.json()).code, "nao_encontrado");
});

Deno.test("equipe: o código vai por e-mail e não aparece na resposta", async () => {
  const a = ambiente({ status: 200, corpo: { reenviar_em_segundos: 60 }, codigo: "123456", para: "alguem@exemplo.invalid" });
  const r = await handler(pedido("codigo"), a.deps);
  const texto = await r.text();
  assertEquals(texto, '{"reenviar_em_segundos":60}');
  assertEquals(a.enviados.map((e) => e.para), ["alguem@exemplo.invalid"]);
  assert(a.enviados[0].texto.includes("123456"));
  assert(!a.enviados[0].assunto.includes("123456"), "o código não vai no assunto");
  assertEquals(a.naoSairam, []);
  assertEquals(a.contados, ["codigo"], "o código conta no dia, depois de sair");
});

Deno.test("equipe: e-mail que não sai responde 503 e anula o código", async () => {
  const a = ambiente(
    { status: 200, corpo: { reenviar_em_segundos: 60 }, codigo: "123456", para: "alguem@exemplo.invalid" },
    { envio: false },
  );
  const r = await handler(pedido("codigo"), a.deps);
  assertEquals(r.status, 503);
  assertEquals((await r.json()).code, "indisponivel");
  assertEquals(a.naoSairam, [CONTA]);
  assertEquals(a.contados, [], "o que não saiu não conta");
});

Deno.test("equipe: a falha da contagem não segura o código, e o registro não leva quem o recebeu", async () => {
  const a = ambiente({ status: 200, corpo: { reenviar_em_segundos: 60 }, codigo: "123456", para: "alguem@exemplo.invalid" });
  a.deps.sqlClient.contarEmail = () => Promise.reject(new Error("banco fora: alguem@exemplo.invalid"));
  const log: string[] = [];
  const original = console.error;
  console.error = (...x: unknown[]) => void log.push(x.join(" "));
  try {
    assertEquals((await handler(pedido("codigo"), a.deps)).status, 200);
  } finally {
    console.error = original;
  }
  assertEquals(a.enviados.length, 1);
  assertEquals(a.naoSairam, []);
  assertEquals(log, ["equipe: o e-mail do código saiu e não foi contado"]);
});

Deno.test("equipe: erro do banco vira 503, e o registro da função não leva o que foi digitado", async () => {
  const linhas: string[] = [];
  const original = console.error;
  console.error = (...x: unknown[]) => void linhas.push(x.join(" "));
  try {
    const a = ambiente({ status: 200, corpo: {} });
    a.deps.sqlClient.chamar = () => Promise.reject(Object.assign(new Error("falhou com o relato secreto"), { code: "57014" }));
    const r = await handler(pedido("caso/passar", '{"texto":"relato secreto"}'), a.deps);
    assertEquals(r.status, 503);
    assertEquals(linhas, ["equipe: o banco recusou equipe_passar 57014"]);
  } finally {
    console.error = original;
  }
});

Deno.test("equipe: falha do Auth é 503, e nada é chamado", async () => {
  const a = ambiente({ status: 200, corpo: {} }, { auth: 500 });
  const r = await handler(pedido("fila"), a.deps);
  assertEquals(r.status, 503);
  assertEquals(a.chamadas, []);
});

Deno.test("equipe: a rota sai do fim do endereço, com ou sem o prefixo das funções", () => {
  assertEquals(rotaDe("http://x/functions/v1/equipe/caso/assumir"), "equipe_assumir");
  assertEquals(rotaDe("http://x/equipe/caso/"), "equipe_caso_abrir");
  assertEquals(rotaDe("http://x/equipe/caso/assumir/mais"), null);
  assertEquals(rotaDe("http://x/outra/fila"), null);
});

Deno.test("equipe: sessão do token e e-mail do código", () => {
  assertEquals(sessaoDoToken(token()), SESSAO);
  assertEquals(sessaoDoToken("isso.nao.e"), null);
  assertEquals(emailDoCodigo("a@exemplo.invalid", "000000").assunto, "Frila: código da área da equipe");
});
