// Mede, num banco local descartável, os limites e o custo da entrada com CPF ou CNPJ (ADR-004 do frila-docs).
//
// Só dados inventados. Recusa endereço que não seja desta máquina e banco que já tenha a chave de documentos.
// Cria contas, uma chave de documentos inventada e, por instantes, troca o teto de candidatas da função do banco (e
// devolve no fim). Rode numa pilha só sua, com outro `project_id` e outras portas, e apague a pilha depois.
//
// Uso, com as variáveis do `supabase status -o env` e as funções servidas (`supabase functions serve`):
//   MEDIR_BANCO_DESCARTAVEL=sim deno run --allow-all --lock=deno.lock --frozen scripts/medir-entrada-documento.ts
// Precisa de: API_URL, DB_URL, ANON_KEY, SERVICE_ROLE_KEY. Saída: números em texto; código 1 se algum limite ou
// resposta não for o que o ADR-004 diz, 2 se não mediu.
import postgres from "npm:postgres@3.4.4";
import {
  ORCAMENTO_GOTRUE_DOCUMENTO_MS,
  PISO_LOGIN_DOCUMENTO_MS,
  tratarAutenticarSenha,
} from "../supabase/functions/autenticar-senha/index.ts";

const env = (n: string) => Deno.env.get(n) ?? "";
const naoMedi = (m: string): never => {
  console.error(`não medi: ${m}`);
  Deno.exit(2);
};
const API = env("API_URL"), BANCO = env("DB_URL"), ANON = env("ANON_KEY"), SERVICO = env("SERVICE_ROLE_KEY");
if (env("MEDIR_BANCO_DESCARTAVEL") !== "sim") naoMedi("diga MEDIR_BANCO_DESCARTAVEL=sim, só em pilha que será apagada");
if (!API || !BANCO || !ANON || !SERVICO) naoMedi("faltam API_URL, DB_URL, ANON_KEY ou SERVICE_ROLE_KEY");
for (const u of [API, BANCO]) {
  if (!["127.0.0.1", "localhost"].includes(new URL(u).hostname)) naoMedi("só banco local");
}
const AMOSTRAS = Number(env("MEDIR_AMOSTRAS") || 30);
const TETOS = [1, 2, 3, 5, 8, 10, 15, 20];
const SENHA = "senha-inventada-da-medicao-1";
const sql = postgres(BANCO, { max: 4, onnotice: () => {} });

let reprovou = 0;
const confere = (oque: string, veio: unknown, esperado: unknown) => {
  const ok = JSON.stringify(veio) === JSON.stringify(esperado);
  if (!ok) reprovou = 1;
  console.log(`  ${ok ? "✓" : "✗"} ${oque}: ${JSON.stringify(veio)}${ok ? "" : ` (esperado ${JSON.stringify(esperado)})`}`);
};
const pct = (v: number[], p: number) => {
  const o = [...v].sort((a, b) => a - b);
  return Math.round(o[Math.min(o.length - 1, Math.ceil((p / 100) * o.length) - 1)]);
};

/** CNPJ inventado, com os dígitos verificadores certos. */
function cnpj(n: number): string {
  const base = `99${String(n).padStart(6, "0")}0001`;
  const dv = (t: string) => {
    const pesos = [6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2].slice(13 - t.length);
    const r = [...t].reduce((s, c, i) => s + Number(c) * pesos[i], 0) % 11;
    return r < 2 ? "0" : String(11 - r);
  };
  const d1 = dv(base);
  return base + d1 + dv(base + d1);
}

let ipN = 0;
const ipNovo = () => `10.${(++ipN >> 16) & 255}.${(ipN >> 8) & 255}.${ipN & 255}`;
const zerarLimites = () => sql`delete from privado.rate_limit_auth`;
const corpoDe = (quem: Record<string, string>, senha: string) => JSON.stringify({ ...quem, senha, plataforma: "ios" });

/** Pela função servida, como o app chama. */
async function porHttp(quem: Record<string, string>, senha: string, ip: string) {
  const t = performance.now();
  const r = await fetch(`${API}/functions/v1/autenticar-senha`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: ANON, "cf-connecting-ip": ip },
    body: corpoDe(quem, senha),
  });
  const j = await r.json();
  return { status: r.status, code: (j.code ?? j.status) as string, ms: performance.now() - t };
}

/** A mesma função, neste processo, sem a espera do piso: é o trabalho de verdade. Conta as conferências de senha. */
async function semPiso(documento: string, senha: string, ip: string) {
  let conferencias = 0;
  const t = performance.now();
  const r = await tratarAutenticarSenha(
    new Request("https://local/", {
      method: "POST",
      headers: { "Content-Type": "application/json", "cf-connecting-ip": ip },
      body: corpoDe({ identificador: documento }, senha),
    }),
    {
      supabaseUrl: API,
      anonKey: ANON,
      dbUrl: BANCO,
      pepper: "inventado",
      esperar: () => Promise.resolve(),
      fetchFn: (e, i) => {
        if (String(e).includes("grant_type=password")) conferencias++;
        return fetch(e, i);
      },
    },
  );
  await r.body?.cancel();
  return { status: r.status, ms: performance.now() - t, conferencias };
}

async function criarConta(email: string, criadoEm: string): Promise<string> {
  const r = await fetch(`${API}/auth/v1/admin/users`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: SERVICO, Authorization: `Bearer ${SERVICO}` },
    body: JSON.stringify({ email, password: SENHA, email_confirm: true }),
  });
  const j = await r.json();
  if (!r.ok) naoMedi(`não criei a conta inventada (${r.status})`);
  await sql`insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em)
    values (${j.id}, 'contratante', 'Conta Inventada', ${email}, '1990-01-01', '2026-12-16', now(), ${criadoEm})`;
  return j.id;
}

const [ja] = await sql`select count(*)::int as n from vault.secrets where name = 'documento_pepper'`;
if (ja.n !== 0) naoMedi("este banco já tem a chave de documentos: não é descartável");

const [{ def: DEF_ORIGINAL }] = await sql`
  select pg_get_functiondef('privado.resolver_login_por_documento(text,text)'::regprocedure) as def`;
if (DEF_ORIGINAL.split("limit 5").length !== 2) naoMedi("não achei o teto de candidatas na função do banco");
const trocarTeto = (k: number) => sql.unsafe(DEF_ORIGINAL.replace("limit 5", `limit ${k}`));

try {
  console.log("1. Sem a chave de documentos (a entrada por documento desligada)");
  const donoDesligado = `dono-desligado@frila.test`;
  await criarConta(donoDesligado, "2026-01-01");
  confere("por documento", (({ status, code }) => [status, code])(await porHttp({ identificador: cnpj(1) }, SENHA, ipNovo())), [503, "indisponivel"]);
  confere("por e-mail, campo antigo", (({ status, code }) => [status, code])(await porHttp({ email: donoDesligado }, SENHA, ipNovo())), [200, "desafio_otp"]);
  confere("por e-mail, senha errada", (({ status, code }) => [status, code])(await porHttp({ email: donoDesligado }, "outra", ipNovo())), [401, "credenciais_invalidas"]);

  await sql`select vault.create_secret(${"chave-inventada-" + crypto.randomUUID()}, 'documento_pepper')`;
  await sql`select privado.reindexar_documentos_estabelecimento()`;

  const maior = Math.max(...TETOS);
  const casa: Record<number, string> = {};
  const contas: string[] = [];
  for (let i = 0; i < maior; i++) {
    contas.push(await criarConta(`pessoa-${i}@frila.test`, new Date(Date.UTC(2026, 0, 2 + i)).toISOString()));
  }
  const [{ regiao }] = await sql`select nome as regiao from public.regiao_administrativa where ativo order by nome limit 1`;
  const criarCasa = async (documento: string, membros: string[]) => {
    const [e] = await sql`insert into public.estabelecimento (nome, documento, tipo, endereco, ponto, regiao_administrativa)
      values ('Casa Inventada', ${documento}, 'food_service', 'Endereço inventado',
              extensions.st_setsrid(extensions.st_makepoint(-47.88, -15.79), 4326)::extensions.geography, ${regiao}) returning id`;
    for (const [i, m] of membros.entries()) {
      await sql`insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
        values (${m}, ${e.id}, ${i === 0 ? "administrador" : "operador"})`;
    }
  };
  for (const k of TETOS) await criarCasa(casa[k] = cnpj(100 + k), contas.slice(0, k));

  console.log(`\n2. Custo por teto de candidatas: ${AMOSTRAS} tentativas seguidas, senha errada, sem a espera do piso`);
  console.log("  candidatas | conferências de senha | metade até (ms) | 95% até (ms) | respostas");
  await semPiso(casa[1], "aquecimento", ipNovo());
  for (const k of [0, ...TETOS]) {
    await trocarTeto(Math.max(k, 5));
    const ms: number[] = [];
    const status = new Set<number>();
    let conf = 0;
    for (let i = 0; i < AMOSTRAS; i++) {
      await zerarLimites();
      const r = await semPiso(k === 0 ? cnpj(999) : casa[k], "errada", ipNovo());
      ms.push(r.ms), status.add(r.status), conf = Math.max(conf, r.conferencias);
    }
    console.log(`  ${String(k).padStart(10)} | ${String(conf).padStart(21)} | ${String(pct(ms, 50)).padStart(15)} | ${String(pct(ms, 95)).padStart(12)} | ${[...status]}`);
    if (conf !== k) reprovou = 1;
  }

  console.log("\n3. Dez pessoas ao mesmo tempo, senha errada, sem a espera do piso (3 rodadas)");
  console.log("  candidatas | metade até (ms) | 95% até (ms) | 401 | 503");
  for (const k of [1, 5, 10, 20]) {
    await trocarTeto(Math.max(k, 5));
    const ms: number[] = [];
    const cont: Record<number, number> = {};
    for (let rodada = 0; rodada < 3; rodada++) {
      await zerarLimites();
      // Dez tentativas cabem na cota por conta (10 em 10 minutos): todas conferem a senha de todas as candidatas.
      for (const r of await Promise.all(Array.from({ length: 10 }, () => semPiso(casa[k], "errada", ipNovo())))) {
        ms.push(r.ms), cont[r.status] = (cont[r.status] ?? 0) + 1;
      }
    }
    console.log(`  ${String(k).padStart(10)} | ${String(pct(ms, 50)).padStart(15)} | ${String(pct(ms, 95)).padStart(12)} | ${cont[401] ?? 0} | ${cont[503] ?? 0}`);
  }
  await sql.unsafe(DEF_ORIGINAL);

  console.log(`\n4. O tempo da resposta não conta se o documento existe (função servida, piso de ${PISO_LOGIN_DOCUMENTO_MS} ms)`);
  for (const [nome, doc] of [["documento sem conta", cnpj(999)], ["1 candidata", casa[1]], ["5 candidatas", casa[5]]]) {
    const ms: number[] = [];
    for (let i = 0; i < AMOSTRAS; i++) {
      await zerarLimites();
      ms.push((await porHttp({ identificador: doc }, "errada", ipNovo())).ms);
    }
    console.log(`  ${nome}: metade até ${pct(ms, 50)} ms, 95% até ${pct(ms, 95)} ms`);
  }

  console.log("\n5. Limites, pela função servida");
  const varias = async (n: number, f: (i: number) => Promise<{ status: number; code: string }>) => {
    const c: Record<string, number> = {};
    for (let i = 0; i < n; i++) {
      const r = await f(i);
      c[r.status] = (c[r.status] ?? 0) + 1;
    }
    return c;
  };
  await esperarJanela();
  await zerarLimites();
  let ip = ipNovo();
  confere("mesmo documento e mesmo IP, 12 tentativas", await varias(12, () => porHttp({ identificador: casa[1] }, "errada", ip)), { 401: 10, 429: 2 });
  await zerarLimites();
  ip = ipNovo();
  confere("mesmo IP, documentos diferentes, 22 tentativas", await varias(22, (i) => porHttp({ identificador: cnpj(500 + i) }, "errada", ip)), { 401: 20, 429: 2 });
  confere("e o e-mail nesse mesmo IP", (await porHttp({ email: "pessoa-0@frila.test" }, "errada", ip)).status, 429);

  await zerarLimites();
  confere("mesma casa, um IP por tentativa, 10 erradas", await varias(10, () => porHttp({ identificador: casa[5] }, "errada", ipNovo())), { 401: 10 });
  confere("a 11ª, com a senha certa (a cota das contas acabou)", (({ status, code }) => [status, code])(await porHttp({ identificador: casa[5] }, SENHA, ipNovo())), [401, "credenciais_invalidas"]);
  confere("a mesma pessoa, pelo e-mail", (({ status, code }) => [status, code])(await porHttp({ email: "pessoa-0@frila.test" }, SENHA, ipNovo())), [200, "desafio_otp"]);

  await zerarLimites();
  const cem = await Promise.all(Array.from({ length: 5 }, () => varias(21, () => porHttp({ identificador: cnpj(777) }, "errada", ipNovo()))));
  confere("mesmo documento, um IP por tentativa, 105 numa hora", {
    401: cem.reduce((s, c) => s + (c[401] ?? 0), 0),
    429: cem.reduce((s, c) => s + (c[429] ?? 0), 0),
  }, { 401: 100, 429: 5 });

  console.log("\n6. O que o banco faz por tentativa, com 200 mil documentos inventados no índice");
  await sql.begin(async (tx) => {
    await tx`set local session_replication_role = replica`; // sem criar 200 mil contas e casas
    await tx`insert into privado.identificador_documento (usuario_id, origem, perfil, estabelecimento_id, documento_hmac)
      select gen_random_uuid(), 'estabelecimento', 'contratante', gen_random_uuid(), sha256(int4send(i)) from generate_series(1, 200000) i`;
  });
  await sql`analyze privado.identificador_documento`;
  const ms: number[] = [];
  for (let i = 0; i < 200; i++) {
    const t = performance.now();
    const [{ r }] = await sql`select privado.resolver_login_por_documento(${casa[5]}, ${i.toString(16).padStart(64, "0")}) as r`;
    ms.push(performance.now() - t);
    if (r.status !== 200 || r.candidatas.length !== 5) naoMedi("a consulta não achou as 5 contas");
    if (i % 50 === 49) await zerarLimites();
  }
  const mediana = ms.sort((a, b) => a - b)[100];
  console.log(`  mediana ${mediana.toFixed(2)} ms, 95% até ${ms[189].toFixed(2)} ms`);
  console.log(`\nPrazo total da conferência de senhas: ${ORCAMENTO_GOTRUE_DOCUMENTO_MS} ms. ` + (reprovou ? "ALGO NÃO BATEU." : "Tudo bateu."));
} finally {
  await sql.unsafe(DEF_ORIGINAL);
  await sql.end();
}
Deno.exit(reprovou);

/** Os limites contam em janelas fixas de 10 minutos: não comece a contar perto da virada. */
async function esperarJanela() {
  const falta = 600 - (Date.now() / 1000) % 600;
  if (falta < 150) await new Promise((r) => setTimeout(r, (falta + 1) * 1000));
}
