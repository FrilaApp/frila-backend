-- Até 3 envios da mesma foto quando o provedor de moderação falha (decisão do JP, 21/12/2026).
--
-- Antes, uma falha gastava o único envio da foto, e ela ficava em análise para sempre. Agora:
-- 1. foto cujo envio falhou volta à fila depois de uma espera e é enviada de novo, até 3 vezes;
-- 2. esgotados os envios, ela vira nao_publicada com motivo nao_analisada, que o contrato e os apps já conhecem;
-- 3. só se reenvia o que FALHOU: envio com veredito, ou sem desfecho conhecido, não se repete;
-- 4. o pedido de nova análise dá um envio extra, com teto de 4 por foto no total;
-- 5. para a moderação, contam fotos diferentes com falha desde o último veredito. Uma foto ruim sozinha não para tudo.
--
-- Teto mensal e moderação parada não gastam envio nem encerram foto.
--
-- Fotos anteriores: a migração não toca em nenhuma linha. Foto que já tem envio registrado antes dela (tentativa nula)
-- fica como está, a não ser que a pessoa peça nova análise. É o caso das fotos presas em limite_foto no Prod: elas só
-- são encerradas por gente, com lista explícita, por privado.encerrar_fotos_presas (supabase/operacao/religar-moderacao.md).

select set_config('lock_timeout', '2s', true);

alter table privado.moderacao_chamada
  add column tentativa smallint,
  add column reanalise boolean not null default false,
  add column desfecho  text constraint moderacao_chamada_desfecho check (desfecho in ('falha', 'veredito'));
comment on column privado.moderacao_chamada.tentativa is
  'Número do envio desta foto. Nulo: envio anterior a 20261223110000, que segue a regra antiga, ou teste do provedor.';
comment on column privado.moderacao_chamada.reanalise is 'Envio extra, do pedido de nova análise.';
comment on column privado.moderacao_chamada.desfecho is
  'O que se soube do envio. Nulo: em andamento ou desconhecido; esse nunca se repete.';

alter table privado.moderacao_controle add column fotos_com_falha uuid[] not null default '{}';
comment on column privado.moderacao_controle.fotos_com_falha is
  'Fotos diferentes que falharam no provedor desde o último veredito. Só vale com falhas_seguidas maior que zero, que é a quantidade delas.';
comment on column privado.moderacao_controle.falhas_seguidas is
  'Quantas fotos diferentes falharam no provedor desde o último veredito. Na terceira, para.';

-- ── 1. Quem ainda pode ser enviado: os tetos moram só aqui ────────────────────

create function privado.foto_tem_envio_disponivel(p_midia_id uuid, p_reanalise boolean)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    -- Regra antiga: o último envio é anterior a 20261223110000. Um envio, mais um se pedirem nova análise.
    when e.ultimo_antigo then p_reanalise and e.total < 2
    -- Nova análise: um envio extra, no máximo 4 no total.
    when p_reanalise then e.extras < 1 and e.total < 4
    -- Ciclo normal: até 3, e só se todos os anteriores falharam.
    else e.total < 3 and e.sem_falha = 0
  end
  from (select count(*) as total,
               count(*) filter (where m.reanalise) as extras,
               count(*) filter (where m.desfecho is distinct from 'falha') as sem_falha,
               coalesce((array_agg(m.tentativa is null order by m.id desc))[1], false) as ultimo_antigo
          from privado.moderacao_chamada m
         where m.midia_id = p_midia_id) e
$$;
comment on function privado.foto_tem_envio_disponivel(uuid, boolean) is
  'Se a foto ainda pode ser enviada ao provedor: 3 envios enquanto ele falha, mais 1 com pedido de nova análise, 4 no total. Único lugar destes números.';

-- ── 2. Encerrar sem análise ───────────────────────────────────────────────────

create function privado.encerrar_foto_sem_analise(p_midia_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update privado.midia
     set estado = 'nao_publicada', motivo_recusa = 'nao_analisada', motivo_codigo = 'envios_esgotados',
         atualizado_em = privado.agora()
   where id = p_midia_id and estado = 'em_analise';
  perform pgmq.delete('moderacao_midia', q.msg_id)
     from pgmq.q_moderacao_midia q
    where q.message->>'midia_id' = p_midia_id::text;
end $$;
comment on function privado.encerrar_foto_sem_analise(uuid) is
  'A foto em análise vira nao_publicada (nao_analisada) e sai da fila. Não confere envios: uso interno das funções de moderação.';

-- ── 3. Reserva ────────────────────────────────────────────────────────────────

-- resultado: ok, parada, teto_mensal, em_andamento, esgotada (a foto já foi encerrada aqui) ou limite_foto (regra antiga).
create function privado.reservar_envio_da_foto(
  p_midia_id          uuid,
  p_reanalise         boolean,
  p_provedor          text,
  p_mes               text,
  p_teto_mensal       integer,
  p_limiar_percentual integer
)
returns table (resultado text, consumo_mes integer, avisar_cota boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parada  boolean;
  v_ultimo  privado.moderacao_chamada%rowtype;
  v_reserva record;
begin
  if p_midia_id is null or p_reanalise is null then
    raise exception 'parametro_nulo' using errcode = '22004';
  end if;

  select c.parada into v_parada from privado.moderacao_controle c where c.unica for share;
  if v_parada is distinct from false then
    return query select 'parada'::text, 0, false;
    return;
  end if;

  -- A trava de reservar_chamada_moderacao, tomada antes de olhar os envios desta foto.
  perform pg_advisory_xact_lock(hashtext('moderacao_chamada'));
  select * into v_ultimo from privado.moderacao_chamada m where m.midia_id = p_midia_id order by m.id desc limit 1;

  -- Outra execução pode estar com esta foto: um lote longo passa da visibilidade da fila. Não envia em dobro nem
  -- encerra a foto antes de o outro envio acabar.
  if v_ultimo.tentativa is not null and v_ultimo.desfecho is null
     and v_ultimo.criado_em > privado.agora() - interval '2 minutes' then
    return query select 'em_andamento'::text, 0, false;
    return;
  end if;

  if not privado.foto_tem_envio_disponivel(p_midia_id, p_reanalise) then
    -- Máximo zero: não reserva, só repete o aviso de cota que tenha ficado pendente (B-080).
    select * into v_reserva from privado.reservar_chamada_moderacao(
      p_midia_id, p_provedor, p_mes, p_teto_mensal, 0, p_limiar_percentual);
    if v_ultimo.tentativa is null then    -- regra antiga: nada muda na foto
      return query select v_reserva.resultado, v_reserva.consumo_mes, v_reserva.avisar_cota;
    else
      perform privado.encerrar_foto_sem_analise(p_midia_id);
      return query select 'esgotada'::text, v_reserva.consumo_mes, v_reserva.avisar_cota;
    end if;
    return;
  end if;

  -- O teto da foto já foi conferido acima; aqui valem o teto do mês e o aviso de cota.
  select * into v_reserva from privado.reservar_chamada_moderacao(
    p_midia_id, p_provedor, p_mes, p_teto_mensal, 2147483647, p_limiar_percentual);
  if v_reserva.resultado = 'ok' then
    update privado.moderacao_chamada m
       set reanalise = p_reanalise,
           tentativa = (select count(*) from privado.moderacao_chamada n where n.midia_id = p_midia_id)
     where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id);
  end if;
  return query select v_reserva.resultado, v_reserva.consumo_mes, v_reserva.avisar_cota;
end $$;
comment on function privado.reservar_envio_da_foto(uuid, boolean, text, text, integer, integer) is
  'Reserva um envio da foto ao provedor, com a moderação ligada, dentro do teto do mês e do teto da foto. Só reenvia o que falhou; esgotado o teto, encerra a foto. Só o service_role executa.';

-- ── 4. Desfecho do envio ──────────────────────────────────────────────────────

-- p_tipo: provedor (conta para a parada), imagem (o provedor recusou o arquivo: gasta o envio, não conta) ou
-- configuracao (credencial ou endereço recusado: para na hora).
create function privado.registrar_falha_da_foto(p_midia_id uuid, p_msg_id bigint, p_reanalise boolean, p_tipo text)
returns table (parada boolean, avisar boolean, encerrada boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_controle  privado.moderacao_controle%rowtype;
  v_fotos     uuid[];
  v_avisar    boolean := false;
  v_tentativa smallint;
begin
  if p_tipo is null or p_tipo not in ('provedor', 'imagem', 'configuracao') then
    raise exception 'tipo_invalido' using errcode = '22023';
  end if;

  select * into v_controle from privado.moderacao_controle c where c.unica for update;

  update privado.moderacao_chamada m set desfecho = 'falha'
   where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id)
  returning m.tentativa into v_tentativa;

  if v_controle.parada is distinct from false then
    return query select true, false, false;
    return;
  end if;

  if p_tipo = 'configuracao' then
    return query select true, privado.parar_moderacao('configuracao_invalida'), false;
    return;
  end if;

  if p_tipo = 'provedor' then
    -- falhas_seguidas zerado (veredito ou retomada) esvazia a lista.
    v_fotos := case when v_controle.falhas_seguidas = 0 then '{}'::uuid[] else v_controle.fotos_com_falha end;
    if not (p_midia_id = any (v_fotos)) then
      v_fotos := v_fotos || p_midia_id;
    end if;
    update privado.moderacao_controle c
       set fotos_com_falha = v_fotos, falhas_seguidas = cardinality(v_fotos)
     where c.unica;
    if cardinality(v_fotos) >= 3 then
      -- Parada não encerra foto: se esta esgotou os envios, encerra quando a moderação voltar.
      v_avisar := privado.parar_moderacao('falhas_do_provedor');
      return query select true, v_avisar, false;
      return;
    end if;
  end if;

  if v_tentativa is null then           -- regra antiga: nem espera nova, nem encerramento
    return query select false, false, false;
  elsif privado.foto_tem_envio_disponivel(p_midia_id, p_reanalise) then
    -- A espera cresce a cada falha: 2, 10 e 30 min. Com 3 envios só há duas esperas; a de 30 fica para um teto maior.
    perform pgmq.set_vt('moderacao_midia', p_msg_id, (array[120, 600, 1800])[least(v_tentativa, 3)]);
    return query select false, false, false;
  else
    perform privado.encerrar_foto_sem_analise(p_midia_id);
    return query select false, false, true;
  end if;
end $$;
comment on function privado.registrar_falha_da_foto(uuid, bigint, boolean, text) is
  'Registra que o envio da foto falhou: marca a espera ou encerra a foto, e para a moderação na terceira foto diferente ou em credencial recusada. Só o service_role executa.';

create function privado.registrar_veredito_da_foto(p_midia_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update privado.moderacao_chamada m set desfecho = 'veredito'
   where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id);
  perform privado.registrar_sucesso_moderacao();
end $$;
comment on function privado.registrar_veredito_da_foto(uuid) is
  'Registra que o provedor respondeu sobre a foto, aprovando ou recusando, e zera as falhas seguidas. Só o service_role executa.';

-- ── 5. Encerrar fotos presas, por lista explícita ─────────────────────────────

-- Só mostra. Sem lista, traz as fotos em análise sem envio disponível; com lista, a situação de cada uma.
create function privado.conferir_fotos_presas(p_ids uuid[] default null)
returns table (midia_id uuid, situacao text, estado text, envios bigint, ultimo_envio_em timestamptz, mensagens_na_fila bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select i.id,
         case when m.id is null then 'recusada: foto não encontrada'
              when m.estado <> 'em_analise' then 'recusada: não está em análise'
              when d.disponivel then 'recusada: ainda tem envio disponível'
              when exists (select 1 from privado.moderacao_chamada c
                            where c.midia_id = m.id and c.tentativa is not null and c.desfecho is null
                              and c.criado_em > privado.agora() - interval '2 minutes')
                then 'recusada: envio em andamento'
              else 'encerrar' end,
         m.estado,
         (select count(*) from privado.moderacao_chamada c where c.midia_id = i.id),
         (select max(c.criado_em) from privado.moderacao_chamada c where c.midia_id = i.id),
         (select count(*) from pgmq.q_moderacao_midia q where q.message->>'midia_id' = i.id::text)
    from (select distinct unnest(p_ids) as id
          union
          select x.id from privado.midia x where p_ids is null and x.estado = 'em_analise') i
    left join privado.midia m on m.id = i.id
    left join lateral (select privado.foto_tem_envio_disponivel(m.id, m.nova_analise_pedida_em is not null) as disponivel) d
      on true
   where p_ids is not null or not d.disponivel
   order by 5 nulls first, 1
$$;
comment on function privado.conferir_fotos_presas(uuid[]) is
  'Mostra, sem mudar nada, o que privado.encerrar_fotos_presas faria com cada foto da lista. Sem lista, traz as candidatas. Só o service_role executa.';

create function privado.encerrar_fotos_presas(p_ids uuid[])
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parada boolean;
  v_recusa text;
begin
  if coalesce(cardinality(p_ids), 0) = 0 or array_position(p_ids, null) is not null then
    raise exception 'lista_obrigatoria' using errcode = '22023';
  end if;

  -- Só com a moderação parada: nenhum envio destas fotos pode começar no meio.
  select c.parada into v_parada from privado.moderacao_controle c where c.unica for share;
  if v_parada is distinct from true then
    raise exception 'moderacao_ligada' using errcode = '55000', hint = 'Encerre as fotos presas antes de religar.';
  end if;

  perform 1 from privado.midia m where m.id = any (p_ids) order by m.id for update;
  select string_agg(f.midia_id || ' (' || f.situacao || ')', '; ') into v_recusa
    from privado.conferir_fotos_presas(p_ids) f where f.situacao <> 'encerrar';
  if v_recusa is not null then           -- tudo ou nada
    raise exception 'foto_recusada' using errcode = '55000', detail = v_recusa;
  end if;

  perform privado.encerrar_foto_sem_analise(i.id) from (select distinct unnest(p_ids) as id) i;
  return (select count(distinct x) from unnest(p_ids) x);
end $$;
comment on function privado.encerrar_fotos_presas(uuid[]) is
  'Encerra como nao_publicada (nao_analisada) as fotos da lista, e só elas, com a moderação parada. Uma foto recusada desfaz a lista inteira. O prazo de 24 h do expurgo começa aqui. Só o service_role executa.';

revoke execute on function
  privado.foto_tem_envio_disponivel(uuid, boolean),
  privado.encerrar_foto_sem_analise(uuid),
  privado.conferir_fotos_presas(uuid[]),
  privado.encerrar_fotos_presas(uuid[]),
  privado.reservar_envio_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_falha_da_foto(uuid, bigint, boolean, text),
  privado.registrar_veredito_da_foto(uuid)
from public, anon, authenticated;
grant execute on function
  privado.conferir_fotos_presas(uuid[]),
  privado.encerrar_fotos_presas(uuid[]),
  privado.reservar_envio_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_falha_da_foto(uuid, bigint, boolean, text),
  privado.registrar_veredito_da_foto(uuid)
to service_role;
