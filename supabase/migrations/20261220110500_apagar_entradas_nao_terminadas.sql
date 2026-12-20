-- Entrada começada e não terminada sai depois de completar 1 dia, na rotina diária seguinte (condição 2 do Jurídico
-- para a Política 1.8, 20/12/2026).
--
-- A linha mora em auth.flow_state e pode guardar a chave de acesso do provedor. O GoTrue a apaga quando a entrada
-- termina e não limpa as abandonadas. Ela vale 5 minutos (no link mágico, 5 minutos depois do clique, e o link vence
-- junto com o código do e-mail), então com 1 dia nenhum fluxo a usa: entrada social, confirmação de e-mail, troca de
-- e-mail, recuperação de senha, link mágico e SAML. A entrada por código de 6 dígitos nem passa por ela. A única
-- chave que aponta para a tabela é auth.saml_relay_states (on delete cascade), também de minutos.
--
-- Um lote por rodada, sem esperar linha travada pelo Auth (skip locked). Falha aparece em cron.job_run_details, e a
-- privado.verificar_saude avisa a equipe.
--
-- A limpeza apaga sem volta. Volta do código: cron.unschedule('apagar_entradas_nao_terminadas') e drop da função.

select set_config('lock_timeout', '2s', true);

create function privado.apagar_entradas_nao_terminadas(p_limite integer default 10000)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_corte     timestamptz := privado.agora() - interval '1 day';
  v_lim       integer := least(greatest(coalesce(p_limite, 10000), 1), 50000);
  v_apagadas  integer;
  v_restantes integer;
begin
  with alvo as (
    select f.id
      from auth.flow_state f
     where f.created_at <= v_corte
     order by f.created_at
     limit v_lim
       for update skip locked
  )
  delete from auth.flow_state f using alvo a where f.id = a.id;
  get diagnostics v_apagadas = row_count;

  select count(*)::integer into v_restantes from auth.flow_state f where f.created_at <= v_corte;

  -- Só contagens: o pg_cron guarda "1 row", então o registro da rodada é esta linha no log do Postgres.
  raise log 'apagar_entradas_nao_terminadas: entradas_apagadas=% entradas_vencidas_restantes=%', v_apagadas, v_restantes;

  return jsonb_build_object('entradas_apagadas', v_apagadas, 'entradas_vencidas_restantes', v_restantes);
end $$;

comment on function privado.apagar_entradas_nao_terminadas(integer) is
  'Retenção (LGPD, Política 1.8): apaga de auth.flow_state a entrada não terminada depois de completar 1 dia. Lote de 10000 (teto 50000), diária no pg_cron. Devolve e registra no log só contagens.';
revoke all on function privado.apagar_entradas_nao_terminadas(integer) from public, anon, authenticated;
grant execute on function privado.apagar_entradas_nao_terminadas(integer) to service_role;

-- Diária às 05:38 UTC (02:38 de Brasília), fora dos horários que já existem.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('apagar_entradas_nao_terminadas')
      where exists (select 1 from cron.job where jobname = 'apagar_entradas_nao_terminadas');
    perform cron.schedule(
      'apagar_entradas_nao_terminadas',
      '38 5 * * *',
      'select privado.apagar_entradas_nao_terminadas()'
    );
  end if;
end $$;
