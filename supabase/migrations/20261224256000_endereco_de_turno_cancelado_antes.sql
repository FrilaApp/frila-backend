-- O endereço que fica depois da exclusão da conta é o do turno que aconteceu.
--
-- As duas rotinas que limpam as vagas (limpar_contas_anonimizadas e limpar_vagas_de_casa_sem_ninguem) mantêm o endereço da vaga com
-- presença verificada. O turno cancelado antes de começar deixa de contar para isso, mesmo com a presença verificada. O ponto no
-- mapa sai junto, pelo gatilho de 20261224210000. Valor, horários e o cancelamento continuam guardados.
--
-- As vagas que já existem são alcançadas pela próxima rodada diária. O endereço que já saiu não volta.
-- Volta: supabase/operacao/voltar-endereco-de-turno-cancelado-antes.sql, que só repõe a regra de antes.

select set_config('lock_timeout', '2s', true);

create function privado.turno_cancelado_antes_do_inicio(p_posicao uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  -- Sem o registro da hora do cancelamento não dá para dizer que foi antes: o endereço fica.
  select exists (select 1 from public.posicao p join public.ocorrencia o on o.posicao_id = p.id and o.tipo = 'cancelamento'
                  where p.id = p_posicao and p.estado = 'cancelada' and o.criada_em < p.inicio_em)
$$;
comment on function privado.turno_cancelado_antes_do_inicio(uuid) is
  'O turno desta posição foi cancelado antes da hora de começar. Usada pela limpeza do endereço das vagas depois da exclusão da conta.';
revoke all on function privado.turno_cancelado_antes_do_inicio(uuid) from public, anon, authenticated, service_role;

do $troca$
declare
  c_antes  constant text := 'tu.verificacao = ''verificado''';
  c_depois constant text := '(tu.verificacao = ''verificado'' and not privado.turno_cancelado_antes_do_inicio(po.id))';
  v_par text[];
  v_def text;
begin
  foreach v_par slice 1 in array array[['privado.limpar_contas_anonimizadas(integer)', '4'], ['privado.limpar_vagas_de_casa_sem_ninguem(integer)', '1']] loop
    v_def := pg_get_functiondef(v_par[1]::regprocedure);
    if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) * v_par[2]::int then
      raise exception '% mudou: confira onde o endereço fica', v_par[1];
    end if;
    execute replace(v_def, c_antes, c_depois);
  end loop;
end $troca$;
