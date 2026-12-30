// A `excluir-conta` de verdade contra o Postgres e o serviço de contas locais: a conta sai inteira dentro do
// prazo ou não sai, inclusive com a linha do login travada por outra conexão e com dois pedidos juntos.
//
// Fica fora da CI das Edge Functions, que não tem banco. Só aceita o banco local, com contas sintéticas:
//
//   eval "$(supabase status -o env | grep -E '^(API_URL|DB_URL|ANON_KEY|SERVICE_ROLE_KEY)=' | sed 's/^/export /')"
//   deno test --allow-all --lock=deno.lock --frozen scripts/exclusao-no-prazo_test.ts

import postgres from "npm:postgres@3.4.4";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { handler } from "../supabase/functions/excluir-conta/index.ts";

const ler = (nome: string) => {
  const valor = Deno.env.get(nome);
  if (!valor) throw new Error(`falta ${nome}; veja o cabeçalho deste arquivo`);
  return valor;
};
const [API, DB, ANON, ADMIN] = ["API_URL", "DB_URL", "ANON_KEY", "SERVICE_ROLE_KEY"].map(ler);
for (const url of [API, DB]) {
  if (!["127.0.0.1", "localhost"].includes(new URL(url).hostname)) throw new Error("só o ambiente local");
}

const sql = postgres(DB, { max: 4 });
const SENHA = `Sintetica-${crypto.randomUUID()}`;

/** Cria a conta no serviço de contas local e entra com ela. `cadastro` é a linha em `public.usuario`. */
async function criarConta({ cadastro = true } = {}) {
  const email = `exclusao-${crypto.randomUUID()}@frila.test`;
  const cabecalhos = { apikey: ADMIN, Authorization: `Bearer ${ADMIN}`, "Content-Type": "application/json" };
  const criada = await fetch(`${API}/auth/v1/admin/users`, {
    method: "POST",
    headers: cabecalhos,
    body: JSON.stringify({ email, password: SENHA, email_confirm: true }),
  });
  const { id } = await criada.json();
  assert(id, `o serviço de contas não criou a conta (${criada.status})`);
  const entrada = await fetch(`${API}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { apikey: ANON, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password: SENHA }),
  });
  const { access_token: token } = await entrada.json();
  assert(token, `a entrada falhou (${entrada.status})`);
  if (cadastro) {
    await sql`
      insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
      values (${id}, 'contratante', 'Conta Sintética', ${email}, '1990-01-01', '2026-09-22', now())
    `;
  }
  await sql`
    insert into privado.dispositivos_confiaveis (usuario_id, token_hash, plataforma, expira_em)
    values (${id}, ${`sintetico-${id}`}, 'web', now() + interval '30 days')
  `;
  return { id: id as string, token: token as string };
}

async function excluir(token: string, timeoutMs?: number) {
  const inicio = performance.now();
  const res = await handler(
    new Request("http://localhost", {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ confirmar: true }),
    }),
    { supabaseUrl: API, anonKey: ANON, dbUrl: DB, timeoutMs },
  );
  return { status: res.status, corpo: await res.json(), ms: performance.now() - inicio };
}

async function situacao(id: string) {
  const [linha] = await sql`
    select (select count(*)::int from auth.users where id = ${id}) as login,
           (select count(*)::int from auth.sessions where user_id = ${id}) as sessoes,
           (select count(*)::int from privado.dispositivos_confiaveis where usuario_id = ${id}) as aparelhos,
           (select estado::text from public.usuario where id = ${id}) as conta,
           (select estado from public.pedido_de_exclusao where usuario_id = ${id}) as pedido
  `;
  return { ...linha };
}

const INTEIRA = { login: 1, sessoes: 1, aparelhos: 1, conta: "ativa", pedido: "pendente" };
const EXCLUIDA = { login: 0, sessoes: 0, aparelhos: 0, conta: "anonimizada", pedido: "concluido" };

// O postgres.js mantém conexões abertas entre os testes, e a função fecha as dela sem esperar.
const teste = (name: string, fn: () => Promise<void>) =>
  Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

teste("a conta sai inteira, e pedir de novo com o mesmo token é 401", async () => {
  const conta = await criarConta();

  const primeira = await excluir(conta.token);
  assertEquals(primeira.status, 202);
  assertEquals(await situacao(conta.id), EXCLUIDA);

  const segunda = await excluir(conta.token);
  assertEquals([segunda.status, segunda.corpo.code], [401, "nao_autenticado"]);
});

teste("conta sem cadastro: o login sai e o pedido fecha", async () => {
  const conta = await criarConta({ cadastro: false });

  assertEquals((await excluir(conta.token)).status, 202);
  assertEquals(await situacao(conta.id), { ...EXCLUIDA, conta: null });
});

teste("dois pedidos juntos: nenhum dos dois vê erro de servidor, e a conta sai uma vez", async () => {
  for (const cadastro of [true, false]) {
    for (let rodada = 0; rodada < 5; rodada++) {
      const conta = await criarConta({ cadastro });
      const respostas = await Promise.all([excluir(conta.token), excluir(conta.token)]);

      // Quem lê a sessão depois de a outra terminar já não acha a conta: 401.
      const status = respostas.map((r) => r.status).sort();
      assert(status[0] === 202 && [202, 401].includes(status[1]), `respostas ${status}`);
      assertEquals(await situacao(conta.id), { ...EXCLUIDA, conta: cadastro ? "anonimizada" : null });
    }
  }
});

teste("login travado além do prazo: erro no prazo, conta intacta, e repetir depois conclui", async () => {
  const conta = await criarConta();
  const PRAZO_MS = 1_500;
  let soltar = () => {};
  const solta = new Promise<void>((s) => (soltar = s));
  let travou = () => {};
  const travada = new Promise<void>((t) => (travou = t));
  const trava = sql.begin(async (tx) => {
    await tx`select 1 from auth.users where id = ${conta.id} for update`;
    travou();
    await solta;
  });
  await travada;
  try {
    const r = await excluir(conta.token, PRAZO_MS);
    assertEquals([r.status, r.corpo.code], [500, "erro_interno"]);
    assert(r.ms < PRAZO_MS + 500, `respondeu em ${Math.round(r.ms)} ms`);
  } finally {
    soltar();
    await trava;
  }
  // Os dados já tinham sido anonimizados dentro da transação: voltaram atrás junto com ela.
  await new Promise((r) => setTimeout(r, 300));
  assertEquals(await situacao(conta.id), INTEIRA);

  assertEquals((await excluir(conta.token)).status, 202);
  assertEquals(await situacao(conta.id), EXCLUIDA);
});

teste("fecha a conexão do teste", async () => {
  await sql.end({ timeout: 5 });
});
