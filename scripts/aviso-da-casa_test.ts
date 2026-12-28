// A leitura do perfil que separa o texto da casa do texto do profissional no push, contra a API local.
//
// Fica fora da CI das Edge Functions, que não tem banco. Só aceita o banco local, com os dados sintéticos da semente:
//
//   eval "$(supabase status -o env | grep -E '^(API_URL|DB_URL|ANON_KEY|SERVICE_ROLE_KEY)=' | sed 's/^/export /')"
//   deno test --allow-all --lock=deno.lock --frozen scripts/aviso-da-casa_test.ts

import postgres from "npm:postgres@3.4.4";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { contaDaCasa } from "../supabase/functions/enviar-push/index.ts";

const ler = (nome: string) => {
  const valor = Deno.env.get(nome);
  if (!valor) throw new Error(`falta ${nome}; veja o cabeçalho deste arquivo`);
  return valor;
};
const [API, DB, ADMIN] = ["API_URL", "DB_URL", "SERVICE_ROLE_KEY"].map(ler);
for (const url of [API, DB]) {
  if (!["127.0.0.1", "localhost"].includes(new URL(url).hostname)) throw new Error("só o ambiente local");
}

const sql = postgres(DB, { max: 1 });
const teste = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });

/** Quem é membro de uma casa e quem trabalha, na semente. */
async function umaContaDeCadaLado() {
  const [contas] = await sql`
    select m.usuario_id as da_casa, prof.usuario_id as profissional
      from public.membro_estabelecimento m, public.profissional prof
     order by m.usuario_id, prof.usuario_id
     limit 1
  `;
  assert(contas, "a semente precisa de um membro de casa e de um profissional");
  return contas;
}

teste("push: a API diz o perfil de quem é da casa e de quem trabalhou", async () => {
  const contas = await umaContaDeCadaLado();
  const consultar = (caminho: string) => fetch(`${API}/rest/v1/${caminho}`, { headers: { apikey: ADMIN, Authorization: `Bearer ${ADMIN}` } });
  assertEquals(await contaDaCasa(contas.da_casa, consultar), true);
  const resposta = await consultar(`usuario?id=eq.${contas.profissional}&select=perfil`);
  assertEquals(await resposta.json(), [{ perfil: "profissional" }]);
  assertEquals(await contaDaCasa(contas.profissional, consultar), false);
});
