// Testes da Edge Function moderar-midia (cartão B4c · RN37 · RN15).
//
// Tudo por injeção de dependência: nem rede, nem banco, nem provedor de verdade. O que o
// suíte precisa provar não é "retornou 200", é a regra de FALHA FECHADA: qualquer dúvida
// mantém a mídia `em_analise`, não a publica e não tira a mensagem da fila. Por isso o
// mundo em memória abaixo (Storage, `privado.midia`, fila e consumo do provedor) tem a
// semântica real das consultas, e cada teste olha o estado final dele, não só a resposta.
//
// Os JPEGs são reais (codificados com jpeg-js), porque sanitizar e gerar miniatura sobre
// bytes inventados provaria só que o teste concorda consigo mesmo.

import { assert, assertEquals, assertFalse, assertRejects } from "jsr:@std/assert@1.0.19";
import jpeg from "npm:jpeg-js@0.4.4";
import {
  caminhoMiniatura,
  confirmarAvisoViaFuncao,
  criarProvedor,
  dimensoesValidas,
  TIMEOUT_GRAVACAO_TRAVADA_MS,
  ErroConfiguracao,
  ErroMiniaturaExcedeMemoria,
  ErroProvedor,
  gerarMiniaturaJpeg,
  handler,
  HandlerDeps,
  imagemDeTeste,
  Liberacao,
  liberarViaFuncao,
  Conferencia,
  marcaDaFoto,
  PedidoDeCodigo,
  Publicacao,
  lerParadaDoBanco,
  registrarFalhaNoBanco,
  HOST_PROD,
  lerTetoMensal,
  PERCENTUAL_AVISO_COTA,
  reservarViaFuncao,
  MensagemDaPessoa,
  MensagemModeracao,
  MOTIVOS_RECUSA,
  provedorAzure,
  provedorLocal,
  provedorOpenAI,
  ProvedorModeracao,
  ResultadoReserva,
  sanitizarJpeg,
  VereditoGuardado,
  temMagicBytesJpeg,
} from "./index.ts";

const MOCK_URL = "http://127.0.0.1:54321";
const MOCK_SERVICE_ROLE = "service-role-key-mock";
const MOCK_SECRET = "segredo-agendador-mock";
const MOCK_DB_URL = "postgresql://mock:mock@localhost:5432/mock";

const MIDIA_1 = "b4c00000-0000-4000-8000-000000000001";
const MIDIA_2 = "b4c00000-0000-4000-8000-000000000002";

// ---------------------------------------------------------------------------------------
// Fábrica de JPEGs
// ---------------------------------------------------------------------------------------

function fazerJpeg(largura: number, altura: number): Uint8Array {
  const dados = new Uint8Array(largura * altura * 4);
  for (let y = 0; y < altura; y++) {
    for (let x = 0; x < largura; x++) {
      const p = (y * largura + x) * 4;
      dados[p] = (x * 255 / largura) | 0;
      dados[p + 1] = (y * 255 / altura) | 0;
      dados[p + 2] = 128;
      dados[p + 3] = 255;
    }
  }
  // Na forma limpa, como os arquivos que a função grava: o codificador põe um APP0 que o sanitizador tira.
  const codificada = new Uint8Array(jpeg.encode({ data: dados, width: largura, height: altura }, 85).data);
  const limpa = sanitizarJpeg(codificada);
  return limpa.ok ? limpa.sanitizado : codificada;
}

function segmento(marcador: number, corpo: Uint8Array): Uint8Array {
  const tamanho = corpo.length + 2;
  return Uint8Array.of(0xff, marcador, tamanho >> 8, tamanho & 0xff, ...corpo);
}

function texto(s: string): Uint8Array {
  return new TextEncoder().encode(s);
}

function juntar(...partes: Uint8Array[]): Uint8Array {
  const saida = new Uint8Array(partes.reduce((n, p) => n + p.length, 0));
  let pos = 0;
  for (const p of partes) {
    saida.set(p, pos);
    pos += p.length;
  }
  return saida;
}

function contem(bytes: Uint8Array, trecho: string): boolean {
  return new TextDecoder("latin1").decode(bytes).includes(trecho);
}

/** Insere segmentos logo depois do SOI. */
function injetarDepoisDoSoi(b: Uint8Array, ...segmentos: Uint8Array[]): Uint8Array {
  return juntar(b.subarray(0, 2), ...segmentos, b.subarray(2));
}

const EXIF_COM_GPS = segmento(
  0xe1,
  texto("Exif\0\0MM GPSLatitude=-15.7942 GPSLongitude=-47.8822 Make=Apple Model=iPhone"),
);

/** Reescreve largura e altura no SOF0 sem tocar no resto (a validação não decodifica). */
function comDimensoes(b: Uint8Array, largura: number, altura: number): Uint8Array {
  const copia = b.slice();
  let i = 2;
  while (i < copia.length) {
    const m = copia[i + 1];
    const tamanho = (copia[i + 2] << 8) | copia[i + 3];
    if (m === 0xc0) {
      copia[i + 5] = altura >> 8;
      copia[i + 6] = altura & 0xff;
      copia[i + 7] = largura >> 8;
      copia[i + 8] = largura & 0xff;
      return copia;
    }
    i += 2 + tamanho;
  }
  throw new Error("SOF0 não encontrado no JPEG de teste");
}

/** JPEG progressivo (SOF2) sintético, com duas varreduras, preenchimento, RST e lixo no fim. */
function fazerProgressivoSintetico(largura: number, altura: number): { entrada: Uint8Array; esperado: Uint8Array } {
  const sof2 = segmento(0xc2, Uint8Array.of(8, altura >> 8, altura & 0xff, largura >> 8, largura & 0xff, 1, 1, 0x11, 0));
  const dht = segmento(0xc4, Uint8Array.of(0xaa, 0xbb));
  const sos = segmento(0xda, Uint8Array.of(1, 1, 0, 0, 0x3f, 0));
  const varredura1 = Uint8Array.of(0x12, 0xff, 0x00, 0x34, 0xff, 0xd0, 0x56, 0x78);
  const varredura2 = Uint8Array.of(0x9a, 0xbc);
  const soi = Uint8Array.of(0xff, 0xd8);
  const eoi = Uint8Array.of(0xff, 0xd9);
  const corpo = juntar(soi, sof2, dht, sos, varredura1, Uint8Array.of(0xff), dht, sos, varredura2, eoi);
  return { entrada: juntar(corpo, Uint8Array.of(0xde, 0xad, 0xbe, 0xef)), esperado: corpo };
}

// ---------------------------------------------------------------------------------------
// Sanitização: magic bytes, dimensões, metadados
// ---------------------------------------------------------------------------------------

Deno.test("magic bytes: só FF D8 FF é JPEG", () => {
  assert(temMagicBytesJpeg(fazerJpeg(200, 200)));
  assertFalse(temMagicBytesJpeg(Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a))); // PNG
  assertFalse(temMagicBytesJpeg(Uint8Array.of(0xff, 0xd8, 0x00, 0xe0))); // FF D8 sem o terceiro FF
  assertFalse(temMagicBytesJpeg(Uint8Array.of(0xff, 0xd8, 0xff))); // curto demais
  assertFalse(temMagicBytesJpeg(new Uint8Array(0)));
  assertFalse(temMagicBytesJpeg(texto("GIF89a-isto-nao-e-jpeg")));
});

Deno.test("sanitizar: arquivo que não é JPEG falha com formato_invalido", () => {
  const r = sanitizarJpeg(Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0));
  assertEquals(r.ok, false);
  if (!r.ok) assertEquals(r.motivo, "formato_invalido");
});

Deno.test("sanitizar: lê largura e altura no SOF0 (baseline)", () => {
  const r = sanitizarJpeg(fazerJpeg(320, 240));
  assert(r.ok);
  if (r.ok) {
    assertEquals(r.largura, 320);
    assertEquals(r.altura, 240);
  }
});

Deno.test("sanitizar: lê largura e altura no SOF2 (progressivo) e preserva as duas varreduras", () => {
  const { entrada, esperado } = fazerProgressivoSintetico(640, 480);
  const r = sanitizarJpeg(entrada);
  assert(r.ok);
  if (r.ok) {
    assertEquals(r.largura, 640);
    assertEquals(r.altura, 480);
    assertEquals(r.sanitizado, esperado); // nada além do lixo depois do EOI foi tocado
  }
});

Deno.test("sanitizar: remove APP1 (EXIF/GPS), APP13 e COM, e a imagem continua decodificando", () => {
  const original = injetarDepoisDoSoi(
    fazerJpeg(300, 200),
    EXIF_COM_GPS,
    segmento(0xed, texto("Photoshop 3.0 IPTC Byline=Fulano")),
    segmento(0xfe, texto("comentario-com-nome-do-titular")),
  );
  assert(contem(original, "GPSLatitude"));
  assert(contem(original, "iPhone"));

  const r = sanitizarJpeg(original);
  assert(r.ok);
  if (!r.ok) return;
  assertFalse(contem(r.sanitizado, "GPSLatitude"));
  assertFalse(contem(r.sanitizado, "Exif"));
  assertFalse(contem(r.sanitizado, "iPhone"));
  assertFalse(contem(r.sanitizado, "Photoshop"));
  assertFalse(contem(r.sanitizado, "comentario-com-nome"));
  assert(r.sanitizado.length < original.length);

  const lido = jpeg.decode(r.sanitizado, { useTArray: true });
  assertEquals(lido.width, 300);
  assertEquals(lido.height, 200);
});

Deno.test("sanitizar: só fica o que a imagem precisa, e a foto abre igual antes e depois", () => {
  const miniatura = fazerJpeg(16, 16);
  const icc = segmento(0xe2, texto("ICC_PROFILE\0\x01\x01perfil-sintetico"));
  const adobe = segmento(0xee, juntar(texto("Adobe"), Uint8Array.of(0, 100, 0, 0, 0, 0, 1)));
  const original = injetarDepoisDoSoi(
    fazerJpeg(320, 240),
    segmento(0xe0, juntar(texto("JFXX\0"), Uint8Array.of(0x10), miniatura)),
    EXIF_COM_GPS,
    segmento(0xe1, texto("http://ns.adobe.com/xap/1.0/\0<x:xmpmeta>Fulano</x:xmpmeta>")),
    icc,
    segmento(0xe2, texto("MPF\0segunda-imagem")),
    segmento(0xe4, texto("dado-do-aparelho")),
    segmento(0xed, texto("Photoshop 3.0 IPTC Byline=Fulano")),
    adobe,
    segmento(0xfe, texto("comentario-com-nome-do-titular")),
  );
  const r = sanitizarJpeg(original);
  assert(r.ok);
  if (!r.ok) return;
  for (const some of ["JFXX", "JFIF", "Exif", "GPSLatitude", "xmpmeta", "MPF", "dado-do-aparelho", "Photoshop", "comentario-com-nome"]) {
    assertFalse(contem(r.sanitizado, some), some);
  }
  assert(contem(r.sanitizado, "ICC_PROFILE") && contem(r.sanitizado, "Adobe"));
  const antes = jpeg.decode(original, { useTArray: true }), depois = jpeg.decode(r.sanitizado, { useTArray: true });
  assertEquals([depois.width, depois.height], [antes.width, antes.height]);
  assertEquals(depois.data, antes.data);
});

Deno.test("sanitizar: quadro sem imagem é recusado", () => {
  const sof = segmento(0xc0, Uint8Array.of(8, 0, 200, 0, 200, 1, 1, 0x11, 0));
  const sos = segmento(0xda, Uint8Array.of(1, 1, 0, 0, 0x3f, 0));
  const casos: Record<string, Uint8Array> = {
    "sem SOS": juntar(Uint8Array.of(0xff, 0xd8), sof, Uint8Array.of(0xff, 0xd9)),
    "SOS sem dados": juntar(Uint8Array.of(0xff, 0xd8), sof, sos, Uint8Array.of(0xff, 0xd9)),
  };
  for (const [nome, bytes] of Object.entries(casos)) assertEquals(sanitizarJpeg(bytes).ok, false, nome);
});

Deno.test("sanitizar: bytes depois do EOI são descartados", () => {
  const limpo = fazerJpeg(200, 200);
  const r = sanitizarJpeg(juntar(limpo, texto("PAYLOAD-ESCONDIDO-DEPOIS-DO-EOI")));
  assert(r.ok);
  if (r.ok) {
    assertFalse(contem(r.sanitizado, "PAYLOAD-ESCONDIDO"));
    const semPayload = sanitizarJpeg(limpo);
    assert(semPayload.ok);
    if (semPayload.ok) assertEquals(r.sanitizado, semPayload.sanitizado);
  }
});

Deno.test("sanitizar: é idempotente (sanitizar o já sanitizado não muda nada)", () => {
  const primeiro = sanitizarJpeg(injetarDepoisDoSoi(fazerJpeg(250, 250), EXIF_COM_GPS));
  assert(primeiro.ok);
  if (!primeiro.ok) return;
  const segundo = sanitizarJpeg(primeiro.sanitizado);
  assert(segundo.ok);
  if (segundo.ok) assertEquals(segundo.sanitizado, primeiro.sanitizado);
});

Deno.test("sanitizar: estrutura quebrada falha fechada", () => {
  const valido = fazerJpeg(200, 200);
  const casos: Record<string, Uint8Array> = {
    "truncado, sem EOI": valido.subarray(0, valido.length - 2),
    "truncado no meio de um segmento": valido.subarray(0, 40),
    "tamanho de segmento maior que o arquivo": juntar(Uint8Array.of(0xff, 0xd8), Uint8Array.of(0xff, 0xe0, 0xff, 0xff, 0x00)),
    "tamanho de segmento menor que 2": juntar(Uint8Array.of(0xff, 0xd8), Uint8Array.of(0xff, 0xe0, 0x00, 0x01)),
    "sem SOF antes do SOS": juntar(Uint8Array.of(0xff, 0xd8), segmento(0xda, Uint8Array.of(1, 1, 0, 0, 0x3f, 0)), Uint8Array.of(1, 2, 0xff, 0xd9)),
    "EOI sem SOF": Uint8Array.of(0xff, 0xd8, 0xff, 0xd9, 0, 0),
    "SOI repetido": juntar(Uint8Array.of(0xff, 0xd8), Uint8Array.of(0xff, 0xd8, 0xff, 0xe0, 0, 2)),
    "lixo no lugar do marcador": juntar(Uint8Array.of(0xff, 0xd8, 0xff), Uint8Array.of(0xe0, 0, 2), Uint8Array.of(0x41, 0x42, 0x43, 0x44)),
  };
  for (const [nome, bytes] of Object.entries(casos)) {
    assertEquals(sanitizarJpeg(bytes).ok, false, nome);
  }
});

Deno.test("sanitizar: SOF que não é baseline nem progressivo (SOF1, SOF3, aritmético) é recusado", () => {
  for (const marcador of [0xc1, 0xc3, 0xc5, 0xc9, 0xcf]) {
    const sof = segmento(marcador, Uint8Array.of(8, 0, 200, 0, 200, 1, 1, 0x11, 0));
    const bytes = juntar(
      Uint8Array.of(0xff, 0xd8),
      sof,
      segmento(0xda, Uint8Array.of(1, 1, 0, 0, 0x3f, 0)),
      Uint8Array.of(0x01, 0xff, 0xd9),
    );
    assertEquals(sanitizarJpeg(bytes).ok, false, `SOF 0x${marcador.toString(16)}`);
  }
});

Deno.test("sanitizar: dois SOF no mesmo arquivo é recusado (ambiguidade de dimensão)", () => {
  const sof = segmento(0xc0, Uint8Array.of(8, 0, 200, 0, 200, 1, 1, 0x11, 0));
  const bytes = juntar(Uint8Array.of(0xff, 0xd8), sof, sof, segmento(0xda, Uint8Array.of(1, 1, 0, 0, 0x3f, 0)), Uint8Array.of(1, 0xff, 0xd9));
  assertEquals(sanitizarJpeg(bytes).ok, false);
});

Deno.test("dimensões: 200..5000 por lado e proporção entre 0,5 e 2,0", () => {
  assert(dimensoesValidas(200, 200));
  assert(dimensoesValidas(5000, 5000));
  assert(dimensoesValidas(200, 400)); // proporção 0,5 exata
  assert(dimensoesValidas(400, 200)); // proporção 2,0 exata
  assertFalse(dimensoesValidas(199, 300));
  assertFalse(dimensoesValidas(300, 199));
  assertFalse(dimensoesValidas(5001, 3000));
  assertFalse(dimensoesValidas(3000, 5001));
  assertFalse(dimensoesValidas(200, 410)); // 0,487
  assertFalse(dimensoesValidas(410, 200)); // 2,05
  assertFalse(dimensoesValidas(0, 0));
  assertFalse(dimensoesValidas(4000, 1900)); // 2,1
});

Deno.test("miniatura: lado maior em 256 px, proporção mantida e JPEG decodificável", () => {
  const miniatura = gerarMiniaturaJpeg(fazerJpeg(600, 300));
  assert(temMagicBytesJpeg(miniatura));
  const lida = jpeg.decode(miniatura, { useTArray: true });
  assertEquals(lida.width, 256);
  assertEquals(lida.height, 128);
});

Deno.test("miniatura: imagem pequena não é ampliada", () => {
  const lida = jpeg.decode(gerarMiniaturaJpeg(fazerJpeg(200, 150)), { useTArray: true });
  assertEquals(lida.width, 200);
  assertEquals(lida.height, 150);
});

Deno.test("miniatura: não carrega metadados", () => {
  const entrada = injetarDepoisDoSoi(fazerJpeg(300, 300), EXIF_COM_GPS);
  assertFalse(contem(gerarMiniaturaJpeg(entrada), "GPSLatitude"));
});

Deno.test("miniatura: imagem grande demais para a memória lança erro próprio (não derruba o worker)", () => {
  // O jpeg-js confere a memória pelas dimensões do SOF, antes de decodificar um pixel.
  const grande = comDimensoes(fazerJpeg(300, 300), 4000, 3000);
  try {
    gerarMiniaturaJpeg(grande);
    throw new Error("deveria lançar");
  } catch (err) {
    assert(err instanceof ErroMiniaturaExcedeMemoria, String(err));
  }
});

Deno.test("miniatura: caminho segue perfil/<midia_id>_thumb.jpg", () => {
  assertEquals(caminhoMiniatura(MIDIA_1), `perfil/${MIDIA_1}_thumb.jpg`);
});

// ---------------------------------------------------------------------------------------
// Provedores de moderação
// ---------------------------------------------------------------------------------------

interface ChamadaHttp {
  url: string;
  metodo: string;
  cabecalhos: Record<string, string>;
  corpo: unknown;
}

function fetchGravando(
  responder: (c: ChamadaHttp) => Response | Promise<Response>,
): { fetchFn: typeof fetch; chamadas: ChamadaHttp[] } {
  const chamadas: ChamadaHttp[] = [];
  const fetchFn = async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    const chamada: ChamadaHttp = {
      url,
      metodo: init?.method ?? "GET",
      cabecalhos: { ...(init?.headers as Record<string, string> ?? {}) },
      corpo: typeof init?.body === "string" ? JSON.parse(init.body) : init?.body,
    };
    chamadas.push(chamada);
    return await responder(chamada);
  };
  return { fetchFn: fetchFn as unknown as typeof fetch, chamadas };
}

function json(corpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json" } });
}

const ENTRADA = { original: fazerJpeg(200, 200), miniatura: fazerJpeg(200, 200) };

Deno.test("provedor local: aprova, determinístico, sem tocar na rede", async () => {
  const p = provedorLocal();
  assertEquals(p.nome, "local");
  assertEquals(p.externo, false);
  assertEquals(await p.analisar(ENTRADA), { aprovada: true });
  assertEquals(await p.analisar(ENTRADA), { aprovada: true });
});

Deno.test("provedor openai: envia a imagem em data URL com a chave e respeita `flagged`", async () => {
  const { fetchFn, chamadas } = fetchGravando(() => json({ results: [{ flagged: false }] }));
  const p = provedorOpenAI("chave-openai-mock", fetchFn);
  assertEquals(p.nome, "openai");
  assertEquals(p.externo, true);
  assertEquals(await p.analisar(ENTRADA), { aprovada: true });

  assertEquals(chamadas.length, 1);
  assertEquals(chamadas[0].url, "https://api.openai.com/v1/moderations");
  assertEquals(chamadas[0].metodo, "POST");
  assertEquals(chamadas[0].cabecalhos["Authorization"], "Bearer chave-openai-mock");
  const corpo = chamadas[0].corpo as { model: string; input: Array<{ type: string; image_url: { url: string } }> };
  assertEquals(corpo.model, "omni-moderation-latest");
  assertEquals(corpo.input[0].type, "image_url");
  assert(corpo.input[0].image_url.url.startsWith("data:image/jpeg;base64,/9j/"));
});

Deno.test("provedor openai: flagged=true reprova", async () => {
  const { fetchFn } = fetchGravando(() => json({ results: [{ flagged: true, categories: { sexual: true } }] }));
  assertEquals(await provedorOpenAI("k", fetchFn).analisar(ENTRADA), { aprovada: false });
});

Deno.test("provedor openai: erro de HTTP, rede, corpo ilegível ou inesperado vira ErroProvedor (nunca aprova)", async () => {
  const casos: Array<[string, () => Response | Promise<Response>, number]> = [
    ["HTTP 500", () => json({}, 500), 500],
    ["HTTP 429", () => json({}, 429), 429],
    ["HTTP 401", () => json({}, 401), 401],
    ["rede", () => Promise.reject(new TypeError("rede caiu")) as unknown as Response, 0],
    ["timeout", () => Promise.reject(new DOMException("tempo", "TimeoutError")) as unknown as Response, 0],
    ["corpo ilegível", () => new Response("<html>", { status: 200 }), 200],
    ["sem results", () => json({}), 200],
    ["flagged não booleano", () => json({ results: [{ flagged: "sim" }] }), 200],
  ];
  for (const [nome, responder, statusEsperado] of casos) {
    const { fetchFn } = fetchGravando(responder);
    try {
      await provedorOpenAI("k", fetchFn).analisar(ENTRADA);
      throw new Error(`${nome}: deveria lançar`);
    } catch (err) {
      assert(err instanceof ErroProvedor, `${nome}: ${err}`);
      assertEquals((err as ErroProvedor).status, statusEsperado, nome);
    }
  }
});

Deno.test("provedor azure: endpoint, chave, categorias e limiar de severidade", async () => {
  const severidades: number[][] = [[0, 0], [2, 2], [4, 0], [0, 6]];
  const esperado = [true, true, false, false];
  for (let i = 0; i < severidades.length; i++) {
    const [sexual, violencia] = severidades[i];
    const { fetchFn, chamadas } = fetchGravando(() =>
      json({ categoriesAnalysis: [{ category: "Sexual", severity: sexual }, { category: "Violence", severity: violencia }] })
    );
    const p = provedorAzure("chave-azure-mock", "https://frila.cognitiveservices.azure.com/", fetchFn);
    assertEquals(p.nome, "azure");
    assertEquals(p.externo, true);
    assertEquals((await p.analisar(ENTRADA)).aprovada, esperado[i], `severidades ${severidades[i]}`);

    assertEquals(chamadas[0].url, "https://frila.cognitiveservices.azure.com/contentsafety/image:analyze?api-version=2023-10-01");
    assertEquals(chamadas[0].cabecalhos["Ocp-Apim-Subscription-Key"], "chave-azure-mock");
    const corpo = chamadas[0].corpo as { image: { content: string }; categories: string[] };
    assertEquals(corpo.categories, ["Sexual", "Violence"]);
    assert(corpo.image.content.startsWith("/9j/"));
  }
});

Deno.test("provedor azure: acima de 4 MB manda a miniatura em vez do original", async () => {
  const { fetchFn, chamadas } = fetchGravando(() => json({ categoriesAnalysis: [{ category: "Sexual", severity: 0 }, { category: "Violence", severity: 0 }] }));
  const grande = new Uint8Array(4 * 1024 * 1024 + 1);
  grande.set([0xff, 0xd8, 0xff]);
  const miniatura = fazerJpeg(200, 200);
  await provedorAzure("k", "https://x.example", fetchFn).analisar({ original: grande, miniatura });
  const enviado = (chamadas[0].corpo as { image: { content: string } }).image.content;
  assertEquals(enviado.length, btoa(String.fromCharCode(...miniatura)).length);
});

Deno.test("provedor azure: falha de HTTP ou resposta sem análise vira ErroProvedor", async () => {
  const casos: Array<() => Response> = [
    () => json({}, 503),
    () => json({}),
    () => json({ categoriesAnalysis: [] }),
    () => json({ categoriesAnalysis: [{ category: "Sexual" }] }),
  ];
  for (const responder of casos) {
    const { fetchFn } = fetchGravando(responder);
    try {
      await provedorAzure("k", "https://x.example", fetchFn).analisar(ENTRADA);
      throw new Error("deveria lançar");
    } catch (err) {
      assert(err instanceof ErroProvedor);
    }
  }
});

Deno.test("criarProvedor: padrão é local; exige credenciais; rejeita nome desconhecido e mock por ambiente", () => {
  const nada = fetchGravando(() => json({})).fetchFn;
  assertEquals(criarProvedor({}, nada).nome, "local");
  assertEquals(criarProvedor({ MODERACAO_PROVEDOR: "  " }, nada).nome, "local");
  assertEquals(criarProvedor({ MODERACAO_PROVEDOR: "LOCAL" }, nada).nome, "local");
  assertEquals(criarProvedor({ MODERACAO_PROVEDOR: "openai", OPENAI_API_KEY: "k" }, nada).nome, "openai");
  assertEquals(
    criarProvedor({ MODERACAO_PROVEDOR: "azure", AZURE_CONTENT_SAFETY_KEY: "k", AZURE_CONTENT_SAFETY_ENDPOINT: "https://e" }, nada).nome,
    "azure",
  );

  const invalidos: Array<Record<string, string>> = [
    { MODERACAO_PROVEDOR: "openai" },
    { MODERACAO_PROVEDOR: "azure", AZURE_CONTENT_SAFETY_KEY: "k" },
    { MODERACAO_PROVEDOR: "azure", AZURE_CONTENT_SAFETY_ENDPOINT: "https://e" },
    { MODERACAO_PROVEDOR: "mock" },
    { MODERACAO_PROVEDOR: "google" },
  ];
  for (const env of invalidos) {
    try {
      criarProvedor(env, nada);
      throw new Error(`deveria lançar para ${JSON.stringify(env)}`);
    } catch (err) {
      assert(err instanceof ErroConfiguracao, String(err));
    }
  }
});

Deno.test("teto mensal: padrão 5000 (cota gratuita), aceita inteiro >= 0, rejeita o resto", () => {
  assertEquals(lerTetoMensal({}), 5000);
  assertEquals(lerTetoMensal({ MODERACAO_TETO_MENSAL: "" }), 5000);
  assertEquals(lerTetoMensal({ MODERACAO_TETO_MENSAL: "120" }), 120);
  assertEquals(lerTetoMensal({ MODERACAO_TETO_MENSAL: "0" }), 0);
  for (const ruim of ["-1", "abc", "1.5", "1e3x"]) {
    try {
      lerTetoMensal({ MODERACAO_TETO_MENSAL: ruim });
      throw new Error(`deveria lançar para ${ruim}`);
    } catch (err) {
      assert(err instanceof ErroConfiguracao, ruim);
    }
  }
});

// ---------------------------------------------------------------------------------------
// Mundo em memória para o handler
// ---------------------------------------------------------------------------------------

interface MidiaFake {
  id: string;
  storage_path: string;
  estado: string;
  motivo_codigo: string | null;
  motivo_recusa: string | null;
  guardada?: boolean;
  /** Com nova análise pedida: o arquivo enviado já passou por aqui e não se regrava. */
  novaAnalise?: boolean;
  /** Há denúncia aberta ou caso separado sobre a foto. */
  presaACaso?: boolean;
  /** Passou para uma pessoa da equipe. */
  daPessoa?: boolean;
  /** Conta excluída, ou casa sem ninguém. */
  semConta?: boolean;
}

type FalhaStorage = number | "rede" | undefined;

interface Mundo {
  objetos: Map<string, Uint8Array>;
  midias: Map<string, MidiaFake>;
  fila: MensagemModeracao[];
  removidosDaFila: number[];
  /** Espelho de pgmq.foto_pessoa e da resposta de privado.publicar_foto_decidida. */
  filaPessoa: MensagemDaPessoa[];
  removidosDaPessoa: number[];
  publicar?: (midiaId: string) => Publicacao;
  /** Espelho da chave do reenvio, da fila de código e das respostas do banco. */
  reenvio: boolean;
  filaCodigo: PedidoDeCodigo[];
  codigosRemovidos: number[];
  codigos: Array<{ midia_id: string; exato: string | null; marca: string | null }>;
  conferir?: (midiaId: string) => Conferencia;
  conferencias: Array<{ midia_id: string; exatos: string[]; marca: string | null; msg_id: number | null }>;
  concluir?: (midiaId: string) => "publicada" | "barrada" | "espera" | "mudou";
  /** O que o banco do reenvio foi chamado a fazer, na ordem. */
  ordemDoReenvio: string[];
  /** Espelho de privado.moderacao_chamada. `antiga` é envio anterior às tentativas; `aberta` é envio em voo. */
  reservas: Array<{ midia_id: string; provedor: string; mes: string; desfecho?: "falha" | "veredito" | "descartado"; antiga?: boolean; aberta?: boolean; reanalise?: boolean }>;
  /** Mensagens fora de vista e por quantos segundos: a espera entre envios. */
  esperas: Map<number, number>;
  /** Espelho de privado.moderacao_aviso_cota: chave `provedor|mes|limiar`. */
  marcasAviso: Set<string>;
  confirmacoesAviso: Array<{ provedor: string; mes: string; limiarPercentual: number }>;
  alertas: Array<Record<string, unknown>>;
  chamadasStorage: string[];
  chamadasProvedor: number;
  lerLoteArgs: Array<[number, number]>;
  reservasPedidas: Array<{ mes: string; teto: number; reanalise: boolean }>;
  /** Espelho de privado.moderacao_controle. Os testes de moderação partem dela ligada. */
  controle: { parada: boolean; motivo: string; falhas: number; testeOk: boolean; testeProvedor?: string };
  fotosComFalha: string[];
  /** Espelho de privado.moderacao_veredito. */
  vereditos: Map<string, VereditoGuardado>;
  /** Parte automática da chave. Os testes partem de um provedor que respondeu há pouco: sem teste antes do download. */
  servico: { ok: boolean; testesFalhos: number; esperaMin: number; sondando: boolean };
  /** Testes automáticos enviados, e o que o provedor responde a eles (padrão: aprova). */
  sondas: number;
  sonda?: () => boolean | Promise<boolean>;
  leiturasDaChave: number;
  reservasDeTeste: number;
  falhaStorage?: (metodo: string, caminho: string) => FalhaStorage;
  falhaBanco?: Partial<Record<"obterMidia" | "marcarAprovada" | "marcarRecusada" | "lerLote" | "reservar" | "confirmarAviso" | "lerParada" | "parar" | "registrarFalha" | "registrarSucesso" | "registrarTeste" | "registrarSonda" | "adiar", () => boolean>>;
  apiExterna?: (url: string, init?: RequestInit) => Response | Promise<Response>;
}

function novoMundo(): Mundo {
  return {
    objetos: new Map(),
    midias: new Map(),
    fila: [],
    removidosDaFila: [],
    filaPessoa: [],
    removidosDaPessoa: [],
    reenvio: false,
    filaCodigo: [],
    codigosRemovidos: [],
    codigos: [],
    conferencias: [],
    ordemDoReenvio: [],
    reservas: [],
    marcasAviso: new Set(),
    confirmacoesAviso: [],
    alertas: [],
    chamadasStorage: [],
    chamadasProvedor: 0,
    lerLoteArgs: [],
    reservasPedidas: [],
    esperas: new Map(),
    fotosComFalha: [],
    vereditos: new Map(),
    servico: { ok: true, testesFalhos: 0, esperaMin: 0, sondando: false },
    sondas: 0,
    controle: { parada: false, motivo: "", falhas: 0, testeOk: false },
    leiturasDaChave: 0,
    reservasDeTeste: 0,
  };
}

let proximoMsgId = 100;

function semear(
  mundo: Mundo,
  id: string,
  bytes: Uint8Array,
  opcoes: { estado?: string; reanalise?: boolean; read_ct?: number } = {},
): MensagemModeracao {
  const caminho = `perfil/${id}.jpg`;
  mundo.objetos.set(caminho, bytes);
  mundo.midias.set(id, {
    id,
    storage_path: caminho,
    estado: opcoes.estado ?? "em_analise",
    motivo_codigo: null,
    motivo_recusa: null,
  });
  const msg: MensagemModeracao = {
    msg_id: proximoMsgId++,
    read_ct: opcoes.read_ct ?? 1,
    midia_id: id,
    reanalise: opcoes.reanalise ?? false,
  };
  mundo.fila.push(msg);
  return msg;
}

function quebrar(mundo: Mundo, nome: keyof NonNullable<Mundo["falhaBanco"]>): boolean {
  return mundo.falhaBanco?.[nome]?.() === true;
}

/** Mesma regra de privado.parar_moderacao: true só na passagem de ligada para parada. */
function pararFake(mundo: Mundo, motivo: string): boolean {
  if (mundo.controle.parada) return false;
  mundo.controle = { ...mundo.controle, parada: true, motivo, testeOk: false };
  return true;
}

/** Mesma regra de privado.foto_tem_envio_disponivel. */
function temEnvioDisponivel(mundo: Mundo, msg: MensagemModeracao): boolean {
  const envios = mundo.reservas.filter((r) => r.midia_id === msg.midia_id);
  if (envios.at(-1)?.antiga) return msg.reanalise && envios.length < 2;
  if (msg.reanalise) return !envios.some((e) => e.reanalise) && envios.length < 4;
  return envios.length < 3 && envios.every((e) => e.desfecho === "falha" || e.desfecho === "descartado");
}

/** Mesma regra de privado.impedimento_de_envio: encerra a foto sem envio disponível. */
function impedimentoFake(mundo: Mundo, msg: MensagemModeracao): "em_andamento" | "limite_foto" | "esgotada" | null {
  const ultimo = mundo.reservas.findLast((r) => r.midia_id === msg.midia_id);
  if (mundo.vereditos.has(msg.midia_id) || ultimo?.aberta) return "em_andamento";
  if (temEnvioDisponivel(mundo, msg)) return null;
  if (ultimo?.antiga) return "limite_foto";
  encerrarFake(mundo, msg);
  return "esgotada";
}

const DEGRADE = imagemDeTeste();
/** Separa o teste automático das fotos: os testes de foto contam só envio de foto em `chamadasProvedor`. */
function separarSonda(mundo: Mundo, p: ProvedorModeracao): ProvedorModeracao {
  return {
    ...p,
    analisar: async (entrada) => {
      if (entrada.original.length !== DEGRADE.length || entrada.original.some((b, i) => b !== DEGRADE[i])) return p.analisar(entrada);
      mundo.sondas += 1;
      return { aprovada: await (mundo.sonda ?? (() => true))() };
    },
  };
}

/** Mesma regra de privado.encerrar_foto_sem_analise. Aqui `reanalise` faz o papel de `nova_analise_pedida_em`. */
function encerrarFake(mundo: Mundo, msg: MensagemModeracao): void {
  const m = mundo.midias.get(msg.midia_id);
  if (m?.estado === "em_analise" && !msg.reanalise) {
    Object.assign(m, { estado: "nao_publicada", motivo_recusa: "nao_analisada", motivo_codigo: "envios_esgotados" });
  }
  mundo.removidosDaFila.push(msg.msg_id);
}

function criarDeps(mundo: Mundo, extra: Partial<HandlerDeps> = {}): HandlerDeps {
  // O Storage falso responde na URL que o handler recebe; o resto é "provedor externo".
  const urlStorage = extra.supabaseUrl ?? MOCK_URL;
  const fetchFn = (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    if (!url.startsWith(urlStorage)) {
      mundo.chamadasProvedor += 1;
      if (!mundo.apiExterna) return Promise.reject(new Error(`chamada externa inesperada: ${url}`));
      return Promise.resolve(mundo.apiExterna(url, init));
    }

    const cabecalhos = (init?.headers ?? {}) as Record<string, string>;
    if (cabecalhos["Authorization"] !== `Bearer ${MOCK_SERVICE_ROLE}`) {
      return Promise.resolve(new Response("{}", { status: 401 }));
    }
    const m = url.match(/\/storage\/v1\/object\/midia-perfil\/(.+)$/);
    if (!m) return Promise.resolve(new Response("{}", { status: 404 }));
    const caminho = m[1].split("/").map(decodeURIComponent).join("/");
    const metodo = init?.method ?? "GET";
    mundo.chamadasStorage.push(`${metodo} ${caminho}`);

    const falha = mundo.falhaStorage?.(metodo, caminho);
    if (falha === "rede") return Promise.reject(new TypeError("rede caiu"));
    if (typeof falha === "number") return Promise.resolve(new Response("{}", { status: falha }));

    if (metodo === "GET") {
      const obj = mundo.objetos.get(caminho);
      if (!obj) return Promise.resolve(new Response("{}", { status: 404 }));
      return Promise.resolve(new Response(obj.slice(), { status: 200 }));
    }
    if (metodo === "POST") {
      // O Storage de verdade, sem `x-upsert`, recusa o que já existe com 400 e `Duplicate` no corpo.
      if (cabecalhos["x-upsert"] !== "true" && mundo.objetos.has(caminho)) {
        return Promise.resolve(new Response('{"statusCode":"409","error":"Duplicate"}', { status: 400 }));
      }
      mundo.objetos.set(caminho, (init?.body as Uint8Array).slice());
      return Promise.resolve(new Response("{}", { status: 200 }));
    }
    if (metodo === "DELETE") {
      // O Storage de verdade responde 400 com `not_found` para o que não existe.
      if (!mundo.objetos.delete(caminho)) return Promise.resolve(new Response('{"statusCode":"404","error":"not_found"}', { status: 400 }));
      return Promise.resolve(new Response("{}", { status: 200 }));
    }
    return Promise.resolve(new Response("{}", { status: 405 }));
  };

  return {
    fetchFn: fetchFn as unknown as typeof fetch,
    supabaseUrl: MOCK_URL,
    serviceRoleKey: MOCK_SERVICE_ROLE,
    agendadorSecret: MOCK_SECRET,
    dbUrl: MOCK_DB_URL,
    env: {},
    agora: () => new Date("2026-11-07T15:00:00Z"),
    alerta: (e) => mundo.alertas.push(e),
    sqlClient: {
      lerParada: () => {
        mundo.leiturasDaChave += 1;
        if (quebrar(mundo, "lerParada")) return Promise.reject(new Error("chave ilegivel"));
        return Promise.resolve(mundo.controle.parada);
      },
      pararPorConfiguracao: () => {
        if (quebrar(mundo, "parar")) return Promise.reject(new Error("banco fora"));
        return Promise.resolve(pararFake(mundo, "configuracao_invalida"));
      },
      // Mesma regra de privado.registrar_falha_da_foto.
      registrarFalha: (msg, tipo) => {
        if (quebrar(mundo, "registrarFalha")) return Promise.reject(new Error("banco fora"));
        const envios = mundo.reservas.filter((r) => r.midia_id === msg.midia_id);
        envios.at(-1)!.desfecho = "falha";
        const r = (parada: boolean, avisar: boolean, encerrada: boolean) => Promise.resolve({ parada, avisar, encerrada });
        if (mundo.controle.parada) return r(true, false, false);
        if (tipo === "configuracao") return r(true, pararFake(mundo, "configuracao_invalida"), false);
        if (tipo === "provedor") {
          if (mundo.controle.falhas === 0) mundo.fotosComFalha = [];
          if (!mundo.fotosComFalha.includes(msg.midia_id)) mundo.fotosComFalha.push(msg.midia_id);
          mundo.controle.falhas = mundo.fotosComFalha.length;
          mundo.servico.ok = false;
          if (mundo.controle.falhas >= 3) return r(true, pararFake(mundo, "falhas_do_provedor"), false);
        }
        if (envios.at(-1)!.antiga) return r(false, false, false);
        if (!temEnvioDisponivel(mundo, msg)) {
          encerrarFake(mundo, msg);
          return r(false, false, true);
        }
        mundo.esperas.set(msg.msg_id, [120, 600, 1800][envios.length - 1]);
        return r(false, false, false);
      },
      registrarVeredito: (midiaId, veredito) => {
        if (quebrar(mundo, "registrarSucesso")) return Promise.reject(new Error("banco fora"));
        mundo.reservas.findLast((r) => r.midia_id === midiaId)!.desfecho = "veredito";
        if (!mundo.controle.parada) {
          mundo.controle.falhas = 0;
          mundo.servico = { ...mundo.servico, ok: true, testesFalhos: 0, esperaMin: 0 };
        }
        if (mundo.midias.get(midiaId)?.estado === "em_analise") mundo.vereditos.set(midiaId, veredito);
        return Promise.resolve();
      },
      descartarVeredito: (midiaId) => {
        if (mundo.vereditos.delete(midiaId)) mundo.reservas.findLast((r) => r.midia_id === midiaId)!.desfecho = "descartado";
        return Promise.resolve();
      },
      // Mesma regra de privado.liberar_analise_da_foto.
      liberarAnalise: (msg, provedor, mes, teto) => {
        const consumoMes = mundo.reservas.filter((r) => r.mes === mes && r.provedor === provedor).length + mundo.reservasDeTeste;
        const sem = (resultado: Liberacao) => Promise.resolve({ resultado, consumoMes, avisarCota: false });
        if (mundo.controle.parada) return sem("parada");
        const impedimento = impedimentoFake(mundo, msg);
        if (impedimento === "esgotada" || impedimento === "em_andamento") return sem(impedimento);
        if (consumoMes >= teto) return sem("teto_mensal");
        if (impedimento) return sem(impedimento);
        if (mundo.servico.esperaMin > 0) return sem("em_espera");
        if (mundo.servico.ok) return sem("seguir");
        if (mundo.servico.sondando) return sem("em_espera");
        mundo.servico.sondando = true;
        mundo.reservasDeTeste += 1;
        return sem("testar");
      },
      // Mesma regra de privado.registrar_sonda_moderacao.
      registrarSonda: (resultado) => {
        if (quebrar(mundo, "registrarSonda")) return Promise.reject(new Error("banco fora"));
        const r = (parada: boolean, avisar: boolean) => Promise.resolve({ parada, avisar });
        if (mundo.controle.parada) return r(true, false);
        if (resultado === "configuracao") return r(true, pararFake(mundo, "configuracao_invalida"));
        if (resultado === "sucesso") {
          mundo.servico = { ok: true, testesFalhos: 0, esperaMin: 0, sondando: false };
          return r(false, false);
        }
        const testesFalhos = mundo.servico.testesFalhos + 1;
        mundo.servico = { ok: false, testesFalhos, esperaMin: [2, 10, 30][testesFalhos - 1], sondando: false };
        return testesFalhos >= 3 ? r(true, pararFake(mundo, "falhas_do_provedor")) : r(false, false);
      },
      adiarFoto: (msgId, motivo) => {
        if (quebrar(mundo, "adiar")) return Promise.reject(new Error("banco fora"));
        const lidas = mundo.fila.find((m) => m.msg_id === msgId)!.read_ct;
        mundo.esperas.set(msgId, motivo === "memoria" ? 21600 : [120, 600, 1800, 3600][Math.min(lidas, 4) - 1]);
        return Promise.resolve();
      },
      reservarTeste: (provedor, mes, teto) => {
        const doMes = mundo.reservas.filter((r) => r.mes === mes && r.provedor === provedor).length;
        if (doMes + mundo.reservasDeTeste >= teto) return Promise.resolve(false);
        mundo.reservasDeTeste += 1;
        return Promise.resolve(true);
      },
      registrarTeste: (provedor, sucesso) => {
        if (quebrar(mundo, "registrarTeste")) return Promise.reject(new Error("banco fora"));
        mundo.controle.testeOk = sucesso;
        if (sucesso) mundo.controle.testeProvedor = provedor;
        return Promise.resolve();
      },
      lerFotosDaPessoa: () => Promise.resolve({ reenvio: mundo.reenvio, mensagens: mundo.filaPessoa.filter((x) => !mundo.removidosDaPessoa.includes(x.msg_id)) }),
      lerPedidosDeCodigo: () => {
        mundo.ordemDoReenvio.push("lerCodigos");
        return Promise.resolve(mundo.filaCodigo.filter((x) => !mundo.codigosRemovidos.includes(x.msg_id)));
      },
      chaveDoCodigo: () => Promise.resolve(mundo.reenvio),
      removerPedidoDeCodigo: (msgId) => {
        mundo.codigosRemovidos.push(msgId);
        return Promise.resolve();
      },
      guardarCodigo: (midia_id, exato, marca) => {
        mundo.ordemDoReenvio.push("guardar");
        mundo.codigos.push({ midia_id, exato, marca });
        return Promise.resolve();
      },
      conferirFoto: (midia_id, exatos, marca, msg_id) => {
        mundo.ordemDoReenvio.push("conferir");
        mundo.conferencias.push({ midia_id, exatos, marca, msg_id });
        const r = mundo.conferir?.(midia_id) ?? "segue";
        if (r === "barrada") mundo.midias.get(midia_id)!.estado = "recusada";
        // O banco apaga a mensagem da barrada e adia a que espera.
        if (msg_id !== null && r === "barrada") mundo.removidosDaFila.push(msg_id);
        if (msg_id !== null && r === "espera") mundo.esperas.set(msg_id, 120);
        return Promise.resolve(r);
      },
      concluirFoto: (msgId, midiaId) => {
        mundo.ordemDoReenvio.push("concluir");
        const r = mundo.concluir?.(midiaId) ?? "publicada";
        if (r === "publicada") mundo.midias.get(midiaId)!.estado = "aprovada";
        if (r === "barrada") mundo.midias.get(midiaId)!.estado = "recusada";
        if (r === "espera") mundo.esperas.set(msgId, 120);
        else mundo.removidosDaFila.push(msgId);
        return Promise.resolve(r);
      },
      removerDaFilaDaPessoa: (msgId) => {
        mundo.removidosDaPessoa.push(msgId);
        return Promise.resolve();
      },
      publicarFotoDecidida: (midiaId) => {
        const r = mundo.publicar?.(midiaId) ?? "publicada";
        if (r === "publicada") mundo.midias.get(midiaId)!.estado = "aprovada";
        return Promise.resolve(r);
      },
      lerLote: (q, v) => {
        mundo.lerLoteArgs.push([q, v]);
        if (quebrar(mundo, "lerLote")) return Promise.reject(new Error("fila ilegivel"));
        return Promise.resolve(mundo.fila.filter((x) => !mundo.removidosDaFila.includes(x.msg_id) && !mundo.esperas.has(x.msg_id)).slice(0, q));
      },
      obterMidia: (id) => {
        if (quebrar(mundo, "obterMidia")) return Promise.reject(new Error("banco fora"));
        const m = mundo.midias.get(id);
        return Promise.resolve(
          m
            ? {
              id: m.id,
              storage_path: m.storage_path,
              estado: m.estado,
              guardada: m.guardada,
              novaAnalise: m.novaAnalise,
              presaACaso: m.presaACaso,
              daPessoa: m.daPessoa,
              semConta: m.semConta,
              veredito: mundo.vereditos.get(id) ?? null,
            }
            : null,
        );
      },
      marcarAprovada: (id) => {
        if (quebrar(mundo, "marcarAprovada")) return Promise.reject(new Error("banco fora"));
        const m = mundo.midias.get(id);
        if (!m || m.estado !== "em_analise" || m.daPessoa) return Promise.resolve(false);
        m.estado = "aprovada";
        mundo.vereditos.delete(id);
        return Promise.resolve(true);
      },
      marcarRecusada: (id, codigo, motivo) => {
        if (quebrar(mundo, "marcarRecusada")) return Promise.reject(new Error("banco fora"));
        const m = mundo.midias.get(id);
        if (!m || m.estado !== "em_analise" || m.daPessoa) return Promise.resolve(false);
        m.estado = "recusada";
        mundo.vereditos.delete(id);
        m.motivo_codigo = codigo;
        m.motivo_recusa = motivo;
        return Promise.resolve(true);
      },
      // A trava da linha se prova com o banco em scripts/corrida-gravacao-de-foto.ts; aqui, a foto é relida antes de gravar.
      gravarComAFoto: async (midiaId, vale, gravar) => {
        const m = mundo.midias.get(midiaId);
        if (!m || !vale({ ...m, veredito: null })) return null;
        return { valor: await gravar({ ...m, veredito: null }) };
      },
      recusarFotoDaPessoa: (midiaId, codigo, motivo) => {
        const m = mundo.midias.get(midiaId);
        if (!m || m.estado !== "em_analise") return Promise.resolve("mudou" as const);
        if (m.presaACaso) return Promise.resolve("caso" as const);
        Object.assign(m, { estado: "recusada", motivo_codigo: codigo, motivo_recusa: motivo });
        return Promise.resolve("recusada" as const);
      },
      removerDaFila: (msgId) => {
        mundo.removidosDaFila.push(msgId);
        return Promise.resolve();
      },
      // Mesma regra de privado.reservar_envio_da_foto.
      reservarChamada: (msg, provedor, mes, teto): Promise<ResultadoReserva> => {
        if (quebrar(mundo, "reservar")) return Promise.reject(new Error("tabela de consumo indisponivel"));
        mundo.reservasPedidas.push({ mes, teto, reanalise: msg.reanalise });
        const doMes = () => mundo.reservas.filter((r) => r.mes === mes && r.provedor === provedor).length;
        const sem = (resultado: ResultadoReserva["resultado"]) => Promise.resolve({ resultado, consumoMes: doMes(), avisarCota: false });
        if (mundo.controle.parada) return sem("parada");
        const impedimento = impedimentoFake(mundo, msg);
        if (impedimento) return sem(impedimento);
        if (doMes() >= teto) return sem("teto_mensal");
        mundo.reservas.push({ midia_id: msg.midia_id, provedor, mes, reanalise: msg.reanalise });
        // Mesma regra de privado.reservar_chamada_moderacao: consumo no limiar ou acima E marca ainda não gravada.
        let avisarCota = false;
        const chave = `${provedor}|${mes}|80`;
        if (doMes() >= Math.ceil((teto * 80) / 100) && !mundo.marcasAviso.has(chave)) {
          mundo.marcasAviso.add(chave);
          avisarCota = true;
        }
        return Promise.resolve({ resultado: "ok", consumoMes: doMes(), avisarCota });
      },
      liberarChamada: (midiaId, provedor, mes) => {
        const i = mundo.reservas.findLastIndex((r) => r.midia_id === midiaId && r.provedor === provedor && r.mes === mes);
        if (i >= 0) mundo.reservas.splice(i, 1);
        return Promise.resolve();
      },
      confirmarAvisoCota: (provedor, mes, limiarPercentual) => {
        if (quebrar(mundo, "confirmarAviso")) return Promise.reject(new Error("erro na confirmacao"));
        mundo.confirmacoesAviso.push({ provedor, mes, limiarPercentual });
        return Promise.resolve();
      },
    },
    ...extra,
    ...(extra.provedor ? { provedor: separarSonda(mundo, extra.provedor) } : {}),
  };
}

function provedorMock(
  mundo: Mundo,
  veredito: (() => boolean | Promise<boolean>) | "falha" = () => true,
  externo = true,
): ProvedorModeracao {
  return {
    nome: "mock",
    externo,
    analisar: async () => {
      mundo.chamadasProvedor += 1;
      if (veredito === "falha") throw new ErroProvedor("rede_ou_timeout", 0);
      return { aprovada: await veredito() };
    },
  };
}

interface Rodada {
  resp: Response;
  corpo: Record<string, unknown>;
}

async function rodar(deps: HandlerDeps, corpoReq?: unknown): Promise<Rodada> {
  const req = new Request("http://localhost/moderar-midia", {
    method: "POST",
    headers: { "x-agendador-secret": MOCK_SECRET, "Content-Type": "application/json" },
    body: corpoReq === undefined ? undefined : JSON.stringify(corpoReq),
  });
  const resp = await handler(req, deps);
  return { resp, corpo: await resp.json() };
}

const IMAGEM_BOA = injetarDepoisDoSoi(fazerJpeg(400, 300), EXIF_COM_GPS);

// ---------------------------------------------------------------------------------------
// Autenticação e roteamento
// ---------------------------------------------------------------------------------------

Deno.test("handler: só aceita POST", async () => {
  const mundo = novoMundo();
  const resp = await handler(new Request("http://localhost/", { method: "GET" }), criarDeps(mundo));
  assertEquals(resp.status, 405);
  await resp.body?.cancel();
});

Deno.test("handler: sem segredo ou com segredo errado responde 401 e não lê a fila", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const tentativas: Array<Record<string, string>> = [{}, { "x-agendador-secret": "errado" }, { Authorization: "Bearer errado" }];
  for (const cabecalhos of tentativas) {
    const resp = await handler(new Request("http://localhost/", { method: "POST", headers: cabecalhos }), criarDeps(mundo));
    assertEquals(resp.status, 401);
    assertEquals((await resp.json()).code, "nao_autenticado");
  }
  assertEquals(mundo.lerLoteArgs.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
});

Deno.test("handler: AGENDADOR_SECRET vazio falha fechado, mesmo com o cabeçalho vazio, e não lê a fila (ynwuzcDY)", async () => {
  // O teste do handler sempre injeta MOCK_SECRET; o segredo vazio só era coberto na função compartilhada
  // (_compartilhado/auth_test.ts). Como em despachar/index_test.ts, a configuração vazia é erro do operador: o handler
  // lança antes de comparar o cabeçalho (e o Deno.serve responde 500), e "" nunca vale como segredo igual a "".
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const req = new Request("http://localhost/moderar-midia", {
    method: "POST",
    headers: { "x-agendador-secret": "", "Content-Type": "application/json" },
  });

  await assertRejects(
    () => handler(req, criarDeps(mundo, { agendadorSecret: "" })),
    Error,
    "AGENDADOR_SECRET é obrigatório",
  );

  assertEquals(mundo.lerLoteArgs.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
});

Deno.test("handler: recusa o segredo apenas por Authorization: Bearer sem x-agendador-secret (BE-03)", async () => {
  const mundo = novoMundo();
  const resp = await handler(
    new Request("http://localhost/", { method: "POST", headers: { Authorization: `Bearer ${MOCK_SECRET}` } }),
    criarDeps(mundo),
  );
  assertEquals(resp.status, 401);
  await resp.body?.cancel();
});

Deno.test("handler: fila vazia devolve zeros", async () => {
  const mundo = novoMundo();
  const { resp, corpo } = await rodar(criarDeps(mundo));
  assertEquals(resp.status, 200);
  assertEquals(corpo.mensagens_lidas, 0);
  assertEquals(corpo.aprovadas, 0);
  assertEquals(corpo.pendentes, []);
});

Deno.test("handler: lote padrão 20, visibilidade 120 s, e o lote pedido é limitado a 1..100", async () => {
  const mundo = novoMundo();
  await rodar(criarDeps(mundo));
  await rodar(criarDeps(mundo), { lote: 500 });
  await rodar(criarDeps(mundo), { lote: 0 });
  await rodar(criarDeps(mundo), { lote: 7.9 });
  await rodar(criarDeps(mundo), { lote: "muitos" });
  assertEquals(mundo.lerLoteArgs, [[20, 120], [100, 120], [1, 120], [7, 120], [20, 120]]);
});

Deno.test("handler: fila ilegível responde 500 (não finge fila vazia)", async () => {
  const mundo = novoMundo();
  mundo.falhaBanco = { lerLote: () => true };
  const { resp, corpo } = await rodar(criarDeps(mundo));
  assertEquals(resp.status, 500);
  assertEquals(corpo.code, "erro_interno");
});

// ---------------------------------------------------------------------------------------
// Caminho feliz, recusas determinísticas e idempotência
// ---------------------------------------------------------------------------------------

Deno.test("handler: foto válida é sanitizada, ganha miniatura, é aprovada e sai da fila", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { resp, corpo } = await rodar(criarDeps(mundo));

  assertEquals(resp.status, 200);
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);

  // O original foi regravado SEM metadados, no mesmo storage_path.
  const gravado = mundo.objetos.get(`perfil/${MIDIA_1}.jpg`)!;
  assertFalse(contem(gravado, "GPSLatitude"));
  assertFalse(contem(gravado, "iPhone"));
  assertEquals(jpeg.decode(gravado, { useTArray: true }).width, 400);

  // A miniatura nasceu no servidor, em perfil/<id>_thumb.jpg.
  const miniatura = mundo.objetos.get(`perfil/${MIDIA_1}_thumb.jpg`)!;
  assert(miniatura);
  const lida = jpeg.decode(miniatura, { useTArray: true });
  assertEquals(lida.width, 256);
  assertEquals(lida.height, 192);
  assertFalse(contem(miniatura, "GPSLatitude"));
});

Deno.test("handler: provedor local não consulta nem consome o teto", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundo));
  assertEquals(mundo.reservasPedidas.length, 0);
  assertEquals(mundo.chamadasProvedor, 0);
});

Deno.test("handler: sem MODERACAO_PROVEDOR o padrão é local (aprova sem rede)", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, { env: {} }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.chamadasProvedor, 0);
});

Deno.test("handler: o que não é JPEG é recusado com formato_invalido e sai da fila", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, Uint8Array.of(0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3));
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));

  const m = mundo.midias.get(MIDIA_1)!;
  assertEquals(corpo.recusadas, 1);
  assertEquals(m.estado, "recusada");
  assertEquals(m.motivo_codigo, "formato_invalido");
  assertEquals(m.motivo_recusa, "foto_inadequada");
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(mundo.reservas.length, 0);
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("handler: JPEG com estrutura quebrada também é formato_invalido", async () => {
  const mundo = novoMundo();
  const inteiro = fazerJpeg(300, 300);
  semear(mundo, MIDIA_1, inteiro.subarray(0, inteiro.length - 10));
  await rodar(criarDeps(mundo));
  assertEquals(mundo.midias.get(MIDIA_1)?.motivo_codigo, "formato_invalido");
});

Deno.test("handler: arquivo acima de 5 MB é formato_invalido", async () => {
  const mundo = novoMundo();
  const grande = juntar(fazerJpeg(300, 300), new Uint8Array(5_242_880));
  semear(mundo, MIDIA_1, grande);
  await rodar(criarDeps(mundo));
  assertEquals(mundo.midias.get(MIDIA_1)?.motivo_codigo, "formato_invalido");
});

Deno.test("handler: dimensões ou proporção fora do permitido viram dimensoes_invalidas", async () => {
  const casos: Array<[string, number, number]> = [
    ["largura pequena", 199, 300],
    ["altura pequena", 300, 199],
    ["largura grande", 5001, 3000],
    ["altura grande", 3000, 5001],
    ["proporção alta", 4000, 1900],
    ["proporção baixa", 1900, 4000],
    ["altura zero (DNL)", 400, 0],
  ];
  for (const [nome, largura, altura] of casos) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, comDimensoes(fazerJpeg(300, 300), largura, altura));
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));

    const m = mundo.midias.get(MIDIA_1)!;
    assertEquals(corpo.recusadas, 1, nome);
    assertEquals(m.estado, "recusada", nome);
    assertEquals(m.motivo_codigo, "dimensoes_invalidas", nome);
    assertEquals(m.motivo_recusa, "foto_inadequada", nome);
    assertEquals(mundo.removidosDaFila, [msg.msg_id], nome);
    assertEquals(mundo.chamadasProvedor, 0, nome);
  }
});

Deno.test("handler: limites exatos de dimensão são aceitos", async () => {
  for (const [largura, altura] of [[200, 200], [200, 400], [400, 200]]) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, fazerJpeg(largura, altura));
    await rodar(criarDeps(mundo));
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada", `${largura}x${altura}`);
  }
});

Deno.test("handler: provedor que reprova marca conteudo_improprio e sai da fila", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, () => false) }));

  const m = mundo.midias.get(MIDIA_1)!;
  assertEquals(corpo.recusadas, 1);
  assertEquals(m.estado, "recusada");
  assertEquals(m.motivo_codigo, "conteudo_improprio");
  assertEquals(m.motivo_recusa, MOTIVOS_RECUSA.conteudo_improprio);
  assertEquals(m.motivo_recusa, "foto_inadequada");
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
});

Deno.test("handler: mídia que não está mais em_analise é ignorada sem tocar no Storage (idempotência)", async () => {
  for (const estado of ["aprovada", "recusada", "removida", "expurgada", "ocultada", "enviando"]) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, IMAGEM_BOA, { estado });
    const antes = mundo.objetos.get(`perfil/${MIDIA_1}.jpg`)!.slice();
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));

    assertEquals(corpo.ignoradas, 1, estado);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, estado, estado);
    assertEquals(mundo.removidosDaFila, [msg.msg_id], estado);
    assertEquals(mundo.chamadasStorage, [], estado);
    assertEquals(mundo.chamadasProvedor, 0, estado);
    assertEquals(mundo.objetos.get(`perfil/${MIDIA_1}.jpg`), antes, estado);
  }
});

Deno.test("handler: mídia inexistente ou mensagem sem midia_id saem da fila sem efeito", async () => {
  const mundo = novoMundo();
  const fantasma: MensagemModeracao = { msg_id: 900, read_ct: 1, midia_id: MIDIA_2, reanalise: false };
  const vazia: MensagemModeracao = { msg_id: 901, read_ct: 1, midia_id: "", reanalise: false };
  mundo.fila.push(fantasma, vazia);
  const { corpo } = await rodar(criarDeps(mundo));
  assertEquals(corpo.ignoradas, 2);
  assertEquals(mundo.removidosDaFila, [900, 901]);
  assertEquals(mundo.chamadasStorage, []);
});

Deno.test("handler: reentrega da mesma mensagem não reprocessa nem chama o provedor de novo", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  await rodar(deps);
  assertEquals(mundo.chamadasProvedor, 1);
  const storageAntes = mundo.chamadasStorage.length;

  // A fila reentrega (a remoção anterior "se perdeu"): o estado agora é aprovada.
  mundo.removidosDaFila = [];
  const { corpo } = await rodar(deps);
  assertEquals(corpo.ignoradas, 1);
  assertEquals(corpo.aprovadas, 0);
  assertEquals(mundo.chamadasProvedor, 1);
  assertEquals(mundo.chamadasStorage.length, storageAntes);
  assertEquals(mundo.reservas.length, 1);
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
});

Deno.test("handler: se o titular removeu a foto durante a análise, nada gravado fica e o estado não é sobrescrito", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  // O titular remove a foto enquanto o provedor ainda está pensando.
  const provedor = provedorMock(mundo, () => {
    mundo.midias.get(MIDIA_1)!.estado = "removida";
    return true;
  });
  const { corpo } = await rodar(criarDeps(mundo, { provedor }));

  assertEquals(corpo.aprovadas, 0);
  assertEquals(corpo.ignoradas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "removida");
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`));
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
});

Deno.test("handler: remoção durante a análise também limpa o que a recusa por conteúdo gravou", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const provedor = provedorMock(mundo, () => {
    mundo.midias.get(MIDIA_1)!.estado = "removida";
    return false;
  });
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "removida");
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("handler: a foto trocada com denúncia aberta não perde o arquivo quando a análise antiga responde depois", async () => {
  for (const aprovada of [true, false]) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    // A troca acontece enquanto o provedor pensa: para a pessoa a foto saiu, e o arquivo fica por causa do caso.
    const provedor = provedorMock(mundo, () => {
      Object.assign(mundo.midias.get(MIDIA_1)!, { estado: "removida", guardada: true });
      return aprovada;
    });
    const { corpo } = await rodar(criarDeps(mundo, { provedor }));
    assertEquals([corpo.aprovadas, corpo.recusadas, corpo.ignoradas], [0, 0, 1]);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "removida");
    assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`), "o original ficou");
  }
});

/** Foto que já foi publicada, saiu do ar e espera a nova análise: o arquivo sem metadados e a miniatura antiga. */
function semearNovaAnalise(mundo: Mundo, opcoes: { presaACaso: boolean; comMiniatura: boolean }) {
  const original = fazerJpeg(400, 300);
  const miniatura = fazerJpeg(256, 192);
  const msg = semear(mundo, MIDIA_1, original, { reanalise: true });
  Object.assign(mundo.midias.get(MIDIA_1)!, { novaAnalise: true, presaACaso: opcoes.presaACaso });
  if (opcoes.comMiniatura) mundo.objetos.set(`perfil/${MIDIA_1}_thumb.jpg`, miniatura);
  return { msg, original, miniatura };
}

Deno.test("handler: o arquivo guardado por um caso não muda um byte, nas duas ordens, aprovando ou recusando", async () => {
  for (const aprovada of [true, false]) {
    for (const ordem of ["a troca antes da resposta", "a resposta antes da troca"]) {
      const mundo = novoMundo();
      const { original, miniatura } = semearNovaAnalise(mundo, { presaACaso: true, comMiniatura: true });
      const trocar = () => Object.assign(mundo.midias.get(MIDIA_1)!, { estado: "removida", guardada: true });
      const provedor = provedorMock(mundo, () => {
        if (ordem === "a troca antes da resposta") trocar();
        return aprovada;
      });
      await rodar(criarDeps(mundo, { provedor }));
      if (ordem === "a resposta antes da troca") trocar();
      const caso = `${ordem}, ${aprovada ? "aprovada" : "recusada"}`;
      assertEquals(mundo.objetos.get(`perfil/${MIDIA_1}.jpg`), original, `original: ${caso}`);
      assertEquals(mundo.objetos.get(`perfil/${MIDIA_1}_thumb.jpg`), miniatura, `miniatura: ${caso}`);
    }
  }
});

Deno.test("handler: a nova análise aprovada não regrava o arquivo enviado e cria a miniatura que falta", async () => {
  const mundo = novoMundo();
  const { original } = semearNovaAnalise(mundo, { presaACaso: false, comMiniatura: false });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(mundo.objetos.get(`perfil/${MIDIA_1}.jpg`), original);
  assert(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("handler: a foto comum trocada no meio da nova análise não fica com a miniatura que esta criou", async () => {
  const mundo = novoMundo();
  semearNovaAnalise(mundo, { presaACaso: false, comMiniatura: false });
  const provedor = provedorMock(mundo, () => {
    mundo.midias.get(MIDIA_1)!.estado = "removida";
    return true;
  });
  await rodar(criarDeps(mundo, { provedor }));
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("handler: a foto removida no meio da análise fica com os arquivos se há um caso sobre ela", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  // A denúncia chegou e o titular removeu enquanto o provedor pensava: a linha pode ainda não ter a marca de guardada.
  const provedor = provedorMock(mundo, () => {
    Object.assign(mundo.midias.get(MIDIA_1)!, { estado: "removida", presaACaso: true });
    return true;
  });
  await rodar(criarDeps(mundo, { provedor }));
  assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`), "o original ficou");
});

Deno.test("handler: a primeira análise que responde depois de a foto já esperar uma nova não grava nada", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, fazerJpeg(400, 300));
  const original = mundo.objetos.get(`perfil/${MIDIA_1}.jpg`);
  // Enquanto o provedor pensa, outra execução recusa a foto e a pessoa pede a nova análise: ela volta a `em_analise`.
  const provedor = provedorMock(mundo, () => {
    mundo.midias.get(MIDIA_1)!.novaAnalise = true;
    return true;
  });
  const { corpo } = await rodar(criarDeps(mundo, { provedor }));
  assertEquals([corpo.aprovadas, corpo.ignoradas], [0, 1]);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals(mundo.objetos.get(`perfil/${MIDIA_1}.jpg`), original);
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
});

Deno.test("handler: a fila da pessoa sai com a moderação parada, sem provedor: prepara e publica", async () => {
  const mundo = novoMundo();
  mundo.controle.parada = true;
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, fazerJpeg(400, 300), { reanalise: true });
  Object.assign(mundo.midias.get(MIDIA_2)!, { novaAnalise: true });
  const original2 = mundo.objetos.get(`perfil/${MIDIA_2}.jpg`);
  mundo.filaPessoa.push({ msg_id: 9001, midia_id: MIDIA_1, acao: "preparar" }, { msg_id: 9002, midia_id: MIDIA_2, acao: "publicar" });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));

  assertEquals(corpo.parada, true);
  assertEquals(corpo.da_pessoa, { preparadas: 1, publicadas: 1, recusadas: 0, pendentes: 0 });
  assertEquals(mundo.chamadasProvedor, 0);
  assertFalse(contem(mundo.objetos.get(`perfil/${MIDIA_1}.jpg`)!, "Exif"), "o preparo tira os metadados");
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise", "preparar não decide nada");
  assertEquals(mundo.midias.get(MIDIA_2)?.estado, "aprovada");
  assertEquals(mundo.objetos.get(`perfil/${MIDIA_2}.jpg`), original2);
  assert(mundo.objetos.has(`perfil/${MIDIA_2}_thumb.jpg`));
  assertEquals(mundo.removidosDaPessoa, [9001, 9002]);
});

Deno.test("handler: a aprovação que o banco não publica não deixa miniatura nem repete", async () => {
  for (const resultado of ["caso", "mudou"] as const) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, fazerJpeg(400, 300));
    mundo.publicar = () => {
      Object.assign(mundo.midias.get(MIDIA_1)!, resultado === "mudou" ? { estado: "removida" } : { presaACaso: true });
      return resultado;
    };
    mundo.filaPessoa.push({ msg_id: 9003, midia_id: MIDIA_1, acao: "publicar" });
    await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    // Com caso aberto nada é apagado; a trocada sem caso não fica com a miniatura que esta criou.
    assertEquals(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`), resultado === "caso", resultado);
    assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`));
    assertEquals(mundo.removidosDaPessoa, [9003]);
  }
});

Deno.test("handler: o que falha na fila da pessoa fica na fila e avisa", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, fazerJpeg(400, 300));
  mundo.falhaStorage = (metodo) => metodo === "POST" ? 500 : undefined;
  mundo.filaPessoa.push({ msg_id: 9004, midia_id: MIDIA_1, acao: "publicar" });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals((corpo.da_pessoa as { pendentes: number }).pendentes, 1);
  assertEquals(mundo.removidosDaPessoa, []);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
});

Deno.test("handler: processa várias mensagens do lote de forma independente", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, Uint8Array.of(1, 2, 3, 4, 5));
  const { corpo } = await rodar(criarDeps(mundo));
  assertEquals(corpo.mensagens_lidas, 2);
  assertEquals(corpo.aprovadas, 1);
  assertEquals(corpo.recusadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(mundo.midias.get(MIDIA_2)?.estado, "recusada");
});

// ---------------------------------------------------------------------------------------
// Falha fechada: o que NÃO pode acontecer quando algo dá errado
// ---------------------------------------------------------------------------------------

/** Falha transitória: nada publicado, nada recusado, mensagem continua na fila. */
function assertFalhouFechado(mundo: Mundo, corpo: Record<string, unknown>, msg: MensagemModeracao, motivo?: string) {
  const m = mundo.midias.get(msg.midia_id)!;
  assertEquals(m.estado, "em_analise");
  assertEquals(m.motivo_codigo, null);
  assertEquals(mundo.removidosDaFila, []);
  assertEquals(corpo.aprovadas, 0);
  assertEquals(corpo.recusadas, 0);
  const pendentes = corpo.pendentes as Array<{ midia_id: string; motivo: string }>;
  assertEquals(pendentes.length, 1);
  assertEquals(pendentes[0].midia_id, msg.midia_id);
  if (motivo) assertEquals(pendentes[0].motivo, motivo);
}

Deno.test("falha fechada: Storage fora do ar no download mantém em_analise e a mensagem na fila", async () => {
  for (const falha of ["rede", 500, 503, 404] as FalhaStorage[]) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
    mundo.falhaStorage = (metodo) => metodo === "GET" ? falha : undefined;
    const { resp, corpo } = await rodar(criarDeps(mundo));
    assertEquals(resp.status, 200, String(falha));
    assertFalhouFechado(mundo, corpo, msg);
  }
});

Deno.test("falha fechada: erro ao gravar o original ou a miniatura não aprova", async () => {
  for (const alvo of [`perfil/${MIDIA_1}.jpg`, `perfil/${MIDIA_1}_thumb.jpg`]) {
    for (const falha of ["rede", 500] as FalhaStorage[]) {
      const mundo = novoMundo();
      const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
      mundo.falhaStorage = (metodo, caminho) => metodo === "POST" && caminho === alvo ? falha : undefined;
      const provedor = provedorMock(mundo);
      const { corpo } = await rodar(criarDeps(mundo, { provedor }));
      assertFalhouFechado(mundo, corpo, msg, falha === "rede" ? "storage_indisponivel" : "storage_upload");
      // A foto tem metadados: sem conseguir gravá-la limpa, ela não é enviada. A miniatura só é gravada depois do veredito.
      const envios = alvo.endsWith("_thumb.jpg") ? 1 : 0;
      assertEquals([mundo.chamadasProvedor, mundo.reservas.length], [envios, envios]);
    }
  }
});

Deno.test("falha fechada: banco fora ao ler a mídia mantém tudo como está", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { obterMidia: () => true };
  const { corpo } = await rodar(criarDeps(mundo));
  assertFalhouFechado(mundo, corpo, msg, "erro_interno");
  assertEquals(mundo.chamadasStorage, []);
});

Deno.test("falha fechada: banco fora ao aprovar não confirma a mensagem", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { marcarAprovada: () => true };
  const { corpo } = await rodar(criarDeps(mundo));
  assertFalhouFechado(mundo, corpo, msg, "erro_interno");
});

Deno.test("falha fechada: banco fora ao recusar não confirma a mensagem", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, Uint8Array.of(1, 2, 3, 4));
  mundo.falhaBanco = { marcarRecusada: () => true };
  const { corpo } = await rodar(criarDeps(mundo));
  assertFalhouFechado(mundo, corpo, msg, "erro_interno");
});

Deno.test("falha fechada: uma mensagem com falha não impede as outras do lote", async () => {
  const mundo = novoMundo();
  const msg1 = semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, IMAGEM_BOA);
  mundo.falhaStorage = (_m, caminho) => caminho === `perfil/${MIDIA_1}.jpg` ? 500 : undefined;
  const { corpo } = await rodar(criarDeps(mundo));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals(mundo.midias.get(MIDIA_2)?.estado, "aprovada");
  assertFalse(mundo.removidosDaFila.includes(msg1.msg_id));
});

Deno.test("falha fechada: gerador de miniatura que quebra recusa como formato_invalido (determinístico)", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, {
    gerarMiniatura: () => {
      throw new Error("decodificação falhou");
    },
  }));
  assertEquals(corpo.recusadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.motivo_codigo, "formato_invalido");
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("falha fechada: foto válida mas grande demais para a memória fica em_analise, com alerta (não é recusada)", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, comDimensoes(fazerJpeg(300, 300), 4000, 3000));
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertFalhouFechado(mundo, corpo, msg, "miniatura_excede_memoria");
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(mundo.alertas, [{ evento: "moderacao_miniatura_excede_memoria", midia_id: MIDIA_1 }]);
  assertFalse(mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`));
});

Deno.test("falha fechada: provedor fora do ar mantém em_analise, não publica e consome a tentativa", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, "falha") }));
  assertFalhouFechado(mundo, corpo, msg, "provedor_indisponivel");
  assertEquals(mundo.reservas.length, 1, "tentativa iniciada consome de forma irreversível");
});

Deno.test("falha fechada: provedor fora do ar na primeira rodada e reanálise na segunda aprova consumindo as 2 tentativas", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  let falhar = true;
  const provedor: ProvedorModeracao = {
    nome: "mock",
    externo: true,
    analisar: () => {
      mundo.chamadasProvedor += 1;
      if (falhar) return Promise.reject(new ErroProvedor("rede_ou_timeout", 0));
      return Promise.resolve({ aprovada: true });
    },
  };
  const deps = criarDeps(mundo, { provedor });
  await rodar(deps);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  mundo.esperas.clear();
  falhar = false;
  mundo.removidosDaFila = [];
  mundo.fila[0].reanalise = true;
  const { corpo } = await rodar(deps);
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.reservas.length, 2);
});

Deno.test("falha fechada: tabela de consumo indisponível mantém em_analise (não chama o provedor às cegas)", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { reservar: () => true };
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertFalhouFechado(mundo, corpo, msg, "erro_interno");
  assertEquals(mundo.chamadasProvedor, 0);
});

// ---------------------------------------------------------------------------------------
// Teto mensal e limite por foto
// ---------------------------------------------------------------------------------------

Deno.test("teto mensal: ao estourar mantém em_analise, não chama o provedor e emite alerta estruturado", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.reservas.push({ midia_id: "outra", provedor: "mock", mes: "2026-11" }); // já gastou 1 de 1
  const { resp, corpo } = await rodar(criarDeps(mundo, {
    provedor: provedorMock(mundo),
    env: { MODERACAO_TETO_MENSAL: "1" },
  }));

  assertEquals(resp.status, 200);
  assertFalhouFechado(mundo, corpo, msg, "teto_mensal");
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(mundo.reservas.length, 1);
  assertEquals(mundo.alertas.length, 1);
  assertEquals(mundo.alertas[0], { evento: "moderacao_teto_mensal_estourado", provedor: "mock", mes: "2026-11", teto: 1 });
});

Deno.test("teto mensal: a reserva usa o mês de agora() e o teto do ambiente; mês novo recomeça a conta", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.reservas.push({ midia_id: "antiga", provedor: "mock", mes: "2026-10" });
  const { corpo } = await rodar(criarDeps(mundo, {
    provedor: provedorMock(mundo),
    env: { MODERACAO_TETO_MENSAL: "1" },
  }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.reservasPedidas, [{ mes: "2026-11", teto: 1, reanalise: false }]);
});

Deno.test("teto mensal: sem MODERACAO_TETO_MENSAL vale 5000", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.reservasPedidas[0].teto, 5000);
});

Deno.test("teto mensal: estourou no meio do lote, as já aprovadas ficam e as demais esperam", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, {
    provedor: provedorMock(mundo),
    env: { MODERACAO_TETO_MENSAL: "1" },
  }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals((corpo.pendentes as unknown[]).length, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(mundo.midias.get(MIDIA_2)?.estado, "em_analise");
  assertEquals(mundo.chamadasProvedor, 1);
});

// ---------------------------------------------------------------------------------------
// Aviso de cota mensal em 80%
// ---------------------------------------------------------------------------------------

const EVENTO_COTA_80 = "moderacao_cota_mensal_80";

function gastar(mundo: Mundo, quantas: number, mes = "2026-11"): void {
  for (let i = 0; i < quantas; i++) mundo.reservas.push({ midia_id: `gasta-${mes}-${i}`, provedor: "mock", mes });
}

function avisos80(mundo: Mundo): Array<Record<string, unknown>> {
  return mundo.alertas.filter((a) => a.evento === EVENTO_COTA_80);
}

Deno.test("cota 80%: abaixo de 80% não avisa", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 6); // a chamada desta foto leva o mês a 7 de 10
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(avisos80(mundo), []);
});

Deno.test("cota 80%: ao chegar em 80% avisa uma vez, no formato dos alertas de teto", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 7); // a chamada desta foto leva o mês a 8 de 10
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(corpo.aprovadas, 1); // o aviso não bloqueia a moderação
  assertEquals(avisos80(mundo), [{
    evento: EVENTO_COTA_80,
    provedor: "mock",
    mes: "2026-11",
    teto: 10,
    consumo: 8,
    limiar_percentual: 80,
  }]);
});

Deno.test("cota 80%: acima de 80% não repete, nem na mesma rodada nem nas seguintes", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, IMAGEM_BOA);
  gastar(mundo, 6); // as duas fotos levam o mês a 7 e a 8: só a segunda cruza
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } });
  await rodar(deps);
  assertEquals(avisos80(mundo).length, 1);

  const MIDIA_3 = "b4c00000-0000-4000-8000-000000000003";
  semear(mundo, MIDIA_3, IMAGEM_BOA);
  await rodar(deps); // 9 de 10
  assertEquals(avisos80(mundo).length, 1);
});

Deno.test("cota 80%: no teto continua o alerta existente e o aviso de 80% não volta", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 10); // já no teto
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals((corpo.pendentes as unknown[]).length, 1);
  assertEquals(mundo.alertas, [{ evento: "moderacao_teto_mensal_estourado", provedor: "mock", mes: "2026-11", teto: 10 }]);
});

Deno.test("cota 80%: de 8 a 10 de 10 avisa uma vez só, e a chamada seguinte bate no teto sem novo aviso", async () => {
  const mundo = novoMundo();
  const MIDIA_3 = "b4c00000-0000-4000-8000-000000000003";
  const MIDIA_4 = "b4c00000-0000-4000-8000-000000000004";
  for (const id of [MIDIA_1, MIDIA_2, MIDIA_3, MIDIA_4]) semear(mundo, id, IMAGEM_BOA);
  gastar(mundo, 7); // as três primeiras levam o mês a 8, 9 e 10; a quarta já encontra o teto
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(corpo.aprovadas, 3);
  assertEquals(avisos80(mundo).map((a) => a.consumo), [8]);
  assertEquals(mundo.alertas.filter((a) => a.evento === "moderacao_teto_mensal_estourado").length, 1);
});

Deno.test("cota 80%: teto reduzido no meio do mês (10 para 5, consumo 4) avisa uma vez e não repete", async () => {
  const mundo = novoMundo();
  const MIDIA_3 = "b4c00000-0000-4000-8000-000000000003";
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 3);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(avisos80(mundo), []); // 4 de 10: abaixo do limiar 8

  semear(mundo, MIDIA_2, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "5" } });
  await rodar(deps); // 5 de 5: o limiar novo é 4, e o consumo já o alcançou
  assertEquals(avisos80(mundo).map((a) => [a.teto, a.consumo]), [[5, 5]]);

  semear(mundo, MIDIA_3, IMAGEM_BOA);
  await rodar(deps); // no teto: só o alerta de teto
  assertEquals(avisos80(mundo).length, 1);
});

Deno.test("cota 80%: teto reduzido abaixo do consumo atual avisa na primeira reserva que ainda cabe, e nunca mais no mês", async () => {
  const mundo = novoMundo();
  const MIDIA_3 = "b4c00000-0000-4000-8000-000000000003";
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 7);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "12" } }));
  assertEquals(avisos80(mundo), []); // 8 de 12: o limiar é 10

  semear(mundo, MIDIA_2, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "9" } }));
  assertEquals(avisos80(mundo).map((a) => [a.teto, a.consumo]), [[9, 9]]); // 9 de 9 passou do limiar 8

  semear(mundo, MIDIA_3, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "20" } }));
  assertEquals(avisos80(mundo).length, 1); // teto de volta a 20: 10 de 20, a marca já existe
});

Deno.test("cota 80%: reservarViaFuncao chama a função do banco com o percentual e lê as colunas do resultado", async () => {
  const chamadas: Array<{ texto: string; valores: unknown[] }> = [];
  // As colunas `resultado`, `consumo_mes` e `avisar_cota` são as que o pgTAP 891 lê da função real.
  const sql = (partes: TemplateStringsArray, ...valores: unknown[]) => {
    chamadas.push({ texto: partes.join("?"), valores });
    return Promise.resolve([{ resultado: "ok", consumo_mes: 8, avisar_cota: true }]);
  };
  const r = await reservarViaFuncao(sql, { midia_id: MIDIA_1, reanalise: true }, "azure", "2026-11", 10);
  assertEquals(r, { resultado: "ok", consumoMes: 8, avisarCota: true });
  assertEquals(chamadas.length, 1);
  assertEquals(chamadas[0].texto.includes("privado.reservar_envio_da_foto"), true);
  assertEquals(chamadas[0].valores, [MIDIA_1, true, "azure", "2026-11", 10, PERCENTUAL_AVISO_COTA]);
  assertEquals(PERCENTUAL_AVISO_COTA, 80);
});

Deno.test("cota 80%: reservarViaFuncao sem linha de resposta falha fechado", async () => {
  const sql = () => Promise.resolve([]);
  await assertRejects(() => reservarViaFuncao(sql, { midia_id: MIDIA_1, reanalise: false }, "azure", "2026-11", 10));
});

Deno.test("cota 80%: a virada de mês zera a conta e o aviso volta a valer no mês novo", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 8, "2026-11"); // novembro já passou dos 80%
  let agora = new Date("2026-12-01T03:00:00Z");
  const deps = criarDeps(mundo, {
    provedor: provedorMock(mundo),
    env: { MODERACAO_TETO_MENSAL: "10" },
    agora: () => agora,
  });
  await rodar(deps); // dezembro: 1 de 10
  assertEquals(avisos80(mundo), []);

  const MIDIA_3 = "b4c00000-0000-4000-8000-000000000003";
  semear(mundo, MIDIA_3, IMAGEM_BOA);
  gastar(mundo, 6, "2026-12"); // 1 + 6 = 7; a próxima chamada leva dezembro a 8
  agora = new Date("2026-12-15T12:00:00Z");
  await rodar(deps);
  assertEquals(avisos80(mundo).map((a) => [a.mes, a.consumo]), [["2026-12", 8]]);
});

Deno.test("cota 80%: dois pedidos simultâneos em 80% geram um único aviso", async () => {
  const mundo = novoMundo();
  const msgA = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const msgB = semear(mundo, MIDIA_2, IMAGEM_BOA);
  gastar(mundo, 6); // as duas chamadas levam o mês a 7 e a 8
  const env = { MODERACAO_TETO_MENSAL: "10" };
  // Dois workers sobre o mesmo consumo, cada um com a sua mensagem.
  const pedido = (msg: MensagemModeracao) => {
    const deps = criarDeps(mundo, { provedor: provedorMock(mundo), env });
    deps.sqlClient!.lerLote = () => Promise.resolve([msg]);
    return rodar(deps);
  };
  await Promise.all([pedido(msgA), pedido(msgB)]);
  assertEquals(avisos80(mundo).length, 1);
  assertEquals(mundo.reservas.length, 8);
});

Deno.test("cota 80%: avisarCota=true emite alerta e chama confirmarAvisoCota uma vez", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 7); // leva o mês a 8 de 10
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(avisos80(mundo).length, 1);
  assertEquals(mundo.confirmacoesAviso, [{ provedor: "mock", mes: "2026-11", limiarPercentual: 80 }]);
});

Deno.test("cota 80%: confirmarAvisoCota com erro não derruba moderação e emite alerta de não confirmado", async () => {
  const mundo = novoMundo();
  mundo.falhaBanco = { confirmarAviso: () => true };
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 7); // leva o mês a 8 de 10
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(avisos80(mundo).length, 1);
  const naoConfirmados = mundo.alertas.filter((a) => a.evento === "moderacao_cota_aviso_nao_confirmado");
  assertEquals(naoConfirmados, [{
    evento: "moderacao_cota_aviso_nao_confirmado",
    provedor: "mock",
    mes: "2026-11",
  }]);
});

Deno.test("cota 80%: avisarCota=false não chama confirmarAvisoCota", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  gastar(mundo, 5); // leva o mês a 6 de 10 -> avisarCota = false
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "10" } }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(avisos80(mundo).length, 0);
  assertEquals(mundo.confirmacoesAviso.length, 0);
});

Deno.test("cota 80%: reserva teto_mensal com avisarCota=true emite alerta, confirma e mantém falha de teto_mensal", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  deps.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "teto_mensal", consumoMes: 10, avisarCota: true });
  const { corpo } = await rodar(deps);
  assertEquals(avisos80(mundo).length, 1);
  assertEquals(mundo.confirmacoesAviso, [{ provedor: "mock", mes: "2026-11", limiarPercentual: 80 }]);
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(mundo.removidosDaFila.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals(corpo.aprovadas, 0);
  assertEquals((corpo.pendentes as Array<{ motivo: string }>)[0]?.motivo, "teto_mensal");
  assertEquals(mundo.alertas.some((a) => a.evento === "moderacao_teto_mensal_estourado"), true);
});

Deno.test("cota 80%: reserva limite_foto com avisarCota=true emite alerta, confirma e mantém falha de limite_foto", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  deps.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "limite_foto", consumoMes: 8, avisarCota: true });
  const { corpo } = await rodar(deps);
  assertEquals(avisos80(mundo).length, 1);
  assertEquals(mundo.confirmacoesAviso, [{ provedor: "mock", mes: "2026-11", limiarPercentual: 80 }]);
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(mundo.removidosDaFila.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals(corpo.aprovadas, 0);
  assertEquals((corpo.pendentes as Array<{ motivo: string }>)[0]?.motivo, "limite_por_foto");
  assertEquals(mundo.alertas.some((a) => a.evento === "moderacao_limite_por_foto"), true);
});

Deno.test("cota 80%: avisarCota=false em teto_mensal e limite_foto não emite alerta nem chama confirmação", async () => {
  const mundoTeto = novoMundo();
  semear(mundoTeto, MIDIA_1, IMAGEM_BOA);
  const depsTeto = criarDeps(mundoTeto, { provedor: provedorMock(mundoTeto) });
  depsTeto.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "teto_mensal", consumoMes: 10, avisarCota: false });
  await rodar(depsTeto);
  assertEquals(avisos80(mundoTeto).length, 0);
  assertEquals(mundoTeto.confirmacoesAviso.length, 0);

  const mundoFoto = novoMundo();
  semear(mundoFoto, MIDIA_1, IMAGEM_BOA);
  const depsFoto = criarDeps(mundoFoto, { provedor: provedorMock(mundoFoto) });
  depsFoto.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "limite_foto", consumoMes: 8, avisarCota: false });
  await rodar(depsFoto);
  assertEquals(avisos80(mundoFoto).length, 0);
  assertEquals(mundoFoto.confirmacoesAviso.length, 0);
});

Deno.test("cota 80%: confirmarAvisoCota com erro em teto_mensal e limite_foto não altera desfecho", async () => {
  const mundoTeto = novoMundo();
  mundoTeto.falhaBanco = { confirmarAviso: () => true };
  semear(mundoTeto, MIDIA_1, IMAGEM_BOA);
  const depsTeto = criarDeps(mundoTeto, { provedor: provedorMock(mundoTeto) });
  depsTeto.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "teto_mensal", consumoMes: 10, avisarCota: true });
  const { corpo: corpoTeto } = await rodar(depsTeto);
  assertEquals(avisos80(mundoTeto).length, 1);
  assertEquals(mundoTeto.alertas.some((a) => a.evento === "moderacao_cota_aviso_nao_confirmado"), true);
  assertEquals(mundoTeto.chamadasProvedor, 0);
  assertEquals((corpoTeto.pendentes as Array<{ motivo: string }>)[0]?.motivo, "teto_mensal");

  const mundoFoto = novoMundo();
  mundoFoto.falhaBanco = { confirmarAviso: () => true };
  semear(mundoFoto, MIDIA_1, IMAGEM_BOA);
  const depsFoto = criarDeps(mundoFoto, { provedor: provedorMock(mundoFoto) });
  depsFoto.sqlClient!.reservarChamada = () => Promise.resolve({ resultado: "limite_foto", consumoMes: 8, avisarCota: true });
  const { corpo: corpoFoto } = await rodar(depsFoto);
  assertEquals(avisos80(mundoFoto).length, 1);
  assertEquals(mundoFoto.alertas.some((a) => a.evento === "moderacao_cota_aviso_nao_confirmado"), true);
  assertEquals(mundoFoto.chamadasProvedor, 0);
  assertEquals((corpoFoto.pendentes as Array<{ motivo: string }>)[0]?.motivo, "limite_por_foto");
});

Deno.test("cota 80%: confirmarAvisoViaFuncao chama a função do banco e lê o resultado", async () => {
  const chamadas: Array<{ texto: string; valores: unknown[] }> = [];
  const sql = (partes: TemplateStringsArray, ...valores: unknown[]) => {
    chamadas.push({ texto: partes.join("?"), valores });
    return Promise.resolve([{ confirmou: true }]);
  };
  const r = await confirmarAvisoViaFuncao(sql, "azure", "2026-11", 80);
  assertEquals(r, true);
  assertEquals(chamadas.length, 1);
  assertEquals(chamadas[0].texto.includes("privado.confirmar_aviso_cota_moderacao"), true);
  assertEquals(chamadas[0].valores, ["azure", "2026-11", 80]);
});

Deno.test("teto mensal zero bloqueia qualquer provedor externo, mas não o local", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "0" } }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");

  const mundoLocal = novoMundo();
  semear(mundoLocal, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundoLocal, { env: { MODERACAO_TETO_MENSAL: "0" } }));
  assertEquals(mundoLocal.midias.get(MIDIA_1)?.estado, "aprovada");
});

Deno.test("limite por foto: veredito que o banco não gravou não vira reenvio; a foto é encerrada sem publicar", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { marcarAprovada: () => true, registrarSucesso: () => true }; // o banco não gravou nem o veredito
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });

  await rodar(deps);
  assertEquals(mundo.chamadasProvedor, 1);

  const { corpo } = await rodar(deps);
  assertEquals(mundo.chamadasProvedor, 1, "a segunda rodada não pode pagar outra chamada");
  assertEquals(corpo.nao_publicadas, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.motivo_recusa, "nao_analisada");
  assert(mundo.alertas.some((a) => a.evento === "moderacao_esgotada_nao_publicada" && a.midia_id === MIDIA_1));
});

Deno.test("limite por foto: pedido de reanálise libera exatamente 1 chamada extra", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { marcarAprovada: () => true, registrarSucesso: () => true };
  const provedor = provedorMock(mundo);
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 1);

  // O banco volta, e a fila recebe a mesma mídia marcada como reanálise.
  mundo.falhaBanco = undefined;
  mundo.removidosDaFila = [];
  mundo.fila[0].reanalise = true;
  const { corpo } = await rodar(criarDeps(mundo, { provedor }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.chamadasProvedor, 2);
  assertEquals(mundo.reservasPedidas.at(-1)?.reanalise, true);

  // E uma terceira nunca é permitida.
  mundo.midias.get(MIDIA_1)!.estado = "em_analise";
  mundo.removidosDaFila = [];
  const { corpo: terceira } = await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 2);
  // Com a nova análise pedida, a foto sai da fila e espera uma pessoa.
  assertEquals([terceira.nao_publicadas, mundo.midias.get(MIDIA_1)?.estado, mundo.removidosDaFila.length], [0, "em_analise", 1]);
});

// ---------------------------------------------------------------------------------------
// Alertas de mensagem presa
// ---------------------------------------------------------------------------------------

Deno.test("alerta: mensagem relida 5 vezes sem sair do lugar aparece em `alertas` e nos logs", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA, { read_ct: 5 });
  semear(mundo, MIDIA_2, IMAGEM_BOA, { read_ct: 4 });
  mundo.falhaStorage = (metodo) => metodo === "GET" ? 500 : undefined;
  const { corpo } = await rodar(criarDeps(mundo));

  const alertas = corpo.alertas as Array<{ midia_id: string; read_ct: number }>;
  assertEquals(alertas.length, 1);
  assertEquals(alertas[0].midia_id, MIDIA_1);
  assertEquals(alertas[0].read_ct, 5);
  assertEquals(mundo.alertas.filter((a) => a.evento === "moderacao_mensagem_presa").length, 1);
});

Deno.test("alerta: o log estruturado não carrega bytes, caminho nem metadados da imagem", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA, { read_ct: 9 });
  mundo.falhaStorage = () => 500;
  await rodar(criarDeps(mundo));
  const serializado = JSON.stringify(mundo.alertas);
  assertFalse(serializado.includes("GPSLatitude"));
  assertFalse(serializado.includes("perfil/"));
  assertFalse(serializado.includes(MOCK_SERVICE_ROLE));
});

// ---------------------------------------------------------------------------------------
// Configuração e seleção de provedor pelo ambiente
// ---------------------------------------------------------------------------------------

Deno.test("configuração inválida responde 500 antes de tocar na fila", async () => {
  const invalidos: Array<Record<string, string>> = [
    { MODERACAO_PROVEDOR: "openai" },
    { MODERACAO_PROVEDOR: "azure" },
    { MODERACAO_PROVEDOR: "desconhecido" },
    { MODERACAO_PROVEDOR: "mock" },
    { MODERACAO_TETO_MENSAL: "muitas" },
  ];
  for (const env of invalidos) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const { resp, corpo } = await rodar(criarDeps(mundo, { env }));
    assertEquals(resp.status, 500, JSON.stringify(env));
    assertEquals(corpo.code, "erro_configuracao");
    assertEquals(mundo.lerLoteArgs.length, 0, JSON.stringify(env));
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  }
});

Deno.test("configuração inválida não vaza a chave no alerta", async () => {
  const mundo = novoMundo();
  await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "azure", AZURE_CONTENT_SAFETY_KEY: "chave-secreta-azure" } }));
  assertFalse(JSON.stringify(mundo.alertas).includes("chave-secreta-azure"));
});

// Guarda contra o provedor `local` fora do ambiente local (cartão Trello yPhXgTCY, item 1).
// `local` aprova toda foto sem olhar para ela; em hospedagem real isso é moderação de mentira.
// O sinal de ambiente é o host de SUPABASE_URL, que a hospedagem define e o código já exige.
const URL_HOSPEDADA = "https://abcdefghijklmnopqrst.supabase.co";

Deno.test("guarda: fora do ambiente local, sem provedor real, recusa com erro_configuracao e não toca na fila", async () => {
  const envs: Array<Record<string, string>> = [
    {},
    { MODERACAO_PROVEDOR: "" },
    { MODERACAO_PROVEDOR: "  " },
    { MODERACAO_PROVEDOR: "local" },
    { MODERACAO_PROVEDOR: " LOCAL " },
  ];
  for (const env of envs) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl: URL_HOSPEDADA }));
    const rotulo = JSON.stringify(env);
    assertEquals(resp.status, 500, rotulo);
    assertEquals(corpo.code, "erro_configuracao", rotulo);
    assertEquals(corpo.aprovadas, undefined, rotulo);
    assertEquals(mundo.lerLoteArgs.length, 0, rotulo);
    assertEquals(mundo.removidosDaFila.length, 0, rotulo);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise", rotulo);
    assertEquals(mundo.alertas.length, 1, rotulo);
    assertEquals(mundo.alertas[0].evento, "moderacao_configuracao_invalida", rotulo);
    assert(String(mundo.alertas[0].detalhe).includes("MODERACAO_PROVEDOR"), rotulo);
  }
});

Deno.test("guarda: o alerta da recusa não carrega a URL nem o valor de segredo", async () => {
  const mundo = novoMundo();
  await rodar(criarDeps(mundo, {
    env: { MODERACAO_PROVEDOR: "local", AZURE_CONTENT_SAFETY_KEY: "chave-secreta-azure" },
    supabaseUrl: URL_HOSPEDADA,
  }));
  const serializado = JSON.stringify(mundo.alertas);
  assertEquals(mundo.alertas.length, 1);
  assertFalse(serializado.includes("chave-secreta-azure"));
  assertFalse(serializado.includes("abcdefghijklmnopqrst"));
});

Deno.test("guarda: SUPABASE_URL ilegível ou desconhecida conta como fora do ambiente local", async () => {
  for (const supabaseUrl of ["isto-nao-e-url", "https://frila-dev.exemplo.com.br", "http://127.0.0.1.exemplo.com"]) {
    const mundo = novoMundo();
    const { resp, corpo } = await rodar(criarDeps(mundo, { env: {}, supabaseUrl }));
    assertEquals(resp.status, 500, supabaseUrl);
    assertEquals(corpo.code, "erro_configuracao", supabaseUrl);
    assertEquals(mundo.lerLoteArgs.length, 0, supabaseUrl);
  }
});

Deno.test("guarda: fora do ambiente local, com provedor real sintético configurado, segue e modera por ele", async () => {
  const casos: Array<{ env: Record<string, string>; nome: string; resposta: unknown }> = [
    {
      env: { MODERACAO_PROVEDOR: "openai", OPENAI_API_KEY: "k-sintetica" },
      nome: "openai",
      resposta: { results: [{ flagged: false }] },
    },
    {
      env: {
        MODERACAO_PROVEDOR: "azure",
        AZURE_CONTENT_SAFETY_KEY: "k-sintetica",
        AZURE_CONTENT_SAFETY_ENDPOINT: "https://azure-sintetico.exemplo.test",
      },
      nome: "azure",
      resposta: { categoriesAnalysis: [{ category: "Sexual", severity: 0 }, { category: "Violence", severity: 0 }] },
    },
  ];
  for (const { env, nome, resposta } of casos) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    mundo.apiExterna = () => json(resposta);
    const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl: URL_HOSPEDADA }));
    assertEquals(resp.status, 200, nome);
    assertEquals(corpo.aprovadas, 1, nome);
    assertEquals(mundo.chamadasProvedor, 1, nome);
    assertEquals(mundo.reservas.map((x) => [x.midia_id, x.provedor, x.mes]), [[MIDIA_1, nome, "2026-11"]], nome);
    assertEquals(mundo.alertas.length, 0, nome);
  }
});

Deno.test("guarda: em ambiente local o provedor local segue valendo, sem variável e com MODERACAO_PROVEDOR=local", async () => {
  const urls = ["http://127.0.0.1:54321", "http://localhost:54321", "http://[::1]:54321", "http://kong:8000", "http://host.docker.internal:54321"];
  for (const supabaseUrl of urls) {
    for (const env of [{}, { MODERACAO_PROVEDOR: "local" }]) {
      const mundo = novoMundo();
      semear(mundo, MIDIA_1, IMAGEM_BOA);
      const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl }));
      const rotulo = `${supabaseUrl} ${JSON.stringify(env)}`;
      assertEquals(resp.status, 200, rotulo);
      assertEquals(corpo.aprovadas, 1, rotulo);
      assertEquals(mundo.chamadasProvedor, 0, rotulo);
    }
  }
});

const URL_PROD = `https://${HOST_PROD}`;

Deno.test("guarda: no DEV com MODERACAO_PERMITE_LOCAL=1 e provedor local, aceita e modera", async () => {
  const urlsDev = [
    "https://abcdefghijklmnopqrst.supabase.co",
    "https://jcobftbhbqdikratzizz.supabase.co",
  ];
  const envs = [
    { MODERACAO_PERMITE_LOCAL: "1" },
    { MODERACAO_PERMITE_LOCAL: " 1 " },
    { MODERACAO_PROVEDOR: "local", MODERACAO_PERMITE_LOCAL: "1" },
  ];
  for (const supabaseUrl of urlsDev) {
    for (const env of envs) {
      const mundo = novoMundo();
      semear(mundo, MIDIA_1, IMAGEM_BOA);
      const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl }));
      const rotulo = `${supabaseUrl} ${JSON.stringify(env)}`;
      assertEquals(resp.status, 200, rotulo);
      assertEquals(corpo.aprovadas, 1, rotulo);
      assertEquals(mundo.chamadasProvedor, 0, rotulo);
      assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada", rotulo);
      assertEquals(mundo.alertas.length, 0, rotulo);
    }
  }
});

Deno.test("guarda: no DEV sem MODERACAO_PERMITE_LOCAL, recusa com 500 erro_configuracao", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { resp, corpo } = await rodar(criarDeps(mundo, { env: {}, supabaseUrl: URL_HOSPEDADA }));
  assertEquals(resp.status, 500);
  assertEquals(corpo.code, "erro_configuracao");
  assertEquals(corpo.aprovadas, undefined);
  assertEquals(mundo.lerLoteArgs.length, 0);
  assertEquals(mundo.removidosDaFila.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals(mundo.alertas.length, 1);
  assertEquals(mundo.alertas[0].evento, "moderacao_configuracao_invalida");
  assert(String(mundo.alertas[0].detalhe).includes("MODERACAO_PROVEDOR"));
});

Deno.test("guarda: no Prod (hbjkkcenbudiezmamiak) com MODERACAO_PERMITE_LOCAL=1, recusa com 500 erro_configuracao", async () => {
  const envs = [
    { MODERACAO_PERMITE_LOCAL: "1" },
    { MODERACAO_PERMITE_LOCAL: " 1 " },
    { MODERACAO_PROVEDOR: "local", MODERACAO_PERMITE_LOCAL: "1" },
  ];
  for (const env of envs) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl: URL_PROD }));
    const rotulo = JSON.stringify(env);
    assertEquals(resp.status, 500, rotulo);
    assertEquals(corpo.code, "erro_configuracao", rotulo);
    assertEquals(corpo.aprovadas, undefined, rotulo);
    assertEquals(mundo.lerLoteArgs.length, 0, rotulo);
    assertEquals(mundo.removidosDaFila.length, 0, rotulo);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise", rotulo);
    assertEquals(mundo.alertas.length, 1, rotulo);
    assertEquals(mundo.alertas[0].evento, "moderacao_configuracao_invalida", rotulo);
    assert(String(mundo.alertas[0].detalhe).includes("MODERACAO_PROVEDOR"), rotulo);
    assertFalse(JSON.stringify(mundo.alertas).includes("hbjkkcenbudiezmamiak"), rotulo);
  }
});

Deno.test("guarda: MODERACAO_PERMITE_LOCAL com valor diferente de 1 recusa fora do ambiente local", async () => {
  const valoresInvalidos = ["true", "0", "false", "sim", "yes", "2", "local", ""];
  for (const valor of valoresInvalidos) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const env = { MODERACAO_PERMITE_LOCAL: valor };
    const { resp, corpo } = await rodar(criarDeps(mundo, { env, supabaseUrl: URL_HOSPEDADA }));
    const rotulo = `valor=${valor}`;
    assertEquals(resp.status, 500, rotulo);
    assertEquals(corpo.code, "erro_configuracao", rotulo);
    assertEquals(corpo.aprovadas, undefined, rotulo);
    assertEquals(mundo.lerLoteArgs.length, 0, rotulo);
    assertEquals(mundo.removidosDaFila.length, 0, rotulo);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise", rotulo);
    assertEquals(mundo.alertas.length, 1, rotulo);
    assertEquals(mundo.alertas[0].evento, "moderacao_configuracao_invalida", rotulo);
  }
});

Deno.test("MODERACAO_PROVEDOR=openai: uma chamada por foto, aprova quando não sinalizada", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.apiExterna = () => json({ results: [{ flagged: false }] });
  const { corpo } = await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "openai", OPENAI_API_KEY: "k-openai" } }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.chamadasProvedor, 1);
  assertEquals(mundo.reservas.map((x) => [x.midia_id, x.provedor, x.mes]), [[MIDIA_1, "openai", "2026-11"]]);
});

Deno.test("MODERACAO_PROVEDOR=openai: foto sinalizada vira conteudo_improprio", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.apiExterna = () => json({ results: [{ flagged: true }] });
  await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "openai", OPENAI_API_KEY: "k-openai" } }));
  assertEquals(mundo.midias.get(MIDIA_1)?.motivo_codigo, "conteudo_improprio");
});

Deno.test("MODERACAO_PROVEDOR=openai: HTTP 500 do provedor mantém em_analise", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.apiExterna = () => json({}, 500);
  const { corpo } = await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "openai", OPENAI_API_KEY: "k-openai" } }));
  assertFalhouFechado(mundo, corpo, msg, "provedor_indisponivel");
  assertEquals((corpo.pendentes as Array<{ status: number }>)[0].status, 500);
  assertEquals(mundo.reservas.length, 1);
});

Deno.test("MODERACAO_PROVEDOR=azure: severidade alta reprova, baixa aprova", async () => {
  const env = {
    MODERACAO_PROVEDOR: "azure",
    AZURE_CONTENT_SAFETY_KEY: "k-azure",
    AZURE_CONTENT_SAFETY_ENDPOINT: "https://frila.cognitiveservices.azure.com",
  };
  const mundoReprova = novoMundo();
  semear(mundoReprova, MIDIA_1, IMAGEM_BOA);
  mundoReprova.apiExterna = () => json({ categoriesAnalysis: [{ category: "Violence", severity: 6 }, { category: "Sexual", severity: 0 }] });
  await rodar(criarDeps(mundoReprova, { env }));
  assertEquals(mundoReprova.midias.get(MIDIA_1)?.motivo_codigo, "conteudo_improprio");
  assertEquals(mundoReprova.reservas[0].provedor, "azure");

  const mundoAprova = novoMundo();
  semear(mundoAprova, MIDIA_1, IMAGEM_BOA);
  mundoAprova.apiExterna = () => json({ categoriesAnalysis: [{ category: "Violence", severity: 0 }, { category: "Sexual", severity: 2 }] });
  await rodar(criarDeps(mundoAprova, { env }));
  assertEquals(mundoAprova.midias.get(MIDIA_1)?.estado, "aprovada");
});

Deno.test("provedor injetado tem precedência sobre MODERACAO_PROVEDOR", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, {
    provedor: provedorMock(mundo, () => true, false),
    env: { MODERACAO_PROVEDOR: "openai" }, // sem chave: quebraria se fosse usado
  }));
  assertEquals(corpo.aprovadas, 1);
  assertEquals(mundo.chamadasProvedor, 1);
});

Deno.test("o provedor externo recebe a imagem já sanitizada, nunca o original com EXIF", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  let recebida: Uint8Array | null = null;
  const provedor: ProvedorModeracao = {
    nome: "mock",
    externo: true,
    analisar: ({ original }) => {
      recebida = original;
      return Promise.resolve({ aprovada: true });
    },
  };
  await rodar(criarDeps(mundo, { provedor }));
  assert(recebida);
  assertFalse(contem(recebida!, "GPSLatitude"));
  assertFalse(contem(recebida!, "iPhone"));
});

// ---------------------------------------------------------------------------------------
// #433: nova análise pedida pelo titular (LGPD art. 20). Regressão do Lince Codex.
// A recusa original gasta a única chamada por foto; a mensagem da RPC traz reanalise=true,
// que autoriza exatamente UMA consulta extra: 2 no total, nunca 3, sem autoaprovar.
// ---------------------------------------------------------------------------------------

async function recusadaPeloProvedor(mundo: Mundo, provedor: ReturnType<typeof provedorMock>) {
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "recusada");
  assertEquals(mundo.chamadasProvedor, 1);
  // O pedido de nova análise devolve a foto a em_analise (a RPC limpa o motivo).
  const m = mundo.midias.get(MIDIA_1)!;
  m.estado = "em_analise";
  m.motivo_codigo = null;
  mundo.fila = [];
  mundo.removidosDaFila = [];
}

Deno.test("#433: nova análise com reanalise=true consulta o provedor uma segunda vez e publica a foto aprovada", async () => {
  const mundo = novoMundo();
  let n = 0;
  const provedor = provedorMock(mundo, () => ++n > 1);
  await recusadaPeloProvedor(mundo, provedor);
  semear(mundo, MIDIA_1, IMAGEM_BOA, { reanalise: true });
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 2, "o direito de revisão chega ao provedor");
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
});

Deno.test("#433: sem reanalise, foto que já teve veredito não ganha consulta extra e não é publicada", async () => {
  const mundo = novoMundo();
  let n = 0;
  const provedor = provedorMock(mundo, () => ++n > 1);
  await recusadaPeloProvedor(mundo, provedor);
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 1);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "nao_publicada");
});

Deno.test("#433: reanalise=true nunca dá uma terceira consulta, e a segunda recusa não vira aprovação", async () => {
  const mundo = novoMundo();
  const provedor = provedorMock(mundo, () => false);
  await recusadaPeloProvedor(mundo, provedor);
  semear(mundo, MIDIA_1, IMAGEM_BOA, { reanalise: true });
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 2);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "recusada");
  // Uma mensagem forjada ou repetida com o marcador não abre uma terceira chamada.
  const m = mundo.midias.get(MIDIA_1)!;
  m.estado = "em_analise";
  m.motivo_codigo = null;
  mundo.fila = [];
  mundo.removidosDaFila = [];
  semear(mundo, MIDIA_1, IMAGEM_BOA, { reanalise: true });
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 2, "a nova análise dá um envio só");
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
});

// ---------------------------------------------------------------------------------------
// Parada da moderação (decisão do JP, 21/12/2026)
// ---------------------------------------------------------------------------------------

const ids = (n: number) => Array.from({ length: n }, (_, i) => `b4c00000-0000-4000-8000-0000000001${String(i).padStart(2, "0")}`);
const AZURE = {
  MODERACAO_PROVEDOR: "azure",
  AZURE_CONTENT_SAFETY_KEY: "chave-azure-mock",
  AZURE_CONTENT_SAFETY_ENDPOINT: "https://frila.cognitiveservices.azure.com",
};
const azureResponde = (severidade: number) => () =>
  json({ categoriesAnalysis: [{ category: "Sexual", severity: severidade }, { category: "Violence", severity: 0 }] });
const avisosDeParada = (m: Mundo) =>
  m.alertas.filter((a) => a.evento === "moderacao_parada_automatica" || a.evento === "moderacao_configuracao_invalida");

function semearVarias(mundo: Mundo, n: number): string[] {
  for (const id of ids(n)) semear(mundo, id, IMAGEM_BOA);
  return ids(n);
}

function provedorComStatus(mundo: Mundo, status: number): ProvedorModeracao {
  return {
    nome: "azure",
    externo: true,
    analisar: () => {
      mundo.chamadasProvedor += 1;
      return Promise.reject(new ErroProvedor("resposta_nao_ok", status));
    },
  };
}

Deno.test("parada: chamada direta com o segredo não lê a fila, não toca em foto e não avisa", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.controle.parada = true;
  // Configuração inválida junto: parada, nem isso gera aviso repetido.
  const { resp, corpo } = await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "azure" } }));
  assertEquals(resp.status, 200);
  assertEquals(corpo.parada, true);
  assertEquals(mundo.lerLoteArgs.length, 0);
  assertEquals(mundo.chamadasStorage.length, 0);
  assertEquals(mundo.alertas.length, 0);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
});

Deno.test("parada: chave ilegível responde 500 e não lê a fila", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { lerParada: () => true };
  const { resp } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(resp.status, 500);
  assertEquals(mundo.lerLoteArgs.length, 0);
  assertEquals(mundo.chamadasProvedor, 0);
});

Deno.test("parada: no banco, só `parada = false` conta como ligada", async () => {
  const com = (linhas: Array<Record<string, unknown>>) => lerParadaDoBanco(() => Promise.resolve(linhas));
  assertEquals(await com([{ parada: false }]), false);
  for (const linhas of [[], [{ parada: true }], [{ parada: null }], [{}]]) assertEquals(await com(linhas), true);
  const msg = { midia_id: MIDIA_1, msg_id: 7, reanalise: true };
  await assertRejects(() => registrarFalhaNoBanco(() => Promise.resolve([]), msg, "imagem"));
  let valores: unknown[] = [];
  const sql = (_: TemplateStringsArray, ...v: unknown[]) => {
    valores = v;
    return Promise.resolve([{ parada: false, avisar: true, encerrada: true }]);
  };
  assertEquals(await registrarFalhaNoBanco(sql, msg, "imagem"), { parada: false, avisar: true, encerrada: true });
  assertEquals(valores, [MIDIA_1, 7, true, "imagem"]);
});

Deno.test("parada automática: configuração inválida para na hora e avisa uma vez", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "azure" } });
  assertEquals((await rodar(deps)).resp.status, 500);
  assertEquals(mundo.controle.motivo, "configuracao_invalida");
  assertEquals((await rodar(deps)).corpo.parada, true);
  await rodar(deps);
  assertEquals(avisosDeParada(mundo).length, 1);
  assertEquals(mundo.lerLoteArgs.length, 0);
});

Deno.test("parada automática: configuração inválida em duas execuções simultâneas avisa uma vez", async () => {
  const mundo = novoMundo();
  const deps = criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "azure" } });
  await Promise.all([rodar(deps), rodar(deps)]);
  assertEquals(avisosDeParada(mundo).length, 1);
});

Deno.test("parada automática: configuração inválida que não pôde ser gravada ainda avisa", async () => {
  const mundo = novoMundo();
  mundo.falhaBanco = { parar: () => true };
  const { resp } = await rodar(criarDeps(mundo, { env: { MODERACAO_PROVEDOR: "azure" } }));
  assertEquals(resp.status, 500);
  assertEquals(avisosDeParada(mundo).length, 1);
});

Deno.test("parada automática: a terceira falha seguida para o lote e poupa a reserva das outras fotos", async () => {
  const mundo = novoMundo();
  const fotos = semearVarias(mundo, 6);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, "falha") }));
  assertEquals(mundo.chamadasProvedor, 3);
  assertEquals(mundo.reservas.length, 3);
  assertEquals(corpo.parada, true);
  assertEquals(corpo.nao_processadas, 3);
  assertEquals((corpo.pendentes as unknown[]).length, 3);
  assertEquals(mundo.controle.motivo, "falhas_do_provedor");
  assertEquals(avisosDeParada(mundo).length, 1);
  assertEquals(mundo.removidosDaFila.length, 0);
  for (const id of fotos) assertEquals(mundo.midias.get(id)?.estado, "em_analise");
});

Deno.test("parada automática: as falhas somam entre execuções, e um veredito zera, mesmo recusando a foto", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 6);
  const roteiro = ["falha", "falha", "recusa", "falha", "falha", "falha"];
  const provedor: ProvedorModeracao = {
    nome: "azure",
    externo: true,
    analisar: () => {
      const passo = roteiro[mundo.chamadasProvedor++];
      return passo === "falha" ? Promise.reject(new ErroProvedor("rede", 0)) : Promise.resolve({ aprovada: false });
    },
  };
  // Uma foto por execução: a que falhou sai da frente, como na visibilidade da fila.
  const todas = [...mundo.fila];
  const paradas: boolean[] = [];
  for (const msg of todas) {
    mundo.fila = [msg];
    await rodar(criarDeps(mundo, { provedor }));
    paradas.push(mundo.controle.parada);
  }
  assertEquals(paradas, [false, false, false, false, false, true]);
});

Deno.test("parada automática: duas execuções simultâneas falhando geram um aviso só", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 6);
  const [a, b] = [mundo.fila.slice(0, 3), mundo.fila.slice(3)];
  const deps = (fila: MensagemModeracao[]) => {
    const d = criarDeps(mundo, { provedor: provedorMock(mundo, "falha") });
    d.sqlClient!.lerLote = () => Promise.resolve(fila);
    return d;
  };
  await Promise.all([rodar(deps(a)), rodar(deps(b))]);
  assertEquals(mundo.controle.parada, true);
  assertEquals(avisosDeParada(mundo).length, 1);
  assert(mundo.chamadasProvedor <= 4, `no máximo a chamada que já estava em voo passa: ${mundo.chamadasProvedor}`);
});

Deno.test("parada automática: 401, 403 e 404 do provedor são configuração inválida e param na primeira", async () => {
  for (const status of [401, 403, 404]) {
    const mundo = novoMundo();
    semearVarias(mundo, 3);
    await rodar(criarDeps(mundo, { provedor: provedorComStatus(mundo, status) }));
    assertEquals(mundo.chamadasProvedor, 1, String(status));
    assertEquals(mundo.controle.motivo, "configuracao_invalida", String(status));
    assertEquals(avisosDeParada(mundo).length, 1, String(status));
  }
  for (const status of [429, 500, 503]) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    await rodar(criarDeps(mundo, { provedor: provedorComStatus(mundo, status) }));
    assertEquals(mundo.controle.parada, false, String(status));
    assertEquals(mundo.controle.falhas, 1, String(status));
  }
});

Deno.test("parada automática: falha que não pôde ser contada para o lote, com alerta", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 3);
  mundo.falhaBanco = { registrarFalha: () => true };
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, "falha") }));
  assertEquals(mundo.chamadasProvedor, 1);
  assertEquals(corpo.nao_processadas, 2);
  assert(mundo.alertas.some((a) => a.evento === "moderacao_falha_nao_registrada"));
});

Deno.test("parada: sucesso que não pôde ser contado não perde o veredito da foto", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { registrarSucesso: () => true };
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
});

Deno.test("parada: falha de Storage não conta como falha do provedor", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 4);
  mundo.falhaStorage = () => 500;
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.controle, { parada: false, motivo: "", falhas: 0, testeOk: false });
});

Deno.test("parada no meio do lote: a foto seguinte nem é baixada, e o veredito já obtido vale", async () => {
  for (const chaveIlegivel of [false, true]) {
    const mundo = novoMundo();
    const [primeira, segunda, terceira] = semearVarias(mundo, 3);
    const provedor = provedorMock(mundo, () => {
      if (chaveIlegivel) mundo.falhaBanco = { lerParada: () => true };
      else pararFake(mundo, "manual");
      return true;
    });
    const { corpo } = await rodar(criarDeps(mundo, { provedor }));
    assertEquals(mundo.midias.get(primeira)?.estado, "aprovada");
    assertEquals(mundo.midias.get(segunda)?.estado, "em_analise");
    assertFalse(mundo.chamadasStorage.some((c) => c.includes(segunda) || c.includes(terceira)));
    assertEquals(mundo.reservas.length, 1);
    assertEquals(corpo.nao_processadas, 2);
  }
});

Deno.test("parada entre a leitura da chave e a reserva: não chama o provedor nem gasta reserva", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 2);
  mundo.falhaStorage = (metodo) => {
    if (metodo === "POST") pararFake(mundo, "manual");
    return undefined;
  };
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.reservasPedidas.length, 1);
  assertEquals(mundo.reservas.length, 0);
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(corpo.nao_processadas, 2);
  assertEquals((corpo.pendentes as unknown[]).length, 0);
  assertEquals(mundo.removidosDaFila.length, 0);
});

Deno.test("teste do provedor: roda com a moderação parada, sem tocar em fila, foto ou reserva de foto", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.controle.parada = true;
  let enviada = "";
  mundo.apiExterna = (_url, init) => {
    enviada = (JSON.parse(String(init?.body)) as { image: { content: string } }).image.content;
    return azureResponde(0)();
  };
  const { resp, corpo } = await rodar(criarDeps(mundo, { env: AZURE }), { acao: "testar" });
  assertEquals(resp.status, 200);
  assertEquals(corpo, { ok: true, teste: "sucesso", provedor: "azure" });
  assertEquals(mundo.controle.testeProvedor, "azure");
  assertEquals(enviada, btoa(String.fromCharCode(...imagemDeTeste())));
  assertEquals(mundo.controle.testeOk, true);
  assertEquals(mundo.controle.parada, true, "o teste não religa");
  assertEquals([mundo.lerLoteArgs.length, mundo.chamadasStorage.length, mundo.reservas.length], [0, 0, 0]);
  assertEquals(mundo.reservasDeTeste, 1, "o teste conta no teto do mês");
});

Deno.test("teste do provedor: falha, reprovação ou resposta estranha apagam o teste anterior", async () => {
  const casos: Array<[string, () => Response | Promise<Response>]> = [
    ["500", () => json({}, 500)],
    ["401", () => json({}, 401)],
    ["rede", () => Promise.reject(new TypeError("rede caiu"))],
    ["reprovou o degradê", azureResponde(6)],
    ["sem análise", () => json({})],
  ];
  for (const [nome, api] of casos) {
    const mundo = novoMundo();
    mundo.controle = { ...mundo.controle, parada: true, testeOk: true };
    mundo.apiExterna = api;
    const { resp, corpo } = await rodar(criarDeps(mundo, { env: AZURE }), { acao: "testar" });
    assertEquals(resp.status, 502, nome);
    assertEquals(corpo.code, "teste_falhou", nome);
    assertEquals(mundo.controle.testeOk, false, nome);
  }
});

Deno.test("teste do provedor: teto esgotado e configuração inválida não chamam ninguém", async () => {
  const casos: Array<[Record<string, string>, number, string]> = [
    [{ ...AZURE, MODERACAO_TETO_MENSAL: "0" }, 409, "teto_mensal"],
    [{ MODERACAO_PROVEDOR: "azure" }, 500, "erro_configuracao"],
  ];
  for (const [env, status, code] of casos) {
    const mundo = novoMundo();
    const { resp, corpo } = await rodar(criarDeps(mundo, { env }), { acao: "testar" });
    assertEquals([resp.status, corpo.code], [status, code]);
    assertEquals(mundo.chamadasProvedor, 0, code);
    assertEquals(mundo.controle.testeOk, false, code);
  }
});

Deno.test("teste do provedor: local libera a retomada na pilha local e no DEV permitido, nunca no Prod", async () => {
  const PERMITE = { MODERACAO_PROVEDOR: "local", MODERACAO_PERMITE_LOCAL: "1" };
  const casos: Array<[string, string, Record<string, string>, boolean]> = [
    ["pilha local", MOCK_URL, {}, true],
    ["DEV com permissão", URL_HOSPEDADA, PERMITE, true],
    ["DEV sem permissão", URL_HOSPEDADA, { MODERACAO_PROVEDOR: "local" }, false],
    ["Prod com permissão", `https://${HOST_PROD}`, PERMITE, false],
    ["Prod sem provedor", `https://${HOST_PROD}`, {}, false],
  ];
  for (const [nome, supabaseUrl, env, libera] of casos) {
    const mundo = novoMundo();
    mundo.controle.parada = true;
    // Teto zero: o provedor local não sai pela rede e não depende da cota.
    const deps = criarDeps(mundo, { env: { ...env, MODERACAO_TETO_MENSAL: "0" }, supabaseUrl });
    const { resp, corpo } = await rodar(deps, { acao: "testar" });
    assertEquals(resp.status, libera ? 200 : 500, nome);
    assertEquals(corpo.code, libera ? undefined : "erro_configuracao", nome);
    assertEquals(mundo.controle.testeOk, libera, nome);
    assertEquals(mundo.controle.testeProvedor, libera ? "local" : undefined, nome);
    assertEquals([mundo.chamadasProvedor, mundo.reservasDeTeste], [0, 0], nome);
  }
});

Deno.test("teste do provedor: sucesso que não foi gravado não é anunciado como sucesso; sem segredo, 401", async () => {
  const mundo = novoMundo();
  mundo.apiExterna = azureResponde(0);
  mundo.falhaBanco = { registrarTeste: () => true };
  assertEquals((await rodar(criarDeps(mundo, { env: AZURE }), { acao: "testar" })).resp.status, 500);

  const semSegredo = await handler(
    new Request("http://localhost/moderar-midia", { method: "POST", body: '{"acao":"testar"}' }),
    criarDeps(mundo, { env: AZURE }),
  );
  assertEquals(semSegredo.status, 401);
  assertEquals(mundo.chamadasProvedor, 1);
});

Deno.test("corpo que não é objeto cai no lote padrão", async () => {
  const mundo = novoMundo();
  const { resp } = await rodar(criarDeps(mundo), null);
  assertEquals(resp.status, 200);
  assertEquals(mundo.lerLoteArgs, [[20, 120]]);
});

// ---------------------------------------------------------------------------------------
// Tentativas por foto (decisão do JP, 21/12/2026)
// ---------------------------------------------------------------------------------------

/** Roda uma vez e devolve a espera marcada para a mensagem; depois a deixa visível de novo, como o tempo faria. */
async function rodarEEsperar(mundo: Mundo, msg: MensagemModeracao, provedor: ProvedorModeracao) {
  const { corpo } = await rodar(criarDeps(mundo, { provedor }));
  const espera = mundo.esperas.get(msg.msg_id);
  mundo.esperas.clear();
  return { corpo, espera };
}

Deno.test("tentativas: falha espera 2 e 10 min, e no terceiro envio a foto vira nao_publicada e sai da fila", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const provedor = provedorMock(mundo, "falha");
  for (const espera of [120, 600]) {
    const r = await rodarEEsperar(mundo, msg, provedor);
    assertEquals(r.espera, espera);
    assertFalhouFechado(mundo, r.corpo, msg, "provedor_indisponivel");
  }
  const { corpo } = await rodarEEsperar(mundo, msg, provedor);
  assertEquals([corpo.nao_publicadas, corpo.aprovadas, (corpo.pendentes as unknown[]).length], [1, 0, 0]);
  const m = mundo.midias.get(MIDIA_1)!;
  assertEquals([m.estado, m.motivo_recusa], ["nao_publicada", "nao_analisada"]);
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
  assertEquals(mundo.alertas.filter((a) => a.evento === "moderacao_esgotada_nao_publicada").length, 1);

  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.chamadasProvedor, 3, "nunca um quarto envio");
  assertEquals(mundo.controle.parada, false, "uma foto ruim sozinha não para a moderação");
});

Deno.test("tentativas: o provedor volta no terceiro envio e a foto é aprovada", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const provedor = provedorMock(mundo, () => {
    if (mundo.chamadasProvedor < 3) throw new ErroProvedor("resposta_nao_ok", 503);
    return true;
  });
  for (let i = 0; i < 3; i++) await rodarEEsperar(mundo, msg, provedor);
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(mundo.controle.falhas, 0);
});

Deno.test("tentativas: recusa do arquivo (400, 413, 415, 422) gasta o envio da foto e não conta para a parada", async () => {
  for (const status of [400, 413, 415, 422]) {
    const mundo = novoMundo();
    semearVarias(mundo, 4);
    await rodar(criarDeps(mundo, { provedor: provedorComStatus(mundo, status) }));
    assertEquals(mundo.chamadasProvedor, 4, String(status));
    assertEquals([mundo.controle.parada, mundo.controle.falhas], [false, 0], String(status));
    assertEquals(mundo.reservas.every((r) => r.desfecho === "falha"), true, String(status));
  }
});

Deno.test("tentativas: teto mensal não gasta envio nem encerra a foto", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  for (let i = 0; i < 5; i++) {
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "0" } }));
    assertFalhouFechado(mundo, corpo, msg, "teto_mensal");
  }
  assertEquals(mundo.reservas.length, 0);
});

Deno.test("tentativas: moderação parada não encerra foto, nem a que gastou o último envio na falha que parou", async () => {
  const mundo = novoMundo();
  const [primeira] = semearVarias(mundo, 1);
  const msg = mundo.fila[0];
  mundo.reservas.push(...[1, 2].map(() => ({ midia_id: primeira, provedor: "mock", mes: "2026-11", desfecho: "falha" as const })));
  mundo.controle.falhas = 2;
  mundo.fotosComFalha = [MIDIA_1, MIDIA_2];
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, "falha") }));
  assertEquals(corpo.parada, true);
  assertFalhouFechado(mundo, corpo, msg, "provedor_indisponivel");

  // Depois de religar, a foto que já teve os três envios é encerrada sem um quarto.
  mundo.controle = { ...mundo.controle, parada: false, falhas: 0 };
  assertEquals((await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }))).corpo.nao_publicadas, 1);
  assertEquals(mundo.chamadasProvedor, 1);
});

Deno.test("tentativas: credencial recusada para na hora e não gasta o envio das outras fotos", async () => {
  const mundo = novoMundo();
  semearVarias(mundo, 3);
  await rodar(criarDeps(mundo, { provedor: provedorComStatus(mundo, 401) }));
  assertEquals(mundo.reservas.length, 1);
  assertEquals(mundo.esperas.size, 0);
});

Deno.test("tentativas: foto com envio em andamento em outra execução não é enviada em dobro nem encerrada", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.reservas.push({ midia_id: MIDIA_1, provedor: "mock", mes: "2026-11", aberta: true });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertFalhouFechado(mundo, corpo, msg, "envio_em_andamento");
  assertEquals(mundo.chamadasProvedor, 0);
});

Deno.test("tentativas: foto presa antes desta versão fica como estava, sem envio novo e sem mudar de estado", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.reservas.push({ midia_id: MIDIA_1, provedor: "mock", mes: "2026-10", antiga: true });
  for (let i = 0; i < 4; i++) {
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertFalhouFechado(mundo, corpo, msg, "limite_por_foto");
  }
  assertEquals(mundo.chamadasProvedor, 0);
});

Deno.test("nova análise: um envio extra depois dos três que falharam, e nunca um quinto", async () => {
  for (const falha of [false, true]) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
    for (let i = 0; i < 3; i++) await rodarEEsperar(mundo, msg, provedorMock(mundo, "falha"));
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "nao_publicada");

    const pedir = () => semear(mundo, MIDIA_1, IMAGEM_BOA, { reanalise: true });
    pedir();
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, falha ? "falha" : () => false) }));
    assertEquals(mundo.chamadasProvedor, 4);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, falha ? "em_analise" : "recusada");
    assertEquals(corpo.nao_publicadas, 0);
    assertEquals(mundo.esperas.size, 0, "o envio extra não ganha nova tentativa");

    pedir();
    await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals(mundo.chamadasProvedor, 4);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  }
});

Deno.test("nova análise: foto anterior a esta versão ganha o envio extra e, se ele falha, espera uma pessoa", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA, { reanalise: true });
  mundo.reservas.push({ midia_id: MIDIA_1, provedor: "mock", mes: "2026-10", antiga: true });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, "falha") }));
  assertEquals(mundo.chamadasProvedor, 1);
  // Sai da fila sem ser encerrada, e o registro não diz que ela virou nao_publicada.
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
  assertEquals([corpo.nao_publicadas, mundo.removidosDaFila.length], [0, 1]);
  assertEquals(mundo.alertas.filter((a) => String(a.evento).startsWith("moderacao_esgotada")).map((a) => a.evento), [
    "moderacao_esgotada_espera_pessoa",
  ]);
});

// ---------------------------------------------------------------------------------------
// Baixar e gravar só com o serviço respondendo (pedido do Cauê, 21/12/2026)
// ---------------------------------------------------------------------------------------

/** Foto sem metadados: a limpeza não tem o que gravar. */
const IMAGEM_LIMPA = fazerJpeg(400, 300);
const ORIGINAL_1 = `perfil/${MIDIA_1}.jpg`;
const MINIATURA_1 = `perfil/${MIDIA_1}_thumb.jpg`;
const gravacoes = (m: Mundo) => m.chamadasStorage.filter((c) => c.startsWith("POST"));

/** Mundo em que o provedor não respondeu há pouco: a primeira foto exige teste. */
function mundoSemServicoRecente(sonda?: () => boolean | Promise<boolean>): Mundo {
  const mundo = novoMundo();
  mundo.servico.ok = false;
  mundo.sonda = sonda;
  return mundo;
}
const foraDoAr = (status = 503) => (): boolean => {
  throw new ErroProvedor("resposta_nao_ok", status);
};

Deno.test("serviço: teste falho não baixa, não grava e não gasta envio, e todas as fotos esperam", async () => {
  const mundo = mundoSemServicoRecente(foraDoAr());
  const fotos = semearVarias(mundo, 3);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals([corpo.em_espera, corpo.parada, corpo.nao_processadas], [true, false, 3]);
  assertEquals([mundo.sondas, mundo.chamadasProvedor, mundo.reservas.length], [1, 0, 0]);
  assertEquals(mundo.chamadasStorage, []);
  assertEquals([mundo.servico.esperaMin, mundo.controle.falhas], [2, 0]);
  for (const id of fotos) assertEquals(mundo.midias.get(id)?.estado, "em_analise");
});

Deno.test("serviço: 3 fotos em segundos com o provedor fora geram um teste só, em sequência ou ao mesmo tempo", async () => {
  for (const juntas of [false, true]) {
    const mundo = mundoSemServicoRecente(foraDoAr());
    semearVarias(mundo, 3);
    const execucoes = [...mundo.fila].map((msg) => () => {
      const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
      deps.sqlClient!.lerLote = () => Promise.resolve([msg]);
      return rodar(deps);
    });
    if (juntas) await Promise.all(execucoes.map((e) => e()));
    else for (const e of execucoes) await e();
    assertEquals([mundo.sondas, mundo.reservasDeTeste, mundo.servico.testesFalhos], [1, 1, 1], `juntas=${juntas}`);
    assertEquals(mundo.controle.parada, false);
    assertEquals(mundo.chamadasStorage, []);
  }
});

Deno.test("serviço: esperas de 2 e 10 min, e o terceiro teste falho para com um aviso", async () => {
  const mundo = mundoSemServicoRecente(foraDoAr(0));
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  const esperas: number[] = [];
  for (let i = 0; i < 3; i++) {
    await rodar(deps);
    esperas.push(mundo.servico.esperaMin);
    await rodar(deps); // durante a espera, nem testa
    mundo.servico.esperaMin = 0;
  }
  assertEquals(esperas.slice(0, 2), [2, 10]);
  assertEquals([mundo.sondas, mundo.controle.parada, mundo.controle.motivo], [3, true, "falhas_do_provedor"]);
  assertEquals(avisosDeParada(mundo).length, 1);
  assertEquals(mundo.chamadasStorage, []);
});

Deno.test("serviço: credencial recusada no teste para na hora; reprovar o degradê é falha", async () => {
  for (const status of [401, 403, 404]) {
    const mundo = mundoSemServicoRecente(foraDoAr(status));
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals([corpo.parada, corpo.em_espera, mundo.controle.motivo], [true, false, "configuracao_invalida"], String(status));
    assertEquals([avisosDeParada(mundo).length, mundo.chamadasStorage.length], [1, 0]);
  }
  const mundo = mundoSemServicoRecente(() => false);
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  assertEquals((await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }))).corpo.em_espera, true);
});

Deno.test("serviço: um teste bom vale para o lote, não vale para religar e não zera as fotos com falha", async () => {
  const mundo = mundoSemServicoRecente();
  semearVarias(mundo, 3);
  mundo.controle.falhas = 1;
  mundo.fotosComFalha = [MIDIA_2];
  let falhasNoTeste = -1;
  mundo.sonda = () => {
    falhasNoTeste = mundo.controle.falhas;
    return true;
  };
  const provedor = provedorMock(mundo, () => {
    if (mundo.chamadasProvedor === 1) assertEquals(mundo.controle.falhas, 1);
    return true;
  });
  const { corpo } = await rodar(criarDeps(mundo, { provedor }));
  assertEquals([corpo.aprovadas, mundo.sondas, falhasNoTeste], [3, 1, 1]);
  assertEquals([mundo.controle.testeOk, mundo.controle.testeProvedor], [false, undefined]);
});

Deno.test("serviço: queda numa foto exige teste antes de baixar a próxima; recusa do arquivo, não", async () => {
  for (const [status, sondas] of [[0, 1], [429, 1], [503, 1], [400, 0], [413, 0], [415, 0], [422, 0]]) {
    const mundo = novoMundo();
    mundo.sonda = foraDoAr();
    const [, segunda] = semearVarias(mundo, 2);
    await rodar(criarDeps(mundo, { provedor: provedorComStatus(mundo, status) }));
    assertEquals(mundo.sondas, sondas, String(status));
    assertEquals(mundo.chamadasStorage.some((c) => c.includes(segunda)), sondas === 0, String(status));
  }
});

Deno.test("serviço: teto do mês não baixa, não testa e não conta como teste falho", async () => {
  const mundo = mundoSemServicoRecente();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo), env: { MODERACAO_TETO_MENSAL: "0" } }));
  assertFalhouFechado(mundo, corpo, msg, "teto_mensal");
  assertEquals([mundo.sondas, mundo.servico.testesFalhos, mundo.chamadasStorage.length], [0, 0, 0]);
});

Deno.test("serviço: foto que não pode ser enviada não gasta teste nem download", async () => {
  const mundo = mundoSemServicoRecente();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.reservas.push({ midia_id: MIDIA_1, provedor: "mock", mes: "2026-10", antiga: true });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertFalhouFechado(mundo, corpo, msg, "limite_por_foto");
  assertEquals([mundo.sondas, mundo.chamadasStorage.length], [0, 0]);
});

Deno.test("serviço: teste que não pôde ser registrado interrompe o lote, com alerta", async () => {
  const mundo = mundoSemServicoRecente();
  semearVarias(mundo, 2);
  mundo.falhaBanco = { registrarSonda: () => true };
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals([corpo.nao_processadas, mundo.chamadasStorage.length, mundo.chamadasProvedor], [2, 0, 0]);
  assert(mundo.alertas.some((a) => a.evento === "moderacao_falha_nao_registrada"));
});

Deno.test("gravação: três falhas da foto não gravam nada, e o original fica idêntico", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  for (let i = 0; i < 3; i++) await rodarEEsperar(mundo, msg, provedorMock(mundo, "falha"));
  assertEquals(mundo.chamadasProvedor, 3);
  assertEquals(gravacoes(mundo), []);
  assertEquals(mundo.objetos.get(ORIGINAL_1), IMAGEM_LIMPA);
});

Deno.test("gravação: metadados saem uma vez, antes do envio e sem recodificar; as falhas seguintes não gravam", async () => {
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const provedor = provedorMock(mundo, () => {
    assertFalse(contem(mundo.objetos.get(ORIGINAL_1)!, "GPSLatitude"), "limpo antes de o provedor ser chamado");
    throw new ErroProvedor("rede_ou_timeout", 0);
  });
  for (let i = 0; i < 3; i++) await rodarEEsperar(mundo, msg, provedor);
  assertEquals(gravacoes(mundo), [`POST ${ORIGINAL_1}`]);
  const limpo = sanitizarJpeg(IMAGEM_BOA);
  assert(limpo.ok);
  assertEquals(mundo.objetos.get(ORIGINAL_1), limpo.sanitizado);
});

Deno.test("gravação: aprovada grava a miniatura e o original uma vez cada, nessa ordem e antes de aprovar", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.falhaStorage = () => {
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise");
    return undefined;
  };
  const provedor = provedorMock(mundo, () => {
    assertEquals(gravacoes(mundo), [], "nada é gravado antes do veredito");
    return true;
  });
  await rodar(criarDeps(mundo, { provedor }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "aprovada");
  assertEquals(gravacoes(mundo), [`POST ${MINIATURA_1}`, `POST ${ORIGINAL_1}`]);
});

Deno.test("gravação: recusada não grava nada", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, () => false) }));
  assertEquals(mundo.midias.get(MIDIA_1)?.estado, "recusada");
  assertEquals(gravacoes(mundo), []);
});

Deno.test("veredito guardado: Storage falha depois da aprovação, e a rodada seguinte aprova sem novo envio nem teste", async () => {
  for (const alvo of [MINIATURA_1, ORIGINAL_1]) {
    for (const falha of ["rede", 500] as FalhaStorage[]) {
      const mundo = novoMundo();
      const msg = semear(mundo, MIDIA_1, IMAGEM_LIMPA);
      mundo.falhaStorage = (metodo, caminho) => metodo === "POST" && caminho === alvo ? falha : undefined;
      const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
      const { corpo } = await rodar(deps);
      assertFalhouFechado(mundo, corpo, msg, falha === "rede" ? "storage_indisponivel" : "storage_upload");
      assertEquals(mundo.objetos.get(ORIGINAL_1), IMAGEM_LIMPA);
      assertEquals([mundo.controle.falhas, mundo.controle.parada], [0, false]);
      assertEquals(mundo.esperas.get(msg.msg_id), 120);
      assert(mundo.alertas.some((a) => a.evento === "moderacao_storage_indisponivel"));

      mundo.falhaStorage = undefined;
      mundo.esperas.clear();
      mundo.servico.ok = false; // nem o teste é preciso: nada será enviado
      assertEquals((await rodar(deps)).corpo.aprovadas, 1);
      assertEquals([mundo.chamadasProvedor, mundo.reservas.length, mundo.sondas], [1, 1, 0]);
      assertEquals(mundo.vereditos.size, 0);
      assert(mundo.objetos.has(MINIATURA_1));
    }
  }
});

Deno.test("veredito guardado: tudo gravado e a aprovação falhou; a rodada seguinte só aprova", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.falhaBanco = { marcarAprovada: () => true };
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  await rodar(deps);
  const antes = gravacoes(mundo).length;
  mundo.falhaBanco = {};
  assertEquals((await rodar(deps)).corpo.aprovadas, 1);
  assertEquals([mundo.chamadasProvedor, gravacoes(mundo).length], [1, antes]);
});

Deno.test("veredito guardado: recusa que não pôde ser marcada recusa na rodada seguinte, sem novo envio", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.falhaBanco = { marcarRecusada: () => true };
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo, () => false) });
  await rodar(deps);
  mundo.falhaBanco = {};
  assertEquals((await rodar(deps)).corpo.recusadas, 1);
  assertEquals(mundo.chamadasProvedor, 1);
});

Deno.test("veredito guardado: arquivo diferente do analisado descarta o veredito e refaz a análise, com teste se preciso", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.falhaStorage = (metodo) => metodo === "POST" ? 500 : undefined;
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.vereditos.get(MIDIA_1)?.aprovada, true);

  mundo.falhaStorage = undefined;
  mundo.esperas.clear();
  mundo.servico.ok = false;
  mundo.objetos.set(ORIGINAL_1, fazerJpeg(300, 300));
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo, () => false) }));
  assertEquals([corpo.recusadas, corpo.aprovadas], [1, 0]);
  assertEquals([mundo.chamadasProvedor, mundo.sondas], [2, 1]);
  assertEquals(mundo.reservas.map((x) => x.desfecho), ["descartado", "veredito"]);
});

Deno.test("veredito guardado: não aprova foto que saiu da análise, nem encerra a que só espera a gravação", async () => {
  for (const estado of ["removida", "expurgada", "recusada"]) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_LIMPA, { estado });
    mundo.vereditos.set(MIDIA_1, { aprovada: true, hashEntrada: "a".repeat(64), hashSaida: "b".repeat(64) });
    assertEquals((await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }))).corpo.ignoradas, 1);
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, estado);
    assertEquals(mundo.chamadasStorage, []);
  }
  // Outra execução leu a foto antes de o veredito ser guardado.
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.reservas.push({ midia_id: MIDIA_1, provedor: "mock", mes: "2026-11", desfecho: "veredito" });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  const obter = deps.sqlClient!.obterMidia;
  deps.sqlClient!.obterMidia = async (id) => ({ ...(await obter(id))!, veredito: null });
  mundo.vereditos.set(MIDIA_1, { aprovada: true, hashEntrada: "a".repeat(64), hashSaida: "b".repeat(64) });
  assertFalhouFechado(mundo, (await rodar(deps)).corpo, msg, "envio_em_andamento");
});

Deno.test("adiamento: Storage espera 2, 10, 30 e 60 min; foto que não cabe na memória, 6 horas", async () => {
  for (const [read_ct, espera] of [[1, 120], [2, 600], [3, 1800], [4, 3600], [9, 3600]]) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, IMAGEM_LIMPA, { read_ct });
    mundo.falhaStorage = () => 503;
    await rodar(criarDeps(mundo));
    assertEquals(mundo.esperas.get(msg.msg_id), espera, String(read_ct));
  }
  const mundo = novoMundo();
  const msg = semear(mundo, MIDIA_1, injetarDepoisDoSoi(comDimensoes(fazerJpeg(300, 300), 4000, 3000), EXIF_COM_GPS));
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.esperas.get(msg.msg_id), 21600);
  assertFalse(contem(mundo.objetos.get(ORIGINAL_1)!, "GPSLatitude"), "sai sem metadados mesmo sem caber na memória");

  // Espera que não pôde ser gravada não derruba o lote.
  const outro = novoMundo();
  semearVarias(outro, 2);
  outro.falhaStorage = () => 503;
  outro.falhaBanco = { adiar: () => true };
  assertEquals(((await rodar(criarDeps(outro))).corpo.pendentes as unknown[]).length, 2);
});

Deno.test("liberarViaFuncao: passa a foto, o pedido de nova análise e o teto, e falha fechado sem linha", async () => {
  let valores: unknown[] = [];
  const sql = (_: TemplateStringsArray, ...v: unknown[]) => {
    valores = v;
    return Promise.resolve([{ resultado: "testar", consumo_mes: 8, avisar_cota: true }]);
  };
  const msg = { midia_id: MIDIA_1, reanalise: true };
  assertEquals(await liberarViaFuncao(sql, msg, "azure", "2026-12", 10), { resultado: "testar", consumoMes: 8, avisarCota: true });
  assertEquals(valores, [MIDIA_1, true, "azure", "2026-12", 10, PERCENTUAL_AVISO_COTA]);
  await assertRejects(() => liberarViaFuncao(() => Promise.resolve([]), msg, "azure", "2026-12", 10));
});

Deno.test("serviço: durante a espera, a chamada direta não testa nem baixa, e a resposta não diz que parou", async () => {
  const mundo = mundoSemServicoRecente();
  mundo.servico.esperaMin = 2;
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals([corpo.em_espera, corpo.parada, corpo.nao_processadas], [true, false, 1]);
  assertEquals([mundo.sondas, mundo.chamadasStorage.length], [0, 0]);
});

Deno.test("parada automática: falha que chega com a moderação já parada não avisa de novo", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const provedor = provedorMock(mundo, () => {
    pararFake(mundo, "falhas_do_provedor"); // outra execução parou enquanto esta esperava a resposta
    throw new ErroProvedor("rede_ou_timeout", 0);
  });
  assertEquals((await rodar(criarDeps(mundo, { provedor }))).corpo.parada, true);
  assertEquals(avisosDeParada(mundo).length, 0);
});

Deno.test("veredito guardado: foto já gravada e removida antes de aprovar tem os dois arquivos limpos", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.falhaBanco = { marcarAprovada: () => true };
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  await rodar(deps);
  // A remoção chega entre o download e a aprovação da rodada seguinte.
  mundo.falhaBanco = {};
  mundo.falhaStorage = () => {
    mundo.midias.get(MIDIA_1)!.estado = "removida";
    return undefined;
  };
  assertEquals((await rodar(deps)).corpo.ignoradas, 1);
  assertEquals([mundo.objetos.has(ORIGINAL_1), mundo.objetos.has(MINIATURA_1)], [false, false]);
});

// ── A foto que passou para uma pessoa ────────────────────────────────────────

/** A foto nova em análise e a anterior no ar. */
function comAnterior(mundo: Mundo) {
  semear(mundo, MIDIA_2, fazerJpeg(400, 300), { estado: "aprovada" });
  mundo.fila = [];
  return semear(mundo, MIDIA_1, IMAGEM_BOA);
}
const escritasNoStorage = (mundo: Mundo) => mundo.chamadasStorage.filter((c) => !c.startsWith("GET "));

Deno.test("handler: a foto que é da pessoa sai da fila automática sem provedor e sem gravar", async () => {
  const mundo = novoMundo();
  const msg = comAnterior(mundo);
  mundo.midias.get(MIDIA_1)!.daPessoa = true;
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(corpo.ignoradas, 1);
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(escritasNoStorage(mundo), []);
  assertEquals(mundo.removidosDaFila, [msg.msg_id]);
});

Deno.test("handler: assumida durante o preparo, nada vai ao provedor", async () => {
  const mundo = novoMundo();
  comAnterior(mundo);
  mundo.falhaStorage = (metodo) => {
    if (metodo === "GET") mundo.midias.get(MIDIA_1)!.daPessoa = true;
    return undefined;
  };
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.chamadasProvedor, 0);
  assertEquals(escritasNoStorage(mundo), []);
});

Deno.test("handler: assumida com a chamada em voo, o resultado é descartado e a anterior fica no ar", async () => {
  for (const aprovada of [true, false]) {
    const mundo = novoMundo();
    const msg = comAnterior(mundo);
    let ate: string[] = [];
    const provedor = provedorMock(mundo, () => {
      mundo.midias.get(MIDIA_1)!.daPessoa = true;
      ate = escritasNoStorage(mundo);
      return aprovada;
    });
    await rodar(criarDeps(mundo, { provedor }));
    assertEquals(mundo.midias.get(MIDIA_1)?.estado, "em_analise", String(aprovada));
    assertEquals(mundo.midias.get(MIDIA_2)?.estado, "aprovada", String(aprovada));
    assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`) && !mundo.objetos.has(`perfil/${MIDIA_1}_thumb.jpg`), String(aprovada));
    assertEquals(escritasNoStorage(mundo), ate, "nada é gravado depois");
    assertEquals(mundo.removidosDaFila, [msg.msg_id], "não repete");
  }
});

Deno.test("handler: a gravação com a foto travada desiste em 4 segundos e volta pela fila", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, fazerJpeg(400, 300));
  mundo.filaPessoa.push({ msg_id: 9101, midia_id: MIDIA_1, acao: "publicar" });
  mundo.fila = [];
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  const falso = deps.fetchFn!;
  deps.fetchFn = ((entrada: string | URL | Request, init?: RequestInit) =>
    init?.method === "POST" && String(entrada).includes("/storage/")
      ? new Promise<Response>((_ok, falha) => init.signal!.addEventListener("abort", () => falha(init.signal!.reason)))
      : falso(entrada, init)) as typeof fetch;
  const inicio = performance.now();
  const { corpo } = await rodar(deps);
  const levou = performance.now() - inicio;
  assert(levou >= TIMEOUT_GRAVACAO_TRAVADA_MS - 100 && levou < TIMEOUT_GRAVACAO_TRAVADA_MS + 2_000, `levou ${levou} ms`);
  assertEquals((corpo.da_pessoa as { pendentes: number }).pendentes, 1);
  assertEquals(mundo.removidosDaPessoa, []);
});

Deno.test("handler: trocada entre ler e gravar, nada é gravado", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.fila = [];
  mundo.filaPessoa.push({ msg_id: 9102, midia_id: MIDIA_1, acao: "preparar" });
  mundo.falhaStorage = (metodo) => {
    if (metodo === "GET") mundo.midias.get(MIDIA_1)!.estado = "removida";
    return undefined;
  };
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(escritasNoStorage(mundo), []);
  assertEquals(mundo.removidosDaPessoa, [], "a próxima leitura apaga o que sobrou e tira da fila");
});

Deno.test("handler: a mensagem só sai depois de apagado o que sobrou da foto que saiu", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA, { estado: "expurgada" });
  mundo.fila = [];
  mundo.filaPessoa.push({ msg_id: 9103, midia_id: MIDIA_1, acao: "publicar" });
  mundo.falhaStorage = (metodo) => metodo === "DELETE" ? 500 : undefined;
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.removidosDaPessoa, [], "sem apagar, a mensagem fica");
  mundo.falhaStorage = undefined;
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.objetos.size, 0);
  assertEquals(mundo.removidosDaPessoa, [9103]);
});

Deno.test("handler: o que um caso guarda não é apagado ao sair da fila", async () => {
  for (const guarda of [{ estado: "removida", guardada: true }, { estado: "expurgada", presaACaso: true }]) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    Object.assign(mundo.midias.get(MIDIA_1)!, guarda);
    mundo.filaPessoa.push({ msg_id: 9104, midia_id: MIDIA_1, acao: "preparar" });
    await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals(escritasNoStorage(mundo), [], guarda.estado);
    assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`), guarda.estado);
    assertEquals(mundo.removidosDaPessoa, [9104], guarda.estado);
  }
});

Deno.test("handler: excluída a conta, nada se grava e a mensagem espera o apagamento sem falhar", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  semear(mundo, MIDIA_2, IMAGEM_BOA);
  mundo.fila = [];
  Object.assign(mundo.midias.get(MIDIA_1)!, { semConta: true });
  Object.assign(mundo.midias.get(MIDIA_2)!, { semConta: true, presaACaso: true });
  mundo.filaPessoa.push({ msg_id: 9105, midia_id: MIDIA_1, acao: "publicar" }, { msg_id: 9106, midia_id: MIDIA_2, acao: "preparar" });
  const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals((corpo.da_pessoa as { pendentes: number }).pendentes, 0);
  assertEquals(escritasNoStorage(mundo), []);
  assertEquals(mundo.removidosDaPessoa, [9106], "a de caso sai da fila; a outra espera");
});

Deno.test("handler: o arquivo que não serve encerra a foto e tira a mensagem", async () => {
  const casos = [
    { bytes: new TextEncoder().encode("não é imagem"), codigo: "formato_invalido", acao: "preparar" as const },
    { bytes: fazerJpeg(16, 16), codigo: "dimensoes_invalidas", acao: "publicar" as const },
  ];
  for (const { bytes, codigo, acao } of casos) {
    const mundo = novoMundo();
    semear(mundo, MIDIA_1, bytes);
    mundo.fila = [];
    mundo.filaPessoa.push({ msg_id: 9107, midia_id: MIDIA_1, acao });
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals(corpo.da_pessoa, { preparadas: 0, publicadas: 0, recusadas: 1, pendentes: 0 }, codigo);
    assertEquals(mundo.midias.get(MIDIA_1)?.motivo_codigo, codigo);
    assertEquals(mundo.removidosDaPessoa, [9107], codigo);
    assertEquals(escritasNoStorage(mundo), [], codigo);
  }
});

Deno.test("handler: na reentrega, a fila automática apaga o que sobrou da foto que saiu, e guarda o de caso", async () => {
  for (const [guarda, sobra] of [[{}, 0], [{ presaACaso: true }, 1]] as const) {
    const mundo = novoMundo();
    const msg = semear(mundo, MIDIA_1, IMAGEM_BOA, { estado: "removida", read_ct: 2 });
    Object.assign(mundo.midias.get(MIDIA_1)!, guarda);
    await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals(mundo.objetos.size, sobra);
    assertEquals(mundo.removidosDaFila, [msg.msg_id]);
  }
});

Deno.test("handler: se a foto mudou na hora de recusar o arquivo, a mensagem fica para a próxima leitura", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, new TextEncoder().encode("não é imagem"));
  mundo.fila = [];
  mundo.filaPessoa.push({ msg_id: 9108, midia_id: MIDIA_1, acao: "preparar" });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  deps.sqlClient!.recusarFotoDaPessoa = () => Promise.resolve("mudou");
  await rodar(deps);
  assertEquals(mundo.removidosDaPessoa, []);
});

// ---------------------------------------------------------------------------------------
// Reenvio de foto retirada
// ---------------------------------------------------------------------------------------

const sha = async (b: Uint8Array) =>
  Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", b.slice().buffer)), (x) => x.toString(16).padStart(2, "0")).join("");

/** Imagem com desenho: blocos de claro e escuro que a marca distingue. */
function desenhada(largura: number, altura: number, semente: number, qualidade = 85): Uint8Array {
  const dados = new Uint8Array(largura * altura * 4);
  for (let y = 0; y < altura; y++) {
    for (let x = 0; x < largura; x++) {
      const bloco = Math.floor((x * 9) / largura) * 37 + Math.floor((y * 8) / altura) * 101 + semente * 53;
      const tom = (bloco * bloco * 7919 + semente * 13) % 256;
      dados.set([tom, tom, tom, 255], (y * largura + x) * 4);
    }
  }
  return new Uint8Array(jpeg.encode({ data: dados, width: largura, height: altura }, qualidade).data);
}
/** Valor de teste. O do servidor é outro e fica fora do repositório. */
const LIMITE_DE_TESTE = 11;
const distancia = (a: string, b: string) => [...(BigInt("0x" + a) ^ BigInt("0x" + b)).toString(2)].filter((c) => c === "1").length;

Deno.test("reenvio, marca: a cópia da mesma foto é reconhecida, outra foto não, e a que não distingue nada não tem marca", () => {
  const original = marcaDaFoto(desenhada(450, 400, 1))!;
  assert(distancia(original, marcaDaFoto(desenhada(450, 400, 1, 40))!) <= LIMITE_DE_TESTE);
  assert(distancia(original, marcaDaFoto(desenhada(225, 200, 1, 70))!) <= LIMITE_DE_TESTE);
  assert(distancia(original, marcaDaFoto(desenhada(450, 400, 2))!) > LIMITE_DE_TESTE);
  const lisa = new Uint8Array(300 * 300 * 4).fill(128);
  assertEquals(marcaDaFoto(new Uint8Array(jpeg.encode({ data: lisa, width: 300, height: 300 }, 85).data)), null);
});

Deno.test("reenvio desligado: nada se lê, se calcula nem se confere, e a foto é publicada pelo caminho de sempre", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  mundo.filaCodigo.push({ msg_id: 7001, read_ct: 1, midia_id: MIDIA_2 });
  mundo.filaPessoa.push({ msg_id: 7002, midia_id: MIDIA_1, acao: "preparar" });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  const lerFotos = deps.sqlClient!.lerFotosDaPessoa;
  const pedidas: number[] = [];
  deps.sqlClient!.lerFotosDaPessoa = (quantidade, visibilidade) => {
    pedidas.push(quantidade);
    return lerFotos(quantidade, visibilidade);
  };
  const { corpo } = await rodar(deps);
  assertEquals([corpo.aprovadas, mundo.ordemDoReenvio, mundo.codigosRemovidos, mundo.conferencias.length, mundo.codigos.length], [1, [], [], 0, 0]);
  // Uma leitura só, a da fila da pessoa, que já traz a chave.
  assertEquals(pedidas.length, 1);
});

Deno.test("reenvio: o teste do provedor pedido por gente não faz chamada a mais ao banco", async () => {
  const mundo = novoMundo();
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  let lidas = 0;
  deps.sqlClient!.lerFotosDaPessoa = () => {
    lidas += 1;
    return Promise.resolve({ reenvio: false, mensagens: [] });
  };
  await rodar(deps, { acao: "testar" });
  assertEquals([lidas, mundo.ordemDoReenvio, mundo.lerLoteArgs.length], [0, [], 0]);
});

Deno.test("reenvio: o preparo de foto que não é de uma pessoa e não serve sai da fila, sem recusar por esse caminho", async () => {
  const mundo = novoMundo();
  mundo.reenvio = true;
  semear(mundo, MIDIA_1, new Uint8Array([1, 2, 3]));
  mundo.fila = [];
  mundo.filaPessoa.push({ msg_id: 7008, midia_id: MIDIA_1, acao: "preparar" });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  deps.sqlClient!.recusarFotoDaPessoa = () => Promise.resolve("mudou");
  await rodar(deps);
  assertEquals([mundo.removidosDaPessoa, mundo.midias.get(MIDIA_1)!.estado], [[7008], "em_analise"]);
});

Deno.test("reenvio: a barrada e a que espera não vão ao provedor; a que segue é publicada pela função do banco", async () => {
  for (const [conferencia, esperado] of [["barrada", [1, 0, 0]], ["espera", [0, 0, 0]], ["segue", [0, 1, 1]]] as const) {
    const mundo = novoMundo();
    mundo.reenvio = true;
    mundo.conferir = () => conferencia;
    mundo.falhaBanco = { marcarAprovada: () => true };
    semear(mundo, MIDIA_1, IMAGEM_BOA);
    const { corpo } = await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals([corpo.recusadas, corpo.aprovadas, mundo.chamadasProvedor], [...esperado], conferencia);
    assertEquals(mundo.ordemDoReenvio, conferencia === "segue" ? ["lerCodigos", "conferir", "concluir"] : ["lerCodigos", "conferir"]);
    assertEquals([mundo.conferencias[0].msg_id !== null, mundo.conferencias[0].exatos.length >= 2], [true, true]);
    // O arquivo da barrada fica: o pedido de revisão precisa dele.
    assert(mundo.objetos.has(`perfil/${MIDIA_1}.jpg`), conferencia);
  }
});

Deno.test("reenvio: a conclusão que manda esperar não publica, e a rodada seguinte não paga o provedor de novo", async () => {
  const mundo = novoMundo();
  mundo.reenvio = true;
  mundo.concluir = () => "espera";
  const msg = semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  await rodar(deps);
  assertEquals([mundo.midias.get(MIDIA_1)!.estado, mundo.chamadasProvedor], ["em_analise", 1]);
  mundo.esperas.delete(msg.msg_id);
  mundo.concluir = () => "publicada";
  await rodar(deps);
  assertEquals([mundo.midias.get(MIDIA_1)!.estado, mundo.chamadasProvedor], ["aprovada", 1]);
});

Deno.test("reenvio: o código é tirado antes das outras filas, também com a moderação parada", async () => {
  const mundo = novoMundo();
  mundo.reenvio = true;
  mundo.controle.parada = true;
  semear(mundo, MIDIA_1, IMAGEM_LIMPA, { estado: "ocultada" });
  mundo.filaCodigo.push({ msg_id: 7003, read_ct: 1, midia_id: MIDIA_1 });
  semear(mundo, MIDIA_2, IMAGEM_BOA);
  mundo.filaPessoa.push({ msg_id: 7004, midia_id: MIDIA_2, acao: "preparar" });
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
  assertEquals(mundo.ordemDoReenvio, ["lerCodigos", "guardar", "conferir"]);
  assertEquals([mundo.codigos[0].exato, mundo.codigosRemovidos, mundo.removidosDaPessoa], [await sha(IMAGEM_LIMPA), [7003], [7004]]);
  assertEquals([mundo.conferencias[0].msg_id, mundo.chamadasProvedor], [null, 0]);
});

Deno.test("só o código: com a moderação parada ou ligada, nenhuma outra fila é lida e nenhum provedor é chamado", async () => {
  for (const parada of [true, false]) {
    const mundo = novoMundo();
    mundo.reenvio = true;
    mundo.controle.parada = parada;
    semear(mundo, MIDIA_1, IMAGEM_LIMPA, { estado: "ocultada" });
    mundo.fila = [];
    semear(mundo, MIDIA_2, IMAGEM_BOA);
    mundo.filaCodigo.push({ msg_id: 7010, read_ct: 1, midia_id: MIDIA_1 });
    mundo.filaPessoa.push({ msg_id: 7011, midia_id: MIDIA_2, acao: "preparar" });
    const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
    let filaDaPessoa = 0;
    deps.sqlClient!.lerFotosDaPessoa = () => {
      filaDaPessoa += 1;
      return Promise.resolve({ reenvio: true, mensagens: [] });
    };
    const { resp, corpo } = await rodar(deps, { acao: "codigo" });
    assertEquals([resp.status, corpo], [200, { ok: true, so_codigo: true, ligada: true }]);
    assertEquals([mundo.ordemDoReenvio, mundo.codigosRemovidos, mundo.codigos[0].exato], [["lerCodigos", "guardar"], [7010], await sha(IMAGEM_LIMPA)]);
    assertEquals([filaDaPessoa, mundo.lerLoteArgs.length, mundo.chamadasProvedor, mundo.midias.get(MIDIA_2)!.estado], [0, 0, 0, "em_analise"], `parada ${parada}`);
  }
});

Deno.test("só o código: com a chave desligada responde sem ler a fila, e sem ler a chave não toca em nada", async () => {
  const mundo = novoMundo();
  mundo.filaCodigo.push({ msg_id: 7012, read_ct: 1, midia_id: MIDIA_1 });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  const { corpo } = await rodar(deps, { acao: "codigo" });
  assertEquals([corpo.ligada, mundo.ordemDoReenvio, mundo.codigosRemovidos], [false, [], []]);
  deps.sqlClient!.chaveDoCodigo = () => Promise.reject(new Error("banco fora"));
  const { resp } = await rodar(deps, { acao: "codigo" });
  assertEquals([resp.status, mundo.ordemDoReenvio, mundo.chamadasStorage.length], [500, [], 0]);
});

Deno.test("só o código: o arquivo que não abre fica na fila para a próxima rodada", async () => {
  const mundo = novoMundo();
  mundo.reenvio = true;
  semear(mundo, MIDIA_1, IMAGEM_LIMPA, { estado: "ocultada" });
  mundo.objetos.clear();
  mundo.filaCodigo.push({ msg_id: 7013, read_ct: 1, midia_id: MIDIA_1 });
  await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }), { acao: "codigo" });
  assertEquals([mundo.codigos.length, mundo.codigosRemovidos], [0, []]);
});

Deno.test("reenvio: arquivo que sumiu insiste na foto escondida e depois desiste, para não segurar as outras", async () => {
  for (const [lidas, estado, guardados] of [[1, "ocultada", 0], [5, "ocultada", 1], [1, "removida", 1]] as const) {
    const mundo = novoMundo();
    mundo.reenvio = true;
    semear(mundo, MIDIA_1, IMAGEM_LIMPA, { estado });
    mundo.objetos.clear();
    mundo.fila = [];
    mundo.filaCodigo.push({ msg_id: 7005, read_ct: lidas, midia_id: MIDIA_1 });
    await rodar(criarDeps(mundo, { provedor: provedorMock(mundo) }));
    assertEquals([mundo.codigos.length, mundo.codigosRemovidos.length], [guardados, guardados], `${lidas} ${estado}`);
    if (guardados) assertEquals([mundo.codigos[0].exato, mundo.codigos[0].marca], [null, null]);
  }
});

Deno.test("reenvio na fila da pessoa: espera fica na fila, e a barrada ao publicar perde a miniatura", async () => {
  const mundo = novoMundo();
  mundo.reenvio = true;
  mundo.conferir = () => "espera";
  semear(mundo, MIDIA_1, IMAGEM_LIMPA);
  mundo.fila = [];
  mundo.filaPessoa.push({ msg_id: 7006, midia_id: MIDIA_1, acao: "preparar" });
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  await rodar(deps);
  assertEquals(mundo.removidosDaPessoa, []);

  mundo.filaPessoa = [{ msg_id: 7007, midia_id: MIDIA_1, acao: "publicar" }];
  mundo.publicar = () => "espera";
  await rodar(deps);
  assertEquals(mundo.removidosDaPessoa, []);
  mundo.publicar = () => {
    mundo.midias.get(MIDIA_1)!.estado = "recusada";
    return "barrada";
  };
  await rodar(deps);
  assertEquals([mundo.removidosDaPessoa, mundo.objetos.has(`perfil/${MIDIA_1}.jpg`)], [[7007], true]);
});

Deno.test("reenvio: sem ler a chave, nenhuma fila é tocada", async () => {
  const mundo = novoMundo();
  semear(mundo, MIDIA_1, IMAGEM_BOA);
  const deps = criarDeps(mundo, { provedor: provedorMock(mundo) });
  deps.sqlClient!.lerFotosDaPessoa = () => Promise.reject(new Error("banco fora"));
  const { resp } = await rodar(deps);
  assertEquals([resp.status, mundo.lerLoteArgs.length, mundo.chamadasStorage.length], [500, 0, 0]);
});
