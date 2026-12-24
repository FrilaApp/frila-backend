-- A vaga começada que ficou sem lugar nenhum se encerra na hora.
--
-- O lugar reaberto por atraso que ninguém pega é cancelado uma hora antes do fim (`alertar_atrasos`). A vaga seguia
-- `publicada` até o turno acabar, e a casa lia uma vaga aberta com zero lugares. Agora, se não sobrou lugar aberto nem
-- confirmado, ela vai a `encerrada` no mesmo passo, o estado que receberia de `fechar_turnos_e_vagas` no fim do turno.
-- Com alguém confirmado, nada muda: o turno segue.
--
-- A vaga é travada antes dos lugares, em ordem de id, como em `fechar_turnos_e_vagas`.
-- A que já estiver assim quando a migração entrar se encerra na primeira execução do agendador (de minuto em minuto).

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_antes  text := pg_get_functiondef('privado.alertar_atrasos()'::regprocedure);
  v_trecho constant text := $a$  update public.posicao p
     set estado = 'cancelada'
   where p.estado = 'aberta'
     and p.reaberta_por_atraso_de is not null
     and v_agora >= p.fim_em - interval '1 hour';
$a$;
begin
  if (length(v_antes) - length(replace(v_antes, v_trecho, ''))) <> length(v_trecho) then
    raise exception 'privado.alertar_atrasos: o fechamento da posição reaberta não está como esperado';
  end if;
  execute replace(v_antes, v_trecho, $b$  perform 1
    from public.vaga g
   where g.estado = 'publicada'
     and v_agora >= g.fim_em - interval '1 hour'
     and v_agora < g.fim_em
     and exists (select 1 from public.posicao p where p.vaga_id = g.id and p.reaberta_por_atraso_de is not null)
   order by g.id
     for no key update of g;

$b$ || v_trecho || $b$
  -- Sem lugar aberto nem confirmado, a vaga acabou: a casa não pode ler "aberta" até o fim do turno.
  update public.vaga g
     set estado = 'encerrada'
   where g.estado = 'publicada'
     and v_agora >= g.fim_em - interval '1 hour'
     and v_agora < g.fim_em
     and exists (select 1 from public.posicao p where p.vaga_id = g.id and p.reaberta_por_atraso_de is not null)
     and not exists (select 1 from public.posicao p where p.vaga_id = g.id and p.estado in ('aberta', 'confirmada'));
$b$);
end $troca$;
