-- PR-08a: pedido de cobrança pela fila de saída (outbox), desligado por padrão.
--
-- Ordem única de travas (compatível com #750):
--   pagamento_configuracao -> agenda (só quem já a toma) -> usuario (order by id)
--   -> pagamento_cobranca (order by id) -> pagamento_pedido_cobranca
--
-- Garantias:
-- 1. Intenção e parâmetros gravados e confirmados ANTES de qualquer chamada externa.
-- 2. Repetição com os mesmos parâmetros devolve o mesmo pedido; parâmetros divergentes são recusados.
-- 3. No máximo UM envio de criação (pendente -> enviando é confirmado imediatamente antes do POST,
--    um pedido por vez, reconferindo estado, contas ativas/reais, pagamento ligado e >= 3 min de prazo).
--    Resultado incerto só consulta em +15 s, +45 s e +120 s; sem resposta, revisao_manual.
-- 4. Recusa definitiva (400/422, ou 401/403 com pausa global) só libera a cobrança para
--    `expirada` após confirmação por consulta de que nada foi criado no provedor, e nunca
--    sobrescreve uma cobrança cujo estado já foi alterado por outra transação.
-- 5. Mudança durante o envio (suspensão ou vencimento com POST em curso): grava referência do
--    provedor, não devolve para aguardando_pix, não entrega Pix e mantém/move para revisao_manual
--    com alerta (cancelamento no provedor fica para outro PR).
-- 6. Varredura periódica de reservas vencidas toma no máximo UMA agenda por transação, na
--    ordem de travas do #750, e nunca expira cobrança com envio em andamento ou incerto.
-- 7. Valores sempre da cotação gravada (taxa configurável, nunca fixa); conta demo nunca cobra.

comment on column privado.pagamento_cobranca.cobranca_estado is
  'Estado da cobrança. Aqui `expirada` significa reserva encerrada sem pagamento (por vencimento do prazo, recusa definitiva do provedor antes da criação ou desistência antes do envio); o motivo real fica registrado em privado.pagamento_pedido_cobranca.';

create table privado.pagamento_pedido_cobranca (
  id uuid primary key default gen_random_uuid(),
  cobranca_id uuid not null unique references privado.pagamento_cobranca(id),
  referencia_externa text not null unique,
  cliente_externo_id text not null,
  carteira_destino_id text not null,
  vencimento date not null,
  valor_total_centavos bigint not null,
  repasse_centavos bigint not null,
  estado text not null default 'pendente',
  envio_iniciado_em timestamptz,
  tentativas_consulta integer not null default 0,
  proxima_consulta_em timestamptz,
  ultimo_http integer,
  ultimo_motivo text,
  criado_em timestamptz not null default privado.agora(),
  atualizado_em timestamptz not null default privado.agora(),
  constraint pagamento_pedido_ids_validos check (
    referencia_externa ~ '^[A-Za-z0-9_-]{1,64}$'
    and cliente_externo_id ~ '^[A-Za-z0-9_-]{1,64}$'
    and carteira_destino_id ~ '^[A-Za-z0-9_-]{1,64}$'
  ),
  constraint pagamento_pedido_valores_validos check (
    valor_total_centavos > 0
    and repasse_centavos > 0
    and repasse_centavos <= valor_total_centavos
  ),
  constraint pagamento_pedido_estado_valido check (
    estado in ('pendente', 'enviando', 'confirmado', 'incerto', 'recusado', 'revisao_manual')
  ),
  constraint pagamento_pedido_tentativas_validas check (
    tentativas_consulta between 0 and 3
  ),
  constraint pagamento_pedido_motivo_sanitizado check (
    ultimo_motivo is null or ultimo_motivo ~ '^[a-z0-9_.:-]{1,120}$'
  )
);

comment on table privado.pagamento_pedido_cobranca is
  'Fila de saída (outbox) de criação de cobrança Pix. Intenção gravada antes de qualquer chamada externa; no máximo um POST por cobrança; sem dados pessoais (RN15).';

create index pagamento_pedido_pendente_idx
  on privado.pagamento_pedido_cobranca (estado, proxima_consulta_em, criado_em)
  where estado in ('pendente', 'enviando', 'incerto');

alter table privado.pagamento_pedido_cobranca enable row level security;
revoke all on privado.pagamento_pedido_cobranca from public, anon, authenticated, service_role;

-- Atualiza reservar_agenda_pagamento para não expirar cobrança com envio em andamento ou incerto.
create or replace function privado.reservar_agenda_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_chave integer;
  v_ids   uuid[];
begin
  perform 1 from public.turno where posicao_id = new.posicao_id for update;
  if found then perform public.erro(403, 'sem_permissao'); end if;

  for v_chave in
    select hashtext(new.favorecido_profissional_id::text)
    union
    select hashtext(c.favorecido_profissional_id::text)
      from privado.pagamento_cobranca c
     where c.posicao_id = new.posicao_id and c.cobranca_estado = 'aguardando_pix'
       and c.pix_expira_em <= privado.agora()
    order by 1
  loop
    perform pg_advisory_xact_lock(hashtext('frila_agenda_prof'), v_chave);
  end loop;

  -- Alinhado a 20261222123000 e privado.retirar_reserva_pagamento(): trava todas as
  -- linhas elegíveis em ordem crescente de id antes do UPDATE e reconferência de envio incerto.
  select array_agg(id order by id) into v_ids
    from (
      select c.id
        from privado.pagamento_cobranca c
       where c.cobranca_estado = 'aguardando_pix'
         and c.pix_expira_em <= privado.agora()
         and (c.posicao_id = new.posicao_id or c.favorecido_profissional_id = new.favorecido_profissional_id)
       order by c.id
         for update of c
    ) s;

  if v_ids is not null then
    update privado.pagamento_cobranca c
       set cobranca_estado = 'expirada'
     where c.id = any(v_ids)
       and c.cobranca_estado = 'aguardando_pix'
       and c.pix_expira_em <= privado.agora()
       and not exists (
         select 1 from privado.pagamento_pedido_cobranca p
          where p.cobranca_id = c.id
            and p.estado in ('enviando', 'incerto')
       );
  end if;

  if exists (
    select from public.posicao p
     where p.profissional_id = new.favorecido_profissional_id and p.estado in ('confirmada','cumprida')
       and tstzrange(p.inicio_em,p.fim_em) && tstzrange(new.turno_inicio_em,new.turno_fim_em)
  ) then
    raise exception 'horário já ocupado' using errcode = '23P01';
  end if;
  return new;
end $$;

-- 1. Registrar intenção de criação de cobrança (antes de qualquer chamada externa).
--    Ordem de travas: pagamento_configuracao -> usuario (order by id) -> pagamento_cobranca -> pagamento_pedido_cobranca.
create or replace function privado.registrar_pedido_cobranca(
  p_cobranca_id uuid,
  p_cliente_externo_id text,
  p_carteira_destino_id text,
  p_vencimento date
)
returns privado.pagamento_pedido_cobranca
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_contratante_id uuid;
  v_profissional_id uuid;
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_existente privado.pagamento_pedido_cobranca;
  v_novo privado.pagamento_pedido_cobranca;
  v_agora timestamptz := privado.agora();
begin
  if p_cobranca_id is null
     or p_cliente_externo_id is null or p_cliente_externo_id !~ '^[A-Za-z0-9_-]{1,64}$'
     or p_carteira_destino_id is null or p_carteira_destino_id !~ '^[A-Za-z0-9_-]{1,64}$'
     or p_vencimento is null then
    perform public.erro(422, 'campo_invalido');
  end if;

  -- Lê as partes sem trava (imutáveis na cotação e na cobrança).
  select q.contratante_id, q.favorecido_profissional_id
    into v_contratante_id, v_profissional_id
    from privado.pagamento_cobranca c
    join privado.pagamento_cotacao q on q.id = c.cotacao_id
   where c.id = p_cobranca_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- 1º: trava pagamento_configuracao (for share) e contas (usuario order by id for share).
  perform privado.validar_partes_pagamento(v_contratante_id, v_profissional_id);

  -- 2º: trava pagamento_cobranca.
  select * into strict v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id
     for update;

  select * into strict v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  -- 3º: trava pagamento_pedido_cobranca e reconferência com todas as travas na mão.
  select * into v_existente
    from privado.pagamento_pedido_cobranca
   where cobranca_id = p_cobranca_id
     for update;

  if found then
    if v_existente.cliente_externo_id = p_cliente_externo_id
       and v_existente.carteira_destino_id = p_carteira_destino_id
       and v_existente.vencimento = p_vencimento
       and v_existente.valor_total_centavos = v_q.valor_total_centavos
       and v_existente.repasse_centavos = v_q.repasse_centavos then
      return v_existente;
    end if;
    perform public.erro(409, 'parametros_divergentes');
  end if;

  if v_c.cobranca_estado <> 'aguardando_pix'
     or v_c.provedor <> 'asaas'
     or v_c.provedor_cobranca_id is not null
     or v_c.pix_expira_em <= v_agora then
    perform public.erro(409, 'cobranca_indisponivel');
  end if;

  if p_carteira_destino_id is distinct from v_c.conta_recebedora_id then
    perform public.erro(409, 'parametros_divergentes');
  end if;

  insert into privado.pagamento_pedido_cobranca (
    cobranca_id,
    referencia_externa,
    cliente_externo_id,
    carteira_destino_id,
    vencimento,
    valor_total_centavos,
    repasse_centavos,
    estado,
    criado_em,
    atualizado_em
  ) values (
    v_c.id,
    v_c.id::text,
    p_cliente_externo_id,
    p_carteira_destino_id,
    p_vencimento,
    v_q.valor_total_centavos,
    v_q.repasse_centavos,
    'pendente',
    v_agora,
    v_agora
  )
  returning * into v_novo;

  return v_novo;
end $$;

-- 2. Reivindicar UM pedido por vez imediatamente antes da chamada externa.
--    Ordem de travas: pagamento_configuracao -> usuario (order by id) -> pagamento_cobranca (SKIP LOCKED)
--    -> pagamento_pedido_cobranca (SKIP LOCKED).
--    Para `pendente`, reconferência obrigatória antes de `enviando`: aguardando_pix, contas ativas
--    e não demo, pagamento ligado e pelo menos 3 min até pix_expira_em. Fora disso, encerra sem POST.
create or replace function privado.reivindicar_pedidos_cobranca(
  p_limite integer default 1,
  p_conta_emissora_id text default null
)
returns table (
  pedido_id uuid,
  cobranca_id uuid,
  acao text,
  referencia_externa text,
  cliente_externo_id text,
  carteira_destino_id text,
  vencimento text,
  valor_total_centavos bigint,
  repasse_centavos bigint,
  tentativas_consulta integer,
  conta_emissora_id text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_lim integer := least(greatest(coalesce(p_limite, 1), 1), 1);
  v_retornados integer := 0;
  v_cand record;
  v_c privado.pagamento_cobranca;
  v_p privado.pagamento_pedido_cobranca;
  v_prof_uid uuid;
  v_contas_ok integer;
  v_motivo text;
begin
  -- D1 fail-closed: sem emissora provisionada explícita, zero mutação e zero reivindicação.
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    return;
  end if;

  perform 1 from privado.pagamento_configuracao where id and ativo for share;
  if not found then
    return;
  end if;

  -- Recupera envios interrompidos (crash durante HTTP) na ordem cobranca -> pedido (SKIP LOCKED).
  -- Nunca voltam a pendente; só consultam.
  for v_cand in
    select p.id as ped_id, p.cobranca_id as cob_id
      from privado.pagamento_pedido_cobranca p
     where p.estado = 'enviando'
       and p.envio_iniciado_em <= v_agora - interval '60 seconds'
     order by p.cobranca_id
  loop
    select * into v_c
      from privado.pagamento_cobranca
     where id = v_cand.cob_id
       for update skip locked;
    if not found then continue; end if;

    -- D1: antecede qualquer mutação — enviando antigo exige emissora persistida NÃO nula e igual à do caller.
    if v_c.conta_emissora_id is distinct from btrim(p_conta_emissora_id) then
      continue;
    end if;

    select * into v_p
      from privado.pagamento_pedido_cobranca
     where id = v_cand.ped_id
       and estado = 'enviando'
       and envio_iniciado_em <= v_agora - interval '60 seconds'
       for update skip locked;
    if not found then continue; end if;

    update privado.pagamento_pedido_cobranca
       set estado = 'incerto',
           proxima_consulta_em = greatest(v_agora, coalesce(envio_iniciado_em, v_agora) + interval '15 seconds'),
           ultimo_motivo = coalesce(ultimo_motivo, 'envio_interrompido'),
           atualizado_em = v_agora
     where id = v_p.id;
  end loop;

  for v_cand in
    select p.id as ped_id,
           p.cobranca_id as cob_id,
           p.estado as ped_estado,
           q.contratante_id,
           q.favorecido_profissional_id
      from privado.pagamento_pedido_cobranca p
      join privado.pagamento_cobranca c on c.id = p.cobranca_id
      join privado.pagamento_cotacao q on q.id = c.cotacao_id
     where (p.estado = 'pendente' and (p.proxima_consulta_em is null or p.proxima_consulta_em <= v_agora))
        or (p.estado = 'incerto' and p.proxima_consulta_em <= v_agora)
     order by p.criado_em, p.id
  loop
    exit when v_retornados >= v_lim;

    if v_cand.ped_estado = 'pendente' then
      -- 1º: trava usuarios em ordem estável (compatível com suspensão e registrar_pedido_cobranca).
      select pr.usuario_id into v_prof_uid
        from public.profissional pr
       where pr.id = v_cand.favorecido_profissional_id
         for key share;

      if v_prof_uid is not null then
        perform 1
          from public.usuario u
         where u.id in (v_cand.contratante_id, v_prof_uid)
         order by u.id
           for share;
      end if;

      -- 2º: trava pagamento_cobranca (SKIP LOCKED).
      select * into v_c
        from privado.pagamento_cobranca
       where id = v_cand.cob_id
         for update skip locked;
      if not found then continue; end if;

      -- 3º: trava pagamento_pedido_cobranca (SKIP LOCKED) e reconferência.
      select * into v_p
        from privado.pagamento_pedido_cobranca
       where id = v_cand.ped_id
         and estado = 'pendente'
         and (proxima_consulta_em is null or proxima_consulta_em <= v_agora)
         for update skip locked;
      if not found then continue; end if;

      -- D1: antecede recusa/expiração — nunca muta cobrança/pedido de outra emissora persistida.
      if v_c.conta_emissora_id is not null and v_c.conta_emissora_id <> btrim(p_conta_emissora_id) then
        continue;
      end if;

      -- Reconferência completa antes de liberar POST.
      select count(*) into v_contas_ok
        from public.usuario u
       where u.id in (v_cand.contratante_id, v_prof_uid)
         and u.estado = 'ativa'
         and u.demonstracao is false;

      v_motivo := null;
      if v_c.cobranca_estado <> 'aguardando_pix' or v_c.provedor_cobranca_id is not null then
        v_motivo := 'cobranca_nao_disponivel_antes_envio';
      elsif v_prof_uid is null or v_contas_ok <> 2 then
        v_motivo := 'conta_inelegivel_antes_envio';
      elsif v_c.pix_expira_em <= v_agora then
        v_motivo := 'cobranca_vencida_antes_envio';
      elsif v_c.pix_expira_em < v_agora + interval '3 minutes' then
        v_motivo := 'prazo_pix_insuficiente_antes_envio';
      end if;

      if v_motivo is not null then
        -- Nunca enviado: dispensa consulta, encerra pedido sem POST e libera cobrança se ainda aguardando_pix.
        if v_c.cobranca_estado = 'aguardando_pix' then
          update privado.pagamento_cobranca
             set cobranca_estado = 'expirada'
           where id = v_c.id;
        end if;

        update privado.pagamento_pedido_cobranca
           set estado = 'recusado',
               proxima_consulta_em = null,
               ultimo_motivo = v_motivo,
               atualizado_em = v_agora
         where id = v_p.id;
        continue;
      end if;

      -- D1: se a cobrança ainda estiver sem emissora e o worker trouxe a emissora
      -- explicitamente vinculada no provisionamento, grava antes de marcar 'enviando'.
      if v_c.conta_emissora_id is null then
        update privado.pagamento_cobranca pc
           set conta_emissora_id = btrim(p_conta_emissora_id)
         where pc.id = v_c.id
           and pc.conta_emissora_id is null
        returning * into v_c;
      end if;

      update privado.pagamento_pedido_cobranca
         set estado = 'enviando',
             envio_iniciado_em = v_agora,
             atualizado_em = v_agora
       where id = v_p.id;

      pedido_id := v_p.id;
      cobranca_id := v_p.cobranca_id;
      acao := 'criar';
      referencia_externa := v_p.referencia_externa;
      cliente_externo_id := v_p.cliente_externo_id;
      carteira_destino_id := v_p.carteira_destino_id;
      vencimento := to_char(v_p.vencimento, 'YYYY-MM-DD');
      valor_total_centavos := v_p.valor_total_centavos;
      repasse_centavos := v_p.repasse_centavos;
      tentativas_consulta := v_p.tentativas_consulta;
      conta_emissora_id := v_c.conta_emissora_id;
      v_retornados := v_retornados + 1;
      return next;
    else
      -- Consulta de pedido `incerto`: trava cobrança -> pedido (SKIP LOCKED nos dois).
      select * into v_c
        from privado.pagamento_cobranca
       where id = v_cand.cob_id
         for update skip locked;
      if not found then continue; end if;

      -- D1: pedido incerto exige emissora persistida NÃO nula e igual à do caller antes de lease/prazo.
      if v_c.conta_emissora_id is distinct from btrim(p_conta_emissora_id) then
        continue;
      end if;

      select * into v_p
        from privado.pagamento_pedido_cobranca
       where id = v_cand.ped_id
         and estado = 'incerto'
         and proxima_consulta_em <= v_agora
         for update skip locked;
      if not found then continue; end if;

      update privado.pagamento_pedido_cobranca
         set proxima_consulta_em = v_agora + interval '60 seconds',
             atualizado_em = v_agora
       where id = v_p.id;

      pedido_id := v_p.id;
      cobranca_id := v_p.cobranca_id;
      acao := 'consultar';
      referencia_externa := v_p.referencia_externa;
      cliente_externo_id := v_p.cliente_externo_id;
      carteira_destino_id := v_p.carteira_destino_id;
      vencimento := to_char(v_p.vencimento, 'YYYY-MM-DD');
      valor_total_centavos := v_p.valor_total_centavos;
      repasse_centavos := v_p.repasse_centavos;
      tentativas_consulta := v_p.tentativas_consulta;
      conta_emissora_id := v_c.conta_emissora_id;
      v_retornados := v_retornados + 1;
      return next;
    end if;
  end loop;
end $$;

-- 3. Aplicar resultado do provedor de forma atômica sobre cobrança e pedido.
--    Ordem de travas: pagamento_configuracao (se pausar) -> pagamento_cobranca -> pagamento_pedido_cobranca.
--    Nunca sobrescreve cobrança cujo estado já foi alterado por outra transação; se a cobrança mudou
--    ou venceu durante o envio e o POST criou no provedor, grava a referência externa e mantém em
--    `revisao_manual` com alerta, sem entregar Pix.
create or replace function privado.concluir_pedido_cobranca(
  p_pedido_id uuid,
  p_resultado text,
  p_conta_emissora_id text default null,
  p_provedor_cobranca_id text default null,
  p_numero_fatura_provedor text default null,
  p_http integer default null,
  p_motivo text default null,
  p_pausar_envios boolean default false
)
returns privado.pagamento_pedido_cobranca
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cobranca_id uuid;
  v_p privado.pagamento_pedido_cobranca;
  v_c privado.pagamento_cobranca;
  v_agora timestamptz := privado.agora();
  v_inicio timestamptz;
  v_motivo text;
  v_novas_tentativas integer;
  v_proxima timestamptz;
  v_atualizado privado.pagamento_pedido_cobranca;
begin
  if p_resultado not in ('confirmado', 'incerto', 'nao_enviado', 'recusado', 'credencial_recusada', 'revisao_manual') then
    perform public.erro(422, 'resultado_invalido');
  end if;

  if p_motivo is not null then
    v_motivo := case
      when lower(btrim(p_motivo)) in (
        'criada', 'confirmada_por_consulta', 'confirmado_por_recebimento',
        'divergente', 'divergente_consulta', 'duplicada', 'duplicada_consulta',
        'duplicada_pos_recusa', 'adotada_pos_recusa', 'divergente_pos_recusa',
        'nao_encontrada_consulta', 'consulta_falhou',
        'consulta_pos_recusa_falhou', 'consulta_tempo', 'consulta_rede',
        'consulta_resposta', 'consulta_indisponivel', 'emissora_divergente',
        'mudanca_durante_envio', 'sem_permissao', 'erro_provedor',
        'recusa_provedor', 'credencial_recusada', 'limite_consultas',
        'cobranca_vencida_antes_envio', 'prazo_insuficiente_antes_envio',
        'cobranca_nao_disponivel_antes_envio', 'conta_inelegivel_antes_envio',
        'nao_encontrada_consulta_final', 'nao_enviado_limite_tentativas',
        'codigo_provedor_desconhecido'
      ) then lower(btrim(p_motivo))
      else 'codigo_provedor_desconhecido'
    end;
  end if;

  -- Lê o cobranca_id sem trava (imutável).
  select cobranca_id into v_cobranca_id
    from privado.pagamento_pedido_cobranca
   where id = p_pedido_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- 1º: se houver pausa global (401/403), trava pagamento_configuracao ANTES de cobrança/pedido.
  if p_resultado = 'credencial_recusada' or coalesce(p_pausar_envios, false) then
    update privado.pagamento_configuracao
       set ativo = false
     where id;
  end if;

  -- 2º: trava pagamento_cobranca.
  select * into strict v_c
    from privado.pagamento_cobranca
   where id = v_cobranca_id
     for update;

  -- 3º: trava pagamento_pedido_cobranca e reconferência de estado.
  select * into strict v_p
    from privado.pagamento_pedido_cobranca
   where id = p_pedido_id
     for update;

  -- Estados terminais são idempotentes: não regride nem sobrescreve.
  if v_p.estado in ('confirmado', 'recusado', 'revisao_manual') then
    return v_p;
  end if;

  if p_resultado = 'credencial_recusada' or coalesce(p_pausar_envios, false) then
    perform privado.registrar_falha_execucao(
      'pedido_cobranca',
      'credencial_provedor_recusada',
      jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, 'sem_permissao'))
    );
  end if;

  if p_resultado = 'confirmado' then
    if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = ''
       or p_provedor_cobranca_id is null or btrim(p_provedor_cobranca_id) = '' then
      perform public.erro(422, 'identidade_externa_obrigatoria');
    end if;

    -- Mudança durante o envio (suspensão, exclusão ou vencimento com POST em curso):
    -- grava a referência do provedor, nunca volta para aguardando_pix, não entrega Pix
    -- e deixa em revisao_manual com alerta (cancelar no provedor fica para outro PR).
    if v_c.cobranca_estado <> 'aguardando_pix' or v_c.pix_expira_em <= v_agora then
      update privado.pagamento_cobranca
         set conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
             provedor_cobranca_id = coalesce(provedor_cobranca_id, p_provedor_cobranca_id),
             numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor),
             cobranca_estado = case
               when cobranca_estado in ('aguardando_pix', 'expirada', 'falha_fechada_conciliacao')
                 then 'revisao_manual'
               else cobranca_estado
             end
       where id = v_c.id;

      perform privado.registrar_falha_execucao(
        'pedido_cobranca',
        'cobranca_criada_apos_mudanca',
        jsonb_build_object(
          'cobranca_id', v_c.id,
          'estado_anterior', v_c.cobranca_estado,
          'http', p_http
        )
      );

      update privado.pagamento_pedido_cobranca
         set estado = 'revisao_manual',
             proxima_consulta_em = null,
             ultimo_http = p_http,
             ultimo_motivo = 'mudanca_durante_envio',
             atualizado_em = v_agora
       where id = v_p.id
       returning * into v_atualizado;

      return v_atualizado;
    end if;

    update privado.pagamento_cobranca
       set conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
           provedor_cobranca_id = coalesce(provedor_cobranca_id, p_provedor_cobranca_id),
           numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
     where id = v_c.id;

    update privado.pagamento_pedido_cobranca
       set estado = 'confirmado',
           proxima_consulta_em = null,
           ultimo_http = p_http,
           ultimo_motivo = v_motivo,
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  if p_resultado in ('recusado', 'credencial_recusada') then
    if v_c.provedor_cobranca_id is not null then
      perform public.erro(409, 'cobranca_ja_criada_no_provedor');
    end if;

    -- Só move a cobrança para `expirada` se ainda estiver em `aguardando_pix`.
    if v_c.cobranca_estado = 'aguardando_pix' then
      update privado.pagamento_cobranca
         set cobranca_estado = 'expirada'
       where id = v_c.id;
    end if;

    if p_resultado = 'recusado' then
      perform privado.registrar_falha_execucao(
        'pedido_cobranca',
        'cobranca_recusada',
        jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, 'recusado'))
      );
    end if;

    update privado.pagamento_pedido_cobranca
       set estado = 'recusado',
           proxima_consulta_em = null,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, p_resultado),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  -- D2: `nao_enviado` (prova de zero POST) volta para `pendente` com backoff finito
  -- (+15 s, +45 s) e, ao atingir 3 tentativas, escala para `revisao_manual` com alerta.
  if p_resultado = 'nao_enviado' then
    if v_p.estado <> 'enviando' then
      perform public.erro(409, 'nao_enviado_exige_estado_enviando');
    end if;
    v_novas_tentativas := v_p.tentativas_consulta + 1;
    if v_novas_tentativas <= 2 then
      v_proxima := v_agora + case v_novas_tentativas
        when 1 then interval '15 seconds'
        else interval '45 seconds'
      end;
      update privado.pagamento_pedido_cobranca
         set estado = 'pendente',
             envio_iniciado_em = null,
             tentativas_consulta = v_novas_tentativas,
             proxima_consulta_em = v_proxima,
             ultimo_http = null,
             ultimo_motivo = coalesce(v_motivo, 'consulta_falhou'),
             atualizado_em = v_agora
       where id = v_p.id
       returning * into v_atualizado;
      return v_atualizado;
    end if;

    if v_c.cobranca_estado = 'aguardando_pix' then
      update privado.pagamento_cobranca
         set cobranca_estado = 'revisao_manual'
       where id = v_c.id;
    end if;

    perform privado.registrar_falha_execucao(
      'pedido_cobranca',
      'nao_enviado_limite_tentativas',
      jsonb_build_object('cobranca_id', v_c.id, 'motivo', coalesce(v_motivo, 'esgotado'))
    );

    update privado.pagamento_pedido_cobranca
       set estado = 'revisao_manual',
           tentativas_consulta = 3,
           proxima_consulta_em = null,
           ultimo_http = null,
           ultimo_motivo = 'nao_enviado_limite_tentativas',
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;
    return v_atualizado;
  end if;

  if p_resultado = 'incerto' then
    v_inicio := coalesce(v_p.envio_iniciado_em, v_agora);
    if v_p.estado = 'enviando' then
      v_novas_tentativas := 0;
      v_proxima := greatest(v_agora, v_inicio + interval '15 seconds');
    else
      v_novas_tentativas := v_p.tentativas_consulta + 1;
      if v_novas_tentativas = 1 then
        v_proxima := greatest(v_agora, v_inicio + interval '45 seconds');
      elsif v_novas_tentativas = 2 then
        v_proxima := greatest(v_agora, v_inicio + interval '120 seconds');
      else
        if v_c.cobranca_estado = 'aguardando_pix' then
          update privado.pagamento_cobranca
             set cobranca_estado = 'revisao_manual'
           where id = v_c.id;
        end if;

        perform privado.registrar_falha_execucao(
          'pedido_cobranca',
          'cobranca_incerta_sem_resposta',
          jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, 'esgotado'))
        );

        update privado.pagamento_pedido_cobranca
           set estado = 'revisao_manual',
               tentativas_consulta = 3,
               proxima_consulta_em = null,
               ultimo_http = p_http,
               ultimo_motivo = coalesce(v_motivo, 'sem_resposta_apos_120s'),
               atualizado_em = v_agora
         where id = v_p.id
         returning * into v_atualizado;

        return v_atualizado;
      end if;
    end if;

    update privado.pagamento_pedido_cobranca
       set estado = 'incerto',
           tentativas_consulta = v_novas_tentativas,
           proxima_consulta_em = v_proxima,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, 'incerto'),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  -- p_resultado = 'revisao_manual' (duplicada ou divergente encontrada no provedor)
  if v_c.cobranca_estado = 'aguardando_pix' then
    update privado.pagamento_cobranca
       set cobranca_estado = 'revisao_manual',
           conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
           provedor_cobranca_id = coalesce(provedor_cobranca_id, p_provedor_cobranca_id),
           numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
     where id = v_c.id;
  elsif p_conta_emissora_id is not null and p_provedor_cobranca_id is not null then
    update privado.pagamento_cobranca
       set conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
           provedor_cobranca_id = coalesce(provedor_cobranca_id, p_provedor_cobranca_id),
           numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
     where id = v_c.id;
  end if;

  perform privado.registrar_falha_execucao(
    'pedido_cobranca',
    'cobranca_divergente_revisao',
    jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, 'revisao_manual'))
  );

  update privado.pagamento_pedido_cobranca
     set estado = 'revisao_manual',
         proxima_consulta_em = null,
         ultimo_http = p_http,
         ultimo_motivo = coalesce(v_motivo, 'revisao_manual'),
         atualizado_em = v_agora
   where id = v_p.id
   returning * into v_atualizado;

  return v_atualizado;
end $$;

-- 4. Varredura periódica de reservas vencidas:
--    Toma NO MÁXIMO UMA agenda por transação, na ordem de travas do #750
--    (advisory_lock da agenda -> pagamento_cobranca em ordem de id), e nunca
--    libera cobrança com envio em andamento (`enviando`) ou incerto (`incerto`).
create or replace function privado.varrer_reservas_pagamento_vencidas()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_prof uuid;
  v_ids uuid[];
  v_expiradas integer := 0;
begin
  select c.favorecido_profissional_id
    into v_prof
    from privado.pagamento_cobranca c
   where c.cobranca_estado = 'aguardando_pix'
     and c.pix_expira_em <= v_agora
     and not exists (
       select 1 from privado.pagamento_pedido_cobranca p
        where p.cobranca_id = c.id
          and p.estado in ('enviando', 'incerto')
     )
   order by c.pix_expira_em, c.id
   limit 1;

  if v_prof is null then
    return 0;
  end if;

  -- Ordem do #750: trava apenas esta agenda, depois linhas de cobrança em ordem crescente de id.
  perform privado.travar_agenda_pagamento(v_prof);

  select array_agg(id)
    into v_ids
    from (
      select c.id
        from privado.pagamento_cobranca c
       where c.favorecido_profissional_id = v_prof
         and c.cobranca_estado = 'aguardando_pix'
         and c.pix_expira_em <= v_agora
         and not exists (
           select 1 from privado.pagamento_pedido_cobranca p
            where p.cobranca_id = c.id
              and p.estado in ('enviando', 'incerto')
         )
       order by c.id
         for update of c
    ) s;

  if v_ids is not null then
    update privado.pagamento_cobranca
       set cobranca_estado = 'expirada'
     where id = any(v_ids)
       and cobranca_estado = 'aguardando_pix';
    get diagnostics v_expiradas = row_count;
  end if;

  return v_expiradas;
end $$;

revoke all on function
  privado.registrar_pedido_cobranca(uuid, text, text, date),
  privado.reivindicar_pedidos_cobranca(integer, text),
  privado.concluir_pedido_cobranca(uuid, text, text, text, text, integer, text, boolean),
  privado.varrer_reservas_pagamento_vencidas()
from public, anon, authenticated;

grant execute on function
  privado.registrar_pedido_cobranca(uuid, text, text, date),
  privado.reivindicar_pedidos_cobranca(integer, text),
  privado.concluir_pedido_cobranca(uuid, text, text, text, text, integer, text, boolean),
  privado.varrer_reservas_pagamento_vencidas()
to service_role;

-- Agendamento periódico da varredura (idempotente; no-op sem cobranças vencidas).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if not exists (select 1 from cron.job where jobname = 'varrer_reservas_pagamento_vencidas') then
      perform cron.schedule(
        'varrer_reservas_pagamento_vencidas',
        '*/5 * * * *',
        'select privado.varrer_reservas_pagamento_vencidas()'
      );
    end if;
  end if;
end $$;
