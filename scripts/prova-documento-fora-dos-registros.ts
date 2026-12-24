// Prova, numa pilha local, que o CPF ou CNPJ digitado numa conta não fica em registro nenhum nem no banco, também quando
// dá erro, limite ou demora. Usa números inventados, chama as operações como os apps chamam e depois procura os números
// nos registros de todos os contêineres da pilha e na cópia inteira dos dados do banco.
//
// Uso, com as variáveis do `supabase status -o env`, as funções servidas e a pilha descartável (cria a chave inventada):
//   PROJETO=<project_id> deno run --allow-all --lock=deno.lock --frozen scripts/prova-documento-fora-dos-registros.ts
// Saída 1 se algum número aparecer ou uma resposta não for a esperada; 2 se não mediu.
import postgres from "npm:postgres@3.4.4";
const env = (n: string) => Deno.env.get(n) ?? "";
const API = env("API_URL"), BANCO = env("DB_URL"), ANON = env("ANON_KEY"), SERVICO = env("SERVICE_ROLE_KEY"), PROJETO = env("PROJETO");
const naoMedi = (m: string): never => {
  console.error(`não medi: ${m}`);
  Deno.exit(2);
};
if (!API || !BANCO || !ANON || !SERVICO) naoMedi("faltam variáveis da pilha");
if (!["127.0.0.1", "localhost"].includes(new URL(API).hostname) || !PROJETO || PROJETO === "frila-backend") naoMedi("só pilha local própria");
const inicio = new Date().toISOString();
const sql = postgres(BANCO, { max: 2, onnotice: () => {} });
let ruim = 0;
const usados: string[] = [];
function cpf(): string {
  const d = [9, 8, 7, ...crypto.getRandomValues(new Uint8Array(6))].map((n) => n % 10);
  for (const t of [10, 11]) {
    const r = d.reduce((s, n, i) => s + n * (t - i), 0) % 11;
    d.push(r < 2 ? 0 : 11 - r);
  }
  usados.push(d.join(""));
  return d.join("");
}
const ip = () => `10.30.${crypto.getRandomValues(new Uint8Array(2)).join(".")}`;
async function chama(caminho: string, corpo: unknown, token = ANON) {
  const r = await fetch(`${API}${caminho}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: token === SERVICO ? SERVICO : ANON, Authorization: `Bearer ${token}`, "cf-connecting-ip": ip() },
    body: JSON.stringify(corpo),
  });
  const t = await r.text();
  if (usados.some((u) => t.includes(u))) {
    ruim = 1;
    console.log(`  ✗ a resposta de ${caminho} repetiu o número`);
  }
  return { status: r.status, j: JSON.parse(t || "{}") };
}
const senha = "senha-inventada-da-prova-2";
async function sessao(perfil: string | null) {
  const email = `registro-${crypto.randomUUID().slice(0, 8)}@frila.test`;
  await chama("/auth/v1/admin/users", { email, password: senha, email_confirm: true }, SERVICO);
  const { j } = await chama("/auth/v1/token?grant_type=password", { email, password: senha });
  if (perfil) await chama("/rest/v1/rpc/criar_conta", { perfil, nome: "Conta Inventada", nascimento: "1990-01-01", termos_versao: "2026-12-16" }, j.access_token);
  return { token: j.access_token as string, id: j.user.id as string };
}
const confere = (oque: string, veio: number, esperado: number) => {
  if (veio !== esperado) ruim = 1;
  console.log(`  ${veio === esperado ? "✓" : "✗"} ${oque}: ${veio}${veio === esperado ? "" : ` (esperado ${esperado})`}`);
};
const informar = (t: string, documento: unknown) => chama("/rest/v1/rpc/informar_documento", { documento }, t);
const entrar = (identificador: string, s = "errada") => chama("/functions/v1/autenticar-senha", { identificador, senha: s, plataforma: "ios" });
const criar = (t: string, documento: string) =>
  chama("/rest/v1/rpc/criar_conta", { perfil: "profissional", nome: "Conta Inventada", nascimento: "1990-01-01", termos_versao: "2026-12-16", documento }, t);

const a = await sessao("profissional"), b = await sessao("profissional"), novo = await sessao(null);
await sql`delete from vault.secrets where name = 'documento_pepper'`;
confere("sem a chave: informar", (await informar(a.token, cpf())).status, 503);
confere("sem a chave: cadastrar", (await criar(novo.token, cpf())).status, 503);
confere("sem a chave: entrar", (await entrar(cpf())).status, 503);
await sql`select vault.create_secret(${"chave-inventada-" + crypto.randomUUID()}, 'documento_pepper')`;
const dela = cpf(), com = dela.replace(/(...)(...)(...)(..)/, "$1.$2.$3-$4");
usados.push(com);
confere("informar", (await informar(a.token, com)).status, 200);
confere("informar outro", (await informar(a.token, cpf())).status, 409);
confere("documento de outra conta", (await informar(b.token, dela)).status, 409);
confere("cadastrar com documento de outra conta", (await criar(novo.token, dela)).status, 409);
const torto = cpf().replace(/.$/, (d) => String((Number(d) + 1) % 10));
usados.push(torto);
confere("dígito errado", (await informar(b.token, torto)).status, 422);
confere("tipo errado no corpo", (await informar(b.token, { numero: cpf() })).status, 422);
confere("operação com nome de campo errado", (await chama("/rest/v1/rpc/informar_documento", { cpf: cpf() }, b.token)).status, 404);
confere("com filtro sobre a resposta", (await chama("/rest/v1/rpc/informar_documento?pgrst_scalar->>code=eq.x", { documento: dela }, b.token)).status, 422);
confere("entrar com documento sem conta", (await entrar(cpf())).status, 401);
confere("entrar com senha errada", (await entrar(com)).status, 401);
for (let i = 0; i < 4; i++) await informar(b.token, dela);
confere("limite", (await informar(b.token, dela)).status, 429);

console.log("  … duas chamadas presas por 12 segundos, para passar do tempo em que o banco registra comando lento");
const c = await sessao("profissional"), presoNaEntrada = cpf(), presoNoCadastro = cpf();
await entrar(presoNaEntrada);
const trava = sql.begin(async (tx) => {
  await tx`select 1 from public.usuario where id = ${c.id} for update`;
  await tx`select 1 from privado.rate_limit_auth where chave like 'auth:senha:documento-global:%' for update`;
  await new Promise((r) => setTimeout(r, 12_000));
});
await new Promise((r) => setTimeout(r, 300));
const [x, y] = await Promise.all([informar(c.token, presoNoCadastro), entrar(presoNaEntrada)]);
await trava;
console.log(`    informar respondeu ${x.status}; entrar respondeu ${y.status}`);
if (x.status < 500 || y.status !== 503) ruim = 1;
// Controle: um número que tem de aparecer no registro do banco, para a busca não aprovar sem procurar.
const controle = "77700077700";
await sql.unsafe(`select 1/0 as "controle-${controle}"`).catch(() => {});
await new Promise((r) => setTimeout(r, 1500));

const roda = async (args: string[]) => {
  const s = await new Deno.Command("docker", { args, stdout: "piped", stderr: "piped" }).output();
  if (!s.success) naoMedi(`docker ${args[0]} falhou`);
  return new TextDecoder().decode(s.stdout) + new TextDecoder().decode(s.stderr);
};
const nomes = (await roda(["ps", "--format", "{{.Names}}"])).split("\n").filter((n) => n.endsWith(`_${PROJETO}`));
if (nomes.length < 5) naoMedi("não achei os contêineres da pilha");
const procura = (onde: string, texto: string, minimo: number) => {
  if (texto.length < minimo) naoMedi(`${onde}: texto curto demais (${texto.length})`);
  if (onde.includes("_db_") && !texto.includes(controle)) naoMedi(`${onde}: a busca não achou nem o número de controle`);
  const achados = usados.filter((u) => texto.includes(u)).length;
  if (achados) ruim = 1;
  console.log(`  ${achados ? "✗" : "✓"} ${onde}: ${achados} número(s) achado(s) em ${texto.length} letras`);
};
for (const n of nomes) procura(`registros de ${n}`, await roda(["logs", "--since", inicio, n]), /_(db|edge_runtime|kong|auth)_/.test(n) ? 200 : 0);
const copia = await roda(["exec", `supabase_db_${PROJETO}`, "pg_dump", "-U", "postgres", "--data-only", "postgres"]);
procura("cópia de todos os dados do banco", copia, 100_000);
// A busca tem de achar o que está lá: o e-mail inventado aparece na cópia.
if (!copia.includes("registro-")) naoMedi("a cópia não tem as contas desta prova");
console.log(ruim ? "ALGO NÃO BATEU" : `Nenhum dos ${usados.length} números apareceu.`);
await sql.end();
Deno.exit(ruim);
