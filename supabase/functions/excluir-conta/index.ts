// Edge Function excluir-conta (cartão OrS9gEfU).
//
// Obrigatória na App Store (5.1.1(v)).
// 1. Valida a confirmação explícita no corpo ({ confirmar: true }).
// 2. Valida o token JWT em auth/v1/user.
// 3. Numa transação só: anonimiza e cancela turnos via privado.excluir_conta(uuid) e apaga a
//    credencial em auth.users. Ou sai a conta inteira, ou não sai nada.
// 4. Se veio o código do "Entrar com a Apple", revoga os tokens em segundo plano (ver apple.ts).
// 5. Se a exclusão parou porque a guarda da apuração não se gravou, avisa a equipe por e-mail (ver aviso.ts).
//
// Tudo até a resposta divide um prazo único, menor que os 15 s que os apps esperam.

import postgres from "npm:postgres@3.4.4";
import { validarFormatoBearer } from "../_compartilhado/auth.ts";
import { comCors } from "../_compartilhado/cors.ts";
import { avisarExclusaoParada, pecaSemGuarda } from "./aviso.ts";
import { ConfigApple, identidadesApple, PRAZO_APPLE_MS, RegistroApple, revogarApple } from "./apple.ts";
import type { Enviar } from "../enviar-email/provedor.ts";

export interface Erro {
  code: string;
  message: string;
  details: string | null;
}

export interface SqlClient {
  // Registra o pedido de exclusão numa transação própria, antes de `query`. É chamada
  // separada de propósito: `privado.excluir_conta` roda inteira numa transação, e quando ela
  // volta atrás leva junto tudo que escreveu. Registrar dentro dela não deixaria rastro
  // nenhum (cartão SHUDSozj, RF25).
  registrarPedido: (userId: string, prazo: Prazo) => Promise<void>;
  // Anonimiza os dados e apaga a credencial numa transação só, que não é confirmada depois do prazo.
  query: (userId: string, prazo: Prazo) => Promise<{ dados: Record<string, unknown> }>;
  // Revogação que falhou por culpa nossa ou da Apple (ver `pedeAlerta`) vai para `privado.falha_execucao`,
  // que o `verificar_saude` transforma em alerta à equipe. O registro não leva conta nem credencial.
  registrarFalhaDaApple: (detalhes: RegistroApple) => Promise<void>;
  // O aviso à equipe entra na conta de e-mails do dia depois de sair.
  contarEmail?: (classe: "critico") => Promise<void>;
}

/**
 * Prazo único da exclusão, contado da chegada do pedido: a leitura da sessão e o banco gastam do mesmo
 * tempo. Vencido, a transação não é confirmada e nada foi excluído.
 */
export const TIMEOUT_PADRAO_MS = 10_000;

/**
 * Quanto a resposta ainda espera, depois do prazo, por um COMMIT que saiu no último instante. Com ela, o
 * pior caso é 12 s, e os apps desistem em 15 s.
 */
export const FOLGA_DO_COMMIT_MS = 2_000;

export interface Prazo {
  sinal: AbortSignal;
  /** Quanto falta, em ms. Nunca zero: no Postgres, `statement_timeout = 0` é "sem limite". */
  restanteMs: () => number;
}

function abrirPrazo(ms: number): Prazo {
  const fim = performance.now() + ms;
  return {
    sinal: AbortSignal.timeout(ms),
    restanteMs: () => Math.max(1, Math.ceil(fim - performance.now())),
  };
}

/** A resposta saiu pelo teto, e a tarefa continua: ela ainda pode se concluir. */
class SemRespostaDoBanco extends Error {}

// O banco já tem o prazo dele (`statement_timeout`); isto cobre a conexão que parou de responder, em que
// nem o erro do banco chega.
async function comTeto<T>(tarefa: Promise<T>, prazo: Prazo): Promise<T> {
  let relogio: ReturnType<typeof setTimeout> | undefined;
  const teto = new Promise<never>((_, recusar) => {
    relogio = setTimeout(() => {
      console.error("excluir-conta: o banco não respondeu dentro do prazo");
      recusar(new SemRespostaDoBanco());
    }, prazo.restanteMs() + FOLGA_DO_COMMIT_MS);
  });
  try {
    return await Promise.race([tarefa, teto]);
  } finally {
    clearTimeout(relogio);
  }
}

export interface HandlerDeps {
  // Lista de origens aceitas pelo CORS; ausente, vale CORS_ORIGENS_PERMITIDAS do ambiente.
  origensCors?: string;
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
  timeoutMs?: number;
  apple?: ConfigApple;
  prazoAppleMs?: number;
  enviar?: Enviar;
}

// Existe no runtime das Edge Functions; no Deno de teste, não.
//   https://supabase.com/docs/guides/functions/background-tasks
type ComEdgeRuntime = { EdgeRuntime?: { waitUntil(tarefa: Promise<unknown>): void } };

// Vira alerta o que é do nosso lado ou da Apple; o que depende só do que o app ou a pessoa mandou fica
// no log. `invalid_grant` na troca é o caso de dois pedidos juntos com o mesmo código, que a Apple aceita
// uma vez só. Atenção: a Apple responde o mesmo para código vencido já na primeira chamada, e esse caso
// também fica sem alerta.
const SO_NO_LOG = ["pedido_invalido", "sem_identidade_apple", "outra_conta_apple"];
const pedeAlerta = (falha: RegistroApple) =>
  !SO_NO_LOG.includes(falha.motivo ?? "") && !(falha.passo === "troca" && falha.erro === "invalid_grant");

function resposta(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function obterVariavel(nome: string, injetada?: string): string {
  const valor = (injetada ?? Deno.env.get(nome))?.trim();
  if (!valor) {
    throw new Error(`${nome} é obrigatório e deve estar configurado no ambiente.`);
  }
  return valor;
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
      return resposta(status, corpoErro);
    } catch {
      // Mensagem não é JSON: trata como erro interno sem ecoar texto cru do banco (RN15 / AUDITORIA-EDGE-SEG.md)
      console.error("excluir-conta: erro interno ao executar operacao no banco");
      return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
    }
  }
  console.error("excluir-conta: erro interno ao executar operacao no banco");
  return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
}

/** Roda `corpo` numa transação que só é confirmada dentro do prazo. */
async function transacaoNoPrazo<T>(
  dbUrl: string,
  prazo: Prazo,
  corpo: (tx: postgres.TransactionSql, renovarLimite: () => Promise<unknown>) => Promise<T>,
): Promise<T> {
  const sql = postgres(dbUrl, { max: 1, connect_timeout: Math.min(5, prazo.restanteMs() / 1000) });
  try {
    const resultado = await sql.begin(async (tx) => {
      // O `statement_timeout` vale por instrução: antes de cada uma, passa a ser o que falta do prazo.
      const renovarLimite = async () => {
        await tx`select set_config('statement_timeout', ${String(prazo.restanteMs())}, true)`;
      };
      await renovarLimite();
      const valor = await corpo(tx, renovarLimite);
      // Última parada antes do COMMIT: daqui em diante o servidor já não pode voltar atrás.
      prazo.sinal.throwIfAborted();
      return valor;
    });
    return resultado as T;
  } finally {
    // Sem esperar: com a transação decidida, fechar a conexão não pode atrasar a resposta.
    sql.end({ timeout: 2 }).catch(() => {});
  }
}

function criarSqlClient(deps?: HandlerDeps): SqlClient {
  if (deps?.sqlClient) {
    return deps.sqlClient;
  }
  const dbUrl = obterVariavel("SUPABASE_DB_URL", deps?.dbUrl);
  return {
    // Conexão própria, e portanto transação própria: é isso que faz o registro sobreviver ao
    // rollback da exclusão. Se as duas chamadas dividissem a transação, o rastro voltaria
    // atrás com ela e nada teria mudado.
    registrarPedido: (id: string, prazo: Prazo) =>
      transacaoNoPrazo(dbUrl, prazo, async (tx) => {
        await tx`
          select privado.registrar_pedido_de_exclusao(${id}::uuid)
        `;
      }),
    // A credencial sai pelo banco, e não pela Admin API, para caber na mesma transação: pela API ela era
    // um segundo passo, que podia falhar ou demorar com os dados já anonimizados. Sessões, identidades e
    // aparelhos lembrados saem junto, por `on delete cascade`. Credencial que já não existe não é erro.
    query: (id: string, prazo: Prazo) =>
      transacaoNoPrazo(dbUrl, prazo, async (tx, renovarLimite) => {
        const res = await tx`
          select privado.excluir_conta(${id}::uuid) as dados
        `;
        await renovarLimite();
        await tx`
          delete from auth.users where id = ${id}::uuid
        `;
        return { dados: (res[0]?.dados ?? {}) as Record<string, unknown> };
      }),
    async contarEmail(classe) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        await sql`select privado.contar_email(${classe}::text)`;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
    async registrarFalhaDaApple(detalhes: RegistroApple) {
      const sql = postgres(dbUrl, { max: 1, connect_timeout: 5 });
      try {
        await sql`
          select privado.registrar_falha_execucao(
            'excluir_conta'::text, 'apple_nao_revogada'::text, ${sql.json({ ...detalhes })}::jsonb
          )
        `;
      } finally {
        await sql.end({ timeout: 2 });
      }
    },
  };
}

export function handler(req: Request, deps?: HandlerDeps): Promise<Response> {
  return comCors(req, deps?.origensCors, () => tratar(req, deps));
}

async function tratar(req: Request, deps?: HandlerDeps): Promise<Response> {
  const prazo = abrirPrazo(deps?.timeoutMs ?? TIMEOUT_PADRAO_MS);

  if (req.method !== "POST") {
    return resposta(405, { code: "metodo_nao_permitido", message: "metodo_nao_permitido", details: null });
  }

  const autorizacao = req.headers.get("Authorization") ?? "";
  if (!validarFormatoBearer(autorizacao)) {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }

  let corpo: { confirmar?: unknown; apple_authorization_code?: unknown; apple_origem?: unknown };
  try {
    corpo = await req.json();
  } catch {
    return resposta(422, { code: "campo_obrigatorio", message: "campo_obrigatorio", details: "confirmar" });
  }
  if (corpo?.confirmar !== true) {
    return resposta(422, { code: "campo_obrigatorio", message: "campo_obrigatorio", details: "confirmar" });
  }

  const fetchFn = deps?.fetchFn ?? fetch;
  const origem = obterVariavel("SUPABASE_URL", deps?.supabaseUrl);
  const anon = obterVariavel("SUPABASE_ANON_KEY", deps?.anonKey);
  const sqlClient = criarSqlClient(deps);

  // 1. Valida o token e obtém identidade do usuário no Supabase Auth
  let usuarioRes: Response;
  try {
    usuarioRes = await fetchFn(`${origem}/auth/v1/user`, {
      headers: {
        apikey: anon,
        Authorization: autorizacao,
        "Content-Type": "application/json",
      },
      signal: prazo.sinal,
    });
  } catch (_err) {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  if (!usuarioRes.ok) {
    // Auth fora do ar (5xx) não é token inválido: 401 derrubaria a sessão de quem só o pegou num mau momento. Como o timeout, a falha
    // de rede e o corpo ilegível logo acima e abaixo, é 502 erro_interno. 4xx do Auth é token recusado.
    if (usuarioRes.status >= 500) {
      return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
    }
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }

  // As identidades são lidas aqui, antes de a conta ser anonimizada ou apagada.
  let usuario: { id?: unknown; identities?: unknown };
  try {
    usuario = (await usuarioRes.json()) as { id?: unknown; identities?: unknown };
  } catch {
    return resposta(502, { code: "erro_interno", message: "erro_interno", details: null });
  }

  if (typeof usuario.id !== "string") {
    return resposta(401, { code: "nao_autenticado", message: "nao_autenticado", details: null });
  }
  const userId = usuario.id;

  // 2. Registra o pedido antes de tentar a exclusão, em transação própria.
  //
  // Falha fechado: sem conseguir registrar, a exclusão não é tentada. Excluir sem rastro é
  // exatamente o defeito que o cartão SHUDSozj conserta, e trocá-lo por "excluiu e ninguém
  // soube" seria manter o problema com outra aparência. O titular pode repetir a chamada; o
  // registro é idempotente por conta.
  try {
    await comTeto(sqlClient.registrarPedido(userId, prazo), prazo);
  } catch {
    return resposta(500, { code: "erro_interno", message: "erro_interno", details: null });
  }

  // A ligação com a Apple é desfeita depois da exclusão, que é o ponto sem volta: exclusão que falhou ou foi
  // recusada (409) não gasta o código nem revoga. Nunca lança (ver apple.ts).
  const desfazerApple = () =>
    revogarApple(
      {
        codigo: corpo.apple_authorization_code,
        origem: corpo.apple_origem,
        identidades: identidadesApple(usuario.identities),
      },
      { fetchFn, config: deps?.apple, prazoMs: deps?.prazoAppleMs ?? PRAZO_APPLE_MS },
    ).then(async (falha) => {
      if (!falha || !pedeAlerta(falha)) return;
      try {
        await sqlClient.registrarFalhaDaApple(falha);
      } catch {
        // Sem detalhe: a mensagem do driver pode trazer a URL do banco.
        console.error("excluir-conta: não gravei o rastro da falha da Apple");
      }
    }).catch(() => {
      // Rede de segurança: a promessa em segundo plano não pode rejeitar.
      console.error("excluir-conta: a revogação da Apple parou num erro inesperado");
    });
  const runtime = (globalThis as ComEdgeRuntime).EdgeRuntime;

  // 3. Anonimiza os dados e apaga a credencial, tudo ou nada. Erro daqui quer dizer conta intacta, com uma
  // exceção que o servidor não elimina: o COMMIT que valeu e cuja confirmação se perdeu ou passou do teto.
  const exclusao = sqlClient.query(userId, prazo);
  let dadosExclusao: Record<string, unknown>;
  try {
    const res = await comTeto(exclusao, prazo);
    dadosExclusao = res.dados;
  } catch (err: unknown) {
    // A resposta é a mesma de qualquer outra falha, e não espera o aviso: nem o corpo nem a demora dizem o motivo.
    const avisar = async (falha: unknown) => {
      const g = pecaSemGuarda(falha);
      if (g) await avisarExclusaoParada(userId, g.peca, g.verificada, deps?.enviar, sqlClient.contarEmail);
    };
    if (err instanceof SemRespostaDoBanco) {
      // Passou do teto, mas ainda pode se concluir: se a conta sair, a ligação com a Apple sai também.
      runtime?.waitUntil(exclusao.then(desfazerApple, avisar));
    } else if (pecaSemGuarda(err)) {
      const aviso = avisar(err);
      runtime?.waitUntil(aviso);
      if (!runtime) await aviso;
    }
    return tratarErroBanco(err);
  }

  // 4. Não é esperada: a Apple não disputa tempo com a exclusão. Depois da resposta, o `waitUntil` segura o
  // worker até ela terminar.
  const revogacao = desfazerApple();
  runtime?.waitUntil(revogacao);

  // Sem `EdgeRuntime` não há segundo plano: espera, para a revogação não ficar pela metade.
  if (!runtime) await revogacao;

  return resposta(202, dadosExclusao);
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => {
    return await handler(req);
  });
}
