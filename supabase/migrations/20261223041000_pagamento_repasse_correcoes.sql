-- Correções do repasse pela garantia (A2, A4 e H2), em migração nova sobre o #766 (20261223040000).
-- Nenhuma migração anterior é editada; não mexe em conferir-extrato-diario, aplicar-avisos nem envio de cobrança.
--
-- Cobre:
-- - A2: separa o estado da garantia (`garantia_estado`, `garantia_motivo`) dos bloqueios locais em
--       `privado.pagamento_repasse`, para que `situacao_efetiva_repasse` libere automaticamente quando
--       um bloqueio passageiro (turno não verificado, turno pendente, contestação encerrada a nosso favor)
--       cessar após a garantia já ter chegado a `done`.
-- - A4: move o bloqueio de sinal novo após encerramento da contestação para marca durável em
--       `privado.pagamento_contestacao_provedor` (`sinal_pos_encerramento_em`, `sinal_pos_encerramento_motivo`),
--       propagada por trigger em `falha_execucao` e por função explícita; `bloqueio_repasse_cobranca` nunca
--       mais depende de `falha_execucao` (apagada em 60 dias).
-- - H2: turno com verificação `pendente` bloqueia o repasse com motivo próprio (`turno_pendente`);
--       adiciona `antecedencia_maxima_dias` (nulo por padrão) em `privado.pagamento_configuracao` +
--       `privado.verificar_antecedencia_pagamento(timestamptz)` que recusa cobrar enquanto não for definido.

-- ── 1. A2 + H2: colunas de estado da garantia e motivo `turno_pendente` ──────
alter table privado.pagamento_repasse
  add column garantia_estado text,
  add column garantia_motivo text,
  add constraint pagamento_repasse_garantia_estado_valido
    check (garantia_estado is null or garantia_estado in ('active', 'done', 'ausente_404', 'desconhecido')),
  add constraint pagamento_repasse_garantia_motivo_valido
    check (garantia_motivo is null or garantia_motivo in (
      'garantia_ativa',
      'garantia_expirada',
      'garantia_encerrada',
      'garantia_encerrada_outro_motivo',
      'garantia_ausente_404',
      'garantia_estado_desconhecido'
    ));

alter table privado.pagamento_repasse
  drop constraint pagamento_repasse_motivo_valido,
  add constraint pagamento_repasse_motivo_valido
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
      'turno_pendente',
      'contestacao_aberta',
      'contestacao_contra_nos',
      'contestacao_sinal_pos_encerramento',
      'consulta_falhou'
    ));

-- Backfill seguro para linhas eventualmente gravadas antes desta migração.
update privado.pagamento_repasse
   set garantia_estado = case
         when situacao = 'livre' then 'done'
         when motivo = 'garantia_ativa' then 'active'
         when motivo = 'garantia_ausente_404' then 'ausente_404'
         when motivo = 'garantia_estado_desconhecido' then 'desconhecido'
         else null
       end,
       garantia_motivo = case
         when situacao = 'livre' then coalesce(motivo, 'garantia_encerrada_outro_motivo')
         when motivo in ('garantia_ativa', 'garantia_ausente_404', 'garantia_estado_desconhecido') then motivo
         else null
       end
 where garantia_estado is null
   and (situacao = 'livre' or motivo in ('garantia_ativa', 'garantia_ausente_404', 'garantia_estado_desconhecido'));

-- ── 2. A4: marca durável de sinal após encerramento da contestação ───────────
alter table privado.pagamento_contestacao_provedor
  add column sinal_pos_encerramento_em timestamptz,
  add column sinal_pos_encerramento_motivo text,
  add constraint pagamento_contestacao_sinal_pos_coerente check (
    (sinal_pos_encerramento_em is null and sinal_pos_encerramento_motivo is null)
    or (
      sinal_pos_encerramento_em is not null
      and isfinite(sinal_pos_encerramento_em)
      and encerrada_em is not null
      and sinal_pos_encerramento_em >= encerrada_em
      and sinal_pos_encerramento_motivo in (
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
      )
    )
  );

-- Permite marcar `sinal_pos_encerramento_*` uma única vez após o encerramento (via GUC interno),
-- mantendo imutáveis todos os demais campos e o fechamento definitivo.
create or replace function privado.validar_mudanca_contestacao_provedor()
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

  -- Caso 1: marcação única de sinal novo após encerramento.
  if old.encerrada_em is not null then
    if new.encerrada_em is distinct from old.encerrada_em
       or new.desfecho is distinct from old.desfecho
       or new.encerrada_por is distinct from old.encerrada_por
       or new.motivo_fechamento is distinct from old.motivo_fechamento then
      raise exception 'fechamento de contestação do provedor é definitivo' using errcode = '23514';
    end if;

    if old.sinal_pos_encerramento_em is not null then
      raise exception 'sinal pós-encerramento já registrado' using errcode = '23514';
    end if;

    if new.sinal_pos_encerramento_em is null
       or current_setting('frila.marcando_sinal_pos_contestacao', true) is distinct from 'sim' then
      raise exception 'atualização inválida em contestação do provedor' using errcode = '23514';
    end if;

    return new;
  end if;

  -- Caso 2: fechamento inicial único pela operação.
  if new.encerrada_em is null
     or new.sinal_pos_encerramento_em is not null
     or new.sinal_pos_encerramento_motivo is not null then
    raise exception 'atualização inválida em contestação do provedor' using errcode = '23514';
  end if;

  if current_setting('frila.encerrando_contestacao_provedor', true) is distinct from 'sim' then
    raise exception 'fechamento de contestação exige função explícita da operação' using errcode = '23514';
  end if;

  return new;
end $$;

create function privado.marcar_sinal_pos_encerramento_contestacao(
  p_cobranca_id uuid,
  p_motivo text default 'outro_estorno_ou_disputa'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_motivo text := case
    when p_motivo in (
      'refunded', 'refund_requested', 'refund_in_progress',
      'chargeback_requested', 'chargeback_dispute', 'awaiting_chargeback_reversal',
      'dunning_requested', 'dunning_received', 'estorno_parcial_em_recebida',
      'outro_estorno_ou_disputa'
    ) then p_motivo
    else 'outro_estorno_ou_disputa'
  end;
  v_marcou boolean := false;
begin
  if p_cobranca_id is null then
    return false;
  end if;

  perform set_config('frila.marcando_sinal_pos_contestacao', 'sim', true);
  update privado.pagamento_contestacao_provedor
     set sinal_pos_encerramento_em = greatest(v_agora, encerrada_em),
         sinal_pos_encerramento_motivo = v_motivo
   where cobranca_id = p_cobranca_id
     and encerrada_em is not null
     and sinal_pos_encerramento_em is null;
  v_marcou := found;
  perform set_config('frila.marcando_sinal_pos_contestacao', '', true);

  return v_marcou;
end $$;

-- Propaga automaticamente qualquer alerta `contestacao_provedor_apos_encerramento` gravado por
-- `aplicar_consulta_cobranca_pagamento` para a marca durável, sem tocar na função `aplicar_avisos`.
create function privado.propagar_sinal_pos_encerramento_contestacao()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cobranca_id uuid;
begin
  if new.detalhes ? 'cobranca_id' then
    begin
      v_cobranca_id := (new.detalhes ->> 'cobranca_id')::uuid;
    exception when others then
      return new;
    end;
    perform privado.marcar_sinal_pos_encerramento_contestacao(
      v_cobranca_id,
      coalesce(new.detalhes ->> 'motivo', 'outro_estorno_ou_disputa')
    );
  end if;
  return new;
end $$;

create trigger falha_execucao_propaga_sinal_pos_contestacao
  after insert on privado.falha_execucao
  for each row
  when (new.origem = 'aplicar_avisos' and new.codigo = 'contestacao_provedor_apos_encerramento')
  execute function privado.propagar_sinal_pos_encerramento_contestacao();

-- Backfill de alertas eventualmente já presentes em `falha_execucao`.
do $$
declare
  v_r record;
begin
  for v_r in
    select distinct on ((f.detalhes ->> 'cobranca_id'))
           (f.detalhes ->> 'cobranca_id')::uuid as cobranca_id,
           coalesce(f.detalhes ->> 'motivo', 'outro_estorno_ou_disputa') as motivo
      from privado.falha_execucao f
     where f.origem = 'aplicar_avisos'
       and f.codigo = 'contestacao_provedor_apos_encerramento'
       and f.detalhes ? 'cobranca_id'
  loop
    perform privado.marcar_sinal_pos_encerramento_contestacao(v_r.cobranca_id, v_r.motivo);
  end loop;
end $$;

-- ── 3. H2: configuração de limite de antecedência do pagamento (nula por padrão) ─
alter table privado.pagamento_configuracao
  add column antecedencia_maxima_dias integer,
  add constraint pagamento_antecedencia_maxima_valida
    check (antecedencia_maxima_dias is null or antecedencia_maxima_dias between 1 and 365);

-- Desenho pronto para ser chamado no início da cobrança assim que a CPO definir o limite:
-- enquanto `antecedencia_maxima_dias` for nulo, recusa cobrar.
create function privado.verificar_antecedencia_pagamento(p_inicio_em timestamptz)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_dias integer;
begin
  if p_inicio_em is null or not isfinite(p_inicio_em) then
    perform public.erro(422, 'inicio_turno_invalido');
  end if;

  select antecedencia_maxima_dias
    into v_dias
    from privado.pagamento_configuracao
   where id;

  if v_dias is null then
    perform public.erro(422, 'antecedencia_pagamento_nao_configurada');
  end if;

  if p_inicio_em > privado.agora() + make_interval(days => v_dias) then
    perform public.erro(422, 'turno_alem_da_antecedencia_pagamento');
  end if;
end $$;

-- ── 4. Bloqueador efetivo (A4 durável + H2 turno_pendente) ───────────────────
create or replace function privado.bloqueio_repasse_cobranca(p_cobranca_id uuid)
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

  -- 4. Estorno concluído que abate PARTE do repasse (> 0 e < 100%): fica não livre (`desconhecido`).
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

  -- 6. Contestação do provedor (A4: marca durável `sinal_pos_encerramento_em`, nunca `falha_execucao`).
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
    elsif v_k.sinal_pos_encerramento_em is not null then
      return query select 'bloqueado'::text, 'contestacao_sinal_pos_encerramento'::text;
      return;
    end if;
  end if;

  -- 7. Turno: `nao_verificado` e `pendente` (H2) bloqueiam o repasse com motivos próprios.
  if v_c.turno_id is not null then
    select t.verificacao::text
      into v_verificacao
      from public.turno t
     where t.id = v_c.turno_id;

    if v_verificacao = 'nao_verificado' then
      return query select 'bloqueado'::text, 'turno_nao_verificado'::text;
      return;
    elsif v_verificacao = 'pendente' then
      return query select 'bloqueado'::text, 'turno_pendente'::text;
      return;
    end if;
  end if;
end $$;

-- ── 5. A2: situacao_efetiva_repasse deriva do estado da garantia quando bloqueio sai ─
create or replace function privado.situacao_efetiva_repasse(p_cobranca_id uuid)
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
    if v_r.garantia_estado = 'done' then
      return query select
        'livre'::text,
        coalesce(v_r.garantia_motivo, 'garantia_encerrada_outro_motivo')::text,
        v_r.garantia_vence_em,
        v_r.encerrada_em,
        v_r.consultado_em;
      return;
    elsif v_r.garantia_estado = 'active' then
      return query select
        'bloqueado'::text,
        'garantia_ativa'::text,
        v_r.garantia_vence_em,
        v_r.encerrada_em,
        v_r.consultado_em;
      return;
    elsif v_r.garantia_estado in ('ausente_404', 'desconhecido') then
      return query select
        'desconhecido'::text,
        coalesce(v_r.garantia_motivo, 'garantia_estado_desconhecido')::text,
        v_r.garantia_vence_em,
        v_r.encerrada_em,
        v_r.consultado_em;
      return;
    end if;

    return query select
      v_r.situacao,
      v_r.motivo,
      v_r.garantia_vence_em,
      v_r.encerrada_em,
      v_r.consultado_em;
    return;
  end if;

  if exists (
    select 1
      from privado.pagamento_cobranca c
     where c.id = p_cobranca_id
       and c.cobranca_estado = 'recebida'
  ) then
    return query select 'bloqueado'::text, null::text, null::timestamptz, null::timestamptz, null::timestamptz;
  end if;
end $$;

-- ── 6. A2: aplicar_consulta_garantia_repasse grava `garantia_estado` e `garantia_motivo` ─
create or replace function privado.aplicar_consulta_garantia_repasse(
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
  v_garantia_motivo text;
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
    v_garantia_motivo := 'garantia_ativa';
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
    v_garantia_motivo := coalesce(p_motivo_garantia, 'garantia_encerrada_outro_motivo');
    v_proxima := null;
    if v_b.situacao is not null then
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
      v_motivo := v_garantia_motivo;
    end if;

  elsif p_resultado = 'ausente_404' then
    v_garantia_motivo := 'garantia_ausente_404';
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
    -- `desconhecido`
    v_garantia_motivo := 'garantia_estado_desconhecido';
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
         motivo = v_motivo,
         garantia_estado = p_resultado,
         garantia_motivo = v_garantia_motivo,
         garantia_id = coalesce(v_garantia_id, garantia_id),
         garantia_vence_em = coalesce(p_garantia_vence_em, garantia_vence_em),
         encerrada_em = coalesce(p_encerrada_em, encerrada_em),
         consultado_em = v_agora,
         proxima_consulta_em = v_proxima,
         reservada_ate = null,
         atualizado_em = v_agora
   where cobranca_id = v_c.id
   returning * into v_row;

  return v_row;
end $$;

-- ── 7. Permissões ────────────────────────────────────────────────────────────
revoke all on function
  privado.marcar_sinal_pos_encerramento_contestacao(uuid, text),
  privado.propagar_sinal_pos_encerramento_contestacao(),
  privado.verificar_antecedencia_pagamento(timestamptz)
from public, anon, authenticated, service_role;

grant execute on function
  privado.marcar_sinal_pos_encerramento_contestacao(uuid, text),
  privado.verificar_antecedencia_pagamento(timestamptz)
to service_role;
