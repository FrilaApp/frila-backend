// Edge Function exportar-turnos (cartão pd7zOS5P · US20, RF22, RN09, RN17, RN18, UC13).
//
// Exporta os turnos realizados de um período em formato CSV ou PDF.
// O arquivo é retornado diretamente no corpo da resposta (sem links temporários).
//
//   1. Valida o método HTTP (apenas POST) e os parâmetros obrigatórios: de, ate, formato.
//   2. Valida o token Bearer no endpoint auth/v1/user do Supabase Auth.
//   3. Consulta `privado.turnos_exportacao(usuario, de, ate, estabelecimento_id)`.
//   4. Período sem turnos retorna 204 No Content sem corpo/arquivo (UC13 1a).
//   5. Gera o arquivo no formato solicitado (CSV ou PDF) com Cache-Control: no-store (RN15).

import postgres from "npm:postgres@3.4.4";
import { validarFormatoBearer } from "../_compartilhado/auth.ts";
import { comCors } from "../_compartilhado/cors.ts";
import { PDFDocument, StandardFonts, rgb } from "npm:pdf-lib@1.17.1";

export interface TurnoExportacao {
  turno_id: string;
  data: string; // YYYY-MM-DD
  funcao: string;
  inicio_em: string;
  fim_em: string;
  checkin_em: string | null;
  checkout_em: string | null;
  valor_acordado_centavos: number | string;
  contraparte: string;
  verificacao: string;
  /** A posição do turno foi cancelada. */
  cancelado?: boolean;
}

export interface Erro {
  code: string;
  message: string;
  details: string | null;
  hint?: string | null;
}

export interface SqlClient {
  turnosExportacao: (
    userId: string,
    de: string,
    ate: string,
    estabelecimentoId: string | null
  ) => Promise<TurnoExportacao[]>;
}

export interface HandlerDeps {
  // Lista de origens aceitas pelo CORS; ausente, vale CORS_ORIGENS_PERMITIDAS do ambiente.
  origensCors?: string;
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
  agoraFn?: () => Date;
  gerarPdfFn?: (turnos: TurnoExportacao[], deStr: string, ateStr: string) => Promise<Uint8Array>;
}

function respostaJson(status: number, corpo: unknown, headersExtra?: Record<string, string>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      ...headersExtra,
    },
  });
}

function erro(status: number, code: string, details: string | null = null): Response {
  return respostaJson(status, {
    code,
    message: code,
    details,
    hint: null,
  } satisfies Erro);
}

function obterVariavel(nome: string, injetada?: string): string {
  const valor = (injetada ?? Deno.env.get(nome))?.trim();
  if (!valor) {
    throw new Error(`${nome} é obrigatório e deve estar configurado no ambiente.`);
  }
  return valor;
}

export function formatarCentavosReais(centavos: number | string): string {
  const num = typeof centavos === "string" ? parseInt(centavos, 10) : centavos;
  const reais = (num / 100).toFixed(2).replace(".", ",");
  return `R$ ${reais}`;
}

export function formatarHoraLocal(dataIso: string | null): string {
  if (!dataIso) return "-";
  try {
    const d = new Date(dataIso);
    if (isNaN(d.getTime())) return "-";
    // Exibe no fuso America/Sao_Paulo (RN18)
    return new Intl.DateTimeFormat("pt-BR", {
      timeZone: "America/Sao_Paulo",
      hour: "2-digit",
      minute: "2-digit",
      hour12: false,
    }).format(d);
  } catch {
    return "-";
  }
}

export function formatarDataLocal(dataStr: string | null): string {
  if (!dataStr) return "-";
  try {
    const d = new Date(dataStr.includes("T") ? dataStr : `${dataStr}T12:00:00Z`);
    if (isNaN(d.getTime())) return dataStr;
    return new Intl.DateTimeFormat("pt-BR", {
      timeZone: "America/Sao_Paulo",
      day: "2-digit",
      month: "2-digit",
      year: "numeric",
    }).format(d);
  } catch {
    return dataStr;
  }
}

/** O turno cancelado diz que foi cancelado: no banco ele fica sem presença verificada, e isso não conta a história. */
export function situacaoDoTurno({ cancelado, verificacao }: Pick<TurnoExportacao, "cancelado" | "verificacao">): string {
  if (cancelado) return "Cancelado";
  if (verificacao === "verificado") return "Verificado";
  return verificacao === "nao_verificado" ? "Não verificado" : "Pendente";
}

export const BOM_UTF8 = "\uFEFF";

// Caracteres que disparam fórmulas ou comandos em planilhas (OWASP CSV Injection).
const CARACTERES_FORMULA_INICIO = ["=", "+", "-", "@", "\t", "\r"];

/**
 * Neutraliza fórmulas em células de TEXTO LIVRE para exportação CSV (OWASP CSV Injection / CWE-1236).
 * Previne execução de comandos/fórmulas em Excel/Google Sheets prefixando com apóstrofo (')
 * valores que iniciam com =, +, -, @, \t ou \r.
 *
 * NOTA DE DESIGN (segurança por tipo de coluna):
 * Aplicar estritamente em colunas de texto livre fornecidas por usuários (ex.: `funcao`, `contraparte`).
 * Colunas de sistema formatadas (datas "DD/MM/YYYY", valores em reais "R$ 100,00", status de enum),
 * marcadores de ausência ("-") e eventuais colunas de telefones com "+55" intencional
 * NÃO devem ser alteradas por esta função.
 */
export function neutralizarFormulaCsv(texto: string): string {
  if (!texto) return "";
  if (texto === "-" || texto === "--") return texto;
  const primeiroChar = texto.charAt(0);
  if (CARACTERES_FORMULA_INICIO.includes(primeiroChar)) {
    if (!texto.startsWith("'")) {
      return `'${texto}`;
    }
  }
  return texto;
}

/**
 * Escapa uma célula segundo a RFC 4180 e neutraliza injeção de fórmulas (OWASP CSV Injection).
 * Prefixa apóstrofo (') se o texto iniciar por =, +, -, @, \t ou \r (exceto o marcador "-" de ausência).
 * Envolve em aspas duplas se contiver vírgula (,), aspas duplas ("), line feed (\n)
 * ou carriage return (\r), duplicando aspas duplas internas.
 */
export function escaparCelulaCsv(val: string): string {
  if (!val) return "";
  const texto = neutralizarFormulaCsv(val);
  if (texto.includes(",") || texto.includes('"') || texto.includes("\n") || texto.includes("\r")) {
    return `"${texto.replace(/"/g, '""')}"`;
  }
  return texto;
}

export function gerarCsv(turnos: TurnoExportacao[]): string {
  const cabecalhos = [
    "Data",
    "Função",
    "Início Previsto",
    "Fim Previsto",
    "Checkin",
    "Checkout",
    "Valor Acordado",
    "Contraparte",
    "Status",
  ];

  const linhas = [cabecalhos.join(",")];

  for (const t of turnos) {
    const dataFmt = formatarDataLocal(t.data);
    const inicioFmt = formatarHoraLocal(t.inicio_em);
    const fimFmt = formatarHoraLocal(t.fim_em);
    const checkinFmt = formatarHoraLocal(t.checkin_em);
    const checkoutFmt = formatarHoraLocal(t.checkout_em);
    const valorFmt = formatarCentavosReais(t.valor_acordado_centavos);
    const statusFmt = situacaoDoTurno(t);

    // Colunas de texto livre que aceitam entrada de usuário (função e contraparte)
    // são neutralizadas contra CSV formula injection
    const funcaoFmt = neutralizarFormulaCsv(t.funcao);
    const contraparteFmt = neutralizarFormulaCsv(t.contraparte);

    linhas.push(
      [
        escaparCelulaCsv(dataFmt),
        escaparCelulaCsv(funcaoFmt),
        escaparCelulaCsv(inicioFmt),
        escaparCelulaCsv(fimFmt),
        escaparCelulaCsv(checkinFmt),
        escaparCelulaCsv(checkoutFmt),
        escaparCelulaCsv(valorFmt),
        escaparCelulaCsv(contraparteFmt),
        escaparCelulaCsv(statusFmt),
      ].join(","),
    );
  }

  return BOM_UTF8 + linhas.join("\r\n");
}


export function sanitizarTextoWinAnsi(
  texto: string,
  font: { encodeText: (t: string) => unknown },
): string {
  if (!texto) return "";
  const textoNormalizado = texto.normalize("NFC");
  let out = "";
  for (const char of textoNormalizado) {
    try {
      font.encodeText(char);
      out += char;
    } catch {
      out += "?";
    }
  }
  return out;
}

export async function gerarPdf(turnos: TurnoExportacao[], deStr: string, ateStr: string): Promise<Uint8Array> {
  const doc = await PDFDocument.create();
  const fontRegular = await doc.embedFont(StandardFonts.Helvetica);
  const fontBold = await doc.embedFont(StandardFonts.HelveticaBold);

  const corTexto = rgb(0.15, 0.15, 0.15);
  const corCinza = rgb(0.45, 0.45, 0.45);
  const corLinha = rgb(0.85, 0.85, 0.85);
  const corDestaque = rgb(0.8, 0.15, 0.15); // Para o turno sem presença verificada

  const larguraPagina = 841.89; // A4 landscape
  const alturaPagina = 595.28;
  const margemX = 36;
  let y = alturaPagina - 40;

  let pagina = doc.addPage([larguraPagina, alturaPagina]);

  const desenharCabecalho = () => {
    pagina.drawText("Frila - Relatório Consolidado de Turnos", {
      x: margemX,
      y,
      size: 15,
      font: fontBold,
      color: corTexto,
    });
    y -= 16;

    const periodoFormatado = `Período: ${formatarDataLocal(deStr)} a ${formatarDataLocal(ateStr)}`;
    pagina.drawText(periodoFormatado, {
      x: margemX,
      y,
      size: 9,
      font: fontRegular,
      color: corCinza,
    });
    y -= 22;

    // Cabeçalho da tabela
    const colunas = [
      { titulo: "Data", x: margemX, w: 60 },
      { titulo: "Função", x: margemX + 60, w: 120 },
      { titulo: "Início", x: margemX + 180, w: 55 },
      { titulo: "Fim", x: margemX + 235, w: 55 },
      { titulo: "Check-in", x: margemX + 290, w: 55 },
      { titulo: "Check-out", x: margemX + 345, w: 55 },
      { titulo: "Valor Acordado", x: margemX + 400, w: 85 },
      { titulo: "Contraparte", x: margemX + 485, w: 175 },
      { titulo: "Status", x: margemX + 660, w: 105 },
    ];

    pagina.drawLine({
      start: { x: margemX, y: y + 4 },
      end: { x: larguraPagina - margemX, y: y + 4 },
      thickness: 1,
      color: corLinha,
    });

    for (const col of colunas) {
      pagina.drawText(col.titulo, {
        x: col.x,
        y: y - 8,
        size: 8.5,
        font: fontBold,
        color: corTexto,
      });
    }

    y -= 14;
    pagina.drawLine({
      start: { x: margemX, y },
      end: { x: larguraPagina - margemX, y },
      thickness: 1,
      color: corLinha,
    });
    y -= 14;
  };

  desenharCabecalho();

  let totalCentavos = 0;
  let cancelados = 0;

  for (const t of turnos) {
    if (y < 60) {
      pagina = doc.addPage([larguraPagina, alturaPagina]);
      y = alturaPagina - 40;
      desenharCabecalho();
    }

    const valCentavos = typeof t.valor_acordado_centavos === "string"
      ? parseInt(t.valor_acordado_centavos, 10)
      : t.valor_acordado_centavos;
    // Turno cancelado não aconteceu: o valor dele não entra no total de quem confere o pagamento.
    if (t.cancelado) cancelados++;
    else totalCentavos += isNaN(valCentavos) ? 0 : valCentavos;

    const dataFmt = formatarDataLocal(t.data);
    const inicioFmt = formatarHoraLocal(t.inicio_em);
    const fimFmt = formatarHoraLocal(t.fim_em);
    const checkinFmt = formatarHoraLocal(t.checkin_em);
    const checkoutFmt = formatarHoraLocal(t.checkout_em);
    const valorFmt = formatarCentavosReais(t.valor_acordado_centavos);
    const statusFmt = situacaoDoTurno(t);

    const corStatus = t.verificacao === "nao_verificado" ? corDestaque : corTexto;
    const funcaoFmt = sanitizarTextoWinAnsi(t.funcao, fontRegular).substring(0, 24);
    const contraparteFmt = sanitizarTextoWinAnsi(t.contraparte, fontRegular).substring(0, 36);

    pagina.drawText(dataFmt, { x: margemX, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(funcaoFmt, { x: margemX + 60, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(inicioFmt, { x: margemX + 180, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(fimFmt, { x: margemX + 235, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(checkinFmt, { x: margemX + 290, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(checkoutFmt, { x: margemX + 345, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(valorFmt, { x: margemX + 400, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(contraparteFmt, { x: margemX + 485, y, size: 8, font: fontRegular, color: corTexto });
    pagina.drawText(statusFmt, {
      x: margemX + 660,
      y,
      size: 8,
      font: t.verificacao === "nao_verificado" ? fontBold : fontRegular,
      color: corStatus,
    });

    y -= 14;
  }

  // Rodapé do relatório com totalizador e nota da RN09
  y -= 8;
  pagina.drawLine({
    start: { x: margemX, y: y + 4 },
    end: { x: larguraPagina - margemX, y: y + 4 },
    thickness: 1,
    color: corLinha,
  });
  y -= 10;

  const resumo = cancelados === 0
    ? `Total: ${turnos.length} turno(s) | Valor total acordado: ${formatarCentavosReais(totalCentavos)}`
    : `Total: ${turnos.length} turno${turnos.length === 1 ? "" : "s"} | Valor acordado: ${formatarCentavosReais(totalCentavos)}` +
      ` | ${cancelados} cancelado${cancelados === 1 ? "" : "s"}, fora do valor`;
  pagina.drawText(resumo, { x: margemX, y, size: 8.5, font: fontBold, color: corTexto });

  y -= 14;
  const notaRn09 = "O valor exibido é o acordado e registrado entre as partes, nunca um pagamento processado pelo Frila.";
  pagina.drawText(notaRn09, { x: margemX, y, size: 7.5, font: fontRegular, color: corCinza });

  return await doc.save();
}

export function tratarErroBanco(err: unknown): Response {
  const erroPg = err as { code?: string; message?: string; detail?: string };
  if (erroPg?.code === "PGRST" && erroPg.message) {
    try {
      const corpoErro = JSON.parse(erroPg.message) as Erro;
      let status = 400;
      if (erroPg.detail) {
        try {
          const detailObj = JSON.parse(erroPg.detail) as { status?: number };
          if (typeof detailObj.status === "number") {
            status = detailObj.status;
          }
        } catch {
          // Mantém 400 se o JSON do detail não contiver status numérico
        }
      }
      return respostaJson(status, corpoErro);
    } catch {
      // Mensagem não é JSON: trata como erro interno sem ecoar texto cru do banco (RN15 / AUDITORIA-EDGE-SEG.md)
      console.error("exportar-turnos: erro interno ao consultar turnos");
      return erro(500, "erro_interno");
    }
  }
  // Sem vazar mensagens de erro do Postgres (RN15)
  console.error("exportar-turnos: erro interno ao consultar turnos");
  return erro(500, "erro_interno");
}

/**
 * Os turnos do relatório, na ordem da função do banco, com o estado da posição: a função não diz se o turno foi cancelado.
 */
export async function consultarTurnos(
  sql: postgres.Sql | postgres.TransactionSql,
  userId: string,
  de: string,
  ate: string,
  estabelecimentoId: string | null,
): Promise<TurnoExportacao[]> {
  const rows = await (sql as postgres.Sql)`
    select x.turno_id,
           x.data::text,
           x.funcao,
           x.inicio_em::text,
           x.fim_em::text,
           x.checkin_em::text,
           x.checkout_em::text,
           x.valor_acordado_centavos,
           x.contraparte,
           x.verificacao::text,
           p.estado = 'cancelada' as cancelado
      from privado.turnos_exportacao(
        ${userId}::uuid,
        ${de}::timestamptz,
        ${ate}::timestamptz,
        ${estabelecimentoId ? estabelecimentoId : null}::uuid
      ) with ordinality as x
      join public.turno t on t.id = x.turno_id
      join public.posicao p on p.id = t.posicao_id
     order by x.ordinality
  `;
  return rows as unknown as TurnoExportacao[];
}

export function criarSqlClient(deps?: HandlerDeps): SqlClient {
  if (deps?.sqlClient) return deps.sqlClient;
  const dbUrl = obterVariavel("SUPABASE_DB_URL", deps?.dbUrl);
  return {
    async turnosExportacao(
      userId: string,
      de: string,
      ate: string,
      estabelecimentoId: string | null
    ): Promise<TurnoExportacao[]> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        return await consultarTurnos(sql, userId, de, ate, estabelecimentoId);
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
  };
}

// RFC 3339 / ISO-8601 com fuso (`Instante`, contrato: `format: date-time`): data, `T`, hora com segundos, fração opcional e `Z` ou deslocamento.
// `Date.parse` sozinho aceita `Nov 1, 2026`, `2026-11-01` (sem hora, vira meia-noite UTC) e até `1`; o contrato manda `campo_invalido`.
// A hora vai de 00 a 23: `Date.parse` aceita `T24:00:00Z` e o transforma em 00:00 do dia seguinte, deslocando o período em silêncio.
const INSTANTE_ISO_8601 = /^\d{4}-\d{2}-\d{2}[Tt]([01]\d|2[0-3]):\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2})$/;

function instanteValido(valor: unknown): valor is string {
  if (typeof valor !== "string" || !INSTANTE_ISO_8601.test(valor) || isNaN(Date.parse(valor))) return false;
  // `Date.parse` aceita dia inexistente (2026-02-30 vira 2 de março): a data tem de voltar igual.
  const [ano, mes, dia] = valor.slice(0, 10).split("-").map(Number);
  const civil = new Date(Date.UTC(ano, mes - 1, dia));
  return civil.getUTCFullYear() === ano && civil.getUTCMonth() === mes - 1 && civil.getUTCDate() === dia;
}

export function handler(req: Request, deps?: HandlerDeps): Promise<Response> {
  return comCors(req, deps?.origensCors, () => tratar(req, deps));
}

async function tratar(req: Request, deps?: HandlerDeps): Promise<Response> {
  if (req.method !== "POST") {
    return erro(405, "metodo_nao_permitido");
  }

  const autorizacao = req.headers.get("Authorization") ?? "";
  if (!validarFormatoBearer(autorizacao)) {
    return erro(401, "nao_autenticado");
  }

  let corpo: {
    de?: unknown;
    ate?: unknown;
    formato?: unknown;
    estabelecimento_id?: unknown;
  };

  try {
    corpo = await req.json();
  } catch {
    return erro(422, "campo_obrigatorio", "formato");
  }

  if (typeof corpo !== "object" || corpo === null) {
    return erro(422, "campo_obrigatorio", "formato");
  }

  // 1. Validação do campo 'formato' (obrigatório, RN17, 0.2.37)
  if (corpo.formato === undefined || corpo.formato === null || (typeof corpo.formato === "string" && !corpo.formato.trim())) {
    return erro(422, "campo_obrigatorio", "formato");
  }
  if (corpo.formato !== "csv" && corpo.formato !== "pdf") {
    return erro(422, "campo_invalido", "formato");
  }

  // 2. Resolução de 'de' e 'ate' (opcionais: default dos últimos 15 dias, 0.2.37)
  const agora = deps?.agoraFn ? deps.agoraFn() : new Date();
  let deStr: string;
  let ateStr: string;

  if (corpo.ate !== undefined && corpo.ate !== null && !(typeof corpo.ate === "string" && !corpo.ate.trim())) {
    if (!instanteValido(corpo.ate)) {
      return erro(422, "campo_invalido", "ate");
    }
    ateStr = corpo.ate;
  } else {
    ateStr = agora.toISOString();
  }

  if (corpo.de !== undefined && corpo.de !== null && !(typeof corpo.de === "string" && !corpo.de.trim())) {
    if (!instanteValido(corpo.de)) {
      return erro(422, "campo_invalido", "de");
    }
    deStr = corpo.de;
  } else {
    const dataAte = new Date(ateStr);
    const dataDe15Dias = new Date(dataAte.getTime() - 15 * 24 * 60 * 60 * 1000);
    deStr = dataDe15Dias.toISOString();
  }

  const deTimestamp = new Date(deStr).getTime();
  const ateTimestamp = new Date(ateStr).getTime();

  // 3. Validação do intervalo de datas (de <= ate)
  if (deTimestamp > ateTimestamp) {
    return erro(422, "campo_invalido", "de");
  }

  // 4. Janela máxima: até 31 dias de 24 horas, para um mês inteiro sempre caber (pd7zOS5P)
  const limite31DiasMs = 31 * 24 * 60 * 60 * 1000;
  if (ateTimestamp - deTimestamp > limite31DiasMs) {
    return erro(422, "intervalo_maximo_excedido");
  }

  // 5. Validação de 'estabelecimento_id' quando fornecido
  let estabId: string | null = null;
  if (corpo.estabelecimento_id !== undefined && corpo.estabelecimento_id !== null) {
    if (
      typeof corpo.estabelecimento_id !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(corpo.estabelecimento_id)
    ) {
      return erro(422, "campo_invalido", "estabelecimento_id");
    }
    estabId = corpo.estabelecimento_id;
  }

  const fetchFn = deps?.fetchFn ?? fetch;
  const origem = obterVariavel("SUPABASE_URL", deps?.supabaseUrl);
  const anon = obterVariavel("SUPABASE_ANON_KEY", deps?.anonKey);

  // 6. Autenticação e validação do token no Supabase Auth
  let usuarioRes: Response;
  try {
    usuarioRes = await fetchFn(`${origem}/auth/v1/user`, {
      headers: {
        apikey: anon,
        Authorization: autorizacao,
        "Content-Type": "application/json",
      },
    });
  } catch {
    // Auth inalcançável não é token inválido: 401 desloga a pessoa, 502 pede para tentar de novo.
    console.error("exportar-turnos: Auth inalcancavel");
    return erro(502, "erro_interno");
  }

  if (usuarioRes.status >= 500) {
    console.error("exportar-turnos: Auth indisponivel");
    return erro(502, "erro_interno");
  }
  if (!usuarioRes.ok) {
    return erro(401, "nao_autenticado");
  }

  const usuario = (await usuarioRes.json()) as { id?: unknown };
  if (typeof usuario.id !== "string") {
    return erro(401, "nao_autenticado");
  }

  const sqlClient = criarSqlClient(deps);

  // 7. Consulta no banco de dados
  let turnos: TurnoExportacao[];
  try {
    turnos = await sqlClient.turnosExportacao(usuario.id, deStr, ateStr, estabId);
  } catch (err: unknown) {
    return tratarErroBanco(err);
  }

  // 8. Período sem turnos devolve 204 sem arquivo (UC13 1a)
  if (!turnos || turnos.length === 0) {
    return new Response(null, {
      status: 204,
      headers: {
        "Cache-Control": "no-store",
      },
    });
  }

  // 9. Devolve arquivo no corpo da resposta
  if (corpo.formato === "csv") {
    const csvContent = gerarCsv(turnos);
    return new Response(csvContent, {
      status: 200,
      headers: {
        "Content-Type": "text/csv; charset=utf-8",
        "Content-Disposition": 'attachment; filename="turnos.csv"',
        "Cache-Control": "no-store",
      },
    });
  } else {
    const gerarPdfFn = deps?.gerarPdfFn ?? gerarPdf;
    let pdfBytes: Uint8Array;
    try {
      pdfBytes = await gerarPdfFn(turnos, deStr, ateStr);
    } catch (_err) {
      console.error("exportar-turnos: erro interno ao gerar pdf");
      return erro(500, "erro_interno");
    }
    return new Response(pdfBytes as unknown as BodyInit, {
      status: 200,
      headers: {
        "Content-Type": "application/pdf",
        "Content-Disposition": 'attachment; filename="turnos.pdf"',
        "Cache-Control": "no-store",
      },
    });
  }
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => await handler(req));
}
