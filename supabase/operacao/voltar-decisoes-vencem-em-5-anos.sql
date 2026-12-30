-- Volta de 20261225409000 (o registro do conteúdo escondido sai em 5 anos).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-decisoes-vencem-em-5-anos.sql
--
-- Tira o passo da rotina diária e as duas funções. O que já saiu não volta. Sem BEGIN nem COMMIT aqui: quem roda abre a
-- transação (-1). O comando reanalise-desfeita depende desta limpeza: não o use enquanto ela estiver fora.

set local lock_timeout = '2s';

do $volta$
declare
  c_passo constant text := E'\n    [''decisoes_escondidas_vencidas'',     ''privado.apagar_decisoes_vencidas(500)''],';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_passo, '')) <> length(c_passo) then
    raise exception 'a rotina diária não está como se esperava';
  end if;
  execute replace(v_def, c_passo, '');
end $volta$;

drop function privado.apagar_decisoes_vencidas(integer);
drop function privado.o_que_segura_a_decisao(uuid);
