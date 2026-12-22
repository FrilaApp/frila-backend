-- PR-13: marca própria e imutável de contestação ou estorno externo vindo do provedor.
-- Quando o provedor informa estorno/disputa sem pedido nosso (ou estorno de valor diferente do nosso
-- pedido concluído), a cobrança pode continuar `recebida`, mas a contestação aberta:
-- - coloca telas (PR-12) em `em_analise` (nunca `pago` / `confirmado_retido`);
-- - bloqueia devolução automática nossa (PR-08b/c/d) com `contestacao_provedor_aberta`;
-- - bloqueia liberação de repasse (PR-11a) enquanto aberta ou encerrada `contra_nos`;
-- - entra na lista da operação (`listar_devolucoes_pendentes`);
-- - só pode ser encerrada uma única vez por função explícita da operação (`service_role`).

-- ── 1. Tabela de contestação do provedor ─────────────────────────────────────
create table privado.pagamento_contestacao_provedor (
  cobranca_id uuid primary key references privado.pagamento_cobranca(id),
  tipo text not null,
  detectada_em timestamptz not null default privado.agora(),
  motivo_provedor text not null,
  encerrada_em timestamptz,
  desfecho text,
  encerrada_por text,
  motivo_fechamento text,
  constraint pagamento_contestacao_tipo_valido
    check (tipo in ('estorno_externo', 'disputa')),
  constraint pagamento_contestacao_detectada_em_finita
    check (isfinite(detectada_em)),
  constraint pagamento_contestacao_motivo_provedor_valido
    check (motivo_provedor in (
      'refunded',
      'refund_requested',
      'refund_in_progress',
      'chargeback_requested',
      'chargeback_dispute',
      'awaiting_chargeback_reversal',
      'dunning_requested',
      'dunning_received',
      'estorno_parcial_em_recebida',
      'outro_estorno_ou_disputa'
    )),
  constraint pagamento_contestacao_fechamento_coerente check (
    (encerrada_em is null and desfecho is null and encerrada_por is null and motivo_fechamento is null)
    or (
      encerrada_em is not null
      and isfinite(encerrada_em)
      and encerrada_em >= detectada_em
      and desfecho in ('a_nosso_favor', 'contra_nos')
      and encerrada_por is not null
      and encerrada_por ~ '^[a-z0-9][a-z0-9_.:-]{1,63}$'
      and motivo_fechamento in (
        'disputa_ganha',
        'disputa_perdida',
        'estorno_confirmado_operacao',
        'estorno_cancelado_provedor',
        'falso_positivo_provedor'
      )
    )
  )
);

create index pagamento_contestacao_provedor_abertas_idx
  on privado.pagamento_contestacao_provedor (detectada_em, cobranca_id)
  where encerrada_em is null;

alter table privado.pagamento_contestacao_provedor enable row level security;
revoke all on table privado.pagamento_contestacao_provedor from public, anon, authenticated;

-- ── 2. Imutabilidade da marca inicial e fechamento único pela operação ───────
create function privado.validar_mudanca_contestacao_provedor()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'contestação do provedor permanente' using errcode = '23514';
  end if;

  if new.cobranca_id is distinct from old.cobranca_id
     or new.tipo is distinct from old.tipo
     or new.detectada_em is distinct from old.detectada_em
     or new.motivo_provedor is distinct from old.motivo_provedor then
    raise exception 'marca de contestação do provedor é imutável' using errcode = '23514';
  end if;

  if old.encerrada_em is not null then
    raise exception 'fechamento de contestação do provedor é definitivo' using errcode = '23514';
  end if;

  if new.encerrada_em is null then
    raise exception 'atualização inválida em contestação do provedor' using errcode = '23514';
  end if;

  if current_setting('frila.encerrando_contestacao_provedor', true) is distinct from 'sim' then
    raise exception 'fechamento de contestação exige função explícita da operação' using errcode = '23514';
  end if;

  return new;
end $$;

create trigger pagamento_contestacao_provedor_imutavel
  before update or delete on privado.pagamento_contestacao_provedor
  for each row
  execute function privado.validar_mudanca_contestacao_provedor();

-- ── 3. Fechamento explícito pela operação (uso único, nunca por webhook) ─────
create function privado.encerrar_contestacao_provedor(
  p_cobranca_id uuid,
  p_desfecho text,
  p_encerrada_por text,
  p_motivo_fechamento text
)
returns privado.pagamento_contestacao_provedor
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_row privado.pagamento_contestacao_provedor;
begin
  if p_cobranca_id is null then
    perform public.erro(422, 'cobranca_invalida');
  end if;
  if p_desfecho is null or p_desfecho not in ('a_nosso_favor', 'contra_nos') then
    perform public.erro(422, 'desfecho_contestacao_invalido');
  end if;

  if p_encerrada_por is null or p_encerrada_por !~ '^[a-z0-9][a-z0-9_.:-]{1,63}$' then
    perform public.erro(422, 'encerrada_por_invalido');
  end if;

  if p_motivo_fechamento is null or p_motivo_fechamento not in (
    'disputa_ganha',
    'disputa_perdida',
    'estorno_confirmado_operacao',
    'estorno_cancelado_provedor',
    'falso_positivo_provedor'
  ) then
    perform public.erro(422, 'motivo_fechamento_invalido');
  end if;

  -- Ordem canônica: pagamento_cobranca -> pagamento_contestacao_provedor.
  perform 1 from privado.pagamento_cobranca where id = p_cobranca_id for no key update;

  select * into v_row
    from privado.pagamento_contestacao_provedor
   where cobranca_id = p_cobranca_id
     for update;

  if not found then
    perform public.erro(404, 'contestacao_nao_encontrada');
  end if;
  if v_row.encerrada_em is not null then
    perform public.erro(409, 'contestacao_ja_encerrada');
  end if;

  perform set_config('frila.encerrando_contestacao_provedor', 'sim', true);
  update privado.pagamento_contestacao_provedor
     set encerrada_em = v_agora,
         desfecho = p_desfecho,
         encerrada_por = p_encerrada_por,
         motivo_fechamento = p_motivo_fechamento
   where cobranca_id = p_cobranca_id
   returning * into v_row;
  perform set_config('frila.encerrando_contestacao_provedor', '', true);

  return v_row;
end $$;

-- ── 4. Predicados para telas (PR-12) e repasse (PR-11a) ──────────────────────
-- Aberta -> telas exibem `em_analise` (nunca `pago` nem `confirmado_retido`).
create function privado.cobranca_em_contestacao_aberta(p_cobranca_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from privado.pagamento_contestacao_provedor k
     where k.cobranca_id = p_cobranca_id
       and k.encerrada_em is null
  )
$$;

-- Aberta ou encerrada `contra_nos` -> repasse nunca considerado livre para o profissional.
create function privado.cobranca_contestacao_bloqueia_repasse(p_cobranca_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from privado.pagamento_contestacao_provedor k
     where k.cobranca_id = p_cobranca_id
       and (k.encerrada_em is null or k.desfecho = 'contra_nos')
  )
$$;

-- ── 5. Efeito em devoluções (PR-08b/c/d) e lista da operação ─────────────────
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
             or exists (select from public.turno t where t.posicao_id = c.posicao_id))),
    (select case
        when k.encerrada_em is null then 'contestacao_provedor_aberta'
        when k.desfecho = 'contra_nos' then 'contestacao_provedor_contra_nos'
        else 'contestacao_provedor_encerrada'
      end
       from privado.pagamento_contestacao_provedor k
      where k.cobranca_id = p_cobranca_id))
$$;

create or replace function privado.processar_devolucao_sem_turno()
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
      when exists (select from privado.pagamento_contestacao_provedor k
                    where k.cobranca_id = v_c.id and k.encerrada_em is null)
        then 'contestacao_provedor_aberta'
      when exists (select from privado.pagamento_contestacao_provedor k
                    where k.cobranca_id = v_c.id and k.desfecho = 'contra_nos')
        then 'contestacao_provedor_contra_nos'
      when exists (select from privado.pagamento_contestacao_provedor k
                    where k.cobranca_id = v_c.id)
        then 'contestacao_provedor_encerrada'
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
    v_erro := privado.codigo_do_erro(v_erro, sqlstate);
    update privado.pagamento_devolucao_pendente set motivo = v_erro where id = v_d.id;
    perform privado.registrar_falha_execucao('pedido_estorno', 'devolucao_nao_registrada',
      jsonb_build_object('cobranca_id', v_d.cobranca_id, 'motivo', v_erro));
  end;

  return true;
end $$;

create or replace function privado.listar_devolucoes_pendentes()
returns table (cobranca_id uuid, origem text, situacao text, motivo text, desde timestamptz)
language sql security definer set search_path = '' as $$
  select itens.cobranca_id, itens.origem, itens.situacao, itens.motivo, itens.desde
    from (
      select d.cobranca_id, d.origem, coalesce(p.estado, d.situacao) as situacao,
             case when d.pedido_id is null then d.motivo else p.ultimo_motivo end as motivo,
             d.criada_em as desde
        from privado.pagamento_devolucao_pendente d
        left join privado.pagamento_pedido_estorno p on p.id = d.pedido_id
       where p.estado is distinct from 'concluido' and d.motivo is distinct from 'ja_devolvida'
      union all
      select k.cobranca_id, 'contestacao_provedor' as origem, 'aguarda_operacao' as situacao,
             k.tipo || ':' || k.motivo_provedor as motivo,
             k.detectada_em as desde
        from privado.pagamento_contestacao_provedor k
       where k.encerrada_em is null
    ) itens
   order by itens.desde, itens.cobranca_id, itens.origem
$$;

-- ── 6. Gravação da contestação em `aplicar_consulta_cobranca_pagamento` ──────
drop function privado.aplicar_consulta_cobranca_pagamento(
  bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
  text, timestamptz, date, boolean, boolean, uuid
);

create function privado.aplicar_consulta_cobranca_pagamento(
  p_aviso_id bigint default null,
  p_cobranca_id uuid default null,
  p_recurso_id text default null,
  p_referencia_externa text default null,
  p_conta_emissora_id text default null,
  p_numero_fatura_provedor text default null,
  p_status_provedor text default null,
  p_valor_centavos bigint default null,
  p_split_carteira_id text default null,
  p_split_valor_centavos bigint default null,
  p_motivo text default null,
  p_etapa_esperada integer default null,
  p_recebimento_provedor_precisao text default null,
  p_recebimento_provedor_em timestamptz default null,
  p_recebimento_provedor_data date default null,
  p_credencial_recusada boolean default false,
  p_falha_provedor boolean default false,
  p_consulta_marca uuid default null,
  p_valor_estornado_centavos bigint default null
)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_motivo text;
  v_cob_id uuid := p_cobranca_id;
  v_vaga_id uuid;
  v_posicao_id uuid;
  v_prof_id uuid;
  v_contratante_id uuid;
  v_prof_uid uuid;
  v_vaga public.vaga;
  v_cand_id uuid;
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_ped privado.pagamento_pedido_cobranca;
  v_proc privado.pagamento_aviso_processamento;
  v_novas_tentativas integer;
  v_espera interval;
  v_carteira_esperada text;
  v_divergente boolean := false;
  v_identidade_ok boolean := false;
  v_rec privado.pagamento_reconciliacao;
  v_rec_estado privado.pagamento_reconciliacao_estado;
  v_nova_etapa integer;
  v_novas_falhas integer;
  v_proxima_rec timestamptz;
  v_ref_esperada text;
  v_resultado text;
  v_rec_precisao text;
  v_rec_em timestamptz;
  v_rec_data date;
  v_eh_falha_provedor boolean := coalesce(p_falha_provedor, false) or coalesce(p_credencial_recusada, false);
  v_marca_valida boolean := false;
  v_pode_soltar_nao_paga boolean := false;
  v_cob_estado_mvcc text;
  v_cob_res_ate_mvcc timestamptz;
  v_cob_res_lim_mvcc timestamptz;
  v_reserva_valia boolean := false;
  v_turno_id uuid;
  v_erro_confirmacao text;
  v_sqlstate text;
  v_sqlerrm text;
  v_erro_json jsonb;
  v_contratante_ok boolean := false;
  v_estorno_nosso boolean := false;
  v_pedidos_estorno_qtd integer := 0;
  v_pedidos_estorno_em_curso integer := 0;
  v_pedidos_estorno_total bigint := 0;
  v_pedidos_estorno_concluido bigint := 0;
  v_tipo_contestacao text;
  v_motivo_contestacao text;
  v_contestacao_inserida uuid;
begin
  if p_status_provedor is null or p_status_provedor not in (
    'RECEIVED', 'CONFIRMED', 'PENDING', 'OVERDUE', 'DESCONHECIDO',
    'ESTORNO_OU_DISPUTA', 'REMOVIDA', 'DIVERGENTE', 'DUPLICADA',
    'NAO_ENCONTRADA', 'CONSULTA_FALHOU'
  ) then
    perform public.erro(422, 'status_provedor_invalido');
  end if;

  if p_valor_estornado_centavos is not null and p_valor_estornado_centavos < 0 then
    perform public.erro(422, 'valor_estornado_invalido');
  end if;

  if p_recebimento_provedor_precisao is null then
    if p_recebimento_provedor_em is not null or p_recebimento_provedor_data is not null then
      perform public.erro(422, 'recebimento_provedor_invalido');
    end if;
    v_rec_precisao := 'ausente';
    v_rec_em := null;
    v_rec_data := null;
  elsif p_recebimento_provedor_precisao = 'instante' then
    if p_recebimento_provedor_em is null or not isfinite(p_recebimento_provedor_em)
       or p_recebimento_provedor_data is not null then
      perform public.erro(422, 'recebimento_provedor_invalido');
    end if;
    v_rec_precisao := 'instante';
    v_rec_em := p_recebimento_provedor_em;
    v_rec_data := null;
  elsif p_recebimento_provedor_precisao = 'so_data' then
    if p_recebimento_provedor_data is null or not isfinite(p_recebimento_provedor_data)
       or p_recebimento_provedor_em is not null then
      perform public.erro(422, 'recebimento_provedor_invalido');
    end if;
    v_rec_precisao := 'so_data';
    v_rec_em := null;
    v_rec_data := p_recebimento_provedor_data;
  elsif p_recebimento_provedor_precisao = 'ausente' then
    if p_recebimento_provedor_em is not null or p_recebimento_provedor_data is not null then
      perform public.erro(422, 'recebimento_provedor_invalido');
    end if;
    v_rec_precisao := 'ausente';
    v_rec_em := null;
    v_rec_data := null;
  else
    perform public.erro(422, 'recebimento_provedor_invalido');
  end if;

  if p_motivo is not null then
    v_motivo := left(regexp_replace(lower(btrim(p_motivo)), '[^a-z0-9_.:-]', '_', 'g'), 120);
    if v_motivo = '' then v_motivo := null; end if;
  end if;

  if v_cob_id is null and p_recurso_id is not null and p_conta_emissora_id is not null then
    select c.id into v_cob_id
      from privado.pagamento_cobranca c
     where c.provedor = 'asaas'
       and c.provedor_cobranca_id = p_recurso_id
       and c.conta_emissora_id = p_conta_emissora_id
     limit 1;
  end if;

  if v_cob_id is null and p_referencia_externa is not null then
    select p.cobranca_id into v_cob_id
      from privado.pagamento_pedido_cobranca p
     where p.referencia_externa = p_referencia_externa
     limit 1;
  end if;

  if v_cob_id is null and p_referencia_externa is not null
     and p_referencia_externa ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select c.id into v_cob_id
      from privado.pagamento_cobranca c
     where c.id = p_referencia_externa::uuid
     limit 1;
  end if;

  -- 1º na ordem de travas: recusa de credencial (401/403) para novos envios (`ativo = false`).
  if coalesce(p_credencial_recusada, false) then
    update privado.pagamento_configuracao
       set ativo = false
     where id;

    perform privado.registrar_falha_execucao(
      'aplicar_avisos',
      'credencial_provedor_recusada',
      jsonb_build_object(
        'aviso_id', p_aviso_id,
        'cobranca_id', v_cob_id,
        'motivo', coalesce(v_motivo, 'credencial_recusada')
      )
    );
  end if;

  if p_status_provedor = 'CONSULTA_FALHOU' and p_aviso_id is not null and v_eh_falha_provedor then
    select * into v_proc from privado.pagamento_aviso_processamento where aviso_id = p_aviso_id for update;
    if found and v_proc.estado not in ('aplicado', 'ignorado', 'falhou') then
      v_novas_falhas := v_proc.falhas_provedor + 1;
      v_espera := case v_novas_falhas
        when 1 then interval '2 minutes'
        when 2 then interval '10 minutes'
        when 3 then interval '30 minutes'
        else interval '1 hour'
      end;

      update privado.pagamento_aviso_processamento
         set estado = 'pendente',
             falhas_provedor = v_novas_falhas,
             proxima_tentativa_em = v_agora + v_espera,
             cobranca_id = coalesce(cobranca_id, v_cob_id),
             ultimo_motivo = coalesce(v_motivo, 'consulta_falhou'),
             atualizado_em = v_agora
       where aviso_id = p_aviso_id;

      select * into v_rec_estado
        from privado.pagamento_reconciliacao_estado
       where id
         for update;

      update privado.pagamento_reconciliacao_estado
         set falhas_provedor = falhas_provedor + 1,
             alerta_episodio_emitido = case
               when falhas_provedor + 1 >= 3 then true
               else alerta_episodio_emitido
             end,
             atualizado_em = v_agora
       where id;

      if v_rec_estado.falhas_provedor + 1 >= 3 and not v_rec_estado.alerta_episodio_emitido then
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'provedor_reconciliacao_indisponivel',
          jsonb_build_object('falhas_seguidas', v_rec_estado.falhas_provedor + 1)
        );
      end if;

      return 'reagendado_falha_provedor';
    end if;
    return 'consulta_falhou';
  end if;

  if v_cob_id is null then
    if p_aviso_id is not null then
      select * into v_proc from privado.pagamento_aviso_processamento where aviso_id = p_aviso_id for update;
      if found and v_proc.estado not in ('aplicado', 'ignorado', 'falhou') then
        v_novas_tentativas := v_proc.tentativas + 1;
        if v_novas_tentativas >= 5 then
          update privado.pagamento_aviso_processamento
             set estado = 'falhou',
                 tentativas = 5,
                 ultimo_motivo = coalesce(v_motivo, 'aviso_sem_cobranca'),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'aviso_sem_cobranca',
            jsonb_build_object('aviso_id', p_aviso_id)
          );
          return 'falhou_sem_par';
        else
          v_espera := case v_novas_tentativas
            when 1 then interval '15 seconds'
            when 2 then interval '45 seconds'
            when 3 then interval '120 seconds'
            else interval '300 seconds'
          end;
          update privado.pagamento_aviso_processamento
             set estado = 'pendente',
                 tentativas = v_novas_tentativas,
                 proxima_tentativa_em = v_agora + v_espera,
                 ultimo_motivo = coalesce(v_motivo, 'aguardando_par'),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          return 'reagendado_sem_par';
        end if;
      end if;
    end if;
    return 'sem_par';
  end if;

  if p_status_provedor = 'CONSULTA_FALHOU' then
    if p_aviso_id is not null then
      select * into v_proc from privado.pagamento_aviso_processamento where aviso_id = p_aviso_id for update;
      if found and v_proc.estado not in ('aplicado', 'ignorado', 'falhou') then
        v_novas_tentativas := v_proc.tentativas + 1;
        if v_novas_tentativas >= 5 then
          update privado.pagamento_aviso_processamento
             set estado = 'falhou',
                 tentativas = 5,
                 cobranca_id = v_cob_id,
                 ultimo_motivo = coalesce(v_motivo, 'consulta_falhou'),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'consulta_aviso_falhou',
            jsonb_build_object('aviso_id', p_aviso_id, 'cobranca_id', v_cob_id)
          );
          return 'falhou_consulta';
        else
          v_espera := case v_novas_tentativas
            when 1 then interval '15 seconds'
            when 2 then interval '45 seconds'
            when 3 then interval '120 seconds'
            else interval '300 seconds'
          end;
          update privado.pagamento_aviso_processamento
             set estado = 'pendente',
                 tentativas = v_novas_tentativas,
                 proxima_tentativa_em = v_agora + v_espera,
                 cobranca_id = v_cob_id,
                 ultimo_motivo = coalesce(v_motivo, 'consulta_falhou'),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          return 'reagendado_consulta';
        end if;
      end if;
    else
      select c.cobranca_estado, c.reserva_ate, c.reserva_limite_em
        into v_cob_estado_mvcc, v_cob_res_ate_mvcc, v_cob_res_lim_mvcc
        from privado.pagamento_cobranca c
       where c.id = v_cob_id;

      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, falhas_seguidas, ultima_consulta_em, proxima_consulta_em, reservada_ate, atualizado_em)
      values (v_cob_id, 0, 0, v_agora, v_agora, null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_cob_id
         for update;

      if not privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        return 'marca_consulta_vencida';
      end if;

      v_novas_falhas := v_rec.falhas_seguidas + 1;
      v_proxima_rec := privado.calcular_proxima_consulta_reconciliacao(
        v_cob_estado_mvcc,
        v_cob_res_ate_mvcc,
        v_cob_res_lim_mvcc,
        v_agora,
        v_rec.etapa,
        v_novas_falhas,
        true
      );

      update privado.pagamento_reconciliacao
         set falhas_seguidas = v_novas_falhas,
             ultima_consulta_em = v_agora,
             proxima_consulta_em = v_proxima_rec,
             reservada_ate = null,
             consulta_iniciada_em = null,
             consulta_marca = null,
             atualizado_em = v_agora
       where cobranca_id = v_cob_id;

      select * into v_rec_estado
        from privado.pagamento_reconciliacao_estado
       where id
         for update;

      update privado.pagamento_reconciliacao_estado
         set falhas_provedor = falhas_provedor + 1,
             alerta_episodio_emitido = case
               when falhas_provedor + 1 >= 3 then true
               else alerta_episodio_emitido
             end,
             atualizado_em = v_agora
       where id;

      if v_rec_estado.falhas_provedor + 1 >= 3 and not v_rec_estado.alerta_episodio_emitido then
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'provedor_reconciliacao_indisponivel',
          jsonb_build_object('falhas_seguidas', v_rec_estado.falhas_provedor + 1)
        );
      end if;
    end if;
    return 'consulta_falhou';
  end if;

  -- Lê chaves imutáveis da cobrança sem trava para montar a ordem canônica:
  -- [se RECEIVED: vaga -> candidatura -> posicao] -> agenda -> usuario (order by id) ->
  -- pagamento_cobranca -> pagamento_pedido_cobranca -> pagamento_pedido_estorno ->
  -- aviso_processamento -> pagamento_reconciliacao -> pagamento_reconciliacao_estado.
  select x.vaga_id, c.posicao_id, c.favorecido_profissional_id, q.contratante_id, pr.usuario_id
    into strict v_vaga_id, v_posicao_id, v_prof_id, v_contratante_id, v_prof_uid
    from privado.pagamento_cobranca c
    join privado.pagamento_cotacao q on q.id = c.cotacao_id
    join public.posicao x on x.id = c.posicao_id
    join public.profissional pr on pr.id = c.favorecido_profissional_id
   where c.id = v_cob_id;

  if p_status_provedor = 'RECEIVED' then
    -- Ordem real idêntica a `escolher_candidato`: vaga -> candidatura -> posicao.
    select * into strict v_vaga
      from public.vaga g
     where g.id = v_vaga_id
       for update;

    select k.id into v_cand_id
      from public.candidatura k
      join public.posicao x on x.id = k.posicao_id
     where x.vaga_id = v_vaga_id
       and k.profissional_id = v_prof_id
       and k.estado = 'pendente'
     order by k.id
     limit 1
       for update of k;

    perform 1
      from public.posicao p
     where p.id = v_posicao_id
       for update;
  end if;

  perform privado.travar_agenda_pagamento(v_prof_id);

  perform 1
    from public.usuario u
   where u.id in (v_contratante_id, v_prof_uid)
   order by u.id
     for share;

  select * into strict v_c
    from privado.pagamento_cobranca
   where id = v_cob_id
     for update;

  select * into strict v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  select * into v_ped
    from privado.pagamento_pedido_cobranca
   where cobranca_id = v_cob_id
     for update;

  -- Ordem de travas: o nosso pedido de estorno vem antes do aviso e da conferência.
  if p_status_provedor = 'ESTORNO_OU_DISPUTA'
     or (p_status_provedor = 'RECEIVED' and p_valor_estornado_centavos is not null and p_valor_estornado_centavos > 0) then
    perform 1 from privado.pagamento_pedido_estorno where cobranca_id = v_c.id order by id for update;
  end if;

  if p_aviso_id is not null then
    select * into v_proc
      from privado.pagamento_aviso_processamento
     where aviso_id = p_aviso_id
       for update;
    if found and v_proc.estado in ('aplicado', 'ignorado') then
      return 'ja_processado';
    end if;
  end if;

  if p_status_provedor in ('PENDING', 'OVERDUE', 'NAO_ENCONTRADA') then
    if p_aviso_id is not null then
      update privado.pagamento_aviso_processamento
         set estado = 'ignorado',
             cobranca_id = v_c.id,
             ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
             atualizado_em = v_agora
       where aviso_id = p_aviso_id;
      v_resultado := 'nao_pago';
    else
      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, falhas_seguidas, ultima_consulta_em, proxima_consulta_em, reservada_ate, atualizado_em)
      values (v_c.id, 0, 0, v_agora, v_c.reserva_ate, null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;

      if not privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        v_resultado := 'marca_consulta_vencida';
      elsif v_c.cobranca_estado = 'aguardando_pix' then
        v_marca_valida := (
          p_consulta_marca is not null
          and v_rec.consulta_marca = p_consulta_marca
          and v_rec.consulta_iniciada_em is not null
        );
        v_pode_soltar_nao_paga := (
          v_marca_valida
          and v_rec.consulta_iniciada_em >= v_c.reserva_ate
          and not v_c.recebimento_gravado
          and (
            p_status_provedor in ('PENDING', 'OVERDUE')
            or (
              p_status_provedor = 'NAO_ENCONTRADA'
              and v_c.provedor_cobranca_id is null
              and v_ped.id is not null
              and v_ped.estado = 'incerto'
            )
          )
        );

        if v_pode_soltar_nao_paga then
          update privado.pagamento_cobranca
             set cobranca_estado = 'expirada'
           where id = v_c.id
             and cobranca_estado = 'aguardando_pix';

          if p_status_provedor = 'NAO_ENCONTRADA' and v_ped.id is not null and v_ped.estado = 'incerto' then
            update privado.pagamento_pedido_cobranca
               set estado = 'recusado',
                   proxima_consulta_em = null,
                   ultimo_motivo = 'nao_encontrada_consulta_final',
                   atualizado_em = v_agora
             where id = v_ped.id;
          end if;

          v_proxima_rec := privado.calcular_proxima_consulta_reconciliacao(
            'expirada', v_c.reserva_ate, v_c.reserva_limite_em, v_agora, greatest(v_rec.etapa, 1), 0, false
          );
          update privado.pagamento_reconciliacao
             set etapa = greatest(etapa, 1),
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reserva_solta';
        elsif v_rec.consulta_iniciada_em is not null and v_rec.consulta_iniciada_em < v_c.reserva_ate then
          update privado.pagamento_reconciliacao
             set falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = greatest(v_agora, v_c.reserva_ate),
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'nao_pago';
        elsif v_agora >= v_c.reserva_limite_em then
          perform privado.soltar_reserva_vencida(v_c.id, 'teto_em_consulta');
          update privado.pagamento_reconciliacao
             set falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                   'expirada', v_c.reserva_ate, v_c.reserva_limite_em, v_agora, greatest(v_rec.etapa, 1), 0, false
                 ),
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reserva_solta_por_teto';
        else
          update privado.pagamento_reconciliacao
             set falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                   v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_rec.etapa, 0, false
                 ),
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'nao_pago';
        end if;
      elsif p_etapa_esperada is not null and v_rec.etapa is distinct from p_etapa_esperada then
        v_resultado := 'etapa_ja_avancada';
      elsif v_rec.encerrada_em is not null then
        v_resultado := 'reconciliacao_ja_encerrada';
      elsif v_agora < v_c.reserva_ate then
        update privado.pagamento_reconciliacao
           set falhas_seguidas = 0,
               ultima_consulta_em = v_agora,
               proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                 v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_rec.etapa, 0, false
               ),
               reservada_ate = null,
               consulta_iniciada_em = null,
               consulta_marca = null,
               atualizado_em = v_agora
         where cobranca_id = v_c.id;
        v_resultado := 'nao_pago';
      else
        v_nova_etapa := v_rec.etapa + 1;
        if v_nova_etapa >= 5 then
          update privado.pagamento_reconciliacao
             set etapa = 5,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reconciliacao_encerrada';
        else
          v_proxima_rec := privado.calcular_proxima_consulta_reconciliacao(
            v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_nova_etapa, 0, false
          );
          update privado.pagamento_reconciliacao
             set etapa = v_nova_etapa,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'nao_pago';
        end if;
      end if;
    end if;

  elsif p_status_provedor in ('CONFIRMED', 'DESCONHECIDO') then
    if p_aviso_id is not null then
      if v_agora > v_c.pix_expira_em then
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'status_nao_recebido_apos_prazo',
          jsonb_build_object('cobranca_id', v_c.id, 'status', lower(p_status_provedor))
        );
        update privado.pagamento_aviso_processamento
           set estado = 'falhou',
               cobranca_id = v_c.id,
               ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor) || '_apos_prazo'),
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;
        v_resultado := 'alerta_apos_prazo';
      else
        v_novas_tentativas := coalesce(v_proc.tentativas, 0) + 1;
        if v_novas_tentativas >= 5 then
          update privado.pagamento_aviso_processamento
             set estado = 'falhou',
                 tentativas = 5,
                 cobranca_id = v_c.id,
                 ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'status_nao_recebido_esgotado',
            jsonb_build_object('cobranca_id', v_c.id, 'status', lower(p_status_provedor))
          );
          v_resultado := 'falhou_nao_recebido';
        else
          v_espera := case v_novas_tentativas
            when 1 then interval '15 seconds'
            when 2 then interval '45 seconds'
            when 3 then interval '120 seconds'
            else interval '300 seconds'
          end;
          update privado.pagamento_aviso_processamento
             set estado = 'pendente',
                 tentativas = v_novas_tentativas,
                 proxima_tentativa_em = v_agora + v_espera,
                 cobranca_id = v_c.id,
                 ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
          v_resultado := 'aguardando_received';
        end if;
      end if;
    else
      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, falhas_seguidas, ultima_consulta_em, proxima_consulta_em, reservada_ate, atualizado_em)
      values (v_c.id, 0, 0, v_agora, v_c.reserva_ate, null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;

      if not privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        v_resultado := 'marca_consulta_vencida';
      elsif p_etapa_esperada is not null and v_rec.etapa is distinct from p_etapa_esperada then
        v_resultado := 'etapa_ja_avancada';
      elsif v_rec.encerrada_em is not null then
        v_resultado := 'reconciliacao_ja_encerrada';
      elsif v_c.cobranca_estado = 'aguardando_pix' and v_agora < v_c.reserva_limite_em then
        if v_agora > v_c.pix_expira_em then
          if not v_rec.alerta_nao_recebido_teto_emitido then
            perform privado.registrar_falha_execucao(
              'aplicar_avisos',
              'status_nao_recebido_apos_prazo',
              jsonb_build_object('cobranca_id', v_c.id, 'status', lower(p_status_provedor), 'etapa', v_rec.etapa)
            );
          end if;
          update privado.pagamento_reconciliacao
             set falhas_seguidas = 0,
                 alerta_nao_recebido_teto_emitido = true,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                   v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_rec.etapa, 0, false
                 ),
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'alerta_apos_prazo';
        else
          update privado.pagamento_reconciliacao
             set falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                   v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_rec.etapa, 0, false
                 ),
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'aguardando_received';
        end if;
      elsif v_agora <= v_c.pix_expira_em then
        update privado.pagamento_reconciliacao
           set falhas_seguidas = 0,
               ultima_consulta_em = v_agora,
               proxima_consulta_em = privado.calcular_proxima_consulta_reconciliacao(
                 v_c.cobranca_estado, v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_rec.etapa, 0, false
               ),
               reservada_ate = null,
               consulta_iniciada_em = null,
               consulta_marca = null,
               atualizado_em = v_agora
         where cobranca_id = v_c.id;
        v_resultado := 'aguardando_received';
      else
        if v_c.cobranca_estado = 'aguardando_pix' and v_agora >= v_c.reserva_limite_em then
          perform privado.soltar_reserva_vencida(v_c.id, 'teto_status_nao_recebido');
        end if;
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'status_nao_recebido_apos_prazo',
          jsonb_build_object('cobranca_id', v_c.id, 'status', lower(p_status_provedor), 'etapa', v_rec.etapa)
        );
        v_nova_etapa := v_rec.etapa + 1;
        if v_nova_etapa >= 5 then
          update privado.pagamento_reconciliacao
             set etapa = 5,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reconciliacao_encerrada_alerta';
        else
          v_proxima_rec := privado.calcular_proxima_consulta_reconciliacao(
            'expirada', v_c.reserva_ate, v_c.reserva_limite_em, v_agora, v_nova_etapa, 0, false
          );
          update privado.pagamento_reconciliacao
             set etapa = v_nova_etapa,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'alerta_apos_prazo';
        end if;
      end if;
    end if;

  elsif p_status_provedor in ('ESTORNO_OU_DISPUTA', 'REMOVIDA', 'DIVERGENTE', 'DUPLICADA') then
    -- Devolução que nós pedimos: o aviso não conclui nada, só adianta a consulta do pedido.
    -- Devolução sem pedido nosso, valor diferente do nosso pedido concluído ou disputa (chargeback)
    -- grava marca própria em `pagamento_contestacao_provedor` e alerta a operação.
    if p_status_provedor = 'ESTORNO_OU_DISPUTA'
       and coalesce(v_motivo, '') in ('refunded', 'refund_requested', 'refund_in_progress') then
      select
        count(*) filter (where e.estado in ('enviando', 'incerto', 'aguardando', 'concluido')),
        count(*) filter (where e.estado in ('enviando', 'incerto', 'aguardando')),
        coalesce(sum(e.valor_centavos) filter (where e.estado in ('enviando', 'incerto', 'aguardando', 'concluido')), 0),
        coalesce(sum(e.valor_centavos) filter (where e.estado = 'concluido'), 0)
        into v_pedidos_estorno_qtd,
             v_pedidos_estorno_em_curso,
             v_pedidos_estorno_total,
             v_pedidos_estorno_concluido
        from privado.pagamento_pedido_estorno e
       where e.cobranca_id = v_c.id;

      if v_pedidos_estorno_qtd > 0 then
        if v_pedidos_estorno_em_curso = 0 then
          -- Só existe(m) pedido(s) concluído(s): qualquer valor diferente informado pelo provedor
          -- nasce como contestação (`estorno_externo`).
          if p_valor_estornado_centavos is not null then
            v_estorno_nosso := (p_valor_estornado_centavos = v_pedidos_estorno_concluido)
              and (
                v_motivo <> 'refunded'
                or (
                  v_c.recebimento_valor_centavos is not null
                  and v_pedidos_estorno_concluido >= least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos)
                )
              );
          else
            v_estorno_nosso := (
              v_motivo <> 'refunded'
              or (
                v_c.recebimento_valor_centavos is not null
                and v_pedidos_estorno_concluido >= least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos)
              )
            );
          end if;
        else
          -- Existe pedido nosso em curso (`enviando`, `incerto`, `aguardando`).
          if p_valor_estornado_centavos is not null then
            if v_motivo = 'refunded' then
              v_estorno_nosso := (p_valor_estornado_centavos = v_pedidos_estorno_total)
                and v_c.recebimento_valor_centavos is not null
                and v_pedidos_estorno_total >= least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos);
            else
              v_estorno_nosso := p_valor_estornado_centavos in (v_pedidos_estorno_concluido, v_pedidos_estorno_total);
            end if;
          else
            v_estorno_nosso := (
              v_motivo <> 'refunded'
              or (
                v_c.recebimento_valor_centavos is not null
                and v_pedidos_estorno_total >= least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos)
              )
            );
          end if;
        end if;
      end if;
    end if;

    if v_estorno_nosso then
      update privado.pagamento_pedido_estorno
         set proxima_em = least(proxima_em, v_agora), atualizado_em = v_agora
       where cobranca_id = v_c.id and estado in ('incerto', 'aguardando');
    else
      if p_status_provedor = 'ESTORNO_OU_DISPUTA' then
        v_tipo_contestacao := case
          when coalesce(v_motivo, '') in ('refunded', 'refund_requested', 'refund_in_progress')
            then 'estorno_externo'
          else 'disputa'
        end;
        v_motivo_contestacao := case
          when v_motivo in (
            'refunded', 'refund_requested', 'refund_in_progress',
            'chargeback_requested', 'chargeback_dispute', 'awaiting_chargeback_reversal',
            'dunning_requested', 'dunning_received'
          ) then v_motivo
          else 'outro_estorno_ou_disputa'
        end;

        insert into privado.pagamento_contestacao_provedor (
          cobranca_id, tipo, detectada_em, motivo_provedor
        ) values (
          v_c.id, v_tipo_contestacao, v_agora, v_motivo_contestacao
        )
        on conflict (cobranca_id) do nothing
        returning cobranca_id into v_contestacao_inserida;

        if v_contestacao_inserida is not null then
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'contestacao_provedor_sem_pedido',
            jsonb_build_object(
              'cobranca_id', v_c.id,
              'tipo', v_tipo_contestacao,
              'motivo', v_motivo_contestacao,
              'valor_estornado_centavos', p_valor_estornado_centavos
            )
          );
        elsif exists (
          select 1
            from privado.pagamento_contestacao_provedor k
           where k.cobranca_id = v_c.id
             and k.encerrada_em is not null
        ) and not exists (
          select 1
            from privado.falha_execucao f
           where f.origem = 'aplicar_avisos'
             and f.codigo = 'contestacao_provedor_apos_encerramento'
             and f.detalhes ->> 'cobranca_id' = v_c.id::text
        ) then
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'contestacao_provedor_apos_encerramento',
            jsonb_build_object(
              'cobranca_id', v_c.id,
              'tipo', v_tipo_contestacao,
              'motivo', v_motivo_contestacao,
              'valor_estornado_centavos', p_valor_estornado_centavos
            )
          );
        end if;
      end if;

      if p_status_provedor = 'DIVERGENTE' then
        update privado.pagamento_cobranca set recebimento_divergente = true where id = v_c.id;
      end if;
      if v_c.cobranca_estado in ('aguardando_pix', 'expirada', 'falha_fechada_conciliacao') then
        update privado.pagamento_cobranca
           set cobranca_estado = 'revisao_manual',
               conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
               provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
               numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
         where id = v_c.id;
      end if;

      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'cobranca_revisao_manual',
        jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(v_motivo, lower(p_status_provedor)))
      );
    end if;

    if p_aviso_id is not null then
      update privado.pagamento_aviso_processamento
         set estado = 'aplicado',
             cobranca_id = v_c.id,
             ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
             aplicado_em = v_agora,
             atualizado_em = v_agora
       where aviso_id = p_aviso_id;
    end if;
    v_resultado := case when v_estorno_nosso then 'estorno_nosso' else 'revisao_manual' end;

  else
    -- p_status_provedor = 'RECEIVED'
    v_carteira_esperada := coalesce(v_ped.carteira_destino_id, v_c.conta_recebedora_id);
    v_ref_esperada := coalesce(v_ped.referencia_externa, v_c.id::text);

    v_identidade_ok :=
      p_referencia_externa = v_ref_esperada
      and (v_c.conta_emissora_id is null or p_conta_emissora_id = v_c.conta_emissora_id)
      and (v_c.provedor_cobranca_id is null or p_recurso_id = v_c.provedor_cobranca_id);

    if p_valor_centavos is distinct from v_q.valor_total_centavos
       or (v_c.conta_emissora_id is not null and p_conta_emissora_id is distinct from v_c.conta_emissora_id)
       or (p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '')
       or (p_recurso_id is null or btrim(p_recurso_id) = '')
       or (v_c.provedor_cobranca_id is not null and p_recurso_id is distinct from v_c.provedor_cobranca_id)
       or (p_referencia_externa is distinct from v_ref_esperada)
       or (p_split_carteira_id is distinct from v_carteira_esperada)
       or (p_split_valor_centavos is distinct from v_q.repasse_centavos) then
      v_divergente := true;
    end if;

    if v_divergente then
      -- Marca antes das escritas abaixo: divergência de valor ou de divisão nunca vira devolução.
      update privado.pagamento_cobranca set recebimento_divergente = true where id = v_c.id;
      if v_c.cobranca_estado in ('aguardando_pix', 'expirada', 'falha_fechada_conciliacao') then
        update privado.pagamento_cobranca
           set cobranca_estado = 'revisao_manual',
               conta_emissora_id = case
                 when p_referencia_externa = v_ref_esperada
                   then coalesce(conta_emissora_id, nullif(btrim(p_conta_emissora_id), ''))
                 else conta_emissora_id
               end,
               provedor_cobranca_id = case
                 when p_referencia_externa = v_ref_esperada
                   and coalesce(conta_emissora_id, nullif(btrim(p_conta_emissora_id), '')) is not null
                   then coalesce(provedor_cobranca_id, nullif(btrim(p_recurso_id), ''))
                 else provedor_cobranca_id
               end,
               numero_fatura_provedor = case
                 when p_referencia_externa = v_ref_esperada
                   then coalesce(numero_fatura_provedor, nullif(btrim(p_numero_fatura_provedor), ''))
                 else numero_fatura_provedor
               end,
               recebimento_gravado = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then true
                 else recebimento_gravado
               end,
               recebimento_valor_centavos = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then p_valor_centavos
                 else recebimento_valor_centavos
               end,
               recebimento_provedor_precisao = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then v_rec_precisao
                 else recebimento_provedor_precisao
               end,
               recebimento_provedor_em = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then v_rec_em
                 else recebimento_provedor_em
               end,
               recebimento_provedor_data = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then v_rec_data
                 else recebimento_provedor_data
               end,
               recebimento_conhecido_em = case
                 when not recebimento_gravado and v_identidade_ok and p_valor_centavos is not null and p_valor_centavos > 0
                   then v_agora
                 else recebimento_conhecido_em
               end
         where id = v_c.id;
      elsif v_c.cobranca_estado = 'revisao_manual'
            and not v_c.recebimento_gravado
            and v_identidade_ok
            and p_valor_centavos is not null
            and p_valor_centavos > 0 then
        update privado.pagamento_cobranca
           set recebimento_gravado = true,
               recebimento_valor_centavos = p_valor_centavos,
               recebimento_provedor_precisao = v_rec_precisao,
               recebimento_provedor_em = v_rec_em,
               recebimento_provedor_data = v_rec_data,
               recebimento_conhecido_em = v_agora
         where id = v_c.id;
      end if;
      select * into v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;
      if not found then
        if p_aviso_id is null and p_consulta_marca is null then
          insert into privado.pagamento_reconciliacao (cobranca_id, etapa, ultima_consulta_em, proxima_consulta_em, encerrada_em, atualizado_em)
          values (v_c.id, 5, v_agora, null, v_agora, v_agora);
        end if;
      elsif privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        update privado.pagamento_reconciliacao
           set ultima_consulta_em = v_agora,
               proxima_consulta_em = null,
               reservada_ate = null,
               consulta_iniciada_em = null,
               consulta_marca = null,
               encerrada_em = v_agora,
               atualizado_em = v_agora
         where cobranca_id = v_c.id;
      end if;
      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'cobranca_recebida_divergente',
        jsonb_build_object('cobranca_id', v_c.id)
      );
      if p_aviso_id is not null then
        update privado.pagamento_aviso_processamento
           set estado = 'aplicado',
               cobranca_id = v_c.id,
               ultimo_motivo = 'divergente_cotacao',
               aplicado_em = v_agora,
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;
      end if;
      v_resultado := 'revisao_manual_divergente';

    elsif v_c.cobranca_estado = 'recebida' then
      update privado.pagamento_cobranca
         set conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
             provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
             numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
             recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
             recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
             recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
             recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
             recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
             recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
       where id = v_c.id;

      if p_aviso_id is not null then
        update privado.pagamento_aviso_processamento
           set estado = 'aplicado',
               cobranca_id = v_c.id,
               ultimo_motivo = 'ja_recebida',
               aplicado_em = v_agora,
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;
      end if;
      v_resultado := 'ja_recebida';

    elsif v_c.cobranca_estado = 'revisao_manual' then
      update privado.pagamento_cobranca
         set conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
             provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
             numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
             recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
             recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
             recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
             recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
             recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
             recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
       where id = v_c.id;
      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'pagamento_recebido_em_revisao_manual',
        jsonb_build_object('cobranca_id', v_c.id)
      );
      if p_aviso_id is not null then
        update privado.pagamento_aviso_processamento
           set estado = 'aplicado',
               cobranca_id = v_c.id,
               ultimo_motivo = 'pago_em_revisao_manual',
               aplicado_em = v_agora,
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;
      end if;
      v_resultado := 'recebido_em_revisao_manual';

    elsif v_c.cobranca_estado = 'expirada' then
      update privado.pagamento_cobranca
         set cobranca_estado = 'revisao_manual',
             conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
             provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
             numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
             recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
             recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
             recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
             recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
             recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
             recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
       where id = v_c.id;
      select * into v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;
      if not found then
        if p_aviso_id is null and p_consulta_marca is null then
          insert into privado.pagamento_reconciliacao (cobranca_id, etapa, ultima_consulta_em, proxima_consulta_em, encerrada_em, atualizado_em)
          values (v_c.id, 5, v_agora, null, v_agora, v_agora);
        end if;
      elsif privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        update privado.pagamento_reconciliacao
           set ultima_consulta_em = v_agora,
               proxima_consulta_em = null,
               reservada_ate = null,
               consulta_iniciada_em = null,
               consulta_marca = null,
               encerrada_em = v_agora,
               atualizado_em = v_agora
         where cobranca_id = v_c.id;
      end if;
      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'pagamento_recebido_tardio',
        jsonb_build_object('cobranca_id', v_c.id)
      );
      if p_aviso_id is not null then
        update privado.pagamento_aviso_processamento
           set estado = 'aplicado',
               cobranca_id = v_c.id,
               ultimo_motivo = 'pago_apos_expirada',
               aplicado_em = v_agora,
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;
      end if;
      v_resultado := 'revisao_tardia';

    else
      -- Ainda em `aguardando_pix` (ou `falha_fechada_conciliacao`):
      -- Ajuste 5: a reserva ainda valer sob a trava já prova que soubemos a tempo (inclui tolerância).
      v_reserva_valia := privado.reserva_pagamento_ativa(
        v_c.id, v_c.cobranca_estado, v_c.provedor_cobranca_id,
        v_c.reserva_ate, v_c.reserva_limite_em, v_agora
      );

      if not v_reserva_valia then
        update privado.pagamento_cobranca
           set cobranca_estado = 'revisao_manual',
               conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
               provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
               numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
               recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
               recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
               recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
               recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
               recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
               recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
         where id = v_c.id;
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'pagamento_recebido_apos_prazo',
          jsonb_build_object('cobranca_id', v_c.id)
        );
        if p_aviso_id is not null then
          update privado.pagamento_aviso_processamento
             set estado = 'aplicado',
                 cobranca_id = v_c.id,
                 ultimo_motivo = 'pago_apos_prazo',
                 aplicado_em = v_agora,
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
        end if;
        select * into v_rec
          from privado.pagamento_reconciliacao
         where cobranca_id = v_c.id
           for update;
        if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
          update privado.pagamento_reconciliacao
             set ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
        end if;
        v_resultado := 'revisao_apos_prazo';

      -- Ajuste 7: urgência e chamada direta -> recebimento gravado e análise com alerta, sem tocar em posição nem turno.
      elsif v_vaga.modo <> 'selecao' then
        update privado.pagamento_cobranca
           set cobranca_estado = 'revisao_manual',
               conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
               provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
               numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
               recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
               recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
               recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
               recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
               recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
               recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
         where id = v_c.id;
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'pagamento_recebido_modo_nao_suportado',
          jsonb_build_object('cobranca_id', v_c.id, 'modo', v_vaga.modo::text)
        );
        if p_aviso_id is not null then
          update privado.pagamento_aviso_processamento
             set estado = 'aplicado',
                 cobranca_id = v_c.id,
                 ultimo_motivo = 'modo_nao_suportado',
                 aplicado_em = v_agora,
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
        end if;
        select * into v_rec
          from privado.pagamento_reconciliacao
         where cobranca_id = v_c.id
           for update;
        if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
          update privado.pagamento_reconciliacao
             set ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
        end if;
        v_resultado := 'revisao_modo_nao_suportado';

      else
        -- Modo seleção com reserva ativa: confirmar turno na MESMA transação.
        -- Confere conta da Casa ativa/real e candidatura pendente; erros passageiros do banco sobem.
        select exists (
          select 1
            from public.usuario u
            join public.membro_estabelecimento m on m.usuario_id = u.id
           where u.id = v_contratante_id
             and m.estabelecimento_id = v_vaga.estabelecimento_id
             and u.estado = 'ativa'
             and u.demonstracao is false
        ) into v_contratante_ok;

        v_turno_id := null;
        v_erro_confirmacao := null;

        if not v_contratante_ok then
          v_erro_confirmacao := 'contratante_inelegivel';
        elsif v_cand_id is null then
          v_erro_confirmacao := 'candidatura_pendente_ausente';
        else
          begin
            perform set_config('frila.confirmando_cobranca_id', v_c.id::text, true);
            select t.turno_id
              into strict v_turno_id
              from privado.confirmar_turno_selecao(
                v_vaga.id,
                v_cand_id,
                v_c.posicao_id,
                v_q.diaria_centavos::integer,
                true
              ) t;
            perform set_config('frila.confirmando_cobranca_id', '', true);
          exception
            when others then
              v_sqlstate := sqlstate;
              v_sqlerrm := sqlerrm;
              perform set_config('frila.confirmando_cobranca_id', '', true);
              -- Ajuste 4: erro passageiro do banco NUNCA é engolido (sobe e desfaz a transação inteira).
              if v_sqlstate in ('40P01', '40001', '55P03', '57014')
                 or left(v_sqlstate, 2) = '53' then
                raise;
              end if;
              v_turno_id := null;
              v_erro_confirmacao := null;
              if v_sqlstate = 'PGRST' and left(btrim(coalesce(v_sqlerrm, '')), 1) = '{' then
                begin
                  v_erro_json := v_sqlerrm::jsonb;
                  v_erro_confirmacao := coalesce(
                    nullif(btrim(v_erro_json->>'details'), ''),
                    nullif(btrim(v_erro_json->>'code'), '')
                  );
                exception when others then
                  v_erro_confirmacao := null;
                end;
              end if;
              v_erro_confirmacao := coalesce(
                nullif(left(regexp_replace(lower(coalesce(v_erro_confirmacao, '')), '[^a-z0-9_.:-]', '_', 'g'), 60), ''),
                nullif(left(regexp_replace(lower(v_sqlstate), '[^a-z0-9_.:-]', '_', 'g'), 60), ''),
                'erro_confirmacao'
              );
          end;
        end if;

        if v_turno_id is not null then
          -- Estado final escrito UMA única vez: `recebida` + `turno_id` + `recebimento_*`.
          update privado.pagamento_cobranca
             set cobranca_estado = 'recebida',
                 turno_id = v_turno_id,
                 conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
                 provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
                 numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
                 recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
                 recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
                 recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
                 recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
                 recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
                 recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
           where id = v_c.id;

          if v_ped.id is not null and v_ped.estado in ('pendente', 'enviando', 'incerto') then
            update privado.pagamento_pedido_cobranca
               set estado = 'confirmado',
                   proxima_consulta_em = null,
                   ultimo_motivo = 'confirmado_por_recebimento',
                   atualizado_em = v_agora
             where id = v_ped.id;
          end if;

          if p_aviso_id is not null then
            update privado.pagamento_aviso_processamento
               set estado = 'aplicado',
                   cobranca_id = v_c.id,
                   ultimo_motivo = 'recebida',
                   aplicado_em = v_agora,
                   atualizado_em = v_agora
             where aviso_id = p_aviso_id;
          end if;

          select * into v_rec
            from privado.pagamento_reconciliacao
           where cobranca_id = v_c.id
             for update;
          if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
            update privado.pagamento_reconciliacao
               set ultima_consulta_em = v_agora,
                   proxima_consulta_em = null,
                   reservada_ate = null,
                   consulta_iniciada_em = null,
                   consulta_marca = null,
                   encerrada_em = v_agora,
                   atualizado_em = v_agora
             where cobranca_id = v_c.id;
          end if;

          v_resultado := 'recebida';
        else
          -- Falha de regra de negócio/inesperada na confirmação: desfez só a confirmação,
          -- grava recebimento e vai diretamente para revisao_manual com alerta.
          update privado.pagamento_cobranca
             set cobranca_estado = 'revisao_manual',
                 conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
                 provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
                 numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
                 recebimento_gravado = case when not recebimento_gravado then true else recebimento_gravado end,
                 recebimento_valor_centavos = case when not recebimento_gravado then p_valor_centavos else recebimento_valor_centavos end,
                 recebimento_provedor_precisao = case when not recebimento_gravado then v_rec_precisao else recebimento_provedor_precisao end,
                 recebimento_provedor_em = case when not recebimento_gravado then v_rec_em else recebimento_provedor_em end,
                 recebimento_provedor_data = case when not recebimento_gravado then v_rec_data else recebimento_provedor_data end,
                 recebimento_conhecido_em = case when not recebimento_gravado then v_agora else recebimento_conhecido_em end
           where id = v_c.id;

          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'falha_confirmar_turno_pagamento',
            jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(v_erro_confirmacao, 'erro_confirmacao'))
          );

          if p_aviso_id is not null then
            update privado.pagamento_aviso_processamento
               set estado = 'aplicado',
                   cobranca_id = v_c.id,
                   ultimo_motivo = 'falha_confirmar_turno',
                   aplicado_em = v_agora,
                   atualizado_em = v_agora
             where aviso_id = p_aviso_id;
          end if;

          select * into v_rec
            from privado.pagamento_reconciliacao
           where cobranca_id = v_c.id
             for update;
          if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
            update privado.pagamento_reconciliacao
               set ultima_consulta_em = v_agora,
                   proxima_consulta_em = null,
                   reservada_ate = null,
                   consulta_iniciada_em = null,
                   consulta_marca = null,
                   encerrada_em = v_agora,
                   atualizado_em = v_agora
             where cobranca_id = v_c.id;
          end if;

          v_resultado := 'revisao_falha_confirmacao';
        end if;
      end if;
    end if;

    -- Ponto único para RECEIVED em qualquer estado (`recebida`, `revisao_manual`, `expirada`,
    -- `aguardando_pix`, `falha_fechada_conciliacao` ou divergente): se o provedor informou valor
    -- estornado > 0 não explicado pelos nossos pedidos, grava contestação aberta.
    if p_valor_estornado_centavos is not null and p_valor_estornado_centavos > 0 then
      select
        count(*) filter (where e.estado in ('enviando', 'incerto', 'aguardando', 'concluido')),
        count(*) filter (where e.estado in ('enviando', 'incerto', 'aguardando')),
        coalesce(sum(e.valor_centavos) filter (where e.estado in ('enviando', 'incerto', 'aguardando', 'concluido')), 0),
        coalesce(sum(e.valor_centavos) filter (where e.estado = 'concluido'), 0)
        into v_pedidos_estorno_qtd,
             v_pedidos_estorno_em_curso,
             v_pedidos_estorno_total,
             v_pedidos_estorno_concluido
        from privado.pagamento_pedido_estorno e
       where e.cobranca_id = v_c.id;

      v_estorno_nosso := v_pedidos_estorno_qtd > 0 and (
        (v_pedidos_estorno_em_curso = 0 and p_valor_estornado_centavos = v_pedidos_estorno_concluido)
        or (v_pedidos_estorno_em_curso > 0 and p_valor_estornado_centavos in (v_pedidos_estorno_concluido, v_pedidos_estorno_total))
      );

      if not v_estorno_nosso then
        insert into privado.pagamento_contestacao_provedor (
          cobranca_id, tipo, detectada_em, motivo_provedor
        ) values (
          v_c.id, 'estorno_externo', v_agora, 'estorno_parcial_em_recebida'
        )
        on conflict (cobranca_id) do nothing
        returning cobranca_id into v_contestacao_inserida;

        if v_contestacao_inserida is not null then
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'contestacao_provedor_sem_pedido',
            jsonb_build_object(
              'cobranca_id', v_c.id,
              'tipo', 'estorno_externo',
              'motivo', 'estorno_parcial_em_recebida',
              'valor_estornado_centavos', p_valor_estornado_centavos
            )
          );
        elsif exists (
          select 1
            from privado.pagamento_contestacao_provedor k
           where k.cobranca_id = v_c.id
             and k.encerrada_em is not null
        ) and not exists (
          select 1
            from privado.falha_execucao f
           where f.origem = 'aplicar_avisos'
             and f.codigo = 'contestacao_provedor_apos_encerramento'
             and f.detalhes ->> 'cobranca_id' = v_c.id::text
        ) then
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'contestacao_provedor_apos_encerramento',
            jsonb_build_object(
              'cobranca_id', v_c.id,
              'tipo', 'estorno_externo',
              'motivo', 'estorno_parcial_em_recebida',
              'valor_estornado_centavos', p_valor_estornado_centavos
            )
          );
        end if;
      end if;
    end if;
  end if;

  update privado.pagamento_reconciliacao_estado
     set falhas_provedor = 0,
         alerta_episodio_emitido = false,
         atualizado_em = v_agora
   where id and (falhas_provedor > 0 or alerta_episodio_emitido);

  return v_resultado;
end $$;

-- ── 7. Permissões ────────────────────────────────────────────────────────────
revoke all on function
  privado.validar_mudanca_contestacao_provedor(),
  privado.encerrar_contestacao_provedor(uuid, text, text, text),
  privado.cobranca_em_contestacao_aberta(uuid),
  privado.cobranca_contestacao_bloqueia_repasse(uuid),
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean, uuid, bigint
  )
  from public, anon, authenticated;

grant execute on function
  privado.encerrar_contestacao_provedor(uuid, text, text, text),
  privado.cobranca_em_contestacao_aberta(uuid),
  privado.cobranca_contestacao_bloqueia_repasse(uuid),
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean, uuid, bigint
  )
  to service_role;
