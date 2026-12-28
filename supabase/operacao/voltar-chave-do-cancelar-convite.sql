-- Volta de 20261225397000: desliga o recurso e devolve `configuracao_do_app` ao que era. O registro das mudanças FICA.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-chave-do-cancelar-convite.sql
begin;
select set_config('lock_timeout', '2s', true);

update privado.recurso set ligado = false where chave = 'cancelar_convite';

do $volta$
declare
  c_def constant text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
  c_entra constant text := E'case when privado.recurso_ligado(\'cancelar_convite\')\n'
    || E'                      then jsonb_build_object(\'cancelar_convite\', true) else \'{}\'::jsonb end || ';
begin
  if position(c_entra in c_def) = 0 then
    raise exception 'configuracao_do_app mudou: tire cancelar_convite à mão';
  end if;
  execute replace(c_def, c_entra, '');
end $volta$;
commit;
