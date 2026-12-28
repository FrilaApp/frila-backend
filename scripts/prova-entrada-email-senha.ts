// Prova, por HTTP e numa pilha local, que entrar com e-mail e senha continua funcionando de ponta a ponta:
// senha errada, aparelho novo com o código do e-mail, aparelho lembrado, cadastro e leitura da conta.
// Confere também que uma entrada que não é CPF nem CNPJ é recusada (422). Só dados inventados, e nenhum número de documento:
// por HTTP não se prova a entrada por documento, porque a função confere o dígito antes de chegar ao banco. O ligar e o
// desligar são provados em scripts/ensaio-pacote-entrada-documento.sh.
//
// Uso, com as variáveis do `supabase status -o env` e as funções servidas:
//   deno run --allow-net --allow-env --lock=deno.lock --frozen scripts/prova-entrada-email-senha.ts
// Saída 1 se algo não bater.
const env = (n: string) => Deno.env.get(n) ?? "";
const API = env("API_URL"), ANON = env("ANON_KEY"), SERVICO = env("SERVICE_ROLE_KEY"), CAIXA = env("MAILPIT_URL");
if (!["127.0.0.1", "localhost"].includes(new URL(API || "http://x").hostname)) {
  console.error("não medi: só pilha local (API_URL)");
  Deno.exit(2);
}
const email = `prova-${crypto.randomUUID().slice(0, 8)}@frila.test`, senha = "senha-inventada-da-prova-1";
const ip = `10.20.${crypto.getRandomValues(new Uint8Array(2)).join(".")}`;
let ruim = 0;
const confere = (oque: string, ok: boolean, veio: unknown) => {
  if (!ok) ruim = 1;
  console.log(`  ${ok ? "✓" : "✗"} ${oque}: ${veio}`);
};
async function chama(caminho: string, corpo: unknown, token = ANON) {
  const r = await fetch(`${API}${caminho}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: token === SERVICO ? SERVICO : ANON, Authorization: `Bearer ${token}`, "cf-connecting-ip": ip },
    body: JSON.stringify(corpo),
  });
  return { status: r.status, j: await r.json().catch(() => ({})) };
}
const entrar = (extra: Record<string, unknown>) => chama("/functions/v1/autenticar-senha", { senha, plataforma: "ios", ...extra });

await chama("/auth/v1/admin/users", { email, password: senha, email_confirm: true }, SERVICO);
let r = await entrar({ email, senha: "errada" });
confere("senha errada", r.status === 401 && r.j.code === "credenciais_invalidas", `${r.status} ${r.j.code}`);
r = await entrar({ email });
confere("aparelho novo pede o código", r.status === 200 && r.j.status === "desafio_otp", `${r.status} ${r.j.status ?? r.j.code}`);
let codigo = "";
for (let i = 0; i < 20 && !codigo; i++) {
  await new Promise((ok) => setTimeout(ok, 300));
  const m = (await (await fetch(`${CAIXA}/api/v1/search?query=${encodeURIComponent(`to:${email}`)}`)).json()).messages?.[0];
  if (m) codigo = (await (await fetch(`${CAIXA}/api/v1/message/${m.ID}`)).json()).Text.match(/\b\d{6}\b/)?.[0] ?? "";
}
confere("o código chegou no e-mail", codigo !== "", codigo ? "6 números" : "não chegou");
r = await chama("/functions/v1/confirmar-dispositivo-otp", { tipo: "login_dispositivo", desafio_id: r.j.desafio_id, codigo, plataforma: "ios", lembrar_dispositivo: true });
confere("o código abre a sessão e lembra o aparelho", r.status === 200 && !!r.j.sessao?.access_token && !!r.j.device_token, `${r.status} ${r.j.code ?? ""}`);
const { device_token } = r.j;
r = await entrar({ email, device_token });
confere("aparelho lembrado entra direto", r.status === 200 && r.j.status === "autenticado", `${r.status} ${r.j.status ?? r.j.code}`);
const token = r.j.sessao?.access_token ?? "";
r = await chama("/rest/v1/rpc/criar_conta", { perfil: "contratante", nome: "Conta de Prova", telefone: "", nascimento: "1990-01-01", termos_versao: "2026-12-16", sinal_idade: null }, token);
confere("cadastro sem documento, como os apps de hoje", r.status === 200 && r.j.email === email, `${r.status} ${r.j.code ?? r.j.perfil}`);
r = await chama("/rest/v1/rpc/minha_conta", {}, token);
confere("a conta abre", r.status === 200 && r.j.email === email, r.status);
r = await entrar({ identificador: "isto-nao-e-documento" });
confere("o que não é documento é recusado", r.status === 422, `${r.status} ${r.j.code}`);
Deno.exit(ruim);
