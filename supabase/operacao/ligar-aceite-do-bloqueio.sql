-- Liga, de uma vez, a regra nova (o bloqueio não cancela turno confirmado) e a frase com o aceite na tela de bloquear.
-- Ordem e volta: supabase/operacao/aceite-do-bloqueio.md
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/ligar-aceite-do-bloqueio.sql
begin;
do $confere$
begin
  if position('aceite_do_bloqueio' in pg_get_functiondef('public.gerar_codigo_checkin(uuid)'::regprocedure)) = 0
     or position('aceite_do_bloqueio' in pg_get_functiondef('public.validar_codigo_checkin(uuid,text,integer)'::regprocedure)) = 0
     or position('aceite_do_bloqueio' in pg_get_functiondef('public.detalhe_vaga(uuid)'::regprocedure)) = 0 then
    raise exception 'a regra do turno confirmado não segue a chave: aplique 20261225386000 antes de ligar';
  end if;
end $confere$;
update privado.recurso set ligado = true where chave = 'aceite_do_bloqueio';
select chave, ligado from privado.recurso where chave = 'aceite_do_bloqueio';
commit;
