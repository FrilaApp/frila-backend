-- PR-11b: conferência diária do extrato da emissora (somente leitura, só INSERT nas linhas,
-- nunca muda cobrança nem move dinheiro, desligada por padrão). Nenhuma função anterior é recriada.
--
-- Ajustes do CTO aplicados:
-- 1. Nada de texto/descrição do extrato no banco (só conta, id, tipo, valor, data, cobranca, fatura).
--    Prazo para apagar linhas antigas é configurável (`extrato_retencao_dias`; nulo = não apaga).
-- 2. Desfazimento de bloqueio no vencimento é normal; só alerta antes do vencimento ou sem cobrança.
-- 3. Conferência da carteira da emissora antes de ler (feita na Edge Function, igual ao PR-08b/11a).
-- 4. Devolvido vem do estorno concluído (PR-08b); devolução no extrato sem intenção nossa vira diferença.
-- 5. Espera antes de acusar (revê D-1 e D-2); 1 alerta por diferença; fechamento único pela operação.

-- ── 1. Parâmetros configuráveis (nulos por padrão) ───────────────────────────
alter table privado.pagamento_configuracao
  add column extrato_retencao_dias integer,
  add column extrato_tarifa_esperada_centavos bigint,
  add constraint pagamento_extrato_retencao_valida check (extrato_retencao_dias >= 7),
  add constraint pagamento_extrato_tarifa_valida check (extrato_tarifa_esperada_centavos >= 0);

-- ── 2. Linhas do extrato (só INSERT, sem descrição) ──────────────────────────
create table privado.pagamento_extrato_linha (
  conta_emissora_id text not null,
  lancamento_id text not null,
  tipo text not null,
  valor_centavos bigint not null,
  data_lancamento date,
  provedor_cobranca_id text,
  numero_fatura_provedor text,
  registrado_em timestamptz not null default privado.agora(),
  primary key (conta_emissora_id, lancamento_id),
  constraint pagamento_extrato_linha_conta_nao_vazia
    check (btrim(conta_emissora_id) <> ''),
  constraint pagamento_extrato_linha_id_valido
    check (lancamento_id ~ '^[A-Za-z0-9_.:-]{1,120}$'),
  constraint pagamento_extrato_linha_tipo_valido
    check (tipo ~ '^[A-Z0-9_]{1,80}$'),
  constraint pagamento_extrato_linha_data_finita
    check (data_lancamento is null or isfinite(data_lancamento)),
  constraint pagamento_extrato_linha_cobranca_valida
    check (provedor_cobranca_id is null or provedor_cobranca_id ~ '^[A-Za-z0-9_-]{1,120}$'),
  constraint pagamento_extrato_linha_fatura_valida
    check (numero_fatura_provedor is null or numero_fatura_provedor ~ '^[A-Za-z0-9_-]{1,60}$'),
  constraint pagamento_extrato_linha_registrado_finito
    check (isfinite(registrado_em))
);

create index pagamento_extrato_linha_cobranca_idx
  on privado.pagamento_extrato_linha (conta_emissora_id, provedor_cobranca_id)
  where provedor_cobranca_id is not null;

create index pagamento_extrato_linha_fatura_idx
  on privado.pagamento_extrato_linha (conta_emissora_id, numero_fatura_provedor)
  where numero_fatura_provedor is not null;

alter table privado.pagamento_extrato_linha enable row level security;
revoke all on table privado.pagamento_extrato_linha from public, anon, authenticated;

create function privado.proteger_pagamento_extrato_linha()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' then
    raise exception 'linha de extrato é somente inserção' using errcode = '23514';
  end if;
  if current_setting('frila.limpando_extrato_pagamento', true) is distinct from 'sim' then
    raise exception 'remoção de linha de extrato exige rotina de retenção' using errcode = '23514';
  end if;
  return old;
end $$;

create trigger pagamento_extrato_linha_imutavel
  before update or delete on privado.pagamento_extrato_linha
  for each row
  execute function privado.proteger_pagamento_extrato_linha();

-- ── 3. Estado da conferência por conta e dia ─────────────────────────────────
create table privado.pagamento_conferencia_dia (
  conta_emissora_id text not null,
  dia date not null,
  estado text not null,
  linhas_lidas integer not null default 0,
  tentativas integer not null default 0,
  conferida_em timestamptz,
  proxima_tentativa_em timestamptz,
  motivo text,
  atualizado_em timestamptz not null default privado.agora(),
  primary key (conta_emissora_id, dia),
  constraint pagamento_conferencia_dia_finito
    check (isfinite(dia)),
  constraint pagamento_conferencia_dia_estado_valido
    check (estado in ('pendente', 'concluida', 'falhou')),
  constraint pagamento_conferencia_dia_contadores_validos
    check (linhas_lidas >= 0 and tentativas >= 0),
  constraint pagamento_conferencia_dia_motivo_valido
    check (motivo is null or motivo in (
      'extrato_falhou',
      'extrato_incompleto',
      'carteira_nao_conferida',
      'chave_de_outra_conta',
      'credencial_recusada'
    ))
);

alter table privado.pagamento_conferencia_dia enable row level security;
revoke all on table privado.pagamento_conferencia_dia from public, anon, authenticated;

create function privado.impedir_delete_conferencia_dia()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'registro de conferência diária permanente' using errcode = '23514';
end $$;

create trigger pagamento_conferencia_dia_sem_delete
  before delete on privado.pagamento_conferencia_dia
  for each row
  execute function privado.impedir_delete_conferencia_dia();

-- ── 4. Diferenças encontradas (única por tipo + cobrança/lançamento) ─────────
create table privado.pagamento_conferencia_diferenca (
  id uuid primary key default gen_random_uuid(),
  conta_emissora_id text not null,
  dia date not null,
  tipo text not null,
  cobranca_id uuid references privado.pagamento_cobranca(id),
  lancamento_id text,
  valor_esperado_centavos bigint,
  valor_encontrado_centavos bigint,
  criada_em timestamptz not null default privado.agora(),
  encerrada_em timestamptz,
  encerrada_por text,
  motivo_fechamento text,
  constraint pagamento_conferencia_dif_dia_finito
    check (isfinite(dia)),
  constraint pagamento_conferencia_dif_tipo_valido
    check (tipo in (
      'recebido_sem_registro',
      'registro_sem_lancamento',
      'valor_recebido_divergente',
      'split_divergente',
      'devolucao_sem_intencao',
      'cobranca_desconhecida',
      'tarifa_divergente'
    )),
  constraint pagamento_conferencia_dif_ref_obrigatoria
    check (cobranca_id is not null or lancamento_id is not null),
  constraint pagamento_conferencia_dif_fechamento_coerente check (
    (encerrada_em is null and encerrada_por is null and motivo_fechamento is null)
    or (
      encerrada_em is not null
      and isfinite(encerrada_em)
      and encerrada_em >= criada_em
      and encerrada_por is not null
      and encerrada_por ~ '^[a-z0-9][a-z0-9_.:-]{1,63}$'
      and motivo_fechamento in (
        'ajustado_operacao',
        'compensacao_dia_seguinte',
        'tarifa_acordada',
        'estorno_autorizado_operacao',
        'falso_positivo_extrato'
      )
    )
  )
);

create unique index pagamento_conferencia_dif_unica
  on privado.pagamento_conferencia_diferenca (
    conta_emissora_id,
    tipo,
    coalesce(cobranca_id::text, ''),
    coalesce(lancamento_id, '')
  );

alter table privado.pagamento_conferencia_diferenca enable row level security;
revoke all on table privado.pagamento_conferencia_diferenca from public, anon, authenticated;

create function privado.validar_mudanca_diferenca_conferencia()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'DELETE' then
    raise exception 'diferença de conferência permanente' using errcode = '23514';
  end if;

  if new.id is distinct from old.id
     or new.conta_emissora_id is distinct from old.conta_emissora_id
     or new.dia is distinct from old.dia
     or new.tipo is distinct from old.tipo
     or new.cobranca_id is distinct from old.cobranca_id
     or new.lancamento_id is distinct from old.lancamento_id
     or new.valor_esperado_centavos is distinct from old.valor_esperado_centavos
     or new.valor_encontrado_centavos is distinct from old.valor_encontrado_centavos
     or new.criada_em is distinct from old.criada_em then
    raise exception 'marca de diferença de conferência é imutável' using errcode = '23514';
  end if;

  if old.encerrada_em is not null then
    raise exception 'fechamento de diferença é definitivo' using errcode = '23514';
  end if;

  if new.encerrada_em is null then
    raise exception 'atualização inválida em diferença de conferência' using errcode = '23514';
  end if;

  if current_setting('frila.encerrando_diferenca_conferencia', true) is distinct from 'sim' then
    raise exception 'fechamento de diferença exige função explícita da operação' using errcode = '23514';
  end if;

  return new;
end $$;

create trigger pagamento_conferencia_dif_imutavel
  before update or delete on privado.pagamento_conferencia_diferenca
  for each row
  execute function privado.validar_mudanca_diferenca_conferencia();

-- ── 5. Auxiliar interno: grava diferença única + 1 alerta ──────────────────────
create function privado.registrar_diferenca_conferencia(
  p_conta_emissora_id text,
  p_dia date,
  p_tipo text,
  p_cobranca_id uuid,
  p_lancamento_id text,
  p_valor_esperado bigint,
  p_valor_encontrado bigint
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  insert into privado.pagamento_conferencia_diferenca (
    conta_emissora_id, dia, tipo, cobranca_id, lancamento_id,
    valor_esperado_centavos, valor_encontrado_centavos, criada_em
  ) values (
    p_conta_emissora_id, p_dia, p_tipo, p_cobranca_id, p_lancamento_id,
    p_valor_esperado, p_valor_encontrado, privado.agora()
  )
  on conflict (
    conta_emissora_id,
    tipo,
    coalesce(cobranca_id::text, ''),
    coalesce(lancamento_id, '')
  ) do nothing
  returning id into v_id;

  if v_id is not null then
    perform privado.registrar_falha_execucao(
      'conferir_extrato',
      'conferencia_extrato_diferenca',
      jsonb_build_object(
        'diferenca_id', v_id,
        'tipo', p_tipo,
        'cobranca_id', p_cobranca_id,
        'lancamento_id', p_lancamento_id
      )
    );
    return true;
  end if;

  return false;
end $$;

-- ── 6. Registrar extrato inteiro do dia e conferir diferenças/alertas ────────
create function privado.registrar_extrato_e_conferir_dia(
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

    elsif v_tipo = 'PAYMENT_SPLIT' then
      if v_prov_cob_id is not null then
        select * into v_c
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and c.provedor_cobranca_id = v_prov_cob_id
         limit 1;
        if found then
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
      end if;

    elsif v_tipo in ('PAYMENT_REFUNDED', 'PAYMENT_REVERSED', 'CHARGEBACK', 'PAYMENT_CHARGEBACK') then
      v_c := null;
      if v_prov_cob_id is not null then
        select * into v_c
          from privado.pagamento_cobranca c
         where c.conta_emissora_id = p_conta_emissora_id
           and c.provedor_cobranca_id = v_prov_cob_id
         limit 1;
      end if;

      if v_c.id is not null and not exists (
        select 1
          from privado.pagamento_intencao_estorno i
         where i.cobranca_id = v_c.id
      ) and not exists (
        select 1
          from privado.pagamento_pedido_estorno p
         where p.cobranca_id = v_c.id
      ) then
        if privado.registrar_diferenca_conferencia(
          p_conta_emissora_id, p_dia, 'devolucao_sem_intencao', v_c.id, v_lanc_id, 0, abs(v_valor)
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

    elsif v_tipo in ('PAYMENT_CUSTODY_UNBLOCK', 'PAYMENT_ESCROW_FINISH', 'ESCROW_RELEASE') then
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
         or v_r.garantia_vence_em is null
         or coalesce(v_data, p_dia) < (v_r.garantia_vence_em at time zone 'America/Sao_Paulo')::date then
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

    elsif v_tipo = 'TRANSFER' then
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

    else
      -- Tipo desconhecido: só alerta (uma vez por lançamento).
      if not exists (
        select 1
          from privado.falha_execucao f
         where f.origem = 'conferir_extrato'
           and f.codigo = 'extrato_tipo_desconhecido'
           and f.detalhes ->> 'lancamento_id' = v_lanc_id
      ) then
        perform privado.registrar_falha_execucao(
          'conferir_extrato',
          'extrato_tipo_desconhecido',
          jsonb_build_object('lancamento_id', v_lanc_id, 'tipo', v_tipo)
        );
        v_alertas_novos := v_alertas_novos + 1;
      end if;
    end if;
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

-- ── 7. Falha na leitura do extrato: dia fica pendente, tenta depois, alerta ──
create function privado.registrar_falha_conferencia_dia(
  p_conta_emissora_id text,
  p_dia date,
  p_motivo text
)
returns privado.pagamento_conferencia_dia
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_row privado.pagamento_conferencia_dia;
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_obrigatoria');
  end if;
  if p_dia is null or not isfinite(p_dia) then
    perform public.erro(422, 'dia_invalido');
  end if;
  if p_motivo is null or p_motivo not in (
    'extrato_falhou', 'extrato_incompleto', 'carteira_nao_conferida',
    'chave_de_outra_conta', 'credencial_recusada'
  ) then
    perform public.erro(422, 'motivo_conferencia_invalido');
  end if;

  insert into privado.pagamento_conferencia_dia (
    conta_emissora_id, dia, estado, linhas_lidas, tentativas,
    proxima_tentativa_em, motivo, atualizado_em
  ) values (
    p_conta_emissora_id, p_dia, 'pendente', 0, 1,
    v_agora + interval '1 hour', p_motivo, v_agora
  )
  on conflict (conta_emissora_id, dia) do update
     set estado = 'pendente',
         tentativas = privado.pagamento_conferencia_dia.tentativas + 1,
         proxima_tentativa_em = v_agora + interval '1 hour',
         motivo = excluded.motivo,
         atualizado_em = v_agora
  returning * into v_row;

  if not exists (
    select 1
      from privado.falha_execucao f
     where f.origem = 'conferir_extrato'
       and f.codigo = 'conferencia_extrato_dia_pendente'
       and f.detalhes ->> 'dia' = p_dia::text
       and f.detalhes ->> 'motivo' = p_motivo
  ) then
    perform privado.registrar_falha_execucao(
      'conferir_extrato',
      'conferencia_extrato_dia_pendente',
      jsonb_build_object('dia', p_dia, 'motivo', p_motivo)
    );
  end if;

  return v_row;
end $$;

-- ── 8. Fechamento explícito de diferença pela operação (uso único) ───────────
create function privado.encerrar_diferenca_conferencia(
  p_diferenca_id uuid,
  p_encerrada_por text,
  p_motivo_fechamento text
)
returns privado.pagamento_conferencia_diferenca
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_row privado.pagamento_conferencia_diferenca;
begin
  if p_diferenca_id is null then
    perform public.erro(422, 'diferenca_invalida');
  end if;
  if p_encerrada_por is null or p_encerrada_por !~ '^[a-z0-9][a-z0-9_.:-]{1,63}$' then
    perform public.erro(422, 'encerrada_por_invalido');
  end if;
  if p_motivo_fechamento is null or p_motivo_fechamento not in (
    'ajustado_operacao',
    'compensacao_dia_seguinte',
    'tarifa_acordada',
    'estorno_autorizado_operacao',
    'falso_positivo_extrato'
  ) then
    perform public.erro(422, 'motivo_fechamento_invalido');
  end if;

  select * into v_row
    from privado.pagamento_conferencia_diferenca
   where id = p_diferenca_id
     for update;

  if not found then
    perform public.erro(404, 'diferenca_nao_encontrada');
  end if;
  if v_row.encerrada_em is not null then
    perform public.erro(409, 'diferenca_ja_encerrada');
  end if;

  perform set_config('frila.encerrando_diferenca_conferencia', 'sim', true);
  update privado.pagamento_conferencia_diferenca
     set encerrada_em = v_agora,
         encerrada_por = p_encerrada_por,
         motivo_fechamento = p_motivo_fechamento
   where id = p_diferenca_id
   returning * into v_row;
  perform set_config('frila.encerrando_diferenca_conferencia', '', true);

  return v_row;
end $$;

-- ── 9. Retenção configurável de linhas do extrato (nulo = não apaga) ─────────
create function privado.limpar_extrato_antigo()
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

-- ── 10. Permissões ───────────────────────────────────────────────────────────
revoke all on function
  privado.proteger_pagamento_extrato_linha(),
  privado.impedir_delete_conferencia_dia(),
  privado.validar_mudanca_diferenca_conferencia(),
  privado.registrar_diferenca_conferencia(text, date, text, uuid, text, bigint, bigint),
  privado.registrar_extrato_e_conferir_dia(text, date, jsonb),
  privado.registrar_falha_conferencia_dia(text, date, text),
  privado.encerrar_diferenca_conferencia(uuid, text, text),
  privado.limpar_extrato_antigo()
  from public, anon, authenticated;

grant execute on function
  privado.registrar_extrato_e_conferir_dia(text, date, jsonb),
  privado.registrar_falha_conferencia_dia(text, date, text),
  privado.encerrar_diferenca_conferencia(uuid, text, text),
  privado.limpar_extrato_antigo()
  to service_role;
