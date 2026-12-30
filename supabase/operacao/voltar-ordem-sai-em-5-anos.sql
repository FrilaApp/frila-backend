-- Volta de 20261225420000_ordem_sai_em_5_anos.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Tira o passo da rotina diária e as duas funções. O registro que já saiu não volta.
-- Depois, apague a linha da migração em supabase_migrations.schema_migrations.

set local lock_timeout = '5s';

do $passo$
declare
  c_passo constant text := E',\n    [''registros_de_ordem_vencidos'',     ''privado.apagar_ordens_vencidas(500)'']';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_passo, '')) <> length(c_passo) then
    raise exception 'voltar-ordem-sai-em-5-anos: o passo não está uma vez só na rotina diária';
  end if;
  execute replace(v_def, c_passo, '');
end $passo$;

drop function privado.apagar_ordens_vencidas(integer), privado.ordens_que_podem_sair();
