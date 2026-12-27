-- A candidatura que não pode mais ser escolhida sai da lista e da contagem.
--
-- Vale para a lista de candidatos e para a contagem do painel. A candidatura continua `pendente` e volta quando puder ser
-- escolhida de novo; escolhê-la responde `candidatura_indisponivel`. Turno no mesmo horário não tira da lista: a escolha
-- responde `turno_sobreposto`, como hoje.

do $troca$
declare
  t record;
  v_def text;
begin
  for t in
    select *
      from (values
        ('public.candidatos_da_vaga(uuid)',
         $antes$and c.estado = 'pendente'$antes$,
         $depois$and c.estado = 'pendente'
       and exists (select 1 from public.profissional pr join public.usuario u on u.id = pr.usuario_id
                    where pr.id = c.profissional_id and u.estado = 'ativa')$depois$),
        ('public.painel_estabelecimento(uuid,timestamptz,timestamptz)',
         $antes$and c.estado = 'pendente'$antes$,
         $depois$and c.estado = 'pendente'
                  and exists (select 1 from public.profissional pr join public.usuario u on u.id = pr.usuario_id
                               where pr.id = c.profissional_id and u.estado = 'ativa')$depois$),
        ('public.escolher_candidato(uuid)',
         $antes$perform public.erro(422, 'inelegivel', 'perfil_suspenso');$antes$,
         $depois$perform public.erro(409, 'candidatura_indisponivel');$depois$)
      ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
