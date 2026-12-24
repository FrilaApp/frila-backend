-- A vaga começada que ficou sem lugar nenhum se encerra em até um minuto.
--
-- Depois do início, lugar cancelado não volta. Três caminhos deixavam a vaga começada sem ninguém e ainda `publicada`
-- ou `preenchida` até o turno acabar, e a casa lia uma vaga aberta, ou completa, com zero lugares:
--   * o lugar reaberto por atraso que ninguém pegou, cancelado uma hora antes do fim (`alertar_atrasos`);
--   * a única pessoa que saiu, ou foi tirada pela casa, com o turno em andamento;
--   * o atraso marcado a menos de uma hora do fim, quando o lugar não reabre.
-- Agora `alertar_atrasos`, que roda de minuto em minuto, leva essa vaga a `encerrada`, o estado que ela receberia de
-- `fechar_turnos_e_vagas` no fim do turno. Com lugar aberto ou alguém confirmado, nada muda.
--
-- A vaga é travada antes dos lugares, em ordem de id, como em `fechar_turnos_e_vagas`. Só as que vão mudar.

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
   where g.estado in ('publicada', 'preenchida')
     and g.inicio_em <= v_agora
     and g.fim_em > v_agora
     and exists (select 1 from public.posicao p where p.vaga_id = g.id)
     and not exists (select 1 from public.posicao p
                      where p.vaga_id = g.id
                        and (p.estado = 'confirmada'
                             or (p.estado = 'aberta'
                                 and not (p.reaberta_por_atraso_de is not null and v_agora >= p.fim_em - interval '1 hour'))))
   order by g.id
     for no key update of g;

$b$ || v_trecho || $b$
  -- Vaga começada sem lugar aberto nem confirmado acabou: a casa não pode ler "aberta" ou "completa" até o fim do turno.
  update public.vaga g
     set estado = 'encerrada'
   where g.estado in ('publicada', 'preenchida')
     and g.inicio_em <= v_agora
     and g.fim_em > v_agora
     and exists (select 1 from public.posicao p where p.vaga_id = g.id)
     and not exists (select 1 from public.posicao p where p.vaga_id = g.id and p.estado in ('aberta', 'confirmada'));
$b$);
end $troca$;
