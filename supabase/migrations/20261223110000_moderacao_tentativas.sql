-- Até 3 envios da mesma foto quando o provedor de moderação falha (decisão do JP, 21/12/2026).
--
-- Antes, uma falha gastava o único envio da foto, e ela ficava em análise para sempre. Agora:
-- 1. foto cujo envio falhou volta à fila depois de uma espera e é enviada de novo, até 3 vezes;
-- 2. esgotados os envios, ela vira nao_publicada com motivo nao_analisada, que o contrato e os apps já conhecem;
-- 3. só se reenvia o que FALHOU: envio com veredito, ou sem desfecho conhecido, não se repete;
-- 4. o pedido de nova análise dá um envio extra, com teto de 4 por foto no total;
-- 5. para a moderação, contam fotos diferentes com falha desde o último veredito. Uma foto ruim sozinha não para tudo;
-- 6. a foto só é baixada com o provedor respondendo: sem resposta boa nos últimos 15 minutos, a função testa antes, com
--    imagem sintética. Teste falho não toca em foto e põe todas em espera de 2 e 10 minutos; o terceiro seguido para;
-- 7. o veredito fica guardado, amarrado ao hash dos bytes, até a foto ser gravada: Storage fora do ar não gasta outro envio.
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
  add column desfecho  text constraint moderacao_chamada_desfecho check (desfecho in ('falha', 'veredito', 'descartado'));
comment on column privado.moderacao_chamada.tentativa is
  'Número do envio desta foto. Nulo: envio anterior a 20261223110000, que segue a regra antiga, ou teste do provedor.';
comment on column privado.moderacao_chamada.reanalise is 'Envio extra, do pedido de nova análise.';
comment on column privado.moderacao_chamada.desfecho is
  'O que se soube do envio. Nulo: em andamento ou desconhecido; esse nunca se repete. Descartado: houve veredito, mas o arquivo guardado era outro.';

alter table privado.moderacao_controle add column fotos_com_falha uuid[] not null default '{}';
comment on column privado.moderacao_controle.fotos_com_falha is
  'Fotos diferentes que falharam no provedor desde o último veredito. Só vale com falhas_seguidas maior que zero, que é a quantidade delas.';
comment on column privado.moderacao_controle.falhas_seguidas is
  'Quantas fotos diferentes falharam no provedor desde o último veredito. Na terceira, para.';

alter table privado.moderacao_controle
  add column servico_ok_em timestamptz,
  add column testes_falhos integer not null default 0,
  add column espera_ate    timestamptz,
  add column sonda_em      timestamptz;
comment on column privado.moderacao_controle.servico_ok_em is
  'Última resposta boa do provedor. Com menos de 15 minutos, dispensa o teste antes de baixar a foto. Falha do provedor apaga.';
comment on column privado.moderacao_controle.testes_falhos is
  'Testes automáticos que falharam em seguida. No terceiro, para. Não é o teste pedido por gente (teste_ok_em).';
comment on column privado.moderacao_controle.espera_ate is 'Até aqui ninguém chama a função: o último teste automático falhou.';
comment on column privado.moderacao_controle.sonda_em is 'Teste automático em andamento. Vale por 2 minutos, para uma execução que morreu não travar as outras.';

-- O veredito vale para os bytes analisados e só enquanto a foto está em análise. Existe para o caso de o provedor
-- responder e o Storage falhar: a rodada seguinte refaz só a gravação.
create table privado.moderacao_veredito (
  midia_id     uuid primary key references privado.midia(id) on delete cascade,
  aprovada     boolean not null,
  hash_entrada text not null constraint moderacao_veredito_hash_entrada check (hash_entrada ~ '^[0-9a-f]{64}$'),
  hash_saida   text not null constraint moderacao_veredito_hash_saida check (hash_saida ~ '^[0-9a-f]{64}$'),
  criado_em    timestamptz not null default privado.agora()
);
comment on table privado.moderacao_veredito is
  'Resposta do provedor sobre uma foto em análise, ainda não aplicada. Some quando a foto sai de em_analise.';
comment on column privado.moderacao_veredito.hash_entrada is 'SHA-256 do arquivo sem metadados, antes de recodificar.';
comment on column privado.moderacao_veredito.hash_saida is 'SHA-256 do arquivo recodificado, que é o que se publica.';
alter table privado.moderacao_veredito enable row level security;
revoke all on table privado.moderacao_veredito from public, anon, authenticated, service_role;
grant select on table privado.moderacao_veredito to service_role;

create function privado.apagar_veredito_da_foto()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from privado.moderacao_veredito v where v.midia_id = new.id;
  return null;
end $$;
revoke execute on function privado.apagar_veredito_da_foto() from public, anon, authenticated;
create trigger midia_apaga_veredito
  after update of estado on privado.midia
  for each row when (old.estado = 'em_analise' and new.estado <> 'em_analise')
  execute function privado.apagar_veredito_da_foto();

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
    -- Ciclo normal: até 3, e só se todos os anteriores falharam ou foram descartados.
    else e.total < 3 and e.sem_falha = 0
  end
  from (select count(*) as total,
               count(*) filter (where m.reanalise) as extras,
               count(*) filter (where m.desfecho is null or m.desfecho = 'veredito') as sem_falha,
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

-- ── 3. Liberação e reserva ────────────────────────────────────────────────────

-- Nulo: pode enviar. em_andamento: outra execução está com a foto, ou o veredito já existe e falta gravar.
-- esgotada: a foto é encerrada aqui. limite_foto: regra antiga, nada muda na foto.
create function privado.impedimento_de_envio(p_midia_id uuid, p_reanalise boolean)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ultimo privado.moderacao_chamada%rowtype;
begin
  if p_midia_id is null or p_reanalise is null then
    raise exception 'parametro_nulo' using errcode = '22004';
  end if;

  -- A trava de reservar_chamada_moderacao, tomada antes de olhar os envios desta foto.
  perform pg_advisory_xact_lock(hashtext('moderacao_chamada'));
  if exists (select 1 from privado.moderacao_veredito v where v.midia_id = p_midia_id) then
    return 'em_andamento';
  end if;

  -- Um lote longo passa da visibilidade da fila. Não envia em dobro nem encerra a foto antes de o outro envio acabar.
  select * into v_ultimo from privado.moderacao_chamada m where m.midia_id = p_midia_id order by m.id desc limit 1;
  if v_ultimo.tentativa is not null and v_ultimo.desfecho is null
     and v_ultimo.criado_em > privado.agora() - interval '2 minutes' then
    return 'em_andamento';
  end if;

  if privado.foto_tem_envio_disponivel(p_midia_id, p_reanalise) then
    return null;
  elsif v_ultimo.tentativa is null then
    return 'limite_foto';
  end if;
  perform privado.encerrar_foto_sem_analise(p_midia_id);
  return 'esgotada';
end $$;
comment on function privado.impedimento_de_envio(uuid, boolean) is
  'Por que a foto não pode ser enviada agora, ou nulo se pode. Encerra a foto sem envio disponível. Uso interno.';

-- Antes de baixar a foto. resultado: seguir, testar (o teste já está reservado no teto do mês e é de quem recebeu),
-- em_espera, parada, teto_mensal, em_andamento, esgotada ou limite_foto.
create function privado.liberar_analise_da_foto(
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
  v_controle privado.moderacao_controle%rowtype;
  v_decisao  text;
  v_reserva  record;
begin
  -- FOR UPDATE: de duas execuções simultâneas, só uma recebe o teste.
  select * into v_controle from privado.moderacao_controle c where c.unica for update;
  if v_controle.parada is distinct from false then
    return query select 'parada'::text, 0, false;
    return;
  end if;

  -- O impedimento vem antes do teste: foto que não será enviada não pode gastar cota.
  v_decisao := coalesce(privado.impedimento_de_envio(p_midia_id, p_reanalise),
    case when v_controle.espera_ate > privado.agora() then 'em_espera'
         when v_controle.servico_ok_em > privado.agora() - interval '15 minutes' then 'seguir'
         when v_controle.sonda_em > privado.agora() - interval '2 minutes' then 'em_espera'
         else 'testar' end);

  -- Sem foto (nulo), só o teste reserva. Máximo zero não reserva: confere o teto e repete o aviso de cota pendente (B-080).
  select * into v_reserva from privado.reservar_chamada_moderacao(
    null, p_provedor, p_mes, p_teto_mensal, case when v_decisao = 'testar' then 1 else 0 end, p_limiar_percentual);
  if v_reserva.resultado = 'teto_mensal' and v_decisao not in ('esgotada', 'em_andamento') then
    v_decisao := 'teto_mensal';
  elsif v_decisao = 'testar' then
    update privado.moderacao_controle set sonda_em = privado.agora() where unica;
  end if;
  return query select v_decisao, v_reserva.consumo_mes, v_reserva.avisar_cota;
end $$;
comment on function privado.liberar_analise_da_foto(uuid, boolean, text, text, integer, integer) is
  'Diz, antes do download, se a foto pode seguir para a análise ou se é preciso testar o provedor primeiro. Só o service_role executa.';

-- p_resultado: sucesso, falha ou configuracao (credencial ou endereço recusado).
create function privado.registrar_sonda_moderacao(p_resultado text)
returns table (parada boolean, avisar boolean)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_controle privado.moderacao_controle%rowtype;
begin
  if p_resultado is null or p_resultado not in ('sucesso', 'falha', 'configuracao') then
    raise exception 'resultado_invalido' using errcode = '22023';
  end if;

  select * into v_controle from privado.moderacao_controle c where c.unica for update;
  if v_controle.parada is distinct from false then
    return query select true, false;
  elsif p_resultado = 'configuracao' then
    return query select true, privado.parar_moderacao('configuracao_invalida');
  elsif p_resultado = 'sucesso' then
    -- Não zera as fotos com falha: o provedor pode aceitar o teste e falhar nas fotos.
    update privado.moderacao_controle
       set servico_ok_em = privado.agora(), testes_falhos = 0, espera_ate = null, sonda_em = null
     where unica;
    return query select false, false;
  else
    -- A espera vale para todas as fotos: 2, 10 e 30 min. Como o terceiro teste falho para, a de 30 fica para um limite maior.
    update privado.moderacao_controle
       set servico_ok_em = null, sonda_em = null, testes_falhos = v_controle.testes_falhos + 1,
           espera_ate = privado.agora() + (array[2, 10, 30])[least(v_controle.testes_falhos + 1, 3)] * interval '1 minute'
     where unica;
    if v_controle.testes_falhos + 1 >= 3 then
      return query select true, privado.parar_moderacao('falhas_do_provedor');
    else
      return query select false, false;
    end if;
  end if;
end $$;
comment on function privado.registrar_sonda_moderacao(text) is
  'Grava o resultado do teste automático do provedor: libera as fotos por 15 minutos, marca a espera de todas ou para a moderação no terceiro seguido. Não vale para religar. Só o service_role executa.';

-- Depois de baixar e validar. resultado: ok, parada, teto_mensal, em_andamento, esgotada ou limite_foto.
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
  v_parada      boolean;
  v_impedimento text;
  v_reserva     record;
begin
  select c.parada into v_parada from privado.moderacao_controle c where c.unica for share;
  if v_parada is distinct from false then
    return query select 'parada'::text, 0, false;
    return;
  end if;

  -- O teto da foto é o do impedimento; aqui valem o teto do mês e o aviso de cota.
  v_impedimento := privado.impedimento_de_envio(p_midia_id, p_reanalise);
  select * into v_reserva from privado.reservar_chamada_moderacao(
    p_midia_id, p_provedor, p_mes, p_teto_mensal, case when v_impedimento is null then 2147483647 else 0 end, p_limiar_percentual);
  if v_reserva.resultado = 'ok' then
    update privado.moderacao_chamada m
       set reanalise = p_reanalise,
           tentativa = (select count(*) from privado.moderacao_chamada n where n.midia_id = p_midia_id)
     where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id);
  end if;
  return query select case when v_impedimento in ('esgotada', 'em_andamento') then v_impedimento else v_reserva.resultado end,
                      v_reserva.consumo_mes, v_reserva.avisar_cota;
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
       set fotos_com_falha = v_fotos, falhas_seguidas = cardinality(v_fotos), servico_ok_em = null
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

create function privado.registrar_veredito_da_foto(p_midia_id uuid, p_aprovada boolean, p_hash_entrada text, p_hash_saida text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update privado.moderacao_controle
     set falhas_seguidas = 0, testes_falhos = 0, espera_ate = null, servico_ok_em = privado.agora()
   where unica and not parada;
  update privado.moderacao_chamada m set desfecho = 'veredito'
   where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id);
  -- FOR SHARE: se a foto saiu de em_analise, não deixa veredito para trás.
  insert into privado.moderacao_veredito (midia_id, aprovada, hash_entrada, hash_saida)
  select m.id, p_aprovada, p_hash_entrada, p_hash_saida
    from privado.midia m where m.id = p_midia_id and m.estado = 'em_analise' for share
  on conflict (midia_id) do update
     set aprovada = excluded.aprovada, hash_entrada = excluded.hash_entrada, hash_saida = excluded.hash_saida,
         criado_em = excluded.criado_em;
end $$;
comment on function privado.registrar_veredito_da_foto(uuid, boolean, text, text) is
  'Guarda a resposta do provedor sobre a foto, amarrada ao hash dos bytes, e zera as falhas seguidas. Só o service_role executa.';

create function privado.descartar_veredito_da_foto(p_midia_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from privado.moderacao_veredito v where v.midia_id = p_midia_id;
  if found then
    update privado.moderacao_chamada m set desfecho = 'descartado'
     where m.id = (select max(n.id) from privado.moderacao_chamada n where n.midia_id = p_midia_id);
  end if;
end $$;
comment on function privado.descartar_veredito_da_foto(uuid) is
  'O arquivo guardado não é o que foi analisado: joga fora o veredito e deixa a foto ser analisada de novo, dentro do teto de envios. Só o service_role executa.';

-- Problema que não é do provedor: não gasta envio nem conta para a parada, só espera mais a cada leitura.
create function privado.adiar_foto(p_msg_id bigint, p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_motivo is null or p_motivo not in ('storage', 'memoria') then
    raise exception 'motivo_invalido' using errcode = '22023';
  end if;
  -- Foto que não cabe na memória da função só anda com código novo: 6 horas, para não gastar um teste a cada volta.
  perform pgmq.set_vt('moderacao_midia', q.msg_id,
            case p_motivo when 'memoria' then 21600
                          else (array[120, 600, 1800, 3600])[least(greatest(q.read_ct, 1), 4)] end)
     from pgmq.q_moderacao_midia q where q.msg_id = p_msg_id;
end $$;
comment on function privado.adiar_foto(bigint, text) is
  'Devolve a foto à fila com espera crescente (2, 10, 30 e 60 min) quando o Storage falha, ou de 6 horas quando ela não cabe na memória. Só o service_role executa.';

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
              when exists (select 1 from privado.moderacao_veredito v where v.midia_id = m.id)
                then 'recusada: já tem veredito, falta gravar'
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

-- ── 6. Disparo e retomada, com a espera ───────────────────────────────────────

create or replace function privado.disparar_moderar_midia()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parada boolean;
begin
  -- Falha fechada: sem conseguir ler a chave ou a fila, não chama. O erro também não pode abortar quem enfileirou.
  begin
    -- Parada, ou esperando depois de um teste automático que falhou.
    select c.parada or coalesce(c.espera_ate > privado.agora(), false)
      into v_parada from privado.moderacao_controle c where c.unica;
    if v_parada is distinct from false then
      return null;
    end if;

    -- clock_timestamp(), e não now(): o pgmq grava vt com o relógio corrente, e now() é o começo da transação. Com
    -- now(), a foto recém-enfileirada pareceria invisível para o próprio gatilho.
    if not exists (select 1 from pgmq.q_moderacao_midia q where q.vt <= clock_timestamp()) then
      return null;
    end if;
  exception when others then
    raise warning 'moderacao: chave ou fila ilegível (%), a função não foi chamada', sqlstate;
    return null;
  end;

  return privado.chamar_moderar_midia(jsonb_build_object('origem', 'enfileirado'), 5000);
end $$;

create or replace function privado.religar_moderacao(p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_controle privado.moderacao_controle%rowtype;
begin
  if p_motivo is null or length(btrim(p_motivo)) not between 5 and 200 then
    raise exception 'motivo_obrigatorio' using errcode = '22023', hint = 'De 5 a 200 caracteres, sem dado pessoal.';
  end if;

  select * into v_controle from privado.moderacao_controle where unica for update;
  if not found then
    raise exception 'moderacao_sem_controle' using errcode = '55000';
  end if;
  if not v_controle.parada then
    raise exception 'moderacao_ja_ligada' using errcode = '55000';
  end if;
  -- Depois de uma espera, só o agendador acorda a função: sem ele, fotos e novos testes ficam parados em silêncio.
  if not exists (select 1 from cron.job j where j.jobname = 'processar_fila_moderacao_midia' and j.active) then
    raise exception 'agendador_pausado' using errcode = '55000',
      hint = 'O job processar_fila_moderacao_midia não existe ou está inativo no pg_cron. Reative antes de religar.';
  end if;
  if v_controle.teste_ok_em is null
     or v_controle.teste_ok_em < privado.agora() - interval '15 minutes' then
    raise exception 'teste_ausente_ou_vencido' using errcode = '55000',
      hint = 'Rode select privado.testar_moderacao() e confira teste_ok_em em privado.moderacao_controle.';
  end if;

  update privado.moderacao_controle
     set parada = false, falhas_seguidas = 0, teste_ok_em = null,
         testes_falhos = 0, espera_ate = null, sonda_em = null, servico_ok_em = null,
         religada_em = privado.agora(), religada_motivo = btrim(p_motivo)
   where unica;

  -- O teto de 1 e-mail por hora não pode calar a próxima parada, que é outra.
  delete from privado.alerta_emitido
   where codigo in ('moderacao_parada_configuracao_invalida', 'moderacao_parada_falhas_do_provedor');
end $$;

comment on function privado.religar_moderacao(text) is
  'Religa a moderação de fotos por decisão humana, com motivo e data gravados. Recusa com o agendador da fila ausente ou inativo, e sem teste do provedor configurado com sucesso nos últimos 15 minutos. Nada no sistema a chama sozinho. Só o service_role executa.';

revoke execute on function
  privado.foto_tem_envio_disponivel(uuid, boolean),
  privado.encerrar_foto_sem_analise(uuid),
  privado.impedimento_de_envio(uuid, boolean),
  privado.conferir_fotos_presas(uuid[]),
  privado.encerrar_fotos_presas(uuid[]),
  privado.reservar_envio_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_falha_da_foto(uuid, bigint, boolean, text),
  privado.registrar_veredito_da_foto(uuid, boolean, text, text),
  privado.descartar_veredito_da_foto(uuid),
  privado.liberar_analise_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_sonda_moderacao(text),
  privado.adiar_foto(bigint, text)
from public, anon, authenticated;
grant execute on function
  privado.conferir_fotos_presas(uuid[]),
  privado.encerrar_fotos_presas(uuid[]),
  privado.reservar_envio_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_falha_da_foto(uuid, bigint, boolean, text),
  privado.registrar_veredito_da_foto(uuid, boolean, text, text),
  privado.descartar_veredito_da_foto(uuid),
  privado.liberar_analise_da_foto(uuid, boolean, text, text, integer, integer),
  privado.registrar_sonda_moderacao(text),
  privado.adiar_foto(bigint, text)
to service_role;
