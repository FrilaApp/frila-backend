-- PR-09c: confirmar turno na mesma transação quando o pagamento chega a tempo (modo seleção).
-- DESLIGADO por padrão. Não altera urgência nem chamada direta (S4 aberta).
--
-- Garantias (9 ajustes do CTO sobre o desenho):
-- 1. Ordem canônica de travas no ramo RECEIVED:
--      configuração (se 401/403) -> vaga -> candidatura -> posicao -> agenda ->
--      usuario (order by id) -> pagamento_cobranca -> pagamento_pedido_cobranca ->
--      pagamento_aviso_processamento -> pagamento_reconciliacao -> pagamento_reconciliacao_estado.
-- 2. Núcleo compartilhado `privado.confirmar_turno_selecao` usado por `public.escolher_candidato`
--    (sem nenhuma mudança de comportamento nem permissão para clientes) e pelo PR-09c (confirmando
--    a posição exata e o profissional da cobrança, com o valor da cotação).
-- 3. Regra das 24 h: vale na criação da cobrança (`preparar_pagamento`); na confirmação pelo
--    pagamento basta o turno não ter começado (`agora < inicio_em`). `privado.fechar_selecoes`
--    não fecha vaga que tenha reserva de pagamento ativa (`reserva_pagamento_ativa`).
-- 4. Falha ao confirmar: regra de negócio ou erro inesperado desfaz apenas a confirmação, grava
--    o recebimento e move a cobrança diretamente para `revisao_manual` com alerta (estado escrito
--    uma única vez, sem passar por `recebida`). Erros passageiros do banco (`40P01`, `40001`,
--    `55P03`, `57014`, classe `53*`) NUNCA são engolidos: sobem e desfazem a transação inteira.
-- 5. Prova de tempo: `privado.reserva_pagamento_ativa` sob trava (inclui tolerância e prazo extra
--    antes da soltura). Cobrança já solta ou no teto -> `revisao_manual` com recebimento gravado.
-- 6. Invariante no modo seleção: `recebida` só existe com `turno_id` confirmado na mesma transação
--    (`turno_id` gravado e imutável em `privado.pagamento_cobranca`).
-- 7. Urgência e chamada direta: recebimento gravado e `revisao_manual` com alerta, sem tocar em
--    posição nem turno (neutro enquanto S4 está aberta).
-- 8. Notificações: profissional e Casa recebem `confirmacao` (como em `candidatar`); demais
--    candidatos recebem `candidatura_recusada` quando a última posição fecha a vaga.

-- ── 1. Coluna `turno_id` imutável em `privado.pagamento_cobranca` ─────────────
alter table privado.pagamento_cobranca
  add column turno_id uuid references public.turno(id),
  add constraint pagamento_cobranca_turno_valido check (
    (cobranca_estado = 'recebida') = (turno_id is not null)
  );

create unique index pagamento_cobranca_turno_unico
  on privado.pagamento_cobranca (turno_id)
  where turno_id is not null;

comment on column privado.pagamento_cobranca.turno_id is
  'Turno confirmado na mesma transação do recebimento (PR-09c). Imutável após gravado.';

-- ── 2. Proteger `turno_id` contra alteração após gravado em `validar_mudanca_cobranca` ──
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
       'turno_id'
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
       'turno_id'
     ])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or (old.turno_id is not null and old.turno_id is distinct from new.turno_id)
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

-- ── 3. Regra das 24 h na criação da cobrança (modo seleção) + não fechar vaga com reserva ativa ──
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
    if v.modo = 'selecao' and privado.agora() >= v.inicio_em - interval '24 hours' then
      perform public.erro(409, 'vaga_encerrada');
    end if;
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

-- Não fechar vaga de modo seleção nas 24 h enquanto houver reserva de pagamento ativa.
create or replace function privado.fechar_selecoes()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora    timestamptz := privado.agora();
  v          record;
  v_cand     record;
  v_fechadas integer := 0;
begin
  -- `skip locked`: a vaga que uma escolha está segurando fica para o minuto seguinte, em
  -- vez de o job esperar por ela. A escolha que comita primeiro vale; a que chega depois
  -- do fechamento relê a vaga e recebe `vaga_encerrada`.
  for v in
    select g.id, g.estabelecimento_id
      from public.vaga g
     where g.modo = 'selecao'
       and g.estado = 'publicada'
       and g.inicio_em - interval '24 hours' <= v_agora
       and not exists (
         select 1
           from privado.pagamento_cobranca c
           join public.posicao x on x.id = c.posicao_id
          where x.vaga_id = g.id
            and privado.reserva_pagamento_ativa(
              c.id, c.cobranca_estado, c.provedor_cobranca_id,
              c.reserva_ate, c.reserva_limite_em, v_agora
            )
       )
     order by g.id
       for update skip locked
  loop
    for v_cand in
      select c.id, pr.usuario_id
        from public.candidatura c
        join public.posicao x       on x.id = c.posicao_id
        join public.profissional pr on pr.id = c.profissional_id
       where x.vaga_id = v.id and c.estado = 'pendente'
    loop
      update public.candidatura c set estado = 'expirada' where c.id = v_cand.id;
      perform privado.notificar(v_cand.usuario_id, 'selecao_encerrada', v.id,
        jsonb_build_object('vaga_id', v.id));
    end loop;

    update public.posicao p
       set estado = 'cancelada'
     where p.vaga_id = v.id and p.estado = 'aberta';

    update public.vaga g
       set estado = case when exists (select 1 from public.posicao p
                                        where p.vaga_id = v.id
                                          and p.estado in ('confirmada', 'cumprida'))
                         then 'preenchida'::public.estado_vaga
                         else 'encerrada'::public.estado_vaga end
     where g.id = v.id;

    perform privado.notificar_membros(v.estabelecimento_id, 'selecao_encerrada', v.id,
      jsonb_build_object('vaga_id', v.id));

    v_fechadas := v_fechadas + 1;
  end loop;

  return v_fechadas;
end $$;

comment on function privado.fechar_selecoes() is
  'Job a cada minuto (RN24): a 24 h do início, fecha a vaga de seleção (exceto se houver reserva de pagamento ativa). Posições abertas → cancelada, pendentes → expirada com aviso selecao_encerrada, a casa avisada, e a vaga vai a encerrada (sem escolha) ou preenchida (com alguma).';

-- ── 4. `conferir_agenda_posicao`: permite confirmar a própria cobrança em promoção ──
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

-- ── 5. Núcleo compartilhado `privado.confirmar_turno_selecao` (sem permissão para clientes) ──
--    Chamado por `public.escolher_candidato` (p_pelo_pagamento=false, zero mudança de comportamento)
--    e por `privado.aplicar_consulta_cobranca_pagamento` (p_pelo_pagamento=true, posição exata da cobrança).
create or replace function privado.confirmar_turno_selecao(
  p_vaga_id uuid,
  p_candidatura_id uuid,
  p_posicao_id uuid default null,
  p_valor_centavos integer default null,
  p_pelo_pagamento boolean default false
)
returns table (
  posicao_id uuid,
  turno_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_agora timestamptz;
  v       public.vaga%rowtype;
  c       public.candidatura%rowtype;
  v_pos   uuid;
  v_turno uuid;
  v_outra record;
begin
  -- Ordem real das travas: vaga -> candidatura -> posicao -> agenda (trigger) -> turno -> notificacao.
  select * into v from public.vaga g where g.id = p_vaga_id for update;
  select * into c from public.candidatura k where k.id = p_candidatura_id for update;

  if c.id is null
     or privado.bloqueado_com_estabelecimento(
          privado.usuario_do_profissional(c.profissional_id),
          v.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  if v.modo <> 'selecao' or c.estado = 'aceita' then
    perform public.erro(409, 'candidatura_indisponivel');
  end if;

  if privado.vaga_oculta(v.id) then
    perform public.erro(422, 'vaga_oculta');
  end if;

  v_agora := privado.agora();

  if v.estado = 'preenchida' then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;
  if p_pelo_pagamento then
    if v.estado <> 'publicada' or v_agora >= v.inicio_em then
      perform public.erro(409, 'vaga_encerrada');
    end if;
  else
    if v.estado <> 'publicada' or v_agora >= v.inicio_em - interval '24 hours' then
      perform public.erro(409, 'vaga_encerrada');
    end if;
  end if;
  if c.estado <> 'pendente' then
    perform public.erro(409, 'candidatura_indisponivel');
  end if;

  -- RN13: suspenso depois de se candidatar não assume turno.
  if exists (select 1 from public.profissional p
               join public.usuario u on u.id = p.usuario_id
              where p.id = c.profissional_id and u.estado <> 'ativa') then
    perform public.erro(422, 'inelegivel', 'perfil_suspenso');
  end if;

  -- RN19 + RN21: confirma posição exata da cobrança (PR-09c) ou primeira aberta (escolher_candidato).
  begin
    if p_posicao_id is not null then
      update public.posicao p
         set estado = 'confirmada',
             profissional_id = c.profissional_id,
             confirmado_em = v_agora
       where p.id = p_posicao_id
         and p.vaga_id = v.id
         and p.estado = 'aberta'
      returning p.id into v_pos;
    else
      update public.posicao p
         set estado = 'confirmada',
             profissional_id = c.profissional_id,
             confirmado_em = v_agora
       where p.id = (select x.id from public.posicao x
                      where x.vaga_id = v.id and x.estado = 'aberta'
                      order by x.id
                      for update
                      limit 1)
      returning p.id into v_pos;
    end if;
  exception
    when exclusion_violation then
      perform public.erro(422, 'inelegivel', 'turno_sobreposto');
  end;

  if v_pos is null then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;

  update public.candidatura k
     set estado = 'aceita', posicao_id = v_pos
   where k.id = c.id;

  insert into public.turno (posicao_id, valor_acordado_centavos)
  values (v_pos, coalesce(p_valor_centavos, v.valor_centavos))
  returning id into v_turno;

  if not exists (select 1 from public.posicao p
                  where p.vaga_id = v.id and p.estado = 'aberta') then
    update public.vaga g set estado = 'preenchida' where g.id = v.id;

    for v_outra in
      select k.id, pr.usuario_id
        from public.candidatura k
        join public.posicao x       on x.id = k.posicao_id
        join public.profissional pr on pr.id = k.profissional_id
       where x.vaga_id = v.id and k.estado = 'pendente'
    loop
      update public.candidatura k set estado = 'recusada' where k.id = v_outra.id;
      perform privado.notificar(v_outra.usuario_id, 'candidatura_recusada', v.id,
        jsonb_build_object('vaga_id', v.id));
    end loop;
  end if;

  perform privado.notificar(privado.usuario_do_profissional(c.profissional_id),
    'confirmacao', v_turno, jsonb_build_object('turno_id', v_turno, 'vaga_id', v.id));

  if p_pelo_pagamento then
    perform privado.notificar_membros(v.estabelecimento_id,
      'confirmacao', v_turno, jsonb_build_object('turno_id', v_turno, 'vaga_id', v.id));
  end if;

  posicao_id := v_pos;
  turno_id := v_turno;
  return next;
end $$;

-- Reimplementa `public.escolher_candidato` chamando o núcleo compartilhado (zero mudança de comportamento).
-- contrato: corpo-sem-mudanca-de-superficie public.escolher_candidato 0.2.126
create or replace function public.escolher_candidato(candidatura_id uuid)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid     uuid := (select auth.uid());
  v_vaga_id uuid;
  v_pos     uuid;
  v_turno   uuid;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('contratante');

  if exists (select 1 from public.usuario u
              where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  if escolher_candidato.candidatura_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'candidatura_id');
  end if;

  select x.vaga_id into v_vaga_id
    from public.candidatura k
    join public.posicao x on x.id = k.posicao_id
   where k.id = escolher_candidato.candidatura_id;

  if v_vaga_id is null
     or not privado.eh_membro(privado.estabelecimento_da_vaga(v_vaga_id)) then
    perform public.erro(403, 'sem_permissao');
  end if;

  select r.posicao_id, r.turno_id
    into strict v_pos, v_turno
    from privado.confirmar_turno_selecao(v_vaga_id, escolher_candidato.candidatura_id, null, null, false) r;

  return jsonb_build_object(
    'estado',     'confirmada',
    'posicao_id', v_pos,
    'turno_id',   v_turno,
    'contato',    null);
end $$;

-- ── 6. `aplicar_consulta_cobranca_pagamento`: confirmação na mesma transação no ramo RECEIVED ──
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

revoke all on function
  privado.confirmar_turno_selecao(uuid, uuid, uuid, integer, boolean),
  privado.fechar_selecoes()
from public, anon, authenticated, service_role;

grant execute on function privado.fechar_selecoes() to service_role;
