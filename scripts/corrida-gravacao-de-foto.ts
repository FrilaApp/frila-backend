// Corridas entre a moderar-midia de verdade e quem mexe na foto ao mesmo tempo (20261225180000), com o banco local em duas
// conexões. O Storage é de mentira, em memória, e recria o que for gravado de novo, como o de verdade. Só dados sintéticos.
//   1. O suporte registra o pedido enquanto a conferência automática espera o provedor, ou está gravando o resultado: o resultado
//      é descartado, a foto segue esperando a pessoa e a anterior segue no ar, aprovando ou recusando.
//   2. O mesmo quando alguém da equipe abre a foto.
//   3. Apagar a foto durante uma gravação (preparo, publicação e conferência automática): nenhum arquivo volta.
//   4. Gravação lenta, além do limite, e o dono apaga a foto ou a conta é excluída antes de ela terminar: as duas terminam dentro
//      do prazo, o arquivo que volta depois do primeiro apagamento sai na segunda passada, dez minutos mais tarde (adiantados).
// Uso: DB_URL=<a DB_URL do `supabase status -o env`> [RODADAS=10] [REENVIO=1] deno run --allow-all --lock=deno.lock scripts/corrida-gravacao-de-foto.ts
import postgres from "npm:postgres@3.4.4";
import jpeg from "npm:jpeg-js@0.4.4";
import { handler, type HandlerDeps } from "../supabase/functions/moderar-midia/index.ts";
import { handler as expurgo } from "../supabase/functions/expurgar-midias/index.ts";

const DB_URL = Deno.env.get("DB_URL");
if (!DB_URL || !["127.0.0.1", "localhost"].includes(new URL(DB_URL).hostname)) {
  console.error("informe em DB_URL o banco local: esta corrida grava dados de teste");
  Deno.exit(2);
}
const RODADAS = Number(Deno.env.get("RODADAS") ?? 10);
const BASE = "http://127.0.0.1:54321";
const outra = postgres(DB_URL, { max: 1, onnotice: () => {} });
const marca = `f1${String(10000 + Math.floor(Math.random() * 89999)).padStart(6, "0")}`;
let seq = 0;
const novoId = () => `${marca}-0000-4000-8000-${String(++seq).padStart(12, "0")}`;
const dormir = (ms: number) => new Promise((ok) => setTimeout(ok, ms));

/** Um JPEG de verdade, com um APP1 de mentira: obriga o preparo a regravar. */
const FOTO = (() => {
  const data = new Uint8Array(400 * 300 * 4).fill(127);
  const limpo = new Uint8Array(jpeg.encode({ data, width: 400, height: 300 }, 80).data);
  const texto = new TextEncoder().encode("Exif\0\0localizacao-sintetica");
  return new Uint8Array([0xff, 0xd8, 0xff, 0xe1, 0, texto.length + 2, ...texto, ...limpo.subarray(2)]);
})();

const objetos = new Map<string, Uint8Array>();
/** Chamado quando uma gravação começa; devolve quanto ela demora. A escrita acontece no fim, mesmo que o cliente desista. */
let aoGravar: ((caminho: string) => number) | null = null;
const atrasadas: Promise<void>[] = [];

const storage = (entrada: string | URL | Request, init?: RequestInit): Promise<Response> => {
  const url = String(entrada);
  const caminho = decodeURIComponent(url.split("/storage/v1/object/midia-perfil/")[1] ?? "");
  const metodo = init?.method ?? "GET";
  if (!caminho) return Promise.resolve(new Response("{}", { status: 404 }));
  if (metodo === "GET") {
    const o = objetos.get(caminho);
    return Promise.resolve(o ? new Response(o.slice(), { status: 200 }) : new Response("{}", { status: 404 }));
  }
  if (metodo === "DELETE") {
    return Promise.resolve(
      objetos.delete(caminho) ? new Response("{}", { status: 200 }) : new Response('{"error":"not_found"}', { status: 400 }),
    );
  }
  const upsert = new Headers(init?.headers).get("x-upsert") === "true";
  const corpo = (init?.body as Uint8Array).slice();
  const demora = aoGravar?.(caminho) ?? 0;
  const jaExistia = objetos.has(caminho);
  const gravada = dormir(demora).then(() => {
    if (upsert || !objetos.has(caminho)) objetos.set(caminho, corpo);
  });
  atrasadas.push(gravada);
  const resposta = !upsert && jaExistia ? new Response('{"error":"Duplicate"}', { status: 400 }) : new Response("{}", { status: 200 });
  return new Promise((ok, falha) => {
    init?.signal?.addEventListener("abort", () => falha(init.signal!.reason));
    gravada.then(() => ok(resposta));
  });
};

async function rodarFuncao(analisar: () => Promise<boolean> = () => Promise.resolve(true)): Promise<void> {
  const deps: HandlerDeps = {
    dbUrl: DB_URL,
    supabaseUrl: BASE,
    serviceRoleKey: "chave-sintetica",
    agendadorSecret: "segredo-sintetico",
    env: {},
    fetchFn: storage as typeof fetch,
    alerta: () => {},
    provedor: { nome: "local", externo: false, analisar: async () => ({ aprovada: await analisar() }) },
  };
  const req = new Request(`${BASE}/moderar-midia`, { method: "POST", headers: { "x-agendador-secret": "segredo-sintetico" } });
  const resposta = await handler(req, deps);
  if (!resposta.ok) throw new Error(`a função respondeu ${resposta.status}`);
  await resposta.body?.cancel();
}

/** A função que apaga o que está na fila de expurgo, com o mesmo Storage. */
async function expurgar(): Promise<{ pendentes: Array<{ verificacao_id: string }>; alertas: unknown[] }> {
  const req = new Request(`${BASE}/expurgar-midias`, {
    method: "POST",
    headers: { "x-agendador-secret": "segredo-sintetico" },
    body: JSON.stringify({ lote: 100 }),
  });
  const resposta = await expurgo(req, {
    dbUrl: DB_URL,
    supabaseUrl: BASE,
    serviceRoleKey: "chave-sintetica",
    agendadorSecret: "segredo-sintetico",
    fetchFn: storage as typeof fetch,
  });
  if (!resposta.ok) throw new Error(`o expurgo respondeu ${resposta.status}`);
  return await resposta.json();
}

const equipe = novoId();
async function conta(id: string, nome: string) {
  await outra`insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values (${id}, 'profissional', ${nome}, ${`corrida-gravacao-${id}@frila.test`}, '1990-01-01', '2026-11-13', now())`;
}
/** Uma conta nova por rodada, com o Storage vazio e só as mensagens dela na fila. */
async function cenario() {
  const dono = novoId();
  await conta(dono, "Conta Sintética");
  await outra`insert into public.profissional (id, usuario_id, ponto_base) values (${dono}, ${dono}, 'POINT(-47.8822 -15.7852)')`;
  objetos.clear();
  atrasadas.length = 0;
  aoGravar = null;
  await outra`delete from pgmq.q_moderacao_midia where message ->> 'midia_id' like ${`${marca}-%`}`;
  await outra`delete from pgmq.q_foto_pessoa where message ->> 'midia_id' like ${`${marca}-%`}`;
  await outra`delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' like ${`${marca}-%`}`;
  return dono;
}
async function foto(dono: string, estado: string) {
  const id = novoId();
  await outra`insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
    values (${id}, ${dono}, 'profissional', 'foto_perfil', ${`perfil/${id}.jpg`}, 'image/jpeg', ${FOTO.length}, ${estado})`;
  objetos.set(`perfil/${id}.jpg`, FOTO.slice());
  return id;
}
/** A foto recusada há uma hora, com nova análise pedida há `dias`, esperando a conferência automática. */
async function emNovaAnalise(dono: string, dias: number) {
  const id = await foto(dono, "em_analise");
  await outra`update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada' where id = ${id}`;
  await outra`update privado.midia set recusada_em = now() - interval '1 hour', estado = 'em_analise', motivo_recusa = null,
    nova_analise_pedida_em = now() - make_interval(days => ${dias}) where id = ${id}`;
  await outra`select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', ${id}::text, 'reanalise', true))`;
  return id;
}
/** A que saiu da fila automática, aberta e aprovada por alguém da equipe: falta publicar. */
async function aprovadaNaFila(dono: string) {
  const id = await emNovaAnalise(dono, 8);
  await outra`delete from pgmq.q_moderacao_midia where message ->> 'midia_id' = ${id}`;
  // Com o reenvio ligado, o banco só aceita a aprovação da foto que passou pelo preparo, que a compara.
  if (Deno.env.get("REENVIO")) {
    await outra`select pgmq.send('foto_pessoa', jsonb_build_object('midia_id', ${id}::text, 'acao', 'preparar'))`;
    await rodarFuncao();
  }
  await outra`select privado.operacao_abrir_foto(${id}, ${equipe})`;
  await outra`select privado.operacao_decidir_foto(${id}, 'aprovar', null, null, ${equipe})`;
  return id;
}
const estado = async (id: string) => (await outra`select estado from privado.midia where id = ${id}`)[0]?.estado as string;
function apagarArquivos(id: string) {
  objetos.delete(`perfil/${id}.jpg`);
  objetos.delete(`perfil/${id}_thumb.jpg`);
}

let falhas = 0;
async function disputas(nome: string, rodada: (n: number) => Promise<string | null>) {
  let erros = 0;
  for (let n = 1; n <= RODADAS; n++) {
    let problema: string | null;
    try {
      problema = await rodada(n);
    } catch (e) {
      problema = e instanceof Error ? e.message : String(e);
    }
    if (problema) {
      erros += 1;
      console.error(`  ✗ ${nome}, rodada ${n}: ${problema}`);
    }
  }
  falhas += erros;
  if (!erros) console.log(`✓ ${nome}: ${RODADAS} disputas`);
}

const antes = await outra`select foto_de_perfil from privado.configuracao_app`;
const [chave] = await outra`select parada from privado.moderacao_controle`;
// Com a chave do reenvio ligada, a conferência automática compara antes do provedor e conclui pela função do banco.
const [reenvio] = await outra`select ligada from privado.denuncia_urgente_chave`;
try {
  await outra`update privado.configuracao_app set foto_de_perfil = true`;
  await outra`update privado.moderacao_controle set parada = false`;
  if (Deno.env.get("REENVIO")) await outra`update privado.denuncia_urgente_chave set ligada = true`;
  await conta(equipe, "Equipe Sintética");
  await outra`insert into privado.conta_equipe (usuario_id) values (${equipe})`;

  const assumir: Array<[string, number, (dono: string, id: string) => string]> = [
    ["o suporte registra", 0, (dono) => `select privado.operacao_registrar_pedido_de_foto('${dono}', now() - interval '1 minute', '${equipe}')`],
    ["a equipe abre", 8, (_dono, id) => `select privado.operacao_abrir_foto('${id}', '${equipe}')`],
  ];
  for (const [quem, dias, sql] of assumir) {
    for (const aprovada of [true, false]) {
      await disputas(`${quem} × a conferência ${aprovada ? "aprova" : "recusa"}`, async (n) => {
        const dono = await cenario();
        const anterior = await foto(dono, "aprovada");
        const nova = await emNovaAnalise(dono, dias);
        let outraMao: Promise<unknown> = Promise.resolve();
        await rodarFuncao(async () => {
          // Ímpar: assume e confirma com a chamada em voo. Par: assume e segura a trava enquanto o resultado é gravado.
          if (n % 2) await outra.unsafe(sql(dono, nova));
          else {
            outraMao = outra.begin(async (tx) => {
              await tx.unsafe(sql(dono, nova));
              await tx`select pg_sleep(0.5)`;
            });
            await dormir(150);
          }
          return aprovada;
        });
        await outraMao;
        const [r] = await outra`select count(*)::int as n from privado.revisao_de_foto where midia_id = ${nova} and encerrada_em is null and decisao is null`;
        const fim = `${await estado(nova)} ${await estado(anterior)} ${r.n}`;
        return fim === "em_analise aprovada 1" ? null : `ficou ${fim}`;
      });
    }
  }

  /** O dono apaga no meio da gravação de `alvo`; o arquivo sai depois de o banco deixar, como faz o apagamento. */
  const apagarDurante = async (id: string, alvo: string) => {
    let apagou: Promise<void> | null = null;
    aoGravar = (caminho) => {
      if (apagou || caminho !== alvo) return 0;
      apagou = (async () => {
        await outra`update privado.midia set estado = 'removida', atualizado_em = now() where id = ${id}`;
        apagarArquivos(id);
      })();
      return 700;
    };
    await rodarFuncao();
    if (!apagou) return "a gravação esperada não aconteceu";
    await apagou;
    await Promise.all(atrasadas);
    return objetos.has(`perfil/${id}.jpg`) || objetos.has(`perfil/${id}_thumb.jpg`) ? "o arquivo voltou" : null;
  };
  await disputas("apagar × preparo", async () => {
    const dono = await cenario();
    const id = await emNovaAnalise(dono, 8);
    await outra`delete from pgmq.q_moderacao_midia where message ->> 'midia_id' = ${id}`;
    await outra`select pgmq.send('foto_pessoa', jsonb_build_object('midia_id', ${id}::text, 'acao', 'preparar'))`;
    return await apagarDurante(id, `perfil/${id}.jpg`);
  });
  await disputas("apagar × publicação", async () => {
    const id = await aprovadaNaFila(await cenario());
    return await apagarDurante(id, `perfil/${id}_thumb.jpg`);
  });
  await disputas("apagar × conferência automática", async () => {
    const dono = await cenario();
    const id = await foto(dono, "em_analise");
    await outra`select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', ${id}::text))`;
    return await apagarDurante(id, `perfil/${id}_thumb.jpg`);
  });

  const tiradas: Array<[string, (tx: postgres.TransactionSql, dono: string, id: string) => Promise<unknown>]> = [
    ["o dono apaga a foto", async (tx, dono, id) => {
      await tx`select set_config('request.jwt.claims', ${JSON.stringify({ sub: dono, role: "authenticated" })}, true)`;
      await tx`set local role authenticated`;
      await tx`select public.remover_midia(${id}::uuid)`;
    }],
    // Excluída a conta, quem manda apagar a foto que esperava é a rotina.
    ["excluir a conta", async (tx, dono) => {
      await tx`select privado.excluir_conta(${dono}::uuid)`;
      await tx`select privado.expurgar_midias_recusadas()`;
    }],
  ];
  for (const [nome, tirar] of tiradas) {
    await disputas(`gravação lenta × ${nome}`, async () => {
      const dono = await cenario();
      const id = await aprovadaNaFila(dono);
      let tirada: Promise<number> | null = null;
      // O Storage só termina depois do limite da função: ela desiste, e o arquivo aparece assim mesmo.
      aoGravar = () => {
        if (tirada) return 0;
        tirada = (async () => {
          const inicio = performance.now();
          await outra.begin(async (tx) => {
            await tx`set local statement_timeout = '8s'`;
            await tirar(tx, dono, id);
          });
          return performance.now() - inicio;
        })().catch(() => Infinity); // estourou o prazo
        return 12_000;
      };
      await rodarFuncao();
      if (!tirada) return "a gravação esperada não aconteceu";
      const levou = await (tirada as Promise<number>);
      if (levou >= 8_000) return "não terminou dentro do prazo";
      await expurgar(); // a primeira passada, antes de a gravação terminar
      await Promise.all(atrasadas);
      if (!objetos.size) return "a escrita tardia não aconteceu";
      await outra`update pgmq.q_expurgo_midia set vt = now() where message ->> 'verificacao_id' = ${id}`;
      const segunda = await expurgar(); // a segunda, dez minutos depois
      if (segunda.pendentes.some((p) => p.verificacao_id === id) || segunda.alertas.length) return "a segunda passada contou como falha";
      if (objetos.size) return `sobrou ${[...objetos.keys()].join(" ")}`;
      // A mensagem da fila da pessoa também se resolve na leitura seguinte.
      await outra`update pgmq.q_foto_pessoa set vt = now() - interval '1 second' where message ->> 'midia_id' = ${id}`;
      aoGravar = null;
      await rodarFuncao();
      const [resto] = await outra`select (select count(*) from pgmq.q_foto_pessoa where message ->> 'midia_id' = ${id})::int
        + (select count(*) from pgmq.q_expurgo_midia where message ->> 'verificacao_id' = ${id})::int as n`;
      return resto.n === 0 ? null : "ficou mensagem na fila";
    });
  }
} finally {
  await outra.begin(async (tx) => {
    await tx`set local session_replication_role = 'replica'`;
    const gente = `${marca}-%`;
    await tx`delete from pgmq.q_moderacao_midia where message ->> 'midia_id' like ${gente}`;
    await tx`delete from pgmq.q_foto_pessoa where message ->> 'midia_id' like ${gente}`;
    await tx`delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' like ${gente}`;
    await tx`delete from privado.midia_link_leitura where midia_id::text like ${gente}`;
    await tx`delete from privado.revisao_de_foto_abertura where revisao_id in (select id from privado.revisao_de_foto where usuario_id::text like ${gente})`;
    await tx`delete from privado.revisao_de_foto where usuario_id::text like ${gente}`;
    await tx`delete from privado.moderacao_veredito where midia_id::text like ${gente}`;
    await tx`delete from privado.midia where id::text like ${gente}`;
    await tx`delete from privado.conta_equipe where usuario_id = ${equipe}`;
    await tx`delete from public.notificacao where usuario_id::text like ${gente}`;
    await tx`delete from public.profissional where usuario_id::text like ${gente}`;
    await tx`delete from public.usuario where id::text like ${gente}`;
    await tx`update privado.configuracao_app set foto_de_perfil = ${antes[0]?.foto_de_perfil ?? false}`;
    await tx`update privado.moderacao_controle set parada = ${chave?.parada ?? true}`;
    await tx`update privado.denuncia_urgente_chave set ligada = ${reenvio?.ligada ?? false}`;
  });
  await outra.end({ timeout: 2 });
}
Deno.exit(falhas ? 1 : 0);
