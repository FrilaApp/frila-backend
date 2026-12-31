-- Volta de 20261225437000_guarda_de_acesso_sai_em_5_anos.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- O que a rotina já apagou não volta. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';

do $passo$
declare
  c_passo constant text := E',\n    [''guardas_de_acesso_vencidas'',      ''privado.apagar_guardas_de_acesso_vencidas(500)'']';
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_passo, '')) <> length(c_passo) then
    raise exception 'voltar guarda de acesso: o passo não está na rotina diária como se esperava';
  end if;
  execute replace(v_def, c_passo, '');
end $passo$;

drop function privado.apagar_guardas_de_acesso_vencidas(integer);
