-- PR-09e: quando a reserva de pagamento é solta (regra FINAL, 8 ajustes do CTO).
-- DESLIGADO por padrão. Não confirma turno (PR-09c), não faz repasse e não estorna.
--
-- Garantias:
-- 1. `reserva_ate` = `pix_expira_em` + tolerância (configurável, padrão 5 min) e
--    `reserva_limite_em` = `reserva_ate` + prazo extra (configurável, padrão 5 min),
--    gravadas e imutáveis na criação da cobrança. Prazo zero funciona; mudar a configuração
--    não altera cobranças existentes.
-- 2. O teto vale sozinho: uma única função `privado.reserva_pagamento_ativa(...)` decide se
--    a reserva ainda vale (`aguardando_pix` e `agora < reserva_ate` se nunca saiu, ou
--    `agora < reserva_limite_em` se saiu, enviando ou incerto). Agenda, troca, retirada,
--    reservar e varredura usam só ela. Quem muda o estado no teto emite o alerta uma vez.
-- 3. Consulta final sem trava aberta durante o GET ao Asaas:
--    - T1 (`listar_cobrancas_para_reconciliacao`): prioriza consultas finais por `reserva_limite_em`,
--      grava `consulta_iniciada_em = privado.agora()` e `consulta_marca = gen_random_uuid()` no banco.
--    - GET ao Asaas roda fora de transação.
--    - T2 (`aplicar_consulta_cobranca_pagamento`): confere `consulta_marca` e `consulta_iniciada_em`
--      lidos do banco (nunca hora vinda da função), na ordem canônica de travas.
--      Só solta o que saiu quando `p_aviso_id` é nulo, a marca bate, `consulta_iniciada_em >= reserva_ate`,
--      a cobrança segue `aguardando_pix` sem recebimento e o status é `PENDING` ou `OVERDUE`
--      (ou `NAO_ENCONTRADA` para pedido `incerto` sem `provedor_cobranca_id`).
--      `CONFIRMED`, `DESCONHECIDO`, falha de provedor ou 401/403 seguram até o teto com nova
--      tentativa em ~1 min; consulta de aviso nunca solta.
-- 4. Envio continua parando em `pix_expira_em` (mínimo 3 min); ao soltar o que nunca saiu,
--    o pedido `pendente` é encerrado na mesma transação.
-- 5. Pago depois de `pix_expira_em` continua em `revisao_manual` com recebimento gravado
--    (confirmar é do PR-09c).

-- ── 1. Prazos configuráveis em `privado.pagamento_configuracao` ───────────────
alter table privado.pagamento_configuracao
  add column tolerancia_reserva_segundos integer not null default 300,
  add column prazo_extra_reserva_segundos integer not null default 300,
  add constraint pagamento_config_prazos_reserva_validos check (
    tolerancia_reserva_segundos between 0 and 1800
    and prazo_extra_reserva_segundos between 60 and 1800
  );

comment on column privado.pagamento_configuracao.tolerancia_reserva_segundos is
  'Tolerância após pix_expira_em antes da consulta final (padrão 300 s = 5 min; 0 permitido). Mudar não altera cobranças existentes.';
comment on column privado.pagamento_configuracao.prazo_extra_reserva_segundos is
  'Prazo extra após reserva_ate até o teto reserva_limite_em (padrão 300 s = 5 min; mínimo 60 s para garantir janela da consulta final). Mudar não altera cobranças existentes.';

-- ── 2. Colunas obrigatórias e imutáveis `reserva_ate` e `reserva_limite_em` ───
alter table privado.pagamento_cobranca
  add column reserva_ate timestamptz,
  add column reserva_limite_em timestamptz;

-- Exceção estritamente restrita à migração para popular prazos em linhas antigas
-- (somente enquanto reserva_ate/reserva_limite_em forem ambos nulos); o gatilho
-- estrito sem exceção é restaurado logo após o backfill.
create or replace function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  if current_setting('frila.backfill_prazos_reserva', true) = 'on'
     and old.reserva_ate is null
     and old.reserva_limite_em is null
     and new.reserva_ate is not null
     and new.reserva_limite_em is not null
     and (to_jsonb(new) - array['reserva_ate', 'reserva_limite_em'])
         is not distinct from (to_jsonb(old) - array['reserva_ate', 'reserva_limite_em']) then
    return new;
  end if;
  raise exception 'mudança de cobrança inválida' using errcode = '23514';
end $$;

select set_config('frila.backfill_prazos_reserva', 'on', true);

update privado.pagamento_cobranca
   set reserva_ate = pix_expira_em + interval '5 minutes',
       reserva_limite_em = pix_expira_em + interval '10 minutes'
 where reserva_ate is null or reserva_limite_em is null;

select set_config('frila.backfill_prazos_reserva', '', true);

create or replace function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  if (to_jsonb(new) - array[
       'cobranca_estado',
       'conta_emissora_id',
       'provedor_cobranca_id',
       'numero_fatura_provedor',
       'recebimento_gravado',
       'recebimento_valor_centavos',
       'recebimento_provedor_precisao',
       'recebimento_provedor_em',
       'recebimento_provedor_data',
       'recebimento_conhecido_em'
     ])
     is distinct from (to_jsonb(old) - array[
       'cobranca_estado',
       'conta_emissora_id',
       'provedor_cobranca_id',
       'numero_fatura_provedor',
       'recebimento_gravado',
       'recebimento_valor_centavos',
       'recebimento_provedor_precisao',
       'recebimento_provedor_em',
       'recebimento_provedor_data',
       'recebimento_conhecido_em'
     ])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or (old.recebimento_gravado and (
       new.recebimento_gravado is distinct from old.recebimento_gravado
       or new.recebimento_valor_centavos is distinct from old.recebimento_valor_centavos
       or new.recebimento_provedor_precisao is distinct from old.recebimento_provedor_precisao
       or new.recebimento_provedor_em is distinct from old.recebimento_provedor_em
       or new.recebimento_provedor_data is distinct from old.recebimento_provedor_data
       or new.recebimento_conhecido_em is distinct from old.recebimento_conhecido_em
     ))
     or not (new.cobranca_estado = old.cobranca_estado
       or (old.cobranca_estado = 'aguardando_pix' and new.cobranca_estado in
           ('recebida','expirada','falha_fechada_conciliacao','revisao_manual'))
       or (old.cobranca_estado in ('expirada','falha_fechada_conciliacao') and new.cobranca_estado = 'revisao_manual')
       or (old.cobranca_estado = 'falha_fechada_conciliacao' and new.cobranca_estado = 'recebida')) then
    raise exception 'mudança de cobrança inválida' using errcode = '23514';
  end if;
  if old.cobranca_estado = 'expirada' and new.cobranca_estado = 'revisao_manual' then
    new.revisao_tardia := true;
  end if;
  return new;
end $$;

alter table privado.pagamento_cobranca
  alter column reserva_ate set not null,
  alter column reserva_limite_em set not null,
  add constraint pagamento_cobranca_prazos_reserva_validos check (
    isfinite(reserva_ate)
    and isfinite(reserva_limite_em)
    and pix_expira_em <= reserva_ate
    and reserva_ate + interval '60 seconds' <= reserva_limite_em
  );

comment on column privado.pagamento_cobranca.reserva_ate is
  'Fim da tolerância da reserva (pix_expira_em + tolerância na criação). Imutável após criação.';
comment on column privado.pagamento_cobranca.reserva_limite_em is
  'Teto absoluto da reserva (reserva_ate + prazo extra na criação). Imutável; vale sozinho mesmo se a varredura parar.';

-- ── 3. Congelar `reserva_ate` e `reserva_limite_em` na criação da cobrança ────
create or replace function privado.preparar_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  q privado.pagamento_cotacao;
  v public.vaga;
  p public.posicao;
  cfg privado.pagamento_configuracao;
begin
  if tg_table_name = 'pagamento_cotacao' then
    q := new;
  else
    select * into strict q from privado.pagamento_cotacao where id = new.cotacao_id;
  end if;
  select g.* into strict v from public.vaga g join public.posicao x on x.vaga_id = g.id
    where x.id = q.posicao_id for no key update of g;
  select * into strict p from public.posicao where id = q.posicao_id and vaga_id = v.id for update;
  if p.estado <> 'aberta' or v.estado <> 'publicada' then perform public.erro(403, 'sem_permissao'); end if;
  perform 1 from public.membro_estabelecimento
    where estabelecimento_id = v.estabelecimento_id and usuario_id = q.contratante_id for share;
  if not found then perform public.erro(403, 'sem_permissao'); end if;
  perform privado.validar_partes_pagamento(q.contratante_id, q.favorecido_profissional_id);

  select * into strict cfg from privado.pagamento_configuracao where id and ativo;

  if tg_table_name = 'pagamento_cotacao' then
    new.diaria_centavos := v.valor_centavos;
    new.taxa_bps := cfg.taxa_bps;
    new.pagador_taxa := cfg.pagador_taxa;
    new.taxa_centavos := (v.valor_centavos * cfg.taxa_bps + 5000) / 10000;
    new.valor_total_centavos := v.valor_centavos + case when cfg.pagador_taxa = 'casa' then new.taxa_centavos else 0 end;
    new.repasse_centavos := new.valor_total_centavos - new.taxa_centavos;
    new.congelada_em := privado.agora();
  else
    if new.cobranca_estado <> 'aguardando_pix' or new.pix_expira_em <= privado.agora()
       or not isfinite(new.pix_expira_em) or q.diaria_centavos <> v.valor_centavos then
      perform public.erro(403, 'sem_permissao');
    end if;
    new.posicao_id := p.id;
    new.favorecido_profissional_id := q.favorecido_profissional_id;
    new.turno_inicio_em := p.inicio_em;
    new.turno_fim_em := p.fim_em;
    new.criada_em := privado.agora();
    new.reserva_ate := new.pix_expira_em + make_interval(secs => cfg.tolerancia_reserva_segundos);
    new.reserva_limite_em := new.reserva_ate + make_interval(secs => cfg.prazo_extra_reserva_segundos);
  end if;
  return new;
end $$;

-- ── 4. Função única: a cobrança saiu para o provedor / a reserva ainda vale? ──
create or replace function privado.cobranca_saiu_para_provedor(
  p_cobranca_id uuid,
  p_provedor_cobranca_id text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_provedor_cobranca_id is not null
    or exists (
      select 1
        from privado.pagamento_pedido_cobranca p
       where p.cobranca_id = p_cobranca_id
         and p.estado in ('enviando', 'incerto', 'confirmado', 'revisao_manual')
    )
$$;

-- Única fonte de verdade usada por agenda, troca, retirada, reservar e varredura:
-- o teto (`reserva_limite_em`) vale sozinho mesmo que a varredura pare.
create or replace function privado.reserva_pagamento_ativa(
  p_cobranca_id uuid,
  p_cobranca_estado text,
  p_provedor_cobranca_id text,
  p_reserva_ate timestamptz,
  p_reserva_limite_em timestamptz,
  p_agora timestamptz default privado.agora()
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_cobranca_estado = 'aguardando_pix'
    and (
      case
        when privado.cobranca_saiu_para_provedor(p_cobranca_id, p_provedor_cobranca_id)
          then p_agora < p_reserva_limite_em
        else p_agora < p_reserva_ate
      end
    )
$$;

-- Solta uma cobrança `aguardando_pix` já vencida (sob trava de `pagamento_cobranca`).
-- Se nunca saiu: encerra pedido `pendente` na mesma transação (sem alerta de teto).
-- Se saiu/enviando/incerto (teto atingido): emite o alerta `reserva_solta_por_teto` uma única vez.
create or replace function privado.soltar_reserva_vencida(
  p_cobranca_id uuid,
  p_motivo_teto text default 'soltura_por_teto'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_c privado.pagamento_cobranca;
  v_saiu boolean;
begin
  select * into v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id
     for update;

  if not found or v_c.cobranca_estado <> 'aguardando_pix' then
    return false;
  end if;

  if privado.reserva_pagamento_ativa(
       v_c.id, v_c.cobranca_estado, v_c.provedor_cobranca_id,
       v_c.reserva_ate, v_c.reserva_limite_em, v_agora
     ) then
    return false;
  end if;

  v_saiu := privado.cobranca_saiu_para_provedor(v_c.id, v_c.provedor_cobranca_id);

  update privado.pagamento_cobranca
     set cobranca_estado = 'expirada'
   where id = v_c.id
     and cobranca_estado = 'aguardando_pix';

  if not found then
    return false;
  end if;

  if not v_saiu then
    -- Nunca saiu: encerra pedido pendente na mesma transação (ordem cobranca -> pedido).
    update privado.pagamento_pedido_cobranca
       set estado = 'recusado',
           proxima_consulta_em = null,
           ultimo_motivo = 'reserva_vencida_sem_envio',
           atualizado_em = v_agora
     where cobranca_id = v_c.id
       and estado = 'pendente';
  else
    -- Teto atingido sem consulta final concluir: alerta único nesta transição.
    perform privado.registrar_falha_execucao(
      'aplicar_avisos',
      'reserva_solta_por_teto',
      jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(p_motivo_teto, 'soltura_por_teto'))
    );
  end if;

  return true;
end $$;

-- ── 5. Todos os caminhos de agenda/troca/retirada/varredura usam só `reserva_pagamento_ativa` ──
create or replace function privado.conferir_agenda_posicao()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
begin
  if not exists (select from privado.pagamento_configuracao where id and ativo)
     and not exists (select from privado.pagamento_cobranca where cobranca_estado in ('aguardando_pix', 'recebida')) then
    return new;
  end if;
  perform privado.travar_agenda_pagamento(new.profissional_id);
  if exists (
    select from privado.pagamento_cobranca c
     where (
       privado.reserva_pagamento_ativa(
         c.id, c.cobranca_estado, c.provedor_cobranca_id,
         c.reserva_ate, c.reserva_limite_em, v_agora
       )
       and (
         c.posicao_id = new.id
         or (
           c.favorecido_profissional_id = new.profissional_id
           and tstzrange(c.turno_inicio_em, c.turno_fim_em) && tstzrange(new.inicio_em, new.fim_em)
         )
       )
     ) or (
       c.cobranca_estado = 'recebida'
       and (
         (c.posicao_id = new.id and c.favorecido_profissional_id <> new.profissional_id)
         or (
           c.posicao_id <> new.id
           and c.favorecido_profissional_id = new.profissional_id
           and tstzrange(c.turno_inicio_em, c.turno_fim_em) && tstzrange(new.inicio_em, new.fim_em)
         )
       )
     )
  ) then
    raise exception 'horário reservado' using errcode = '23P01';
  end if;
  return new;
end $$;

create or replace function privado.retirar_reserva_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_ids uuid[];
  v_rec_id uuid;
begin
  if tg_table_name = 'posicao' then
    select array_agg(id) into v_ids
      from (
        select c.id
          from privado.pagamento_cobranca c
         where c.posicao_id = new.id
           and privado.reserva_pagamento_ativa(
             c.id, c.cobranca_estado, c.provedor_cobranca_id,
             c.reserva_ate, c.reserva_limite_em, v_agora
           )
         order by c.id
           for update of c
      ) s;
  else
    select array_agg(id) into v_ids
      from (
        select c.id
          from privado.pagamento_cobranca c
          join privado.pagamento_cotacao q on q.id = c.cotacao_id
          join public.profissional p on p.id = c.favorecido_profissional_id
         where privado.reserva_pagamento_ativa(
             c.id, c.cobranca_estado, c.provedor_cobranca_id,
             c.reserva_ate, c.reserva_limite_em, v_agora
           )
           and new.id in (q.contratante_id, p.usuario_id)
         order by c.id
           for update of c
      ) s;

    for v_rec_id in
      select c.id
        from privado.pagamento_cobranca c
        join privado.pagamento_cotacao q on q.id = c.cotacao_id
        join public.profissional p on p.id = c.favorecido_profissional_id
       where c.cobranca_estado = 'recebida'
         and new.id in (q.contratante_id, p.usuario_id)
       order by c.id
    loop
      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'conta_alterada_com_cobranca_recebida',
        jsonb_build_object('cobranca_id', v_rec_id)
      );
    end loop;
  end if;

  if v_ids is not null then
    update privado.pagamento_cobranca
       set cobranca_estado = 'revisao_manual'
     where id = any(v_ids)
       and cobranca_estado = 'aguardando_pix';
  end if;

  return new;
end $$;

create or replace function privado.reservar_agenda_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_chave integer;
  v_exp_id uuid;
begin
  perform 1 from public.turno where posicao_id = new.posicao_id for update;
  if found then perform public.erro(403, 'sem_permissao'); end if;

  for v_chave in
    select hashtext(new.favorecido_profissional_id::text)
    union
    select hashtext(c.favorecido_profissional_id::text)
      from privado.pagamento_cobranca c
     where c.posicao_id = new.posicao_id
       and c.cobranca_estado = 'aguardando_pix'
       and not privado.reserva_pagamento_ativa(
         c.id, c.cobranca_estado, c.provedor_cobranca_id,
         c.reserva_ate, c.reserva_limite_em, v_agora
       )
    order by 1
  loop
    perform pg_advisory_xact_lock(hashtext('frila_agenda_prof'), v_chave);
  end loop;

  for v_exp_id in
    select c.id
      from privado.pagamento_cobranca c
     where c.cobranca_estado = 'aguardando_pix'
       and (c.posicao_id = new.posicao_id or c.favorecido_profissional_id = new.favorecido_profissional_id)
       and not privado.reserva_pagamento_ativa(
         c.id, c.cobranca_estado, c.provedor_cobranca_id,
         c.reserva_ate, c.reserva_limite_em, v_agora
       )
     order by c.id
  loop
    perform privado.soltar_reserva_vencida(v_exp_id, 'troca_apos_teto');
  end loop;

  if exists (
    select from public.posicao p
     where p.profissional_id = new.favorecido_profissional_id and p.estado in ('confirmada','cumprida')
       and tstzrange(p.inicio_em,p.fim_em) && tstzrange(new.turno_inicio_em,new.turno_fim_em)
  ) then
    raise exception 'horário já ocupado' using errcode = '23P01';
  end if;
  return new;
end $$;

create or replace function privado.varrer_reservas_pagamento_vencidas()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_prof uuid;
  v_exp_id uuid;
  v_expiradas integer := 0;
begin
  select c.favorecido_profissional_id
    into v_prof
    from privado.pagamento_cobranca c
   where c.cobranca_estado = 'aguardando_pix'
     and not privado.reserva_pagamento_ativa(
       c.id, c.cobranca_estado, c.provedor_cobranca_id,
       c.reserva_ate, c.reserva_limite_em, v_agora
     )
   order by c.reserva_limite_em, c.id
   limit 1;

  if v_prof is null then
    return 0;
  end if;

  -- Ordem do #750: trava apenas esta agenda, depois cobranças em ordem crescente de id.
  perform privado.travar_agenda_pagamento(v_prof);

  for v_exp_id in
    select c.id
      from privado.pagamento_cobranca c
     where c.favorecido_profissional_id = v_prof
       and c.cobranca_estado = 'aguardando_pix'
       and not privado.reserva_pagamento_ativa(
         c.id, c.cobranca_estado, c.provedor_cobranca_id,
         c.reserva_ate, c.reserva_limite_em, v_agora
       )
     order by c.id
  loop
    if privado.soltar_reserva_vencida(v_exp_id, 'varredura_apos_teto') then
      v_expiradas := v_expiradas + 1;
    end if;
  end loop;

  return v_expiradas;
end $$;

-- ── 6. Marca e instante de início da consulta no banco (`pagamento_reconciliacao`) ──
alter table privado.pagamento_reconciliacao
  add column consulta_iniciada_em timestamptz,
  add column consulta_marca uuid,
  add column alerta_nao_recebido_teto_emitido boolean not null default false,
  add constraint pagamento_reconciliacao_marca_coerente check (
    (consulta_marca is null) = (consulta_iniciada_em is null)
  );

comment on column privado.pagamento_reconciliacao.consulta_iniciada_em is
  'Instante gravado pelo relógio do banco na T1 (listar_cobrancas_para_reconciliacao). Nunca vem da Edge Function.';
comment on column privado.pagamento_reconciliacao.consulta_marca is
  'Marca única da reserva da consulta gravada na T1 e conferida na T2; marca vencida nunca solta a reserva.';
comment on column privado.pagamento_reconciliacao.alerta_nao_recebido_teto_emitido is
  'Garante que status_nao_recebido_apos_prazo seja emitido no máximo 1 vez por cobrança durante a espera até o teto.';

-- Regra única da marca (conferida sob a trava de pagamento_reconciliacao):
-- só a T2 com a marca ATUAL pode mexer na linha da conferência.
-- Aviso (p_aviso_id not null), marca vencida, trocada ou nula nunca alteram uma consulta em andamento.
create or replace function privado.pode_atualizar_reconciliacao(
  p_rec privado.pagamento_reconciliacao,
  p_aviso_id bigint,
  p_consulta_marca uuid
)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select p_aviso_id is null
    and (
      case
        when p_rec.consulta_marca is not null
          then p_consulta_marca is not null and p_rec.consulta_marca = p_consulta_marca
        else
          p_consulta_marca is null
      end
    )
$$;

-- Único lugar que calcula a próxima consulta de reconciliação (sem minuto fixo):
-- - Enquanto `aguardando_pix` e `agora < reserva_ate`: no MÁXIMO `reserva_ate`, por qualquer motivo
--   (inclusive falhas do provedor — nunca pula a janela da consulta final).
-- - Enquanto `aguardando_pix` em `[reserva_ate, reserva_limite_em)`: nova tentativa em ~1 min até o teto.
-- - Para `expirada` (pós-soltura): etapas a partir da soltura (`reserva_ate`), ou backoff 2/10/30m/1h em falha.
create or replace function privado.calcular_proxima_consulta_reconciliacao(
  p_cobranca_estado text,
  p_reserva_ate timestamptz,
  p_reserva_limite_em timestamptz,
  p_agora timestamptz,
  p_etapa integer,
  p_falhas_seguidas integer,
  p_eh_falha boolean
)
returns timestamptz
language plpgsql
stable
set search_path = ''
as $$
declare
  v_espera interval;
begin
  if p_eh_falha then
    v_espera := case p_falhas_seguidas
      when 1 then interval '2 minutes'
      when 2 then interval '10 minutes'
      when 3 then interval '30 minutes'
      else interval '1 hour'
    end;
  end if;

  if p_cobranca_estado = 'aguardando_pix' then
    if p_agora < p_reserva_ate then
      if p_eh_falha then
        return least(p_agora + v_espera, p_reserva_ate);
      end if;
      return p_reserva_ate;
    end if;
    return least(p_agora + interval '1 minute', p_reserva_limite_em);
  end if;

  if p_eh_falha then
    return p_agora + v_espera;
  end if;

  return greatest(p_agora, privado.proxima_etapa_reconciliacao(p_reserva_ate, p_etapa));
end $$;

-- ── 7. T1: `listar_cobrancas_para_reconciliacao` (prioridade consulta final + marca no banco) ──
drop function privado.listar_cobrancas_para_reconciliacao(integer, interval);

create function privado.listar_cobrancas_para_reconciliacao(
  p_limite integer default 10,
  p_janela_antes interval default interval '3 minutes'
)
returns table (
  cobranca_id uuid,
  provedor_cobranca_id text,
  referencia_externa text,
  pix_expira_em timestamptz,
  valor_total_centavos bigint,
  repasse_centavos bigint,
  carteira_destino_id text,
  conta_emissora_id text,
  etapa integer,
  consulta_marca uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_lim integer := least(greatest(coalesce(p_limite, 10), 1), 50);
  v_falhas_prov integer := 0;
  v_retornados integer := 0;
  v_cand record;
  v_rec privado.pagamento_reconciliacao;
  v_cob_estado_atual text;
  v_cob_prov_atual text;
  v_cob_emissora_atual text;
  v_cob_rec_gravado boolean;
  v_cob_possivel_post boolean;
  v_marca uuid;
begin
  perform 1 from privado.pagamento_configuracao where id and processamento_ativo for share;
  if not found then
    return;
  end if;

  select coalesce(e.falhas_provedor, 0) into v_falhas_prov
    from privado.pagamento_reconciliacao_estado e
   where e.id;
  if v_falhas_prov >= 3 then
    v_lim := 1;
  end if;

  for v_cand in
    select c.id as cob_id,
           c.provedor_cobranca_id as cob_prov_id,
           coalesce(p.referencia_externa, c.id::text) as cob_ref,
           c.pix_expira_em as cob_expira,
           c.reserva_ate as cob_reserva_ate,
           c.reserva_limite_em as cob_reserva_limite,
           c.cobranca_estado as cob_estado,
           q.valor_total_centavos as cob_valor,
           q.repasse_centavos as cob_repasse,
           coalesce(p.carteira_destino_id, c.conta_recebedora_id) as cob_carteira,
           c.conta_emissora_id as cob_emissora,
           (
             c.cobranca_estado = 'aguardando_pix'
             and c.reserva_ate <= v_agora
             and v_agora < c.reserva_limite_em
           ) as eh_consulta_final
      from privado.pagamento_cobranca c
      join privado.pagamento_cotacao q on q.id = c.cotacao_id
      left join privado.pagamento_pedido_cobranca p on p.cobranca_id = c.id
      left join privado.pagamento_reconciliacao r on r.cobranca_id = c.id
     where (r.encerrada_em is null)
       and (r.reservada_ate is null or r.reservada_ate <= v_agora)
       and c.cobranca_estado in ('aguardando_pix', 'expirada', 'revisao_manual')
       -- Apenas cobranças com evidência real de envio ou possível POST (nunca apenas o rótulo revisao_manual).
       -- Prova de zero POST ('recusado', 'pendente' ou 'nao_enviado_limite_tentativas') SEMPRE prevalece
       -- sobre qualquer outro indício, inclusive provedor_cobranca_id ou envio_iniciado_em.
       and not exists (
         select 1 from privado.pagamento_pedido_cobranca p_zero
          where p_zero.cobranca_id = c.id
            and (
              p_zero.estado in ('recusado', 'pendente')
              or coalesce(p_zero.ultimo_motivo, '') = 'nao_enviado_limite_tentativas'
            )
       )
       and (
         c.provedor_cobranca_id is not null
         or p.estado in ('enviando', 'incerto', 'confirmado')
         or (
           p.estado = 'revisao_manual'
           and p.envio_iniciado_em is not null
         )
       )
       and (
         -- (A) Consulta final (prioridade máxima): aguardando_pix entre reserva_ate e reserva_limite_em.
         (
           c.cobranca_estado = 'aguardando_pix'
           and c.reserva_ate <= v_agora
           and v_agora < c.reserva_limite_em
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
         )
         -- (B) Consulta pré-prazo (antes de reserva_ate, perto de pix_expira_em).
         or (
           c.cobranca_estado = 'aguardando_pix'
           and v_agora < c.reserva_ate
           and c.pix_expira_em <= v_agora + p_janela_antes
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
           and (r.ultima_consulta_em is null or r.ultima_consulta_em <= v_agora - interval '1 minute')
         )
         -- (C) Reconciliação pós-soltura (`expirada` que chegou a sair), a partir de `reserva_ate`.
         or (
           c.cobranca_estado = 'expirada'
           and c.reserva_ate <= v_agora
           and coalesce(r.proxima_consulta_em, c.reserva_ate) <= v_agora
         )
         -- (D) Decisão CPO #756: `revisao_manual` sem recebimento com evidência de possível POST,
         --     na cadência pós-soltura vigente (somente consulta; zero nova cobrança / zero estorno).
         or (
           c.cobranca_estado = 'revisao_manual'
           and not c.recebimento_gravado
           and c.reserva_ate <= v_agora
           and coalesce(r.proxima_consulta_em, c.reserva_ate) <= v_agora
         )
       )
     order by
       case
         when c.cobranca_estado = 'aguardando_pix'
              and c.reserva_ate <= v_agora
              and v_agora < c.reserva_limite_em
           then 0
         else 1
       end asc,
       case
         when c.cobranca_estado = 'aguardando_pix'
              and c.reserva_ate <= v_agora
              and v_agora < c.reserva_limite_em
           then c.reserva_limite_em
         else coalesce(r.proxima_consulta_em, case when c.reserva_ate <= v_agora then c.reserva_ate else c.pix_expira_em end)
       end asc,
       c.id asc
  loop
    exit when v_retornados >= v_lim;

    insert into privado.pagamento_reconciliacao (cobranca_id, etapa, proxima_consulta_em, atualizado_em)
    values (
      v_cand.cob_id,
      0,
      case
        when v_cand.eh_consulta_final then v_agora
        when v_cand.cob_reserva_ate <= v_agora then v_cand.cob_reserva_ate
        else v_agora
      end,
      v_agora
    )
    on conflict on constraint pagamento_reconciliacao_pkey do nothing;

    select r.* into v_rec
      from privado.pagamento_reconciliacao r
     where r.cobranca_id = v_cand.cob_id
       for update skip locked;
    if not found then continue; end if;

    select c.cobranca_estado, c.provedor_cobranca_id, c.conta_emissora_id, c.recebimento_gravado,
           (
             not exists (
               select 1 from privado.pagamento_pedido_cobranca p_zero
                where p_zero.cobranca_id = c.id
                  and (
                    p_zero.estado in ('recusado', 'pendente')
                    or coalesce(p_zero.ultimo_motivo, '') = 'nao_enviado_limite_tentativas'
                  )
             )
             and (
               c.provedor_cobranca_id is not null
               or exists (
                 select 1 from privado.pagamento_pedido_cobranca p2
                  where p2.cobranca_id = c.id
                    and (
                      p2.estado in ('enviando', 'incerto', 'confirmado')
                      or (
                        p2.estado = 'revisao_manual'
                        and p2.envio_iniciado_em is not null
                      )
                    )
               )
             )
           )
      into v_cob_estado_atual, v_cob_prov_atual, v_cob_emissora_atual, v_cob_rec_gravado, v_cob_possivel_post
      from privado.pagamento_cobranca c
     where c.id = v_cand.cob_id;

    if v_rec.encerrada_em is not null
       or (v_rec.reservada_ate is not null and v_rec.reservada_ate > v_agora)
       or (v_rec.proxima_consulta_em is not null and v_rec.proxima_consulta_em > v_agora)
       or (not v_cand.eh_consulta_final and v_cand.cob_reserva_ate > v_agora and v_rec.ultima_consulta_em is not null and v_rec.ultima_consulta_em > v_agora - interval '1 minute')
       or v_cob_estado_atual is null
       or v_cob_estado_atual not in ('aguardando_pix', 'expirada', 'revisao_manual')
       or not coalesce(v_cob_possivel_post, false)
       or (v_cob_estado_atual = 'revisao_manual' and coalesce(v_cob_rec_gravado, true)) then
      continue;
    end if;

    v_marca := gen_random_uuid();

    update privado.pagamento_reconciliacao r
       set reservada_ate = v_agora + interval '60 seconds',
           consulta_iniciada_em = v_agora,
           consulta_marca = v_marca,
           atualizado_em = v_agora
     where r.cobranca_id = v_cand.cob_id;

    cobranca_id := v_cand.cob_id;
    provedor_cobranca_id := v_cob_prov_atual;
    referencia_externa := v_cand.cob_ref;
    pix_expira_em := v_cand.cob_expira;
    valor_total_centavos := v_cand.cob_valor;
    repasse_centavos := v_cand.cob_repasse;
    carteira_destino_id := v_cand.cob_carteira;
    conta_emissora_id := v_cob_emissora_atual;
    etapa := v_rec.etapa;
    consulta_marca := v_marca;
    v_retornados := v_retornados + 1;
    return next;
  end loop;
end $$;

-- ── 8. T2: `aplicar_consulta_cobranca_pagamento` com `p_consulta_marca` e regras do PR-09e ──
drop function privado.aplicar_consulta_cobranca_pagamento(
  bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
  text, timestamptz, date, boolean, boolean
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
  p_consulta_marca uuid default null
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
  v_prof_id uuid;
  v_contratante_id uuid;
  v_prof_uid uuid;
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
begin
  if p_status_provedor is null or p_status_provedor not in (
    'RECEIVED', 'CONFIRMED', 'PENDING', 'OVERDUE', 'DESCONHECIDO',
    'ESTORNO_OU_DISPUTA', 'REMOVIDA', 'DIVERGENTE', 'DUPLICADA',
    'NAO_ENCONTRADA', 'CONSULTA_FALHOU'
  ) then
    perform public.erro(422, 'status_provedor_invalido');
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
    v_motivo := case
      when lower(btrim(p_motivo)) in (
        'received', 'recebida_removida', 'removida', 'pending', 'overdue',
        'confirmed', 'desconhecido', 'splits_divergentes', 'billing_type_divergente',
        'credencial_recusada', 'id_invalido', 'referencia_invalida',
        'aviso_sem_identificador', 'nao_encontrada_no_provedor',
        'nao_encontrada_reconciliacao', 'duplicada_reconciliacao',
        'emissora_divergente_reconciliacao', 'pago_apos_expirada',
        'pago_apos_prazo', 'consulta_falhou', 'tempo', 'rede', 'resposta',
        'indisponivel', 'refunded', 'refund_requested', 'refund_in_progress',
        'chargeback_requested', 'chargeback_dispute',
        'awaiting_chargeback_reversal', 'dunning_requested', 'dunning_received',
        'codigo_provedor_desconhecido'
      ) then lower(btrim(p_motivo))
      else 'codigo_provedor_desconhecido'
    end;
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

  -- 1º na ordem de travas: recusa de credencial (401/403) para novos envios (`ativo = false`)
  -- e emite alerta operacional, sem desligar o armazenamento de avisos nem perder o aviso atual.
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

  -- Falha do provedor em aviso (401/403, 429, 5xx, rede/tempo) ou D1 incompatível: NÃO gasta `tentativas` do aviso.
  if p_status_provedor = 'CONSULTA_FALHOU'
     and p_aviso_id is not null
     and (v_eh_falha_provedor or v_motivo = 'emissora_divergente_reconciliacao') then
    select * into v_proc from privado.pagamento_aviso_processamento where aviso_id = p_aviso_id for update;
    if found and v_proc.estado not in ('aplicado', 'ignorado', 'falhou') then
      if v_motivo = 'emissora_divergente_reconciliacao' then
        -- D1 é falha de configuração, não de provedor: mantém retry sem incrementar falhas_provedor
        -- do aviso nem do disjuntor global, e deduplica o alerta em janela concorrente-segura de 1h.
        update privado.pagamento_aviso_processamento
           set estado = 'pendente',
               proxima_tentativa_em = v_agora + interval '15 minutes',
               cobranca_id = coalesce(cobranca_id, v_cob_id),
               ultimo_motivo = 'emissora_divergente_reconciliacao',
               atualizado_em = v_agora
         where aviso_id = p_aviso_id;

        perform privado.registrar_alerta_em_janela(
          'aplicar_avisos',
          'vinculo_emissora_ausente_ou_divergente',
          jsonb_build_object('cobranca_id', v_cob_id, 'motivo', 'emissora_divergente_reconciliacao'),
          interval '1 hour'
        );

        return 'reagendado_falha_provedor';
      end if;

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

      if v_eh_falha_provedor or v_motivo is null then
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
      -- Reconciliação / consulta final:
      -- Se estiver em consulta final (`aguardando_pix` entre `reserva_ate` e `reserva_limite_em`),
      -- espera curta (~1 min) até o teto; fora disso, espera crescente (2, 10, 30 min, 1 h).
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

      -- Regra única da marca: resposta atrasada ou sem marca não apaga consulta nova em andamento.
      if not privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        return 'marca_consulta_vencida';
      end if;

      v_novas_falhas := case
        when v_motivo = 'emissora_divergente_reconciliacao' then v_rec.falhas_seguidas
        else v_rec.falhas_seguidas + 1
      end;

      -- Teto de idade vigente (reserva_ate + 72 h) para revisao_manual com falha persistente:
      -- encerra a reconciliação com alerta para tratamento humano, sem alterar cobranca_estado
      -- nem bloquear webhook/atendimento posterior.
      if v_cob_estado_mvcc = 'revisao_manual'
         and v_agora >= v_cob_res_ate_mvcc + interval '72 hours' then
        update privado.pagamento_reconciliacao
           set falhas_seguidas = v_novas_falhas,
               ultima_consulta_em = v_agora,
               proxima_consulta_em = null,
               encerrada_em = v_agora,
               reservada_ate = null,
               consulta_iniciada_em = null,
               consulta_marca = null,
               atualizado_em = v_agora
         where cobranca_id = v_cob_id;

        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'reconciliacao_revisao_manual_teto_72h',
          jsonb_build_object('cobranca_id', v_cob_id, 'motivo', coalesce(v_motivo, 'consulta_falhou'))
        );

        return 'reconciliacao_encerrada_teto';
      end if;

      v_proxima_rec := privado.calcular_proxima_consulta_reconciliacao(
        v_cob_estado_mvcc,
        v_cob_res_ate_mvcc,
        v_cob_res_lim_mvcc,
        v_agora,
        v_rec.etapa,
        v_novas_falhas,
        true
      );
      if v_cob_estado_mvcc = 'revisao_manual' then
        v_proxima_rec := least(v_proxima_rec, v_cob_res_ate_mvcc + interval '72 hours');
      end if;

      update privado.pagamento_reconciliacao
         set falhas_seguidas = v_novas_falhas,
             ultima_consulta_em = v_agora,
             proxima_consulta_em = v_proxima_rec,
             reservada_ate = null,
             consulta_iniciada_em = null,
             consulta_marca = null,
             atualizado_em = v_agora
       where cobranca_id = v_cob_id;

      if v_motivo = 'emissora_divergente_reconciliacao' then
        perform privado.registrar_alerta_em_janela(
          'aplicar_avisos',
          'vinculo_emissora_ausente_ou_divergente',
          jsonb_build_object('cobranca_id', v_cob_id, 'motivo', 'emissora_divergente_reconciliacao'),
          interval '1 hour'
        );
      elsif v_eh_falha_provedor or v_motivo is null then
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
    end if;
    return 'consulta_falhou';
  end if;

  -- Ordem canônica de travas (briefing aprovado 2026-12-21):
  -- agenda -> usuario (order by id) -> pagamento_cobranca -> pagamento_pedido_cobranca ->
  -- aviso_processamento -> pagamento_reconciliacao -> pagamento_reconciliacao_estado.
  select c.favorecido_profissional_id, q.contratante_id, pr.usuario_id
    into strict v_prof_id, v_contratante_id, v_prof_uid
    from privado.pagamento_cobranca c
    join privado.pagamento_cotacao q on q.id = c.cotacao_id
    join public.profissional pr on pr.id = c.favorecido_profissional_id
   where c.id = v_cob_id;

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

  -- Relógio reavaliado somente depois de adquirir as travas.
  v_agora := privado.agora();

  select * into strict v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  select * into v_ped
    from privado.pagamento_pedido_cobranca
   where cobranca_id = v_cob_id
     for update;

  if p_aviso_id is not null then
    select * into v_proc
      from privado.pagamento_aviso_processamento
     where aviso_id = p_aviso_id
       for update;
    if found and v_proc.estado in ('aplicado', 'ignorado') then
      return 'ja_processado';
    end if;
  end if;

  -- PENDING, OVERDUE ou NAO_ENCONTRADA:
  -- Aviso (p_aviso_id not null) NUNCA solta a reserva.
  -- Consulta final (p_aviso_id null, cobrança aguardando_pix) só solta se a marca bater com T1,
  -- `consulta_iniciada_em >= reserva_ate` (gravada no banco) e status for PENDING/OVERDUE
  -- (ou NAO_ENCONTRADA para pedido `incerto` sem `provedor_cobranca_id`).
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

      -- Regra única da marca: só T2 com a marca atual pode mexer na linha da conferência.
      if not privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        v_resultado := 'marca_consulta_vencida';
      elsif v_c.cobranca_estado = 'aguardando_pix' then
        v_marca_valida := (
          p_consulta_marca is not null
          and v_rec.consulta_marca = p_consulta_marca
          and v_rec.consulta_iniciada_em is not null
        );
        v_ref_esperada := coalesce(v_ped.referencia_externa, v_c.id::text);
        v_pode_soltar_nao_paga := (
          v_marca_valida
          and v_rec.consulta_iniciada_em >= v_c.reserva_ate
          and not v_c.recebimento_gravado
          and (
            (
              p_status_provedor in ('PENDING', 'OVERDUE')
              and nullif(btrim(p_conta_emissora_id), '') is not null
              and (v_c.conta_emissora_id is null or p_conta_emissora_id = v_c.conta_emissora_id)
              and nullif(btrim(p_recurso_id), '') is not null
              and (v_c.provedor_cobranca_id is null or p_recurso_id = v_c.provedor_cobranca_id)
              and nullif(btrim(p_referencia_externa), '') is not null
              and p_referencia_externa = v_ref_esperada
            )
            or (
              p_status_provedor = 'NAO_ENCONTRADA'
              and v_c.provedor_cobranca_id is null
              and v_ped.id is not null
              and v_ped.estado = 'incerto'
              and nullif(btrim(p_conta_emissora_id), '') is not null
              and v_c.conta_emissora_id is not null
              and p_conta_emissora_id = v_c.conta_emissora_id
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
          -- Consulta iniciada antes de reserva_ate nunca solta: marca outra em reserva_ate (ou agora se já passou).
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

  -- CONFIRMED ou DESCONHECIDO: não é dinheiro recebido e NUNCA solta antes de `reserva_limite_em`.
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
        -- Segura a reserva até o teto; antes de pix_expira_em sem alerta; depois alerta 1x por cobrança e retenta em ~1 min.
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
    if p_status_provedor = 'REMOVIDA' then
      v_ref_esperada := coalesce(v_ped.referencia_externa, v_c.id::text);
      v_identidade_ok :=
        nullif(btrim(p_conta_emissora_id), '') is not null
        and nullif(btrim(p_recurso_id), '') is not null
        and p_referencia_externa = v_ref_esperada
        and (v_c.conta_emissora_id is null or p_conta_emissora_id = v_c.conta_emissora_id)
        and (v_c.provedor_cobranca_id is null or p_recurso_id = v_c.provedor_cobranca_id);

      -- Sem identidade válida (carteira/recurso/referência), não executa UPDATE algum na cobrança nem encerra acompanhamento.
      if not coalesce(v_identidade_ok, false) then
        select * into v_rec
          from privado.pagamento_reconciliacao
         where cobranca_id = v_c.id
           for update;
        if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
          if v_agora >= v_c.reserva_ate + interval '72 hours' then
            update privado.pagamento_reconciliacao
               set ultima_consulta_em = v_agora,
                   proxima_consulta_em = null,
                   reservada_ate = null,
                   consulta_iniciada_em = null,
                   consulta_marca = null,
                   encerrada_em = v_agora,
                   atualizado_em = v_agora
             where cobranca_id = v_c.id;
            perform privado.registrar_falha_execucao(
              'aplicar_avisos',
              'reconciliacao_revisao_manual_teto_72h',
              jsonb_build_object('cobranca_id', v_c.id, 'motivo', 'removida_sem_identidade_teto')
            );
            if p_aviso_id is not null then
              update privado.pagamento_aviso_processamento
                 set estado = 'aplicado',
                     cobranca_id = v_c.id,
                     ultimo_motivo = 'removida_sem_identidade_teto',
                     aplicado_em = v_agora,
                     atualizado_em = v_agora
               where aviso_id = p_aviso_id;
            end if;
            return 'reconciliacao_encerrada_teto';
          else
            v_proxima_rec := case
              when v_rec.etapa < 5 then
                least(
                  v_c.reserva_ate + interval '72 hours',
                  greatest(
                    v_agora + interval '1 minute',
                    privado.proxima_etapa_reconciliacao(v_c.reserva_ate, v_rec.etapa)
                  )
                )
              else
                least(v_agora + interval '1 hour', v_c.reserva_ate + interval '72 hours')
            end;
            update privado.pagamento_reconciliacao
               set etapa = least(v_rec.etapa + 1, 5),
                   ultima_consulta_em = v_agora,
                   proxima_consulta_em = v_proxima_rec,
                   reservada_ate = null,
                   consulta_iniciada_em = null,
                   consulta_marca = null,
                   atualizado_em = v_agora
             where cobranca_id = v_c.id;
          end if;
        end if;
        perform privado.registrar_falha_execucao(
          'aplicar_avisos',
          'cobranca_revisao_manual',
          jsonb_build_object('cobranca_id', v_c.id, 'motivo', 'removida_sem_identidade')
        );
        if p_aviso_id is not null then
          update privado.pagamento_aviso_processamento
             set estado = 'aplicado',
                 cobranca_id = v_c.id,
                 ultimo_motivo = 'removida_sem_identidade',
                 aplicado_em = v_agora,
                 atualizado_em = v_agora
           where aviso_id = p_aviso_id;
        end if;
        return 'identidade_divergente';
      end if;
    end if;

    if v_c.cobranca_estado in ('aguardando_pix', 'expirada', 'falha_fechada_conciliacao') then
      update privado.pagamento_cobranca
         set cobranca_estado = 'revisao_manual',
             conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
             provedor_cobranca_id = coalesce(provedor_cobranca_id, p_recurso_id),
             numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
       where id = v_c.id;
    end if;

    if p_status_provedor = 'REMOVIDA' then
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
    elsif p_status_provedor in ('ESTORNO_OU_DISPUTA', 'DIVERGENTE', 'DUPLICADA')
          and v_c.cobranca_estado = 'revisao_manual'
          and not v_c.recebimento_gravado then
      -- Na reconciliação periódica de revisao_manual sem recebimento, DUPLICADA, DIVERGENTE e
      -- ESTORNO_OU_DISPUTA respeitam a cadência e encerram no teto de 72h com marca vigente e alerta,
      -- sem registrar dinheiro, sem novo POST, sem estorno automático e sem inferir remoção.
      select * into v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;
      if found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        if v_agora >= v_c.reserva_ate + interval '72 hours' then
          update privado.pagamento_reconciliacao
             set ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'reconciliacao_revisao_manual_teto_72h',
            jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(v_motivo, lower(p_status_provedor)))
          );
          if p_aviso_id is not null then
            update privado.pagamento_aviso_processamento
               set estado = 'aplicado',
                   cobranca_id = v_c.id,
                   ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
                   aplicado_em = v_agora,
                   atualizado_em = v_agora
             where aviso_id = p_aviso_id;
          end if;
          return 'reconciliacao_encerrada_teto';
        else
          v_proxima_rec := case
            when v_rec.etapa < 5 then
              least(
                v_c.reserva_ate + interval '72 hours',
                greatest(
                  v_agora + interval '1 minute',
                  privado.proxima_etapa_reconciliacao(v_c.reserva_ate, v_rec.etapa)
                )
              )
            else
              least(v_agora + interval '1 hour', v_c.reserva_ate + interval '72 hours')
          end;
          update privado.pagamento_reconciliacao
             set etapa = least(v_rec.etapa + 1, 5),
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
        end if;
      end if;
    end if;

    perform privado.registrar_falha_execucao(
      'aplicar_avisos',
      'cobranca_revisao_manual',
      jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(v_motivo, lower(p_status_provedor)))
    );

    if p_aviso_id is not null then
      update privado.pagamento_aviso_processamento
         set estado = 'aplicado',
             cobranca_id = v_c.id,
             ultimo_motivo = coalesce(v_motivo, lower(p_status_provedor)),
             aplicado_em = v_agora,
             atualizado_em = v_agora
       where aviso_id = p_aviso_id;
    end if;
    v_resultado := 'revisao_manual';

  else
    -- p_status_provedor = 'RECEIVED'
    v_carteira_esperada := v_c.conta_recebedora_id;
    v_ref_esperada := coalesce(v_ped.referencia_externa, v_c.id::text);

    v_identidade_ok :=
      nullif(btrim(p_conta_emissora_id), '') is not null
      and nullif(btrim(p_recurso_id), '') is not null
      and p_referencia_externa = v_ref_esperada
      and (v_c.conta_emissora_id is null or p_conta_emissora_id = v_c.conta_emissora_id)
      and (v_c.provedor_cobranca_id is null or p_recurso_id = v_c.provedor_cobranca_id);

    if p_valor_centavos is distinct from v_q.valor_total_centavos
       or (v_c.conta_emissora_id is not null and p_conta_emissora_id is distinct from v_c.conta_emissora_id)
       or (p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '')
       or (p_recurso_id is null or btrim(p_recurso_id) = '')
       or (v_c.provedor_cobranca_id is not null and p_recurso_id is distinct from v_c.provedor_cobranca_id)
       or (p_referencia_externa is distinct from v_ref_esperada)
       or (v_ped.id is not null and v_ped.carteira_destino_id is distinct from v_carteira_esperada)
       or (p_split_carteira_id is distinct from v_carteira_esperada)
       or (p_split_valor_centavos is distinct from v_q.repasse_centavos) then
      v_divergente := true;
    end if;

    if v_divergente then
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
      -- Só atualiza pagamento_reconciliacao se a marca for a atual (aviso ou marca vencida não apaga consulta em voo).
      -- Se a identidade não for válida, preserva o acompanhamento até confirmação, remoção ou teto de 72h.
      select * into v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;
      if v_identidade_ok then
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
      elsif found and privado.pode_atualizar_reconciliacao(v_rec, p_aviso_id, p_consulta_marca) then
        if v_agora >= v_c.reserva_ate + interval '72 hours' then
          update privado.pagamento_reconciliacao
             set ultima_consulta_em = v_agora,
                 proxima_consulta_em = null,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          perform privado.registrar_falha_execucao(
            'aplicar_avisos',
            'reconciliacao_revisao_manual_teto_72h',
            jsonb_build_object('cobranca_id', v_c.id, 'motivo', 'divergente_sem_identidade_teto')
          );
        else
          v_proxima_rec := case
            when v_rec.etapa < 5 then
              least(
                v_c.reserva_ate + interval '72 hours',
                greatest(
                  v_agora + interval '1 minute',
                  privado.proxima_etapa_reconciliacao(v_c.reserva_ate, v_rec.etapa)
                )
              )
            else
              least(v_agora + interval '1 hour', v_c.reserva_ate + interval '72 hours')
          end;
          update privado.pagamento_reconciliacao
             set etapa = least(v_rec.etapa + 1, 5),
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 consulta_iniciada_em = null,
                 consulta_marca = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
        end if;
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

    -- Ajuste 7: pago depois de pix_expira_em continua em revisao_manual com recebimento gravado (PR-09c confirma).
    elsif v_agora > v_c.pix_expira_em then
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
      v_resultado := 'revisao_apos_prazo';

    else
      update privado.pagamento_cobranca
         set cobranca_estado = 'recebida',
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

      v_resultado := 'recebida';
    end if;
  end if;

  update privado.pagamento_reconciliacao_estado
     set falhas_provedor = 0,
         alerta_episodio_emitido = false,
         atualizado_em = v_agora
   where id and (falhas_provedor > 0 or alerta_episodio_emitido);

  return v_resultado;
end $$;

create or replace function privado.registrar_alerta_em_janela(
  p_origem   text,
  p_codigo   text,
  p_detalhes jsonb default null,
  p_janela   interval default interval '1 hour'
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora  timestamptz := privado.agora();
  v_emitiu integer := 0;
begin
  if p_codigo is null or p_codigo !~ '^[a-z0-9_]{1,60}$' then
    raise exception 'codigo_de_alerta_invalido' using errcode = '22023';
  end if;

  -- Controle concorrente-seguro reusando privado.alerta_emitido (no máximo 1 emissão por janela).
  with tentativa as (
    insert into privado.alerta_emitido (codigo, ultimo_em, suprimidos)
    values (p_codigo, v_agora, 0)
    on conflict (codigo) do update
      set ultimo_em = v_agora,
          suprimidos = 0
      where privado.alerta_emitido.ultimo_em <= v_agora - p_janela
    returning 1
  )
  select count(*)::int into v_emitiu from tentativa;

  if v_emitiu = 1 then
    perform privado.registrar_falha_execucao(p_origem, p_codigo, p_detalhes);
    return true;
  end if;

  update privado.alerta_emitido
     set suprimidos = suprimidos + 1
   where codigo = p_codigo;
  return false;
end $$;

revoke all on function
  privado.registrar_alerta_em_janela(text, text, jsonb, interval),
  privado.cobranca_saiu_para_provedor(uuid, text),
  privado.reserva_pagamento_ativa(uuid, text, text, timestamptz, timestamptz, timestamptz),
  privado.soltar_reserva_vencida(uuid, text),
  privado.pode_atualizar_reconciliacao(privado.pagamento_reconciliacao, bigint, uuid),
  privado.calcular_proxima_consulta_reconciliacao(text, timestamptz, timestamptz, timestamptz, integer, integer, boolean),
  privado.listar_cobrancas_para_reconciliacao(integer, interval),
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean, uuid
  )
from public, anon, authenticated;

grant execute on function
  privado.registrar_alerta_em_janela(text, text, jsonb, interval),
  privado.listar_cobrancas_para_reconciliacao(integer, interval),
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean, uuid
  )
to service_role;
