import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import {
  handler,
  HandlerDeps,
  lerCorpo,
  PISO_PADRAO_MS,
  Resultado,
  TAMANHO_MAXIMO,
} from "./index.ts";

// Dados sintéticos. A chave de assinatura é inventada para o teste.
const SEGREDO = "a1".repeat(32);
const AGORA = 1_800_000_000;
const CHAVE = "7B84C3E2-8E3B-4F9E-A0E2-1A2B3C4D5E6F";
const IP = "189.6.1.1";
const AVISO = {
  nome: "Quiteria Avisante",
  email: "quiteria@aviso.invalid",
  papel: "vitima",
  motivo: "conteudo_intimo",
  conteudo: "foto_perfil",
  perfil_nome: "Joana Prado",
  relato: "Relato sintético do aviso",
  chave: CHAVE,
};
const ACHOU: Resultado = {
  status: 200,
  corpo: { protocolo: "p-1", criada_em: "2027-01-11T12:00:00+00:00" },
};

async function assinar(
  ip: string,
  escopo: string,
  carimbo = AGORA,
  segredo = SEGREDO,
): Promise<Record<string, string>> {
  const chave = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(segredo),
    { name: "HMAC", hash: "SHA-256" },
    false,
    [
      "sign",
    ],
  );
  const mac = await crypto.subtle.sign(
    "HMAC",
    chave,
    new TextEncoder().encode(`v1|${ip}|${carimbo}|${escopo}`),
  );
  const hex = [...new Uint8Array(mac)].map((b) =>
    b.toString(16).padStart(2, "0")
  ).join("");
  return {
    "x-frila-ip-visitante": ip,
    "x-frila-ip-carimbo": String(carimbo),
    "x-frila-ip-assinatura": `v1;k=k1;${hex}`,
  };
}

function pedido(
  corpo: unknown = AVISO,
  cabecalhos: Record<string, string> = {},
  metodo = "POST",
): Request {
  return new Request("http://funcoes.invalid/functions/v1/notificar-conteudo", {
    method: metodo,
    headers: { "Content-Type": "application/json", ...cabecalhos },
    body: metodo === "POST"
      ? (typeof corpo === "string" ? corpo : JSON.stringify(corpo))
      : undefined,
  });
}

function ambiente(resultado: Resultado | Error = ACHOU, demora = 0) {
  const chamadas: { corpo: Record<string, unknown>; ip: string | null }[] = [];
  const esperas: number[] = [];
  let agora = 0;
  const deps: HandlerDeps = {
    sqlClient: {
      notificar: (corpo, ip) => {
        chamadas.push({ corpo: JSON.parse(corpo), ip });
        agora += demora;
        return resultado instanceof Error
          ? Promise.reject(resultado)
          : Promise.resolve(resultado);
      },
    },
    pisoMs: 1_000,
    relogio: () => agora,
    esperar: (ms) => {
      esperas.push(ms);
      return Promise.resolve();
    },
    ip: { chavesBrutas: `k1:${SEGREDO}`, agoraSegundos: AGORA },
  };
  return { deps, chamadas, esperas };
}

Deno.test("aviso: manda o corpo ao banco e devolve o protocolo", async () => {
  const a = ambiente();
  const r = await handler(pedido(), a.deps);
  assertEquals(r.status, 200);
  assertEquals(await r.json(), ACHOU.corpo);
  assertEquals(r.headers.get("Cache-Control"), "no-store");
  assertEquals(a.chamadas, [{ corpo: AVISO, ip: null }]);
});

Deno.test("aviso: a assinatura feita para este aviso, com a chave em minúsculas, entrega o endereço", async () => {
  const a = ambiente();
  await handler(
    pedido(
      AVISO,
      await assinar(IP, `notificar_conteudo|${CHAVE.toLowerCase()}`),
    ),
    a.deps,
  );
  assertEquals(a.chamadas[0].ip, IP);
});

Deno.test("aviso: assinatura que não vale nunca recusa, só tira a origem", async () => {
  const escopo = `notificar_conteudo|${CHAVE.toLowerCase()}`;
  const boa = await assinar(IP, escopo);
  const casos: [string, Record<string, string>, HandlerDeps["ip"]?][] = [
    ["de chamada anônima", await assinar(IP, "anon")],
    [
      "de outro aviso",
      await assinar(
        IP,
        "notificar_conteudo|00000000-0000-4000-8000-000000000000",
      ),
    ],
    ["com o endereço trocado", { ...boa, "x-frila-ip-visitante": "189.6.1.2" }],
    ["vencida", await assinar(IP, escopo, AGORA - 61)],
    ["de outro segredo", await assinar(IP, escopo, AGORA, "b2".repeat(32))],
    ["incompleta", { "x-frila-ip-visitante": IP }],
    ["sem chave no servidor", boa, { chavesBrutas: "", agoraSegundos: AGORA }],
  ];
  for (const [nome, cabecalhos, ip] of casos) {
    const a = ambiente();
    const r = await handler(
      pedido(AVISO, cabecalhos),
      ip ? { ...a.deps, ip } : a.deps,
    );
    await r.body?.cancel();
    assertEquals(r.status, 200, nome);
    assertEquals(a.chamadas[0].ip, null, nome);
  }
});

Deno.test("aviso: a resposta leva o piso, ache depressa ou devagar, e não espera o que já passou dele", async () => {
  for (
    const [demora, esperado] of [[40, [960]], [900, [100]], [
      1_200,
      [],
    ]] as const
  ) {
    const a = ambiente(ACHOU, demora);
    const r = await handler(pedido(), a.deps);
    await r.body?.cancel();
    assertEquals(a.esperas, [...esperado], `banco em ${demora} ms`);
  }
});

Deno.test("aviso: o piso vale quando nada o configura", async () => {
  const a = ambiente();
  delete a.deps.pisoMs;
  const r = await handler(pedido(), a.deps);
  await r.body?.cancel();
  assertEquals(a.esperas, [PISO_PADRAO_MS]);
});

Deno.test("aviso: a recusa do banco passa como está, sem espera", async () => {
  const a = ambiente({
    status: 422,
    code: "campo_obrigatorio",
    details: "relato",
  });
  const r = await handler(pedido(), a.deps);
  assertEquals(r.status, 422);
  assertEquals(await r.json(), {
    code: "campo_obrigatorio",
    message: "campo_obrigatorio",
    details: "relato",
  });
  assertEquals(a.esperas, []);
});

Deno.test("aviso: banco fora é 503, e o registro da função não leva o que foi digitado", async () => {
  const a = ambiente(
    Object.assign(new Error(`falhou para ${AVISO.email}: ${AVISO.relato}`), {
      code: "57014",
    }),
  );
  const linhas: string[] = [];
  const original = console.error;
  console.error = (...args: unknown[]) => void linhas.push(args.join(" "));
  try {
    const r = await handler(pedido(), a.deps);
    assertEquals(r.status, 503);
    assertEquals((await r.json()).code, "indisponivel");
  } finally {
    console.error = original;
  }
  assertEquals(linhas, ["notificar-conteudo: o banco recusou 57014"]);
});

Deno.test("aviso: sem endereço de banco configurado é 503", async () => {
  const r = await handler(pedido(), { dbUrl: "" });
  assertEquals(r.status, 503);
  await r.body?.cancel();
});

Deno.test("aviso: só POST", async () => {
  for (const metodo of ["GET", "PUT", "DELETE", "OPTIONS"]) {
    const a = ambiente();
    const r = await handler(pedido(AVISO, {}, metodo), a.deps);
    await r.body?.cancel();
    assertEquals(r.status, 405, metodo);
    assertEquals(a.chamadas, []);
  }
});

Deno.test("aviso: corpo que não se lê é 422 e não chega ao banco", async () => {
  const casos = [
    "",
    "{",
    "[]",
    '"texto"',
    "null",
    JSON.stringify({ ...AVISO, relato: "com\u0000nulo" }),
    "a".repeat(TAMANHO_MAXIMO + 1),
  ];
  for (const texto of casos) {
    const a = ambiente();
    const r = await handler(pedido(texto), a.deps);
    assertEquals(r.status, 422);
    assertEquals((await r.json()).details, "corpo");
    assertEquals(a.chamadas, []);
  }
  assert(lerCorpo(JSON.stringify({ ...AVISO, relato: "é".repeat(2_000) })));
});

Deno.test("aviso: chave que não é texto não quebra a conferência da origem", async () => {
  const a = ambiente({ status: 422, code: "campo_invalido", details: "chave" });
  const r = await handler(
    pedido({ ...AVISO, chave: 7 }, await assinar(IP, "notificar_conteudo|7")),
    a.deps,
  );
  await r.body?.cancel();
  assertEquals(a.chamadas[0].ip, null);
});
