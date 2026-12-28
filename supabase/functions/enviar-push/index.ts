// Edge Function enviar-push: Envio de notificações push pelo FCM HTTP v1.
// Cartão 36fU0CEO: Envio de push pelo FCM, registro do aparelho e estado de entrega.
//
// 1. Lê a conta de serviço do FCM exclusivamente de variável de ambiente (FCM_SERVICE_ACCOUNT).
// 2. Envia mensagens via FCM HTTP v1 para todos os aparelhos do usuario_id da notificação.
// 3. Atualiza estado_entrega no banco:
//    - 200 grava o aceite (estado_entrega = 'enviada', enviada_em = instante real do envio, aceita_em = instante do aceite).
//    - 404/410 ou UNREGISTERED remove o token do banco e grava falha.
//    - Erro transitório faz nova tentativa com backoff exponencial respeitando o teto de 5 tentativas.
//    - Não reenvia se a vaga ou turno já tiver iniciado, nem antes de proxima_tentativa_em.

import postgres from "npm:postgres@3.4.4";
import { segredoAgendadorValido } from "../_compartilhado/auth.ts";
import {
  FcmServiceAccount,
  invalidarTokenDeAcesso,
  marcarUsoDaInstancia,
  obterTokenDeAcesso,
  sendFcmMessage,
  FcmSendResult,
} from "./fcm.ts";

export interface GravarFalhaPushParams {
  notificacaoId: string;
  motivo: string;
  permanente?: boolean;
  teto?: number;
  proximaTentativaEm?: string | null;
  enviadaEm?: string | null;
}

export interface GravarAceitePushParams {
  notificacaoId: string;
  enviadaEm?: string | null;
  aceitaEm?: string | null;
}

export interface NotificacaoLinha {
  id: string;
  usuario_id: string;
  tipo: string;
  referencia_id: string;
  payload: Record<string, unknown>;
  tentativas: number;
  estado_entrega: string;
  proxima_tentativa_em?: string | null;
  urgente?: boolean;
}

export interface SqlClient {
  notificacaoExpirada: (notificacaoId: string) => Promise<boolean>;
  gravarFalhaPush: (params: GravarFalhaPushParams) => Promise<void>;
  gravarAceitePush: (params: GravarAceitePushParams) => Promise<void>;
  removerTokenFcm: (token: string) => Promise<number>;
  contextoDoPush?: (notificacaoId: string) => Promise<Record<string, unknown>>;
  obterConteudoPushLembrete?: (
    turnoId: string,
    usuarioId: string,
    tipo: string,
  ) => Promise<{ title: string; body: string } | null>;
  reivindicarLotePendentes?: (limite: number) => Promise<NotificacaoLinha[]>;
  /**
   * 0.2.66 (portão (c) do corte por versão): ids dos aparelhos cuja `versao_app` alcança o mínimo
   * de `chamada_direta` da plataforma, decidido no banco por `privado.recurso_na_versao`. Sem este
   * método, nenhum aviso `chamada_*` sai (fechado por padrão).
   */
  aparelhosQueRecebemChamada?: (aparelhos: AparelhoParaVersao[]) => Promise<string[]>;
  /** Dos aparelhos informados, os que NÃO devem receber porque a sessão que os registrou acabou. */
  aparelhosDeSessaoEncerrada?: (ids: string[]) => Promise<string[]>;
}

export interface AparelhoParaVersao {
  id: string;
  plataforma: string;
  versao_app?: string | null;
}

export interface Dependencias {
  supabaseUrl?: string;
  serviceRoleKey?: string;
  agendadorSecret?: string;
  serviceAccount?: FcmServiceAccount;
  fetchFn?: typeof fetch;
  fcmApiUrl?: string;
  fcmTokenUri?: string;
  dbUrl?: string;
  sqlClient?: SqlClient;
  // Relógio injetável, só para o teste controlar a expiração do token em cache.
  agoraMs?: () => number;
  /** Prazo de cada leitura usada no texto do aviso. */
  prazoLeituraMs?: number;
  /** Prazos das idas ao Google (OAuth e envio FCM), em ms; injetáveis para teste. */
  prazoFcmTokenMs?: number;
  prazoFcmEnvioMs?: number;
}

const AGENDADOR_SECRET = Deno.env.get("AGENDADOR_SECRET");
if (!AGENDADOR_SECRET || AGENDADOR_SECRET.trim() === "") {
  throw new Error("AGENDADOR_SECRET é obrigatório e deve estar configurado no ambiente.");
}

function segredoValido(req: Request, agendadorSecret?: string): boolean {
  const secret = agendadorSecret || AGENDADOR_SECRET;
  return segredoAgendadorValido(req, secret ?? "");
}

export function carregarContaDeServico(): FcmServiceAccount | null {
  const raw =
    Deno.env.get("FCM_SERVICE_ACCOUNT") ||
    Deno.env.get("FIREBASE_SERVICE_ACCOUNT");

  if (!raw) return null;

  try {
    const texto = raw.trim().startsWith("{")
      ? raw
      : atob(raw); // suporta base64
    return JSON.parse(texto) as FcmServiceAccount;
  } catch {
    console.error("Erro ao fazer parse de FCM_SERVICE_ACCOUNT: formato JSON inválido");
    return null;
  }
}

export const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export const LIMITE_PADRAO_PUSH = 50;
export const LIMITE_MAXIMO_PUSH = 200;

const CHAVES_UUID_PERMITIDAS = [
  "vaga_id",
  "posicao_id",
  "turno_id",
  "estabelecimento_id",
  "chamada_id",
  "midia_id",
] as const;

export function filtrarDataPayloadFcm(
  tipo: string,
  payload?: Record<string, unknown> | null,
): Record<string, string> {
  const data: Record<string, string> = { tipo };
  if (!payload || typeof payload !== "object") {
    return data;
  }

  for (const chave of CHAVES_UUID_PERMITIDAS) {
    const valor = payload[chave];
    if (typeof valor === "string" && UUID_REGEX.test(valor.trim())) {
      data[chave] = valor.trim();
    }
  }

  if (typeof payload.reaberta === "boolean") {
    data.reaberta = String(payload.reaberta);
  }

  return data;
}

export function calcularProximaTentativa(
  tentativas: number,
  baseSegundos = 10,
  agora: Date = new Date(),
): Date {
  const segundos = baseSegundos * Math.pow(2, Math.max(0, tentativas - 1));
  return new Date(agora.getTime() + segundos * 1000);
}

// Variáveis do texto, lidas no banco na hora do envio (Op. A da planilha de
// notificações, aprovada em 28/09, e casos de texto variável por ocorrência).
// Só dado do turno — nome da função do catálogo, estabelecimento, região e horário —, nunca
// de pessoa física, telefone ou logradouro com número na tela de bloqueio (RN10, RN15).
// Ausentes, o texto cai na Op. B da mesma planilha.
export interface VariaveisDoTexto {
  funcao?: string;
  horario?: string;
  estabelecimento?: string;
  regiao?: string;
  urgente?: boolean;
  reaberta?: boolean;
  // Cancelamento feito por `reabrir_por_atraso` (caso 17 da planilha, cartão e8XpOZJN).
  reaberturaPorAtraso?: boolean;
  // Regra 4: falta da posição decide se o cancelamento por atraso conta ou não como falta.
  falta?: boolean;
  // A pessoa chamada direto saiu do turno, e o lugar reabriu sem ser oferecido a ninguém (RN35).
  saiuDaVagaDireta?: boolean;
  // O turno foi cancelado pela equipe do Frila, com a retirada do texto da vaga: o texto leva o dia e o horário.
  canceladoPelaEquipe?: boolean;
  data?: string;
  // RN23: quantidade de vagas agrupadas
  quantidade?: number;
  // Quem recebe é conta da casa. Só se lê nos tipos que chegam aos dois lados com o mesmo payload.
  paraACasa?: boolean;
  // Perfil explícito de quem recebe, para distinguir leitura bem-sucedida de falha/prazo.
  lado?: "contratante" | "profissional";
}

// Confirmação, fim sem check-out e seleção encerrada vão à casa e ao profissional com o mesmo payload:
// quem diz o lado é o perfil da conta. Os outros tipos dos dois lados têm texto que serve aos dois,
// ou trazem o estabelecimento no payload.
const TIPOS_QUE_DEPENDEM_DO_LADO = new Set(["confirmacao", "fim_sem_checkout", "selecao_encerrada"]);

// Vencido, o aviso sai com o texto de sempre, como em qualquer falha de leitura.
export const PRAZO_DE_LEITURA_MS = 5_000;

// Só a coluna `perfil`. Sem leitura, null para distinguir profissional de falha/prazo.
export async function perfilDaConta(
  usuarioId: string,
  consultar: (caminho: string) => Promise<Response>,
): Promise<"contratante" | "profissional" | null> {
  try {
    if (!UUID_REGEX.test(usuarioId)) return null;
    const res = await consultar(`usuario?id=eq.${usuarioId}&select=perfil`);
    if (!res.ok) return null;
    const [conta] = await res.json();
    if (conta?.perfil === "contratante" || conta?.perfil === "profissional") {
      return conta.perfil;
    }
    return null;
  } catch {
    return null;
  }
}

// Só a coluna `perfil`. Sem leitura, falso: o push sai com o texto de sempre em vez de não sair.
export async function contaDaCasa(
  usuarioId: string,
  consultar: (caminho: string) => Promise<Response>,
): Promise<boolean> {
  return (await perfilDaConta(usuarioId, consultar)) === "contratante";
}

export type ContextoDoTexto = VariaveisDoTexto;
export type ContextoDoPush = VariaveisDoTexto;

export function capitalizar(texto?: string): string {
  if (!texto) return "";
  return texto.charAt(0).toUpperCase() + texto.slice(1);
}

// Horário de Brasília em 24 h ("18:00"): o DF não tem horário de verão, e o banco
// guarda UTC (RN18).
export function formatarHorario(iso: string): string | undefined {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return undefined;
  return new Intl.DateTimeFormat("pt-BR", {
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
    timeZone: "America/Sao_Paulo",
  }).format(d);
}

// Dia do turno em Brasília ("12/01").
export function formatarDia(iso: string): string | undefined {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return undefined;
  return new Intl.DateTimeFormat("pt-BR", { day: "2-digit", month: "2-digit", timeZone: "America/Sao_Paulo" }).format(d);
}

// Cancelamento pela equipe: o motivo gravado é próprio, e o texto, um para cada lado. Sem leitura, nulo ou vazio: o push
// sai com o texto genérico.
async function canceladoPelaEquipe(
  posicaoId: string,
  consultar: (caminho: string) => Promise<Response>,
): Promise<VariaveisDoTexto | null> {
  const ocoRes = await consultar(
    `ocorrencia?posicao_id=eq.${posicaoId}&tipo=eq.cancelamento&motivo=eq.${
      encodeURIComponent("vaga retirada pela equipe")
    }&select=id&limit=1`,
  );
  if (!ocoRes.ok) return null;
  const linhas = await ocoRes.json();
  if (!Array.isArray(linhas) || linhas.length === 0) return null;
  const posRes = await consultar(`posicao?id=eq.${posicaoId}&select=inicio_em`);
  if (!posRes.ok) return {};
  const [posicao] = await posRes.json();
  const data = posicao?.inicio_em ? formatarDia(posicao.inicio_em) : undefined;
  const horario = posicao?.inicio_em ? formatarHorario(posicao.inicio_em) : undefined;
  return data && horario ? { canceladoPelaEquipe: true, data, horario } : {};
}

// O cancelamento avisa sempre a outra parte: quando quem cancelou foi a própria pessoa do turno, quem lê é a casa. Só a
// ela serve "chame outra pessoa"; tirada pela casa, a pessoa recebe o texto genérico. Na dúvida ou sem leitura, falso.
async function pessoaSaiuDaVagaDireta(
  posicaoId: string,
  consultar: (caminho: string) => Promise<Response>,
): Promise<boolean> {
  const ocoRes = await consultar(
    `ocorrencia?posicao_id=eq.${posicaoId}&tipo=eq.cancelamento&select=autor_id,usuario_id&order=criada_em.desc&limit=1`,
  );
  if (!ocoRes.ok) return false;
  const [ocorrencia] = await ocoRes.json();
  if (!ocorrencia?.autor_id || ocorrencia.autor_id !== ocorrencia.usuario_id) return false;
  const posRes = await consultar(`posicao?id=eq.${posicaoId}&select=vaga(origem)`);
  if (!posRes.ok) return false;
  const [posicao] = await posRes.json();
  return posicao?.vaga?.origem === "chamada_direta";
}

// Lê as variáveis de que o texto do tipo precisa. Falha de leitura não segura o push:
// devolve vazio, e o texto sai pelo fallback genérico / Op. B.
export async function buscarVariaveisDoTexto(
  tipo: string,
  payload: Record<string, unknown> | null | undefined,
  consultar: (caminho: string) => Promise<Response>,
): Promise<VariaveisDoTexto> {
  try {
    if (tipo === "vaga") {
      const vagaId = payload?.vaga_id ?? payload?.referencia_id;
      if (typeof vagaId !== "string" || !UUID_REGEX.test(vagaId)) return {};
      const res = await consultar(
        `vaga?id=eq.${vagaId}&select=regiao_administrativa,funcao(nome)`,
      );
      if (!res.ok) return {};
      const [linha] = await res.json();
      return {
        funcao: linha?.funcao?.nome ?? undefined,
        regiao: linha?.regiao_administrativa ?? undefined,
        urgente: payload?.urgente === true,
        reaberta: payload?.reaberta === true,
      };
    }
    if (tipo === "lembrete_24h" || tipo === "lembrete_3h") {
      const turnoId = payload?.turno_id ?? payload?.referencia_id;
      if (typeof turnoId !== "string" || !UUID_REGEX.test(turnoId)) return {};
      const res = await consultar(
        `turno?id=eq.${turnoId}&select=posicao(inicio_em,vaga(regiao_administrativa,funcao(nome),estabelecimento(nome)))`,
      );
      if (!res.ok) return {};
      const [linha] = await res.json();
      return {
        funcao: linha?.posicao?.vaga?.funcao?.nome ?? undefined,
        estabelecimento: linha?.posicao?.vaga?.estabelecimento?.nome ?? undefined,
        regiao: linha?.posicao?.vaga?.regiao_administrativa ?? undefined,
        horario: linha?.posicao?.inicio_em ? formatarHorario(linha.posicao.inicio_em) : undefined,
      };
    }
    if (tipo === "vaga_vazia") {
      const posicao = payload?.posicao_id;
      if (typeof posicao !== "string" || !UUID_REGEX.test(posicao)) return {};
      const res = await consultar(
        `posicao?id=eq.${posicao}&select=inicio_em,vaga(funcao(nome))`,
      );
      if (!res.ok) return {};
      const [linha] = await res.json();
      return {
        funcao: linha?.vaga?.funcao?.nome ?? undefined,
        horario: linha?.inicio_em ? formatarHorario(linha.inicio_em) : undefined,
      };
    }
    if (tipo === "cancelamento") {
      const posicaoId = payload?.posicao_id;
      if (typeof posicaoId !== "string" || !UUID_REGEX.test(posicaoId)) return {};
      // O motivo é estável (`reabertura_por_atraso`) e fica no banco; o texto muda, o
      // payload não. Falha de leitura (da ocorrência ou da posição) cai no texto
      // genérico em vez de segurar o push ou afirmar falta/não-falta sem ler.
      const ocoRes = await consultar(
        `ocorrencia?posicao_id=eq.${posicaoId}&tipo=eq.cancelamento&motivo=eq.reabertura_por_atraso&select=id&limit=1`,
      );
      if (!ocoRes.ok) return {};
      const linhas = await ocoRes.json();
      if (!Array.isArray(linhas) || linhas.length === 0) {
        // A equipe nunca reabre o lugar que cancela.
        if (payload?.reaberta === false) {
          const pelaEquipe = await canceladoPelaEquipe(posicaoId, consultar);
          if (pelaEquipe) return pelaEquipe;
        }
        const saiuDaVagaDireta = payload?.reaberta === true && await pessoaSaiuDaVagaDireta(posicaoId, consultar);
        return saiuDaVagaDireta ? { reaberturaPorAtraso: false, saiuDaVagaDireta } : { reaberturaPorAtraso: false };
      }
      const posRes = await consultar(`posicao?id=eq.${posicaoId}&select=falta`);
      if (!posRes.ok) return {};
      const posLinhas = await posRes.json();
      const falta = Array.isArray(posLinhas) ? posLinhas[0]?.falta : undefined;
      if (typeof falta !== "boolean") return {};
      return {
        reaberturaPorAtraso: true,
        falta,
      };
    }
  } catch {
    // Sem log do erro: a resposta pode trazer dado do banco.
  }
  return {};
}

// Os textos de vaga (casos 01 a 04) são os da planilha de notificações do design
// (proposta de textos aprovada em 28/09). Os de vaga única usam a Opção B: a Opção A
// interpola `{bairro_ou_regiao}`, e o banco ainda não tem a região — o endereço tem
// número e não pode ir para a tela bloqueada. A região é cartão próprio.
export function titulosECorposPorTipo(
  tipo: string,
  payload: Record<string, unknown> = {},
  variaveis: VariaveisDoTexto = {},
): { title: string; body: string } {
  const ehContratante = Boolean(
    variaveis.paraACasa ||
      variaveis.lado === "contratante" ||
      payload?.estabelecimento_id ||
      payload?.destinatario === "contratante" ||
      payload?.papel === "contratante",
  );
  const ehProfissional = !ehContratante && (
    variaveis.lado === "profissional" ||
    payload?.destinatario === "profissional" ||
    payload?.papel === "profissional"
  );

  switch (tipo) {
    case "vaga": {
      const ehReaberta = payload?.reaberta === true || variaveis.reaberta === true;
      const ehUrgente = payload?.urgente === true || variaveis.urgente === true;
      const funcao = variaveis.funcao ? capitalizar(variaveis.funcao) : undefined;
      const regiao = variaveis.regiao;

      if (ehReaberta) {
        return {
          title: "Vaga reaberta",
          body: funcao && regiao
            ? `${funcao} disponível novamente em ${regiao}.`
            : "Uma vaga recente está aberta novamente para candidatura.",
        };
      }
      if (ehUrgente) {
        return {
          title: "Vaga urgente no Frila",
          body: funcao && regiao
            ? `${funcao} com início próximo em ${regiao}. Confira agora.`
            : "Vaga com início nas próximas 2 horas. Confira agora.",
        };
      }
      return {
        title: "Nova vaga no Frila",
        body: funcao && regiao
          ? `${funcao} em ${regiao}. Toque para ver detalhes.`
          : "Nova vaga compatível com seu perfil. Toque para ver detalhes.",
      };
    }
    case "vagas_agrupadas": {
      const q = variaveis.quantidade;
      if (typeof q === "number" && Number.isInteger(q) && q >= 2) {
        return {
          title: "Vagas disponíveis",
          body: `${q} vagas novas perto de você. Toque para conferir.`,
        };
      }
      return {
        title: "Vagas disponíveis",
        body: "Novas vagas compatíveis perto de você. Toque para conferir.",
      };
    }
    case "candidatura_recusada":
      return {
        title: "Vaga preenchida",
        body: "A vaga foi preenchida com outro profissional. Você está livre para novas vagas.",
      };
    case "selecao_encerrada":
      if (ehContratante) {
        return {
          title: "Prazo de escolha encerrado",
          body: "A vaga fechou sem todas as posições preenchidas. Toque para republicar em urgência.",
        };
      }
      if (ehProfissional) {
        // Sem "O prazo de escolha terminou" do contrato: também sai quando a casa para de procurar.
        return {
          title: "Vaga fechada sem escolha",
          body: "Sua candidatura foi encerrada. Você está livre para outras vagas.",
        };
      }
      return {
        title: "Seleção encerrada",
        body: "A seleção desta vaga terminou. Acesse os detalhes no app.",
      };
    case "vaga_sem_elegiveis":
      return {
        title: "Ninguém disponível por enquanto",
        body: "Ainda não encontramos profissionais disponíveis para a sua vaga. Ela continua aberta.",
      };
    // À casa, com as palavras da tela dela: "Profissional confirmado".
    case "confirmacao":
      if (ehContratante) {
        return {
          title: "Profissional confirmado",
          body: "O profissional foi confirmado no turno. Acesse os detalhes no app.",
        };
      }
      return {
        title: "Turno confirmado",
        body: "O seu turno foi confirmado. Acesse os detalhes no app.",
      };
    case "lembrete_24h": {
      if (ehContratante) {
        return {
          title: "Turno agendado para amanhã",
          body: "Você tem turno confirmado para amanhã. Confira no painel.",
        };
      }
      const funcao = variaveis.funcao ? capitalizar(variaveis.funcao) : undefined;
      const estab = variaveis.estabelecimento;
      const horario = variaveis.horario;
      const regiao = variaveis.regiao;

      if (funcao && estab && horario) {
        const local = regiao ? `${estab} (${regiao})` : estab;
        return {
          title: "Lembrete de turno amanhã",
          body: `${funcao} em ${local} amanhã às ${horario}.`,
        };
      }
      return {
        title: "Lembrete de turno amanhã",
        body: "Você tem um turno confirmado para amanhã. Confira os detalhes.",
      };
    }
    case "lembrete_3h": {
      if (ehContratante) {
        return {
          title: "Turno em 3 horas",
          body: "Turno confirmado começa em 3 horas. Acompanhe pelo app.",
        };
      }
      const funcao = variaveis.funcao ? capitalizar(variaveis.funcao) : undefined;
      const estab = variaveis.estabelecimento;
      const horario = variaveis.horario;
      const regiao = variaveis.regiao;

      if (funcao && estab && horario) {
        const local = regiao ? `${estab} (${regiao})` : estab;
        return {
          title: "Seu turno começa em 3 horas",
          body: `${funcao} em ${local} às ${horario}. Planeje seu trajeto.`,
        };
      }
      return {
        title: "Seu turno começa em 3 horas",
        body: "Seu turno começa em 3 horas. Toque para ver horário e local.",
      };
    }
    // Casos 13 e 16 da planilha de notificações (cartão e8XpOZJN).
    case "inicio_sem_checkin":
      return {
        title: "Horário de início do turno",
        body: "O horário de início chegou. Faça seu check-in ao chegar ao local.",
      };
    case "atraso_15min":
      return {
        title: "Check-in pendente há 15 min",
        body: "O profissional ainda não registrou presença. Você pode aguardar ou reabrir a vaga.",
      };
    // A casa não registra a saída: só fica sabendo que falta.
    case "fim_sem_checkout":
      if (ehContratante) {
        return {
          title: "Saída não registrada",
          body: "O horário previsto do turno encerrou, e a saída ainda não foi registrada.",
        };
      }
      return {
        title: "Check-out pendente",
        body: "O horário previsto do turno encerrou. Registre o check-out.",
      };
    // Push 06 da planilha de notificações (cartão vUR0Ltkb).
    case "vaga_vazia":
      return {
        title: "Vaga ainda em aberto",
        body: variaveis.funcao && variaveis.horario
          ? `A posição de ${variaveis.funcao} das ${variaveis.horario} ainda não foi preenchida.`
          : "Sua vaga ainda possui posição em aberto próxima ao horário.",
      };
    case "checkin":
      return {
        title: "Check-in realizado",
        body: "O profissional realizou o check-in no turno.",
      };
    case "checkin_manual_pendente":
      return {
        title: "Confirmação de check-in necessária",
        body: "Check-in manual registrado, aguardando confirmação do contratante.",
      };
    case "cancelamento":
      // Caso 17 da planilha: D-13 (decisão JP 15/11/2026) vale para o aceite legado;
      // no aceite tardio a decisão do Cauê (25/11/2026, Regra 4) tira a falta; texto por posicao.falta.
      if (variaveis.reaberturaPorAtraso && typeof variaveis.falta === "boolean") {
        return {
          title: "Participação cancelada por atraso",
          body: variaveis.falta
            ? "O estabelecimento cancelou a sua participação neste turno por atraso. Isso conta como falta."
            : "O estabelecimento cancelou a sua participação neste turno por atraso. Isso não conta como falta.",
        };
      }
      if (variaveis.canceladoPelaEquipe && variaveis.lado) {
        const turno = `turno de ${variaveis.data}, às ${variaveis.horario},`;
        return {
          title: "Turno cancelado",
          body: variaveis.lado === "contratante"
            ? `O ${turno} foi cancelado pela equipe do Frila, sem falta para ninguém. O profissional também recebe um aviso. ` +
              "Se ainda precisar de alguém, publique uma nova vaga, de acordo com as Regras da Comunidade."
            : `O seu ${turno} foi cancelado pela equipe do Frila. Você não precisa ir, e isso não conta como falta. ` +
              "Se tiver dúvida, fale com o suporte.",
        };
      }
      // Falta o desenho final do texto. Diz o que a casa não tem como adivinhar: a vaga reabriu, mas ninguém a vê.
      if (variaveis.saiuDaVagaDireta === true) {
        return {
          title: "A pessoa saiu do turno",
          body: "Ninguém está vendo esta vaga. Chame outra pessoa ou publique para todos.",
        };
      }
      return {
        title: "Aviso de cancelamento",
        body: "Houve um cancelamento relacionado ao seu turno ou vaga.",
      };
    case "avaliacao_disponivel":
      return {
        title: "Avaliação disponível",
        body: "O turno foi concluído. Avalie a experiência no Frila.",
      };
    case "suspensao":
      return {
        title: "Aviso sobre sua conta",
        body: "Sua conta foi suspensa. Abra o aplicativo para mais detalhes.",
      };
    case "reativacao":
      return {
        title: "Conta reativada",
        body: "Sua conta foi reativada e está pronta para uso.",
      };
    case "chamada_recebida":
      return {
        title: "Nova chamada",
        body: "Um contratante quer você para um trabalho. Toque para ver os detalhes e responder.",
      };
    case "chamada_lembrete":
      return {
        title: "Chamada esperando resposta",
        body: "Você tem uma chamada esperando resposta. Toque para responder antes do prazo.",
      };
    case "chamada_aceita":
      return {
        title: "Chamada aceita",
        body: "A sua chamada foi aceita. Toque para ver o turno confirmado.",
      };
    case "chamada_recusada":
      return {
        title: "Chamada recusada",
        body: "A chamada foi recusada. Você pode chamar outra pessoa ou publicar para todos.",
      };
    case "chamada_expirada":
      return {
        title: "Chamada vencida",
        body: "A chamada venceu sem resposta.",
      };
    case "chamada_cancelada":
      return {
        title: "Chamada cancelada",
        body: "O contratante cancelou a chamada. Nada muda para você.",
      };
    case "chamada_encerrada":
      return {
        title: "Trabalho preenchido",
        body: "O contratante fechou com outro profissional. Nada muda para você.",
      };
    case "midia_recusada":
      return {
        title: "Foto não publicada",
        body: "Use uma foto sua, com rosto visível, sem texto nem dados pessoais.",
      };
    case "turno_nao_verificado":
      return {
        title: "Turno não verificado",
        body: "A presença no turno não foi confirmada dentro do prazo. O turno foi encerrado como não verificado.",
      };
    // 0.2.77: Lembretes à casa sobre chegada não confirmada (RN15, RN22)
    case "lembrete_30min_fim_turno":
      return {
        title: "Chegada a confirmar",
        body: "Ainda há chegada sem confirmar nesta vaga. O turno termina em 30 minutos.",
      };
    case "lembrete_fim_turno":
      return {
        title: "Turno encerrado",
        body: "O turno terminou e ainda há chegada sem confirmar. Você tem até 24 horas.",
      };
    default:
      return {
        title: "Notificação Frila",
        body: "Você tem uma nova notificação no Frila.",
      };
  }
}

function obterDbUrl(injetada?: string): string {
  const valor = (injetada || Deno.env.get("DATABASE_URL") || Deno.env.get("SUPABASE_DB_URL"))?.trim();
  if (!valor) {
    throw new Error("DATABASE_URL ou SUPABASE_DB_URL é obrigatório e deve estar configurado no ambiente.");
  }
  return valor;
}

export function criarSqlClient(deps?: Dependencias): SqlClient {
  if (deps?.sqlClient) {
    return deps.sqlClient;
  }
  const dbUrl = obterDbUrl(deps?.dbUrl);
  return {
    async notificacaoExpirada(notificacaoId: string): Promise<boolean> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.notificacao_expirada(${notificacaoId}::uuid) as expirada
        `;
        return res[0]?.expirada === true;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async gravarFalhaPush(params: GravarFalhaPushParams): Promise<void> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        await sql`
          select privado.gravar_falha_push(
            p_notificacao_id => ${params.notificacaoId}::uuid,
            p_motivo => ${params.motivo}::text,
            p_permanente => ${params.permanente ?? false}::boolean,
            p_teto => ${params.teto ?? 5}::integer,
            p_proxima_tentativa_em => ${params.proximaTentativaEm ?? null}::timestamptz,
            p_enviada_em => ${params.enviadaEm ?? null}::timestamptz
          )
        `;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async gravarAceitePush(params: GravarAceitePushParams): Promise<void> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        await sql`
          select privado.gravar_aceite_push(
            p_notificacao_id => ${params.notificacaoId}::uuid,
            p_aceita_em => ${params.aceitaEm ?? null}::timestamptz,
            p_enviada_em => ${params.enviadaEm ?? null}::timestamptz
          )
        `;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async aparelhosQueRecebemChamada(aparelhos: AparelhoParaVersao[]): Promise<string[]> {
      if (aparelhos.length === 0) return [];
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const lista = aparelhos.map((a) => ({ id: a.id, plataforma: a.plataforma, versao_app: a.versao_app ?? null }));
        const res = await sql`
          select x.id
            from jsonb_to_recordset(${sql.json(lista)}) as x(id text, plataforma text, versao_app text)
           where privado.recurso_na_versao('chamada_direta', x.plataforma, x.versao_app)
        `;
        return res.map((r) => String(r.id));
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async aparelhosDeSessaoEncerrada(ids: string[]): Promise<string[]> {
      if (ids.length === 0) return [];
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select x.id
            from privado.aparelhos_de_sessao_encerrada(
                   array(select v::uuid from jsonb_array_elements_text(${sql.json(ids)}) v)) as x(id)
        `;
        return res.map((r) => String(r.id));
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async removerTokenFcm(token: string): Promise<number> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.remover_token_fcm(${token}::text) as removidos
        `;
        return Number(res[0]?.removidos ?? 0);
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async contextoDoPush(notificacaoId: string): Promise<Record<string, unknown>> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.contexto_do_push(${notificacaoId}::uuid) as contexto
        `;
        return (res[0]?.contexto ?? {}) as Record<string, unknown>;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async obterConteudoPushLembrete(
      turnoId: string,
      usuarioId: string,
      tipo: string,
    ): Promise<{ title: string; body: string } | null> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select privado.obter_conteudo_push_lembrete(
            ${turnoId}::uuid,
            ${usuarioId}::uuid,
            ${tipo}::text
          ) as conteudo
        `;
        return (res[0]?.conteudo as { title: string; body: string } | null) ?? null;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async reivindicarLotePendentes(limite: number): Promise<NotificacaoLinha[]> {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        const res = await sql`
          select
            id,
            usuario_id,
            tipo,
            referencia_id,
            payload,
            tentativas,
            estado_entrega,
            proxima_tentativa_em,
            urgente
          from privado.reivindicar_lote_push(${limite}::int)
        `;
        // deno-lint-ignore no-explicit-any
        return (res as any[]).map((r) => ({
          id: String(r.id),
          usuario_id: String(r.usuario_id),
          tipo: String(r.tipo),
          referencia_id: r.referencia_id ? String(r.referencia_id) : "",
          payload: (r.payload ?? {}) as Record<string, unknown>,
          tentativas: Number(r.tentativas ?? 0),
          estado_entrega: String(r.estado_entrega),
          proxima_tentativa_em: r.proxima_tentativa_em
            ? new Date(r.proxima_tentativa_em).toISOString()
            : null,
          urgente: r.urgente === true,
        }));
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
  };
}

export async function processarEnvioPush(
  req: Request,
  deps: Dependencias = {},
): Promise<Response> {
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ ok: false, erro: "metodo_nao_permitido" }), {
      status: 405,
      headers: { "Content-Type": "application/json" },
    });
  }

  const supabaseUrl = (deps.supabaseUrl || Deno.env.get("SUPABASE_URL"))?.trim();
  if (!supabaseUrl) {
    throw new Error("SUPABASE_URL é obrigatório e deve estar configurado no ambiente.");
  }
  const serviceRoleKey =
    (deps.serviceRoleKey || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"))?.trim();
  if (!serviceRoleKey) {
    throw new Error("SUPABASE_SERVICE_ROLE_KEY é obrigatório e deve estar configurado no ambiente.");
  }
  const fetchFn = deps.fetchFn || fetch;
  const prazoLeituraMs = deps.prazoLeituraMs ?? PRAZO_DE_LEITURA_MS;

  if (!segredoValido(req, deps.agendadorSecret)) {
    return new Response(JSON.stringify({ ok: false, erro: "nao_autorizado" }), {
      status: 401,
      headers: { "Content-Type": "application/json" },
    });
  }

  let corpo: Record<string, unknown> = {};
  try {
    corpo = await req.json();
  } catch {
    corpo = {};
  }

  const notificacaoId =
    typeof corpo?.notificacao_id === "string" ? corpo.notificacao_id : null;
  const limite =
    typeof corpo?.limite === "number" && Number.isFinite(corpo.limite)
      ? Math.max(1, Math.min(Math.floor(corpo.limite), LIMITE_MAXIMO_PUSH))
      : LIMITE_PADRAO_PUSH;

  if (notificacaoId && !UUID_REGEX.test(notificacaoId)) {
    return new Response(
      JSON.stringify({ ok: false, erro: "campo_invalido", campo: "notificacao_id" }),
      { status: 422, headers: { "Content-Type": "application/json" } },
    );
  }

  const sa = deps.serviceAccount || carregarContaDeServico();
  if (!sa) {
    return new Response(
      JSON.stringify({
        ok: false,
        erro: "fcm_service_account_nao_configurada",
        mensagem: "Conta de serviço FCM não configurada em segredo de ambiente.",
      }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }

  // Tempos por etapa (só números) e marca de instância fria, para medir a causa das rajadas lentas.
  // Nunca o token, nem conta de serviço, nem dado de pessoa: só ms e a marca.
  const agoraMs = deps.agoraMs ?? (() => Date.now());
  const fria = marcarUsoDaInstancia();
  const tInicioMs = performance.now();
  let msToken = 0;

  // Headers de acesso ao PostgREST com service_role
  const dbHeaders: Record<string, string> = {
    apikey: serviceRoleKey,
    Authorization: `Bearer ${serviceRoleKey}`,
    "Content-Type": "application/json",
    Prefer: "return=representation",
  };

  let sqlClient: SqlClient | undefined = deps.sqlClient;
  if (!sqlClient && (deps.dbUrl || Deno.env.get("DATABASE_URL") || Deno.env.get("SUPABASE_DB_URL"))) {
    try {
      sqlClient = criarSqlClient(deps);
    } catch {
      // Ignora erro se dbUrl não estiver configurado neste momento
    }
  }

  let notificacoes: NotificacaoLinha[] = [];
  let loteReivindicado = false;

  if (notificacaoId) {
    const res = await fetchFn(
      `${supabaseUrl}/rest/v1/notificacao?id=eq.${notificacaoId}&select=id,usuario_id,tipo,referencia_id,payload,tentativas,estado_entrega,proxima_tentativa_em,urgente`,
      { headers: dbHeaders },
    );
    if (!res.ok) {
      return new Response(
        JSON.stringify({ ok: false, erro: "erro_ao_buscar_notificacao" }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }
    notificacoes = await res.json();
  } else {
    // Processamento da fila de pendentes com SKIP LOCKED e visibility timeout (Item 15)
    // Se sqlClient fornece reivindicarLotePendentes, consome com bloqueio atômico para evitar push duplicado
    if (sqlClient && sqlClient.reivindicarLotePendentes) {
      try {
        notificacoes = await sqlClient.reivindicarLotePendentes(limite);
        loteReivindicado = true;
      } catch (err) {
        const errMensagem = err instanceof Error ? `${err.name}: ${err.message}` : String(err);
        console.error("Erro ao reivindicar lote com SKIP LOCKED:", errMensagem);
        return new Response(
          JSON.stringify({ ok: false, erro: "erro_ao_buscar_pendentes" }),
          { status: 500, headers: { "Content-Type": "application/json" } },
        );
      }
    } else {
      // Fallback para chamadas/mocks sem o método implementado
      const agoraIso = new Date().toISOString();
      const res = await fetchFn(
        `${supabaseUrl}/rest/v1/notificacao?estado_entrega=eq.pendente&or=(proxima_tentativa_em.is.null,proxima_tentativa_em.lte.${encodeURIComponent(agoraIso)})&order=enviada_em.asc&limit=${limite}&select=id,usuario_id,tipo,referencia_id,payload,tentativas,estado_entrega,proxima_tentativa_em,urgente`,
        { headers: dbHeaders },
      );
      if (!res.ok) {
        return new Response(
          JSON.stringify({ ok: false, erro: "erro_ao_buscar_pendentes" }),
          { status: 500, headers: { "Content-Type": "application/json" } },
        );
      }
      notificacoes = await res.json();
    }
  }

  if (notificacoes.length === 0) {
    return new Response(
      JSON.stringify({
        ok: true,
        processadas: 0,
        mensagem: "nenhuma_notificacao_pendente",
        tempos: { token_ms: 0, laco_ms: 0, total_ms: Math.round(performance.now() - tInicioMs) },
        fria,
      }),
      { status: 200, headers: { "Content-Type": "application/json" } },
    );
  }

  // O token do FCM é buscado SÓ quando houver ao menos um aparelho capaz no lote (um lote 100%
  // 'sem_dispositivo' ou 'versao_nao_suportada' nunca vai ao oauth2), e guardado em módulo entre
  // invocações da mesma instância. Um erro ao obtê-lo é tratado como antes: 500 falha_oauth_google,
  // e o lote volta pela fila. `foiToken` é 'falha' quando a obtenção falhou, para a resposta sair com os tempos.
  const contaFcm: FcmServiceAccount = sa;
  let accessToken: string | null = null;
  let renovouToken = false;
  // Quando a renovação falha, o token guardado está recusado e o Google está fora NESTA invocação:
  // o resto do lote não deve sair com esse token (nem gravar falha permanente). A marca vale para
  // todas as notificações seguintes da mesma invocação.
  let renovacaoFalhou = false;
  class FalhaOAuth extends Error {}
  async function garantirToken(forcar = false): Promise<string> {
    if (forcar) invalidarTokenDeAcesso();
    if (accessToken !== null && !forcar) return accessToken;
    const ini = performance.now();
    try {
      accessToken = await obterTokenDeAcesso(contaFcm, fetchFn, agoraMs(), undefined, deps.prazoFcmTokenMs);
    } catch (err) {
      const errMensagem = err instanceof Error ? `${err.name}: ${err.message}` : String(err);
      console.error("Erro ao autenticar no Google OAuth:", errMensagem);
      throw new FalhaOAuth();
    } finally {
      msToken += performance.now() - ini;
    }
    return accessToken;
  }

  sqlClient = sqlClient ?? criarSqlClient(deps);
  const loopInicioMs = performance.now();

  const relatorio: Array<{
    notificacao_id: string;
    status: string;
    detalhe?: string;
  }> = [];

  try {
  for (const n of notificacoes) {
    // 0. Não reenvia antes do vencimento do backoff exponencial. O lote reivindicado já
    // passou por esse filtro no banco (proxima_tentativa_em <= agora) e a coluna agora guarda
    // o lease, não um backoff: reavaliar aqui pularia todo item do lote.
    if (
      !loteReivindicado &&
      n.proxima_tentativa_em && new Date(n.proxima_tentativa_em).getTime() > Date.now()
    ) {
      relatorio.push({
        notificacao_id: n.id,
        status: "pendente",
        detalhe: "aguardando_backoff",
      });
      continue;
    }

    // 1. Verifica se a vaga ou turno já iniciou (sem reenviar depois do início)
    const expirada = await sqlClient.notificacaoExpirada(n.id);
    if (expirada) {
      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: "vaga_ou_turno_ja_iniciado",
        permanente: true,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: "falhou",
        detalhe: "vaga_ou_turno_ja_iniciado",
      });
      continue;
    }

    // 2. Busca todos os aparelhos registrados da conta destinatária. Se a LEITURA falha (rede, 5xx),
    // não se sabe se há aparelho: é erro passageiro, com backoff, e não "sem_dispositivo" permanente
    // (D-19: no frila-dev o aviso da casa falhou assim com 1 aparelho registrado).
    let aparelhos: Array<{ id: string; token_fcm: string; plataforma: string; vinculo_id?: string; versao_app?: string | null }>;
    try {
      const dispRes = await fetchFn(
        `${supabaseUrl}/rest/v1/dispositivo?usuario_id=eq.${n.usuario_id}&select=id,token_fcm,plataforma,vinculo_id,versao_app`,
        // Com prazo, inclusive o do corpo: pendurada, esta leitura seguraria o lote. Vencido, cai no catch e volta à fila.
        { headers: dbHeaders, signal: AbortSignal.timeout(prazoLeituraMs) },
      );
      if (!dispRes.ok) throw new Error(`dispositivo_http_${dispRes.status}`);
      const lidos = await dispRes.json();
      if (!Array.isArray(lidos)) throw new Error("dispositivo_resposta_invalida");
      aparelhos = lidos;
    } catch (_e) {
      const novaTentativa = n.tentativas + 1;
      const teto = 5;
      const atingiuTeto = novaTentativa >= teto;
      const proximaTentativa = atingiuTeto ? null : calcularProximaTentativa(novaTentativa);
      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: "erro_transitorio: leitura_de_aparelho",
        permanente: false,
        teto: teto,
        proximaTentativaEm: proximaTentativa ? proximaTentativa.toISOString() : null,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: atingiuTeto ? "falhou" : "pendente",
        detalhe: "erro_transitorio: leitura_de_aparelho",
      });
      continue;
    }

    // Aparelho cuja sessão acabou não recebe. Só sai quem o banco aponta: se a conferência falhar ou passar do prazo, o aviso
    // sai para todos, porque perder um aviso de turno é pior que mandar um a mais.
    if (aparelhos.length > 0 && sqlClient.aparelhosDeSessaoEncerrada) {
      let prazo: ReturnType<typeof setTimeout> | undefined;
      try {
        const fora = new Set(
          await Promise.race([
            sqlClient.aparelhosDeSessaoEncerrada(aparelhos.map((a) => a.id)),
            new Promise<never>((_, falhar) => {
              prazo = setTimeout(() => falhar(new Error("prazo")), prazoLeituraMs);
            }),
          ]),
        );
        aparelhos = aparelhos.filter((a) => !fora.has(a.id));
      } catch (_e) {
        console.warn("conferencia_de_sessao_falhou");
      } finally {
        clearTimeout(prazo);
      }
    }

    // B5e / CD-RF13, revisto na 0.2.66 (portão (c) do corte por versão): o aviso de chamada direta só
    // sai para aparelho cuja versao_app alcança o mínimo de chamada_direta da plataforma, o mesmo que
    // decide recursos.chamada_direta em configuracao_do_app e que chamar_profissional exige. Quem
    // decide é o banco (privado.recurso_na_versao). Sem a consulta, nada sai: fechado por padrão,
    // como o resto do corte. Se a consulta falhar, também nada sai agora, mas o aviso volta com
    // backoff, como erro transitório: uma falha de rede não vira "versão não suportada" para sempre.
    if (n.tipo.startsWith("chamada_") && aparelhos.length > 0) {
      let recebem: Set<string>;
      try {
        recebem = new Set(
          sqlClient.aparelhosQueRecebemChamada ? await sqlClient.aparelhosQueRecebemChamada(aparelhos) : [],
        );
      } catch (_e) {
        const novaTentativa = n.tentativas + 1;
        const teto = 5;
        const atingiuTeto = novaTentativa >= teto;
        const proximaTentativa = atingiuTeto ? null : calcularProximaTentativa(novaTentativa);
        await sqlClient.gravarFalhaPush({
          notificacaoId: n.id,
          motivo: "erro_transitorio: versao_do_aparelho",
          permanente: false,
          teto: teto,
          proximaTentativaEm: proximaTentativa ? proximaTentativa.toISOString() : null,
        });
        relatorio.push({
          notificacao_id: n.id,
          status: atingiuTeto ? "falhou" : "pendente",
          detalhe: "erro_transitorio: versao_do_aparelho",
        });
        continue;
      }
      aparelhos = aparelhos.filter((a) => recebem.has(a.id));
    }

    if (aparelhos.length === 0) {
      // Usuário sem nenhum aparelho registrado ou suportado
      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: n.tipo.startsWith("chamada_") ? "versao_nao_suportada" : "sem_dispositivo",
        permanente: true,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: "falhou",
        detalhe: n.tipo.startsWith("chamada_") ? "versao_nao_suportada" : "sem_dispositivo",
      });
      continue;
    }

    // 3. Monta o payload do FCM aplicando whitelist estrita (RN15)
    const payloadCompleto = {
      ...(n.payload ?? {}),
      urgente: n.urgente || (n.payload?.urgente === true),
      referencia_id: n.referencia_id,
    };
    // O lote sai um por vez: uma leitura sem prazo seguraria todos os avisos de trás. O sinal vale também para o corpo.
    const consultar = (caminho: string) =>
      fetchFn(`${supabaseUrl}/rest/v1/${caminho}`, { headers: dbHeaders, signal: AbortSignal.timeout(prazoLeituraMs) });
    const variaveis = await buscarVariaveisDoTexto(n.tipo, payloadCompleto, consultar);
    if (TIPOS_QUE_DEPENDEM_DO_LADO.has(n.tipo) || variaveis.canceladoPelaEquipe) {
      const lado = await perfilDaConta(n.usuario_id, consultar);
      variaveis.paraACasa = lado === "contratante";
      if (lado) variaveis.lado = lado;
    }
    if (n.urgente === true) {
      variaveis.urgente = true;
    }

    if (n.tipo === "vagas_agrupadas") {
      // A contagem da agrupada (RN23). Sem ela, o texto cai na Opção B da planilha, que
      // não tem número: melhor um push sem contagem do que push nenhum.
      try {
        if (sqlClient.contextoDoPush) {
          const ctx = await sqlClient.contextoDoPush(n.id);
          if (ctx && typeof ctx.quantidade === "number") {
            variaveis.quantidade = ctx.quantidade;
          }
        }
      } catch (_e) {
        // segue sem contagem
      }
    }

    let { title, body } = titulosECorposPorTipo(n.tipo, payloadCompleto, variaveis);

    if (n.tipo === "lembrete_24h" || n.tipo === "lembrete_3h") {
      try {
        if (sqlClient.obterConteudoPushLembrete && (!variaveis.funcao || !variaveis.estabelecimento)) {
          const dados = await sqlClient.obterConteudoPushLembrete(
            n.referencia_id,
            n.usuario_id,
            n.tipo,
          );
          if (dados && typeof dados.title === "string" && typeof dados.body === "string") {
            title = dados.title;
            body = dados.body;
          }
        }
      } catch (_e) {
        // Mantém fallback seguro
      }
    }
    const dataStrings = filtrarDataPayloadFcm(n.tipo, n.payload);

    let algumAceite = false;
    let algumUnregistered = false;
    let erroUltimo = "";
    let algumTransient = false;

    // Registra o instante real do envio ao FCM para fins de medição da RNF02
    const instanteEnvio = new Date().toISOString();

    // 4. Envia para cada aparelho
    for (const disp of aparelhos) {
      const dataParaDispositivo = { ...dataStrings };
      if (disp.vinculo_id) {
        dataParaDispositivo.vinculo_id = disp.vinculo_id;
      }
      if (disp.plataforma === "android") {
        dataParaDispositivo.titulo = title;
        dataParaDispositivo.corpo = body;
      }
      const enviarPara = (tok: string): Promise<FcmSendResult> =>
        sendFcmMessage(
          sa.project_id,
          tok,
          {
            token: disp.token_fcm,
            title,
            body,
            data: dataParaDispositivo,
            plataforma: disp.plataforma,
          },
          { apiUrl: deps.fcmApiUrl, fetchFn, prazoEnvioMs: deps.prazoFcmEnvioMs },
        );
      // Busca o token só agora (há aparelho capaz). O FCM recusa com 401 um token vencido no meio do uso:
      // descarta o do cache, renova UMA vez na invocação e tenta de novo (sem laço). Os cuidados, pensando
      // no LOTE inteiro, não só no aparelho da vez:
      //  - nem todo 401 é do token: THIRD_PARTY_AUTH_ERROR é a chave do iPhone errada no Firebase. É o único
      //    401 que vira falha permanente por aparelho; não renova (renovar só jogaria fora um token bom).
      //  - 401 de token (UNAUTHENTICATED) NUNCA vira falha permanente: ou a renovação resolve (resend 200),
      //    ou é falha passageira e a notificação volta pela fila. Permanente aqui seria aviso perdido sem volta.
      //  - se a renovação falhar, marca `renovacaoFalhou` e o resto do lote não sai mais ao FCM com o token
      //    recusado: cada aparelho seguinte, nesta e nas próximas notificações da invocação, é falha passageira.
      let resultado: FcmSendResult;
      if (renovacaoFalhou) {
        resultado = { ok: false, status: 0, transient: true, error: "renovacao_oauth_falhou" };
      } else {
        resultado = await enviarPara(await garantirToken());
        if (resultado.status === 401 && resultado.error !== "THIRD_PARTY_AUTH_ERROR") {
          if (!renovouToken) {
            renovouToken = true;
            try {
              resultado = await enviarPara(await garantirToken(true));
            } catch (err) {
              if (err instanceof FalhaOAuth) {
                renovacaoFalhou = true;
                resultado = { ok: false, status: 0, transient: true, error: "renovacao_oauth_falhou" };
              } else {
                throw err;
              }
            }
          }
          // Sobrou um 401 de token (a renovação já foi usada nesta invocação, ou o token renovado também
          // foi recusado): problema de token do lote inteiro, nunca permanente por aparelho — passageira.
          if (resultado.status === 401 && resultado.error !== "THIRD_PARTY_AUTH_ERROR") {
            resultado = { ok: false, status: 0, transient: true, error: "oauth_token_recusado" };
          }
        }
      }

      if (resultado.ok) {
        algumAceite = true;
      } else {
        erroUltimo = resultado.error || "erro_desconhecido";
        if (resultado.unregistered) {
          algumUnregistered = true;
          // 404/410 UNREGISTERED remove o token do banco
          await sqlClient.removerTokenFcm(disp.token_fcm);
        }
        if (resultado.transient) {
          algumTransient = true;
        }
      }
    }

    // 5. Atualiza o estado da notificação
    if (algumAceite) {
      // 200 grava o aceite com instante real do envio e do aceite
      const instanteAceite = new Date().toISOString();
      await sqlClient.gravarAceitePush({
        notificacaoId: n.id,
        enviadaEm: instanteEnvio,
        aceitaEm: instanteAceite,
      });
      relatorio.push({ notificacao_id: n.id, status: "enviada" });
    } else if (algumUnregistered && aparelhos.length === 1) {
      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: "UNREGISTERED",
        permanente: true,
        enviadaEm: instanteEnvio,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: "falhou",
        detalhe: "UNREGISTERED",
      });
    } else if (algumTransient) {
      // Erro transitório faz nova tentativa com backoff exponencial e teto de 5
      const novaTentativa = n.tentativas + 1;
      const teto = 5;
      const atingiuTeto = novaTentativa >= teto;
      const proximaTentativa = atingiuTeto
        ? null
        : calcularProximaTentativa(novaTentativa);

      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: `erro_transitorio: ${erroUltimo}`,
        permanente: false,
        teto: teto,
        proximaTentativaEm: proximaTentativa ? proximaTentativa.toISOString() : null,
        enviadaEm: instanteEnvio,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: atingiuTeto ? "falhou" : "pendente",
        detalhe: `erro_transitorio: ${erroUltimo}`,
      });
    } else {
      if (erroUltimo === "NOT_FOUND") {
        console.error(`[ALERTA_CONFIG_FCM] Falha de configuração detectada no FCM: ${erroUltimo}`);
      }
      await sqlClient.gravarFalhaPush({
        notificacaoId: n.id,
        motivo: erroUltimo || "falha_envio",
        permanente: true,
        enviadaEm: instanteEnvio,
      });
      relatorio.push({
        notificacao_id: n.id,
        status: "falhou",
        detalhe: erroUltimo,
      });
    }
  }
  } catch (err) {
    if (err instanceof FalhaOAuth) {
      return new Response(
        JSON.stringify({
          ok: false,
          erro: "falha_oauth_google",
          tempos: {
            token_ms: Math.round(msToken),
            laco_ms: Math.round(performance.now() - loopInicioMs),
            total_ms: Math.round(performance.now() - tInicioMs),
          },
          fria,
        }),
        { status: 500, headers: { "Content-Type": "application/json" } },
      );
    }
    throw err;
  }

  return new Response(
    JSON.stringify({
      ok: true,
      processadas: notificacoes.length,
      relatorio,
      // Só números e a marca de instância fria — nunca token, conta de serviço, aparelho ou dado de pessoa.
      tempos: {
        token_ms: Math.round(msToken),
        laco_ms: Math.round(performance.now() - loopInicioMs),
        total_ms: Math.round(performance.now() - tInicioMs),
      },
      fria,
    }),
    { status: 200, headers: { "Content-Type": "application/json" } },
  );
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    return await processarEnvioPush(req);
  });
}
