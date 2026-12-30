-- Volta de 20261225438000_versao_dos_servicos_e_regioes.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Não há dado novo: nada se perde. Os apps que mandam a versão passam a receber recusa até a migração voltar. Depois, apague a linha da
-- migração em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

do $volta$
declare
  c_antes  constant text := 'return privado.perfil_com_servicos(v_prof);';
  c_depois constant text := 'return privado.perfil_com_servicos(v_prof) || privado.versoes_do_perfil(v_prof.id);';
  v_def    text := pg_get_functiondef('public.meu_perfil_detalhado()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_depois, '')) <> length(c_depois) then
    raise exception 'voltar_versao_dos_servicos_e_regioes: meu_perfil_detalhado não está como a 20261225438000 deixou. Nada foi desfeito.';
  end if;
  execute replace(v_def, c_depois, c_antes);
end $volta$;

drop function public.definir_servicos(jsonb, text);
drop function public.definir_regioes_atendidas(integer[], boolean, text);
drop function privado.versoes_do_perfil(uuid);
drop function privado.versao_dos_servicos(uuid);
drop function privado.versao_das_regioes(uuid);
