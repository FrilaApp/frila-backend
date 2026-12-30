// Edge Function moderar-midia (cartão B4c · RN37 · RN15 · CD-M01/M04).
//
// Consome `pgmq.moderacao_midia`, que `confirmar_upload_midia` alimenta quando a foto de
// perfil vai para `em_analise`. A função decide se a foto pode ser publicada e, no caminho,
// tira dela tudo o que não deveria sair do aparelho do titular.
//
// O ciclo, por mensagem `{ midia_id, reanalise? }`:
// 1. Lê a linha de `privado.midia`. Se não está mais `em_analise` (removida, já analisada),
//    a mensagem sai da fila sem efeito: é o que torna a função idempotente.
// 2. Com provedor externo, confere se a foto pode ser enviada e se ele respondeu bem há menos de 15
//    minutos. Se não respondeu, testa com imagem sintética ANTES de baixar. Teste falho não toca em foto.
// 3. Baixa o objeto do bucket privado `midia-perfil`. Valida os magic bytes JPEG (FF D8 FF) e lê largura
//    e altura nos marcadores SOF0/SOF2. Fora do permitido, a mídia é `recusada` e sai da fila.
// 4. Tira os segmentos de metadados (APP1: EXIF, GPS, XMP; APP13: IPTC; COM) e os bytes soltos depois do
//    EOI, sem recodificar. Só se algo mudou, grava o resultado em `storage_path` (RN15): uma vez por foto.
// 5. Recodifica o original e gera a miniatura, em memória, e chama o provedor. Se ele FALHA, a foto volta
//    à fila com espera crescente e nada é regravado; esgotados os envios
//    (`privado.foto_tem_envio_disponivel`), vira `nao_publicada` com motivo `nao_analisada`. Com nova análise
//    pedida, ela não é encerrada: sai da fila e espera uma pessoa.
// 6. Com o veredito guardado no banco, grava a miniatura (`perfil/<midia_id>_thumb.jpg`), depois o original,
//    e só então marca `aprovada`. Se o Storage falhar aqui, a próxima rodada refaz só a gravação.
//
// Com nova análise pedida o arquivo enviado não é regravado, porque pode estar guardado por um caso: a saída é só a
// miniatura, criada se ainda não existir (`x-upsert: false`, que o Storage garante sem janela entre olhar e gravar).
// Antes de qualquer gravação, a foto é relida: se já não está em análise, ou passou a esperar uma nova, nada é gravado.
// Publicação: a migração 20261225170000 vai antes desta função.
//
// FILA DA PESSOA (`pgmq.foto_pessoa`, 20261225180000): a foto que alguém da equipe vai decidir, ou já aprovou. Sai antes da chave de
// parada e sem provedor. `preparar` só tira os metadados; `publicar` cria a miniatura e o banco publica numa transação.
//
// REENVIO, só com a chave ligada, lida na primeira consulta de fila. A fila `codigo_de_foto` pede o código de uma foto escondida e é
// lida antes das outras. A foto que chega é conferida no banco antes do provedor e antes de uma pessoa: ele manda esperar, barra ou
// deixa seguir. A publicação passa por uma função do banco, que relê tudo numa transação.
//
// SÓ O CÓDIGO (`{"acao":"codigo"}`, 20261225388500): um agendamento próprio pede só a fila `codigo_de_foto`. Aqui nenhuma outra fila é
// lida e nenhum provedor é chamado, com a moderação parada ou ligada.
//
// FALHA FECHADA. Qualquer dúvida mantém `em_analise`: nada é publicado e a mensagem NÃO sai
// da fila, voltando quando a visibilidade expira. Vale para erro de rede, de Storage, de
// banco, timeout, provedor fora do ar e teto mensal estourado. Só é "recusada" o que é
// determinístico (formato, dimensão, veredito do provedor): reler não mudaria o resultado.
//
// PARADA (decisão do JP, 21/12/2026). A chave `privado.moderacao_controle` é lida antes da fila, a
// cada foto e, no banco, na mesma transação da reserva. Configuração inválida para na hora; 3 falhas
// seguidas do provedor também. Religar é só por gente, depois de `{"acao":"testar"}`, que analisa uma
// imagem sintética sem tocar em fila, foto ou reserva de foto.
//
// Nada de dado pessoal em log (RN15): o que sai daqui é id da mídia, contagem e status HTTP.

import postgres from "npm:postgres@3.4.4";
import { sanitizarJpeg } from "../_shared/jpeg.ts";
export { type ResultadoJpeg, sanitizarJpeg, temMagicBytesJpeg } from "../_shared/jpeg.ts";
import jpeg from "npm:jpeg-js@0.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";

const BUCKET = "midia-perfil";
const LOTE_PADRAO = 20;
const LOTE_MAXIMO = 100;
const VISIBILIDADE_SEGUNDOS = 120;
/** Leituras repetidas da mesma mensagem viram sinal: algo não sai do estado `em_analise`. */
const LEITURAS_PARA_ALERTA = 5;
const TIMEOUT_REDE_MS = 15_000;
/** A gravação acontece com a linha da foto travada, e a exclusão da conta espera por ela. Estourou, solta e volta pela fila. */
export const TIMEOUT_GRAVACAO_TRAVADA_MS = 4_000;
const TAMANHO_MAXIMO_BYTES = 5_242_880;

const LADO_MINIMO_PX = 200;
const LADO_MAXIMO_PX = 5000;
const PROPORCAO_MINIMA = 0.5;
const PROPORCAO_MAXIMA = 2.0;
const LADO_MINIATURA_PX = 256;
const QUALIDADE_MINIATURA = 80;
/**
 * Teto de memória do decodificador. A Edge Function tem 256 MB, e o jpeg-js decodifica a imagem
 * inteira (medido: ~180 MB de pico para 3 MP, ~570 MB para 12 MP). Estourar o teto LANÇA erro,
 * o que é recuperável; estourar a memória do worker o mata sem aviso e a mensagem fica presa.
 */
const MEMORIA_MAXIMA_DECODIFICACAO_MB = 96;

/** Teto mensal padrão: a cota gratuita do Azure Content Safety. Zero chamadas pagas. */
const TETO_MENSAL_PADRAO = 5000;
/** Percentual do teto mensal que dispara o aviso de cota (uma vez por mês). */
export const PERCENTUAL_AVISO_COTA = 80;
/** Severidade do Azure (0, 2, 4, 6) a partir da qual a foto é reprovada. */
const AZURE_SEVERIDADE_REPROVACAO = 4;
/** Limite de imagem do Azure Content Safety; acima disso vai a miniatura. */
const AZURE_LIMITE_IMAGEM_BYTES = 4 * 1024 * 1024;
/**
 * O provedor recusou a credencial ou o endereço. É configuração inválida, e não queda: repetir só
 * gastaria a reserva de outras fotos, então a moderação para já na primeira.
 */
const STATUS_DE_CONFIGURACAO = new Set([401, 403, 404]);
/** O provedor recusou o arquivo: gasta o envio da foto, mas não é sinal de provedor fora do ar. */
const STATUS_DA_IMAGEM = new Set([400, 413, 415, 422]);

export type MotivoCodigo = "formato_invalido" | "dimensoes_invalidas" | "conteudo_improprio";
export type MotivoRecusaPublico = "foto_inadequada" | "texto_ou_dado_pessoal" | "nao_e_pessoa_ou_servico" | "nao_analisada";

/** Motivo genérico público aderente ao enum MotivoRecusaMidia do contrato 0.2.57. */
export const MOTIVOS_RECUSA: Record<MotivoCodigo, MotivoRecusaPublico> = {
  formato_invalido: "foto_inadequada",
  dimensoes_invalidas: "foto_inadequada",
  conteudo_improprio: "foto_inadequada",
};

// ---------------------------------------------------------------------------------------
// JPEG: validação, dimensões e remoção de metadados
// ---------------------------------------------------------------------------------------

/**
 * A foto é um JPEG válido, mas grande demais para este decodificador caber na memória da
 * função. Não é defeito da foto: a mídia fica `em_analise`, com alerta, até haver outro meio
 * de gerar a miniatura.
 */
export class ErroMiniaturaExcedeMemoria extends Error {
  constructor() {
    super("miniatura_excede_memoria");
    this.name = "ErroMiniaturaExcedeMemoria";
  }
}

export function dimensoesValidas(largura: number, altura: number): boolean {
  if (largura < LADO_MINIMO_PX || largura > LADO_MAXIMO_PX) return false;
  if (altura < LADO_MINIMO_PX || altura > LADO_MAXIMO_PX) return false;
  const proporcao = largura / altura;
  return proporcao >= PROPORCAO_MINIMA && proporcao <= PROPORCAO_MAXIMA;
}

/**
 * Miniatura JPEG com o lado maior em 256 px (média por blocos). Decodifica a imagem inteira,
 * então a memória é proporcional aos megapixels: por isso o teto de 5000 px por lado antes.
 */
/** O codificador põe um cabeçalho que o sanitizador tira: gravado já na forma limpa, o arquivo não é regravado na releitura. */
function formaLimpa(codificada: Uint8Array): Uint8Array {
  const r = sanitizarJpeg(codificada);
  return r.ok ? r.sanitizado : codificada;
}

export function gerarMiniaturaJpeg(entrada: Uint8Array): Uint8Array {
  let img: { width: number; height: number; data: Uint8Array };
  try {
    img = jpeg.decode(entrada, {
      useTArray: true,
      formatAsRGBA: true,
      maxMemoryUsageInMB: MEMORIA_MAXIMA_DECODIFICACAO_MB,
    });
  } catch (err) {
    if (err instanceof Error && err.message.includes("maxMemoryUsageInMB")) {
      throw new ErroMiniaturaExcedeMemoria();
    }
    throw err;
  }
  const escala = Math.min(1, LADO_MINIATURA_PX / Math.max(img.width, img.height));
  const largura = Math.max(1, Math.round(img.width * escala));
  const altura = Math.max(1, Math.round(img.height * escala));
  const saida = new Uint8Array(largura * altura * 4);
  const origem = img.data as Uint8Array;

  for (let y = 0; y < altura; y++) {
    const y0 = Math.floor((y * img.height) / altura);
    const y1 = Math.max(y0 + 1, Math.floor(((y + 1) * img.height) / altura));
    for (let x = 0; x < largura; x++) {
      const x0 = Math.floor((x * img.width) / largura);
      const x1 = Math.max(x0 + 1, Math.floor(((x + 1) * img.width) / largura));
      let r = 0, g = 0, bl = 0, c = 0;
      for (let yy = y0; yy < y1; yy++) {
        for (let xx = x0; xx < x1; xx++) {
          const p = (yy * img.width + xx) * 4;
          r += origem[p];
          g += origem[p + 1];
          bl += origem[p + 2];
          c++;
        }
      }
      const q = (y * largura + x) * 4;
      saida[q] = Math.round(r / c);
      saida[q + 1] = Math.round(g / c);
      saida[q + 2] = Math.round(bl / c);
      saida[q + 3] = 255;
    }
  }
  const codificada = jpeg.encode({ data: saida, width: largura, height: altura }, QUALIDADE_MINIATURA);
  return formaLimpa(new Uint8Array(codificada.data));
}

export const QUALIDADE_ORIGINAL_RECODIFICADO = 90;

/**
 * Decodifica o JPEG e o recodifica puramente a partir de seus pixels RGB/RGBA,
 * eliminando qualquer segmento APP/EXIF/metadado residual antes do envio externo
 * ou gravação no Storage (achado 2 do Lince Codex).
 */
export function recodificarOriginalJpeg(entrada: Uint8Array): {
  largura: number;
  altura: number;
  recodificado: Uint8Array;
  miniatura: Uint8Array;
} {
  let img: { width: number; height: number; data: Uint8Array };
  try {
    img = jpeg.decode(entrada, {
      useTArray: true,
      formatAsRGBA: true,
      maxMemoryUsageInMB: MEMORIA_MAXIMA_DECODIFICACAO_MB,
    });
  } catch (err) {
    if (err instanceof Error && err.message.includes("maxMemoryUsageInMB")) {
      throw new ErroMiniaturaExcedeMemoria();
    }
    throw err;
  }

  const codificada = jpeg.encode(
    { data: img.data, width: img.width, height: img.height },
    QUALIDADE_ORIGINAL_RECODIFICADO,
  );
  const recodificado = formaLimpa(new Uint8Array(codificada.data));

  const escala = Math.min(1, LADO_MINIATURA_PX / Math.max(img.width, img.height));
  const larguraThumb = Math.max(1, Math.round(img.width * escala));
  const alturaThumb = Math.max(1, Math.round(img.height * escala));
  const saidaThumb = new Uint8Array(larguraThumb * alturaThumb * 4);
  const origem = img.data as Uint8Array;

  for (let y = 0; y < alturaThumb; y++) {
    const y0 = Math.floor((y * img.height) / alturaThumb);
    const y1 = Math.max(y0 + 1, Math.floor(((y + 1) * img.height) / alturaThumb));
    for (let x = 0; x < larguraThumb; x++) {
      const x0 = Math.floor((x * img.width) / larguraThumb);
      const x1 = Math.max(x0 + 1, Math.floor(((x + 1) * img.width) / larguraThumb));
      let r = 0, g = 0, bl = 0, c = 0;
      for (let yy = y0; yy < y1; yy++) {
        for (let xx = x0; xx < x1; xx++) {
          const p = (yy * img.width + xx) * 4;
          r += origem[p];
          g += origem[p + 1];
          bl += origem[p + 2];
          c++;
        }
      }
      const q = (y * larguraThumb + x) * 4;
      saidaThumb[q] = Math.round(r / c);
      saidaThumb[q + 1] = Math.round(g / c);
      saidaThumb[q + 2] = Math.round(bl / c);
      saidaThumb[q + 3] = 255;
    }
  }
  const codificadaThumb = jpeg.encode(
    { data: saidaThumb, width: larguraThumb, height: alturaThumb },
    QUALIDADE_MINIATURA,
  );
  const miniatura = formaLimpa(new Uint8Array(codificadaThumb.data));

  return {
    largura: img.width,
    altura: img.height,
    recodificado,
    miniatura,
  };
}

const DIFERENCA_MINIMA_DE_LUZ = 3;
const VIZINHOS_DIFERENTES_MINIMO = 12;

/** A marca da foto, em hexadecimal, para o banco comparar. Não dá para refazer a foto a partir dela. Nula quando não distinguiria nada. */
export function marcaDaFoto(miniatura: Uint8Array): string | null {
  const img = jpeg.decode(miniatura, { useTArray: true, formatAsRGBA: true });
  const luz: number[] = [];
  for (let l = 0; l < 8; l++) {
    const y0 = Math.floor((l * img.height) / 8), y1 = Math.max(y0 + 1, Math.floor(((l + 1) * img.height) / 8));
    for (let c = 0; c < 9; c++) {
      const x0 = Math.floor((c * img.width) / 9), x1 = Math.max(x0 + 1, Math.floor(((c + 1) * img.width) / 9));
      let soma = 0;
      for (let y = y0; y < y1; y++) {
        for (let x = x0; x < x1; x++) {
          const p = (y * img.width + x) * 4;
          soma += 0.299 * img.data[p] + 0.587 * img.data[p + 1] + 0.114 * img.data[p + 2];
        }
      }
      luz.push(soma / ((y1 - y0) * (x1 - x0)));
    }
  }
  let bits = "", diferentes = 0;
  for (let l = 0; l < 8; l++) {
    for (let c = 0; c < 8; c++) {
      const queda = luz[l * 9 + c] - luz[l * 9 + c + 1];
      if (Math.abs(queda) >= DIFERENCA_MINIMA_DE_LUZ) diferentes++;
      bits += queda >= DIFERENCA_MINIMA_DE_LUZ ? "1" : "0";
    }
  }
  return diferentes < VIZINHOS_DIFERENTES_MINIMO ? null : BigInt(`0b${bits}`).toString(16).padStart(16, "0");
}

// ---------------------------------------------------------------------------------------
// Adaptador de análise de imagem
// ---------------------------------------------------------------------------------------

/** Falha do provedor ou da rede: não é veredito. A mídia fica `em_analise`. */
export class ErroProvedor extends Error {
  constructor(message: string, public status = 0) {
    super(message);
    this.name = "ErroProvedor";
  }
}

export interface EntradaAnalise {
  original: Uint8Array;
  miniatura: Uint8Array;
}

export interface ProvedorModeracao {
  nome: string;
  /** Provedor que sai da função pela rede: só ele consome teto e cota por foto. */
  externo: boolean;
  analisar(entrada: EntradaAnalise): Promise<{ aprovada: boolean }>;
}

export interface FonteEnv {
  [nome: string]: string | undefined;
}

function paraBase64(bytes: Uint8Array): string {
  let s = "";
  const passo = 0x8000;
  for (let i = 0; i < bytes.length; i += passo) {
    s += String.fromCharCode(...bytes.subarray(i, i + passo));
  }
  return btoa(s);
}

async function enviarJson(
  fetchFn: typeof fetch,
  url: string,
  cabecalhos: Record<string, string>,
  corpo: unknown,
): Promise<unknown> {
  let resp: Response;
  try {
    resp = await fetchFn(url, {
      method: "POST",
      headers: { "Content-Type": "application/json", ...cabecalhos },
      body: JSON.stringify(corpo),
      signal: AbortSignal.timeout(TIMEOUT_REDE_MS),
    });
  } catch (_err) {
    throw new ErroProvedor("rede_ou_timeout", 0);
  }
  if (!resp.ok) {
    await resp.body?.cancel().catch(() => {});
    throw new ErroProvedor("resposta_nao_ok", resp.status);
  }
  try {
    return await resp.json();
  } catch (_err) {
    throw new ErroProvedor("resposta_ilegivel", resp.status);
  }
}

/** Padrão seguro: não sai da função, não depende de rede e dá sempre a mesma resposta. */
export function provedorLocal(): ProvedorModeracao {
  return {
    nome: "local",
    externo: false,
    analisar: () => Promise.resolve({ aprovada: true }),
  };
}

/** OpenAI omni-moderation (gratuita). */
export function provedorOpenAI(chave: string, fetchFn: typeof fetch): ProvedorModeracao {
  return {
    nome: "openai",
    externo: true,
    async analisar({ original }) {
      const dados = await enviarJson(
        fetchFn,
        "https://api.openai.com/v1/moderations",
        { Authorization: `Bearer ${chave}` },
        {
          model: "omni-moderation-latest",
          input: [{
            type: "image_url",
            image_url: { url: `data:image/jpeg;base64,${paraBase64(original)}` },
          }],
        },
      ) as { results?: Array<{ flagged?: unknown }> };
      const resultado = dados?.results?.[0];
      if (!resultado || typeof resultado.flagged !== "boolean") {
        throw new ErroProvedor("resposta_inesperada", 200);
      }
      return { aprovada: !resultado.flagged };
    },
  };
}

/** Azure Content Safety (5.000 chamadas por mês gratuitas). */
export function provedorAzure(chave: string, endpoint: string, fetchFn: typeof fetch): ProvedorModeracao {
  const base = endpoint.replace(/\/+$/, "");
  return {
    nome: "azure",
    externo: true,
    async analisar({ original, miniatura }) {
      const imagem = original.length > AZURE_LIMITE_IMAGEM_BYTES ? miniatura : original;
      const dados = await enviarJson(
        fetchFn,
        `${base}/contentsafety/image:analyze?api-version=2023-10-01`,
        { "Ocp-Apim-Subscription-Key": chave },
        {
          image: { content: paraBase64(imagem) },
          categories: ["Sexual", "Violence"],
          outputType: "FourSeverityLevels",
        },
      ) as { categoriesAnalysis?: Array<{ severity?: unknown }> };
      const analises = dados?.categoriesAnalysis;
      if (!Array.isArray(analises)) {
        throw new ErroProvedor("resposta_inesperada", 200);
      }
      const esperadas = new Set(["Sexual", "Violence"]);
      const vistas = new Set<string>();
      const severidadesValidas = new Set([0, 2, 4, 6]);
      let reprovada = false;

      for (const a of analises) {
        if (!a || typeof a !== "object") throw new ErroProvedor("resposta_inesperada", 200);
        const cat = (a as { category?: unknown }).category;
        const sev = (a as { severity?: unknown }).severity;
        if (typeof cat !== "string" || !esperadas.has(cat) || vistas.has(cat)) {
          throw new ErroProvedor("resposta_inesperada", 200);
        }
        if (typeof sev !== "number" || !Number.isInteger(sev) || !severidadesValidas.has(sev)) {
          throw new ErroProvedor("resposta_inesperada", 200);
        }
        vistas.add(cat);
        if (sev >= AZURE_SEVERIDADE_REPROVACAO) reprovada = true;
      }

      if (vistas.size !== esperadas.size) {
        throw new ErroProvedor("resposta_inesperada", 200);
      }
      return { aprovada: !reprovada };
    },
  };
}

export class ErroConfiguracao extends Error {}

export function criarProvedor(env: FonteEnv, fetchFn: typeof fetch): ProvedorModeracao {
  const nome = (env.MODERACAO_PROVEDOR ?? "").trim().toLowerCase() || "local";
  switch (nome) {
    case "local":
      return provedorLocal();
    case "openai": {
      const chave = env.OPENAI_API_KEY?.trim();
      if (!chave) throw new ErroConfiguracao("OPENAI_API_KEY ausente");
      return provedorOpenAI(chave, fetchFn);
    }
    case "azure": {
      const chave = env.AZURE_CONTENT_SAFETY_KEY?.trim();
      const endpoint = env.AZURE_CONTENT_SAFETY_ENDPOINT?.trim();
      if (!chave || !endpoint) throw new ErroConfiguracao("AZURE_CONTENT_SAFETY_KEY/ENDPOINT ausente");
      return provedorAzure(chave, endpoint, fetchFn);
    }
    default:
      // "mock" só existe por injeção nos testes; em produção também cai aqui.
      throw new ErroConfiguracao(`MODERACAO_PROVEDOR desconhecido: ${nome}`);
  }
}

/** Hosts em que a pilha local do Supabase (CLI e contêineres) serve a API. */
const HOSTS_AMBIENTE_LOCAL = new Set(["localhost", "127.0.0.1", "[::1]", "kong", "host.docker.internal"]);

/**
 * Host do projeto Supabase de produção (frila-prod). O provedor `local` nunca é aceito
 * em produção, mesmo com MODERACAO_PERMITE_LOCAL=1 (falha fechada contra aprovação cega).
 */
export const HOST_PROD = "hbjkkcenbudiezmamiak.supabase.co";

/**
 * O código não tem flag de ambiente; o que a hospedagem e a pilha local definem de forma
 * diferente é o host de SUPABASE_URL. Só host conhecido de pilha local conta como local:
 * URL ilegível ou desconhecida conta como hospedagem real (falha fechada).
 */
export function ambienteLocal(supabaseUrl: string): boolean {
  try {
    return HOSTS_AMBIENTE_LOCAL.has(new URL(supabaseUrl).hostname);
  } catch {
    return false;
  }
}

/**
 * Determina se o provedor `local` é permitido:
 * (a) na pilha local conhecida (localhost, 127.0.0.1, etc.); ou
 * (b) quando MODERACAO_PERMITE_LOCAL=1 (após trim) e o host de SUPABASE_URL não for o de produção (HOST_PROD).
 * Qualquer outro valor da variável não tem efeito.
 */
export function permiteProvedorLocal(supabaseUrl: string, env?: FonteEnv): boolean {
  if (ambienteLocal(supabaseUrl)) {
    return true;
  }
  const permite = env?.MODERACAO_PERMITE_LOCAL?.trim() === "1";
  if (!permite) {
    return false;
  }
  try {
    const host = new URL(supabaseUrl).hostname;
    return Boolean(host) && host !== HOST_PROD;
  } catch {
    return false;
  }
}

/**
 * `local` aprova toda foto sem olhar para ela. Fora da pilha local isso seria moderação de
 * mentira, então a função recusa subir com ele (ErroConfiguracao, que o handler devolve como
 * 500 antes de tocar na fila). A mensagem cita só nomes de variável, nunca valor.
 * No frila-dev, aceita `local` se MODERACAO_PERMITE_LOCAL=1; em produção (HOST_PROD),
 * recusa sempre com o mesmo erro_configuracao.
 */
export function exigirProvedorReal(provedor: ProvedorModeracao, supabaseUrl: string, env?: FonteEnv): void {
  if (provedor.nome === "local" && !permiteProvedorLocal(supabaseUrl, env)) {
    throw new ErroConfiguracao(
      "MODERACAO_PROVEDOR=local só é aceito em ambiente local: configure MODERACAO_PROVEDOR=azure " +
        "(com AZURE_CONTENT_SAFETY_KEY e AZURE_CONTENT_SAFETY_ENDPOINT) ou openai (com OPENAI_API_KEY)",
    );
  }
}

export function lerTetoMensal(env: FonteEnv): number {
  const bruto = env.MODERACAO_TETO_MENSAL?.trim();
  if (!bruto) return TETO_MENSAL_PADRAO;
  const n = Number(bruto);
  if (!Number.isInteger(n) || n < 0) throw new ErroConfiguracao("MODERACAO_TETO_MENSAL inválido");
  return n;
}

// ---------------------------------------------------------------------------------------
// Banco
// ---------------------------------------------------------------------------------------

export interface MensagemModeracao {
  msg_id: number;
  read_ct: number;
  midia_id: string;
  reanalise: boolean;
}

/** Resposta do provedor que ainda não foi aplicada à foto. Vale só para os bytes destes hashes. */
export interface VereditoGuardado {
  aprovada: boolean;
  /** SHA-256 do arquivo sem metadados. */
  hashEntrada: string;
  /** SHA-256 do arquivo recodificado. */
  hashSaida: string;
}

export interface MidiaModeracao {
  id: string;
  storage_path: string;
  estado: string;
  veredito: VereditoGuardado | null;
  /** Trocada com denúncia aberta: está `removida` para a pessoa, e os arquivos ficam até o caso fechar. */
  guardada?: boolean;
  /** Com nova análise pedida pela pessoa: o arquivo enviado não se regrava. */
  novaAnalise?: boolean;
  /** Há denúncia aberta ou caso separado sobre a foto. */
  presaACaso?: boolean;
  /** Há pedido de revisão aberto, ou aprovação ainda não publicada: só o caminho da pessoa muda o estado dela. */
  daPessoa?: boolean;
  /** A conta foi excluída, ou a casa ficou sem ninguém: a foto espera o apagamento, e nada se grava sobre ela. */
  semConta?: boolean;
}

export type ReservaChamada = "ok" | "teto_mensal" | "limite_foto" | "parada" | "em_andamento" | "esgotada";
/** Resposta de `privado.liberar_analise_da_foto`, dada antes do download. */
export type Liberacao = Exclude<ReservaChamada, "ok"> | "seguir" | "testar" | "em_espera";
export type TipoDeFalha = "provedor" | "imagem" | "configuracao";
export type ResultadoSonda = "sucesso" | "falha" | "configuracao";

/**
 * Resultado de `reservarChamada`. `consumoMes` é o total do mês DEPOIS da reserva. `avisarCota` diz se
 * ESTA reserva deve emitir o aviso de cota: o banco decide, na mesma transação e sob a mesma trava,
 * pelo consumo no limiar ou acima dele e pela marca (provedor, mês, limiar) ainda não gravada.
 */
export interface ResultadoReserva<R = ReservaChamada> {
  resultado: R;
  consumoMes: number;
  avisarCota: boolean;
}

/** Cliente SQL reduzido ao que `reservarViaFuncao` usa: a tag de template do `postgres`. */
export type SqlTag = (
  partes: TemplateStringsArray,
  ...valores: unknown[]
) => PromiseLike<Array<Record<string, unknown>>>;

/**
 * Chama `privado.reservar_envio_da_foto`: confere a chave, o teto do mês e os envios da foto, grava o
 * consumo e marca o aviso, tudo na mesma transação. Em `esgotada`, o banco já tirou a foto da fila.
 */
export async function reservarViaFuncao(
  sql: SqlTag,
  msg: Pick<MensagemModeracao, "midia_id" | "reanalise">,
  provedor: string,
  mes: string,
  tetoMensal: number,
): Promise<ResultadoReserva> {
  const linhas = await sql`
    select resultado, consumo_mes, avisar_cota
      from privado.reservar_envio_da_foto(
             ${msg.midia_id}::uuid, ${msg.reanalise}::boolean, ${provedor}::text, ${mes}::text,
             ${tetoMensal}::integer, ${PERCENTUAL_AVISO_COTA}::integer)
  `;
  const linha = linhas[0];
  if (!linha) throw new Error("reservar_envio_da_foto não devolveu linha");
  return {
    resultado: String(linha.resultado) as ReservaChamada,
    consumoMes: Number(linha.consumo_mes),
    avisarCota: linha.avisar_cota === true,
  };
}

/** Chama `privado.liberar_analise_da_foto`. Em `testar`, a chamada do teste já está contada no teto do mês. */
export async function liberarViaFuncao(
  sql: SqlTag,
  msg: Pick<MensagemModeracao, "midia_id" | "reanalise">,
  provedor: string,
  mes: string,
  tetoMensal: number,
): Promise<ResultadoReserva<Liberacao>> {
  const linhas = await sql`
    select resultado, consumo_mes, avisar_cota
      from privado.liberar_analise_da_foto(
             ${msg.midia_id}::uuid, ${msg.reanalise}::boolean, ${provedor}::text, ${mes}::text,
             ${tetoMensal}::integer, ${PERCENTUAL_AVISO_COTA}::integer)
  `;
  const linha = linhas[0];
  if (!linha) throw new Error("liberar_analise_da_foto não devolveu linha");
  return {
    resultado: String(linha.resultado) as Liberacao,
    consumoMes: Number(linha.consumo_mes),
    avisarCota: linha.avisar_cota === true,
  };
}

/** Confirma a emissão do aviso de cota mensal chamando privado.confirmar_aviso_cota_moderacao. */
export async function confirmarAvisoViaFuncao(
  sql: SqlTag,
  provedor: string,
  mes: string,
  limiarPercentual: number,
): Promise<boolean> {
  const linhas = await sql`
    select privado.confirmar_aviso_cota_moderacao(
             ${provedor}::text, ${mes}::text, ${limiarPercentual}::integer) as confirmou
  `;
  const linha = linhas[0];
  return linha?.confirmou === true;
}

/** `avisar` é true só para a execução que fez a passagem de ligada para parada: um aviso por parada. */
export interface ResultadoFalha {
  parada: boolean;
  avisar: boolean;
  /** Os envios da foto se esgotaram e ela saiu da fila: virou `nao_publicada` ou, com nova análise, espera uma pessoa. */
  encerrada: boolean;
}

/** Só `parada = false` lido do banco conta como ligada; linha ausente ou valor estranho é parada. */
export async function lerParadaDoBanco(sql: SqlTag): Promise<boolean> {
  const linhas = await sql`select parada from privado.moderacao_controle where unica`;
  return linhas[0]?.parada !== false;
}

export async function registrarFalhaNoBanco(
  sql: SqlTag,
  msg: Pick<MensagemModeracao, "midia_id" | "msg_id" | "reanalise">,
  tipo: TipoDeFalha,
): Promise<ResultadoFalha> {
  const linhas = await sql`
    select parada, avisar, encerrada
      from privado.registrar_falha_da_foto(
             ${msg.midia_id}::uuid, ${msg.msg_id}::bigint, ${msg.reanalise}::boolean, ${tipo}::text)
  `;
  const linha = linhas[0];
  if (!linha) throw new Error("registrar_falha_da_foto não devolveu linha");
  return { parada: linha.parada !== false, avisar: linha.avisar === true, encerrada: linha.encerrada === true };
}

export interface MensagemDaPessoa {
  msg_id: number;
  midia_id: string;
  acao: "preparar" | "publicar";
}

/** Antes do provedor e antes de uma pessoa: `espera` (nada vai a terceiro agora), `barrada` (já recusada no banco) ou `segue`. */
export type Conferencia = "segue" | "espera" | "barrada";
export type Publicacao = "publicada" | "caso" | "mudou" | "espera" | "barrada";
export interface PedidoDeCodigo {
  msg_id: number;
  read_ct: number;
  midia_id: string;
}

export interface SqlClient {
  /** A primeira consulta de fila da execução: traz também a chave do reenvio. */
  lerFotosDaPessoa: (quantidade: number, visibilidade: number) => Promise<{ reenvio: boolean; mensagens: MensagemDaPessoa[] }>;
  removerDaFilaDaPessoa: (msgId: number) => Promise<void>;
  /** Fila `codigo_de_foto`: fotos escondidas à espera do código. */
  lerPedidosDeCodigo: (quantidade: number, visibilidade: number) => Promise<PedidoDeCodigo[]>;
  /** Na ação `codigo`: registra que esta versão a conhece e traz a chave do reenvio. */
  chaveDoCodigo: () => Promise<boolean>;
  removerPedidoDeCodigo: (msgId: number) => Promise<void>;
  /** Sem `exato`: o arquivo não pôde ser lido, e o caso sai da espera para uma pessoa conferir. */
  guardarCodigo: (midiaId: string, exato: string | null, marca: string | null) => Promise<void>;
  conferirFoto: (midiaId: string, exatos: string[], marca: string | null, msgId: number | null) => Promise<Conferencia>;
  /** Publica a aprovada e apaga a mensagem, numa transação. `espera`: a mensagem fica, adiada. */
  concluirFoto: (msgId: number, midiaId: string) => Promise<"publicada" | "barrada" | "espera" | "mudou">;
  /** `publicada`, `caso` (há um caso aberto: a decisão se desfez) ou `mudou` (a foto já não é a que esperava). */
  publicarFotoDecidida: (midiaId: string) => Promise<Publicacao>;
  /** O arquivo da foto que espera a pessoa não serve: ela sai, sem decisão registrada. */
  recusarFotoDaPessoa: (midiaId: string, codigo: MotivoCodigo, motivo: string) => Promise<"recusada" | "caso" | "mudou">;
  /**
   * Grava com a linha da foto travada, e a foto relida sob a trava: quem a tira ou exclui a conta muda o estado dela antes de
   * apagar o arquivo, e espera a gravação. Nulo: a foto já não passa em `vale`, e nada foi gravado. Uma gravação por transação.
   */
  gravarComAFoto: <T>(midiaId: string, vale: (foto: MidiaModeracao) => boolean, gravar: (foto: MidiaModeracao) => Promise<T>) => Promise<{ valor: T } | null>;
  /** A chave da moderação. Lança quando não dá para ler. */
  lerParada: () => Promise<boolean>;
  /** Para por configuração inválida; devolve se esta execução deve avisar. */
  pararPorConfiguracao: () => Promise<boolean>;
  registrarFalha: (msg: MensagemModeracao, tipo: TipoDeFalha) => Promise<ResultadoFalha>;
  /** Guarda o veredito até a foto ser gravada. */
  registrarVeredito: (midiaId: string, veredito: VereditoGuardado) => Promise<void>;
  /** O arquivo guardado não é o que foi analisado: a foto volta a poder ser enviada, dentro do teto. */
  descartarVeredito: (midiaId: string) => Promise<void>;
  /** Antes do download: diz se a foto segue, espera, ou se esta execução deve testar o provedor. */
  liberarAnalise: (
    msg: MensagemModeracao,
    provedor: string,
    mes: string,
    tetoMensal: number,
  ) => Promise<ResultadoReserva<Liberacao>>;
  /** Resultado do teste automático. Não vale para religar. */
  registrarSonda: (resultado: ResultadoSonda) => Promise<Omit<ResultadoFalha, "encerrada">>;
  /** Devolve a foto à fila com espera, quando o problema não é do provedor. */
  adiarFoto: (msgId: number, motivo: MotivoDeAdiamento) => Promise<void>;
  /** Reserva a chamada do teste no teto do mês; false com o teto esgotado. */
  reservarTeste: (provedor: string, mes: string, tetoMensal: number) => Promise<boolean>;
  registrarTeste: (provedor: string, sucesso: boolean) => Promise<void>;
  lerLote: (quantidade: number, visibilidade: number) => Promise<MensagemModeracao[]>;
  obterMidia: (id: string) => Promise<MidiaModeracao | null>;
  /** Só muda a linha se ela ainda estiver `em_analise`; devolve se mudou. */
  marcarAprovada: (id: string) => Promise<boolean>;
  marcarRecusada: (id: string, codigo: MotivoCodigo, motivo: string) => Promise<boolean>;
  removerDaFila: (msgId: number) => Promise<void>;
  /**
   * Reserva, de forma atômica, um envio ao provedor: confere o teto do mês e os envios da foto e
   * registra o consumo. Só é usada com provedor externo.
   */
  reservarChamada: (
    msg: MensagemModeracao,
    provedor: string,
    mes: string,
    tetoMensal: number,
  ) => Promise<ResultadoReserva>;
  /** Devolve a reserva quando a chamada nem chegou a produzir veredito (falha de rede). */
  liberarChamada: (midiaId: string, provedor: string, mes: string) => Promise<void>;
  /** Confirma a emissão do aviso de cota gravando emitido_em na marca. */
  confirmarAvisoCota: (provedor: string, mes: string, limiarPercentual: number) => Promise<void>;
  encerrar?: () => Promise<void>;
}

export type MotivoDeAdiamento = "storage" | "memoria";

export interface HandlerDeps {
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  supabaseUrl?: string;
  serviceRoleKey?: string;
  agendadorSecret?: string;
  dbUrl?: string;
  env?: FonteEnv;
  /** Injeção direta de um provedor (testes). Tem precedência sobre MODERACAO_PROVEDOR. */
  provedor?: ProvedorModeracao;
  gerarMiniatura?: (jpegSanitizado: Uint8Array) => Uint8Array | Promise<Uint8Array>;
  agora?: () => Date;
  /** Destino dos alertas estruturados; o padrão é `console.error` em JSON. */
  alerta?: (evento: Record<string, unknown>) => void;
}

function obterVariavel(nome: string, injetada?: string): string {
  const valor = (injetada ?? Deno.env.get(nome))?.trim();
  if (!valor) {
    throw new Error(`${nome} é obrigatório e deve estar configurado no ambiente.`);
  }
  return valor;
}

/** A foto mudou entre a leitura e a gravação: desfaz a transação inteira. */
class FotoMudou extends Error {}

// deno-lint-ignore no-explicit-any
async function lerMidia(sql: any, id: string): Promise<MidiaModeracao | null> {
  const res = await sql`
    select m.id::text as id, m.storage_path, m.estado, m.guardada_pelo_caso, v.aprovada, v.hash_entrada, v.hash_saida,
           m.nova_analise_pedida_em is not null as nova_analise, privado.foto_presa_a_caso(m.id) as presa,
           privado.foto_e_da_pessoa(m.id) as da_pessoa, privado.foto_tem_conta(m.id) as tem_conta
      from privado.midia m
      left join privado.moderacao_veredito v on v.midia_id = m.id
     where m.id = ${id}::uuid
  `;
  if (res.length === 0) return null;
  return {
    id: String(res[0].id),
    storage_path: String(res[0].storage_path),
    estado: String(res[0].estado),
    guardada: res[0].guardada_pelo_caso === true,
    novaAnalise: res[0].nova_analise === true,
    presaACaso: res[0].presa === true,
    daPessoa: res[0].da_pessoa === true,
    semConta: res[0].tem_conta !== true,
    veredito: res[0].hash_entrada === null ? null : {
      aprovada: res[0].aprovada === true,
      hashEntrada: String(res[0].hash_entrada),
      hashSaida: String(res[0].hash_saida),
    },
  };
}

export function criarSqlClient(deps?: HandlerDeps): SqlClient {
  if (deps?.sqlClient) return deps.sqlClient;
  const dbUrl = obterVariavel("SUPABASE_DB_URL", deps?.dbUrl);
  const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
  return {
    async lerFotosDaPessoa(quantidade, visibilidade) {
      const res = await sql`
        with c as materialized (select privado.chave_do_reenvio() as reenvio)
        select c.reenvio, q.msg_id, q.message->>'midia_id' as midia_id, q.message->>'acao' as acao
          from c left join pgmq.read('foto_pessoa', ${visibilidade}::integer, ${quantidade}::integer) q on true
      `;
      return {
        reenvio: res[0]?.reenvio === true,
        mensagens: res.filter((r) => r.msg_id !== null).map((r) => ({
          msg_id: Number(r.msg_id),
          midia_id: String(r.midia_id ?? ""),
          acao: r.acao === "publicar" ? "publicar" as const : "preparar" as const,
        })),
      };
    },
    async removerDaFilaDaPessoa(msgId) {
      await sql`select pgmq.delete('foto_pessoa', ${msgId}::bigint)`;
    },
    async lerPedidosDeCodigo(quantidade, visibilidade) {
      const res = await sql`
        select msg_id, read_ct, message->>'midia_id' as midia_id
          from pgmq.read('codigo_de_foto', ${visibilidade}::integer, ${quantidade}::integer)
      `;
      return res.map((r) => ({ msg_id: Number(r.msg_id), read_ct: Number(r.read_ct ?? 0), midia_id: String(r.midia_id ?? "") }));
    },
    async chaveDoCodigo() {
      const [linha] = await sql`select privado.chave_do_codigo() as ligada`;
      return linha?.ligada === true;
    },
    async removerPedidoDeCodigo(msgId) {
      await sql`select pgmq.delete('codigo_de_foto', ${msgId}::bigint)`;
    },
    async guardarCodigo(midiaId, exato, marca) {
      await sql`select privado.guardar_codigo_da_foto(${midiaId}::uuid, ${exato}::text, ${marca}::text)`;
    },
    async conferirFoto(midiaId, exatos, marca, msgId) {
      const [linha] = await sql`select privado.conferir_foto(${midiaId}::uuid, ${exatos}::text[], ${marca}::text, ${msgId}::bigint) as r`;
      // Resposta estranha conta como espera: nada segue sem a conferência.
      return linha?.r === "segue" || linha?.r === "barrada" ? linha.r : "espera";
    },
    async concluirFoto(msgId, midiaId) {
      const [linha] = await sql`select privado.concluir_foto(${msgId}::bigint, ${midiaId}::uuid, true) as r`;
      return linha?.r === "publicada" || linha?.r === "barrada" || linha?.r === "mudou" ? linha.r : "espera";
    },
    async publicarFotoDecidida(midiaId) {
      const [linha] = await sql`select privado.publicar_foto_decidida(${midiaId}::uuid) as r`;
      const r = linha?.r;
      return r === "publicada" || r === "caso" || r === "espera" || r === "barrada" ? r : "mudou";
    },
    lerParada: () => lerParadaDoBanco(sql as unknown as SqlTag),
    async pararPorConfiguracao() {
      const [linha] = await sql`select privado.parar_moderacao('configuracao_invalida') as avisar`;
      return linha?.avisar === true;
    },
    registrarFalha: (msg, tipo) => registrarFalhaNoBanco(sql as unknown as SqlTag, msg, tipo),
    async registrarVeredito(midiaId, v) {
      await sql`
        select privado.registrar_veredito_da_foto(
                 ${midiaId}::uuid, ${v.aprovada}::boolean, ${v.hashEntrada}::text, ${v.hashSaida}::text)
      `;
    },
    async descartarVeredito(midiaId) {
      await sql`select privado.descartar_veredito_da_foto(${midiaId}::uuid)`;
    },
    liberarAnalise: (msg, provedor, mes, teto) =>
      liberarViaFuncao(sql as unknown as SqlTag, msg, provedor, mes, teto),
    async registrarSonda(resultado) {
      const [linha] = await sql`
        select parada, avisar from privado.registrar_sonda_moderacao(${resultado}::text)
      `;
      return { parada: linha?.parada !== false, avisar: linha?.avisar === true };
    },
    async adiarFoto(msgId, motivo) {
      await sql`select privado.adiar_foto(${msgId}::bigint, ${motivo}::text)`;
    },
    async reservarTeste(provedor, mes, tetoMensal) {
      const [linha] = await sql`
        select privado.reservar_teste_moderacao(${provedor}::text, ${mes}::text, ${tetoMensal}::integer) as reservou
      `;
      return linha?.reservou === true;
    },
    async registrarTeste(provedor, sucesso) {
      await sql`select privado.registrar_teste_moderacao(${provedor}::text, ${sucesso}::boolean)`;
    },
    async lerLote(quantidade, visibilidade) {
      const res = await sql`
        select msg_id,
               read_ct,
               message->>'midia_id' as midia_id,
               (message->>'reanalise') = 'true' as reanalise
          from pgmq.read('moderacao_midia', ${visibilidade}::integer, ${quantidade}::integer)
      `;
      return res.map((r) => ({
        msg_id: Number(r.msg_id),
        read_ct: Number(r.read_ct ?? 0),
        midia_id: String(r.midia_id ?? ""),
        reanalise: r.reanalise === true,
      }));
    },
    obterMidia: (id) => lerMidia(sql, id),
    async gravarComAFoto(midiaId, vale, gravar) {
      return await sql.begin(async (tx) => {
        await tx`set local lock_timeout = '3s'`;
        await tx`select 1 from privado.midia where id = ${midiaId}::uuid for share`;
        // Instrução à parte: lê o que vale depois de a trava ser concedida.
        const foto = await lerMidia(tx, midiaId);
        if (!foto || !vale(foto)) return null;
        return { valor: await gravar(foto) };
      }) as { valor: Awaited<ReturnType<typeof gravar>> } | null;
    },
    async recusarFotoDaPessoa(midiaId, codigo, motivo) {
      const [linha] = await sql`select privado.recusar_foto_da_pessoa(${midiaId}::uuid, ${codigo}::text, ${motivo}::text) as r`;
      return linha?.r === "recusada" || linha?.r === "caso" ? linha.r : "mudou";
    },
    async marcarAprovada(id) {
      const aprovar = async () => await sql.begin(async (tx) => {
        const [alvo] = await tx`
          select id, dono_tipo, dono_usuario_id, estabelecimento_id
            from privado.midia
           where id = ${id}::uuid
             and estado = 'em_analise'
           for update
        `;
        if (!alvo) return false;
        // Com a linha travada: a foto que passou para a pessoa não é aprovada aqui, e a anterior não sai.
        const [dono] = await tx`select privado.foto_e_da_pessoa(${id}::uuid) as da_pessoa`;
        if (dono?.da_pessoa === true) return false;

        const antigas = await tx`
          select id, storage_path
            from privado.midia
           where dono_tipo = ${alvo.dono_tipo}
             and coalesce(estabelecimento_id, dono_usuario_id) = coalesce(${alvo.estabelecimento_id}::uuid, ${alvo.dono_usuario_id}::uuid)
             and tipo = 'foto_perfil'
             and estado = 'aprovada'
             and id <> ${id}::uuid
           for update
        `;

        for (const antiga of antigas) {
          await tx`
            update privado.midia
               set estado = 'removida',
                   atualizado_em = privado.agora()
             where id = ${antiga.id}::uuid
          `;
          await tx`
            select pgmq.send(
              'expurgo_midia',
              jsonb_build_object(
                'verificacao_id', ${antiga.id}::text,
                'bucket', 'midia-perfil',
                'caminhos', jsonb_build_array(
                  ${antiga.storage_path}::text,
                  replace(${antiga.storage_path}::text, '.jpg', '_thumb.jpg')
                ),
                'origem', 'foto_perfil'
              )
            )
          `;
        }

        const res = await tx`
          update privado.midia
             set estado = 'aprovada',
                 motivo_codigo = null,
                 motivo_recusa = null,
                 atualizado_em = privado.agora()
           where id = ${id}::uuid
             and estado = 'em_analise'
          returning id
        `;
        // Nenhuma linha: o banco não deixou. A anterior não pode ter saído.
        if (res.length === 0) throw new FotoMudou();
        return true;
      });
      try {
        return await aprovar() as boolean;
      } catch (err) {
        if (err instanceof FotoMudou) return false;
        throw err;
      }
    },
    async marcarRecusada(id, codigo, motivo) {
      const res = await sql`
        update privado.midia
           set estado = 'recusada',
               motivo_codigo = ${codigo},
               motivo_recusa = ${motivo},
               atualizado_em = privado.agora()
         where id = ${id}::uuid
           and estado = 'em_analise'
        returning id
      `;
      return res.length > 0;
    },
    async removerDaFila(msgId) {
      await sql`select pgmq.delete('moderacao_midia', ${msgId}::bigint)`;
    },
    // O consumo vive em `privado.moderacao_chamada`, que ainda precisa de migração própria.
    // Sem a tabela estas duas consultas falham, e falhar aqui é falhar fechado.
    reservarChamada(msg, provedor, mes, tetoMensal) {
      return reservarViaFuncao(sql as unknown as SqlTag, msg, provedor, mes, tetoMensal);
    },
    async liberarChamada(midiaId, provedor, mes) {
      await sql`
        delete from privado.moderacao_chamada
         where id = (
           select max(id) from privado.moderacao_chamada
            where midia_id = ${midiaId}::uuid and provedor = ${provedor} and mes = ${mes}
         )
      `;
    },
    async confirmarAvisoCota(provedor, mes, limiarPercentual) {
      await confirmarAvisoViaFuncao(sql as unknown as SqlTag, provedor, mes, limiarPercentual);
    },
    async encerrar() {
      await sql.end({ timeout: 2 });
    },
  };
}

// ---------------------------------------------------------------------------------------
// Storage
// ---------------------------------------------------------------------------------------

/** Falha transitória: a mídia continua `em_analise` e a mensagem volta à fila. */
class FalhaTransitoria extends Error {
  constructor(public motivo: string, public status = 0, public adiar?: MotivoDeAdiamento) {
    super(motivo);
  }
}

/** Nenhuma foto deve seguir agora: moderação parada, ou provedor sem responder ao teste. O lote para aqui. */
class LoteInterrompido extends Error {
  constructor(public parada: boolean) {
    super("lote_interrompido");
  }
}

interface ContextoStorage {
  fetchFn: typeof fetch;
  supabaseUrl: string;
  serviceRoleKey: string;
}

function urlObjeto(ctx: ContextoStorage, caminho: string): string {
  return `${ctx.supabaseUrl.replace(/\/+$/, "")}/storage/v1/object/${BUCKET}/${
    caminho.split("/").map(encodeURIComponent).join("/")
  }`;
}

function cabecalhosStorage(ctx: ContextoStorage): Record<string, string> {
  return { Authorization: `Bearer ${ctx.serviceRoleKey}`, apikey: ctx.serviceRoleKey };
}

async function baixarObjeto(ctx: ContextoStorage, caminho: string): Promise<Uint8Array> {
  let resp: Response;
  try {
    resp = await ctx.fetchFn(urlObjeto(ctx, caminho), {
      method: "GET",
      headers: cabecalhosStorage(ctx),
      signal: AbortSignal.timeout(TIMEOUT_REDE_MS),
    });
  } catch (_err) {
    throw new FalhaTransitoria("storage_indisponivel", 0, "storage");
  }
  if (!resp.ok) {
    await resp.body?.cancel().catch(() => {});
    throw new FalhaTransitoria("storage_download", resp.status, "storage");
  }
  try {
    return new Uint8Array(await resp.arrayBuffer());
  } catch (_err) {
    throw new FalhaTransitoria("storage_download", 0, "storage");
  }
}

/**
 * Grava o objeto. Sem `sobrescrever`, o que já existe fica como está e a resposta é `false`: quem recusa é o Storage,
 * na própria gravação.
 */
async function gravarObjeto(
  ctx: ContextoStorage,
  caminho: string,
  bytes: Uint8Array,
  sobrescrever = true,
  prazoMs = TIMEOUT_GRAVACAO_TRAVADA_MS,
): Promise<boolean> {
  let resp: Response;
  try {
    resp = await ctx.fetchFn(urlObjeto(ctx, caminho), {
      method: "POST",
      headers: { ...cabecalhosStorage(ctx), "Content-Type": "image/jpeg", "x-upsert": String(sobrescrever) },
      body: bytes as unknown as BodyInit,
      signal: AbortSignal.timeout(prazoMs),
    });
  } catch (_err) {
    throw new FalhaTransitoria("storage_indisponivel", 0, "storage");
  }
  if (!resp.ok) {
    const corpo = await resp.text().catch(() => "");
    // A API do Storage responde 400 com `Duplicate` no corpo; aceita 409 também.
    if (!sobrescrever && (resp.status === 409 || (resp.status === 400 && corpo.includes("Duplicate")))) return false;
    throw new FalhaTransitoria("storage_upload", resp.status, "storage");
  }
  await resp.body?.cancel().catch(() => {});
  return true;
}

/** A foto que saiu não fica com arquivo; a de um caso fica, mesmo que a denúncia tenha chegado depois da saída. */
function apagaOQueFoiGravado(atual: MidiaModeracao | null): boolean {
  if (!atual) return true;
  if (atual.presaACaso) return false;
  return (atual.estado === "removida" && !atual.guardada) || atual.estado === "expurgada";
}

async function removerObjetoMelhorEsforco(ctx: ContextoStorage, caminho: string): Promise<void> {
  try {
    const resp = await ctx.fetchFn(urlObjeto(ctx, caminho), {
      method: "DELETE",
      headers: cabecalhosStorage(ctx),
      signal: AbortSignal.timeout(TIMEOUT_REDE_MS),
    });
    await resp.body?.cancel().catch(() => {});
  } catch (_err) {
    // Melhor esforço: o expurgo de 24 h varre `storage_path` e a miniatura de qualquer forma.
  }
}

/** Apaga o objeto. O que já não existe está apagado; qualquer outra falha mantém a mensagem na fila. */
async function removerObjeto(ctx: ContextoStorage, caminho: string): Promise<void> {
  let resp: Response;
  try {
    resp = await ctx.fetchFn(urlObjeto(ctx, caminho), {
      method: "DELETE",
      headers: cabecalhosStorage(ctx),
      signal: AbortSignal.timeout(TIMEOUT_REDE_MS),
    });
  } catch (_err) {
    throw new FalhaTransitoria("storage_indisponivel", 0, "storage");
  }
  const corpo = await resp.text().catch(() => "");
  // A API do Storage responde 400 com `not_found` no corpo para o que não existe; aceita 404 também.
  if (!resp.ok && resp.status !== 404 && !(resp.status === 400 && corpo.includes("not_found"))) {
    throw new FalhaTransitoria("storage_delete", resp.status, "storage");
  }
}

/** A foto saiu sem ficar guardada: o que uma gravação atrasada tenha deixado sai antes de a mensagem sair da fila. */
async function apagarOQueSobrou(ctx: ContextoStorage, midia: MidiaModeracao): Promise<void> {
  if (!apagaOQueFoiGravado(midia)) return;
  await removerObjeto(ctx, midia.storage_path);
  await removerObjeto(ctx, caminhoMiniatura(midia.id));
}

// ---------------------------------------------------------------------------------------
// A fila da pessoa
// ---------------------------------------------------------------------------------------

/** Prepara e publica o que a equipe decide. Nulo com a fila vazia; o que falha fica na fila e volta. */
async function fotosDaPessoa(
  ctx: ContextoStorage,
  sqlClient: SqlClient,
  mensagens: MensagemDaPessoa[],
  reenvio: boolean,
  alerta: (evento: Record<string, unknown>) => void,
): Promise<{ preparadas: number; publicadas: number; recusadas: number; pendentes: number } | null> {
  if (mensagens.length === 0) return null;
  const contagem = { preparadas: 0, publicadas: 0, recusadas: 0, pendentes: 0 };
  /** Vale gravar enquanto a foto espera e há quem esperar. */
  const espera = (foto: MidiaModeracao) => foto.estado === "em_analise" && !foto.semConta;
  for (const msg of mensagens) {
    try {
      const midia = await sqlClient.obterMidia(msg.midia_id);
      if (midia?.estado !== "em_analise") {
        if (midia) await apagarOQueSobrou(ctx, midia);
        await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
        continue;
      }
      if (midia.semConta) {
        // A de um caso fica guardada, e nada mais se faz com ela. A outra espera o apagamento, e a mensagem com ela.
        if (midia.presaACaso) await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
        continue;
      }
      const original = await baixarObjeto(ctx, midia.storage_path);
      const analise = sanitizarJpeg(original);
      const recusar = async (codigo: MotivoCodigo): Promise<void> => {
        const resultado = await sqlClient.recusarFotoDaPessoa(midia.id, codigo, MOTIVOS_RECUSA[codigo]);
        // A próxima leitura trata, pelo estado em que ela ficou. Com o reenvio ligado há preparo de foto da automática: a que não
        // é de uma pessoa não se recusa por aqui, e o preparo sai.
        if (resultado === "mudou" && (midia.daPessoa || !reenvio)) return;
        if (resultado === "recusada") contagem.recusadas += 1;
        await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
      };
      if (original.length > TAMANHO_MAXIMO_BYTES || !analise.ok) {
        await recusar("formato_invalido");
        continue;
      }
      if (!dimensoesValidas(analise.largura, analise.altura)) {
        await recusar("dimensoes_invalidas");
        continue;
      }
      // RN15: metadado não fica guardado enquanto a foto espera. A de um caso não se regrava.
      if (!midia.presaACaso && await sha256(analise.sanitizado) !== await sha256(original)) {
        const gravada = await sqlClient.gravarComAFoto(midia.id, espera, async (foto) => {
          if (!foto.presaACaso) await gravarObjeto(ctx, foto.storage_path, analise.sanitizado);
        });
        if (!gravada) continue; // mudou: a próxima leitura trata
      }
      if (msg.acao === "preparar" && !reenvio) {
        await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
        contagem.preparadas += 1;
        continue;
      }
      let proc: ReturnType<typeof recodificarOriginalJpeg>;
      try {
        proc = recodificarOriginalJpeg(analise.sanitizado);
      } catch (err) {
        if (err instanceof ErroMiniaturaExcedeMemoria) throw err;
        await recusar("formato_invalido");
        continue;
      }
      if (msg.acao === "preparar") {
        // A comparação vem antes de a pessoa decidir: sem ela o banco não aceita a aprovação.
        const exatos = [await sha256(analise.sanitizado), await sha256(proc.recodificado)];
        if (await sqlClient.conferirFoto(midia.id, exatos, marcaDaFoto(proc.miniatura), null) === "espera") continue;
        await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
        contagem.preparadas += 1;
        continue;
      }
      const miniatura = proc.miniatura;
      const caminhoThumb = caminhoMiniatura(midia.id);
      const criada = await sqlClient.gravarComAFoto(midia.id, espera, () => gravarObjeto(ctx, caminhoThumb, miniatura, false));
      if (!criada) continue;
      const resultado = await sqlClient.publicarFotoDecidida(midia.id);
      // Outra decisão pendente: a mensagem fica e volta sozinha.
      if (resultado === "espera") continue;
      if (resultado === "publicada") contagem.publicadas += 1;
      else if (criada.valor && apagaOQueFoiGravado(await sqlClient.obterMidia(midia.id))) await removerObjetoMelhorEsforco(ctx, caminhoThumb);
      await sqlClient.removerDaFilaDaPessoa(msg.msg_id);
    } catch (_err) {
      contagem.pendentes += 1;
      alerta({ evento: "moderacao_foto_da_pessoa_pendente", midia_id: msg.midia_id, acao: msg.acao });
    }
  }
  return contagem;
}

/** O código de cada foto escondida. Só lê o arquivo: não chama o provedor, não grava no Storage e não muda a foto. */
async function tirarCodigos(
  ctx: ContextoStorage,
  sqlClient: SqlClient,
  alerta: (evento: Record<string, unknown>) => void,
): Promise<void> {
  let pedidos: PedidoDeCodigo[];
  try {
    pedidos = await sqlClient.lerPedidosDeCodigo(LOTE_PADRAO, VISIBILIDADE_SEGUNDOS);
  } catch (_err) {
    alerta({ evento: "moderacao_fila_de_codigo_ilegivel" });
    return;
  }
  for (const pedido of pedidos) {
    try {
      const midia = await sqlClient.obterMidia(pedido.midia_id);
      if (midia) {
        let exato: string | null = null, marca: string | null = null;
        try {
          const arquivo = await baixarObjeto(ctx, midia.storage_path);
          exato = await sha256(arquivo);
          const analise = sanitizarJpeg(arquivo);
          // Arquivo que não se decodifica ainda tem o código exato.
          if (analise.ok) {
            try {
              marca = marcaDaFoto(recodificarOriginalJpeg(analise.sanitizado).miniatura);
            } catch (_err) {
              marca = null;
            }
          }
        } catch (err) {
          // O arquivo não existe mais: não há o que ler. Na foto ainda escondida, insiste antes de desistir.
          const sumiu = err instanceof FalhaTransitoria && (err.status === 404 || err.status === 400);
          if (!sumiu || (midia.estado === "ocultada" && pedido.read_ct < LEITURAS_PARA_ALERTA)) throw err;
        }
        await sqlClient.guardarCodigo(pedido.midia_id, exato, marca);
      }
      await sqlClient.removerPedidoDeCodigo(pedido.msg_id);
    } catch (_err) {
      alerta({ evento: "moderacao_codigo_pendente", midia_id: pedido.midia_id, read_ct: pedido.read_ct });
    }
  }
}

// ---------------------------------------------------------------------------------------
// Handler
// ---------------------------------------------------------------------------------------

type Desfecho = "aprovada" | "recusada" | "nao_publicada" | "ignorada" | "pendente";

interface Pendente {
  midia_id: string;
  msg_id: number;
  motivo: string;
  status: number;
  read_ct: number;
}

export function caminhoMiniatura(midiaId: string): string {
  return `perfil/${midiaId}_thumb.jpg`;
}

function mesDe(data: Date): string {
  return data.toISOString().slice(0, 7);
}

/** Imagem do teste do provedor: um degradê gerado aqui, sem relação com foto de ninguém. */
export function imagemDeTeste(): Uint8Array {
  const lado = 256;
  const data = new Uint8Array(lado * lado * 4);
  for (let i = 0; i < lado * lado; i++) data.set([i % lado, Math.floor(i / lado), 128, 255], i * 4);
  return new Uint8Array(jpeg.encode({ data, width: lado, height: lado }, QUALIDADE_MINIATURA).data);
}

/** Manda a imagem de teste. Reprovar um degradê também é falha: o provedor respondeu, mas o veredito não serve. */
async function sondar(provedor: ProvedorModeracao): Promise<{ sucesso: boolean; status: number }> {
  try {
    const imagem = imagemDeTeste();
    return { sucesso: (await provedor.analisar({ original: imagem, miniatura: imagem })).aprovada, status: 200 };
  } catch (err) {
    return { sucesso: false, status: err instanceof ErroProvedor ? err.status : 0 };
  }
}

async function sha256(bytes: Uint8Array): Promise<string> {
  const resumo = await crypto.subtle.digest("SHA-256", bytes as unknown as BufferSource);
  return Array.from(new Uint8Array(resumo), (b) => b.toString(16).padStart(2, "0")).join("");
}

/**
 * Teste pedido por gente, com a moderação parada ou não, no mesmo provedor que vai moderar e depois da
 * mesma guarda (`exigirProvedorReal`): `local` só chega aqui onde é permitido, nunca em HOST_PROD. Provedor
 * externo gasta uma chamada do teto do mês, porque a cobra igual.
 */
async function testarProvedor(
  sqlClient: SqlClient,
  provedor: ProvedorModeracao,
  mes: string,
  tetoMensal: number,
): Promise<Response> {
  const erro = (status: number, code: string, details: unknown = null) =>
    resposta(status, { code, message: code, details });
  try {
    if (provedor.externo && !await sqlClient.reservarTeste(provedor.nome, mes, tetoMensal)) return erro(409, "teto_mensal");
  } catch (_err) {
    return erro(500, "erro_interno");
  }

  const { sucesso, status } = await sondar(provedor);
  try {
    await sqlClient.registrarTeste(provedor.nome, sucesso);
  } catch (_err) {
    return erro(500, "erro_interno");
  }
  return sucesso ? resposta(200, { ok: true, teste: "sucesso", provedor: provedor.nome }) : erro(502, "teste_falhou", { status });
}

function resposta(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function alertaPadrao(evento: Record<string, unknown>): void {
  console.error(JSON.stringify({ nivel: "alerta", funcao: "moderar-midia", ...evento }));
}

export async function handler(req: Request, deps?: HandlerDeps): Promise<Response> {
  if (req.method !== "POST") {
    return resposta(405, { code: "metodo_nao_permitido", message: "metodo_nao_permitido", details: null });
  }

  const agendadorSecret = obterVariavel("AGENDADOR_SECRET", deps?.agendadorSecret);
  if (!segredoAgendadorValido(req, agendadorSecret)) {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }

  const supabaseUrl = obterVariavel("SUPABASE_URL", deps?.supabaseUrl);
  const serviceRoleKey = obterVariavel("SUPABASE_SERVICE_ROLE_KEY", deps?.serviceRoleKey);
  const fetchFn = deps?.fetchFn ?? fetch;
  const alerta = deps?.alerta ?? alertaPadrao;
  const agora = deps?.agora ?? (() => new Date());
  const gerarMiniatura = deps?.gerarMiniatura ?? gerarMiniaturaJpeg;
  const ctx: ContextoStorage = { fetchFn, supabaseUrl, serviceRoleKey };

  let corpo: { lote?: unknown; acao?: unknown } = {};
  try {
    corpo = (await req.json()) ?? {};
  } catch {
    corpo = {};
  }
  const testar = corpo.acao === "testar";

  let sqlClient: SqlClient;
  try {
    sqlClient = criarSqlClient(deps);
  } catch (_err) {
    return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
  }

  try {
    if (corpo.acao === "codigo") {
      let ligada: boolean;
      try {
        ligada = await sqlClient.chaveDoCodigo();
      } catch (_err) {
        alerta({ evento: "moderacao_chave_do_codigo_ilegivel" });
        return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
      }
      if (ligada) await tirarCodigos(ctx, sqlClient, alerta);
      return resposta(200, { ok: true, so_codigo: true, ligada });
    }

    // O código e a fila da pessoa não usam provedor: saem antes da chave de parada e de qualquer configuração.
    let reenvio = false;
    let daPessoa: Awaited<ReturnType<typeof fotosDaPessoa>> = null;
    if (!testar) {
      let primeira: Awaited<ReturnType<SqlClient["lerFotosDaPessoa"]>>;
      try {
        primeira = await sqlClient.lerFotosDaPessoa(LOTE_PADRAO, VISIBILIDADE_SEGUNDOS);
      } catch (_err) {
        // Sem a chave do reenvio não dá para afirmar que a foto pode ser publicada: não toca em fila nenhuma.
        alerta({ evento: "moderacao_fila_da_pessoa_ilegivel" });
        return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
      }
      reenvio = primeira.reenvio;
      if (reenvio) await tirarCodigos(ctx, sqlClient, alerta);
      daPessoa = await fotosDaPessoa(ctx, sqlClient, primeira.mensagens, reenvio, alerta);
    }
    const comPessoa = daPessoa ? { da_pessoa: daPessoa } : {};

    if (!testar) {
      let parada: boolean;
      try {
        parada = await sqlClient.lerParada();
      } catch (_err) {
        // Sem ler a chave não dá para afirmar que está ligada: não toca na fila.
        return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
      }
      if (parada) {
        return resposta(200, {
          ...comPessoa,
          ok: true,
          parada: true,
          em_espera: false,
          mensagens_lidas: 0,
          aprovadas: 0,
          recusadas: 0,
          nao_publicadas: 0,
          ignoradas: 0,
          nao_processadas: 0,
          pendentes: [],
          alertas: [],
        });
      }
    }

    // Configuração errada é erro do operador: para a moderação e devolve 500 antes de tocar na fila.
    // Nada é publicado nem consumido.
    let provedor: ProvedorModeracao;
    let tetoMensal: number;
    try {
      const env = deps?.env ?? Object.fromEntries(
        ["MODERACAO_PROVEDOR", "MODERACAO_TETO_MENSAL", "OPENAI_API_KEY", "AZURE_CONTENT_SAFETY_KEY",
          "AZURE_CONTENT_SAFETY_ENDPOINT", "MODERACAO_PERMITE_LOCAL"].map((k) => [k, Deno.env.get(k)]),
      );
      // Provedor injetado só existe nos testes (o entrypoint não passa deps); a guarda vale para o do ambiente.
      if (deps?.provedor) {
        provedor = deps.provedor;
      } else {
        provedor = criarProvedor(env, fetchFn);
        exigirProvedorReal(provedor, supabaseUrl, env);
      }
      tetoMensal = lerTetoMensal(env);
    } catch (err) {
      // Se nem a parada puder ser gravada, avisa: o silêncio esconderia as duas falhas.
      const avisar = testar || await sqlClient.pararPorConfiguracao().catch(() => true);
      if (avisar) {
        alerta({ evento: "moderacao_configuracao_invalida", detalhe: err instanceof Error ? err.message : "erro" });
      }
      return resposta(500, { code: "erro_configuracao", message: "erro_configuracao", details: null });
    }

    if (testar) return await testarProvedor(sqlClient, provedor, mesDe(agora()), tetoMensal);

    let lote = LOTE_PADRAO;
    if (typeof corpo.lote === "number" && Number.isFinite(corpo.lote)) {
      lote = Math.min(Math.max(Math.trunc(corpo.lote), 1), LOTE_MAXIMO);
    }

    let mensagens: MensagemModeracao[];
    try {
      mensagens = await sqlClient.lerLote(lote, VISIBILIDADE_SEGUNDOS);
    } catch (_err) {
      // Fila ilegível é portão não rodado, e não fila vazia: 500 para o agendador registrar.
      return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
    }

    const contagem = { aprovadas: 0, recusadas: 0, nao_publicadas: 0, ignoradas: 0 };
    let parada = false;
    let emEspera = false;
    let naoProcessadas = 0;
    const pendentes: Pendente[] = [];
    const alertas: Array<{ midia_id: string; msg_id: number; read_ct: number }> = [];

    const sairDaFila = async (msgId: number): Promise<void> => {
      await sqlClient.removerDaFila(msgId).catch(() => {});
    };

    const recusar = async (
      msg: MensagemModeracao,
      codigo: MotivoCodigo,
      objetosParaLimpar: string[],
    ): Promise<Desfecho> => {
      const mudou = await sqlClient.marcarRecusada(msg.midia_id, codigo, MOTIVOS_RECUSA[codigo]);
      if (!mudou) {
        // Se a foto foi removida pelo titular ou expurgada, limpa o que foi gravado
        const atual = await sqlClient.obterMidia(msg.midia_id);
        if (apagaOQueFoiGravado(atual)) {
          for (const caminho of objetosParaLimpar) await removerObjetoMelhorEsforco(ctx, caminho);
        }
        await sairDaFila(msg.msg_id);
        return "ignorada";
      }
      await sairDaFila(msg.msg_id);
      return "recusada";
    };

    const avisarEsgotada = (msg: MensagemModeracao): Desfecho => {
      // Com nova análise pedida, o banco não encerra a foto.
      const evento = msg.reanalise ? "moderacao_esgotada_espera_pessoa" : "moderacao_esgotada_nao_publicada";
      alerta({ evento, provedor: provedor.nome, midia_id: msg.midia_id });
      return msg.reanalise ? "ignorada" : "nao_publicada";
    };

    const avisarParada = (configuracao: boolean, status: number): void =>
      alerta({
        evento: "moderacao_parada_automatica",
        motivo: configuracao ? "configuracao_invalida" : "falhas_do_provedor",
        provedor: provedor.nome,
        status,
      });

    /** Registra a falha e para o lote se a moderação parou, ou se não deu para registrar. Devolve se a foto encerrou. */
    const registrarFalha = async (msg: MensagemModeracao, status: number): Promise<boolean> => {
      const tipo: TipoDeFalha = STATUS_DE_CONFIGURACAO.has(status)
        ? "configuracao"
        : STATUS_DA_IMAGEM.has(status)
        ? "imagem"
        : "provedor";
      try {
        const r = await sqlClient.registrarFalha(msg, tipo);
        parada = r.parada;
        if (r.avisar) avisarParada(tipo === "configuracao", status);
        return r.encerrada;
      } catch (_err) {
        // Sem registrar a falha, seguir gastaria o envio das outras fotos às cegas.
        parada = true;
        alerta({ evento: "moderacao_falha_nao_registrada", provedor: provedor.nome, status });
        return false;
      }
    };

    /** Aviso de cota e tudo o que impede a foto de seguir. Nulo: pode seguir. */
    const impedimento = async (
      msg: MensagemModeracao,
      mes: string,
      { resultado: reserva, consumoMes, avisarCota }: ResultadoReserva<ReservaChamada | Liberacao>,
    ): Promise<Desfecho | null> => {
      if (reserva === "parada") throw new LoteInterrompido(true);
      // O banco decide, sob a mesma trava da conta: consumo no limiar ou acima E marca (provedor, mês,
      // limiar) ainda não gravada (ou pendente com lease vencido). Um aviso por mês e por limiar, mesmo
      // que a reserva falhe por teto mensal ou limite por foto (B-080 ajuste 2).
      if (avisarCota) {
        alerta({
          evento: "moderacao_cota_mensal_80",
          provedor: provedor.nome,
          mes,
          teto: tetoMensal,
          consumo: consumoMes,
          limiar_percentual: PERCENTUAL_AVISO_COTA,
        });
        try {
          await sqlClient.confirmarAvisoCota(provedor.nome, mes, PERCENTUAL_AVISO_COTA);
        } catch (_err) {
          alerta({
            evento: "moderacao_cota_aviso_nao_confirmado",
            provedor: provedor.nome,
            mes,
          });
        }
      }
      if (reserva === "em_espera") throw new LoteInterrompido(false);
      if (reserva === "esgotada") return avisarEsgotada(msg);
      // Outra execução espera a resposta do provedor para esta mesma foto.
      if (reserva === "em_andamento") throw new FalhaTransitoria("envio_em_andamento", 0);
      if (reserva === "teto_mensal") {
        alerta({ evento: "moderacao_teto_mensal_estourado", provedor: provedor.nome, mes, teto: tetoMensal });
        throw new FalhaTransitoria("teto_mensal", 0);
      }
      // Regra antiga: foto presa desde antes da migração 20261223110000. Só gente a encerra.
      if (reserva === "limite_foto") {
        alerta({ evento: "moderacao_limite_por_foto", provedor: provedor.nome, midia_id: msg.midia_id });
        throw new FalhaTransitoria("limite_por_foto", 0);
      }
      return null;
    };

    /** Antes do download: se o provedor não respondeu bem há pouco, testa. Teste falho interrompe o lote. */
    const liberar = async (msg: MensagemModeracao): Promise<Desfecho | null> => {
      const mes = mesDe(agora());
      const liberacao = await sqlClient.liberarAnalise(msg, provedor.nome, mes, tetoMensal);
      const fim = await impedimento(msg, mes, liberacao);
      if (fim || liberacao.resultado !== "testar") return fim;

      const { sucesso, status } = await sondar(provedor);
      const configuracao = !sucesso && STATUS_DE_CONFIGURACAO.has(status);
      if (!sucesso) alerta({ evento: "moderacao_teste_automatico_falhou", provedor: provedor.nome, status });
      const r = await sqlClient.registrarSonda(sucesso ? "sucesso" : configuracao ? "configuracao" : "falha").catch(() => {
        // Sem registrar, outra execução testaria de novo sem espera: para o lote, como numa falha não contada.
        alerta({ evento: "moderacao_falha_nao_registrada", provedor: provedor.nome, status });
        return { parada: true, avisar: false };
      });
      if (r.avisar) avisarParada(configuracao, status);
      if (!sucesso || r.parada) throw new LoteInterrompido(r.parada);
      return null;
    };

    const processar = async (msg: MensagemModeracao): Promise<Desfecho> => {
      if (!msg.midia_id) {
        await sairDaFila(msg.msg_id); // sem id não há o que reanalisar
        return "ignorada";
      }

      const midia = await sqlClient.obterMidia(msg.midia_id);
      if (!midia || midia.estado !== "em_analise") {
        // Só uma entrega anterior pode ter gravado algo depois de a foto sair.
        if (midia && msg.read_ct > 1) await apagarOQueSobrou(ctx, midia);
        await sairDaFila(msg.msg_id);
        return "ignorada";
      }
      // Passou para uma pessoa, ou já não há quem esperar: nada vai ao provedor e nada se grava.
      if (midia.daPessoa || midia.semConta) {
        await sairDaFila(msg.msg_id);
        return "ignorada";
      }

      let veredito = midia.veredito;
      if (provedor.externo && !veredito) {
        const fim = await liberar(msg);
        if (fim) return fim;
      }

      const original = await baixarObjeto(ctx, midia.storage_path);

      if (original.length > TAMANHO_MAXIMO_BYTES) return await recusar(msg, "formato_invalido", []);
      const analise = sanitizarJpeg(original);
      if (!analise.ok) return await recusar(msg, "formato_invalido", []);
      if (!dimensoesValidas(analise.largura, analise.altura)) {
        return await recusar(msg, "dimensoes_invalidas", []);
      }

      // Veredito guardado: o arquivo ainda é o que foi analisado (falta gravar), já é o publicado (falta só
      // aprovar) ou é outro (não vale). A entrada vem primeiro: se os dois hashes coincidem, regravar é seguro.
      const hashEntrada = await sha256(analise.sanitizado);
      let jaGravada = false;
      if (veredito && veredito.hashEntrada !== hashEntrada) {
        if (veredito.hashSaida === await sha256(original)) {
          jaGravada = true;
        } else {
          await sqlClient.descartarVeredito(midia.id);
          veredito = null;
          const fim = provedor.externo ? await liberar(msg) : null;
          if (fim) return fim;
        }
      }

      const caminhoThumb = caminhoMiniatura(midia.id);
      const gravados: string[] = jaGravada && !midia.novaAnalise ? [caminhoThumb, midia.storage_path] : [];
      /** A foto ainda é a que esta execução leu: em análise, na mesma análise, e não passou para uma pessoa. */
      const eAMesma = (atual: MidiaModeracao) =>
        atual.estado === "em_analise" && !atual.daPessoa && !atual.semConta && !atual.novaAnalise === !midia.novaAnalise;
      /** Grava com a foto travada. Falso: ela mudou, e nada foi gravado. */
      const gravar = async (caminho: string, bytes: Uint8Array, daCasoFica = false): Promise<boolean> =>
        await sqlClient.gravarComAFoto(midia.id, eAMesma, async (atual) => {
          if (daCasoFica && atual.presaACaso) return;
          gravados.push(caminho); // antes: gravação com resposta perdida também precisa de limpeza
          await gravarObjeto(ctx, caminho, bytes);
        }) !== null;
      /** A foto mudou no meio: limpa o que esta execução gravou, se ela saiu sem ficar guardada, e tira da fila. */
      const abandonar = async (): Promise<Desfecho> => {
        // Se a foto já estiver aprovada por worker concorrente, não apaga os objetos válidos (achado 4 do Lince Codex)
        const atual = await sqlClient.obterMidia(midia.id);
        if (apagaOQueFoiGravado(atual)) {
          for (const caminho of gravados) await removerObjetoMelhorEsforco(ctx, caminho);
        }
        await sairDaFila(msg.msg_id);
        return "ignorada";
      };
      // RN15: metadado não fica guardado enquanto a foto espera. Tirar não perde qualidade, e na próxima
      // rodada o arquivo já está igual. A de um caso não se regrava (a que já foi publicada já está sem metadados).
      if (!jaGravada && !midia.presaACaso && hashEntrada !== await sha256(original)) {
        if (!await gravar(midia.storage_path, analise.sanitizado, true)) return await abandonar();
      }

      let originalRecodificado: Uint8Array;
      let miniatura: Uint8Array;
      let miniaturaDaMarca: Uint8Array;
      try {
        const proc = recodificarOriginalJpeg(analise.sanitizado);
        originalRecodificado = proc.recodificado;
        miniaturaDaMarca = proc.miniatura;
        miniatura = deps?.gerarMiniatura ? await deps.gerarMiniatura(analise.sanitizado) : proc.miniatura;
      } catch (err) {
        // Grande demais para a memória: falha fechada, sem culpar a foto.
        if (err instanceof ErroMiniaturaExcedeMemoria) {
          alerta({ evento: "moderacao_miniatura_excede_memoria", midia_id: midia.id });
          throw new FalhaTransitoria("miniatura_excede_memoria", 0, "memoria");
        }
        // O decodificador não leu um JPEG com cabeçalho válido: reler não muda o resultado.
        return await recusar(msg, "formato_invalido", gravados);
      }

      // Antes do provedor. A barrada não gasta envio, e o arquivo fica para o pedido de revisão.
      if (reenvio) {
        const exatos = [hashEntrada, await sha256(originalRecodificado)];
        if (veredito) exatos.push(veredito.hashEntrada, veredito.hashSaida);
        const conferencia = await sqlClient.conferirFoto(midia.id, exatos, marcaDaFoto(miniaturaDaMarca), msg.msg_id);
        if (conferencia === "barrada") return "recusada";
        if (conferencia === "espera") return "ignorada";
      }

      let aprovada: boolean;
      if (veredito) {
        aprovada = veredito.aprovada;
      } else if (provedor.externo) {
        // De novo antes do provedor: a equipe pode ter assumido a foto durante o preparo.
        const atual = await sqlClient.obterMidia(midia.id);
        if (!atual || !eAMesma(atual)) return await abandonar();
        const mes = mesDe(agora());
        const fim = await impedimento(msg, mes, await sqlClient.reservarChamada(msg, provedor.nome, mes, tetoMensal));
        if (fim) return fim;
        try {
          aprovada = (await provedor.analisar({ original: originalRecodificado, miniatura })).aprovada;
        } catch (err) {
          // O envio ao provedor foi iniciado e consome a saída/teto de forma irreversível (achado 1 do Lince Codex).
          const status = err instanceof ErroProvedor ? err.status : 0;
          if (await registrarFalha(msg, status)) return avisarEsgotada(msg);
          throw new FalhaTransitoria("provedor_indisponivel", status);
        }
        // Se não registrar, o veredito vale nesta rodada; só se perde se o Storage também falhar agora.
        const hashSaida = await sha256(originalRecodificado);
        await sqlClient.registrarVeredito(midia.id, { aprovada, hashEntrada, hashSaida }).catch(() => {});
      } else {
        aprovada = (await provedor.analisar({ original: originalRecodificado, miniatura })).aprovada;
      }

      if (!aprovada) return await recusar(msg, "conteudo_improprio", gravados);

      // Só com aprovação, e antes de marcar. A miniatura vai primeiro: se algo falhar no meio, o original
      // continua sendo o que foi analisado.
      if (!jaGravada) {
        if (!midia.novaAnalise) {
          if (!await gravar(caminhoThumb, miniatura)) return await abandonar();
          if (!await gravar(midia.storage_path, originalRecodificado)) return await abandonar();
        } else {
          const criada = await sqlClient.gravarComAFoto(midia.id, eAMesma, () => gravarObjeto(ctx, caminhoThumb, miniatura, false));
          if (!criada) return await abandonar();
          if (criada.valor) gravados.push(caminhoThumb); // só o que esta execução criou pode ser limpo depois
        }
      }

      if (reenvio) {
        const fim = await sqlClient.concluirFoto(msg.msg_id, midia.id);
        if (fim === "publicada") return "aprovada";
        if (fim === "barrada") return "recusada";
        if (fim === "espera") return "ignorada";
        return await abandonar();
      }
      if (!await sqlClient.marcarAprovada(midia.id)) return await abandonar();
      await sairDaFila(msg.msg_id);
      return "aprovada";
    };

    for (const [i, msg] of mensagens.entries()) {
      // A primeira foto já teve a chave conferida no começo. Chave ilegível conta como parada.
      if (!parada && i > 0) parada = await sqlClient.lerParada().catch(() => true);
      if (parada) {
        // As que sobraram continuam na fila e reaparecem quando a visibilidade expira.
        naoProcessadas = mensagens.length - i;
        break;
      }
      try {
        const desfecho = await processar(msg);
        if (desfecho === "aprovada") contagem.aprovadas += 1;
        else if (desfecho === "recusada") contagem.recusadas += 1;
        else if (desfecho === "nao_publicada") contagem.nao_publicadas += 1;
        else contagem.ignoradas += 1;
      } catch (err) {
        if (err instanceof LoteInterrompido) {
          parada = err.parada;
          emEspera = !err.parada;
          naoProcessadas = mensagens.length - i;
          break;
        }
        // Falha fechada: não publica e não confirma. A mensagem reaparece sozinha.
        const falha = err instanceof FalhaTransitoria
          ? err
          : new FalhaTransitoria("erro_interno", 0);
        if (falha.adiar) {
          if (falha.adiar === "storage") {
            alerta({ evento: "moderacao_storage_indisponivel", midia_id: msg.midia_id, status: falha.status, read_ct: msg.read_ct });
          }
          // Sem gravar a espera, vale a da visibilidade da fila.
          await sqlClient.adiarFoto(msg.msg_id, falha.adiar).catch(() => {});
        }
        pendentes.push({
          midia_id: msg.midia_id,
          msg_id: msg.msg_id,
          motivo: falha.motivo,
          status: falha.status,
          read_ct: msg.read_ct,
        });
        if (msg.read_ct >= LEITURAS_PARA_ALERTA) {
          alertas.push({ midia_id: msg.midia_id, msg_id: msg.msg_id, read_ct: msg.read_ct });
          alerta({
            evento: "moderacao_mensagem_presa",
            midia_id: msg.midia_id,
            msg_id: msg.msg_id,
            read_ct: msg.read_ct,
            motivo: falha.motivo,
          });
        }
      }
    }

    return resposta(200, {
      ...comPessoa,
      ok: true,
      parada,
      em_espera: emEspera,
      mensagens_lidas: mensagens.length,
      aprovadas: contagem.aprovadas,
      recusadas: contagem.recusadas,
      nao_publicadas: contagem.nao_publicadas,
      ignoradas: contagem.ignoradas,
      nao_processadas: naoProcessadas,
      pendentes,
      alertas,
    });
  } finally {
    await sqlClient.encerrar?.().catch(() => {});
  }
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    return await handler(req);
  });
}
