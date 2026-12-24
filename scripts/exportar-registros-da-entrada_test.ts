// A `exportar-meus-dados` de verdade contra o Postgres local: os aparelhos lembrados e os pedidos de
// confirmação saem como o contrato 0.2.127 descreve, só os do titular e sem código nem versão embaralhada.
//
// Fica fora da CI das Edge Functions, que não tem banco. Só aceita o banco local, com contas sintéticas:
//
//   eval "$(supabase status -o env | grep '^DB_URL=' | sed 's/^/export /')"
//   deno test --allow-all --lock=deno.lock --frozen scripts/exportar-registros-da-entrada_test.ts

import postgres from "npm:postgres@3.4.4";
import { assertEquals } from "jsr:@std/assert@1.0.19";
import { criarSqlClient } from "../supabase/functions/exportar-meus-dados/index.ts";

const DB = Deno.env.get("DB_URL") ?? "";
if (!["127.0.0.1", "localhost"].includes(URL.parse(DB)?.hostname ?? "")) {
  throw new Error("DB_URL tem de ser a do banco local; veja o cabeçalho deste arquivo");
}

const [TITULAR, OUTRA, SEM_REGISTRO, SEM_CADASTRO] = Array.from({ length: 4 }, () => crypto.randomUUID());
const EM = (dia: number) => `2026-12-${dia}T12:00:00+00:00`;

Deno.test("exportação: registros da entrada na conta, só os do titular e sem segredo", async (t) => {
  const sql = postgres(DB, { max: 1 });
  const { meusDados } = criarSqlClient({ dbUrl: DB });
  try {
    for (const id of [TITULAR, OUTRA, SEM_REGISTRO, SEM_CADASTRO]) {
      const email = `${id}@frila.test`;
      await sql`
        insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
        values (${id}, 'authenticated', 'authenticated', ${email}, '{}', '{}', now(), now())
      `;
      if (id === SEM_CADASTRO) continue;
      await sql`
        insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
        values (${id}, 'contratante', 'Conta Sintética', ${email}, '1990-01-01', '2026-09-22', now())
      `;
      if (id === SEM_REGISTRO) continue;
      await sql`
        insert into privado.dispositivos_confiaveis
          (usuario_id, token_hash, plataforma, criado_em, ultimo_uso_em, expira_em, revogado_em)
        values (${id}, ${`segredo-b-${id}`}, 'web', ${EM(20)}, ${EM(21)}, ${EM(30)}, null),
               (${id}, ${`segredo-a-${id}`}, 'ios', ${EM(10)}, ${EM(11)}, ${EM(29)}, ${EM(12)})
      `;
      await sql`
        insert into privado.desafios_dispositivo
          (usuario_id, email_normalizado, email_hash, plataforma, tentativas, reenvios, ultimo_reenvio_em, criado_em, expira_em, usado_em)
        values (${id}, ${email}, ${`segredo-c-${id}`}, 'android', 2, 1, ${EM(15)}, ${EM(14)}, ${EM(16)}, null)
      `;
    }
    const dados = await meusDados(TITULAR);

    await t.step("aparelhos lembrados, do mais antigo para o mais novo, com o cancelado", () => {
      assertEquals(dados?.aparelhos_lembrados, [
        { plataforma: "ios", criado_em: EM(10), ultimo_uso_em: EM(11), expira_em: EM(29), revogado_em: EM(12) },
        { plataforma: "web", criado_em: EM(20), ultimo_uso_em: EM(21), expira_em: EM(30), revogado_em: null },
      ]);
    });
    await t.step("pedidos de confirmação", () => {
      assertEquals(dados?.pedidos_de_confirmacao, [{
        email: `${TITULAR}@frila.test`,
        plataforma: "android",
        tentativas: 2,
        reenvios: 1,
        criado_em: EM(14),
        ultimo_reenvio_em: EM(15),
        expira_em: EM(16),
        usado_em: null,
      }]);
    });
    await t.step("nenhum segredo nem dado da outra conta, e o resto da exportação continua lá", () => {
      const texto = JSON.stringify(dados);
      assertEquals([texto.includes("segredo-"), texto.includes(OUTRA)], [false, false]);
      assertEquals((dados?.conta as { id: string }).id, TITULAR);
    });
    await t.step("quem não tem registro recebe listas vazias, e conta sem cadastro segue sem exportação", async () => {
      const vazia = await meusDados(SEM_REGISTRO);
      assertEquals([vazia?.aparelhos_lembrados, vazia?.pedidos_de_confirmacao], [[], []]);
      assertEquals(await meusDados(SEM_CADASTRO), null);
    });
  } finally {
    // `delete` direto em `usuario` só existe aqui: são as contas que este teste criou.
    await sql`delete from public.usuario where id in ${sql([TITULAR, OUTRA, SEM_REGISTRO])}`;
    await sql`delete from auth.users where id in ${sql([TITULAR, OUTRA, SEM_REGISTRO, SEM_CADASTRO])}`;
    await sql.end({ timeout: 5 });
  }
});
