-- Turno realizado é o que a pessoa cumpriu: o check-in verificado de um turno em andamento ainda não conta.
--
-- A presença passa a entrar em `turnos_realizados` e na taxa quando o turno deixa de estar `confirmada` (o fechamento o
-- marca como `cumprida`) ou quando o fim dele já passou. A falta continua contando na hora (RN12).

do $troca$
declare
  t record;
  v_def text;
begin
  for t in
    select *
      from (values
        ('privado.recalcular_comparecimento(uuid)',
         $antes$where p.profissional_id = prof and t.verificacao = 'verificado';$antes$,
         $depois$where p.profissional_id = prof and t.verificacao = 'verificado'
     and (p.estado <> 'confirmada' or p.fim_em <= privado.agora());$depois$),
        ('privado.reconciliar_comparecimento()',
         $antes$count(*) filter (where t.verificacao = 'verificado')$antes$,
         $depois$count(*) filter (where t.verificacao = 'verificado' and (pos.estado <> 'confirmada' or pos.fim_em <= v_agora))$depois$)
      ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;

-- Quem está no meio de um turno agora já tinha a presença contada.
select privado.recalcular_comparecimento(x.profissional_id)
  from (select distinct p.profissional_id
          from public.posicao p
          join public.turno t on t.posicao_id = p.id
         where p.estado = 'confirmada' and p.fim_em > privado.agora()
           and t.verificacao = 'verificado' and p.profissional_id is not null) x;
