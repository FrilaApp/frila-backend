-- O texto da vaga que a equipe oculta à mão passa a deixar a mesma frase neutra da denúncia urgente (20261224300000): "Texto não disponível"
-- é verdade antes e depois da decisão. O que já estava com a marca antiga troca junto. "Republicar" e a devolução reconhecem as duas.
do $troca$
declare
  c_funcao constant regprocedure := 'privado.operacao_moderar_texto(uuid,text,text,uuid)';
  v_def    text := pg_get_functiondef(c_funcao);
  v_vezes  int := (length(v_def) - length(replace(v_def, '[removido pela moderação]', ''))) / length('[removido pela moderação]');
begin
  if v_vezes <> 1 then
    raise exception 'operacao_moderar_texto: esperava 1 marca, achei %', v_vezes;
  end if;
  execute replace(v_def, '[removido pela moderação]', 'Texto não disponível');
end $troca$;

with travadas as (
  select v.id from public.vaga v where v.responsavel_local = '[removido pela moderação]' order by v.id for no key update
)
update public.vaga v set responsavel_local = 'Texto não disponível' from travadas t where t.id = v.id;
