-- Correção do PR-11b (#764): devolução no extrato é conferida pela SOMA, não pela existência de um pedido.
--
-- Antes, qualquer pedido de estorno da cobrança, mesmo recusado e nunca enviado, calava o alerta; o valor não
-- era comparado e devolução de cobrança desconhecida passava em silêncio.
--
-- Mudam só três pontos dos corpos do #764: o ramo de devolução, a conferência da soma depois do laço e a
-- retenção, que deixa de apagar linhas de devolução (sem elas a soma ficaria menor que a real; não têm
-- dado pessoal). `create or replace` mantém as permissões. Continua sem mudar cobrança nem mover dinheiro.
--
-- Nomes dos lançamentos: o #764 esperava tipos que o Asaas não envia (PAYMENT_SPLIT, PAYMENT_REFUNDED,
-- PAYMENT_CUSTODY_UNBLOCK e afins). Valem os da lista de https://docs.asaas.com/reference/recuperar-extrato,
-- conferidos no extrato do sandbox de 21/12/2026: PAYMENT_REVERSAL, INTERNAL_TRANSFER_DEBIT/CREDIT e
-- PAYMENT_CUSTODY_BLOCK_REVERSAL. CHARGEBACK e os cancelamentos de estorno vêm só da documentação.
-- Tipo desconhecido passa a gerar um alerta por tipo por dia.

-- 1 = dinheiro que saiu da cobrança; -1 = saída desfeita; nulo = não é devolução.
create function privado.sinal_devolucao_extrato(p_tipo text)
returns integer language sql immutable security definer set search_path = '' as $$
  select case
    when p_tipo in ('PAYMENT_REVERSAL', 'CHARGEBACK') then 1
    when p_tipo in ('PAYMENT_REFUND_CANCELLED', 'REFUND_REQUEST_CANCELLED', 'CHARGEBACK_REVERSAL') then -1
  end
$$;

revoke all on function privado.sinal_devolucao_extrato(text) from public, anon, authenticated;

-- Estornar cobrança em garantia solta o bloqueio antes do vencimento (sandbox, 23/12/2026). Só é "nosso
-- estorno" com as três provas: a saída aparece no extrato no MESMO dia, há pedido nosso enviado ou
-- concluído, e o total devolvido da cobrança cabe no que pedimos. Faltando uma, o alerta segue.
-- Limite: o extrato só tem data; liberação por outra via no mesmo dia do nosso estorno não se distingue.
create function privado.desbloqueio_do_nosso_estorno(
  p_cobranca_id uuid,
  p_data date,
  p_linhas jsonb
)
returns boolean
language sql stable security definer set search_path = '' as $$
  with c as (
    select conta_emissora_id, provedor_cobranca_id, numero_fatura_provedor
      from privado.pagamento_cobranca
     where id = p_cobranca_id
  ),
  -- Linhas do dia vêm do parâmetro: no meio do laço a tabela ainda não tem as que seguem o desbloqueio.
  do_dia as (
    select nullif(btrim(e.value ->> 'id'), '') as lancamento_id,
           privado.sinal_devolucao_extrato(upper(btrim(e.value ->> 'tipo'))) as sinal,
           (e.value ->> 'valor_centavos')::bigint as valor,
           nullif(btrim(e.value ->> 'data'), '')::date as data
      from c, jsonb_array_elements(p_linhas) e
     where nullif(btrim(e.value ->> 'cobranca_id'), '') = c.provedor_cobranca_id
        or (nullif(btrim(e.value ->> 'cobranca_id'), '') is null
            and nullif(btrim(e.value ->> 'fatura'), '') = c.numero_fatura_provedor)
  ),
  todas as (
    select lancamento_id, sinal, valor from do_dia
    union
    select l.lancamento_id, privado.sinal_devolucao_extrato(l.tipo), l.valor_centavos
      from c
      join privado.pagamento_extrato_linha l on l.conta_emissora_id = c.conta_emissora_id
     where l.provedor_cobranca_id = c.provedor_cobranca_id
        or (l.provedor_cobranca_id is null and l.numero_fatura_provedor = c.numero_fatura_provedor)
  )
  select exists (select 1 from do_dia d where d.sinal = 1 and d.data = p_data)
     -- Zero é estorno cancelado ou excluído: o split não é refeito (sandbox, 23/12), então não cala.
     and (select sum(t.sinal * abs(t.valor)) from todas t where t.sinal is not null) > 0
     and (select sum(t.sinal * abs(t.valor)) from todas t where t.sinal is not null)
         <= (select sum(p.valor_centavos)
               from privado.pagamento_pedido_estorno p
              where p.cobranca_id = p_cobranca_id
                and p.estado in ('concluido', 'enviando', 'incerto', 'aguardando'))
$$;

revoke all on function privado.desbloqueio_do_nosso_estorno(uuid, date, jsonb) from public, anon, authenticated;

create or replace function privado.registrar_extrato_e_conferir_dia(
  p_conta_emissora_id text,
  p_dia date,
  p_linhas jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_hoje date := (v_agora at time zone 'America/Sao_Paulo')::date;
  v_tarifa_esperada bigint;
  v_retencao_dias integer;
  v_elem jsonb;
  v_lanc_id text;
  v_tipo text;
  v_valor bigint;
  v_data date;
  v_prov_cob_id text;
  v_fatura text;
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_r privado.pagamento_repasse;
  v_linhas_total integer := 0;
  v_linhas_novas integer := 0;
  v_difs_novas integer := 0;
  v_alertas_novos integer := 0;
  v_inserida text;
  v_cob_sem_lanc record;
  v_dev record;
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_obrigatoria');
  end if;
  if p_dia is null or not isfinite(p_dia) then
    perform public.erro(422, 'dia_invalido');
  end if;
  if p_linhas is null or jsonb_typeof(p_linhas) <> 'array' then
    perform public.erro(422, 'linhas_extrato_invalidas');
  end if;

  select extrato_tarifa_esperada_centavos, extrato_retencao_dias
    into v_tarifa_esperada, v_retencao_dias
    from privado.pagamento_configuracao
   where id;

  -- Passo 1: só INSERT das linhas do extrato (sem descrição, idempotente).
  for v_elem in select value from jsonb_array_elements(p_linhas) loop
    v_linhas_total := v_linhas_total + 1;
    v_lanc_id := nullif(btrim(coalesce(v_elem ->> 'id', '')), '');
    v_tipo := upper(nullif(btrim(coalesce(v_elem ->> 'tipo', '')), ''));
    v_valor := (v_elem ->> 'valor_centavos')::bigint;
    v_data := case
      when nullif(btrim(coalesce(v_elem ->> 'data', '')), '') is not null
        then (v_elem ->> 'data')::date
      else null
    end;
    v_prov_cob_id := nullif(btrim(coalesce(v_elem ->> 'cobranca_id', '')), '');
    v_fatura := nullif(btrim(coalesce(v_elem ->> 'fatura', '')), '');

    insert into privado.pagamento_extrato_linha (
      conta_emissora_id, lancamento_id, tipo, valor_centavos,
      data_lancamento, provedor_cobranca_id, numero_fatura_provedor, registrado_em
    ) values (
      p_conta_emissora_id, v_lanc_id, v_tipo, v_valor,
      v_data, v_prov_cob_id, v_fatura, v_agora
    )
    on conflict (conta_emissora_id, lancamento_id) do nothing
    returning lancamento_id into v_inserida;

    if v_inserida is not null then
      v_linhas_novas := v_linhas_novas + 1;
    end if;

    -- Passo 2: conferência da linha (nunca muda cobrança nem move dinheiro).
    if v_tipo = 'PAYMENT_RECEIVED' then
      v_c := null;
      if v_prov_cob_id is not null then
        select * into v_c
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and c.provedor_cobranca_id = v_prov_cob_id
         limit 1;
      end if;

      if v_c.id is null then
        if p_dia <= v_hoje - 1 then
          if privado.registrar_diferenca_conferencia(
            p_conta_emissora_id, p_dia, 'cobranca_desconhecida', null, v_lanc_id, null, v_valor
          ) then
            v_difs_novas := v_difs_novas + 1;
          end if;
        end if;
      elsif not v_c.recebimento_gravado then
        if p_dia <= v_hoje - 1 then
          if privado.registrar_diferenca_conferencia(
            p_conta_emissora_id, p_dia, 'recebido_sem_registro', v_c.id, v_lanc_id, null, v_valor
          ) then
            v_difs_novas := v_difs_novas + 1;
          end if;
        end if;
      elsif v_valor is distinct from v_c.recebimento_valor_centavos then
        if privado.registrar_diferenca_conferencia(
          p_conta_emissora_id, p_dia, 'valor_recebido_divergente',
          v_c.id, v_lanc_id, v_c.recebimento_valor_centavos, v_valor
        ) then
          v_difs_novas := v_difs_novas + 1;
        end if;
      end if;

    elsif privado.sinal_devolucao_extrato(v_tipo) is not null then
      -- Aqui só a cobrança que não é nossa. A soma da cobrança conhecida é conferida depois do laço,
      -- com todas as linhas do dia já gravadas.
      if p_dia <= v_hoje - 1 and not exists (
        select 1
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and (c.provedor_cobranca_id = v_prov_cob_id
                or (v_prov_cob_id is null and c.numero_fatura_provedor = v_fatura))
      ) then
        if privado.registrar_diferenca_conferencia(
          p_conta_emissora_id, p_dia, 'cobranca_desconhecida', null, v_lanc_id, null, v_valor
        ) then
          v_difs_novas := v_difs_novas + 1;
        end if;
      end if;

    elsif v_tipo = 'PAYMENT_FEE' then
      -- Tarifa: esperado configurável; sem valor configurado, só grava.
      if v_tarifa_esperada is not null and abs(v_valor) is distinct from v_tarifa_esperada then
        v_c := null;
        if v_prov_cob_id is not null then
          select * into v_c
            from privado.pagamento_cobranca c
           where c.conta_emissora_id = p_conta_emissora_id
             and c.provedor_cobranca_id = v_prov_cob_id
           limit 1;
        end if;
        if privado.registrar_diferenca_conferencia(
          p_conta_emissora_id, p_dia, 'tarifa_divergente',
          v_c.id, v_lanc_id, v_tarifa_esperada, abs(v_valor)
        ) then
          v_difs_novas := v_difs_novas + 1;
        end if;
      end if;

    elsif v_tipo = 'PAYMENT_CUSTODY_BLOCK' then
      -- Bloqueio normal de garantia: apenas gravado em `pagamento_extrato_linha` (casa por fatura).
      null;

    elsif v_tipo in ('PAYMENT_CUSTODY_BLOCK_REVERSAL') then
      -- Ajuste 2: desfazimento de bloqueio no vencimento é normal; só alerta antes do vencimento ou sem cobrança.
      v_c := null;
      v_r := null;
      if v_fatura is not null then
        select * into v_c
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and c.numero_fatura_provedor = v_fatura
         limit 1;
        if found then
          select * into v_r
            from privado.pagamento_repasse r
           where r.cobranca_id = v_c.id;
        end if;
      end if;

      if v_c.id is null
         or (
           (v_r.garantia_vence_em is null
             or coalesce(v_data, p_dia) < (v_r.garantia_vence_em at time zone 'America/Sao_Paulo')::date)
           and privado.desbloqueio_do_nosso_estorno(v_c.id, coalesce(v_data, p_dia), p_linhas) is not true
         ) then
        if not exists (
          select 1
            from privado.falha_execucao f
           where f.origem = 'conferir_extrato'
             and f.codigo = 'extrato_desfazimento_bloqueio_inesperado'
             and f.detalhes ->> 'lancamento_id' = v_lanc_id
        ) then
          perform privado.registrar_falha_execucao(
            'conferir_extrato',
            'extrato_desfazimento_bloqueio_inesperado',
            jsonb_build_object(
              'lancamento_id', v_lanc_id,
              'cobranca_id', v_c.id,
              'fatura', v_fatura,
              'antes_do_vencimento', (v_c.id is not null and v_r.garantia_vence_em is not null)
            )
          );
          v_alertas_novos := v_alertas_novos + 1;
        end if;
      end if;

    elsif v_tipo = 'INTERNAL_TRANSFER_CREDIT' then
      -- Volta do split num estorno, ou comissão recebida: apenas gravada.
      null;

    elsif v_tipo in ('INTERNAL_TRANSFER_DEBIT', 'TRANSFER') then
      -- O split da nossa cobrança sai como INTERNAL_TRANSFER_DEBIT. Saída sem cobrança nossa vira alerta.
      v_c := null;
      if v_prov_cob_id is not null then
        select * into v_c
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and c.provedor_cobranca_id = v_prov_cob_id
         limit 1;
      end if;
      if v_c.id is null and not exists (
        select 1
          from privado.falha_execucao f
         where f.origem = 'conferir_extrato'
           and f.codigo = 'extrato_transferencia_sem_cobranca'
           and f.detalhes ->> 'lancamento_id' = v_lanc_id
      ) then
        perform privado.registrar_falha_execucao(
          'conferir_extrato',
          'extrato_transferencia_sem_cobranca',
          jsonb_build_object('lancamento_id', v_lanc_id)
        );
        v_alertas_novos := v_alertas_novos + 1;
      end if;
      if v_c.id is not null and v_tipo = 'INTERNAL_TRANSFER_DEBIT' then
        select * into v_q from privado.pagamento_cotacao q where q.id = v_c.cotacao_id;
        if abs(v_valor) is distinct from v_q.repasse_centavos then
          if privado.registrar_diferenca_conferencia(
            p_conta_emissora_id, p_dia, 'split_divergente',
            v_c.id, v_lanc_id, v_q.repasse_centavos, abs(v_valor)
          ) then
            v_difs_novas := v_difs_novas + 1;
          end if;
        end if;
      end if;

    else
      -- Tipo desconhecido: um alerta por tipo por dia, com o primeiro lançamento visto.
      if not exists (
        select 1
          from privado.falha_execucao f
         where f.origem = 'conferir_extrato'
           and f.codigo = 'extrato_tipo_desconhecido'
           and f.detalhes ->> 'tipo' = v_tipo
           and f.detalhes ->> 'dia' = p_dia::text
      ) then
        perform privado.registrar_falha_execucao(
          'conferir_extrato',
          'extrato_tipo_desconhecido',
          jsonb_build_object('lancamento_id', v_lanc_id, 'tipo', v_tipo, 'dia', p_dia)
        );
        v_alertas_novos := v_alertas_novos + 1;
      end if;
    end if;
  end loop;

  -- Passo 2b: soma devolvida no extrato contra a soma dos nossos estornos, por cobrança tocada hoje.
  for v_dev in
    select c.id, s.devolvido, s.ultima_saida, a.autorizado
      from privado.pagamento_cobranca c
      cross join lateral (
        select sum(privado.sinal_devolucao_extrato(l.tipo) * abs(l.valor_centavos))::bigint as devolvido,
               (array_agg(l.lancamento_id order by l.data_lancamento desc nulls last, l.lancamento_id desc)
                 filter (where privado.sinal_devolucao_extrato(l.tipo) = 1))[1] as ultima_saida
          from privado.pagamento_extrato_linha l
         where l.conta_emissora_id = c.conta_emissora_id
           and privado.sinal_devolucao_extrato(l.tipo) is not null
           and (l.provedor_cobranca_id = c.provedor_cobranca_id
                or (l.provedor_cobranca_id is null and l.numero_fatura_provedor = c.numero_fatura_provedor))
      ) s
      cross join lateral (
        -- O débito sai no pedido, não na conclusão: conta também o que já foi enviado e segue em curso.
        select coalesce(sum(p.valor_centavos), 0)::bigint as autorizado
          from privado.pagamento_pedido_estorno p
         where p.cobranca_id = c.id
           and p.estado in ('concluido', 'enviando', 'incerto', 'aguardando')
      ) a
     where c.id in (
         -- Só as cobranças com linha de devolução no extrato deste dia.
         select k.id
           from jsonb_array_elements(p_linhas) e
           join privado.pagamento_cobranca k
             on k.conta_emissora_id = p_conta_emissora_id
            and (k.provedor_cobranca_id = nullif(btrim(e.value ->> 'cobranca_id'), '')
                 or (nullif(btrim(e.value ->> 'cobranca_id'), '') is null
                     and k.numero_fatura_provedor = nullif(btrim(e.value ->> 'fatura'), '')))
          where privado.sinal_devolucao_extrato(upper(btrim(e.value ->> 'tipo'))) is not null
       )
       and s.devolvido > a.autorizado
     order by c.id
  loop
    -- A chave é a última saída: repetir o dia não duplica, e uma devolução nova acusa de novo.
    if privado.registrar_diferenca_conferencia(
      p_conta_emissora_id, p_dia, 'devolucao_sem_intencao',
      v_dev.id, v_dev.ultima_saida, v_dev.autorizado, v_dev.devolvido
    ) then
      v_difs_novas := v_difs_novas + 1;
    end if;
  end loop;

  -- Passo 2c: cancelamento de estorno que zera a devolução. O desbloqueio pode ter sido calado num dia
  -- anterior, quando a saída ainda valia; agora a garantia está encerrada sem o dinheiro ter voltado.
  for v_dev in
    select c.id, u.lancamento_id, c.numero_fatura_provedor as fatura
      from privado.pagamento_cobranca c
      join privado.pagamento_extrato_linha u
        on u.conta_emissora_id = c.conta_emissora_id
       and u.tipo = 'PAYMENT_CUSTODY_BLOCK_REVERSAL'
       and u.numero_fatura_provedor = c.numero_fatura_provedor
     where c.id in (
         select k.id
           from jsonb_array_elements(p_linhas) e
           join privado.pagamento_cobranca k
             on k.conta_emissora_id = p_conta_emissora_id
            and (k.provedor_cobranca_id = nullif(btrim(e.value ->> 'cobranca_id'), '')
                 or (nullif(btrim(e.value ->> 'cobranca_id'), '') is null
                     and k.numero_fatura_provedor = nullif(btrim(e.value ->> 'fatura'), '')))
          where upper(btrim(e.value ->> 'tipo')) in ('PAYMENT_REFUND_CANCELLED', 'REFUND_REQUEST_CANCELLED')
       )
       and (select sum(privado.sinal_devolucao_extrato(l.tipo) * abs(l.valor_centavos))
              from privado.pagamento_extrato_linha l
             where l.conta_emissora_id = c.conta_emissora_id
               and privado.sinal_devolucao_extrato(l.tipo) is not null
               and (l.provedor_cobranca_id = c.provedor_cobranca_id
                    or (l.provedor_cobranca_id is null and l.numero_fatura_provedor = c.numero_fatura_provedor))
           ) <= 0
       and not exists (
         select 1
           from privado.falha_execucao f
          where f.origem = 'conferir_extrato'
            and f.codigo = 'extrato_desfazimento_bloqueio_inesperado'
            and f.detalhes ->> 'lancamento_id' = u.lancamento_id
       )
  loop
    perform privado.registrar_falha_execucao(
      'conferir_extrato',
      'extrato_desfazimento_bloqueio_inesperado',
      jsonb_build_object(
        'lancamento_id', v_dev.lancamento_id,
        'cobranca_id', v_dev.id,
        'fatura', v_dev.fatura,
        'estorno_cancelado', true
      )
    );
    v_alertas_novos := v_alertas_novos + 1;
  end loop;

  -- Passo 3: registro nosso sem lançamento no extrato após D+1 (Ajuste 5).
  -- Só acusa se o dia seguinte já estiver 'concluida' (linhas gravadas) e p_dia ainda estiver
  -- dentro da janela de retenção configurada (evita falso positivo na virada 23:59->00:01 e em
  -- reprocessamento de dia antigo).
  if p_dia <= v_hoje - 2
    and (v_retencao_dias is null or p_dia > v_hoje - v_retencao_dias)
    and exists (
      select 1
        from privado.pagamento_conferencia_dia d_seg
       where d_seg.conta_emissora_id = p_conta_emissora_id
         and d_seg.dia = p_dia + 1
         and d_seg.estado = 'concluida'
    )
  then
    for v_cob_sem_lanc in
      select c.id, c.recebimento_valor_centavos
        from privado.pagamento_cobranca c
       where c.conta_emissora_id = p_conta_emissora_id
         and c.recebimento_gravado
         and c.provedor_cobranca_id is not null
         and (c.recebimento_conhecido_em at time zone 'America/Sao_Paulo')::date = p_dia
         and not exists (
           select 1
             from privado.pagamento_extrato_linha l
            where l.conta_emissora_id = p_conta_emissora_id
              and l.tipo = 'PAYMENT_RECEIVED'
              and l.provedor_cobranca_id = c.provedor_cobranca_id
         )
    loop
      if privado.registrar_diferenca_conferencia(
        p_conta_emissora_id, p_dia, 'registro_sem_lancamento',
        v_cob_sem_lanc.id, null, v_cob_sem_lanc.recebimento_valor_centavos, null
      ) then
        v_difs_novas := v_difs_novas + 1;
      end if;
    end loop;
  end if;

  insert into privado.pagamento_conferencia_dia (
    conta_emissora_id, dia, estado, linhas_lidas, tentativas,
    conferida_em, proxima_tentativa_em, motivo, atualizado_em
  ) values (
    p_conta_emissora_id, p_dia, 'concluida', v_linhas_total, 1,
    v_agora, null, null, v_agora
  )
  on conflict (conta_emissora_id, dia) do update
     set estado = 'concluida',
         linhas_lidas = excluded.linhas_lidas,
         tentativas = privado.pagamento_conferencia_dia.tentativas + 1,
         conferida_em = v_agora,
         proxima_tentativa_em = null,
         motivo = null,
         atualizado_em = v_agora;

  return jsonb_build_object(
    'dia', p_dia,
    'linhas_total', v_linhas_total,
    'linhas_novas', v_linhas_novas,
    'diferencas_novas', v_difs_novas,
    'alertas_novos', v_alertas_novos
  );
end $$;

create or replace function privado.limpar_extrato_antigo()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_dias integer;
  v_apagadas integer := 0;
begin
  select extrato_retencao_dias
    into v_dias
    from privado.pagamento_configuracao
   where id;

  if v_dias is null then
    return 0;
  end if;

  perform set_config('frila.limpando_extrato_pagamento', 'sim', true);
  delete from privado.pagamento_extrato_linha l
   where l.registrado_em < privado.agora() - make_interval(days => v_dias)
     and privado.sinal_devolucao_extrato(l.tipo) is null
     and not exists (
       select 1
         from privado.pagamento_conferencia_dia d
        where d.conta_emissora_id = l.conta_emissora_id
          and d.estado = 'pendente'
          and l.data_lancamento in (d.dia, d.dia + 1)
     );
  get diagnostics v_apagadas = row_count;
  perform set_config('frila.limpando_extrato_pagamento', '', true);

  return v_apagadas;
end $$;
