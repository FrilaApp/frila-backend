// Posta no Slack o alerta de casos urgentes. Quem chama é o banco (privado.tocar), com o segredo do agendador.
//
// A chave do robô é segredo desta função (SLACK_TOQUE_TOKEN): o banco nunca a vê. O pedido traz só quantos casos há e, de
// cada um, o prazo e o protocolo curto. O texto é montado aqui, e canal e menções vêm da configuração no banco, nunca do
// pedido: este caminho não serve para mandar outro recado. A resposta diz só "enviado", "falhou" (com um código curto) ou
// "bloqueado": nunca o corpo do Slack nem a chave. Não repete sozinha.
//
// O pedido com "tipo": "aviso_sem_confirmacao" não é caso urgente: vai sem menção, só com o prazo em que o conteúdo vence e
// o protocolo curto de cada um.
//
// Com {"conferir": true} não posta nada: pergunta ao Slack se a chave vale e, se valer, registra no banco. É o que a denúncia
// urgente exige antes de ligar.
//
// SLACK_TOQUE_AVISO só reconhece o valor "teste", que põe a primeira linha fixa "TESTE, pode ignorar": o segredo não é texto
// livre. No servidor de verdade ele não existe.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";

export interface Configuracao {
  canal: string | null;
  membros: string[];
}

export interface Pedido {
  tipo?: typeof AVISO_SEM_CONFIRMACAO;
  quantos: number;
  casos: { prazo: string | null; protocolo: string }[];
}

export interface HandlerDeps {
  agendadorSecret?: string;
  slackToken?: string;
  dbUrl?: string;
  aviso?: string;
  fetchFn?: typeof fetch;
  lerConfiguracao?: () => Promise<Configuracao>;
  confirmar?: () => Promise<void>;
  prazoMs?: number;
}

const URL_SLACK = "https://slack.com/api/chat.postMessage";
const URL_CONFERIR = "https://slack.com/api/auth.test";
const PRAZO = /^\d{2}\/\d{2} \d{2}:\d{2}$/;
const PROTOCOLO = /^[0-9a-f]{8}$/;
const MAXIMO = 15;
const LINHA_DE_TESTE = "TESTE, pode ignorar";
const AVISO_SEM_CONFIRMACAO = "aviso_sem_confirmacao";

function variavel(nome: string, injetada?: string): string {
  return (injetada ?? Deno.env.get(nome) ?? "").trim();
}

function soChaves(o: unknown, chaves: string[]): o is Record<string, unknown> {
  return typeof o === "object" && o !== null && !Array.isArray(o) &&
    Object.keys(o).sort().join() === [...chaves].sort().join();
}

/** O pedido com exatamente estes campos; qualquer outro, ou fora do formato, é recusado. */
export function lerPedido(corpo: unknown): Pedido | null {
  const comTipo = soChaves(corpo, ["tipo", "quantos", "casos"]);
  if (!comTipo && !soChaves(corpo, ["quantos", "casos"])) return null;
  const { quantos, casos, tipo } = corpo as Record<string, unknown>;
  if (comTipo && tipo !== AVISO_SEM_CONFIRMACAO) return null;
  if (!Number.isInteger(quantos) || (quantos as number) < 1 || (quantos as number) > 100000) {
    return null;
  }
  if (!Array.isArray(casos) || casos.length < 1 || casos.length > MAXIMO) return null;
  if (casos.length > (quantos as number)) return null;
  for (const c of casos) {
    if (!soChaves(c, ["prazo", "protocolo"])) return null;
    if (c.prazo !== null && !(typeof c.prazo === "string" && PRAZO.test(c.prazo))) return null;
    if (!(typeof c.protocolo === "string" && PROTOCOLO.test(c.protocolo))) return null;
  }
  const pedido = { quantos: quantos as number, casos: casos as Pedido["casos"] };
  return comTipo ? { tipo: AVISO_SEM_CONFIRMACAO, ...pedido } : pedido;
}

/** Uma linha igual para todo caso: o tipo só aparece ao abrir o caso. */
export function montarTexto(pedido: Pedido, membros: string[], deTeste = false): string {
  const sobra = pedido.quantos - pedido.casos.length;
  if (pedido.tipo === AVISO_SEM_CONFIRMACAO) {
    return [
      ...(deTeste ? [LINHA_DE_TESTE] : []),
      `aviso de apagamento sem confirmação (${pedido.quantos})`,
      ...pedido.casos.map((c) => `• vence em ${c.prazo ?? "sem prazo"} · protocolo ${c.protocolo}`),
      ...(sobra > 0 ? [`e mais ${sobra}`] : []),
    ].join("\n");
  }
  const linhas = pedido.casos.map((c) =>
    `caso urgente · decidir até ${c.prazo ?? "sem prazo"} · protocolo ${c.protocolo}`
  );
  return [
    ...(deTeste ? [LINHA_DE_TESTE] : []),
    membros.map((m) => `<@${m}>`).join(" "),
    `URGENTE sem dono (${pedido.quantos})`,
    ...linhas,
    ...(sobra > 0 ? [`e mais ${sobra}`] : []),
  ].join("\n");
}

async function configuracaoDoBanco(deps?: HandlerDeps): Promise<Configuracao> {
  const sql = postgres(variavel("SUPABASE_DB_URL", deps?.dbUrl), { max: 1, connect_timeout: 2 });
  try {
    const [linha] = await sql`
      select t.canal,
             coalesce((select array_agg(d.membro order by d.membro) from privado.toque_destino d), '{}') as membros
        from privado.toque t where t.unico`;
    return { canal: linha?.canal ?? null, membros: linha?.membros ?? [] };
  } finally {
    await sql.end({ timeout: 1 });
  }
}

async function confirmarNoBanco(deps?: HandlerDeps): Promise<void> {
  const sql = postgres(variavel("SUPABASE_DB_URL", deps?.dbUrl), { max: 1, connect_timeout: 2 });
  try {
    await sql`select privado.confirmar_toque()`;
  } finally {
    await sql.end({ timeout: 1 });
  }
}

/** Nulo quando o Slack aceita; senão, um código curto. */
async function chamarSlack(
  url: string,
  corpoDoPedido: Record<string, unknown>,
  chave: string,
  deps?: HandlerDeps,
): Promise<string | null> {
  try {
    const resposta = await (deps?.fetchFn ?? fetch)(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json; charset=utf-8",
        "Authorization": `Bearer ${chave}`,
      },
      body: JSON.stringify(corpoDoPedido),
      signal: AbortSignal.timeout(deps?.prazoMs ?? 3500),
    });
    if (!resposta.ok) {
      await resposta.body?.cancel();
      return `http_${resposta.status}`;
    }
    let corpo: { ok?: unknown; error?: unknown };
    try {
      corpo = await resposta.json();
    } catch {
      return "resposta_invalida";
    }
    // O Slack responde 200 também quando recusa: só "ok": true é envio.
    if (corpo?.ok === true) return null;
    return typeof corpo?.error === "string" && /^[a-z_]{1,40}$/.test(corpo.error)
      ? corpo.error
      : "recusado";
  } catch {
    return "sem_resposta";
  }
}

export async function handler(req: Request, deps?: HandlerDeps): Promise<Response> {
  const json = (corpo: unknown, status = 200) =>
    new Response(JSON.stringify(corpo), {
      status,
      headers: { "Content-Type": "application/json" },
    });

  if (req.method !== "POST") return json({ resultado: "falhou", codigo: "metodo" }, 405);
  if (!segredoAgendadorValido(req, variavel("AGENDADOR_SECRET", deps?.agendadorSecret))) {
    return json({ resultado: "falhou", codigo: "nao_autorizado" }, 401);
  }
  const corpo = await req.json().catch(() => null);
  const conferir = soChaves(corpo, ["conferir"]) && corpo.conferir === true;
  const pedido = conferir ? null : lerPedido(corpo);
  if (!conferir && !pedido) return json({ resultado: "falhou", codigo: "pedido_invalido" }, 400);

  const chave = variavel("SLACK_TOQUE_TOKEN", deps?.slackToken);
  if (!chave) return json({ resultado: "bloqueado" });

  let configuracao: Configuracao;
  try {
    configuracao = await (deps?.lerConfiguracao ?? (() => configuracaoDoBanco(deps)))();
  } catch {
    console.error("tocar-alerta: não li a configuração");
    return json({ resultado: "falhou", codigo: "banco" });
  }
  if (!configuracao.canal || configuracao.membros.length === 0) {
    return json({ resultado: "bloqueado" });
  }

  if (!pedido) {
    const recusa = await chamarSlack(URL_CONFERIR, {}, chave, deps);
    if (recusa) return json({ resultado: "falhou", codigo: recusa });
    try {
      await (deps?.confirmar ?? (() => confirmarNoBanco(deps)))();
    } catch {
      console.error("tocar-alerta: não registrei a conferência");
      return json({ resultado: "falhou", codigo: "banco" });
    }
    return json({ resultado: "conferido" });
  }

  const texto = montarTexto(
    pedido,
    configuracao.membros,
    variavel("SLACK_TOQUE_AVISO", deps?.aviso) === "teste",
  );
  const codigo = await chamarSlack(URL_SLACK, { channel: configuracao.canal, text: texto }, chave, deps);
  if (codigo) {
    console.error(`tocar-alerta: ${codigo}`);
    return json({ resultado: "falhou", codigo });
  }
  return json({ resultado: "enviado" });
}

if (import.meta.main) {
  Deno.serve((req: Request) => handler(req));
}
