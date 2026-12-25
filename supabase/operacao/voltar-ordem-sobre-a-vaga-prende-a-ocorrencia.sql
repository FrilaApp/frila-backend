-- A volta da migração 20261225120000. Vai ao servidor como migração nova, nunca à mão.
--
-- Tira a vaga dos alvos da ocorrência em privado.ordens_que_prendem: a função volta a não prender a ocorrência pela vaga do
-- turno ou da posição. Para se o trecho não estiver como a 20261225120000 deixou (outra migração mexeu depois).

select set_config('lock_timeout', '2s', true);

do $volta$
declare
  c_vaga constant text :=
      E'(\'estabelecimento\', o.estabelecimento_id), (\'chamada\', o.chamada_id),\n'
   || E'                                     (\'vaga\', (select pz.vaga_id from public.posicao pz where pz.id = o.posicao_id)),\n'
   || E'                                     (\'vaga\', (select pz.vaga_id from public.posicao pz join public.turno tt on tt.posicao_id = pz.id where tt.id = o.turno_id))) x(tipo, id)\n'
   || E'               where p_origem = \'ocorrencia\'';
  c_sem  constant text := E'(\'estabelecimento\', o.estabelecimento_id), (\'chamada\', o.chamada_id)) x(tipo, id)\n               where p_origem = \'ocorrencia\'';
  v_def  text := pg_get_functiondef('privado.ordens_que_prendem(text,uuid)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_vaga, '')) <> length(c_vaga) then
    raise exception 'voltar_ordem_vaga: ordens_que_prendem não está como a 20261225120000 deixou. Confira o que voltar';
  end if;
  execute replace(v_def, c_vaga, c_sem);
end $volta$;
