import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.19";
import { consultaSqlSocial, criarConexaoSqlSocial } from "./index.ts";

// Integração opt-in com Postgres local sintético. Não consulta Supabase remoto.
const dbUrl = Deno.env.get("SOCIAL_TEST_DB_URL");
Deno.test({
  name: "autenticar-social: Postgres cancela consulta lenta com statement_timeout e permite próxima consulta",
  ignore: !dbUrl,
  async fn() {
    const sql = criarConexaoSqlSocial(dbUrl!);
    try {
      const erro = await assertRejects(() => consultaSqlSocial(sql, async (tx) => {
        const [config] = await tx`select current_setting('statement_timeout') as prazo`;
        assertEquals(config.prazo, "1s");
        await tx`select pg_sleep(5)`;
      }));
      assertEquals((erro as { code?: string }).code, "57014");
      const [fora] = await sql`select current_setting('statement_timeout') as prazo`;
      assertEquals(fora.prazo, "0"); // SET LOCAL não vaza para a sessão/pool
      const [proxima] = await consultaSqlSocial(sql, (tx) => tx`select 1 as ok, current_setting('statement_timeout') as prazo`);
      assertEquals(proxima.ok, 1);
      assertEquals(proxima.prazo, "1s");
    } finally {
      await sql.end({ timeout: 0.5 });
    }
  },
});
