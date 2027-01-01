-- PR-09d: gravar o recebimento (C3) e separar os dois interruptores (C6).
-- DESLIGADO por padrão. Não confirma turno, não faz repasse e não estorna.
--
-- Garantias:
-- 1. Recebimento gravado em campos separados em `privado.pagamento_cobranca`:
--    - `recebimento_gravado` (que foi pago),
--    - `recebimento_valor_centavos` (valor pago informado pelo provedor),
--    - `recebimento_provedor_precisao` (`'instante'`, `'so_data'` ou `'ausente'`),
--    - `recebimento_provedor_em` (instante exato, só quando precisão = `'instante'`),
--    - `recebimento_provedor_data` (data sem hora, só quando precisão = `'so_data'`),
--    - `recebimento_conhecido_em` (hora em que soubemos, `privado.agora()`).
--    Hora do provedor ausente ou só com data fica explícita, nunca inventada.
--    Imutável depois de gravada (protegida em `validar_mudanca_cobranca`).
--    Vale também para cobrança em `revisao_manual` (prévia, tardia, pós-prazo ou divergente com identidade conferida).
-- 2. Dois interruptores em `privado.pagamento_configuracao`, ambos nascendo desligados (`false`):
--    - `ativo`: geração e envio de novas cobranças (`validar_partes_pagamento`, `preparar_pagamento`,
--      `registrar_pedido_cobranca`, `reivindicar_pedidos_cobranca`).
--    - `processamento_ativo`: leitura/aplicação de avisos e conferência (`reivindicar_aviso_pagamento`,
--      `listar_cobrancas_para_reconciliacao`).
--    Desligar a geração (`ativo = false`) não para a leitura de avisos nem a conferência.
--    Recusa de credencial (401/403) para os envios (`ativo = false`) e emite alerta, mantendo
--    os avisos recebidos guardados e na fila.
-- 3. Ordem única de travas preservada:
--    pagamento_configuracao -> agenda -> usuario -> pagamento_cobranca ->
--    pagamento_pedido_cobranca -> pagamento_aviso_processamento ->
--    pagamento_reconciliacao -> pagamento_reconciliacao_estado.

-- ── 1. Segundo interruptor em `privado.pagamento_configuracao` (nasce desligado) ──
alter table privado.pagamento_configuracao
  add column processamento_ativo boolean not null default false;

comment on column privado.pagamento_configuracao.ativo is
  'Interruptor 1 (geração/envio de novas cobranças). Nasce desligado (false). Desligar não para a leitura de avisos nem a conferência.';

comment on column privado.pagamento_configuracao.processamento_ativo is
  'Interruptor 2 (leitura/aplicação de avisos e conferência/reconciliação). Nasce desligado (false). Desligar não impede o webhook de guardar avisos recebidos.';

-- ── 2. Contador de falhas do provedor em `privado.pagamento_aviso_processamento` ──
--    401/403, 429, 5xx e falha de rede NÃO gastam `tentativas` do aviso; crescem espera até 1 h
--    com 1 alerta por episódio em `pagamento_reconciliacao_estado`.
alter table privado.pagamento_aviso_processamento
  add column falhas_provedor integer not null default 0,
  add constraint pagamento_aviso_proc_falhas_provedor_validas check (falhas_provedor >= 0);

comment on column privado.pagamento_aviso_processamento.falhas_provedor is
  'Falhas do provedor (401/403, 429, 5xx, rede/tempo) ao consultar este aviso. Não gasta `tentativas` do aviso; aplica espera crescente até 1 h.';

-- ── 3. Campos de recebimento em `privado.pagamento_cobranca` ──────────────────
alter table privado.pagamento_cobranca
  add column recebimento_gravado boolean not null default false,
  add column recebimento_valor_centavos bigint,
  add column recebimento_provedor_precisao text,
  add column recebimento_provedor_em timestamptz,
  add column recebimento_provedor_data date,
  add column recebimento_conhecido_em timestamptz,
  add constraint pagamento_recebimento_estado_valido check (
    not recebimento_gravado or cobranca_estado in ('recebida', 'revisao_manual')
  ),
  add constraint pagamento_recebimento_campos_validos check (
    (
      not recebimento_gravado
      and recebimento_valor_centavos is null
      and recebimento_provedor_precisao is null
      and recebimento_provedor_em is null
      and recebimento_provedor_data is null
      and recebimento_conhecido_em is null
    )
    or (
      recebimento_gravado
      and recebimento_valor_centavos is not null
      and recebimento_valor_centavos > 0
      and recebimento_provedor_precisao is not null
      and recebimento_conhecido_em is not null
      and isfinite(recebimento_conhecido_em)
      and (
        (
          recebimento_provedor_precisao = 'instante'
          and recebimento_provedor_em is not null
          and isfinite(recebimento_provedor_em)
          and recebimento_provedor_data is null
        )
        or (
          recebimento_provedor_precisao = 'so_data'
          and recebimento_provedor_data is not null
          and isfinite(recebimento_provedor_data)
          and recebimento_provedor_em is null
        )
        or (
          recebimento_provedor_precisao = 'ausente'
          and recebimento_provedor_em is null
          and recebimento_provedor_data is null
        )
      )
    )
  );

comment on column privado.pagamento_cobranca.recebimento_gravado is
  'Indica que o provedor confirmou recebimento (RECEIVED). Imutável após gravado; vale também em revisao_manual.';
comment on column privado.pagamento_cobranca.recebimento_valor_centavos is
  'Valor pago informado pelo provedor em centavos inteiros. Imutável após gravado.';
comment on column privado.pagamento_cobranca.recebimento_provedor_precisao is
  'Precisão da hora informada pelo provedor: instante (com hora), so_data (apenas data, nunca inventa hora) ou ausente.';
comment on column privado.pagamento_cobranca.recebimento_provedor_em is
  'Instante de pagamento informado pelo provedor (somente quando recebimento_provedor_precisao = instante).';
comment on column privado.pagamento_cobranca.recebimento_provedor_data is
  'Data de pagamento informada pelo provedor sem hora (somente quando recebimento_provedor_precisao = so_data).';
comment on column privado.pagamento_cobranca.recebimento_conhecido_em is
  'Instante em que o sistema soube e gravou o recebimento (privado.agora()). Imutável após gravado.';

-- ── 3. Imutabilidade do recebimento após gravado em `validar_mudanca_cobranca` ─
create or replace function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  -- Só completar referências externas, gravar o recebimento uma única vez e avançar o estado.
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
  -- O chamador não pode marcar uma revisão comum como tardia. A comparação
  -- acima protege este campo antes de derivá-lo da transição real.
  if old.cobranca_estado = 'expirada' and new.cobranca_estado = 'revisao_manual' then
    new.revisao_tardia := true;
  end if;
  return new;
end $$;

-- ── 4. Separar o interruptor de leitura de avisos e conferência (`processamento_ativo`) ──
create or replace function privado.reivindicar_aviso_pagamento()
returns table (
  aviso_id bigint,
  provedor text,
  tipo_evento text,
  recurso_id text,
  referencia_externa text,
  tentativas integer,
  cobranca_id uuid,
  cobranca_provedor_id text,
  cobranca_referencia text,
  cobranca_conta_emissora_id text
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_proc privado.pagamento_aviso_processamento;
  v_aviso privado.pagamento_aviso_recebido;
  v_cob_id uuid;
  v_cob_prov_id text;
  v_cob_ref text;
  v_cob_emissora text;
begin
  -- Interruptor 2 (processamento_ativo): desligar a geração (ativo) não para a leitura de avisos.
  perform 1 from privado.pagamento_configuracao where id and processamento_ativo for share;
  if not found then
    return;
  end if;

  -- Recupera processamentos interrompidos (queda entre GET e gravação) após 60 s.
  update privado.pagamento_aviso_processamento
     set estado = 'pendente',
         proxima_tentativa_em = v_agora,
         ultimo_motivo = coalesce(ultimo_motivo, 'processamento_interrompido'),
         atualizado_em = v_agora
   where estado = 'processando'
     and atualizado_em <= v_agora - interval '60 seconds';

  select p.* into v_proc
    from privado.pagamento_aviso_processamento p
   where p.estado = 'pendente'
     and p.proxima_tentativa_em <= v_agora
   order by p.proxima_tentativa_em, p.aviso_id
   limit 1
     for update of p skip locked;

  if not found then
    return;
  end if;

  select * into strict v_aviso
    from privado.pagamento_aviso_recebido
   where id = v_proc.aviso_id;

  -- Defesa extra: aviso com motivo_revisao nunca é aplicado.
  if v_aviso.motivo_revisao is not null then
    update privado.pagamento_aviso_processamento p
       set estado = 'ignorado',
           ultimo_motivo = 'aviso_com_motivo_revisao',
           atualizado_em = v_agora
     where p.aviso_id = v_proc.aviso_id;
    return;
  end if;

  update privado.pagamento_aviso_processamento p
     set estado = 'processando',
         atualizado_em = v_agora
   where p.aviso_id = v_proc.aviso_id;

  -- Resolve par local sem segurar trava durante o GET (reconferido sob travas na volta).
  -- Não usa limit 1 quando houver ambiguidade entre contas emissoras: exige count(*) = 1.
  if v_aviso.recurso_id is not null then
    select case when count(*) = 1 then min(c.id::text)::uuid end,
           case when count(*) = 1 then min(c.provedor_cobranca_id) end,
           case when count(*) = 1 then min(c.id::text) end,
           case when count(*) = 1 then min(c.conta_emissora_id) end
      into v_cob_id, v_cob_prov_id, v_cob_ref, v_cob_emissora
      from privado.pagamento_cobranca c
     where c.provedor = v_aviso.provedor
       and c.provedor_cobranca_id = v_aviso.recurso_id
       and c.conta_emissora_id is not null;
  end if;

  if v_cob_id is null and v_aviso.referencia_externa is not null then
    select c.id, c.provedor_cobranca_id, p.referencia_externa, c.conta_emissora_id
      into v_cob_id, v_cob_prov_id, v_cob_ref, v_cob_emissora
      from privado.pagamento_pedido_cobranca p
      join privado.pagamento_cobranca c on c.id = p.cobranca_id
     where p.referencia_externa = v_aviso.referencia_externa
     limit 1;
  end if;

  aviso_id := v_aviso.id;
  provedor := v_aviso.provedor;
  tipo_evento := v_aviso.tipo_evento;
  recurso_id := v_aviso.recurso_id;
  referencia_externa := v_aviso.referencia_externa;
  tentativas := v_proc.tentativas;
  cobranca_id := v_cob_id;
  cobranca_provedor_id := v_cob_prov_id;
  cobranca_referencia := coalesce(v_cob_ref, v_aviso.referencia_externa);
  cobranca_conta_emissora_id := v_cob_emissora;
  return next;
end $$;

create or replace function privado.listar_cobrancas_para_reconciliacao(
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
  etapa integer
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
begin
  -- Interruptor 2 (processamento_ativo): desligar a geração (ativo) não para a conferência.
  perform 1 from privado.pagamento_configuracao where id and processamento_ativo for share;
  if not found then
    return;
  end if;

  -- Leitura sem trava de linha: se o provedor teve 3+ falhas seguidas, a próxima rodada tenta apenas 1 cobrança.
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
           c.cobranca_estado as cob_estado,
           q.valor_total_centavos as cob_valor,
           q.repasse_centavos as cob_repasse,
           coalesce(p.carteira_destino_id, c.conta_recebedora_id) as cob_carteira,
           c.conta_emissora_id as cob_emissora
      from privado.pagamento_cobranca c
      join privado.pagamento_cotacao q on q.id = c.cotacao_id
      left join privado.pagamento_pedido_cobranca p on p.cobranca_id = c.id
      left join privado.pagamento_reconciliacao r on r.cobranca_id = c.id
     where (r.encerrada_em is null)
       and (r.reservada_ate is null or r.reservada_ate <= v_agora)
       and c.cobranca_estado in ('aguardando_pix', 'expirada')
       -- Apenas cobranças que chegaram a ser enviadas (ou podem ter sido):
       -- exclui as nunca enviadas e as recusadas definitivamente com consulta vazia.
       and (
         c.provedor_cobranca_id is not null
         or p.estado in ('enviando', 'incerto', 'revisao_manual')
       )
       and (
         (
           c.cobranca_estado = 'aguardando_pix'
           and c.pix_expira_em > v_agora
           and c.pix_expira_em <= v_agora + p_janela_antes
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
           and (r.ultima_consulta_em is null or r.ultima_consulta_em <= v_agora - interval '1 minute')
         )
         or (
           c.pix_expira_em <= v_agora
           and coalesce(r.proxima_consulta_em, c.pix_expira_em + interval '5 minutes') <= v_agora
         )
       )
     order by coalesce(r.proxima_consulta_em, case when c.pix_expira_em <= v_agora then c.pix_expira_em + interval '5 minutes' else c.pix_expira_em end) asc, c.id asc
  loop
    exit when v_retornados >= v_lim;

    -- Garante linha de controle e reserva com SKIP LOCKED (prazo de 60 s; sem trava durante o GET).
    insert into privado.pagamento_reconciliacao (cobranca_id, etapa, proxima_consulta_em, atualizado_em)
    values (
      v_cand.cob_id,
      0,
      case when v_cand.cob_expira <= v_agora then v_cand.cob_expira + interval '5 minutes' else v_agora end,
      v_agora
    )
    on conflict on constraint pagamento_reconciliacao_pkey do nothing;

    select r.* into v_rec
      from privado.pagamento_reconciliacao r
     where r.cobranca_id = v_cand.cob_id
       for update skip locked;
    if not found then continue; end if;

    select c.cobranca_estado, c.provedor_cobranca_id, c.conta_emissora_id
      into v_cob_estado_atual, v_cob_prov_atual, v_cob_emissora_atual
      from privado.pagamento_cobranca c
     where c.id = v_cand.cob_id;

    if v_rec.encerrada_em is not null
       or (v_rec.reservada_ate is not null and v_rec.reservada_ate > v_agora)
       or (v_rec.proxima_consulta_em is not null and v_rec.proxima_consulta_em > v_agora)
       or (v_cand.cob_expira > v_agora and v_rec.ultima_consulta_em is not null and v_rec.ultima_consulta_em > v_agora - interval '1 minute')
       or v_cob_estado_atual is null
       or v_cob_estado_atual not in ('aguardando_pix', 'expirada') then
      continue;
    end if;

    update privado.pagamento_reconciliacao r
       set reservada_ate = v_agora + interval '60 seconds',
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
    v_retornados := v_retornados + 1;
    return next;
  end loop;
end $$;

-- ── 5. Gravar recebimento e pausa por credencial em `aplicar_consulta_cobranca_pagamento` ──
--    Substitui a assinatura anterior mantendo compatibilidade para chamadores com 11/12 argumentos.
--    Ordem de travas: pagamento_configuracao (se credencial recusada) -> agenda -> usuario (order by id) ->
--    pagamento_cobranca -> pagamento_pedido_cobranca -> pagamento_aviso_processamento ->
--    pagamento_reconciliacao -> pagamento_reconciliacao_estado (sempre por último).
drop function privado.aplicar_consulta_cobranca_pagamento(
  bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer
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
  p_falha_provedor boolean default false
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

  -- Resolução sem trava da cobrança local: primeiro (provedor_cobranca_id + emissora),
  -- depois referência externa (caso a resposta do POST ainda não tenha sido gravada).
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

  -- Falha do provedor em aviso (401/403, 429, 5xx, rede/tempo): NÃO gasta `tentativas` do aviso,
  -- mesmo que `v_cob_id` ainda seja nulo. Aplica espera crescente até 1 h e alerta 1x por episódio.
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

      if v_motivo is distinct from 'emissora_divergente_reconciliacao'
         and (v_eh_falha_provedor or v_motivo is null) then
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

  -- Sem par local: nunca cria cobrança a partir de aviso; tenta de novo com espera crescente e alerta no fim.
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

  -- Consulta falhou: nunca vira pago nem não pago; aplica espera crescente (2, 10, 30 min, 1 h)
  -- sem gastar a etapa e conta falha do provedor (1 alerta por episódio após 3 falhas seguidas).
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
      -- Reconciliação: espera crescente (2, 10, 30 min, depois 1 h) sem gastar a etapa.
      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, falhas_seguidas, ultima_consulta_em, proxima_consulta_em, reservada_ate, atualizado_em)
      values (v_cob_id, 0, 0, v_agora, v_agora, null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_cob_id
         for update;

      v_novas_falhas := v_rec.falhas_seguidas + 1;
      v_espera := case v_novas_falhas
        when 1 then interval '2 minutes'
        when 2 then interval '10 minutes'
        when 3 then interval '30 minutes'
        else interval '1 hour'
      end;

      update privado.pagamento_reconciliacao
         set falhas_seguidas = v_novas_falhas,
             ultima_consulta_em = v_agora,
             proxima_consulta_em = v_agora + v_espera,
             reservada_ate = null,
             atualizado_em = v_agora
       where cobranca_id = v_cob_id;

      if v_motivo is distinct from 'emissora_divergente_reconciliacao'
         and (v_eh_falha_provedor or v_motivo is null) then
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

  -- Lê chaves imutáveis para adquirir travas na ordem canônica:
  -- agenda -> usuario (order by id) -> pagamento_cobranca -> pagamento_pedido_cobranca ->
  -- aviso_processamento -> pagamento_reconciliacao -> pagamento_reconciliacao_estado.
  select c.favorecido_profissional_id, q.contratante_id, pr.usuario_id
    into strict v_prof_id, v_contratante_id, v_prof_uid
    from privado.pagamento_cobranca c
    join privado.pagamento_cotacao q on q.id = c.cotacao_id
    join public.profissional pr on pr.id = c.favorecido_profissional_id
   where c.id = v_cob_id;

  -- 1º: trava da agenda (ordem canônica do briefing: agenda -> usuario -> cobranca -> pedido).
  perform privado.travar_agenda_pagamento(v_prof_id);

  -- 2º: trava usuários em ordem estável.
  perform 1
    from public.usuario u
   where u.id in (v_contratante_id, v_prof_uid)
   order by u.id
     for share;

  -- 3º: trava pagamento_cobranca e revalida relógio sob lock.
  select * into strict v_c
    from privado.pagamento_cobranca
   where id = v_cob_id
     for update;
  v_agora := privado.agora();

  select * into strict v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  -- 5º: trava pagamento_pedido_cobranca (se existir).
  select * into v_ped
    from privado.pagamento_pedido_cobranca
   where cobranca_id = v_cob_id
     for update;

  -- 6º: trava aviso_processamento (se veio de aviso) e confere idempotência.
  if p_aviso_id is not null then
    select * into v_proc
      from privado.pagamento_aviso_processamento
     where aviso_id = p_aviso_id
       for update;
    if found and v_proc.estado in ('aplicado', 'ignorado') then
      return 'ja_processado';
    end if;
  end if;

  -- Aviso falso / ainda pendente ou não encontrado no provedor: não avança dinheiro.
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
      values (v_c.id, 0, 0, v_agora, v_c.pix_expira_em + interval '5 minutes', null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;

      if p_etapa_esperada is not null and v_rec.etapa is distinct from p_etapa_esperada then
        v_resultado := 'etapa_ja_avancada';
      elsif v_rec.encerrada_em is not null then
        v_resultado := 'reconciliacao_ja_encerrada';
      elsif v_agora < v_c.pix_expira_em then
        update privado.pagamento_reconciliacao
           set falhas_seguidas = 0,
               ultima_consulta_em = v_agora,
               proxima_consulta_em = v_c.pix_expira_em + interval '5 minutes',
               reservada_ate = null,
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
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reconciliacao_encerrada';
        else
          v_proxima_rec := greatest(v_agora, privado.proxima_etapa_reconciliacao(v_c.pix_expira_em, v_nova_etapa));
          update privado.pagamento_reconciliacao
             set etapa = v_nova_etapa,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'nao_pago';
        end if;
      end if;
    end if;

  -- CONFIRMED ou DESCONHECIDO: não é dinheiro recebido; nunca vira `recebida`.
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
      values (v_c.id, 0, 0, v_agora, v_c.pix_expira_em + interval '5 minutes', null, v_agora)
      on conflict (cobranca_id) do nothing;

      select * into strict v_rec
        from privado.pagamento_reconciliacao
       where cobranca_id = v_c.id
         for update;

      if p_etapa_esperada is not null and v_rec.etapa is distinct from p_etapa_esperada then
        v_resultado := 'etapa_ja_avancada';
      elsif v_rec.encerrada_em is not null then
        v_resultado := 'reconciliacao_ja_encerrada';
      elsif v_agora <= v_c.pix_expira_em then
        update privado.pagamento_reconciliacao
           set falhas_seguidas = 0,
               ultima_consulta_em = v_agora,
               proxima_consulta_em = v_c.pix_expira_em + interval '5 minutes',
               reservada_ate = null,
               atualizado_em = v_agora
         where cobranca_id = v_c.id;
        v_resultado := 'aguardando_received';
      else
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
                 encerrada_em = v_agora,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'reconciliacao_encerrada_alerta';
        else
          v_proxima_rec := greatest(v_agora, privado.proxima_etapa_reconciliacao(v_c.pix_expira_em, v_nova_etapa));
          update privado.pagamento_reconciliacao
             set etapa = v_nova_etapa,
                 falhas_seguidas = 0,
                 ultima_consulta_em = v_agora,
                 proxima_consulta_em = v_proxima_rec,
                 reservada_ate = null,
                 atualizado_em = v_agora
           where cobranca_id = v_c.id;
          v_resultado := 'alerta_apos_prazo';
        end if;
      end if;
    end if;

  -- Estornado, em disputa, removido, divergente ou duplicado -> revisao_manual com alerta.
  elsif p_status_provedor in ('ESTORNO_OU_DISPUTA', 'REMOVIDA', 'DIVERGENTE', 'DUPLICADA') then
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
    -- p_status_provedor = 'RECEIVED': conferir valor, emissora, referência e split com a cotação/cobrança congelada!
    v_carteira_esperada := v_c.conta_recebedora_id;
    v_ref_esperada := coalesce(v_ped.referencia_externa, v_c.id::text);

    v_identidade_ok := (
      p_referencia_externa is not null
      and p_referencia_externa = v_ref_esperada
      and p_conta_emissora_id is not null and btrim(p_conta_emissora_id) <> ''
      and p_recurso_id is not null and btrim(p_recurso_id) <> ''
      and (v_c.conta_emissora_id is null or p_conta_emissora_id = v_c.conta_emissora_id)
      and (v_c.provedor_cobranca_id is null or p_recurso_id = v_c.provedor_cobranca_id)
    ) is true;

    if p_valor_centavos is distinct from v_q.valor_total_centavos
       or (v_ped.id is not null and v_ped.carteira_destino_id is distinct from v_c.conta_recebedora_id)
       or v_identidade_ok is not true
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
               -- Grava recebimento quando a identidade da cobrança bate e há valor positivo pago.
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
      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, ultima_consulta_em, proxima_consulta_em, encerrada_em, atualizado_em)
      values (v_c.id, 5, v_agora, null, v_agora, v_agora)
      on conflict (cobranca_id) do update
        set ultima_consulta_em = v_agora, proxima_consulta_em = null, encerrada_em = v_agora, atualizado_em = v_agora;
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

    -- Já recebida (aviso repetido ou reconciliação após aviso): idempotente, nunca sobrescreve recebimento já gravado.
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

    -- Já em revisao_manual: grava o recebimento (se ainda não gravado) e alerta, sem avançar estado.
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

    -- Pago depois de `expirada`: revisao_manual (revisao_tardia = true) COM recebimento gravado.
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
      insert into privado.pagamento_reconciliacao (cobranca_id, etapa, ultima_consulta_em, proxima_consulta_em, encerrada_em, atualizado_em)
      values (v_c.id, 5, v_agora, null, v_agora, v_agora)
      on conflict (cobranca_id) do update
        set ultima_consulta_em = v_agora, proxima_consulta_em = null, encerrada_em = v_agora, atualizado_em = v_agora;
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

    -- Ainda em `aguardando_pix` (ou `falha_fechada_conciliacao`) após pix_expira_em -> revisao_manual COM recebimento gravado.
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
      -- Gravação até pix_expira_em com tudo conferido -> `recebida` COM recebimento gravado.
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

  -- Provedor respondeu: zera contador de falhas do provedor (SEMPRE última trava, após pagamento_reconciliacao).
  update privado.pagamento_reconciliacao_estado
     set falhas_provedor = 0,
         alerta_episodio_emitido = false,
         atualizado_em = v_agora
   where id and (falhas_provedor > 0 or alerta_episodio_emitido);

  return v_resultado;
end $$;

revoke all on function
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean
  )
from public, anon, authenticated;

grant execute on function
  privado.aplicar_consulta_cobranca_pagamento(
    bigint, uuid, text, text, text, text, text, bigint, text, bigint, text, integer,
    text, timestamptz, date, boolean, boolean
  )
to service_role;
