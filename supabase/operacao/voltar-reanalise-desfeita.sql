-- Volta de 20261225404000 (desfazer a decisão da reanálise).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reanalise-desfeita.sql
--
-- Tira o comando. Nada do que foi desfeito muda: a decisão continua "manter", e o registro do que valia antes continua guardado,
-- na coluna e no registro da equipe. Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

drop function privado.operacao_desfazer_reanalise(uuid, text, uuid, text);
drop function privado.desfazer_reanalise(uuid, text, uuid);
drop function privado.avisar_reanalise_desfeita(uuid);
drop function privado.original_apos_desfazer(uuid);
drop function privado.exigir_quem_julga_a_reanalise(uuid, uuid);

-- A lista de antes volta a valer para o que for gravado; as linhas já gravadas ficam.
alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita'))
  not valid;
