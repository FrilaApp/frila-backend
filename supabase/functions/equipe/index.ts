// Edge Function equipe: a área da equipe Frila, usada só pela web (contrato 0.2.152).
//
// Roteador fino: confere o token em auth/v1/user e chama UMA função `privado.equipe_*`, que decide tudo (lista, código, termo,
// parte, estado do caso) e devolve o status e o corpo. Aqui ficam só três coisas que o banco não faz: responder a quem está fora
// como a uma rota que não existe, mandar o código por e-mail e dar forma às respostas.
//
// Quem está fora (sem sessão, sessão vencida, fora da lista, rota ou método que não existe) recebe o mesmo 404 do gateway para uma
// função que não existe. Nada do pedido nem da resposta vai para o registro da função: nem relato, nem código, nem e-mail.

import postgres from "npm:postgres@3.4.4";
import { extrairBearerToken } from "../_compartilhado/auth.ts";
import { criarEnvioSmtp, Enviar, lerConfiguracaoSmtp, validarDestinatario } from "../enviar-email/provedor.ts";

/** Rota (o que vem depois de `/equipe/`) e a função do banco que responde por ela. */
export const ROTAS = {
  "entrada": "equipe_entrada",
  "codigo": "equipe_pedir_codigo",
  "codigo/confirmar": "equipe_confirmar_codigo",
  "termo": "equipe_aceitar_termo",
  "sair": "equipe_sair",
  "fila": "equipe_fila",
  "caso": "equipe_caso_abrir",
  "caso/assumir": "equipe_assumir",
  "caso/passar": "equipe_passar",
  "caso/mostrar-quem-denunciou": "equipe_mostrar_quem_denunciou",
} as const;

export type Funcao = (typeof ROTAS)[keyof typeof ROTAS];

export interface Resultado {
  status: number;
  fora?: boolean;
  corpo?: unknown;
  code?: string;
  details?: string | null;
  caso?: unknown;
  // Só quando um código novo sai: nunca vai ao cliente.
  codigo?: string;
  para?: string;
}

export interface SqlClient {
  chamar: (funcao: Funcao, conta: string, sessao: string, corpo: string) => Promise<Resultado>;
  codigoNaoSaiu: (conta: string) => Promise<void>;
  // O e-mail da área da equipe sai sempre, e entra na conta do dia depois de sair.
  contarEmail: (classe: "equipe") => Promise<void>;
}

export interface HandlerDeps {
  fetchFn?: typeof fetch;
  sqlClient?: SqlClient;
  enviar?: Enviar;
  supabaseUrl?: string;
  anonKey?: string;
  dbUrl?: string;
  timeoutMs?: number;
}

/** A resposta do gateway para uma função que não existe. Nada nela depende de quem chamou nem do que foi pedido. */
export function rotaInexistente(): Response {
  return new Response(JSON.stringify({ code: "NOT_FOUND", message: "Requested function was not found" }), {
    status: 404,
    headers: { "Content-Type": "application/json", "sb-error-code": "NOT_FOUND" },
  });
}

function resposta(status: number, corpo: unknown): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

function recusa(status: number, code: string, details: string | null = null, extra: Record<string, unknown> = {}): Response {
  return resposta(status, { code, message: code, details, hint: null, ...extra });
}

export function rotaDe(url: string): Funcao | null {
  const caminho = new URL(url).pathname;
  const achou = /^(?:\/functions\/v1)?\/equipe\/(.+?)\/?$/.exec(caminho);
  if (!achou || !Object.hasOwn(ROTAS, achou[1])) return null;
  return ROTAS[achou[1] as keyof typeof ROTAS];
}

/** O `session_id` do token. Só se lê depois que o Auth aceitou o token, que é quem confere a assinatura. */
export function sessaoDoToken(token: string): string | null {
  try {
    const meio = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const dados = JSON.parse(atob(meio + "=".repeat((4 - (meio.length % 4)) % 4)));
    return typeof dados.session_id === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(dados.session_id) ? dados.session_id : null;
  } catch {
    return null;
  }
}

// O `jsonb` do banco não aceita NUL nem meio par substituto, e a conversão falha antes de a porta conferir a lista.
function recusadoPeloBanco(texto: string): boolean {
  return texto.includes("\0") || /\p{Surrogate}/u.test(texto);
}

/** O corpo que segue para o banco: o JSON de volta em texto, ou `null` quando não é JSON que o banco aceite. */
export function corpoParaOBanco(texto: string): string {
  if (texto.length > 4_000) return "null";
  try {
    return JSON.stringify(JSON.parse(texto === "" ? "{}" : texto, (chave, valor) => {
      if (recusadoPeloBanco(chave) || (typeof valor === "string" && recusadoPeloBanco(valor))) throw new SyntaxError("texto");
      return valor;
    }));
  } catch {
    return "null";
  }
}

export function emailDoCodigo(para: string, codigo: string) {
  return {
    para,
    assunto: "Frila: código da área da equipe",
    texto: [
      `Seu código para entrar na área da equipe: ${codigo}`,
      "",
      "Ele vale por 10 minutos. Não passe para ninguém. Se não foi você quem pediu, avise a equipe.",
      "",
      "Equipe Frila",
      "frilabr.com",
    ].join("\n"),
  };
}

function criarSqlClient(dbUrl: string, timeoutMs: number): SqlClient {
  const abrir = () =>
    postgres(dbUrl, {
      max: 1,
      prepare: false,
      connect_timeout: Math.ceil(timeoutMs / 1000),
      connection: { statement_timeout: timeoutMs },
      onnotice: () => {},
    });
  return {
    async chamar(funcao, conta, sessao, corpo) {
      // O nome da função sai da tabela ROTAS, nunca do pedido.
      const sql = abrir();
      try {
        const [linha] = await sql.unsafe(
          `select privado.${funcao}($1::uuid, $2::uuid, $3::text::jsonb) as r`,
          [conta, sessao, corpo],
        );
        return linha.r as Resultado;
      } finally {
        await sql.end({ timeout: 1 });
      }
    },
    async contarEmail(classe) {
      const sql = abrir();
      try {
        await sql`select privado.contar_email(${classe}::text)`;
      } finally {
        await sql.end({ timeout: 1 });
      }
    },
    async codigoNaoSaiu(conta) {
      const sql = abrir();
      try {
        await sql`select privado.equipe_codigo_nao_saiu(${conta}::uuid)`;
      } finally {
        await sql.end({ timeout: 1 });
      }
    },
  };
}

export async function handler(req: Request, deps: HandlerDeps = {}): Promise<Response> {
  const funcao = rotaDe(req.url);
  const token = extrairBearerToken(req.headers.get("Authorization"));
  if (!funcao || req.method !== "POST" || !token) return rotaInexistente();

  const supabaseUrl = (deps.supabaseUrl ?? Deno.env.get("SUPABASE_URL") ?? "").trim();
  const anonKey = (deps.anonKey ?? Deno.env.get("SUPABASE_ANON_KEY") ?? "").trim();
  const dbUrl = (deps.dbUrl ?? Deno.env.get("SUPABASE_DB_URL") ?? "").trim();
  const timeoutMs = deps.timeoutMs ?? 8_000;
  if (!supabaseUrl || !anonKey || (!deps.sqlClient && !dbUrl)) return recusa(503, "indisponivel");

  let conta: string;
  try {
    const r = await (deps.fetchFn ?? fetch)(`${supabaseUrl}/auth/v1/user`, {
      headers: { "Authorization": `Bearer ${token}`, "apikey": anonKey },
      signal: AbortSignal.timeout(timeoutMs),
    });
    if (r.status >= 500) return recusa(503, "indisponivel");
    if (!r.ok) {
      await r.body?.cancel();
      return rotaInexistente();
    }
    conta = (await r.json()).id;
  } catch {
    return recusa(503, "indisponivel");
  }
  const sessao = sessaoDoToken(token);
  if (typeof conta !== "string" || !sessao) return rotaInexistente();

  // Corpo que o banco não leria segue como `null`: o banco confere primeiro quem chama, e só então o que veio.
  let corpo = "null";
  try {
    corpo = corpoParaOBanco(await req.text());
  } catch {
    corpo = "null";
  }

  const sql = deps.sqlClient ?? criarSqlClient(dbUrl, timeoutMs);
  let r: Resultado;
  try {
    r = await sql.chamar(funcao, conta, sessao, corpo);
  } catch (erro) {
    // Só o código do banco: a mensagem pode trazer o que foi digitado.
    console.error("equipe: o banco recusou", funcao, (erro as { code?: string })?.code ?? "sem_codigo");
    return recusa(503, "indisponivel");
  }

  if (r.fora) return rotaInexistente();
  if (r.status !== 200) {
    return recusa(r.status, r.code ?? "indisponivel", r.details ?? null, r.caso ? { caso: r.caso } : {});
  }
  if (r.codigo !== undefined) {
    if (!(await enviarCodigo(r.para, r.codigo, deps.enviar))) {
      try {
        await sql.codigoNaoSaiu(conta);
      } catch {
        console.error("equipe: o código que não saiu ficou valendo");
      }
      return recusa(503, "indisponivel");
    }
    try {
      await sql.contarEmail("equipe");
    } catch (erro) {
      // Sem a função no banco (publicada antes da migração), não há o que registrar.
      if ((erro as { code?: string })?.code !== "42883") console.error("equipe: o e-mail saiu e não foi contado");
    }
  }
  return resposta(200, r.corpo);
}

async function enviarCodigo(para: string | undefined, codigo: string, injetado?: Enviar): Promise<boolean> {
  try {
    const smtp = injetado ? null : lerConfiguracaoSmtp();
    const enviar = injetado ?? (smtp && criarEnvioSmtp(smtp));
    if (!enviar || !para || !validarDestinatario(para)) return false;
    const r = await enviar(emailDoCodigo(para, codigo));
    if (!r.ok) console.error("equipe: o e-mail do código não saiu", r.codigo ?? "sem_codigo");
    return r.ok;
  } catch {
    console.error("equipe: o e-mail do código não saiu", "excecao");
    return false;
  }
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => await handler(req));
}
