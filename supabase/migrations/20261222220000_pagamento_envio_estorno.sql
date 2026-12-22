-- PR-08b: envio do estorno por fila de saída. Só a função interna cria a intenção; nada estorna sozinho.
--
-- Ordem única de travas:
--   pagamento_configuracao -> agenda -> usuario -> pagamento_cobranca -> pagamento_pedido_cobranca
--   -> pagamento_pedido_estorno (e a intenção dele)
--
-- Devolver dinheiro não depende da geração ligada nem de a conta estar ativa. O ENVIO de estorno novo tem
-- chave própria (`estorno_ativo` e ASAAS_ESTORNO_LIGADO, desligadas por padrão); acompanhar o que já saiu
-- segue `processamento_ativo`. Aceito não é devolvido: a intenção só conclui quando o provedor informar.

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
  -- Só completar referências externas, gravar o recebimento e turno_id uma única vez e avançar o estado.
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
       'devolvida_em'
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
       'devolvida_em'
     ])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or (old.turno_id is not null and old.turno_id is distinct from new.turno_id)
     or (old.devolvida_em is not null and old.devolvida_em is distinct from new.devolvida_em)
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
  -- Devolvida só com o total devolvido: o cotado ou, se chegou menos, o que o recebimento gravou.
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

create or replace function privado.conferir_agenda_posicao()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_promovendo text := nullif(current_setting('frila.confirmando_cobranca_id', true), '');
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
       and not (
         v_promovendo is not null
         and c.id::text = v_promovendo
         and c.posicao_id = new.id
         and c.favorecido_profissional_id = new.profissional_id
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

-- ── 1b. Conferência: a devolução que nós pedimos não alerta ─────────────────
create or replace function privado.aplicar_consulta_cobranca_pagamento(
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
  -- pagamento_cobranca -> pagamento_pedido_cobranca -> aviso_processamento ->
  -- pagamento_reconciliacao -> pagamento_reconciliacao_estado.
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
  if p_status_provedor = 'ESTORNO_OU_DISPUTA' then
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
    -- Devolução que nós pedimos: o aviso não conclui nada, só adianta a consulta do pedido. Devolução sem
    -- pedido nosso, ou total maior que o que pedimos, segue alertando. Disputa (chargeback) alerta sempre.
    v_estorno_nosso := p_status_provedor = 'ESTORNO_OU_DISPUTA'
      and coalesce(v_motivo, '') in ('refunded', 'refund_requested', 'refund_in_progress')
      and exists (select from privado.pagamento_pedido_estorno e
                   where e.cobranca_id = v_c.id and e.estado in ('enviando', 'incerto', 'aguardando', 'concluido'))
      and (v_motivo <> 'refunded' or
        (select sum(e.valor_centavos) from privado.pagamento_pedido_estorno e
          where e.cobranca_id = v_c.id and e.estado in ('enviando', 'incerto', 'aguardando', 'concluido'))
        >= least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos));

    if v_estorno_nosso then
      update privado.pagamento_pedido_estorno
         set proxima_em = least(proxima_em, v_agora), atualizado_em = v_agora
       where cobranca_id = v_c.id and estado in ('incerto', 'aguardando');
    else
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
  end if;

  update privado.pagamento_reconciliacao_estado
     set falhas_provedor = 0,
         alerta_episodio_emitido = false,
         atualizado_em = v_agora
   where id and (falhas_provedor > 0 or alerta_episodio_emitido);

  return v_resultado;
end $$;

-- ── 2. Saldo da emissora ────────────────────────────────────────────────────
-- Sem valor no código e sem padrão: faltando um dos dois, nenhum estorno é enviado.
alter table privado.pagamento_configuracao
  add column estorno_ativo boolean not null default false,
  add column estorno_margem_centavos bigint,
  add column estorno_reserva_minima_centavos bigint,
  add constraint pagamento_estorno_margem_valida check (estorno_margem_centavos >= 0),
  add constraint pagamento_estorno_reserva_valida check (estorno_reserva_minima_centavos >= 0);

-- Uma linha por emissora: o alerta de reserva baixa sai uma vez por episódio.
create table privado.pagamento_estorno_reserva (
  conta_emissora_id text primary key,
  alerta_emitido boolean not null default false,
  alerta_carteira boolean not null default false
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
  -- Quem soltou o lugar, o que conferiu no provedor e por quê.
  lugar_liberado_em timestamptz,
  lugar_liberado_por text,
  lugar_conferencia text,
  lugar_motivo text,
  constraint pagamento_estorno_pedido_liberacao_registrada check (
    num_nonnulls(lugar_liberado_em, lugar_liberado_por, lugar_conferencia, lugar_motivo) in (0, 4)
  ),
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

create function privado.recusar_devolucao(p_pedido_id uuid, p_motivo text)
returns privado.pagamento_pedido_estorno language plpgsql security definer set search_path = '' as $$
declare
  v_p privado.pagamento_pedido_estorno;
begin
  update privado.pagamento_pedido_estorno
     set estado = 'recusado', proxima_em = null, ultimo_motivo = p_motivo,
         atualizado_em = privado.agora()
   where id = p_pedido_id
  returning * into v_p;
  update privado.pagamento_intencao_estorno set estado = 'recusada' where id = v_p.intencao_id;
  perform privado.registrar_falha_execucao(
    'pedido_estorno', 'devolucao_recusada',
    jsonb_build_object('cobranca_id', v_p.cobranca_id, 'motivo', p_motivo));
  return v_p;
end $$;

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
  v_recusa text;
begin
  if p_cobranca_id is null or p_chave is null or p_valor_centavos is null or p_repasse_centavos is null then
    perform public.erro(422, 'campo_invalido');
  end if;

  -- Ordem das travas: posição, turno, cobrança. O check-in trava só o turno.
  perform 1 from public.posicao p
    where p.id = (select c.posicao_id from privado.pagamento_cobranca c where c.id = p_cobranca_id)
      for share;
  perform 1 from public.turno t
    where t.id = (select c.turno_id from privado.pagamento_cobranca c where c.id = p_cobranca_id)
      for share;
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

  -- `recebida`, ou em revisão com o recebimento gravado. Sem prova de que o dinheiro entrou, recusar.
  if not v_c.recebimento_gravado or v_c.cobranca_estado not in ('recebida', 'revisao_manual')
     or v_c.provedor_cobranca_id is null then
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

  if p_valor_centavos < 1 or p_valor_centavos > least(v_q.valor_total_centavos, v_c.recebimento_valor_centavos) - v_devolvido then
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

  -- A recusa fica gravada, com motivo e alerta: um erro desfaria o próprio alerta.
  v_recusa := privado.motivo_recusa_devolucao(p_cobranca_id);
  if v_recusa is not null then
    v_p := privado.recusar_devolucao(v_p.id, v_recusa);
  end if;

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
  if not exists (select 1 from privado.pagamento_configuracao where id and processamento_ativo) then
    return;
  end if;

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

-- Devolver QUALQUER valor de cobrança `recebida` só é automático com o turno comprovadamente desfeito antes do
-- início, por ato de pessoa e sem check-in. Nulo: pode. Senão, o motivo da recusa. `autor_id` e `falta`
-- não provam nada: o fechamento automático grava o próprio profissional como autor. Quem chama já travou a
-- posição e a cobrança. O estorno nunca cancela turno.
create function privado.motivo_recusa_devolucao(p_cobranca_id uuid)
returns text language sql security definer set search_path = '' as $$
  select case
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
   where c.id = p_cobranca_id
     and c.cobranca_estado = 'recebida'
$$;

-- Um critério só de quem concorre ao envio: a hora chegou, ou espera apenas pela nossa leitura de saldo.
create function privado.estorno_concorre(p privado.pagamento_pedido_estorno)
returns boolean language sql stable set search_path = '' as $$
  select p.estado in ('pendente', 'aguardando_saldo') and (p.proxima_em <= privado.agora() or p.faltas_saldo > 0)
$$;

-- Hora de ler o saldo: pedido novo, na hora; quem só espera saldo segue a próxima tentativa do mais antigo.
create function privado.estorno_dispara_leitura(p privado.pagamento_pedido_estorno)
returns boolean language sql stable set search_path = '' as $$
  select privado.estorno_concorre(p) and p.proxima_em <= privado.agora()
     and (p.faltas_saldo = 0 or not exists (
       select from privado.pagamento_pedido_estorno o
        where o.conta_emissora_id = p.conta_emissora_id and o.estado = 'aguardando_saldo' and o.faltas_saldo > 0
          and (o.criado_em, o.id) < (p.criado_em, p.id)))
$$;

-- Antes de ler o saldo: há o que enviar? Devolve 'ler_saldo' ou o motivo de não enviar.
create function privado.situacao_envio_estorno(p_conta_emissora_id text)
returns text
language sql security definer set search_path = '' as $$
  select case
    when not exists (select from privado.pagamento_pedido_estorno p
                      where privado.estorno_dispara_leitura(p))
      then 'sem_envio'
    when not exists (select from privado.pagamento_configuracao c where c.estorno_ativo)
      then 'estorno_desligado'
    when not exists (select from privado.pagamento_configuracao c
                      where c.estorno_margem_centavos is not null and c.estorno_reserva_minima_centavos is not null)
      then 'sem_limite_configurado'
    when not exists (select from privado.pagamento_pedido_estorno p
                      where privado.estorno_dispara_leitura(p)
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
  v_recusa text;
begin
  if p_conta_emissora_id is null or p_saldo_centavos is null then return; end if;
  select c.estorno_margem_centavos, c.estorno_reserva_minima_centavos into v_margem, v_reserva
    from privado.pagamento_configuracao c where c.id and c.estorno_ativo for share;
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
       and privado.estorno_concorre(p)
     order by p.criado_em, p.id
  loop
    -- Posição, turno, cobrança.
    perform 1 from public.posicao x
      where x.id = (select c.posicao_id from privado.pagamento_cobranca c where c.id = v_cand.cobranca_id)
        for share skip locked;
    if not found then continue; end if;
    -- Nunca esperar o turno aqui: `fechar_turnos_passados` trava turno e depois posição. Ocupado, o pedido
    -- fica para a próxima rodada. Em revisão a cobrança não tem turno e segue.
    perform 1 from public.turno t
      where t.id = (select c.turno_id from privado.pagamento_cobranca c where c.id = v_cand.cobranca_id)
        for share skip locked;
    if not found and exists (select from privado.pagamento_cobranca c
                              where c.id = v_cand.cobranca_id and c.turno_id is not null) then
      continue;
    end if;
    perform 1 from privado.pagamento_cobranca where id = v_cand.cobranca_id for no key update skip locked;
    if not found then continue; end if;

    select * into v_p from privado.pagamento_pedido_estorno p
     where p.id = v_cand.id and privado.estorno_concorre(p)
       for update skip locked;
    if not found then continue; end if;

    -- Reconferido sob trava, logo antes de o dinheiro sair.
    v_recusa := privado.motivo_recusa_devolucao(v_p.cobranca_id);
    if v_recusa is not null then
      perform privado.recusar_devolucao(v_p.id, v_recusa);
      continue;
    end if;

    if v_p.valor_centavos + v_margem > p_saldo_centavos then
      if v_p.proxima_em <= v_agora then
        update privado.pagamento_pedido_estorno
           set estado = 'aguardando_saldo',
               faltas_saldo = v_p.faltas_saldo + 1,
               proxima_em = v_agora + case v_p.faltas_saldo
                 when 0 then interval '1 minute'
                 when 1 then interval '2 minutes'
                 when 2 then interval '5 minutes'
                 else interval '10 minutes'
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

-- A chave não é da emissora, ou não deu para conferir: avisa uma vez por episódio. Nulo encerra o episódio.
create function privado.anotar_carteira_estorno(p_conta_emissora_id text, p_motivo text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into privado.pagamento_estorno_reserva (conta_emissora_id) values (p_conta_emissora_id)
    on conflict do nothing;
  update privado.pagamento_estorno_reserva set alerta_carteira = p_motivo is not null
   where conta_emissora_id = p_conta_emissora_id and alerta_carteira is distinct from (p_motivo is not null);
  if found and p_motivo is not null then
    perform privado.registrar_falha_execucao('pedido_estorno', 'conta_do_estorno_nao_conferida',
      jsonb_build_object('motivo', left(regexp_replace(lower(p_motivo), '[^a-z0-9_.:-]', '_', 'g'), 120)));
  end if;
end $$;

-- A operação conferiu no provedor um pedido em revisão e solta o lugar da emissora.
create function privado.liberar_lugar_estorno(
  p_pedido_id uuid,
  p_quem text,
  p_conferencia text,
  p_motivo text
)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if exists (select from unnest(array[p_quem, p_conferencia, p_motivo]) t
              where t is null or length(btrim(t)) not between 1 and 200) then
    perform public.erro(422, 'campo_invalido');
  end if;
  update privado.pagamento_pedido_estorno
     set ocupa_lugar = false,
         lugar_liberado_em = privado.agora(),
         lugar_liberado_por = btrim(p_quem),
         lugar_conferencia = btrim(p_conferencia),
         lugar_motivo = btrim(p_motivo),
         atualizado_em = privado.agora()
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
  v_alertas text[] := array[]::text[];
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
     >= (select least(q.valor_total_centavos, v_c.recebimento_valor_centavos)
           from privado.pagamento_cotacao q where q.id = v_c.cotacao_id) then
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

revoke all on function privado.estorno_concorre(privado.pagamento_pedido_estorno) from public, anon, authenticated;
revoke all on function privado.estorno_dispara_leitura(privado.pagamento_pedido_estorno) from public, anon, authenticated;
revoke all on function privado.motivo_recusa_devolucao(uuid),
  privado.recusar_devolucao(uuid, text) from public, anon, authenticated, service_role;

revoke all on function
  privado.dados_pedido_estorno(uuid, text),
  privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid),
  privado.reivindicar_pedido_estorno(),
  privado.situacao_envio_estorno(text),
  privado.reivindicar_envio_estorno(text, bigint),
  privado.recusar_credencial_estorno(integer),
  privado.liberar_lugar_estorno(uuid, text, text, text),
  privado.anotar_carteira_estorno(text, text),
  privado.concluir_pedido_estorno(uuid, text, integer, text)
from public, anon, authenticated, service_role;

grant execute on function
  privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid),
  privado.reivindicar_pedido_estorno(),
  privado.situacao_envio_estorno(text),
  privado.reivindicar_envio_estorno(text, bigint),
  privado.recusar_credencial_estorno(integer),
  privado.liberar_lugar_estorno(uuid, text, text, text),
  privado.anotar_carteira_estorno(text, text),
  privado.concluir_pedido_estorno(uuid, text, integer, text)
to service_role;
