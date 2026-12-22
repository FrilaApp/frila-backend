-- PR-08b: envio do estorno por fila de saída. Só a função interna cria a intenção; nada estorna sozinho.
--
-- Ordem única de travas:
--   pagamento_configuracao -> agenda -> usuario -> pagamento_cobranca -> pagamento_pedido_cobranca
--   -> pagamento_pedido_estorno (e a intenção dele)
--
-- Devolver dinheiro não depende da geração ligada nem de a conta estar ativa: a chave que desliga o envio
-- é ASAAS_LIGADO, na função. Aceito não é devolvido: a intenção só conclui quando o provedor informar.

-- ── 1. Devolução total libera a posição e a agenda ───────────────────────────
alter table privado.pagamento_cobranca add column devolvida_em timestamptz;

comment on column privado.pagamento_cobranca.devolvida_em is
  'Quando a devolução concluída alcançou o valor total. Gravado uma vez; a cobrança deixa de segurar posição e agenda. O estado dela não muda.';

drop index privado.pagamento_posicao_ativa;
create unique index pagamento_posicao_ativa on privado.pagamento_cobranca(posicao_id)
  where cobranca_estado <> 'expirada' and not revisao_tardia and devolvida_em is null;

-- A agenda também solta a devolvida. A regra é recriada DEPOIS do índice da posição: o Postgres confere na
-- ordem de criação, e "posição já cobrada" (23505) tem de vir antes de "horário ocupado" (23P01).
-- A nova entra antes de a antiga sair; se já houver conflito, a migração falha sem apagar nada.
alter table privado.pagamento_cobranca
  add constraint pagamento_reserva_sem_sobreposicao_v3
  exclude using gist (
    favorecido_profissional_id with =,
    tstzrange(turno_inicio_em, turno_fim_em) with &&
  )
  where (cobranca_estado in ('aguardando_pix', 'recebida') and devolvida_em is null);

alter table privado.pagamento_cobranca
  drop constraint pagamento_reserva_sem_sobreposicao;

alter table privado.pagamento_cobranca
  rename constraint pagamento_reserva_sem_sobreposicao_v3 to pagamento_reserva_sem_sobreposicao;

create or replace function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  -- Só completar referências externas, avançar o estado e marcar a devolução total.
  if (to_jsonb(new) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor','devolvida_em'])
     is distinct from (to_jsonb(old) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor','devolvida_em'])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or (old.devolvida_em is not null and old.devolvida_em is distinct from new.devolvida_em)
     or not (new.cobranca_estado = old.cobranca_estado
       or (old.cobranca_estado = 'aguardando_pix' and new.cobranca_estado in
           ('recebida','expirada','falha_fechada_conciliacao','revisao_manual'))
       or (old.cobranca_estado in ('expirada','falha_fechada_conciliacao') and new.cobranca_estado = 'revisao_manual')
       or (old.cobranca_estado = 'falha_fechada_conciliacao' and new.cobranca_estado = 'recebida')) then
    raise exception 'mudança de cobrança inválida' using errcode = '23514';
  end if;
  if old.devolvida_em is null and new.devolvida_em is not null and
     (select coalesce(sum(i.valor_centavos), 0) from privado.pagamento_intencao_estorno i
       where i.cobranca_id = new.id and i.estado = 'concluida')
     < (select q.valor_total_centavos from privado.pagamento_cotacao q where q.id = new.cotacao_id) then
    raise exception 'devolução incompleta' using errcode = '23514';
  end if;
  -- O chamador não pode marcar uma revisão comum como tardia. A comparação
  -- acima protege este campo antes de derivá-lo da transição real.
  if old.cobranca_estado = 'expirada' and new.cobranca_estado = 'revisao_manual' then
    new.revisao_tardia := true;
  end if;
  return new;
end $$;

create or replace function privado.conferir_agenda_posicao()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select from privado.pagamento_configuracao where id and ativo)
     and not exists (select from privado.pagamento_cobranca where cobranca_estado in ('aguardando_pix', 'recebida')) then
    return new;
  end if;
  perform privado.travar_agenda_pagamento(new.profissional_id);
  if exists (
    select from privado.pagamento_cobranca c
     where (
       c.cobranca_estado = 'aguardando_pix'
       and c.pix_expira_em > privado.agora()
       and (
         c.posicao_id = new.id
         or (
           c.favorecido_profissional_id = new.profissional_id
           and tstzrange(c.turno_inicio_em, c.turno_fim_em) && tstzrange(new.inicio_em, new.fim_em)
         )
       )
     ) or (
       c.cobranca_estado = 'recebida'
       and c.devolvida_em is null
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

-- ── 2. Saldo da emissora ────────────────────────────────────────────────────
-- Sem valor no código e sem padrão: faltando um dos dois, nenhum estorno é enviado.
alter table privado.pagamento_configuracao
  add column estorno_margem_centavos bigint,
  add column estorno_reserva_minima_centavos bigint,
  add constraint pagamento_estorno_margem_valida check (estorno_margem_centavos >= 0),
  add constraint pagamento_estorno_reserva_valida check (estorno_reserva_minima_centavos >= 0);

-- Uma linha por emissora: o alerta de reserva baixa sai uma vez por episódio.
create table privado.pagamento_estorno_reserva (
  conta_emissora_id text primary key,
  alerta_emitido boolean not null default false
);
alter table privado.pagamento_estorno_reserva enable row level security;
revoke all on privado.pagamento_estorno_reserva from public, anon, authenticated, service_role;

-- ── 3. Fila de saída do estorno ─────────────────────────────────────────────
create table privado.pagamento_pedido_estorno (
  id uuid primary key default gen_random_uuid(),
  intencao_id uuid not null constraint pagamento_estorno_pedido_intencao_unica unique
    references privado.pagamento_intencao_estorno(id),
  cobranca_id uuid not null references privado.pagamento_cobranca(id),
  chave uuid not null constraint pagamento_estorno_pedido_chave_unica unique,
  conta_emissora_id text not null,
  valor_centavos bigint not null,
  repasse_centavos bigint not null,
  estado text not null default 'pendente',
  visto_no_provedor boolean not null default false,
  envio_iniciado_em timestamptz,
  consultas integer not null default 0,
  recusas_saldo integer not null default 0,
  -- Lugar único da emissora: enviando, incerto, ou sem prova de que o débito já apareceu no saldo.
  ocupa_lugar boolean not null default false,
  alerta_lugar boolean not null default false,
  -- Falta de saldo lida por nós: não conta como tentativa nem como recusa do provedor.
  faltas_saldo integer not null default 0,
  proxima_em timestamptz default privado.agora(),
  ultimo_http integer,
  ultimo_motivo text,
  criado_em timestamptz not null default privado.agora(),
  atualizado_em timestamptz not null default privado.agora(),
  constraint pagamento_estorno_pedido_valores_validos check (
    valor_centavos > 0 and repasse_centavos between 0 and valor_centavos
  ),
  constraint pagamento_estorno_pedido_estado_valido check (
    estado in ('pendente', 'enviando', 'incerto', 'aguardando', 'aguardando_saldo',
               'concluido', 'recusado', 'revisao_manual')
  ),
  constraint pagamento_estorno_pedido_contadores_validos check (
    consultas >= 0 and recusas_saldo >= 0 and faltas_saldo >= 0
  ),
  constraint pagamento_estorno_pedido_lugar_valido check (
    not ocupa_lugar or estado in ('enviando', 'incerto', 'aguardando', 'revisao_manual')
  ),
  constraint pagamento_estorno_pedido_motivo_sanitizado check (
    ultimo_motivo is null or ultimo_motivo ~ '^[a-z0-9_.:-]{1,120}$'
  )
);

comment on table privado.pagamento_pedido_estorno is
  'Fila de saída do estorno. Um POST por envio; resultado incerto só é consultado. Sem dados pessoais (RN15).';

create index pagamento_estorno_pedido_fila_idx on privado.pagamento_pedido_estorno (proxima_em, criado_em)
  where estado in ('pendente', 'enviando', 'incerto', 'aguardando', 'aguardando_saldo');
create unique index pagamento_estorno_um_por_emissora on privado.pagamento_pedido_estorno (conta_emissora_id)
  where ocupa_lugar;

alter table privado.pagamento_pedido_estorno enable row level security;
revoke all on privado.pagamento_pedido_estorno from public, anon, authenticated, service_role;

-- ── 4. Registrar o pedido (única porta; quem decide estornar é quem chama) ──
create function privado.registrar_pedido_estorno(
  p_cobranca_id uuid,
  p_valor_centavos bigint,
  p_repasse_centavos bigint,
  p_chave uuid
)
returns privado.pagamento_pedido_estorno
language plpgsql security definer set search_path = '' as $$
declare
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_p privado.pagamento_pedido_estorno;
  v_intencao uuid;
  v_devolvido bigint;
  v_repasse_devolvido bigint;
begin
  if p_cobranca_id is null or p_chave is null or p_valor_centavos is null or p_repasse_centavos is null then
    perform public.erro(422, 'campo_invalido');
  end if;

  select * into v_c from privado.pagamento_cobranca where id = p_cobranca_id for no key update;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;

  select * into v_p from privado.pagamento_pedido_estorno where chave = p_chave;
  if found then
    if v_p.cobranca_id = p_cobranca_id and v_p.valor_centavos = p_valor_centavos
       and v_p.repasse_centavos = p_repasse_centavos then
      return v_p;
    end if;
    perform public.erro(409, 'parametros_divergentes');
  end if;

  -- `revisao_manual` só quando houver recebimento gravado (PR-09d). Até lá, recusar.
  if v_c.cobranca_estado <> 'recebida' or v_c.provedor_cobranca_id is null then
    perform public.erro(409, 'cobranca_sem_recebimento');
  end if;

  if exists (select from privado.pagamento_intencao_estorno i
              where i.cobranca_id = p_cobranca_id and i.estado not in ('concluida', 'recusada')) then
    perform public.erro(409, 'estorno_em_andamento');
  end if;

  select * into strict v_q from privado.pagamento_cotacao where id = v_c.cotacao_id;
  select coalesce(sum(i.valor_centavos), 0), coalesce(sum(p.repasse_centavos), 0)
    into v_devolvido, v_repasse_devolvido
    from privado.pagamento_intencao_estorno i
    left join privado.pagamento_pedido_estorno p on p.intencao_id = i.id
   where i.cobranca_id = p_cobranca_id and i.estado = 'concluida';

  if p_valor_centavos < 1 or p_valor_centavos > v_q.valor_total_centavos - v_devolvido then
    perform public.erro(422, 'valor_invalido');
  end if;
  if p_repasse_centavos < 0
     or p_repasse_centavos > least(p_valor_centavos, v_q.repasse_centavos - v_repasse_devolvido) then
    perform public.erro(422, 'repasse_invalido');
  end if;

  insert into privado.pagamento_intencao_estorno (cobranca_id, valor_centavos)
  values (p_cobranca_id, p_valor_centavos)
  returning id into v_intencao;

  insert into privado.pagamento_pedido_estorno
    (intencao_id, cobranca_id, chave, conta_emissora_id, valor_centavos, repasse_centavos,
     proxima_em, criado_em, atualizado_em)
  values
    (v_intencao, p_cobranca_id, p_chave, v_c.conta_emissora_id, p_valor_centavos, p_repasse_centavos,
     privado.agora(), privado.agora(), privado.agora())
  returning * into v_p;

  return v_p;
end $$;

-- ── 5. Reivindicar, imediatamente antes da chamada externa ──────────────────
-- Dados que a função precisa para julgar os estornos que o provedor mostrar.
create function privado.dados_pedido_estorno(p_pedido_id uuid, p_acao text)
returns table (
  pedido_id uuid,
  acao text,
  provedor_cobranca_id text,
  carteira_destino_id text,
  valor_centavos bigint,
  repasse_centavos bigint,
  estornos_conhecidos integer,
  concluidos_mesmo_valor integer,
  cancelados_mesmo_valor integer
)
language sql stable security definer set search_path = '' as $$
  select p.id, p_acao, c.provedor_cobranca_id, coalesce(pc.carteira_destino_id, c.conta_recebedora_id),
         p.valor_centavos, p.repasse_centavos, k.total, k.concluidos, k.cancelados
    from privado.pagamento_pedido_estorno p
    join privado.pagamento_cobranca c on c.id = p.cobranca_id
    left join privado.pagamento_pedido_cobranca pc on pc.cobranca_id = c.id
    cross join lateral (
      select count(*)::int as total,
             count(*) filter (where i.valor_centavos = p.valor_centavos and i.estado = 'concluida')::int as concluidos,
             count(*) filter (where i.valor_centavos = p.valor_centavos and i.estado = 'recusada')::int as cancelados
        from privado.pagamento_pedido_estorno o
        join privado.pagamento_intencao_estorno i on i.id = o.intencao_id
       where o.cobranca_id = p.cobranca_id and o.id <> p.id and o.visto_no_provedor
    ) k
   where p.id = p_pedido_id
$$;

-- UMA consulta por vez. Nunca envia.
create function privado.reivindicar_pedido_estorno()
returns table (
  pedido_id uuid,
  acao text,
  provedor_cobranca_id text,
  carteira_destino_id text,
  valor_centavos bigint,
  repasse_centavos bigint,
  estornos_conhecidos integer,
  concluidos_mesmo_valor integer,
  cancelados_mesmo_valor integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_cand record;
  v_p privado.pagamento_pedido_estorno;
begin
  -- Envio interrompido no meio do HTTP nunca volta a pendente: só consulta.
  update privado.pagamento_pedido_estorno p
     set estado = 'incerto', proxima_em = v_agora, ultimo_motivo = 'envio_interrompido', atualizado_em = v_agora
   where p.id in (
     select x.id from privado.pagamento_pedido_estorno x
      where x.estado = 'enviando' and x.envio_iniciado_em <= v_agora - interval '60 seconds'
      for update skip locked);

  -- Quem segura o lugar há mais de uma hora sem solução para os outros: alerta uma vez.
  for v_cand in
    update privado.pagamento_pedido_estorno p set alerta_lugar = true
     where p.id in (
       select x.id from privado.pagamento_pedido_estorno x
        where x.ocupa_lugar and not x.alerta_lugar and x.envio_iniciado_em <= v_agora - interval '1 hour'
        for update skip locked)
    returning p.cobranca_id
  loop
    perform privado.registrar_falha_execucao(
      'pedido_estorno', 'estorno_segurando_fila', jsonb_build_object('cobranca_id', v_cand.cobranca_id));
  end loop;

  for v_cand in
    select p.id, p.cobranca_id from privado.pagamento_pedido_estorno p
     where p.estado in ('incerto', 'aguardando') and p.proxima_em <= v_agora
     order by p.proxima_em, p.criado_em, p.id
  loop
    perform 1 from privado.pagamento_cobranca where id = v_cand.cobranca_id for no key update skip locked;
    if not found then continue; end if;

    select * into v_p from privado.pagamento_pedido_estorno p
     where p.id = v_cand.id and p.estado in ('incerto', 'aguardando') and p.proxima_em <= v_agora
       for update skip locked;
    if not found then continue; end if;

    update privado.pagamento_pedido_estorno
       set proxima_em = v_agora + interval '60 seconds', atualizado_em = v_agora
     where id = v_p.id;
    return query select * from privado.dados_pedido_estorno(v_p.id, 'consultar');
    return;
  end loop;
end $$;

-- Antes de ler o saldo: há o que enviar? Devolve 'ler_saldo' ou o motivo de não enviar.
create function privado.situacao_envio_estorno(p_conta_emissora_id text)
returns text
language sql security definer set search_path = '' as $$
  select case
    when not exists (select from privado.pagamento_pedido_estorno p
                      where p.estado in ('pendente', 'aguardando_saldo') and p.proxima_em <= privado.agora())
      then 'sem_envio'
    when not exists (select from privado.pagamento_configuracao c
                      where c.estorno_margem_centavos is not null and c.estorno_reserva_minima_centavos is not null)
      then 'sem_limite_configurado'
    when not exists (select from privado.pagamento_pedido_estorno p
                      where p.estado in ('pendente', 'aguardando_saldo') and p.proxima_em <= privado.agora()
                        and p.conta_emissora_id = p_conta_emissora_id)
      then 'outra_conta'
    when exists (select from privado.pagamento_pedido_estorno p
                  where p.conta_emissora_id = p_conta_emissora_id and p.ocupa_lugar)
      then 'lugar_ocupado'
    else 'ler_saldo'
  end
$$;

-- Com o saldo recém-lido: reivindica o mais antigo que cabe. Um grande sem saldo não impede um menor.
create function privado.reivindicar_envio_estorno(p_conta_emissora_id text, p_saldo_centavos bigint)
returns table (
  pedido_id uuid,
  acao text,
  provedor_cobranca_id text,
  carteira_destino_id text,
  valor_centavos bigint,
  repasse_centavos bigint,
  estornos_conhecidos integer,
  concluidos_mesmo_valor integer,
  cancelados_mesmo_valor integer
)
language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_margem bigint;
  v_reserva bigint;
  v_cand record;
  v_p privado.pagamento_pedido_estorno;
begin
  if p_conta_emissora_id is null or p_saldo_centavos is null then return; end if;
  select c.estorno_margem_centavos, c.estorno_reserva_minima_centavos into v_margem, v_reserva
    from privado.pagamento_configuracao c where c.id for share;
  if v_margem is null or v_reserva is null then return; end if;
  -- Sem esperar: quem chega junto sai sem nada. A garantia é o índice de um por emissora.
  if not pg_try_advisory_xact_lock(hashtext('frila_estorno_emissora'), hashtext(p_conta_emissora_id)) then
    return;
  end if;

  insert into privado.pagamento_estorno_reserva (conta_emissora_id) values (p_conta_emissora_id)
    on conflict do nothing;
  if p_saldo_centavos < v_reserva then
    update privado.pagamento_estorno_reserva set alerta_emitido = true
     where conta_emissora_id = p_conta_emissora_id and not alerta_emitido;
    if found then
      perform privado.registrar_falha_execucao('pedido_estorno', 'reserva_emissora_baixa', '{}'::jsonb);
    end if;
  else
    update privado.pagamento_estorno_reserva set alerta_emitido = false
     where conta_emissora_id = p_conta_emissora_id and alerta_emitido;
  end if;

  if exists (select from privado.pagamento_pedido_estorno p
              where p.conta_emissora_id = p_conta_emissora_id and p.ocupa_lugar) then
    return;
  end if;

  -- Quem espera só pela nossa leitura concorre mesmo antes da hora: o mais antigo que cabe vai primeiro.
  for v_cand in
    select p.id, p.cobranca_id from privado.pagamento_pedido_estorno p
     where p.conta_emissora_id = p_conta_emissora_id
       and p.estado in ('pendente', 'aguardando_saldo')
       and (p.proxima_em <= v_agora or p.faltas_saldo > 0)
     order by p.criado_em, p.id
  loop
    perform 1 from privado.pagamento_cobranca where id = v_cand.cobranca_id for no key update skip locked;
    if not found then continue; end if;

    select * into v_p from privado.pagamento_pedido_estorno p
     where p.id = v_cand.id and p.estado in ('pendente', 'aguardando_saldo')
       and (p.proxima_em <= v_agora or p.faltas_saldo > 0)
       for update skip locked;
    if not found then continue; end if;

    if v_p.valor_centavos + v_margem > p_saldo_centavos then
      if v_p.proxima_em <= v_agora then
        update privado.pagamento_pedido_estorno
           set estado = 'aguardando_saldo',
               faltas_saldo = v_p.faltas_saldo + 1,
               proxima_em = v_agora + case v_p.faltas_saldo
                 when 0 then interval '1 minute'
                 when 1 then interval '5 minutes'
                 when 2 then interval '15 minutes'
                 else interval '1 hour'
               end,
               ultimo_motivo = 'saldo_lido_insuficiente',
               atualizado_em = v_agora
         where id = v_p.id;
        if v_p.faltas_saldo = 0 then
          perform privado.registrar_falha_execucao(
            'pedido_estorno', 'estorno_aguardando_saldo', jsonb_build_object('cobranca_id', v_p.cobranca_id));
        end if;
      end if;
      continue;
    end if;

    update privado.pagamento_pedido_estorno
       set estado = 'enviando', ocupa_lugar = true, alerta_lugar = false, faltas_saldo = 0,
           envio_iniciado_em = v_agora, atualizado_em = v_agora
     where id = v_p.id;
    return query select * from privado.dados_pedido_estorno(v_p.id, 'enviar');
    return;
  end loop;
end $$;

-- A leitura do saldo foi recusada por credencial: para a geração e os envios, e avisa.
create function privado.recusar_credencial_estorno(p_http integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update privado.pagamento_configuracao set ativo = false where id;
  perform privado.registrar_falha_execucao(
    'pedido_estorno', 'credencial_provedor_recusada', jsonb_build_object('http', p_http));
end $$;

-- A operação conferiu no provedor um pedido em revisão e solta o lugar da emissora.
create function privado.liberar_lugar_estorno(p_pedido_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update privado.pagamento_pedido_estorno
     set ocupa_lugar = false, atualizado_em = privado.agora()
   where id = p_pedido_id and estado = 'revisao_manual' and ocupa_lugar;
  if not found then perform public.erro(409, 'sem_lugar_para_liberar'); end if;
end $$;

-- ── 6. Aplicar o resultado ──────────────────────────────────────────────────
-- Resultados: concluido, aguardando_autorizacao, em_processamento, estado_desconhecido, cancelado
-- (vistos no provedor); ausente, incerto (consulta); nao_enviado, saldo_insuficiente, recusado (envio,
-- provado que nada foi criado); credencial_recusada; credencial_na_conferencia (o POST saiu e foi recusado,
-- mas a consulta seguinte não passou); revisao_sem_envio (divergência antes do POST); revisao_manual.
create function privado.concluir_pedido_estorno(
  p_pedido_id uuid,
  p_resultado text,
  p_http integer default null,
  p_motivo text default null
)
returns privado.pagamento_pedido_estorno
language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_cobranca uuid;
  v_prof uuid;
  v_c privado.pagamento_cobranca;
  v_p privado.pagamento_pedido_estorno;
  v_motivo text := nullif(left(regexp_replace(lower(btrim(p_motivo)), '[^a-z0-9_.:-]', '_', 'g'), 120), '');
  v_visto boolean := p_resultado in
    ('concluido', 'aguardando_autorizacao', 'em_processamento', 'estado_desconhecido', 'cancelado');
  v_estado text;
  v_intencao text;       -- estado novo da intenção; null deixa como está
  v_proxima timestamptz; -- null encerra a fila
  v_consultas integer;
  v_saldo integer;
  v_alertas text[] := '{}';
  v_alerta text;
  v_ocupa boolean;
  v_credencial boolean := p_resultado in ('credencial_recusada', 'credencial_na_conferencia');
begin
  if p_resultado is null or p_resultado not in
     ('concluido', 'aguardando_autorizacao', 'em_processamento', 'estado_desconhecido', 'cancelado',
      'ausente', 'incerto', 'nao_enviado', 'saldo_insuficiente', 'recusado', 'credencial_recusada',
      'credencial_na_conferencia', 'revisao_sem_envio', 'revisao_manual') then
    perform public.erro(422, 'resultado_invalido');
  end if;

  select p.cobranca_id, c.favorecido_profissional_id into v_cobranca, v_prof
    from privado.pagamento_pedido_estorno p
    join privado.pagamento_cobranca c on c.id = p.cobranca_id
   where p.id = p_pedido_id;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;

  -- A configuração é a primeira trava; só é desligada depois de saber que o pedido não terminou.
  if v_credencial then
    perform 1 from privado.pagamento_configuracao where id for no key update;
  end if;
  if p_resultado = 'concluido' then
    perform privado.travar_agenda_pagamento(v_prof);
  end if;
  select * into strict v_c from privado.pagamento_cobranca where id = v_cobranca for no key update;
  select * into strict v_p from privado.pagamento_pedido_estorno where id = p_pedido_id for update;

  if v_p.estado in ('concluido', 'recusado', 'revisao_manual') then return v_p; end if;

  -- Só quem enviou pode dizer que nada foi criado.
  if p_resultado in ('nao_enviado', 'saldo_insuficiente', 'recusado', 'revisao_sem_envio')
     and v_p.estado not in ('enviando', 'incerto') then
    return v_p;
  end if;

  v_consultas := v_p.consultas;
  v_saldo := v_p.recusas_saldo;
  v_ocupa := v_p.ocupa_lugar;

  -- Credencial recusada para a geração e os envios; os avisos continuam sendo guardados.
  if v_credencial then
    update privado.pagamento_configuracao set ativo = false where id;
  end if;

  case p_resultado
    when 'concluido' then
      v_estado := 'concluido';
      v_intencao := 'concluida';
    when 'cancelado' then
      v_estado := 'recusado';
      v_intencao := 'recusada';
      v_alertas := v_alertas || 'estorno_cancelado_no_provedor'::text;
    when 'recusado' then
      v_estado := 'recusado';
      v_intencao := 'recusada';
      v_alertas := v_alertas || 'estorno_recusado'::text;
    when 'aguardando_autorizacao', 'em_processamento', 'estado_desconhecido' then
      v_estado := 'aguardando';
      v_intencao := case p_resultado
        when 'aguardando_autorizacao' then 'pendente_autorizacao'
        when 'estado_desconhecido' then 'desconhecida'
      end;
      v_consultas := v_p.consultas + 1;
      v_proxima := v_agora + case v_consultas
        when 1 then interval '1 minute'
        when 2 then interval '5 minutes'
        when 3 then interval '15 minutes'
        when 4 then interval '1 hour'
        when 5 then interval '6 hours'
        else interval '24 hours'
      end;
      if v_consultas = 6 then v_alertas := v_alertas || 'estorno_parado_no_provedor'::text; end if;
      if p_resultado = 'estado_desconhecido' and v_p.ultimo_motivo is distinct from 'estado_desconhecido' then
        v_alertas := v_alertas || 'estorno_estado_desconhecido'::text;
      end if;
      -- Só `aguardando autorização` mostrou o débito no saldo; os outros seguem com o lugar.
      if p_resultado = 'aguardando_autorizacao' then v_ocupa := false; end if;
      v_motivo := p_resultado;
    when 'ausente' then
      -- Não aparecer não prova que o POST falhou: nunca reenvia. Esgotado, vai para uma pessoa.
      v_consultas := v_p.consultas + 1;
      v_intencao := 'desconhecida';
      if v_p.visto_no_provedor or v_consultas >= 6 then
        v_estado := 'revisao_manual';
        v_alertas := v_alertas || 'estorno_sem_prova'::text;
      else
        v_estado := 'incerto';
        v_proxima := v_agora + case v_consultas
          when 1 then interval '45 seconds'
          when 2 then interval '2 minutes'
          when 3 then interval '10 minutes'
          when 4 then interval '1 hour'
          else interval '6 hours'
        end;
      end if;
    when 'incerto' then
      -- Falha do POST ou da consulta: não gasta tentativa.
      v_estado := case when v_p.estado = 'aguardando' then 'aguardando' else 'incerto' end;
      v_intencao := case when v_p.estado = 'aguardando' then null else 'desconhecida' end;
      v_proxima := v_agora + case when v_p.estado = 'enviando' then interval '15 seconds'
                                  else interval '5 minutes' end;
    when 'nao_enviado' then
      v_estado := 'pendente';
      v_proxima := v_agora + interval '5 minutes';
    when 'saldo_insuficiente' then
      -- O dinheiro continua devido: a intenção segue aberta, visível, com espera e teto.
      v_saldo := v_p.recusas_saldo + 1;
      if v_saldo >= 8 then
        v_estado := 'revisao_manual';
        v_alertas := v_alertas || 'estorno_sem_saldo_esgotado'::text;
      else
        v_estado := 'aguardando_saldo';
        v_proxima := v_agora + case v_saldo
          when 1 then interval '1 hour'
          when 2 then interval '4 hours'
          when 3 then interval '12 hours'
          else interval '24 hours'
        end;
        if v_saldo = 1 then v_alertas := v_alertas || 'estorno_sem_saldo'::text; end if;
      end if;
    when 'credencial_recusada' then
      v_estado := case v_p.estado when 'enviando' then 'pendente' else v_p.estado end;
      v_proxima := v_agora + interval '1 hour';
      v_alertas := v_alertas || 'credencial_provedor_recusada'::text;
      if v_p.estado = 'enviando' then v_ocupa := false; end if;
    when 'credencial_na_conferencia' then
      v_estado := 'incerto';
      v_intencao := 'desconhecida';
      v_proxima := v_agora + interval '1 hour';
      v_alertas := v_alertas || 'credencial_provedor_recusada'::text;
    when 'revisao_sem_envio' then
      v_estado := 'revisao_manual';
      v_ocupa := false;
      v_alertas := v_alertas || 'estorno_divergente'::text;
    when 'revisao_manual' then
      v_estado := 'revisao_manual';
      v_intencao := case when v_p.estado in ('enviando', 'incerto') then 'desconhecida' end;
      v_alertas := v_alertas || 'estorno_divergente'::text;
  end case;

  if p_resultado in ('concluido', 'cancelado', 'recusado', 'nao_enviado', 'saldo_insuficiente') then
    v_ocupa := false;
  end if;

  if v_intencao is not null then
    update privado.pagamento_intencao_estorno
       set estado = v_intencao
     where id = v_p.intencao_id and estado <> v_intencao;
  end if;

  if v_intencao = 'concluida' and v_c.devolvida_em is null and
     (select coalesce(sum(i.valor_centavos), 0) from privado.pagamento_intencao_estorno i
       where i.cobranca_id = v_c.id and i.estado = 'concluida')
     >= (select q.valor_total_centavos from privado.pagamento_cotacao q where q.id = v_c.cotacao_id) then
    update privado.pagamento_cobranca set devolvida_em = v_agora where id = v_c.id;
  end if;

  foreach v_alerta in array v_alertas loop
    perform privado.registrar_falha_execucao(
      'pedido_estorno', v_alerta,
      jsonb_build_object('cobranca_id', v_c.id, 'http', p_http, 'motivo', coalesce(v_motivo, p_resultado))
    );
  end loop;

  update privado.pagamento_pedido_estorno
     set estado = v_estado,
         visto_no_provedor = visto_no_provedor or v_visto,
         consultas = v_consultas,
         recusas_saldo = v_saldo,
         ocupa_lugar = v_ocupa,
         proxima_em = v_proxima,
         ultimo_http = p_http,
         ultimo_motivo = coalesce(v_motivo, p_resultado),
         atualizado_em = v_agora
   where id = v_p.id
  returning * into v_p;

  return v_p;
end $$;

revoke all on function
  privado.dados_pedido_estorno(uuid, text),
  privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid),
  privado.reivindicar_pedido_estorno(),
  privado.situacao_envio_estorno(text),
  privado.reivindicar_envio_estorno(text, bigint),
  privado.recusar_credencial_estorno(integer),
  privado.liberar_lugar_estorno(uuid),
  privado.concluir_pedido_estorno(uuid, text, integer, text)
from public, anon, authenticated, service_role;

grant execute on function
  privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid),
  privado.reivindicar_pedido_estorno(),
  privado.situacao_envio_estorno(text),
  privado.reivindicar_envio_estorno(text, bigint),
  privado.recusar_credencial_estorno(integer),
  privado.liberar_lugar_estorno(uuid),
  privado.concluir_pedido_estorno(uuid, text, integer, text)
to service_role;
