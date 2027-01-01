// Cliente HTTP do Asaas (pagamento no app, PR-07). DESLIGADO: nenhuma função o importa ainda.
//
// O que ele garante:
// - Sem configuração explícita e coerente, não existe cliente. O erro sai antes da rede.
// - Uma intenção faz no máximo um POST por cliente. Resposta incerta leva a consulta, nunca a outro POST.
//   A memória entre execuções é de quem chama (a outbox do PR-08): este módulo não grava nada.
// - Recusa definitiva, resultado incerto e pedido não enviado são tipos diferentes.
// - Dinheiro entra e sai em centavos inteiros. Reais só existem no corpo HTTP.
// - Nada é escrito em log, e texto vindo do Asaas não sai daqui: ele pode trazer nome e documento.
//
// O que ele NÃO decide: quando estornar, quando liberar a garantia e quanto cabe a cada parte.

export type AmbienteAsaas = "sandbox" | "producao";
/** `emissora` cria e estorna a cobrança e consulta a garantia; `principal` encerra a garantia. */
export type ContaAsaas = "emissora" | "principal";

const AMBIENTES: Record<AmbienteAsaas, { base: string; prefixo: string }> = {
  sandbox: { base: "https://api-sandbox.asaas.com/v3/", prefixo: "$aact_hmlg_" },
  producao: { base: "https://api.asaas.com/v3/", prefixo: "$aact_prod_" },
};

export const TIMEOUT_LEITURA_MS = 10_000;
// Desistir cedo de um POST só aumenta os resultados incertos.
export const TIMEOUT_ESCRITA_MS = 30_000;
const PAGINA_EXTRATO = 100;
const MAX_PAGINAS_EXTRATO = 50;

/** Configuração ausente ou incoerente. A mensagem diz o nome da variável, nunca o valor. */
export class ErroAsaasDesligado extends Error {
  override name = "ErroAsaasDesligado";
}
/** Entrada inválida de quem chama, barrada antes da rede. */
export class ErroEntradaAsaas extends Error {
  override name = "ErroEntradaAsaas";
}

export type MotivoRecusa = "saldo_insuficiente" | "sem_permissao" | "nao_encontrado" | "outro";
export interface Recusado {
  tipo: "recusado";
  http: number;
  motivo: MotivoRecusa;
  codigos: string[];
}
export interface Indisponivel {
  tipo: "indisponivel";
  motivo: "rede" | "tempo" | "resposta";
  http: number | null;
}
export type Leitura<T> = { tipo: "ok"; valor: T } | Recusado | Indisponivel;

/**
 * - `aceito`: o Asaas registrou o pedido. NÃO quer dizer concluído; veja o estado do que voltou.
 * - `recusado`: resposta definitiva, nada foi criado.
 * - `incerto`: o POST saiu e não há prova do efeito. Consultar depois; nunca repetir.
 * - `nao_enviado`: nenhum POST saiu.
 * - `conferencia`: o que existe no Asaas não bate com o pedido. Precisa de uma pessoa.
 */
export type Escrita<T> =
  | { tipo: "aceito"; valor: T }
  | Recusado
  | { tipo: "incerto"; motivo: Indisponivel["motivo"]; http: number | null }
  | { tipo: "nao_enviado"; motivo: "consulta_falhou" | "sem_garantia" }
  | { tipo: "conferencia"; motivo: "duplicada" | "divergente" | "estornos_mudaram" };

const ESTADOS_COBRANCA = [
  "PENDING",
  "RECEIVED",
  "CONFIRMED",
  "OVERDUE",
  "REFUNDED",
  "RECEIVED_IN_CASH",
  "REFUND_REQUESTED",
  "REFUND_IN_PROGRESS",
  "CHARGEBACK_REQUESTED",
  "CHARGEBACK_DISPUTE",
  "AWAITING_CHARGEBACK_REVERSAL",
  "DUNNING_REQUESTED",
  "DUNNING_RECEIVED",
  "AWAITING_RISK_ANALYSIS",
] as const;
const ESTADOS_SPLIT = [
  "PENDING",
  "PROCESSING",
  "PROCESSING_REFUND",
  "AWAITING_CREDIT",
  "CANCELLED",
  "DONE",
  "REFUNDED",
  "BLOCKED_BY_VALUE_DIVERGENCE",
] as const;
const ESTADOS_GARANTIA = ["ACTIVE", "DONE"] as const;
// Visto no sandbox em 21/12/2026: o estorno foi aceito, os saldos já tinham mudado e ele seguia
// AWAITING_CRITICAL_ACTION_AUTHORIZATION. Tratar isso como concluído avisaria a Casa antes da hora.
const ESTADOS_ESTORNO = {
  PENDING: "em_processamento",
  AWAITING_CRITICAL_ACTION_AUTHORIZATION: "aguardando_autorizacao",
  AWAITING_CUSTOMER_EXTERNAL_AUTHORIZATION: "aguardando_cliente",
  CANCELLED: "cancelado",
  DONE: "concluido",
} as const;

/** Estado novo do Asaas vira `desconhecido`, para ninguém o confundir com um conhecido. */
type Ou<T extends readonly string[]> = T[number] | "desconhecido";
export type EstadoEstorno = (typeof ESTADOS_ESTORNO)[keyof typeof ESTADOS_ESTORNO] | "desconhecido";

export interface Estorno {
  estado: EstadoEstorno;
  valorCentavos: number;
  /** O split só voltou quando `concluido` é verdadeiro; aparecer na lista não basta. */
  splits: { splitId: string; valorCentavos: number; concluido: boolean }[];
}
export interface Cobranca {
  id: string;
  referencia: string | null;
  clienteId: string;
  billingType: string;
  venceEm: string;
  /** Vencimento na criação. Igual a `venceEm` quando o Asaas não o devolve à parte. */
  venciaEm: string;
  /** Número da fatura: a única ligação entre a cobrança e o bloqueio da garantia no extrato. */
  fatura: string | null;
  /** Data ou data/hora de pagamento informada pelo provedor (`clientPaymentDate` ou `paymentDate`), sem inventar hora. */
  pagoEm: string | null;
  estado: Ou<typeof ESTADOS_COBRANCA>;
  removida: boolean;
  valorCentavos: number;
  liquidoCentavos: number | null;
  splits: { id: string; carteiraId: string; estado: Ou<typeof ESTADOS_SPLIT>; valorCentavos: number | null }[];
  estornos: Estorno[];
}
export interface Garantia {
  id: string;
  estado: Ou<typeof ESTADOS_GARANTIA>;
  venceEm: string | null;
  encerradaEm: string | null;
  motivo: string | null;
}
export interface LinhaExtrato {
  id: string;
  tipo: string;
  valorCentavos: number;
  data: string | null;
  cobrancaId: string | null;
  splitId: string | null;
  fatura: string | null;
}

export interface NovaCobranca {
  /** Identidade da intenção. Uma referência, uma cobrança. */
  referencia: string;
  clienteId: string;
  valorCentavos: number;
  /** AAAA-MM-DD */
  vencimento: string;
  splits: { carteiraId: string; valorCentavos: number }[];
}
export interface NovoEstorno {
  cobrancaId: string;
  valorCentavos: number;
  /** Quanto sai de cada split, pelo id do split (não pela carteira). O restante sai da emissora. */
  splits: { splitId: string; valorCentavos: number }[];
  /** Quantos estornos quem chama já conhece. Se o Asaas tiver outro número, nada é enviado. */
  estornosConhecidos: number;
}

export interface DepsAsaas {
  fetch?: typeof fetch;
}
type Objeto = Record<string, unknown>;
type Bruta = { http: number; corpo: unknown } | Indisponivel;

class RespostaIlegivel extends Error {}
const ilegivel = (): never => {
  throw new RespostaIlegivel();
};

export function centavosParaReais(centavos: number): number {
  if (!Number.isSafeInteger(centavos) || centavos <= 0) {
    throw new ErroEntradaAsaas("valor precisa ser um inteiro positivo de centavos");
  }
  return centavos / 100;
}
/** Aceita negativo, porque o extrato tem débito. Recusa fração de centavo em vez de arredondar. */
export function reaisParaCentavos(reais: unknown): number | null {
  if (typeof reais !== "number" || !Number.isFinite(reais)) return null;
  const centavos = Math.round(reais * 100);
  if (!Number.isSafeInteger(centavos) || Math.abs(reais * 100 - centavos) > 1e-4) return null;
  return centavos === 0 ? 0 : centavos;
}

const obj = (
  v: unknown,
): Objeto => (v !== null && typeof v === "object" && !Array.isArray(v) ? v as Objeto : ilegivel());
const texto = (v: unknown): string => (typeof v === "string" && v !== "" ? v : ilegivel());
const textoOuNulo = (v: unknown): string | null => (v === null || v === undefined || v === "" ? null : texto(v));
const dinheiro = (v: unknown): number => reaisParaCentavos(v) ?? ilegivel();
const dinheiroOuNulo = (v: unknown): number | null => (v === null || v === undefined ? null : dinheiro(v));
const lista = (v: unknown): unknown[] => (v === null || v === undefined ? [] : Array.isArray(v) ? v : ilegivel());
const listaObrigatoria = (v: unknown): unknown[] => (Array.isArray(v) ? v : ilegivel());
function estado<T extends readonly string[]>(v: unknown, conhecidos: T): Ou<T> {
  const t = texto(v);
  return conhecidos.includes(t) ? t as T[number] : "desconhecido";
}

function lerEstorno(v: unknown): Estorno {
  const o = obj(v), bruto = texto(o.status);
  return {
    estado: Object.hasOwn(ESTADOS_ESTORNO, bruto)
      ? ESTADOS_ESTORNO[bruto as keyof typeof ESTADOS_ESTORNO]
      : "desconhecido",
    valorCentavos: dinheiro(o.value),
    splits: lista(o.refundedSplits).map(obj).map((s) => ({
      splitId: texto(s.id),
      valorCentavos: dinheiro(s.value),
      concluido: s.done === true,
    })),
  };
}
function lerPagoEm(o: Objeto): string | null {
  const cliente = textoOuNulo(o.clientPaymentDate);
  const provedor = textoOuNulo(o.paymentDate);
  const temHora = (s: string | null) => s !== null && /[T ]\d{2}:\d{2}/.test(s);
  if (temHora(cliente)) return cliente;
  if (temHora(provedor)) return provedor;
  return cliente ?? provedor;
}
function lerCobranca(v: unknown): Cobranca {
  const o = obj(v);
  return {
    id: texto(o.id),
    referencia: textoOuNulo(o.externalReference),
    clienteId: texto(o.customer),
    billingType: texto(o.billingType),
    venceEm: texto(o.dueDate),
    venciaEm: textoOuNulo(o.originalDueDate) ?? texto(o.dueDate),
    fatura: textoOuNulo(typeof o.invoiceNumber === "number" ? String(o.invoiceNumber) : o.invoiceNumber),
    pagoEm: lerPagoEm(o),
    estado: estado(o.status, ESTADOS_COBRANCA),
    removida: o.deleted === true,
    valorCentavos: dinheiro(o.value),
    liquidoCentavos: dinheiroOuNulo(o.netValue),
    splits: lista(o.split).map(obj).map((s) => ({
      id: texto(s.id),
      carteiraId: texto(s.walletId),
      estado: estado(s.status, ESTADOS_SPLIT),
      valorCentavos: dinheiroOuNulo(s.totalValue ?? s.fixedValue),
    })),
    estornos: lista(o.refunds).map(lerEstorno),
  };
}
function lerGarantia(v: unknown): Garantia {
  const o = obj(v);
  return {
    id: texto(o.id),
    estado: estado(o.status, ESTADOS_GARANTIA),
    venceEm: textoOuNulo(o.expirationDate),
    encerradaEm: textoOuNulo(o.finishDate),
    motivo: textoOuNulo(o.finishReason),
  };
}
function lerLinha(v: unknown): LinhaExtrato {
  const o = obj(v);
  return {
    id: texto(o.id),
    tipo: texto(o.type),
    valorCentavos: dinheiro(o.value),
    data: textoOuNulo(o.date),
    cobrancaId: textoOuNulo(o.paymentId),
    splitId: textoOuNulo(o.splitId),
    // PAYMENT_CUSTODY_BLOCK vem sem paymentId nem splitId: a fatura só aparece na descrição.
    fatura: typeof o.description === "string" ? /fatura nr\. (\d+)/.exec(o.description)?.[1] ?? null : null,
  };
}

function exigirId(v: string, campo: string): string {
  // O id entra no caminho da URL: barra, ponto e "?" mudariam a rota chamada.
  if (typeof v !== "string" || !/^[A-Za-z0-9_-]{1,64}$/.test(v)) throw new ErroEntradaAsaas(`${campo} inválido`);
  return v;
}
function exigirData(v: string, campo: string): string {
  const d = /^\d{4}-\d{2}-\d{2}$/.test(v) ? new Date(v + "T00:00:00Z") : null;
  if (!d || Number.isNaN(d.getTime()) || d.toISOString().slice(0, 10) !== v) {
    throw new ErroEntradaAsaas(`${campo} inválida`);
  }
  return v;
}
function exigirSplits(splits: { valorCentavos: number }[], ids: string[], total: number) {
  const soma = splits.reduce((t, s) => t + Math.round(centavosParaReais(s.valorCentavos) * 100), 0);
  if (soma > total) throw new ErroEntradaAsaas("splits somam mais que o valor");
  if (new Set(ids).size !== ids.length) throw new ErroEntradaAsaas("split repetido");
}

/** Texto comparável do corpo do pedido. A ordem dos splits não muda o pedido. */
function descrever(corpo: Objeto, splits: Objeto[] = []): string {
  return JSON.stringify([{ ...corpo, split: null, splitRefunds: null }, splits.map((s) => JSON.stringify(s)).sort()]);
}
function recusa(http: number, corpo: unknown): Recusado {
  const erros = corpo !== null && typeof corpo === "object" && Array.isArray((corpo as Objeto).errors)
    ? (corpo as Objeto).errors as Objeto[]
    : [];
  const codigos = erros.map((e) => e?.code).filter((c): c is string =>
    typeof c === "string" && /^[A-Za-z][A-Za-z_.]{0,63}$/.test(c)
  );
  // O Asaas usa códigos genéricos (invalid_object, invalid_action) para falta de saldo; só o texto distingue.
  const semSaldo = erros.some((e) =>
    typeof e?.description === "string" && /saldo insuficiente|não há saldo suficiente/i.test(e.description)
  );
  const motivo = semSaldo
    ? "saldo_insuficiente"
    : http === 401 || http === 403
    ? "sem_permissao"
    : http === 404
    ? "nao_encontrado"
    : "outro";
  return { tipo: "recusado", http, motivo, codigos };
}
// Só estes provam que nada foi criado. 408, 409, 429, 3xx e 5xx num POST ficam incertos.
const HTTP_RECUSA = new Set([400, 401, 403, 404, 422]);

interface Intencao<T> {
  /** Os dados do pedido. A mesma intenção com outros dados não pode receber o resultado da primeira. */
  pedido: string;
  execucao: Promise<Escrita<T>>;
  conferir: (corpo: unknown) => Promise<Escrita<T> | null>;
}
interface Config {
  base: string;
  chaves: Record<ContaAsaas, string>;
}
/**
 * `ler` é obrigatório: não há leitura implícita do ambiente. Variáveis: ASAAS_LIGADO ("sim"),
 * ASAAS_AMBIENTE ("sandbox" ou "producao"), ASAAS_CHAVE_EMISSORA e ASAAS_CHAVE_PRINCIPAL.
 */
function configurar(ler: (nome: string) => string | undefined): Config {
  if (ler("ASAAS_LIGADO") !== "sim") throw new ErroAsaasDesligado("ASAAS_LIGADO não está ligado");
  const nome = ler("ASAAS_AMBIENTE");
  if (nome !== "sandbox" && nome !== "producao") throw new ErroAsaasDesligado("ASAAS_AMBIENTE ausente ou inválido");
  const { base, prefixo } = AMBIENTES[nome];
  const chave = (variavel: string) => {
    const v = ler(variavel);
    // Chave de um ambiente no host do outro é erro de configuração, não algo para o Asaas recusar.
    if (!v || !v.startsWith(prefixo) || v.length === prefixo.length || !/^[\x21-\x7e]+$/.test(v)) {
      throw new ErroAsaasDesligado(`${variavel} ausente ou de outro ambiente`);
    }
    return v;
  };
  return { base, chaves: { emissora: chave("ASAAS_CHAVE_EMISSORA"), principal: chave("ASAAS_CHAVE_PRINCIPAL") } };
}

export type ClienteAsaas = ReturnType<typeof criarClienteAsaas>;

export function criarClienteAsaas(ler: (nome: string) => string | undefined, deps: DepsAsaas = {}) {
  const { base, chaves } = configurar(ler);
  const buscar = deps.fetch ?? fetch;
  const intencoes = new Map<string, Intencao<unknown>>();

  async function chamar(conta: ContaAsaas, metodo: "GET" | "POST", rota: string, corpo?: Objeto): Promise<Bruta> {
    let http: number | null = null;
    try {
      const r = await buscar(base + rota, {
        method: metodo,
        // Seguir um redirecionamento levaria a chave para outro endereço.
        redirect: "manual",
        signal: AbortSignal.timeout(metodo === "POST" ? TIMEOUT_ESCRITA_MS : TIMEOUT_LEITURA_MS),
        headers: {
          access_token: chaves[conta],
          accept: "application/json",
          "user-agent": "Frila",
          ...(corpo ? { "content-type": "application/json" } : {}),
        },
        body: corpo ? JSON.stringify(corpo) : undefined,
      });
      http = r.status;
      const t = await r.text();
      let lido: unknown = null;
      try {
        lido = JSON.parse(t);
      } catch {
        if (r.ok) return { tipo: "indisponivel", motivo: "resposta", http };
      }
      return { http, corpo: lido };
    } catch (e) {
      // A mensagem do erro pode trazer a URL; só a categoria sai.
      return {
        tipo: "indisponivel",
        motivo: e instanceof DOMException && e.name === "TimeoutError" ? "tempo" : "rede",
        http,
      };
    }
  }

  async function consultar<T>(conta: ContaAsaas, rota: string, converter: (corpo: unknown) => T): Promise<Leitura<T>> {
    const r = await chamar(conta, "GET", rota);
    if ("tipo" in r) return r;
    if (r.http === 200) {
      try {
        return { tipo: "ok", valor: converter(r.corpo) };
      } catch (e) {
        if (!(e instanceof RespostaIlegivel)) throw e;
        return { tipo: "indisponivel", motivo: "resposta", http: 200 };
      }
    }
    return HTTP_RECUSA.has(r.http)
      ? recusa(r.http, r.corpo)
      : { tipo: "indisponivel", motivo: "resposta", http: r.http };
  }

  /**
   * O único caminho de POST. `antes` pode encerrar sem enviar; `conferir` procura o efeito por GET e
   * devolve `null` quando ele ainda não aparece, o que não prova que o POST falhou.
   *
   * Erro antes do envio sobe e libera a intenção. Depois do envio nada sobe nem libera: qualquer
   * defeito vira `incerto`, porque soltar a intenção deixaria a próxima chamada enviar outro POST.
   */
  function escrever<T>(
    intencao: string,
    pedido: string,
    p: {
      antes: () => Promise<Escrita<T> | null>;
      enviar: () => Promise<Bruta>;
      conferir: (corpo: unknown) => Promise<Escrita<T> | null>;
    },
  ): Promise<Escrita<T>> {
    const conferir = async (corpo: unknown): Promise<Escrita<T> | null> => {
      try {
        return await p.conferir(corpo);
      } catch {
        return null;
      }
    };
    const anterior = intencoes.get(intencao) as Intencao<T> | undefined;
    // A reconsulta usa o `conferir` da primeira chamada: só ele sabe o que existia antes do envio.
    if (anterior && anterior.pedido !== pedido) return Promise.resolve({ tipo: "conferencia", motivo: "divergente" });
    if (anterior) {
      return anterior.execucao.then(async (r) => (r.tipo === "incerto" ? await anterior.conferir(null) ?? r : r));
    }
    const execucao = (async (): Promise<Escrita<T>> => {
      const pronto = await p.antes();
      if (pronto) return pronto;
      const r = await p.enviar();
      if (!("tipo" in r) && HTTP_RECUSA.has(r.http)) return recusa(r.http, r.corpo);
      const respondeu = !("tipo" in r) && r.http >= 200 && r.http < 300;
      return await conferir(respondeu ? r.corpo : null) ??
        { tipo: "incerto", motivo: "tipo" in r ? r.motivo : "resposta", http: r.http };
    })();
    intencoes.set(intencao, { pedido, execucao, conferir } as Intencao<unknown>);
    // Só rejeita ou volta `nao_enviado` quem não chegou a enviar: a intenção fica livre.
    const soltar = () => intencoes.delete(intencao);
    execucao.then((r) => r.tipo === "nao_enviado" && soltar(), soltar);
    return execucao;
  }
  function converterOuNulo<T>(corpo: unknown, f: (v: unknown) => T): T | null {
    try {
      return f(corpo);
    } catch (e) {
      if (e instanceof RespostaIlegivel) return null;
      throw e;
    }
  }

  const consultarCobranca = (id: string) =>
    consultar("emissora", `payments/${exigirId(id, "cobrancaId")}`, lerCobranca);

  /** Lista, e não uma só: mais de uma com a mesma referência é caso de conferência humana. */
  function consultarPorReferencia(referencia: string): Promise<Leitura<Cobranca[]>> {
    const ref = exigirId(referencia, "referencia");
    return consultar("emissora", `payments?externalReference=${encodeURIComponent(ref)}&limit=100`, (c) => {
      const o = obj(c);
      // Página cortada esconderia uma cobrança em dobro.
      if (o.hasMore === true) ilegivel();
      const achadas = listaObrigatoria(o.data).map(lerCobranca);
      // Se o filtro fosse ignorado, a cobrança de outra pessoa passaria por esta.
      if (achadas.some((x) => x.referencia !== ref)) ilegivel();
      return achadas;
    });
  }

  /**
   * Garantia da cobrança, com a chave da emissora. `null` é o 404 do Asaas, que não distingue
   * "sem garantia" de "cobrança inexistente".
   */
  async function consultarGarantia(cobrancaId: string): Promise<Leitura<Garantia | null>> {
    const r = await consultar("emissora", `payments/${exigirId(cobrancaId, "cobrancaId")}/escrow`, lerGarantia);
    return r.tipo === "recusado" && r.http === 404 ? { tipo: "ok", valor: null } : r;
  }

  /** Extrato inteiro do período, ou nada: um extrato parcial pareceria falta de lançamento. */
  async function consultarExtrato(conta: ContaAsaas, inicio: string, fim: string): Promise<Leitura<LinhaExtrato[]>> {
    const periodo = `startDate=${exigirData(inicio, "inicio")}&finishDate=${exigirData(fim, "fim")}`;
    const linhas = new Map<string, LinhaExtrato>();
    for (let pagina = 0; pagina < MAX_PAGINAS_EXTRATO; pagina++) {
      const r = await consultar(
        conta,
        `financialTransactions?${periodo}&limit=${PAGINA_EXTRATO}&offset=${pagina * PAGINA_EXTRATO}`,
        (c) => {
          const o = obj(c);
          return {
            linhas: listaObrigatoria(o.data).map(lerLinha),
            mais: typeof o.hasMore === "boolean" ? o.hasMore : ilegivel(),
          };
        },
      );
      if (r.tipo !== "ok") return r;
      for (const l of r.valor.linhas) linhas.set(l.id, l);
      if (!r.valor.mais) return { tipo: "ok", valor: [...linhas.values()] };
    }
    return { tipo: "indisponivel", motivo: "resposta", http: 200 };
  }

  function criarCobrancaPix(n: NovaCobranca): Promise<Escrita<Cobranca>> {
    const referencia = exigirId(n.referencia, "referencia");
    const clienteId = exigirId(n.clienteId, "clienteId");
    const valorCentavos = n.valorCentavos;
    const vencimento = exigirData(n.vencimento, "vencimento");
    const splits = n.splits.map((s) => ({
      carteiraId: exigirId(s.carteiraId, "carteiraId"),
      valorCentavos: s.valorCentavos,
    }));
    const corpo = {
      customer: clienteId,
      billingType: "PIX",
      value: centavosParaReais(valorCentavos),
      dueDate: vencimento,
      externalReference: referencia,
      split: splits.map((s) => ({
        walletId: s.carteiraId,
        fixedValue: centavosParaReais(s.valorCentavos),
      })),
    };
    exigirSplits(splits, splits.map((s) => s.carteiraId), valorCentavos);
    const bate = (c: Cobranca) =>
      c.referencia === referencia && !c.removida && c.billingType === "PIX" &&
      c.valorCentavos === valorCentavos &&
      c.clienteId === clienteId && c.venciaEm === vencimento &&
      c.splits.length === splits.length &&
      splits.every((s) => c.splits.some((x) => x.carteiraId === s.carteiraId && x.valorCentavos === s.valorCentavos));
    const julgar = (c: Cobranca): Escrita<Cobranca> =>
      bate(c) ? { tipo: "aceito", valor: c } : { tipo: "conferencia", motivo: "divergente" };
    const procurar = async (): Promise<Leitura<Escrita<Cobranca> | null>> => {
      const r = await consultarPorReferencia(referencia);
      if (r.tipo !== "ok") return r;
      const [uma, ...outras] = r.valor;
      return {
        tipo: "ok",
        valor: outras.length ? { tipo: "conferencia", motivo: "duplicada" } : uma ? julgar(uma) : null,
      };
    };
    return escrever<Cobranca>(`cobranca:${referencia}`, descrever(corpo, corpo.split), {
      antes: async () => {
        const r = await procurar();
        if (r.tipo === "ok") return r.valor;
        if (r.tipo === "recusado" && (r.http === 401 || r.http === 403)) return r;
        return { tipo: "nao_enviado", motivo: "consulta_falhou" };
      },
      enviar: () => chamar("emissora", "POST", "payments", corpo),
      conferir: async (resposta) => {
        const criada = converterOuNulo(resposta, lerCobranca);
        if (criada) return julgar(criada);
        const r = await procurar();
        return r.tipo === "ok" ? r.valor : null;
      },
    });
  }

  /**
   * Pede um estorno. O valor e o rateio são de quem chama, sempre explícitos. `aceito` traz a cobrança
   * relida: o estado de cada estorno está nela, e pode ser `aguardando_autorizacao`.
   */
  function solicitarEstorno(n: NovoEstorno): Promise<Escrita<Cobranca>> {
    const id = exigirId(n.cobrancaId, "cobrancaId");
    const estornosConhecidos = n.estornosConhecidos;
    const valorCentavos = n.valorCentavos;
    const splits = n.splits.map((s) => ({
      splitId: exigirId(s.splitId, "splitId"),
      valorCentavos: s.valorCentavos,
    }));
    if (!Number.isSafeInteger(estornosConhecidos) || estornosConhecidos < 0) {
      throw new ErroEntradaAsaas("estornosConhecidos inválido");
    }
    const corpo = {
      value: centavosParaReais(valorCentavos),
      ...(splits.length
        ? {
          splitRefunds: splits.map((s) => ({
            id: s.splitId,
            value: centavosParaReais(s.valorCentavos),
          })),
        }
        : {}),
    };
    exigirSplits(splits, splits.map((s) => s.splitId), valorCentavos);
    const assinaturaEstorno = (e: Estorno) =>
      JSON.stringify([
        e.valorCentavos,
        e.splits.map((s): [string, number] => [s.splitId, s.valorCentavos]).sort(([a], [b]) => a.localeCompare(b)),
      ]);
    const estornoBate = (e: Estorno) =>
      e.valorCentavos === valorCentavos &&
      e.splits.length === splits.length &&
      splits.every((s) => e.splits.some((x) => x.splitId === s.splitId && x.valorCentavos === s.valorCentavos));
    let assinaturasAntes: string[] = [];
    // O Asaas não dá identificador ao estorno: exige que os anteriores sigam na mesma ordem com mesmo valor e splits
    // e que o único registro novo no fim corresponda exatamente ao pedido. Qualquer divergência ou reordenação vai
    // para conferência e bloqueia novo POST.
    const julgar = (c: Cobranca): Escrita<Cobranca> | null => {
      if (c.id !== id) return { tipo: "conferencia", motivo: "divergente" };
      if (c.estornos.length === estornosConhecidos) return null;
      if (c.estornos.length !== estornosConhecidos + 1) return { tipo: "conferencia", motivo: "estornos_mudaram" };
      const anterioresIntactos = assinaturasAntes.every((a, i) => assinaturaEstorno(c.estornos[i]) === a);
      const novo = c.estornos[estornosConhecidos];
      return anterioresIntactos && estornoBate(novo)
        ? { tipo: "aceito", valor: c }
        : { tipo: "conferencia", motivo: "estornos_mudaram" };
    };
    return escrever<Cobranca>(`estorno:${id}:${estornosConhecidos}`, descrever(corpo, corpo.splitRefunds), {
      antes: async () => {
        const r = await consultarCobranca(id);
        if (r.tipo !== "ok") return { tipo: "nao_enviado", motivo: "consulta_falhou" };
        if (r.valor.id !== id) return { tipo: "conferencia", motivo: "divergente" };
        if (r.valor.estornos.length !== estornosConhecidos) {
          return { tipo: "conferencia", motivo: "estornos_mudaram" };
        }
        assinaturasAntes = r.valor.estornos.map(assinaturaEstorno);
        return null;
      },
      enviar: () => chamar("emissora", "POST", `payments/${id}/refund`, corpo),
      conferir: async (resposta) => {
        const daResposta = converterOuNulo(resposta, lerCobranca);
        const julgada = daResposta && julgar(daResposta);
        if (julgada) return julgada;
        const r = await consultarCobranca(id);
        return r.tipo === "ok" ? julgar(r.valor) : null;
      },
    });
  }

  /**
   * Encerra a garantia com a chave da conta principal; a consulta usa a da emissora. O valor fica livre
   * para o profissional. Garantia já encerrada volta como `aceito`, com o motivo, sem novo POST.
   */
  function encerrarGarantia(cobrancaId: string): Promise<Escrita<Garantia>> {
    const id = exigirId(cobrancaId, "cobrancaId");
    let garantiaId = "";
    return escrever<Garantia>(`garantia:${id}`, "", {
      antes: async () => {
        const r = await consultarGarantia(id);
        if (r.tipo !== "ok" || r.valor?.estado === "desconhecido") {
          return { tipo: "nao_enviado", motivo: "consulta_falhou" };
        }
        if (!r.valor) return { tipo: "nao_enviado", motivo: "sem_garantia" };
        garantiaId = r.valor.id;
        return r.valor.estado === "DONE" ? { tipo: "aceito", valor: r.valor } : null;
      },
      enviar: () => chamar("principal", "POST", `escrow/${exigirId(garantiaId, "garantiaId")}/finish`, {}),
      // A resposta do finish é a cobrança, não a garantia: a prova vem sempre da consulta.
      conferir: async () => {
        const r = await consultarGarantia(id);
        return r.tipo === "ok" && r.valor?.id === garantiaId && r.valor.estado === "DONE"
          ? { tipo: "aceito", valor: r.valor }
          : null;
      },
    });
  }

  return {
    consultarCobranca,
    consultarPorReferencia,
    consultarGarantia,
    consultarExtrato,
    criarCobrancaPix,
    solicitarEstorno,
    encerrarGarantia,
  };
}
