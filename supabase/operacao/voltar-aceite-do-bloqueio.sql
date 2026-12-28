-- Volta de 20261225386000: desliga o recurso e devolve `bloquear`, `configuracao_do_app` e `meus_dados` ao que eram.
-- Os aceites já guardados FICAM (a tabela e o gatilho que a limpa na exclusão de conta não saem).
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-aceite-do-bloqueio.sql
begin;
select set_config('lock_timeout', '2s', true);

update privado.recurso set ligado = false where chave = 'aceite_do_bloqueio';

drop function public.bloquear(text, uuid, text);
alter function privado.bloquear(text, uuid) set schema public;
grant execute on function public.bloquear(text, uuid) to authenticated;

do $volta$
declare
  c_def constant text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
  c_entra constant text := E'case when privado.recurso_ligado(\'aceite_do_bloqueio\')\n'
    || E'                      then jsonb_build_object(\'aceite_do_bloqueio\', true) else \'{}\'::jsonb end || ';
begin
  if position(c_entra in c_def) = 0 then
    raise exception 'configuracao_do_app mudou: tire aceite_do_bloqueio à mão';
  end if;
  execute replace(c_def, c_entra, '');
end $volta$;

create or replace function privado.meus_dados(p_usuario uuid)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select privado.textos_do_arquivo(p_usuario, c.j || jsonb_build_object(
    'aviso',       'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.',
    'midias',      privado.midias_do_arquivo(p_usuario, c.j -> 'midias'),
    'ocorrencias', privado.ocorrencias_do_arquivo(p_usuario),
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario),
    'revisoes_de_foto', privado.revisoes_de_foto_do_arquivo(p_usuario)))
    from (select privado.meus_dados_colecoes(p_usuario) as j) c
$function$;
commit;
