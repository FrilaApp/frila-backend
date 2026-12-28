-- A ordem de autoridade sobre a VAGA passa a segurar a ocorrência (pedido de suporte, denúncia) de um turno dessa vaga.
--
-- privado.ordens_que_prendem('ocorrencia', ...) montava os alvos da ocorrência a partir do autor, da conta, da casa e da
-- chamada, mas não da VAGA do turno ou da posição da ocorrência. Então uma ordem marcada sobre a vaga não prendia a ocorrência
-- daquele turno, e a cópia dela podia sair na rotina. Esta migração acrescenta a vaga aos alvos, pelo turno e pela posição.
--
-- Vai sobre a definição em vigor (bloco `do` com pg_get_functiondef + replace). DEPENDE da 20261224255000 (#831), que recria a
-- função por inteiro: esta migração PARA com erro claro se a 255000 ainda não estiver aplicada, para o conserto não ser apagado
-- sem aviso num servidor que a receba antes do #831. Para também se o trecho da ocorrência não estiver lá exatamente uma vez.
-- Volta: supabase/operacao/voltar-ordem-sobre-a-vaga-prende-a-ocorrencia.sql.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_alvo constant text := E'(\'estabelecimento\', o.estabelecimento_id), (\'chamada\', o.chamada_id)) x(tipo, id)\n               where p_origem = \'ocorrencia\'';
  v_def  text := pg_get_functiondef('privado.ordens_que_prendem(text,uuid)'::regprocedure);
begin
  -- Exige a 20261224255000 (#831): ela recria ordens_que_prendem por inteiro, e por número roda ANTES desta. Se não estiver
  -- aplicada (num servidor que recebeu este pacote antes do #831), este conserto seria apagado sem erro quando ela chegasse.
  -- Por isso paramos com erro claro: os alvos 'evento' e 'convite' só existem na versão da 255000 (a 254000 não os tem).
  if position('p_origem = ''evento''' in v_def) = 0 then
    raise exception 'ordens_que_prendem ainda é anterior à 20261224255000 (#831): aplique o #831 antes deste conserto';
  end if;
  if length(v_def) - length(replace(v_def, c_alvo, '')) <> length(c_alvo) then
    raise exception 'ordens_que_prendem mudou: confira onde entra a vaga do turno/posição da ocorrência';
  end if;
  execute replace(v_def, c_alvo,
    E'(\'estabelecimento\', o.estabelecimento_id), (\'chamada\', o.chamada_id),\n'
    || E'                                     (\'vaga\', (select pz.vaga_id from public.posicao pz where pz.id = o.posicao_id)),\n'
    || E'                                     (\'vaga\', (select pz.vaga_id from public.posicao pz join public.turno tt on tt.posicao_id = pz.id where tt.id = o.turno_id))) x(tipo, id)\n'
    || E'               where p_origem = \'ocorrencia\'');
end $troca$;
