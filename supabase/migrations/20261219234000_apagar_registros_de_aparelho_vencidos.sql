-- Retenção dos registros de aparelho da entrada (ok do Cauê em 19/12/2026, com este limite):
--   · privado.dispositivos_confiaveis: apagado 30 dias depois de vencer (expira_em) ou de ser cancelado (revogado_em), o que vier primeiro;
--   · privado.desafios_dispositivo (o pedido de confirmação): apagado 30 dias depois de vencer ou de ser usado.
-- Não apaga conta, senha, sessão, perfil nem aparelho ainda lembrado, e não escreve em privado.sessoes_verificadas.
--
-- O aparelho com sessão viva ligada a ele fica. A FK sessoes_verificadas.dispositivo_id é `on delete set null`, e
-- privado.sessao_tem_dispositivo_verificado trata `dispositivo_id` nulo como verificado: apagar o aparelho vencido de
-- uma sessão que continua em auth.sessions a faria voltar de não verificada para verificada.
--
-- Volta: select cron.unschedule('apagar_registros_de_aparelho_vencidos'), drop function da função e
-- comment on table ... is null nas duas tabelas. A limpeza só apaga registro vencido; não há volta de dado.

select set_config('lock_timeout', '2s', true);

create function privado.apagar_registros_de_aparelho_vencidos(p_limite integer default 500)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_corte    timestamptz := privado.agora() - interval '30 days';
  v_lim      integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_alvo     uuid[];
  v_aparelhos integer;
  v_pedidos   integer;
  v_mantidos  integer;
begin
  -- 1. Escolhe e trava o lote. `least` ignora o nulo: sem revogação, vale o vencimento. O aparelho mantido por sessão
  --    viva fica fora do lote, para não ocupar o lugar de quem pode sair.
  v_alvo := array(
    select d.id
      from privado.dispositivos_confiaveis d
     where least(d.expira_em, d.revogado_em) <= v_corte
       and not exists (select 1 from privado.sessoes_verificadas sv
                         join auth.sessions s on s.id = sv.session_id
                        where sv.dispositivo_id = d.id)
     order by least(d.expira_em, d.revogado_em)
     limit v_lim
       for update of d skip locked
  );

  -- 2. Instrução nova, com retrato novo e as linhas já travadas: quem tenta gravar uma marca para um aparelho travado
  --    espera na FK, e a marca gravada antes da trava aparece aqui. Sem brecha entre a conferência e a exclusão.
  delete from privado.dispositivos_confiaveis d
   where d.id = any (v_alvo)
     and not exists (select 1 from privado.sessoes_verificadas sv
                       join auth.sessions s on s.id = sv.session_id
                      where sv.dispositivo_id = d.id);
  get diagnostics v_aparelhos = row_count;

  with alvo as (
    select p.id
      from privado.desafios_dispositivo p
     where least(p.expira_em, p.usado_em) <= v_corte
     order by least(p.expira_em, p.usado_em)
     limit v_lim
       for update skip locked
  )
  delete from privado.desafios_dispositivo p using alvo a where p.id = a.id;
  get diagnostics v_pedidos = row_count;

  select count(*)::integer into v_mantidos
    from privado.dispositivos_confiaveis d
   where least(d.expira_em, d.revogado_em) <= v_corte
     and exists (select 1 from privado.sessoes_verificadas sv
                   join auth.sessions s on s.id = sv.session_id
                  where sv.dispositivo_id = d.id);

  -- Só contagens: o pg_cron guarda "1 row", então o registro da rodada é esta linha no log do Postgres.
  raise log 'apagar_registros_de_aparelho_vencidos: dispositivos_apagados=% desafios_apagados=% dispositivos_mantidos_por_sessao=%',
    v_aparelhos, v_pedidos, v_mantidos;

  return jsonb_build_object(
    'dispositivos_apagados', v_aparelhos,
    'desafios_apagados', v_pedidos,
    'dispositivos_mantidos_por_sessao', v_mantidos
  );
end $$;

comment on function privado.apagar_registros_de_aparelho_vencidos(integer) is
  'Retenção (LGPD, ok do Cauê em 19/12/2026): apaga o aparelho confiável 30 dias depois de vencer ou de ser revogado, o que vier primeiro, e o pedido de confirmação 30 dias depois de vencer ou de ser usado. Aparelho com sessão viva em auth.sessions ligada a ele fica até a sessão acabar: a FK é on delete set null e sessao_tem_dispositivo_verificado trata dispositivo_id nulo como verificado, então apagá-lo faria a sessão não verificada voltar a ser verificada. Lote de 500 por tabela (teto 5000), diária no pg_cron. Devolve e registra no log só contagens.';
revoke all on function privado.apagar_registros_de_aparelho_vencidos(integer) from public, anon, authenticated;
grant execute on function privado.apagar_registros_de_aparelho_vencidos(integer) to service_role;

comment on table privado.dispositivos_confiaveis is
  'Aparelhos lembrados na entrada (hash do token, plataforma e datas). Retenção: apagado 30 dias depois de vencer ou de ser revogado, o que vier primeiro (privado.apagar_registros_de_aparelho_vencidos, diária); com sessão viva ligada a ele, só depois que a sessão acaba.';
comment on table privado.desafios_dispositivo is
  'Pedidos de confirmação de aparelho por código (guarda e-mail e hash do e-mail). Retenção: apagado 30 dias depois de vencer ou de ser usado (privado.apagar_registros_de_aparelho_vencidos, diária).';

-- Diária às 05:53 UTC, fora dos horários que já existem.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('apagar_registros_de_aparelho_vencidos')
      where exists (select 1 from cron.job where jobname = 'apagar_registros_de_aparelho_vencidos');
    perform cron.schedule(
      'apagar_registros_de_aparelho_vencidos',
      '53 5 * * *',
      'select privado.apagar_registros_de_aparelho_vencidos()'
    );
  end if;
end $$;
