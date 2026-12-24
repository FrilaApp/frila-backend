-- O bloqueio não mexe no turno já confirmado (contrato 0.2.133).
--
-- O bloqueio vale dali em diante: vaga, candidatura, escolha, chamada, busca e equipe de confiança continuam fechadas
-- entre as partes. O turno que já estava confirmado segue até o fim, com o código de chegada. Quem não o quer mais
-- cancela por `cancelar_posicao`, com as regras de sempre.
--
-- Chegada, saída, confirmação à mão, avaliação e cancelamento já não olhavam o bloqueio. Olhavam, e deixam de olhar:
--   * gerar_codigo_checkin e validar_codigo_checkin: só existem para um turno, e turno só nasce sem bloqueio. As três
--     funções que confirmam uma posição (candidatar, escolher_candidato e responder_chamada) conferem o bloqueio.
--   * detalhe_vaga, só para o profissional com a posição confirmada na vaga: é de onde o app tira o ponto do local para
--     medir a chegada e a saída. A resposta é a mesma de antes do bloqueio. Vale até 60 minutos depois do fim, o limite da
--     saída: o agendador passa a posição a `cumprida` logo no fim. Depois disso, ou cancelado o turno, volta a 404.
-- O perfil e a foto da outra parte continuam escondidos (`perfil_publico`, `resolver_link_leitura_midia`).
--
-- A troca é feita sobre a definição em vigor, e para se o trecho não estiver lá exatamente uma vez.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_alvo   record;
  v_antes  text;
  v_depois text;
begin
  for v_alvo in
    select *
      from (values
        ('public.gerar_codigo_checkin(uuid)'::regprocedure,
$a$  if privado.bloqueado_com_estabelecimento(privado.usuario_do_profissional(v_pos.profissional_id), v_estab) then
    perform public.erro(404, 'nao_encontrado');
  end if;

$a$, ''),
        ('public.validar_codigo_checkin(uuid,text,integer)'::regprocedure,
$a$  if privado.bloqueado_com_estabelecimento(v_uid, v_estab) then
    perform public.erro(404, 'nao_encontrado');
  end if;

$a$, ''),
        ('public.detalhe_vaga(uuid)'::regprocedure,
$a$  if privado.bloqueado_com_estabelecimento(v_uid, v.estabelecimento_id) then
$a$,
$b$  -- O turno confirmado antes do bloqueio segue (0.2.133): quem está nele continua abrindo a vaga enquanto a
  -- saída ainda pode ser registrada, até 60 minutos depois do fim.
  if privado.bloqueado_com_estabelecimento(v_uid, v.estabelecimento_id)
     and not exists (select 1 from public.posicao x
                      where x.vaga_id = v.id
                        and (x.estado = 'confirmada'
                             or (x.estado = 'cumprida' and privado.agora() <= x.fim_em + interval '60 minutes'))
                        and x.profissional_id = privado.meu_profissional_id()) then
$b$)
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: a conferência do bloqueio não está como esperado', v_alvo.funcao;
    end if;
    v_depois := replace(v_antes, v_alvo.trecho, v_alvo.novo);
    execute v_depois;
  end loop;
end $troca$;
