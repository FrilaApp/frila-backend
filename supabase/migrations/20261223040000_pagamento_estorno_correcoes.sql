-- Correções do fluxo de estorno (A1, A3, A10 + itens 2 e 3 da leitura do CTO), sobre a ponta do #764.
-- Migração nova; nenhuma migração anterior é editada.
--
-- Cobre:
-- - A1: saída de operação para estorno em `revisao_manual` (`encerrar_estorno_revisao_manual`):
--       `nao_saiu` (vistos == outros conhecidos, não visto antes, >= 24h se intenção desconhecida/pendente_autorizacao),
--       `saiu` (vistos == outros + 1, conclui e marca `devolvida_em` se completou),
--       `cancelado_no_provedor` (vistos == outros + 1, recusa intenção e mantém `visto_no_provedor = true`).
--       Contestação aberta NÃO impede registrar o que já aconteceu (barra apenas pedido novo).
-- - A3: porta de operação separada (`registrar_pedido_estorno_operacao`) com marca `dispensa_regra_devolucao`,
--       respeitada também em `reivindicar_envio_estorno`; nunca dispensa travas de valor, intenção em curso nem
--       contestação ABERTA.
-- - Item 2: `concluir_pedido_estorno` aceita `ausente` somente se o pedido ainda está `incerto` ou `aguardando`.
-- - Item 3: marca de episódio `alerta_credencial` por emissora em `pagamento_estorno_reserva` (encerrada na 1ª
--       chamada aceita) + desliga `ativo = false` e `estorno_ativo = false`.
-- - A10: `reivindicar_pedido_estorno(p_conta_emissora_id text)` substitui a assinatura sem parâmetro, filtra
--       por emissora e alerta uma vez por pedido parado de outra emissora (`alerta_outra_emissora`).

-- ── 1. Colunas novas e restrições ────────────────────────────────────────────
alter table privado.pagamento_pedido_estorno
  add column revisao_decisao text,
  add column revisao_decidida_em timestamptz,
  add column revisao_decidida_por text,
  add column revisao_conferencia text,
  add column revisao_estornos_vistos integer,
  add column dispensa_regra_devolucao boolean not null default false,
  add column dispensa_por text,
  add column dispensa_conferencia text,
  add column dispensa_motivo text,
  add column alerta_outra_emissora boolean not null default false,
  add constraint pagamento_estorno_revisao_coerente check (
    (
      revisao_decisao is null
      and revisao_decidida_em is null
      and revisao_decidida_por is null
      and revisao_conferencia is null
      and revisao_estornos_vistos is null
    ) or (
      revisao_decisao in ('saiu', 'nao_saiu', 'cancelado_no_provedor')
      and revisao_decidida_em is not null and isfinite(revisao_decidida_em)
      and revisao_decidida_por is not null and revisao_decidida_por ~ '^[a-z0-9][a-z0-9_.:-]{1,63}$'
      and revisao_conferencia is not null and length(btrim(revisao_conferencia)) between 1 and 200
      and revisao_estornos_vistos is not null and revisao_estornos_vistos >= 0
    )
  ),
  add constraint pagamento_estorno_dispensa_coerente check (
    (
      not dispensa_regra_devolucao
      and dispensa_por is null
      and dispensa_conferencia is null
      and dispensa_motivo is null
    ) or (
      dispensa_regra_devolucao
      and dispensa_por is not null and dispensa_por ~ '^[a-z0-9][a-z0-9_.:-]{1,63}$'
      and dispensa_conferencia is not null and length(btrim(dispensa_conferencia)) between 1 and 200
      and dispensa_motivo in (
        'contestacao_encerrada_a_favor',
        'decisao_operacao_checkin',
        'decisao_operacao_apos_inicio',
        'decisao_operacao_turno_cumprido',
        'acordo_operacao'
      )
    )
  );

alter table privado.pagamento_estorno_reserva
  add column alerta_credencial boolean not null default false;

-- ── 2. Episódio de credencial por emissora (Item 3) ──────────────────────────
create function privado.anotar_credencial_estorno(
  p_conta_emissora_id text,
  p_http integer
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_obrigatoria');
  end if;

  if p_http is not null then
    update privado.pagamento_configuracao
       set ativo = false,
           estorno_ativo = false
     where id;
  end if;

  insert into privado.pagamento_estorno_reserva (conta_emissora_id)
  values (p_conta_emissora_id)
  on conflict do nothing;

  update privado.pagamento_estorno_reserva
     set alerta_credencial = p_http is not null
   where conta_emissora_id = p_conta_emissora_id
     and alerta_credencial is distinct from (p_http is not null);

  if found and p_http is not null then
    perform privado.registrar_falha_execucao(
      'pedido_estorno',
      'credencial_provedor_recusada',
      jsonb_build_object('conta_emissora_id', p_conta_emissora_id, 'http', p_http)
    );
  end if;
end $$;

-- Mantida por compatibilidade: agora também desliga `estorno_ativo`.
create or replace function privado.recusar_credencial_estorno(p_http integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update privado.pagamento_configuracao
     set ativo = false,
         estorno_ativo = false
   where id;
  perform privado.registrar_falha_execucao(
    'pedido_estorno',
    'credencial_provedor_recusada',
    jsonb_build_object('http', p_http)
  );
end $$;

-- ── 3. A1: saída de operação para estorno em `revisao_manual` ────────────────
create function privado.encerrar_estorno_revisao_manual(
  p_pedido_id uuid,
  p_quem text,
  p_conferencia text,
  p_resultado text,
  p_estornos_vistos integer
)
returns privado.pagamento_pedido_estorno
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_cobranca uuid;
  v_prof uuid;
  v_c privado.pagamento_cobranca;
  v_p privado.pagamento_pedido_estorno;
  v_i privado.pagamento_intencao_estorno;
  v_outros_conhecidos integer;
  v_estado_pedido text;
  v_estado_intencao text;
  v_visto boolean;
  v_motivo text;
begin
  if p_pedido_id is null then
    perform public.erro(422, 'campo_invalido');
  end if;
  if p_quem is null or p_quem !~ '^[a-z0-9][a-z0-9_.:-]{1,63}$' then
    perform public.erro(422, 'quem_invalido');
  end if;
  if p_conferencia is null or length(btrim(p_conferencia)) not between 1 and 200 then
    perform public.erro(422, 'conferencia_invalida');
  end if;
  if p_resultado is null or p_resultado not in ('saiu', 'nao_saiu', 'cancelado_no_provedor') then
    perform public.erro(422, 'resultado_invalido');
  end if;
  if p_estornos_vistos is null or p_estornos_vistos < 0 then
    perform public.erro(422, 'estornos_vistos_invalido');
  end if;

  select p.cobranca_id, c.favorecido_profissional_id
    into v_cobranca, v_prof
    from privado.pagamento_pedido_estorno p
    join privado.pagamento_cobranca c on c.id = p.cobranca_id
   where p.id = p_pedido_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Ordem das travas: agenda (se conclui), cobrança, pedido, intenção.
  if p_resultado = 'saiu' then
    perform privado.travar_agenda_pagamento(v_prof);
  end if;
  select * into strict v_c from privado.pagamento_cobranca where id = v_cobranca for no key update;
  select * into strict v_p from privado.pagamento_pedido_estorno where id = p_pedido_id for update;
  select * into strict v_i from privado.pagamento_intencao_estorno where id = v_p.intencao_id for update;

  -- Idempotência: decisão já registrada nunca muda.
  if v_p.revisao_decisao is not null then
    if v_p.revisao_decisao = p_resultado then
      return v_p;
    end if;
    perform public.erro(409, 'decisao_divergente');
  end if;

  if v_p.estado <> 'revisao_manual' then
    perform public.erro(409, 'pedido_nao_em_revisao_manual');
  end if;

  select count(*)::int
    into v_outros_conhecidos
    from privado.pagamento_pedido_estorno o
   where o.cobranca_id = v_p.cobranca_id
     and o.id <> v_p.id
     and o.visto_no_provedor;

  case p_resultado
    when 'nao_saiu' then
      if v_p.visto_no_provedor then
        perform public.erro(409, 'estorno_ja_visto_no_provedor');
      end if;
      if p_estornos_vistos <> v_outros_conhecidos then
        perform public.erro(409, 'estornos_divergentes');
      end if;
      -- Se o POST pode ter saído, exige 24h desde o início do envio para evitar devolução em dobro tardia.
      if v_i.estado in ('desconhecida', 'pendente_autorizacao')
         and (v_p.envio_iniciado_em is null or v_agora < v_p.envio_iniciado_em + interval '24 hours') then
        perform public.erro(409, 'aguardar_24h_apos_envio');
      end if;
      v_estado_pedido := 'recusado';
      v_estado_intencao := 'recusada';
      v_visto := false;
      v_motivo := 'revisao_nao_saiu';

    when 'saiu' then
      if p_estornos_vistos <> v_outros_conhecidos + 1 then
        perform public.erro(409, 'estornos_divergentes');
      end if;
      v_estado_pedido := 'concluido';
      v_estado_intencao := 'concluida';
      v_visto := true;
      v_motivo := 'revisao_saiu';

    when 'cancelado_no_provedor' then
      if p_estornos_vistos <> v_outros_conhecidos + 1 then
        perform public.erro(409, 'estornos_divergentes');
      end if;
      v_estado_pedido := 'recusado';
      v_estado_intencao := 'recusada';
      v_visto := true;
      v_motivo := 'revisao_cancelado_no_provedor';
  end case;

  update privado.pagamento_intencao_estorno
     set estado = v_estado_intencao
   where id = v_p.intencao_id
     and estado <> v_estado_intencao;

  if v_estado_intencao = 'concluida' and v_c.devolvida_em is null and
     (select coalesce(sum(i.valor_centavos), 0)
        from privado.pagamento_intencao_estorno i
       where i.cobranca_id = v_c.id and i.estado = 'concluida')
     >= (select least(q.valor_total_centavos, v_c.recebimento_valor_centavos)
           from privado.pagamento_cotacao q where q.id = v_c.cotacao_id) then
    update privado.pagamento_cobranca set devolvida_em = v_agora where id = v_c.id;
  end if;

  update privado.pagamento_pedido_estorno
     set estado = v_estado_pedido,
         visto_no_provedor = visto_no_provedor or v_visto,
         ocupa_lugar = false,
         proxima_em = null,
         ultimo_motivo = v_motivo,
         revisao_decisao = p_resultado,
         revisao_decidida_em = v_agora,
         revisao_decidida_por = p_quem,
         revisao_conferencia = btrim(p_conferencia),
         revisao_estornos_vistos = p_estornos_vistos,
         atualizado_em = v_agora
   where id = v_p.id
  returning * into v_p;

  return v_p;
end $$;

-- ── 4. A3: porta de operação separada para registrar pedido dispensando regra ─
create function privado.registrar_pedido_estorno_operacao(
  p_cobranca_id uuid,
  p_valor_centavos bigint,
  p_repasse_centavos bigint,
  p_chave uuid,
  p_quem text,
  p_conferencia text,
  p_motivo text
)
returns privado.pagamento_pedido_estorno
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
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
  if p_quem is null or p_quem !~ '^[a-z0-9][a-z0-9_.:-]{1,63}$' then
    perform public.erro(422, 'quem_invalido');
  end if;
  if p_conferencia is null or length(btrim(p_conferencia)) not between 1 and 200 then
    perform public.erro(422, 'conferencia_invalida');
  end if;
  if p_motivo is null or p_motivo not in (
    'contestacao_encerrada_a_favor',
    'decisao_operacao_checkin',
    'decisao_operacao_apos_inicio',
    'decisao_operacao_turno_cumprido',
    'acordo_operacao'
  ) then
    perform public.erro(422, 'motivo_dispensa_invalido');
  end if;

  -- Mesma ordem das travas: posição, turno, cobrança.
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
    if v_p.cobranca_id = p_cobranca_id
       and v_p.valor_centavos = p_valor_centavos
       and v_p.repasse_centavos = p_repasse_centavos
       and v_p.dispensa_regra_devolucao
       and v_p.dispensa_motivo = p_motivo then
      return v_p;
    end if;
    perform public.erro(409, 'parametros_divergentes');
  end if;

  if not v_c.recebimento_gravado or v_c.cobranca_estado not in ('recebida', 'revisao_manual')
     or v_c.provedor_cobranca_id is null then
    perform public.erro(409, 'cobranca_sem_recebimento');
  end if;

  -- Contestação ABERTA nunca é dispensada.
  if privado.cobranca_em_contestacao_aberta(p_cobranca_id) then
    perform public.erro(409, 'contestacao_provedor_aberta');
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

  insert into privado.pagamento_pedido_estorno (
    intencao_id, cobranca_id, chave, conta_emissora_id, valor_centavos, repasse_centavos,
    dispensa_regra_devolucao, dispensa_por, dispensa_conferencia, dispensa_motivo,
    proxima_em, criado_em, atualizado_em
  ) values (
    v_intencao, p_cobranca_id, p_chave, v_c.conta_emissora_id, p_valor_centavos, p_repasse_centavos,
    true, p_quem, btrim(p_conferencia), p_motivo,
    v_agora, v_agora, v_agora
  )
  returning * into v_p;

  return v_p;
end $$;

-- ── 5. A3 (reivindicar_envio_estorno respeita dispensa, mas barra disputa aberta) ─
create or replace function privado.reivindicar_envio_estorno(
  p_conta_emissora_id text,
  p_saldo_centavos bigint
)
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
language plpgsql
security definer
set search_path = ''
as $$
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

  for v_cand in
    select p.id, p.cobranca_id from privado.pagamento_pedido_estorno p
     where p.conta_emissora_id = p_conta_emissora_id
       and privado.estorno_concorre(p)
     order by p.criado_em, p.id
  loop
    perform 1 from public.posicao x
      where x.id = (select c.posicao_id from privado.pagamento_cobranca c where c.id = v_cand.cobranca_id)
        for share skip locked;
    if not found then continue; end if;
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
    -- Pedido da operação dispensa `motivo_recusa_devolucao`, mas contestação ABERTA barra sempre.
    if v_p.dispensa_regra_devolucao then
      if privado.cobranca_em_contestacao_aberta(v_p.cobranca_id) then
        perform privado.recusar_devolucao(v_p.id, 'contestacao_provedor_aberta');
        continue;
      end if;
    else
      v_recusa := privado.motivo_recusa_devolucao(v_p.cobranca_id);
      if v_recusa is not null then
        perform privado.recusar_devolucao(v_p.id, v_recusa);
        continue;
      end if;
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

-- ── 6. A10: reivindicar_pedido_estorno filtrado por conta_emissora_id ────────
drop function privado.reivindicar_pedido_estorno();

create function privado.reivindicar_pedido_estorno(p_conta_emissora_id text)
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
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_cand record;
  v_p privado.pagamento_pedido_estorno;
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_obrigatoria');
  end if;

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

  -- Pedido parado de outra emissora gera alerta uma única vez.
  for v_cand in
    update privado.pagamento_pedido_estorno p set alerta_outra_emissora = true
     where p.id in (
       select x.id from privado.pagamento_pedido_estorno x
        where x.estado in ('incerto', 'aguardando')
          and x.conta_emissora_id <> p_conta_emissora_id
          and x.proxima_em <= v_agora
          and not x.alerta_outra_emissora
        for update skip locked)
    returning p.cobranca_id, p.conta_emissora_id
  loop
    perform privado.registrar_falha_execucao(
      'pedido_estorno',
      'estorno_outra_emissora_parado',
      jsonb_build_object('cobranca_id', v_cand.cobranca_id, 'conta_emissora_id', v_cand.conta_emissora_id)
    );
  end loop;

  for v_cand in
    select p.id, p.cobranca_id from privado.pagamento_pedido_estorno p
     where p.conta_emissora_id = p_conta_emissora_id
       and p.estado in ('incerto', 'aguardando')
       and p.proxima_em <= v_agora
     order by p.proxima_em, p.criado_em, p.id
  loop
    perform 1 from privado.pagamento_cobranca where id = v_cand.cobranca_id for no key update skip locked;
    if not found then continue; end if;

    select * into v_p from privado.pagamento_pedido_estorno p
     where p.id = v_cand.id
       and p.conta_emissora_id = p_conta_emissora_id
       and p.estado in ('incerto', 'aguardando')
       and p.proxima_em <= v_agora
       for update skip locked;
    if not found then continue; end if;

    update privado.pagamento_pedido_estorno
       set proxima_em = v_agora + interval '60 seconds', atualizado_em = v_agora
     where id = v_p.id;
    return query select * from privado.dados_pedido_estorno(v_p.id, 'consultar');
    return;
  end loop;
end $$;

-- ── 7. Itens 2 e 3 em concluir_pedido_estorno ────────────────────────────────
create or replace function privado.concluir_pedido_estorno(
  p_pedido_id uuid,
  p_resultado text,
  p_http integer default null,
  p_motivo text default null
)
returns privado.pagamento_pedido_estorno
language plpgsql
security definer
set search_path = ''
as $$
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
  v_intencao text;
  v_proxima timestamptz;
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

  -- Item 2: consulta atrasada de `ausente` só vale se o pedido ainda está `incerto` ou `aguardando`.
  if p_resultado = 'ausente' and v_p.estado not in ('incerto', 'aguardando') then
    return v_p;
  end if;

  v_consultas := v_p.consultas;
  v_saldo := v_p.recusas_saldo;
  v_ocupa := v_p.ocupa_lugar;

  -- Item 3: episódio de credencial por emissora (desliga ativo + estorno_ativo, 1 alerta por episódio;
  -- primeira resposta HTTP não-401/403 encerra o episódio).
  if v_credencial then
    perform privado.anotar_credencial_estorno(v_p.conta_emissora_id, coalesce(p_http, 401));
  elsif p_http is not null and p_http not in (401, 403) then
    perform privado.anotar_credencial_estorno(v_p.conta_emissora_id, null);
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
      if p_resultado = 'aguardando_autorizacao' then v_ocupa := false; end if;
      v_motivo := p_resultado;
    when 'ausente' then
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
      v_estado := case when v_p.estado = 'aguardando' then 'aguardando' else 'incerto' end;
      v_intencao := case when v_p.estado = 'aguardando' then null else 'desconhecida' end;
      v_proxima := v_agora + case when v_p.estado = 'enviando' then interval '15 seconds'
                                  else interval '5 minutes' end;
    when 'nao_enviado' then
      v_estado := 'pendente';
      v_proxima := v_agora + interval '5 minutes';
    when 'saldo_insuficiente' then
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
      if v_p.estado = 'enviando' then v_ocupa := false; end if;
    when 'credencial_na_conferencia' then
      v_estado := 'incerto';
      v_intencao := 'desconhecida';
      v_proxima := v_agora + interval '1 hour';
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

-- ── 8. Permissões (revoke/grant completos) ───────────────────────────────────
revoke all on function
  privado.anotar_credencial_estorno(text, integer),
  privado.encerrar_estorno_revisao_manual(uuid, text, text, text, integer),
  privado.registrar_pedido_estorno_operacao(uuid, bigint, bigint, uuid, text, text, text),
  privado.reivindicar_pedido_estorno(text)
from public, anon, authenticated, service_role;

grant execute on function
  privado.anotar_credencial_estorno(text, integer),
  privado.encerrar_estorno_revisao_manual(uuid, text, text, text, integer),
  privado.registrar_pedido_estorno_operacao(uuid, bigint, bigint, uuid, text, text, text),
  privado.reivindicar_pedido_estorno(text)
to service_role;
