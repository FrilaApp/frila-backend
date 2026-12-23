-- Correções da cobrança (A7 rede de segurança, A8, A9, H1 e antecedência pelo fim_em).
-- Migração nova empilhada sobre 20261223041000_pagamento_repasse_correcoes.sql.
-- Tudo segue desligado por padrão; sem fila de DELETE no Asaas neste Draft.

-- ── 1. Colunas e CHECKs (A8 e H1) ────────────────────────────────────────────
alter table privado.pagamento_pedido_cobranca
  add column falhas_pre_envio integer not null default 0,
  add column falhas_consulta integer not null default 0,
  add column alerta_consulta_falhando boolean not null default false,
  add constraint pagamento_pedido_cobranca_falhas_validas
    check (falhas_pre_envio >= 0 and falhas_consulta >= 0);

alter table privado.pagamento_cobranca
  add column revisao_sem_dinheiro_em timestamptz,
  add column revisao_sem_dinheiro_por text,
  add column revisao_sem_dinheiro_conferencia text,
  add column revisao_sem_dinheiro_motivo text,
  add constraint pagamento_cobranca_revisao_sem_dinheiro_coerente check (
    (
      revisao_sem_dinheiro_em is null
      and revisao_sem_dinheiro_por is null
      and revisao_sem_dinheiro_conferencia is null
      and revisao_sem_dinheiro_motivo is null
    ) or (
      revisao_sem_dinheiro_em is not null
      and revisao_sem_dinheiro_por ~ '^[a-z0-9][a-z0-9_.:-]{1,63}$'
      and length(btrim(revisao_sem_dinheiro_conferencia)) between 1 and 200
      and revisao_sem_dinheiro_motivo in (
        'sem_cobranca_no_asaas',
        'cobranca_expirada_no_asaas',
        'falha_antes_do_envio'
      )
    )
  );

alter table privado.pagamento_reconciliacao_estado
  add column alerta_carteira boolean not null default false;

-- ── 2. A8c: permitir transição revisao_manual -> expirada apenas via GUC interna ─
create or replace function privado.validar_mudanca_cobranca()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_encerrando_sem_dinheiro boolean :=
    current_setting('frila.encerrando_cobranca_sem_dinheiro', true) = 'sim';
begin
  if tg_op = 'DELETE' then
    raise exception 'cobrança permanente' using errcode = '23514';
  end if;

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
       'recebimento_conhecido_em',
       'turno_id',
       'devolvida_em',
       'recebimento_divergente',
       'revisao_sem_dinheiro_em',
       'revisao_sem_dinheiro_por',
       'revisao_sem_dinheiro_conferencia',
       'revisao_sem_dinheiro_motivo'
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
       'recebimento_conhecido_em',
       'turno_id',
       'devolvida_em',
       'recebimento_divergente',
       'revisao_sem_dinheiro_em',
       'revisao_sem_dinheiro_por',
       'revisao_sem_dinheiro_conferencia',
       'revisao_sem_dinheiro_motivo'
     ])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or (old.turno_id is not null and old.turno_id is distinct from new.turno_id)
     or (old.devolvida_em is not null and old.devolvida_em is distinct from new.devolvida_em)
     or (old.recebimento_divergente and not new.recebimento_divergente)
     or (old.revisao_sem_dinheiro_em is not null and (
       new.revisao_sem_dinheiro_em is distinct from old.revisao_sem_dinheiro_em
       or new.revisao_sem_dinheiro_por is distinct from old.revisao_sem_dinheiro_por
       or new.revisao_sem_dinheiro_conferencia is distinct from old.revisao_sem_dinheiro_conferencia
       or new.revisao_sem_dinheiro_motivo is distinct from old.revisao_sem_dinheiro_motivo
     ))
     or (old.revisao_sem_dinheiro_em is null and new.revisao_sem_dinheiro_em is not null and not v_encerrando_sem_dinheiro)
     or (old.recebimento_gravado and (
       new.recebimento_gravado is distinct from old.recebimento_gravado
       or new.recebimento_valor_centavos is distinct from old.recebimento_valor_centavos
       or new.recebimento_provedor_precisao is distinct from old.recebimento_provedor_precisao
       or new.recebimento_provedor_em is distinct from old.recebimento_provedor_em
       or new.recebimento_provedor_data is distinct from old.recebimento_provedor_data
       or new.recebimento_conhecido_em is distinct from old.recebimento_conhecido_em
     ))
     or not (
       new.cobranca_estado = old.cobranca_estado
       or (old.cobranca_estado = 'aguardando_pix' and new.cobranca_estado in
           ('recebida', 'expirada', 'falha_fechada_conciliacao', 'revisao_manual'))
       or (old.cobranca_estado in ('expirada', 'falha_fechada_conciliacao') and new.cobranca_estado = 'revisao_manual')
       or (old.cobranca_estado = 'falha_fechada_conciliacao' and new.cobranca_estado = 'recebida')
       or (old.cobranca_estado = 'revisao_manual' and new.cobranca_estado = 'expirada'
           and v_encerrando_sem_dinheiro and not old.recebimento_gravado and old.turno_id is null)
     ) then
    raise exception 'mudança de cobrança inválida' using errcode = '23514';
  end if;

  if old.devolvida_em is null and new.devolvida_em is not null and
     (select coalesce(sum(i.valor_centavos), 0) from privado.pagamento_intencao_estorno i
       where i.cobranca_id = new.id and i.estado = 'concluida')
     < (select least(q.valor_total_centavos, new.recebimento_valor_centavos)
          from privado.pagamento_cotacao q where q.id = new.cotacao_id) then
    raise exception 'devolução incompleta' using errcode = '23514';
  end if;

  if old.cobranca_estado = 'expirada' and new.cobranca_estado = 'revisao_manual' then
    new.revisao_tardia := true;
  end if;

  return new;
end $$;

-- ── 3. Antecedência pelo fim_em na criação do pedido de cobrança ─────────────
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
  v_fim_em timestamptz;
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

  select q.contratante_id, q.favorecido_profissional_id
    into v_contratante_id, v_profissional_id
    from privado.pagamento_cobranca c
    join privado.pagamento_cotacao q on q.id = c.cotacao_id
   where c.id = p_cobranca_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  perform privado.validar_partes_pagamento(v_contratante_id, v_profissional_id);

  select * into strict v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id
     for update;

  select * into strict v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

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

  -- Trava de antecedência pelo fim_em do turno: recusa enquanto antecedencia_maxima_dias for nulo ou excedido.
  select pos.fim_em
    into v_fim_em
    from public.posicao pos
   where pos.id = v_c.posicao_id;
  perform privado.verificar_antecedencia_pagamento(v_fim_em);

  if v_c.cobranca_estado <> 'aguardando_pix'
     or v_c.provedor_cobranca_id is not null
     or v_c.pix_expira_em <= v_agora then
    perform public.erro(409, 'cobranca_indisponivel');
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

-- ── 4. A8a: reivindicar_pedidos_cobranca respeita proxima_consulta_em em pendente ─
create or replace function privado.reivindicar_pedidos_cobranca(
  p_limite integer default 1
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
  tentativas_consulta integer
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
  perform 1 from privado.pagamento_configuracao where id and ativo for share;
  if not found then
    return;
  end if;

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

      select * into v_c
        from privado.pagamento_cobranca
       where id = v_cand.cob_id
         for update skip locked;
      if not found then continue; end if;

      select * into v_p
        from privado.pagamento_pedido_cobranca
       where id = v_cand.ped_id
         and estado = 'pendente'
         and (proxima_consulta_em is null or proxima_consulta_em <= v_agora)
         for update skip locked;
      if not found then continue; end if;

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

      update privado.pagamento_pedido_cobranca
         set estado = 'enviando',
             envio_iniciado_em = v_agora,
             proxima_consulta_em = null,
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
      v_retornados := v_retornados + 1;
      return next;
    else
      select * into v_c
        from privado.pagamento_cobranca
       where id = v_cand.cob_id
         for update skip locked;
      if not found then continue; end if;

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
      v_retornados := v_retornados + 1;
      return next;
    end if;
  end loop;
end $$;

-- ── 5. A8a/A8b: concluir_pedido_cobranca com nao_enviado e consulta_falhou ───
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
  v_falhas integer;
  v_proxima timestamptz;
  v_teto_reserva timestamptz;
  v_atualizado privado.pagamento_pedido_cobranca;
begin
  if p_resultado not in (
    'confirmado', 'incerto', 'recusado', 'credencial_recusada', 'revisao_manual',
    'nao_enviado', 'consulta_falhou'
  ) then
    perform public.erro(422, 'resultado_invalido');
  end if;

  if p_motivo is not null then
    v_motivo := left(regexp_replace(lower(btrim(p_motivo)), '[^a-z0-9_.:-]', '_', 'g'), 120);
    if v_motivo = '' then v_motivo := null; end if;
  end if;

  select cobranca_id into v_cobranca_id
    from privado.pagamento_pedido_cobranca
   where id = p_pedido_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if p_resultado = 'credencial_recusada' or coalesce(p_pausar_envios, false) then
    update privado.pagamento_configuracao
       set ativo = false
     where id;
  end if;

  select * into strict v_c
    from privado.pagamento_cobranca
   where id = v_cobranca_id
     for update;

  select * into strict v_p
    from privado.pagamento_pedido_cobranca
   where id = p_pedido_id
     for update;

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

  -- A8a: GET pré-POST falhou (nenhum POST saiu) -> volta a `pendente` com espera crescente,
  -- sem passar do limite da reserva; se já estourou a reserva, solta a posição sem travar.
  if p_resultado = 'nao_enviado' then
    if v_p.estado <> 'enviando' then
      return v_p;
    end if;

    v_falhas := v_p.falhas_pre_envio + 1;
    v_proxima := v_agora + case v_falhas
      when 1 then interval '15 seconds'
      when 2 then interval '45 seconds'
      when 3 then interval '2 minutes'
      else interval '5 minutes'
    end;
    v_teto_reserva := least(
      coalesce(v_c.reserva_ate, v_c.pix_expira_em),
      v_c.pix_expira_em - interval '3 minutes'
    );

    if v_c.cobranca_estado <> 'aguardando_pix' or v_teto_reserva <= v_agora or v_proxima > v_teto_reserva then
      if v_c.cobranca_estado = 'aguardando_pix' then
        update privado.pagamento_cobranca
           set cobranca_estado = 'expirada'
         where id = v_c.id;
      end if;

      update privado.pagamento_pedido_cobranca
         set estado = 'recusado',
             envio_iniciado_em = null,
             falhas_pre_envio = v_falhas,
             proxima_consulta_em = null,
             ultimo_http = p_http,
             ultimo_motivo = coalesce(v_motivo, 'nao_enviado_reserva_esgotada'),
             atualizado_em = v_agora
       where id = v_p.id
       returning * into v_atualizado;

      return v_atualizado;
    end if;

    update privado.pagamento_pedido_cobranca
       set estado = 'pendente',
           envio_iniciado_em = null,
           falhas_pre_envio = v_falhas,
           proxima_consulta_em = v_proxima,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, 'nao_enviado'),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  -- A8b: falha transitória na consulta de pedido `incerto` reagenda sem gastar as 3 tentativas,
  -- com alerta único após 3 falhas seguidas.
  if p_resultado = 'consulta_falhou' then
    if v_p.estado <> 'incerto' then
      return v_p;
    end if;

    v_falhas := v_p.falhas_consulta + 1;
    v_proxima := v_agora + case
      when v_falhas = 1 then interval '30 seconds'
      when v_falhas = 2 then interval '2 minutes'
      when v_falhas = 3 then interval '5 minutes'
      else interval '15 minutes'
    end;

    if v_falhas >= 3 and not v_p.alerta_consulta_falhando then
      perform privado.registrar_falha_execucao(
        'pedido_cobranca',
        'cobranca_incerta_consulta_falhando',
        jsonb_build_object(
          'cobranca_id', v_c.id,
          'http', p_http,
          'falhas_consulta', v_falhas,
          'motivo', coalesce(v_motivo, 'consulta_falhou')
        )
      );
    end if;

    update privado.pagamento_pedido_cobranca
       set falhas_consulta = v_falhas,
           alerta_consulta_falhando = alerta_consulta_falhando or (v_falhas >= 3),
           proxima_consulta_em = v_proxima,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, 'consulta_falhou'),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  if p_resultado = 'confirmado' then
    if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = ''
       or p_provedor_cobranca_id is null or btrim(p_provedor_cobranca_id) = '' then
      perform public.erro(422, 'identidade_externa_obrigatoria');
    end if;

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
          'http', p_http,
          'motivo', coalesce(v_motivo, 'criada_tardia')
        )
      );

      update privado.pagamento_pedido_cobranca
         set estado = 'revisao_manual',
             falhas_consulta = 0,
             proxima_consulta_em = null,
             ultimo_http = p_http,
             ultimo_motivo = coalesce(v_motivo, 'criada_apos_mudanca'),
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
           falhas_consulta = 0,
           proxima_consulta_em = null,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, 'confirmado'),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  if p_resultado in ('recusado', 'credencial_recusada') then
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
           falhas_consulta = 0,
           proxima_consulta_em = null,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, p_resultado),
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
               falhas_consulta = 0,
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
           falhas_consulta = 0,
           proxima_consulta_em = v_proxima,
           ultimo_http = p_http,
           ultimo_motivo = coalesce(v_motivo, 'incerto'),
           atualizado_em = v_agora
     where id = v_p.id
     returning * into v_atualizado;

    return v_atualizado;
  end if;

  -- p_resultado = 'revisao_manual'
  if v_c.cobranca_estado = 'aguardando_pix' then
    update privado.pagamento_cobranca
       set cobranca_estado = 'revisao_manual',
           conta_emissora_id = coalesce(conta_emissora_id, p_conta_emissora_id),
           provedor_cobranca_id = coalesce(provedor_cobranca_id, p_provedor_cobranca_id),
           numero_fatura_provedor = coalesce(numero_fatura_provedor, p_numero_fatura_provedor)
     where id = v_c.id;
  end if;

  perform privado.registrar_falha_execucao(
    'pedido_cobranca',
    'cobranca_revisao_manual',
    jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, 'revisao_manual'))
  );

  update privado.pagamento_pedido_cobranca
     set estado = 'revisao_manual',
         falhas_consulta = 0,
         proxima_consulta_em = null,
         ultimo_http = p_http,
         ultimo_motivo = coalesce(v_motivo, 'revisao_manual'),
         atualizado_em = v_agora
   where id = v_p.id
   returning * into v_atualizado;

  return v_atualizado;
end $$;

-- ── 6. A8c: saída de operação para cobrança em revisao_manual sem dinheiro ───
create function privado.encerrar_cobranca_revisao_sem_dinheiro(
  p_cobranca_id uuid,
  p_quem text,
  p_conferencia text,
  p_motivo text
)
returns privado.pagamento_cobranca
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_c privado.pagamento_cobranca;
  v_p privado.pagamento_pedido_cobranca;
  v_post_pode_ter_saido boolean := false;
begin
  if p_cobranca_id is null then
    perform public.erro(422, 'cobranca_invalida');
  end if;
  if p_quem is null or p_quem !~ '^[a-z0-9][a-z0-9_.:-]{1,63}$' then
    perform public.erro(422, 'quem_invalido');
  end if;
  if p_conferencia is null or length(btrim(p_conferencia)) not between 1 and 200 then
    perform public.erro(422, 'conferencia_invalida');
  end if;
  if p_motivo is null or p_motivo not in (
    'sem_cobranca_no_asaas',
    'cobranca_expirada_no_asaas',
    'falha_antes_do_envio'
  ) then
    perform public.erro(422, 'motivo_invalido');
  end if;

  select * into v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id
     for update;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Idempotência: decisão já registrada nunca muda.
  if v_c.revisao_sem_dinheiro_em is not null then
    if v_c.revisao_sem_dinheiro_motivo = p_motivo then
      return v_c;
    end if;
    perform public.erro(409, 'decisao_divergente');
  end if;

  if v_c.cobranca_estado <> 'revisao_manual' then
    perform public.erro(409, 'cobranca_nao_em_revisao_manual');
  end if;
  if v_c.recebimento_gravado or v_c.turno_id is not null then
    perform public.erro(409, 'cobranca_com_recebimento_ou_turno');
  end if;
  if exists (select 1 from privado.pagamento_intencao_estorno i where i.cobranca_id = v_c.id)
     or exists (select 1 from privado.pagamento_contestacao_provedor k where k.cobranca_id = v_c.id) then
    perform public.erro(409, 'cobranca_com_estorno_ou_contestacao');
  end if;

  select * into v_p
    from privado.pagamento_pedido_cobranca
   where cobranca_id = v_c.id
     for update;

  v_post_pode_ter_saido := (v_c.provedor_cobranca_id is not null)
    or (v_p.id is not null and v_p.envio_iniciado_em is not null);

  if v_post_pode_ter_saido then
    if p_motivo = 'falha_antes_do_envio' then
      perform public.erro(409, 'envio_ja_iniciado_exige_conferencia_asaas');
    end if;
    if v_agora < coalesce(v_p.envio_iniciado_em, v_c.criada_em) + interval '24 hours' then
      perform public.erro(409, 'aguardar_24h_apos_envio');
    end if;
  end if;

  perform set_config('frila.encerrando_cobranca_sem_dinheiro', 'sim', true);
  update privado.pagamento_cobranca
     set cobranca_estado = 'expirada',
         revisao_sem_dinheiro_em = v_agora,
         revisao_sem_dinheiro_por = p_quem,
         revisao_sem_dinheiro_conferencia = btrim(p_conferencia),
         revisao_sem_dinheiro_motivo = p_motivo
   where id = v_c.id
  returning * into v_c;
  perform set_config('frila.encerrando_cobranca_sem_dinheiro', '', true);

  update privado.pagamento_reconciliacao
     set encerrada_em = coalesce(encerrada_em, v_agora),
         proxima_consulta_em = null,
         reservada_ate = null,
         consulta_iniciada_em = null,
         consulta_marca = null,
         atualizado_em = v_agora
   where cobranca_id = v_c.id
     and encerrada_em is null;

  return v_c;
end $$;

-- ── 7. A7 (rede de segurança): pagamento em dobro em processar_devolucao_sem_turno ─
create or replace function privado.processar_devolucao_sem_turno()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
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
  v_turno_na_posicao boolean;
  v_pagamento_em_dobro boolean;
begin
  -- Respeita processamento_ativo, estorno_ativo e teto configurado.
  select devolucao_automatica_teto_centavos
    into v_teto
    from privado.pagamento_configuracao
   where id
     and processamento_ativo
     and estorno_ativo
     for no key update;
  if v_teto is null then return false; end if;

  select * into v_d
    from privado.pagamento_devolucao_pendente d
   where d.origem = 'pagamento_sem_turno'
     and d.situacao = 'aguarda_operacao'
     and d.automatica_permitida
     and d.motivo is null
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

    v_turno_na_posicao := exists (select 1 from public.turno t where t.posicao_id = v_c.posicao_id);
    -- A7: só é pagamento em dobro se existir OUTRA cobrança `recebida` com `turno_id` na mesma posição.
    v_pagamento_em_dobro := v_c.turno_id is null
      and v_turno_na_posicao
      and exists (
        select 1
          from privado.pagamento_cobranca c2
         where c2.posicao_id = v_c.posicao_id
           and c2.id <> v_c.id
           and c2.cobranca_estado = 'recebida'
           and c2.turno_id is not null
      );

    if v_pagamento_em_dobro and not exists (
      select 1
        from privado.falha_execucao f
       where f.origem = 'pedido_estorno'
         and f.codigo = 'pagamento_em_dobro_detectado'
         and f.detalhes ->> 'cobranca_id' = v_c.id::text
    ) then
      perform privado.registrar_falha_execucao(
        'pedido_estorno',
        'pagamento_em_dobro_detectado',
        jsonb_build_object('cobranca_id', v_c.id, 'posicao_id', v_c.posicao_id)
      );
    end if;

    v_motivo := case
      when v_c.turno_id is not null or (v_turno_na_posicao and not v_pagamento_em_dobro)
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
         set situacao = 'processada',
             pedido_id = v_p.id,
             motivo = case when v_pagamento_em_dobro then 'pagamento_em_dobro' else motivo end,
             processada_em = v_agora
       where id = v_d.id;
    end if;
  exception when others then
    if sqlstate in ('40P01', '40001', '55P03') then return false; end if;
    get stacked diagnostics v_erro = message_text;
    v_erro := privado.codigo_do_erro(v_erro, sqlstate);
    update privado.pagamento_devolucao_pendente set motivo = v_erro where id = v_d.id;
    perform privado.registrar_falha_execucao('pedido_estorno', 'devolucao_nao_registrada',
      jsonb_build_object('cobranca_id', v_d.cobranca_id, 'motivo', v_erro));
  end;

  return true;
end $$;

-- ── 8. A9: incluir revisao_manual sem recebimento (cadência 6h, fim em 7 dias com alerta) ─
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
  v_cob_rec_gravado boolean;
  v_cob_prov_atual text;
  v_cob_emissora_atual text;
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

  -- A9: encerra reconciliação de revisao_manual sem recebimento após 7 dias, sempre emitindo 1 alerta.
  for v_cand in
    select c.id as cob_id
      from privado.pagamento_cobranca c
      left join privado.pagamento_pedido_cobranca p on p.cobranca_id = c.id
      left join privado.pagamento_reconciliacao r on r.cobranca_id = c.id
     where c.cobranca_estado = 'revisao_manual'
       and not c.recebimento_gravado
       and (r.encerrada_em is null)
       and (
         c.provedor_cobranca_id is not null
         or p.estado in ('enviando', 'incerto', 'confirmado', 'revisao_manual')
       )
       and coalesce(p.envio_iniciado_em, c.criada_em) + interval '7 days' <= v_agora
     order by c.id
  loop
    insert into privado.pagamento_reconciliacao (cobranca_id, etapa, proxima_consulta_em, encerrada_em, atualizado_em)
    values (v_cand.cob_id, 5, null, v_agora, v_agora)
    on conflict on constraint pagamento_reconciliacao_pkey do update
       set encerrada_em = coalesce(privado.pagamento_reconciliacao.encerrada_em, v_agora),
           proxima_consulta_em = null,
           reservada_ate = null,
           consulta_iniciada_em = null,
           consulta_marca = null,
           atualizado_em = v_agora;

    if not exists (
      select 1
        from privado.falha_execucao f
       where f.origem = 'aplicar_avisos'
         and f.codigo = 'revisao_manual_reconciliacao_encerrada'
         and f.detalhes ->> 'cobranca_id' = v_cand.cob_id::text
    ) then
      perform privado.registrar_falha_execucao(
        'aplicar_avisos',
        'revisao_manual_reconciliacao_encerrada',
        jsonb_build_object('cobranca_id', v_cand.cob_id, 'prazo_dias', 7)
      );
    end if;
  end loop;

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
       and (
         c.cobranca_estado in ('aguardando_pix', 'expirada')
         or (c.cobranca_estado = 'revisao_manual' and not c.recebimento_gravado)
       )
       and (
         c.provedor_cobranca_id is not null
         or p.estado in ('enviando', 'incerto', 'confirmado', 'revisao_manual')
       )
       and (
         (
           c.cobranca_estado = 'aguardando_pix'
           and c.reserva_ate <= v_agora
           and v_agora < c.reserva_limite_em
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
         )
         or (
           c.cobranca_estado = 'aguardando_pix'
           and v_agora < c.reserva_ate
           and c.pix_expira_em <= v_agora + p_janela_antes
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
           and (r.ultima_consulta_em is null or r.ultima_consulta_em <= v_agora - interval '1 minute')
         )
         or (
           c.cobranca_estado = 'expirada'
           and c.reserva_ate <= v_agora
           and coalesce(r.proxima_consulta_em, c.reserva_ate) <= v_agora
         )
         or (
           -- A9: revisao_manual sem recebimento: cadência baixa (6h) até 7 dias.
           c.cobranca_estado = 'revisao_manual'
           and not c.recebimento_gravado
           and coalesce(p.envio_iniciado_em, c.criada_em) + interval '7 days' > v_agora
           and (r.ultima_consulta_em is null or r.ultima_consulta_em <= v_agora - interval '6 hours')
           and (r.proxima_consulta_em is null or r.proxima_consulta_em <= v_agora)
         )
       )
     order by
       case
         when c.cobranca_estado = 'aguardando_pix'
              and c.reserva_ate <= v_agora
              and v_agora < c.reserva_limite_em
           then 0
         when c.cobranca_estado = 'revisao_manual'
           then 2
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
        when v_cand.eh_consulta_final or v_cand.cob_estado = 'revisao_manual' then v_agora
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

    select c.cobranca_estado, c.recebimento_gravado, c.provedor_cobranca_id, c.conta_emissora_id
      into v_cob_estado_atual, v_cob_rec_gravado, v_cob_prov_atual, v_cob_emissora_atual
      from privado.pagamento_cobranca c
     where c.id = v_cand.cob_id;

    if v_rec.encerrada_em is not null
       or (v_rec.reservada_ate is not null and v_rec.reservada_ate > v_agora)
       or (v_rec.proxima_consulta_em is not null and v_rec.proxima_consulta_em > v_agora)
       or (v_cob_estado_atual = 'revisao_manual' and v_rec.ultima_consulta_em is not null and v_rec.ultima_consulta_em > v_agora - interval '6 hours')
       or (not v_cand.eh_consulta_final and v_cob_estado_atual <> 'revisao_manual' and v_cand.cob_reserva_ate > v_agora and v_rec.ultima_consulta_em is not null and v_rec.ultima_consulta_em > v_agora - interval '1 minute')
       or v_cob_estado_atual is null
       or (v_cob_estado_atual not in ('aguardando_pix', 'expirada') and not (v_cob_estado_atual = 'revisao_manual' and not coalesce(v_cob_rec_gravado, true))) then
      continue;
    end if;

    v_marca := gen_random_uuid();

    update privado.pagamento_reconciliacao r
       set reservada_ate = v_agora + interval '60 seconds',
           consulta_iniciada_em = v_agora,
           consulta_marca = v_marca,
           proxima_consulta_em = case
             when v_cob_estado_atual = 'revisao_manual' then v_agora + interval '6 hours'
             else r.proxima_consulta_em
           end,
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

-- ── 9. H1: anotar episódio de carteira na reconciliação/avisos ───────────────
create function privado.anotar_carteira_reconciliacao(
  p_conta_emissora_id text,
  p_motivo text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_motivo text := nullif(left(regexp_replace(lower(btrim(p_motivo)), '[^a-z0-9_.:-]', '_', 'g'), 120), '');
  v_alerta boolean;
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_invalida');
  end if;

  select alerta_carteira into v_alerta
    from privado.pagamento_reconciliacao_estado
   where id
     for update;

  if v_motivo is null then
    if coalesce(v_alerta, false) then
      update privado.pagamento_reconciliacao_estado
         set alerta_carteira = false, atualizado_em = v_agora
       where id;
    end if;
    return;
  end if;

  if not coalesce(v_alerta, false) then
    update privado.pagamento_reconciliacao_estado
       set alerta_carteira = true, atualizado_em = v_agora
     where id;

    perform privado.registrar_falha_execucao(
      'aplicar_avisos',
      'conta_da_reconciliacao_nao_conferida',
      jsonb_build_object('conta_emissora_id', btrim(p_conta_emissora_id), 'motivo', v_motivo)
    );
  end if;
end $$;

-- ── 10. Permissões ───────────────────────────────────────────────────────────
revoke all on function
  privado.validar_mudanca_cobranca(),
  privado.registrar_pedido_cobranca(uuid, text, text, date),
  privado.reivindicar_pedidos_cobranca(integer),
  privado.concluir_pedido_cobranca(uuid, text, text, text, text, integer, text, boolean),
  privado.encerrar_cobranca_revisao_sem_dinheiro(uuid, text, text, text),
  privado.processar_devolucao_sem_turno(),
  privado.listar_cobrancas_para_reconciliacao(integer, interval),
  privado.anotar_carteira_reconciliacao(text, text)
  from public, anon, authenticated;

grant execute on function
  privado.registrar_pedido_cobranca(uuid, text, text, date),
  privado.reivindicar_pedidos_cobranca(integer),
  privado.concluir_pedido_cobranca(uuid, text, text, text, text, integer, text, boolean),
  privado.encerrar_cobranca_revisao_sem_dinheiro(uuid, text, text, text),
  privado.processar_devolucao_sem_turno(),
  privado.listar_cobrancas_para_reconciliacao(integer, interval),
  privado.anotar_carteira_reconciliacao(text, text)
  to service_role;
