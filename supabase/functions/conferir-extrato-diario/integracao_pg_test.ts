// Integração com Postgres REAL (não o sqlClient falso dos outros testes): as linhas do extrato chegam ao
// banco como lista. Com `${JSON.stringify(linhas)}::jsonb`, o postgres.js 3.4.4 codificava de novo, o banco
// recebia um texto JSON e `registrar_extrato_e_conferir_dia` recusava SEMPRE (422). Roda só com
// FRILA_PG_TESTE_URL apontando para o banco LOCAL da stack (porta 54322), com as migrações.
import postgres from "npm:postgres@3.4.4";
import { assertEquals, assertRejects } from "jsr:@std/assert@1.0.19";
import { criarSqlClient } from "./index.ts";

const URL = Deno.env.get("FRILA_PG_TESTE_URL");

Deno.test({
  name: "integração Postgres: conferirDia manda o extrato como lista e a recusa do banco vira pendência",
  ignore: !URL,
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const adm = postgres(URL!, { max: 1, connect_timeout: 5 });
    const conta = `integracao_${crypto.randomUUID()}`;
    const linha = {
      id: "lanc_1",
      tipo: "PAYMENT_CUSTODY_BLOCK", // só é gravado: não cria diferença nem alerta.
      valor_centavos: -15000,
      data: "2026-01-10",
      cobranca_id: null,
      fatura: null,
    };
    try {
      const cliente = criarSqlClient({ dbUrl: URL });
      const resumo = await cliente.conferirDia(conta, "2026-01-10", [linha, { ...linha, id: "lanc_2" }]);
      assertEquals([resumo.linhas_total, resumo.linhas_novas], [2, 2]);

      const vazio = await cliente.conferirDia(conta, "2026-01-11", []);
      assertEquals(vazio.linhas_total, 0);

      // Uma linha inválida desfaz o dia inteiro, e o motivo novo é aceito pelo banco.
      await assertRejects(() =>
        cliente.conferirDia(conta, "2026-01-12", [{ ...linha, id: "lanc_3" }, { ...linha, id: "com espaço" }])
      );
      await cliente.registrarFalhaDia(conta, "2026-01-12", "gravacao_falhou");

      const linhas = await adm`
        select lancamento_id, valor_centavos::int as valor from privado.pagamento_extrato_linha
         where conta_emissora_id = ${conta} order by lancamento_id`;
      assertEquals(linhas.map((l) => [l.lancamento_id, l.valor]), [["lanc_1", -15000], ["lanc_2", -15000]]);
      const dias = await adm`
        select dia::text as dia, estado, motivo from privado.pagamento_conferencia_dia
         where conta_emissora_id = ${conta} order by dia`;
      assertEquals(dias.map((d) => [d.dia, d.estado, d.motivo]), [
        ["2026-01-10", "concluida", null],
        ["2026-01-11", "concluida", null],
        ["2026-01-12", "pendente", "gravacao_falhou"],
      ]);
    } finally {
      // As duas tabelas são permanentes por gatilho: a limpeza do teste o desliga só nesta transação.
      await adm.begin(async (t) => {
        await t`select set_config('frila.limpando_extrato_pagamento', 'sim', true)`;
        await t`delete from privado.pagamento_extrato_linha where conta_emissora_id = ${conta}`;
        await t`alter table privado.pagamento_conferencia_dia disable trigger pagamento_conferencia_dia_sem_delete`;
        await t`delete from privado.pagamento_conferencia_dia where conta_emissora_id = ${conta}`;
        await t`alter table privado.pagamento_conferencia_dia enable trigger pagamento_conferencia_dia_sem_delete`;
        await t`delete from privado.falha_execucao
                 where origem = 'conferir_extrato' and codigo = 'conferencia_extrato_dia_pendente'
                   and detalhes ->> 'dia' = '2026-01-12' and detalhes ->> 'motivo' = 'gravacao_falhou'`;
      });
      await adm.end({ timeout: 2 });
    }
  },
});
