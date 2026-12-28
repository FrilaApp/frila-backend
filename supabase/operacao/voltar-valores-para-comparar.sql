-- supabase/operacao/voltar-valores-para-comparar.sql
--
-- A volta da migração 20261225100000 (tabela para comparar ao publicar a vaga). Vai ao servidor como migração nova, nunca à mão.
-- Desfaz a leitura, a tabela, a chave do recurso e as duas trocas: a regra das versões mínimas e configuracao_do_app.
-- Para só tirar o texto da tela, não use isto: desligue a chave (valores-para-comparar.md).
--
-- O que se perde: os valores trocados à mão na tabela e as versões mínimas de valor_sugerido. Nenhum dado de pessoa.
-- No mesmo PR da volta, tire do supabase/seed.sql o trecho "A tabela da convenção": sem a tabela, a semente falharia.
-- O app que já tem a tela não quebra: sem o recurso em configuracao_do_app, ele nem pede a tabela.

select set_config('lock_timeout', '2s', true);

do $volta$
declare
  c_check  constant text := E'\'valor_sugerido\'::text, ';
  c_config constant text := E'case when privado.recurso_na_versao(\'valor_sugerido\', configuracao_do_app.plataforma, v_versao)\n'
    || E'                      then jsonb_build_object(\'valor_sugerido\', true) else \'{}\'::jsonb end || ';
  v_check  text := pg_get_constraintdef((select oid from pg_constraint where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso'));
  v_def    text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  if length(v_check) - length(replace(v_check, c_check, '')) is distinct from length(c_check) or length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'recurso_versao_minima_recurso ou configuracao_do_app mudou: confira o que tirar';
  end if;
  execute replace(v_def, c_config, '');
  delete from privado.recurso_versao_minima where recurso = 'valor_sugerido';
  alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
  execute 'alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso ' || replace(v_check, c_check, '');
  delete from privado.recurso where chave = 'valor_sugerido';
  drop function public.valores_para_comparar();
  drop table privado.valor_para_comparar;
end $volta$;
