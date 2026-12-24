-- supabase/operacao/voltar-endereco-de-turno-cancelado-antes.sql
--
-- A volta da migração 20261224256000. Vai ao servidor como migração nova, nunca à mão. Repõe a regra de antes: o endereço fica em toda
-- vaga com presença verificada, também na do turno cancelado antes de começar. O endereço que já saiu não volta.

select set_config('lock_timeout', '2s', true);

do $volta$
declare
  c_hoje  constant text := '(tu.verificacao = ''verificado'' and not privado.turno_cancelado_antes_do_inicio(po.id))';
  c_antes constant text := 'tu.verificacao = ''verificado''';
  v_par text[];
  v_def text;
begin
  if to_regprocedure('privado.turno_cancelado_antes_do_inicio(uuid)') is null then
    raise exception 'voltar_endereco: a 20261224256000 não está neste banco. Não há o que voltar';
  end if;
  foreach v_par slice 1 in array array[['privado.limpar_contas_anonimizadas(integer)', '4'], ['privado.limpar_vagas_de_casa_sem_ninguem(integer)', '1']] loop
    v_def := pg_get_functiondef(v_par[1]::regprocedure);
    if length(v_def) - length(replace(v_def, c_hoje, '')) <> length(c_hoje) * v_par[2]::int then
      raise exception '% mudou: confira o que voltar', v_par[1];
    end if;
    execute replace(v_def, c_hoje, c_antes);
  end loop;
  drop function privado.turno_cancelado_antes_do_inicio(uuid);
end $volta$;
