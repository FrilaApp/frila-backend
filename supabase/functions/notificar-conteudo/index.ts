// Edge Function notificar-conteudo: o aviso de imagem íntima ou violência contra a mulher de quem não tem conta (contrato 0.2.155).
//
// Quem decide é o banco (`privado.notificar_conteudo`): valida, procura o conteúdo, esconde e avisa a equipe. Aqui ficam as três
// coisas que o banco não faz: conferir a origem que o Worker da web assina, chamar a função com o papel do servidor e fazer a
// resposta levar o mesmo tempo, tenha achado ou não.
//
// Só a chave publicável, sem token de usuário. Nenhum aviso é recusado por limite nem por assinatura: sem assinatura válida ele
// entra sem a origem. Nada do pedido vai para o registro da função: nem endereço, nem nome, nem e-mail, nem relato.

import postgres from "npm:postgres@3.4.4";
import {
  type OpcoesIpVisitante,
  recusa,
  responderJson,
  verificarIpVisitanteAssinado,
} from "../_compartilhado/dispositivo_auth.ts";

/** O que o banco devolve: o corpo do 200, ou a recusa. */
export interface Resultado {
  status: number;
  corpo?: unknown;
  code?: string;
  details?: string | null;
}

export interface SqlClient {
  notificar: (corpo: string, ip: string | null) => Promise<Resultado>;
}

export interface HandlerDeps {
  sqlClient?: SqlClient;
  dbUrl?: string;
  timeoutMs?: number;
  /** Quanto se espera o corpo do pedido chegar inteiro. */
  prazoCorpoMs?: number;
  /** Tempo mínimo de uma resposta que passou pelo banco. */
  pisoMs?: number;
  relogio?: () => number;
  esperar?: (ms: number) => Promise<void>;
  ip?: OpcoesIpVisitante;
}

/** Cabem os 2.000 caracteres do relato, mesmo escritos como escapes, e os demais campos, com folga. */
export const BYTES_MAXIMOS = 32_768;
export const PRAZO_DO_CORPO_MS = 5_000;

// Caractere de controle, marca que inverte a direção do texto e metade solta de um par não entram: enganam quem lê o caso, e o
// nulo o banco nem guarda. No relato, quebra de linha e tabulação valem.
const INVISIVEIS =
  /[\p{Cc}\p{Surrogate}\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]/u;
const CAMPOS = [
  "nome",
  "email",
  "papel",
  "representacao",
  "parece_menor",
  "motivo",
  "conteudo",
  "perfil_tipo",
  "perfil_nome",
  "regiao",
  "link",
  "relato",
  "chave",
];

// Esconder demora mais que não achar, e a diferença diria se o perfil existe. A espera fica aqui, fora da transação, sem trava
// nenhuma segurada. O piso tem de ficar um pouco acima do caminho mais lento MEDIDO no ambiente; `AVISO_SEM_CONTA_PISO_MS`
// ajusta sem publicar de novo.
export const PISO_PADRAO_MS = 1_500;

function pisoDoAmbiente(): number {
  const valor = Number(Deno.env.get("AVISO_SEM_CONTA_PISO_MS") ?? "");
  return Number.isInteger(valor) && valor > 0 && valor <= 8_000
    ? valor
    : PISO_PADRAO_MS;
}

function criarSqlClient(dbUrl: string, timeoutMs: number): SqlClient {
  return {
    async notificar(corpo, ip) {
      const sql = postgres(dbUrl, {
        max: 1,
        prepare: false,
        connect_timeout: Math.ceil(timeoutMs / 1000),
        connection: { statement_timeout: timeoutMs },
        onnotice: () => {},
      });
      try {
        // Uma transação, com o papel do servidor: é o único que executa a função.
        return await sql.begin(async (tx) => {
          await tx`set local role service_role`;
          const [linha] = await tx.unsafe(
            "select privado.notificar_conteudo($1::text::jsonb, $2::text) as r",
            [corpo, ip],
          );
          return linha.r as Resultado;
        }) as Resultado;
      } finally {
        await sql.end({ timeout: 1 });
      }
    },
  };
}

/** O texto do corpo, ou nulo: passou do tamanho, não chegou inteiro no prazo, ou não é UTF-8. Lido em blocos, e cortado no teto. */
export async function lerTexto(
  req: Request,
  prazoMs = PRAZO_DO_CORPO_MS,
): Promise<string | null> {
  if (Number(req.headers.get("content-length") ?? "0") > BYTES_MAXIMOS) {
    await req.body?.cancel();
    return null;
  }
  const leitor = req.body?.getReader();
  if (!leitor) return "";
  let venceu = false;
  const prazo = setTimeout(() => {
    venceu = true;
    leitor.cancel().catch(() => {});
  }, prazoMs);
  const partes: Uint8Array[] = [];
  let lidos = 0;
  try {
    while (true) {
      const { done, value } = await leitor.read();
      if (done) break;
      lidos += value.byteLength;
      if (lidos > BYTES_MAXIMOS) {
        await leitor.cancel();
        return null;
      }
      partes.push(value);
    }
    if (venceu) return null;
    const tudo = new Uint8Array(lidos);
    let posicao = 0;
    for (const parte of partes) {
      tudo.set(parte, posicao);
      posicao += parte.byteLength;
    }
    return new TextDecoder("utf-8", { fatal: true }).decode(tudo);
  } catch {
    return null;
  } finally {
    clearTimeout(prazo);
  }
}

/** O corpo como objeto, ou o campo que não se aceita (`corpo` quando não é um objeto JSON). */
export function lerCorpo(
  texto: string,
): { corpo: Record<string, unknown> } | { campo: string } {
  let recusado: string | null = null;
  let corpo: unknown;
  try {
    corpo = JSON.parse(texto, (chave, valor) => {
      const conferido = chave === "relato" && typeof valor === "string"
        ? valor.replace(/[\t\r\n]/g, "")
        : valor;
      if (
        INVISIVEIS.test(chave) ||
        (typeof conferido === "string" && INVISIVEIS.test(conferido))
      ) {
        recusado ??= CAMPOS.includes(chave) ? chave : "corpo";
      }
      return valor;
    });
  } catch {
    return { campo: "corpo" };
  }
  if (recusado) return { campo: recusado };
  if (!corpo || typeof corpo !== "object" || Array.isArray(corpo)) {
    return { campo: "corpo" };
  }
  return { corpo: corpo as Record<string, unknown> };
}

/** O endereço do visitante, só quando a assinatura feita para este aviso confere. Nunca vira recusa. */
export async function origemDoAviso(
  req: Request,
  chave: unknown,
  opcoes: OpcoesIpVisitante = {},
): Promise<string | null> {
  if (typeof chave !== "string" || !chave) return null;
  try {
    return await verificarIpVisitanteAssinado(req, {
      ...opcoes,
      escopo: `notificar_conteudo|${chave.toLowerCase()}`,
    });
  } catch {
    return null;
  }
}

export async function handler(
  req: Request,
  deps: HandlerDeps = {},
): Promise<Response> {
  if (req.method !== "POST") return recusa(405, "metodo_nao_permitido");

  const dbUrl = (deps.dbUrl ?? Deno.env.get("SUPABASE_DB_URL") ?? "").trim();
  const timeoutMs = deps.timeoutMs ?? 8_000;
  if (!deps.sqlClient && !dbUrl) return recusa(503, "indisponivel");

  // A chave publicável vai em toda chamada legítima. Sem ela, nada é lido.
  if (!req.headers.get("apikey")?.trim()) {
    await req.body?.cancel();
    return recusa(422, "campo_obrigatorio", "apikey");
  }
  const texto = await lerTexto(req, deps.prazoCorpoMs);
  const lido = texto === null ? { campo: "corpo" } : lerCorpo(texto);
  if ("campo" in lido) return recusa(422, "campo_invalido", lido.campo);
  const { corpo } = lido;

  const relogio = deps.relogio ?? (() => performance.now());
  const esperar = deps.esperar ??
    ((ms: number) => new Promise<void>((ok) => setTimeout(ok, ms)));
  const inicio = relogio();
  const ip = await origemDoAviso(req, corpo.chave, deps.ip);

  const sql = deps.sqlClient ?? criarSqlClient(dbUrl, timeoutMs);
  let r: Resultado;
  try {
    r = await sql.notificar(JSON.stringify(corpo), ip);
  } catch (erro) {
    // Só o código do banco: a mensagem pode trazer o que foi digitado.
    console.error(
      "notificar-conteudo: o banco recusou",
      (erro as { code?: string })?.code ?? "sem_codigo",
    );
    return recusa(503, "indisponivel");
  }

  // Campo que falta ou não vale não diz nada sobre perfil nenhum: responde na hora.
  if (r.status !== 200) {
    return recusa(r.status, r.code ?? "indisponivel", r.details ?? null);
  }

  const falta = (deps.pisoMs ?? pisoDoAmbiente()) - (relogio() - inicio);
  if (falta > 0) await esperar(falta);
  return responderJson(200, r.corpo);
}

if (import.meta.main) {
  Deno.serve(async (req: Request) => await handler(req));
}
