-- Liga a frase e o aceite na tela de bloquear. Só liga se o servidor já trata o turno confirmado como a frase diz.
-- Ordem e volta: supabase/operacao/aceite-do-bloqueio.md
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/ligar-aceite-do-bloqueio.sql
begin;
do $confere$
begin
  if position('bloqueado_com_estabelecimento' in pg_get_functiondef('public.validar_codigo_checkin(uuid,text,integer)'::regprocedure)) > 0
     or position('bloqueado_com_estabelecimento' in pg_get_functiondef('public.gerar_codigo_checkin(uuid)'::regprocedure)) > 0 then
    raise exception 'o bloqueio ainda impede o código de turno confirmado: aplique a regra nova antes de ligar';
  end if;
end $confere$;
update privado.recurso set ligado = true where chave = 'aceite_do_bloqueio';
select chave, ligado from privado.recurso where chave = 'aceite_do_bloqueio';
commit;
