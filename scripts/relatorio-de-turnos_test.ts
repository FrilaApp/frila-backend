// A consulta do relatório de turnos, contra o Postgres local: o estado da posição junto da função do relatório.
//
// Fica fora da CI das Edge Functions, que não tem banco. Só aceita o banco local, com os dados sintéticos da semente:
//
//   eval "$(supabase status -o env | grep -E '^(API_URL|DB_URL|ANON_KEY|SERVICE_ROLE_KEY)=' | sed 's/^/export /')"
//   deno test --allow-all --lock=deno.lock --frozen scripts/relatorio-de-turnos_test.ts

import postgres from "npm:postgres@3.4.4";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { consultarTurnos } from "../supabase/functions/exportar-turnos/index.ts";

const ler = (nome: string) => {
  const valor = Deno.env.get(nome);
  if (!valor) throw new Error(`falta ${nome}; veja o cabeçalho deste arquivo`);
  return valor;
};
const DB = ler("DB_URL");
if (!["127.0.0.1", "localhost"].includes(new URL(DB).hostname)) throw new Error("só o ambiente local");

const sql = postgres(DB, { max: 2 });
const teste = (name: string, fn: () => Promise<void>) => Deno.test({ name, fn, sanitizeOps: false, sanitizeResources: false });
const DESFAZER = new Error("desfazer");

/** Um turno de uma casa, com quem é membro dela e quem trabalhou. */
async function umTurno() {
  const [turno] = await sql`
    select t.id as turno_id, p.id as posicao_id, v.estabelecimento_id, m.usuario_id as da_casa, prof.usuario_id as profissional,
           p.inicio_em
      from public.turno t
      join public.posicao p on p.id = t.posicao_id
      join public.vaga v on v.id = p.vaga_id
      join public.membro_estabelecimento m on m.estabelecimento_id = v.estabelecimento_id
      join public.profissional prof on prof.id = p.profissional_id
     where t.checkin_em is null and p.estado <> 'cancelada'
     order by p.inicio_em
     limit 1
  `;
  assert(turno, "a semente precisa de um turno sem check-in numa casa com membro");
  return turno;
}

teste("relatório: o turno da posição cancelada vem marcado, dos dois lados, na ordem da função", async () => {
  const turno = await umTurno();
  const [de, ate] = [new Date(turno.inicio_em.getTime() - 86_400_000).toISOString(), new Date(turno.inicio_em.getTime() + 86_400_000).toISOString()];
  await sql.begin(async (tx) => {
    for (const cancelado of [false, true]) {
      if (cancelado) await tx`update public.posicao set estado = 'cancelada' where id = ${turno.posicao_id}`;
      for (const [quem, casa] of [[turno.da_casa, turno.estabelecimento_id], [turno.profissional, null]]) {
        const linhas = await consultarTurnos(tx, quem, de, ate, casa);
        const daFuncao = await tx`select turno_id from privado.turnos_exportacao(${quem}::uuid, ${de}::timestamptz, ${ate}::timestamptz, ${casa}::uuid)`;
        assertEquals(linhas.map((l) => l.turno_id), daFuncao.map((l) => l.turno_id), "as mesmas linhas, na mesma ordem");
        assertEquals(linhas.find((l) => l.turno_id === turno.turno_id)?.cancelado, cancelado);
      }
    }
    throw DESFAZER;
  }).catch((erro) => {
    if (erro !== DESFAZER) throw erro;
  });
});
