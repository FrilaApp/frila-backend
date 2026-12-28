-- A renovação das contas de revisão passa a valer por 14 dias.
--
-- O turno confirmado fica a 14 dias (eram 2) e a vaga aberta a 17 (eram 5). A distância de 3 dias entre os dois continua:
-- no mesmo horário, a conta de revisão não poderia se candidatar. Nenhuma regra depende destas datas.
-- Troca só as quatro constantes, no corpo em vigor (20261208090000). Vale a partir da próxima renovação.

do $datas$
declare
  v_def text := pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure);
  v_par text[];
begin
  foreach v_par slice 1 in array array[
    ['v_agora + interval ''5 days'';',         'v_agora + interval ''17 days'';'],
    ['v_agora + interval ''5 days 6 hours'';', 'v_agora + interval ''17 days 6 hours'';'],
    ['v_agora + interval ''2 days'';',         'v_agora + interval ''14 days'';'],
    ['v_agora + interval ''2 days 6 hours'';', 'v_agora + interval ''14 days 6 hours'';']]
  loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'renovar_dados_demonstracao mudou: não achei uma vez só %', v_par[1];
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $datas$;
