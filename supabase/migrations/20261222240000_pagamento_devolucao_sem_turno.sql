-- PR-08d: Pix recebido sem turno devolve sozinho, integral, com condições e teto diário. O teto é da
-- configuração e nulo desliga o automático: nenhum valor no código. O envio continua em `estorno_ativo`, e a
-- releitura no provedor é feita pela função de envio.

alter table privado.pagamento_configuracao
  add column devolucao_automatica_teto_centavos bigint,
  add constraint pagamento_devolucao_teto_valido check (devolucao_automatica_teto_centavos >= 0);
alter table privado.pagamento_pedido_estorno add column automatico boolean not null default false;
alter table privado.pagamento_devolucao_pendente
  -- O que entrou com o automático desligado fica para a operação, mesmo que o teto seja ligado depois.
  add column automatica_permitida boolean not null default false,
  drop constraint pagamento_devolucao_pendente_origem_valida,
  add constraint pagamento_devolucao_pendente_origem_valida check (
    (origem = 'cancelamento' and ocorrencia_id is not null and situacao in ('a_processar', 'processada'))
    or (origem = 'pagamento_sem_turno' and ocorrencia_id is null and situacao in ('aguarda_operacao', 'processada')));

create or replace function privado.registrar_pagamento_sem_turno()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into privado.pagamento_devolucao_pendente
    (cobranca_id, posicao_id, origem, situacao, automatica_permitida)
  values (new.id, new.posicao_id, 'pagamento_sem_turno', 'aguarda_operacao',
    exists (select from privado.pagamento_configuracao where id and devolucao_automatica_teto_centavos is not null))
  on conflict (cobranca_id) do nothing;
  return null;
end $$;

-- A recusa anterior, mais a reconferência do pedido automático: apareceu turno, não sai.
create or replace function privado.motivo_recusa_devolucao(p_cobranca_id uuid)
returns text language sql security definer set search_path = '' as $$
  select coalesce(
    (select case
        when p.estado = 'cumprida' then 'turno_cumprido'
        when p.estado <> 'cancelada' then 'turno_de_pe'
        when o.motivo is null then 'sem_ocorrencia_de_cancelamento'
        when o.motivo in ('no_show_sem_checkin', 'reabertura_por_atraso') then 'sem_checkin'
        when t.checkin_em is not null then 'com_checkin'
        when o.criada_em >= p.inicio_em then 'cancelado_apos_inicio'
      end
       from privado.pagamento_cobranca c
       join public.posicao p on p.id = c.posicao_id
       join public.turno t on t.id = c.turno_id
       left join lateral (
         select x.motivo, x.criada_em from public.ocorrencia x
          where x.posicao_id = p.id and x.tipo = 'cancelamento'
          order by x.criada_em desc, x.id desc limit 1) o on true
      where c.id = p_cobranca_id and c.cobranca_estado = 'recebida'),
    (select 'turno_encontrado'
       from privado.pagamento_cobranca c
      where c.id = p_cobranca_id
        and exists (select from privado.pagamento_pedido_estorno e
                     where e.cobranca_id = c.id and e.automatico and e.estado in ('pendente', 'aguardando_saldo'))
        and (c.turno_id is not null or c.recebimento_divergente
             or exists (select from public.turno t where t.posicao_id = c.posicao_id))))
$$;

-- Uma linha por transação. A configuração é a primeira trava: a soma do dia e o registro passam por ela.
create function privado.processar_devolucao_sem_turno()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_dia date := (v_agora at time zone 'America/Sao_Paulo')::date;
  v_teto bigint;
  v_d privado.pagamento_devolucao_pendente;
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_p privado.pagamento_pedido_estorno;
  v_motivo text;
  v_erro text;
  v_somado bigint;
begin
  select devolucao_automatica_teto_centavos into v_teto from privado.pagamento_configuracao
   where id and processamento_ativo for no key update;
  if v_teto is null then return false; end if;

  select * into v_d from privado.pagamento_devolucao_pendente d
   where d.origem = 'pagamento_sem_turno' and d.situacao = 'aguarda_operacao'
     and d.automatica_permitida and d.motivo is null
   order by d.criada_em, d.id
   limit 1 for update skip locked;
  if not found then return false; end if;

  begin
    perform 1 from public.posicao where id = v_d.posicao_id for share;
    select * into strict v_c from privado.pagamento_cobranca where id = v_d.cobranca_id for no key update;
    select * into strict v_q from privado.pagamento_cotacao where id = v_c.cotacao_id;
    select coalesce(sum(p.valor_centavos), 0) into v_somado
      from privado.pagamento_pedido_estorno p
     where p.automatico and p.conta_emissora_id = v_c.conta_emissora_id
       and (p.criado_em at time zone 'America/Sao_Paulo')::date = v_dia
       and not (p.estado = 'recusado' and p.envio_iniciado_em is null);

    v_motivo := case
      when v_c.turno_id is not null or exists (select from public.turno t where t.posicao_id = v_c.posicao_id)
        then 'turno_encontrado'
      when v_c.cobranca_estado <> 'revisao_manual' or v_c.recebimento_divergente
        or v_c.recebimento_valor_centavos is distinct from v_q.valor_total_centavos
        then 'valor_ou_divisao_divergente'
      when exists (select from privado.pagamento_intencao_estorno i where i.cobranca_id = v_c.id)
        then 'ja_ha_estorno'
      when v_somado + v_c.recebimento_valor_centavos > v_teto then 'acima_do_teto'
    end;

    if v_motivo is not null then
      update privado.pagamento_devolucao_pendente set motivo = v_motivo where id = v_d.id;
      -- Um alerta por dia.
      if v_motivo = 'acima_do_teto' and not exists (
           select from privado.falha_execucao f
            where f.origem = 'pedido_estorno' and f.codigo = 'devolucao_acima_do_teto'
              and (f.criada_em at time zone 'America/Sao_Paulo')::date = v_dia) then
        perform privado.registrar_falha_execucao('pedido_estorno', 'devolucao_acima_do_teto',
          jsonb_build_object('cobranca_id', v_c.id));
      end if;
    else
      v_p := privado.registrar_pedido_estorno(v_c.id, v_c.recebimento_valor_centavos, v_q.repasse_centavos, v_d.id);
      update privado.pagamento_pedido_estorno set automatico = true where id = v_p.id;
      update privado.pagamento_devolucao_pendente
         set situacao = 'processada', pedido_id = v_p.id, processada_em = v_agora
       where id = v_d.id;
    end if;
  exception when others then
    -- Disputa de travas: a linha fica como estava e volta na próxima rodada.
    if sqlstate in ('40P01', '40001', '55P03') then return false; end if;
    get stacked diagnostics v_erro = message_text;
    v_erro := case when sqlstate = 'PGRST' then v_erro::jsonb ->> 'code' else 'erro_' || lower(sqlstate) end;
    update privado.pagamento_devolucao_pendente set motivo = v_erro where id = v_d.id;
    perform privado.registrar_falha_execucao('pedido_estorno', 'devolucao_nao_registrada',
      jsonb_build_object('cobranca_id', v_d.cobranca_id, 'motivo', v_erro));
  end;

  return true;
end $$;

revoke all on function privado.processar_devolucao_sem_turno() from public, anon, authenticated;
grant execute on function privado.processar_devolucao_sem_turno() to service_role;
