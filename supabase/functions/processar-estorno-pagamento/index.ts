// Edge Function processar-estorno-pagamento (PR-08b).
// DESLIGADA por padrão: sem ASAAS_LIGADO="sim" e configuração válida, zero chamadas externas.
// NÃO depende da geração ligada no banco: devolver dinheiro continua com ela desligada.
//
// Regras:
// 1. O pedido já está gravado no Postgres antes de qualquer HTTP; nada aqui decide estornar.
// 2. `enviar` faz no máximo um POST. `consultar` nunca faz POST.
// 3. Aceito não é concluído: só o estado que o Asaas informar do estorno conclui.
// 4. 401/403 para a rodada na primeira resposta; três falhas seguidas do provedor também.
// 5. Antes de cada envio lê o saldo livre da emissora; sem leitura boa, não envia.
// 6. Uma vez por rodada, antes do primeiro saldo, confere que a chave é da emissora: a carteira que ela
//    devolve tem de ser a de ASAAS_CARTEIRA_EMISSORA_ID. O saldo não diz de qual conta é.
// 7. Protegida por x-agendador-secret; nada de dado pessoal em log ou resposta (RN15).

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import { type ClienteAsaas, type Cobranca, criarClienteAsaas, ErroAsaasDesligado } from "../_compartilhado/asaas.ts";

export const LIMITE_PEDIDOS = 10;
export const FALHAS_QUE_PARAM = 3;

export type ResultadoEstorno =
  | "concluido"
  | "aguardando_autorizacao"
  | "em_processamento"
  | "estado_desconhecido"
  | "cancelado"
  | "ausente"
  | "incerto"
  | "nao_enviado"
  | "saldo_insuficiente"
  | "recusado"
  | "credencial_recusada"
  | "credencial_na_conferencia"
  | "revisao_sem_envio"
  | "revisao_manual";

export interface PedidoEstorno {
  pedido_id: string;
  acao: "enviar" | "consultar";
  provedor_cobranca_id: string;
  carteira_destino_id: string;
  valor_centavos: number;
  repasse_centavos: number;
  estornos_conhecidos: number;
  concluidos_mesmo_valor: number;
  cancelados_mesmo_valor: number;
  /** Pix recebido sem turno: a releitura antes do envio exige cobrança paga, inteira e sem disputa. */
  automatico?: boolean;
}

export interface Conclusao {
  resultado: ResultadoEstorno;
  http?: number | null;
  motivo?: string | null;
  /** O provedor não respondeu direito. Conta para parar a rodada. */
  falhaProvedor?: boolean;
  /** Problema só daquela cobrança: não conta para parar a rodada nem zera a contagem. */
  neutro?: boolean;
}

export type SituacaoEnvio =
  | "ler_saldo"
  | "sem_envio"
  | "estorno_desligado"
  | "sem_limite_configurado"
  | "outra_conta"
  | "lugar_ocupado";

export interface SqlClient {
  /** Transforma uma devolução registrada pelo cancelamento em pedido; falso quando não há o que fazer. */
  processarDevolucao: () => Promise<boolean>;
  /** Só consultas da emissora informada (A10). */
  reivindicar: (conta: string) => Promise<PedidoEstorno | null>;
  situacaoEnvio: (conta: string) => Promise<SituacaoEnvio>;
  reivindicarEnvio: (conta: string, saldoCentavos: number) => Promise<PedidoEstorno | null>;
  /** Episódio de credencial por emissora: `http` liga e alerta 1x; `null` encerra o episódio. */
  recusarCredencial: (conta: string, http: number | null) => Promise<void>;
  /** Alerta gravado quando a conta não confere; `null` encerra o episódio. */
  anotarCarteira: (conta: string, motivo: string | null) => Promise<void>;
  concluir: (pedidoId: string, conclusao: Conclusao) => Promise<void>;
}

export interface Dependencias {
  agendadorSecret?: string;
  lerEnv?: (nome: string) => string | undefined;
  sqlClient?: SqlClient;
  fetch?: typeof fetch;
}

/**
 * O Asaas não dá identificador ao estorno. O nosso é o que sobra depois de descontar os já conhecidos:
 * precisa haver exatamente um a mais na cobrança, e com o nosso valor.
 */
export function julgarEstornos(c: Cobranca, p: PedidoEstorno): Conclusao {
  if (c.estornos.length === p.estornos_conhecidos) {
    return { resultado: "ausente", http: 200 };
  }
  const iguais = c.estornos.filter((e) => e.valorCentavos === p.valor_centavos);
  if (
    c.estornos.length !== p.estornos_conhecidos + 1 ||
    iguais.length !== p.concluidos_mesmo_valor + p.cancelados_mesmo_valor + 1
  ) {
    return {
      resultado: "revisao_manual",
      http: 200,
      motivo: "estornos_mudaram",
    };
  }
  const concluidos = iguais.filter((e) => e.estado === "concluido").length;
  const cancelados = iguais.filter((e) => e.estado === "cancelado").length;
  if (concluidos === p.concluidos_mesmo_valor + 1) {
    return { resultado: "concluido", http: 200 };
  }
  if (cancelados === p.cancelados_mesmo_valor + 1) {
    return { resultado: "cancelado", http: 200 };
  }
  const aberto = iguais.find((e) => e.estado !== "concluido" && e.estado !== "cancelado");
  if (
    !aberto || concluidos !== p.concluidos_mesmo_valor ||
    cancelados !== p.cancelados_mesmo_valor
  ) {
    return {
      resultado: "revisao_manual",
      http: 200,
      motivo: "estornos_mudaram",
    };
  }
  if (
    aberto.estado === "aguardando_autorizacao" ||
    aberto.estado === "aguardando_cliente"
  ) {
    return { resultado: "aguardando_autorizacao", http: 200 };
  }
  return {
    resultado: aberto.estado === "em_processamento" ? "em_processamento" : "estado_desconhecido",
    http: 200,
  };
}

const credencial = (http: number | null) => http === 401 || http === 403;
const falhaDoProvedor = (http: number | null) => http === null || http === 429 || http >= 500;

export async function processarUmEstorno(
  p: PedidoEstorno,
  asaas: ClienteAsaas,
): Promise<Conclusao> {
  // Divergência antes do POST não pode segurar o lugar da emissora.
  const semEnvio = p.acao === "enviar" ? "revisao_sem_envio" : "revisao_manual";
  const leitura = await asaas.consultarCobranca(p.provedor_cobranca_id);
  if (leitura.tipo !== "ok") {
    if (credencial(leitura.http)) {
      return { resultado: "credencial_recusada", http: leitura.http };
    }
    if (leitura.tipo === "recusado") {
      // Recusa daquela cobrança (404, 422) não conta nem zera a contagem do provedor.
      return {
        resultado: semEnvio,
        http: leitura.http,
        motivo: `consulta_${leitura.motivo}`,
        neutro: true,
      };
    }
    // Antes do POST nada saiu; numa consulta, o que se sabia continua valendo.
    return {
      resultado: p.acao === "enviar" ? "nao_enviado" : "incerto",
      http: leitura.http,
      motivo: `consulta_${leitura.motivo}`,
      falhaProvedor: falhaDoProvedor(leitura.http) || leitura.motivo !== "resposta",
      neutro: true,
    };
  }
  const cobranca = leitura.valor;
  if (cobranca.id !== p.provedor_cobranca_id) {
    return { resultado: semEnvio, motivo: "divergente" };
  }

  if (p.acao === "consultar") return julgarEstornos(cobranca, p);

  if (cobranca.estornos.length !== p.estornos_conhecidos) {
    return {
      resultado: semEnvio,
      http: 200,
      motivo: "estornos_mudaram",
    };
  }
  const split = cobranca.splits.filter((s) => s.carteiraId === p.carteira_destino_id);
  // Sem ninguém olhando, qualquer diferença segura: paga, sem remoção nem disputa, valor e divisão exatos.
  if (
    p.automatico &&
    (cobranca.estado !== "RECEIVED" || cobranca.removida ||
      cobranca.valorCentavos !== p.valor_centavos || cobranca.splits.length !== 1 ||
      split.length !== 1 || split[0].valorCentavos !== p.repasse_centavos)
  ) {
    return { resultado: semEnvio, http: 200, motivo: "releitura_divergente" };
  }
  if (p.repasse_centavos > 0 && split.length !== 1) {
    return {
      resultado: semEnvio,
      http: 200,
      motivo: "split_divergente",
    };
  }

  const escrita = await asaas.solicitarEstorno({
    cobrancaId: p.provedor_cobranca_id,
    valorCentavos: p.valor_centavos,
    splits: p.repasse_centavos > 0 ? [{ splitId: split[0].id, valorCentavos: p.repasse_centavos }] : [],
    estornosConhecidos: p.estornos_conhecidos,
  });

  switch (escrita.tipo) {
    case "aceito":
      return julgarEstornos(escrita.valor, p);
    case "conferencia":
      return { resultado: "revisao_manual", motivo: escrita.motivo };
    case "nao_enviado":
      return {
        resultado: "nao_enviado",
        motivo: escrita.motivo,
        falhaProvedor: true,
      };
    case "incerto":
      return {
        resultado: "incerto",
        http: escrita.http,
        motivo: escrita.motivo,
        falhaProvedor: true,
      };
    case "recusado": {
      const http = escrita.http;
      if (credencial(http)) return { resultado: "credencial_recusada", http };
      if (escrita.motivo === "saldo_insuficiente") {
        return { resultado: "saldo_insuficiente", http };
      }
      // Antes de dar por recusado, provar que nada foi criado.
      const depois = await asaas.consultarCobranca(p.provedor_cobranca_id);
      if (depois.tipo !== "ok") {
        // O pedido segue incerto; credencial e falha do provedor contam como em qualquer chamada.
        const falhou = { http: depois.http, motivo: "consulta_pos_recusa_falhou" };
        return credencial(depois.http)
          ? { resultado: "credencial_na_conferencia", ...falhou }
          : { resultado: "incerto", ...falhou, falhaProvedor: depois.tipo === "indisponivel" };
      }
      return depois.valor.estornos.length === p.estornos_conhecidos
        ? {
          resultado: "recusado",
          http,
          motivo: escrita.codigos[0] ?? escrita.motivo,
        }
        : julgarEstornos(depois.valor, p);
    }
  }
}

function lerPedido(linhas: readonly Record<string, unknown>[]): PedidoEstorno | null {
  const [r] = linhas;
  if (!r) return null;
  return {
    pedido_id: String(r.pedido_id),
    acao: r.acao === "enviar" ? "enviar" : "consultar",
    provedor_cobranca_id: String(r.provedor_cobranca_id),
    carteira_destino_id: String(r.carteira_destino_id),
    valor_centavos: Number(r.valor_centavos),
    repasse_centavos: Number(r.repasse_centavos),
    estornos_conhecidos: Number(r.estornos_conhecidos),
    concluidos_mesmo_valor: Number(r.concluidos_mesmo_valor),
    cancelados_mesmo_valor: Number(r.cancelados_mesmo_valor),
    ...(r.automatico === true ? { automatico: true } : {}),
  };
}

export function criarSqlClient(url: string): SqlClient {
  const com = async <T>(fn: (sql: ReturnType<typeof postgres>) => Promise<T>): Promise<T> => {
    const sql = postgres(url, { max: 1, connect_timeout: 5 });
    try {
      return await fn(sql);
    } finally {
      await sql.end({ timeout: 2 });
    }
  };
  return {
    processarDevolucao: () =>
      com(async (sql) => {
        // O CASE garante a ordem: o cancelamento primeiro; o pagamento sem turno só quando não há mais nenhum.
        const [r] = await sql`select case when privado.processar_devolucao_pendente() then true
          else privado.processar_devolucao_sem_turno() end as feito`;
        return r.feito === true;
      }),
    reivindicar: (conta) =>
      com(async (sql) => lerPedido(await sql`select * from privado.reivindicar_pedido_estorno(${conta})`)),
    situacaoEnvio: (conta) =>
      com(async (sql) => {
        const [r] = await sql`select privado.situacao_envio_estorno(${conta}) as s`;
        return r.s as SituacaoEnvio;
      }),
    reivindicarEnvio: (conta, saldo) =>
      com(async (sql) =>
        lerPedido(
          await sql`select r.*, p.automatico from privado.reivindicar_envio_estorno(${conta}, ${saldo}::bigint) r
            join privado.pagamento_pedido_estorno p on p.id = r.pedido_id`,
        )
      ),
    recusarCredencial: (conta, http) =>
      com(async (sql) => {
        await sql`select privado.anotar_credencial_estorno(${conta}, ${http}::integer)`;
      }),
    anotarCarteira: (conta, motivo) =>
      com(async (sql) => {
        await sql`select privado.anotar_carteira_estorno(${conta}, ${motivo})`;
      }),
    concluir: (pedidoId, c) =>
      com(async (sql) => {
        await sql`
          select privado.concluir_pedido_estorno(
            ${pedidoId}::uuid, ${c.resultado}, ${c.http ?? null}::integer, ${c.motivo ?? null}
          )
        `;
      }),
  };
}

/**
 * `null` quando a chave é da emissora. Exige uma carteira só e igual: a documentação não diz qual seria a da
 * própria conta se viessem várias, e o formato não foi medido por nós.
 */
async function conferirCarteira(
  asaas: ClienteAsaas,
  sql: SqlClient,
  conta: string,
  esperada: string,
): Promise<string | null> {
  const r = await asaas.consultarCarteiras();
  if (r.tipo !== "ok") {
    if (r.http !== null && credencial(r.http)) await sql.recusarCredencial(conta, r.http);
    return "carteira_nao_conferida";
  }
  await sql.recusarCredencial(conta, null);
  return r.valor.length === 1 && r.valor[0] === esperada ? null : "chave_de_outra_conta";
}

function json(status: number, corpo: Record<string, unknown>): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

export async function handler(
  req: Request,
  deps: Dependencias = {},
): Promise<Response> {
  if (req.method !== "POST") {
    return json(405, { ok: false, erro: "metodo_nao_permitido" });
  }

  const ler = deps.lerEnv ?? ((n: string) => Deno.env.get(n));
  const segredo = (deps.agendadorSecret ?? ler("AGENDADOR_SECRET"))?.trim();
  if (!segredo) return json(503, { ok: false, erro: "servico_indisponivel" });
  if (!segredoAgendadorValido(req, segredo)) {
    return json(401, { ok: false, erro: "nao_autorizado" });
  }

  const desligado = () => json(200, { ok: true, desligado: true, processados: 0 });
  let asaas: ClienteAsaas;
  try {
    // O próprio cliente recusa sem ASAAS_LIGADO="sim" e configuração coerente.
    asaas = criarClienteAsaas(ler, { fetch: deps.fetch });
  } catch (e) {
    if (e instanceof ErroAsaasDesligado) return desligado();
    throw e;
  }

  let sql = deps.sqlClient;
  if (!sql) {
    const url = (ler("SUPABASE_DB_URL") || ler("DATABASE_URL"))?.trim();
    if (!url) return json(503, { ok: false, erro: "servico_indisponivel" });
    sql = criarSqlClient(url);
  }

  const resumo: Partial<Record<ResultadoEstorno, number>> = {};
  let processados = 0;
  let falhasSeguidas = 0;
  let parar = false;
  const podeSeguir = () => !parar && processados < LIMITE_PEDIDOS && falhasSeguidas < FALHAS_QUE_PARAM;
  const processar = async (pedido: PedidoEstorno) => {
    const conclusao = await processarUmEstorno(pedido, asaas);
    await sql.concluir(pedido.pedido_id, conclusao);
    resumo[conclusao.resultado] = (resumo[conclusao.resultado] ?? 0) + 1;
    processados++;
    parar = conclusao.resultado === "credencial_recusada" || conclusao.resultado === "credencial_na_conferencia";
    if (conclusao.falhaProvedor) falhasSeguidas++;
    else if (!conclusao.neutro) falhasSeguidas = 0;
  };

  // Devoluções registradas pelo cancelamento viram pedido aqui, uma por transação.
  for (let i = 0; i < LIMITE_PEDIDOS && await sql.processarDevolucao(); i++);

  const conta = ler("ASAAS_CONTA_EMISSORA_ID")?.trim();
  const carteira = ler("ASAAS_CARTEIRA_EMISSORA_ID")?.trim();
  const envioLigado = ler("ASAAS_ESTORNO_LIGADO") === "sim";
  let semEnvio: string | null = !conta
    ? "sem_conta_emissora"
    : !carteira
    ? "sem_carteira_configurada"
    : !envioLigado
    ? "estorno_desligado"
    : null;

  // A10: confere a carteira da emissora UMA vez antes de qualquer consulta ou envio.
  let carteiraConferida = false;
  let carteiraErro: string | null = null;
  const garantirCarteira = async (): Promise<boolean> => {
    if (!conta || !carteira) return false;
    if (!carteiraConferida) {
      carteiraErro = await conferirCarteira(asaas, sql, conta, carteira);
      await sql.anotarCarteira(conta, carteiraErro);
      carteiraConferida = true;
      if (carteiraErro) semEnvio = carteiraErro;
    }
    return carteiraErro === null;
  };

  // Um pedido por vez: reivindica imediatamente antes de cada chamada externa. Consultas primeiro.
  if (conta && carteira && await garantirCarteira()) {
    while (podeSeguir()) {
      const pedido = await sql.reivindicar(conta);
      if (!pedido) break;
      await processar(pedido);
    }
  }

  while (envioLigado && conta && carteira && podeSeguir()) {
    const situacao = await sql.situacaoEnvio(conta);
    if (situacao !== "ler_saldo") {
      semEnvio = situacao === "sem_envio" ? null : situacao;
      break;
    }
    if (!await garantirCarteira()) break;
    // O saldo é o da conta da chave da emissora, a mesma que estorna.
    const saldo = await asaas.consultarSaldo();
    if (saldo.tipo !== "ok") {
      if (saldo.http !== null && credencial(saldo.http)) await sql.recusarCredencial(conta, saldo.http);
      semEnvio = "saldo_nao_lido";
      break;
    }
    await sql.recusarCredencial(conta, null);
    const pedido = await sql.reivindicarEnvio(conta, saldo.valor);
    if (!pedido) break;
    await processar(pedido);
  }

  return json(200, { ok: true, desligado: false, processados, resumo, ...(semEnvio ? { semEnvio } : {}) });
}

if (import.meta.main) {
  Deno.serve((req) => handler(req));
}
