// A `tocar-alerta` lendo canal e destinatários do Postgres local de verdade. O Slack é de mentira: nada sai.
//
// Fica fora da CI das Edge Functions, que não tem banco. Só aceita o banco local:
//
//   eval "$(supabase status -o env | grep -E '^DB_URL=' | sed 's/^/export /')"
//   deno test --allow-all --lock=deno.lock --frozen scripts/tocar-alerta_test.ts

import postgres from "npm:postgres@3.4.4";
import { assert, assertEquals } from "jsr:@std/assert@1.0.19";
import { handler } from "../supabase/functions/tocar-alerta/index.ts";

const DB = Deno.env.get("DB_URL");
if (!DB) throw new Error("falta DB_URL; veja o cabeçalho deste arquivo");
if (!["127.0.0.1", "localhost"].includes(new URL(DB).hostname)) throw new Error("só o ambiente local");

Deno.test("tocar-alerta: canal e menções vêm do banco", async () => {
  const sql = postgres(DB, { max: 1 });
  const membro = "U0TESTE0001";
  const [{ canal: antes }] = await sql`select canal from privado.toque where unico`;
  const enviados: { channel: string; text: string }[] = [];
  try {
    await sql`update privado.toque set canal = 'C0TESTE0001' where unico`;
    await sql`insert into privado.toque_destino (membro) values (${membro}) on conflict do nothing`;
    const res = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { "x-agendador-secret": "segredo-de-teste" },
        body: JSON.stringify({ quantos: 1, casos: [{ prazo: "11/02 14:00", protocolo: "aaaaa201" }] }),
      }),
      {
        agendadorSecret: "segredo-de-teste",
        slackToken: "chave-sintetica",
        dbUrl: DB,
        fetchFn: (_url, init) => {
          enviados.push(JSON.parse(String(init?.body)));
          return Promise.resolve(new Response('{"ok": true}'));
        },
      },
    );
    assertEquals(await res.json(), { resultado: "enviado" });
    assertEquals(enviados.length, 1);
    assertEquals(enviados[0].channel, "C0TESTE0001");
    assert(enviados[0].text.includes(`<@${membro}>`));
  } finally {
    await sql`delete from privado.toque_destino where membro = ${membro}`;
    await sql`update privado.toque set canal = ${antes} where unico`;
    await sql.end();
  }
});

Deno.test("tocar-alerta: a conferência da chave fica registrada no banco", async () => {
  const sql = postgres(DB, { max: 1 });
  const membro = "U0TESTE0001";
  const [{ canal: antes }] = await sql`select canal from privado.toque where unico`;
  const [{ cumprida_em: marca }] = await sql`select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'toque'`;
  try {
    await sql`update privado.toque set canal = 'C0TESTE0001' where unico`;
    await sql`insert into privado.toque_destino (membro) values (${membro}) on conflict do nothing`;
    await sql`update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = 'toque'`;
    const res = await handler(
      new Request("http://localhost", {
        method: "POST",
        headers: { "x-agendador-secret": "segredo-de-teste" },
        body: JSON.stringify({ conferir: true }),
      }),
      {
        agendadorSecret: "segredo-de-teste",
        slackToken: "chave-sintetica",
        dbUrl: DB,
        fetchFn: (() => Promise.resolve(Response.json({ ok: true }))) as typeof fetch,
      },
    );
    assertEquals(await res.json(), { resultado: "conferido" });
    const [{ feita }] = await sql`select cumprida_em is not null as feita from privado.denuncia_urgente_condicao where codigo = 'toque'`;
    assert(feita);
  } finally {
    await sql`delete from privado.toque_destino where membro = ${membro}`;
    await sql`update privado.toque set canal = ${antes} where unico`;
    await sql`update privado.denuncia_urgente_condicao set cumprida_em = ${marca} where codigo = 'toque'`;
    await sql.end();
  }
});
