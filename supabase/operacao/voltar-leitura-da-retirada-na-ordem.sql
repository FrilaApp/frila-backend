-- Volta de 20261225421000_leitura_da_retirada_na_ordem_sobre_a_conta.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-texto-escondido-por-outra-denuncia.sql. As anotações de leitura ficam. Depois, apague a linha da migração
-- em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

drop function privado.operacao_ler_retiradas_da_ordem(uuid, text, uuid), privado.linhas_da_retirada(uuid),
  privado.ordem_segura_a_retirada(uuid, uuid);
comment on table privado.leitura_do_escondido is
  'Quem da Equipe Frila leu o texto escondido por outra denúncia para uma ordem, quando e por quê. Sem o conteúdo.';
