-- PR-11a: situação do repasse pela garantia (somente leitura no provedor, desligado por padrão).
-- A conferência diária de extrato (PR-11b) fica fora deste PR. Nenhuma função anterior é recriada.
--
-- Regras centrais:
-- 1. `bloqueado` e `livre` vêm SOMENTE da consulta da garantia (ACTIVE / DONE), nunca deduzidos pelo tempo.
--    `livre` não significa sacado. 404 vira `desconhecido` + alerta.
-- 2. `devolvido` vem do estorno concluído registrado pelo PR-08b (confirmado pela consulta);
--    `devolucao_pendente` vem de devolução/pedido de estorno em andamento.
-- 3. `nao_verificado` nunca libera nem devolve sozinho: fica `bloqueado` (`turno_nao_verificado`) com a operação.
-- 4. Contestação aberta, encerrada `contra_nos`, ou encerrada com sinal novo posterior (`contestacao_provedor_apos_encerramento`)
--    segura o repasse (nunca `livre`).

-- ── 1. Tabela de situação do repasse por cobrança ────────────────────────────
create table privado.pagamento_repasse (
  cobranca_id uuid primary key references privado.pagamento_cobranca(id),
  situacao text not null default 'bloqueado',
  garantia_id text,
  garantia_vence_em timestamptz,
  encerrada_em timestamptz,
  motivo text,
  consultado_em timestamptz,
  proxima_consulta_em timestamptz,
  reservada_ate timestamptz,
  criado_em timestamptz not null default privado.agora(),
  atualizado_em timestamptz not null default privado.agora(),
  constraint pagamento_repasse_situacao_valida
    check (situacao in ('bloqueado', 'livre', 'devolucao_pendente', 'devolvido', 'desconhecido')),
  constraint pagamento_repasse_garantia_id_valido
    check (garantia_id is null or garantia_id ~ '^[A-Za-z0-9_-]{1,120}$'),
  constraint pagamento_repasse_datas_finitas
    check (
      (garantia_vence_em is null or isfinite(garantia_vence_em))
      and (encerrada_em is null or isfinite(encerrada_em))
      and (consultado_em is null or isfinite(consultado_em))
      and (proxima_consulta_em is null or isfinite(proxima_consulta_em))
      and (reservada_ate is null or isfinite(reservada_ate))
    ),
  constraint pagamento_repasse_motivo_valido
    check (motivo is null or motivo in (
      'garantia_ativa',
      'garantia_expirada',
      'garantia_encerrada',
      'garantia_encerrada_outro_motivo',
      'garantia_ausente_404',
      'garantia_estado_desconhecido',
      'estorno_em_andamento',
      'estorno_em_revisao_manual',
      'estorno_recusado_posicao_cancelada',
      'estorno_parcial_repasse',
      'estorno_concluido',
      'turno_nao_verificado',
      'contestacao_aberta',
      'contestacao_contra_nos',
      'contestacao_sinal_pos_encerramento',
      'consulta_falhou'
    ))
);

create index pagamento_repasse_consulta_idx
  on privado.pagamento_repasse (proxima_consulta_em, cobranca_id)
  where proxima_consulta_em is not null;

alter table privado.pagamento_repasse enable row level security;
revoke all on table privado.pagamento_repasse from public, anon, authenticated;

create function privado.impedir_delete_pagamento_repasse()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'registro de repasse permanente' using errcode = '23514';
end $$;

create trigger pagamento_repasse_sem_delete
  before delete on privado.pagamento_repasse
  for each row
  execute function privado.impedir_delete_pagamento_repasse();

-- ── 2. Bloqueador efetivo do repasse (fonte única para escrita e leitura) ────
-- Devolve NULL se não há bloqueio local; senão devolve `situacao` e `motivo` que prevalecem sobre `DONE`.
create function privado.bloqueio_repasse_cobranca(p_cobranca_id uuid)
returns table (situacao text, motivo text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_verificacao text;
  v_posicao_estado text;
  v_repasse_estornado bigint;
  v_k privado.pagamento_contestacao_provedor;
begin
  select * into v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id;

  if not found then
    return;
  end if;

  select * into v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  -- 1. Devolvido: cobrança devolvida por inteiro ou 100% do repasse devolvido em estornos concluídos.
  select coalesce(sum(p.repasse_centavos), 0)
    into v_repasse_estornado
    from privado.pagamento_pedido_estorno p
   where p.cobranca_id = v_c.id
     and p.estado = 'concluido';

  if v_c.devolvida_em is not null
     or (v_q.repasse_centavos > 0 and v_repasse_estornado >= v_q.repasse_centavos) then
    return query select 'devolvido'::text, 'estorno_concluido'::text;
    return;
  end if;

  -- 2. Devolução pendente: pedido em andamento ou fila pendente.
  if exists (
       select 1
         from privado.pagamento_pedido_estorno p
        where p.cobranca_id = v_c.id
          and p.estado in ('pendente', 'aguardando_saldo', 'enviando', 'incerto', 'aguardando')
     )
     or exists (
       select 1
         from privado.pagamento_devolucao_pendente d
        where d.cobranca_id = v_c.id
          and d.situacao in ('a_processar', 'aguarda_operacao')
     ) then
    return query select 'devolucao_pendente'::text, 'estorno_em_andamento'::text;
    return;
  end if;

  -- 3. Pedido de estorno em `revisao_manual`: nunca libera sozinho enquanto não resolvido.
  if exists (
    select 1
      from privado.pagamento_pedido_estorno p
     where p.cobranca_id = v_c.id
       and p.estado = 'revisao_manual'
  ) then
    return query select 'devolucao_pendente'::text, 'estorno_em_revisao_manual'::text;
    return;
  end if;

  -- 4. Estorno concluído que abate PARTE do repasse (> 0 e < 100%): fica não livre (`desconhecido`)
  --    com a operação até os sócios decidirem. Só taxa (0 do repasse) segue livre.
  if v_repasse_estornado > 0 and v_repasse_estornado < v_q.repasse_centavos then
    return query select 'desconhecido'::text, 'estorno_parcial_repasse'::text;
    return;
  end if;

  -- 5. Pedido de estorno `recusado` com posição `cancelada`: nunca vira `livre` sozinho.
  select p.estado::text
    into v_posicao_estado
    from public.posicao p
   where p.id = v_c.posicao_id;

  if v_posicao_estado = 'cancelada'
     and exists (
       select 1
         from privado.pagamento_pedido_estorno e
        where e.cobranca_id = v_c.id
          and e.estado = 'recusado'
     ) then
    return query select 'bloqueado'::text, 'estorno_recusado_posicao_cancelada'::text;
    return;
  end if;

  -- 6. Contestação do provedor: aberta, encerrada `contra_nos` ou com sinal novo após encerramento.
  select * into v_k
    from privado.pagamento_contestacao_provedor k
   where k.cobranca_id = v_c.id;

  if found then
    if v_k.encerrada_em is null then
      return query select 'bloqueado'::text, 'contestacao_aberta'::text;
      return;
    elsif v_k.desfecho = 'contra_nos' then
      return query select 'bloqueado'::text, 'contestacao_contra_nos'::text;
      return;
    elsif exists (
      select 1
        from privado.falha_execucao f
       where f.origem = 'aplicar_avisos'
         and f.codigo = 'contestacao_provedor_apos_encerramento'
         and f.detalhes ->> 'cobranca_id' = v_c.id::text
    ) then
      return query select 'bloqueado'::text, 'contestacao_sinal_pos_encerramento'::text;
      return;
    end if;
  end if;

  -- 7. Regra espelho do CTO: `nao_verificado` nunca libera nem devolve sozinho.
  if v_c.turno_id is not null then
    select t.verificacao::text
      into v_verificacao
      from public.turno t
     where t.id = v_c.turno_id;

    if v_verificacao = 'nao_verificado' then
      return query select 'bloqueado'::text, 'turno_nao_verificado'::text;
      return;
    end if;
  end if;
end $$;

-- Situação efetiva do repasse para consumo das telas (PR-12) e operação:
-- nunca devolve `livre` se houver bloqueador local (mesmo que surgido após a última consulta).
create function privado.situacao_efetiva_repasse(p_cobranca_id uuid)
returns table (
  situacao text,
  motivo text,
  garantia_vence_em timestamptz,
  encerrada_em timestamptz,
  consultado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_r privado.pagamento_repasse;
  v_b record;
begin
  select * into v_r
    from privado.pagamento_repasse r
   where r.cobranca_id = p_cobranca_id;

  select * into v_b
    from privado.bloqueio_repasse_cobranca(p_cobranca_id)
   limit 1;

  if v_b.situacao is not null then
    return query select
      v_b.situacao,
      v_b.motivo,
      v_r.garantia_vence_em,
      v_r.encerrada_em,
      v_r.consultado_em;
    return;
  end if;

  if v_r.cobranca_id is not null then
    return query select
      v_r.situacao,
      v_r.motivo,
      v_r.garantia_vence_em,
      v_r.encerrada_em,
      v_r.consultado_em;
    return;
  end if;

  -- Sem consulta de garantia ainda: cobrança recebida começa como bloqueada (nunca deduz `livre`).
  if exists (
    select 1
      from privado.pagamento_cobranca c
     where c.id = p_cobranca_id
       and c.cobranca_estado = 'recebida'
  ) then
    return query select 'bloqueado'::text, null::text, null::timestamptz, null::timestamptz, null::timestamptz;
  end if;
end $$;

-- ── 3. Reivindicação de cobranças para consulta da garantia (sem trava no GET) ──
create function privado.reivindicar_repasse_para_consulta(
  p_conta_emissora_id text,
  p_limite integer default 10
)
returns table (
  cobranca_id uuid,
  provedor_cobranca_id text,
  conta_emissora_id text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_limite integer := least(greatest(coalesce(p_limite, 10), 1), 50);
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    return;
  end if;

  if not exists (
    select 1
      from privado.pagamento_configuracao cfg
     where cfg.id and cfg.processamento_ativo
  ) then
    return;
  end if;

  -- Enfileira cobranças recebidas da emissora que ainda não têm registro de repasse.
  insert into privado.pagamento_repasse (
    cobranca_id, situacao, proxima_consulta_em, criado_em, atualizado_em
  )
  select
    c.id,
    case when c.devolvida_em is not null then 'devolvido' else 'bloqueado' end,
    case when c.devolvida_em is not null then null else v_agora end,
    v_agora,
    v_agora
  from privado.pagamento_cobranca c
  where c.cobranca_estado = 'recebida'
    and c.conta_emissora_id = p_conta_emissora_id
    and c.provedor_cobranca_id is not null
    and not exists (
      select 1 from privado.pagamento_repasse r where r.cobranca_id = c.id
    )
  on conflict on constraint pagamento_repasse_pkey do nothing;

  -- Cobranças já devolvidas por inteiro saem da fila sem gastar GET no provedor.
  update privado.pagamento_repasse r
     set situacao = 'devolvido',
         motivo = 'estorno_concluido',
         proxima_consulta_em = null,
         reservada_ate = null,
         atualizado_em = v_agora
    from privado.pagamento_cobranca c
   where c.id = r.cobranca_id
     and c.conta_emissora_id = p_conta_emissora_id
     and c.devolvida_em is not null
     and r.situacao <> 'devolvido';

  -- Reivindica até `v_limite` cobranças elegíveis com `for update skip locked`.
  return query
  with selecionadas as (
    select r.cobranca_id
      from privado.pagamento_repasse r
      join privado.pagamento_cobranca c on c.id = r.cobranca_id
     where c.conta_emissora_id = p_conta_emissora_id
       and c.provedor_cobranca_id is not null
       and r.proxima_consulta_em is not null
       and r.proxima_consulta_em <= v_agora
       and (r.reservada_ate is null or r.reservada_ate <= v_agora)
     order by r.proxima_consulta_em, r.cobranca_id
     limit v_limite
       for update of r skip locked
  ),
  marcadas as (
    update privado.pagamento_repasse r
       set reservada_ate = v_agora + interval '2 minutes',
           atualizado_em = v_agora
      from selecionadas s
     where r.cobranca_id = s.cobranca_id
    returning r.cobranca_id
  )
  select c.id, c.provedor_cobranca_id, c.conta_emissora_id
    from marcadas m
    join privado.pagamento_cobranca c on c.id = m.cobranca_id
   order by c.id;
end $$;

-- ── 4. Aplicar resultado da consulta da garantia (GET /payments/{id}/escrow) ─
create function privado.aplicar_consulta_garantia_repasse(
  p_cobranca_id uuid,
  p_resultado text,
  p_garantia_id text default null,
  p_garantia_vence_em timestamptz default null,
  p_encerrada_em timestamptz default null,
  p_motivo_garantia text default null
)
returns privado.pagamento_repasse
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_c privado.pagamento_cobranca;
  v_b record;
  v_garantia_id text;
  v_situacao text;
  v_motivo text;
  v_proxima timestamptz;
  v_row privado.pagamento_repasse;
begin
  if p_cobranca_id is null then
    perform public.erro(422, 'cobranca_invalida');
  end if;
  if p_resultado is null or p_resultado not in ('active', 'done', 'ausente_404', 'desconhecido', 'consulta_falhou') then
    perform public.erro(422, 'resultado_garantia_invalido');
  end if;
  if p_garantia_vence_em is not null and not isfinite(p_garantia_vence_em) then
    perform public.erro(422, 'garantia_vence_em_invalida');
  end if;
  if p_encerrada_em is not null and not isfinite(p_encerrada_em) then
    perform public.erro(422, 'encerrada_em_invalida');
  end if;
  if p_motivo_garantia is not null and p_motivo_garantia not in (
    'garantia_expirada', 'garantia_encerrada', 'garantia_encerrada_outro_motivo'
  ) then
    perform public.erro(422, 'motivo_garantia_invalido');
  end if;

  if p_garantia_id is not null then
    if p_garantia_id !~ '^[A-Za-z0-9_-]{1,120}$' then
      perform public.erro(422, 'garantia_id_invalido');
    end if;
    v_garantia_id := p_garantia_id;
  end if;

  -- Ordem canônica: pagamento_cobranca -> pagamento_repasse.
  select * into v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id
     for no key update;

  if not found then
    perform public.erro(404, 'cobranca_nao_encontrada');
  end if;

  insert into privado.pagamento_repasse (
    cobranca_id, situacao, criado_em, atualizado_em
  ) values (
    v_c.id, 'bloqueado', v_agora, v_agora
  )
  on conflict (cobranca_id) do nothing;

  select * into strict v_row
    from privado.pagamento_repasse
   where cobranca_id = v_c.id
     for update;

  -- Falha de consulta: não altera a situação conhecida, só libera a reserva e reagenda.
  if p_resultado = 'consulta_falhou' then
    update privado.pagamento_repasse
       set proxima_consulta_em = v_agora + interval '30 minutes',
           reservada_ate = null,
           atualizado_em = v_agora
     where cobranca_id = v_c.id
     returning * into v_row;
    return v_row;
  end if;

  select * into v_b
    from privado.bloqueio_repasse_cobranca(v_c.id)
   limit 1;

  if p_resultado = 'active' then
    v_proxima := case
      when p_garantia_vence_em is not null and p_garantia_vence_em > v_agora
        then p_garantia_vence_em + interval '5 minutes'
      else v_agora + interval '1 day'
    end;

    if v_b.situacao = 'devolvido' then
      v_situacao := 'devolvido';
      v_motivo := v_b.motivo;
      v_proxima := null;
    elsif v_b.situacao is not null then
      v_situacao := v_b.situacao;
      v_motivo := v_b.motivo;
    else
      v_situacao := 'bloqueado';
      v_motivo := 'garantia_ativa';
    end if;

  elsif p_resultado = 'done' then
    v_proxima := null;
    if v_b.situacao is not null then
      -- Bloqueador local prevalece sobre DONE (nunca vira `livre`).
      v_situacao := v_b.situacao;
      v_motivo := v_b.motivo;
      if (v_b.situacao in ('bloqueado', 'desconhecido') or v_b.motivo = 'estorno_em_revisao_manual')
         and not exists (
        select 1
          from privado.falha_execucao f
         where f.origem = 'conferir_repasse'
           and f.codigo = 'repasse_garantia_done_com_bloqueio'
           and f.detalhes ->> 'cobranca_id' = v_c.id::text
      ) then
        perform privado.registrar_falha_execucao(
          'conferir_repasse',
          'repasse_garantia_done_com_bloqueio',
          jsonb_build_object('cobranca_id', v_c.id, 'motivo', v_b.motivo)
        );
      end if;
    else
      v_situacao := 'livre';
      v_motivo := coalesce(p_motivo_garantia, 'garantia_encerrada_outro_motivo');
    end if;

  elsif p_resultado = 'ausente_404' then
    if v_b.situacao = 'devolvido' then
      v_situacao := 'devolvido';
      v_motivo := v_b.motivo;
      v_proxima := null;
    elsif v_b.situacao is not null then
      v_situacao := v_b.situacao;
      v_motivo := v_b.motivo;
      v_proxima := v_agora + interval '1 day';
    else
      v_situacao := 'desconhecido';
      v_motivo := 'garantia_ausente_404';
      v_proxima := v_agora + interval '1 day';
    end if;

    if v_b.situacao is distinct from 'devolvido' and not exists (
      select 1
        from privado.falha_execucao f
       where f.origem = 'conferir_repasse'
         and f.codigo = 'repasse_garantia_ausente'
         and f.detalhes ->> 'cobranca_id' = v_c.id::text
    ) then
      perform privado.registrar_falha_execucao(
        'conferir_repasse',
        'repasse_garantia_ausente',
        jsonb_build_object('cobranca_id', v_c.id)
      );
    end if;

  else
    -- p_resultado = 'desconhecido'
    if v_b.situacao = 'devolvido' then
      v_situacao := 'devolvido';
      v_motivo := v_b.motivo;
      v_proxima := null;
    elsif v_b.situacao is not null then
      v_situacao := v_b.situacao;
      v_motivo := v_b.motivo;
      v_proxima := v_agora + interval '1 day';
    else
      v_situacao := 'desconhecido';
      v_motivo := 'garantia_estado_desconhecido';
      v_proxima := v_agora + interval '1 day';
    end if;

    if v_b.situacao is distinct from 'devolvido' and not exists (
      select 1
        from privado.falha_execucao f
       where f.origem = 'conferir_repasse'
         and f.codigo = 'repasse_garantia_estado_desconhecido'
         and f.detalhes ->> 'cobranca_id' = v_c.id::text
    ) then
      perform privado.registrar_falha_execucao(
        'conferir_repasse',
        'repasse_garantia_estado_desconhecido',
        jsonb_build_object('cobranca_id', v_c.id)
      );
    end if;
  end if;

  update privado.pagamento_repasse
     set situacao = v_situacao,
         garantia_id = coalesce(v_garantia_id, garantia_id),
         garantia_vence_em = coalesce(p_garantia_vence_em, garantia_vence_em),
         encerrada_em = case
           when p_resultado = 'done' then coalesce(p_encerrada_em, encerrada_em, v_agora)
           else encerrada_em
         end,
         motivo = v_motivo,
         consultado_em = v_agora,
         proxima_consulta_em = v_proxima,
         reservada_ate = null,
         atualizado_em = v_agora
   where cobranca_id = v_c.id
   returning * into v_row;

  return v_row;
end $$;

-- ── 5. Recusa de credencial na conferência do repasse (401/403) ──────────────
create function privado.recusar_credencial_repasse(p_http integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update privado.pagamento_configuracao
     set ativo = false
   where id;

  perform privado.registrar_falha_execucao(
    'conferir_repasse',
    'credencial_provedor_recusada',
    jsonb_build_object('http', p_http)
  );
end $$;

-- ── 6. Permissões ────────────────────────────────────────────────────────────
revoke all on function
  privado.impedir_delete_pagamento_repasse(),
  privado.bloqueio_repasse_cobranca(uuid),
  privado.situacao_efetiva_repasse(uuid),
  privado.reivindicar_repasse_para_consulta(text, integer),
  privado.aplicar_consulta_garantia_repasse(uuid, text, text, timestamptz, timestamptz, text),
  privado.recusar_credencial_repasse(integer)
  from public, anon, authenticated;

grant execute on function
  privado.bloqueio_repasse_cobranca(uuid),
  privado.situacao_efetiva_repasse(uuid),
  privado.reivindicar_repasse_para_consulta(text, integer),
  privado.aplicar_consulta_garantia_repasse(uuid, text, text, timestamptz, timestamptz, text),
  privado.recusar_credencial_repasse(integer)
  to service_role;
