-- Uma pessoa da equipe decide a foto, com acesso só à foto do pedido.
--
--   * Vão para a pessoa: a nova análise que falhou ou passou de 7 dias; a revisão pedida ao suporte até 24 horas depois da recusa;
--     e, quando o arquivo já tinha saído no registro, a próxima foto da conta, por até 7 dias da resposta, sem a conferência automática.
--   * As 24 horas valem pela chegada do e-mail. Com o arquivo ainda guardado, o registro o segura e a decisão é sobre ele.
--   * Quem decide é da equipe, não é o dono nem membro da casa, e só abre a foto quem vai decidir: a marca dura 30 minutos.
--   * Com denúncia aberta ou caso separado sobre a foto, a decisão é recusada: o caso vem antes.
--   * O registro (quando, quem, origem, decisão, motivo) fica 5 anos, sem a foto.
--   * Excluída a conta, ou a casa sem membros: o pedido se encerra sem decisão, nada é publicado, e a foto sai sem esperar o prazo.
--
-- Publicação: só vai ao servidor real junto do texto da Política (seções 4, 6 e 8). Esta migração vai ANTES das funções
-- moderar-midia e ler-midia. Volta: supabase/operacao/voltar-pessoa-decide-a-foto.sql.
--
-- A barreira de imagem já retirada (reenvio de foto) entra em levar_foto_para_pessoa e em operacao_decidir_foto: a foto barrada
-- não ganha a marca nem escapa dela pelo caminho da pessoa.

select set_config('lock_timeout', '2s', true);

select pgmq.create('foto_pessoa');

alter table privado.midia add column recusada_em timestamptz;
comment on column privado.midia.recusada_em is 'Quando a foto foi recusada pela última vez. O pedido de revisão conta 24 horas daqui, também depois de o arquivo sair.';
update privado.midia set recusada_em = atualizado_em where estado in ('recusada', 'nao_publicada');
alter table privado.midia add column arquivo_apagado_em timestamptz;
comment on column privado.midia.arquivo_apagado_em is 'Quando o arquivo foi mandado apagar (estado expurgada). atualizado_em muda depois, com uma denúncia.';
update privado.midia set arquivo_apagado_em = atualizado_em where estado = 'expurgada';

create function privado.anotar_hora_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.estado in ('recusada', 'nao_publicada') and old.estado not in ('recusada', 'nao_publicada') then
    new.recusada_em := privado.agora();
  elsif new.estado = 'expurgada' then
    new.arquivo_apagado_em := privado.agora();
  end if;
  return new;
end $$;
create trigger midia_anota_hora before update of estado on privado.midia
  for each row when (new.estado is distinct from old.estado) execute function privado.anotar_hora_da_foto();

alter table privado.midia_link_leitura add column equipe boolean not null default false;
comment on column privado.midia_link_leitura.equipe is 'Link de quem da equipe está decidindo a foto: serve o arquivo enviado.';

create table privado.revisao_de_foto (
  id                 uuid primary key default gen_random_uuid(),
  midia_id           uuid references privado.midia (id) on delete set null,
  usuario_id         uuid not null references public.usuario (id) on delete cascade,
  estabelecimento_id uuid references public.estabelecimento (id) on delete cascade,
  origem             text not null constraint revisao_de_foto_origem check (origem in ('nova_analise', 'suporte', 'suporte_sem_arquivo')),
  pedida_em          timestamptz not null,
  registrada_em      timestamptz not null default privado.agora(),
  registrada_por     uuid references public.usuario (id) on delete set null,
  respondida_em      timestamptz,
  vale_ate           timestamptz,
  analise_por        uuid references public.usuario (id) on delete set null,
  analise_ate        timestamptz,
  decisao            text constraint revisao_de_foto_decisao check (decisao in ('aprovada', 'recusada')),
  motivo             text constraint revisao_de_foto_motivo check (motivo in ('sem_problema', 'foto_inadequada', 'texto_ou_dado_pessoal', 'nao_e_pessoa_ou_servico')),
  nota               text constraint revisao_de_foto_nota check (length(nota) <= 200),
  decidida_por       uuid references public.usuario (id) on delete set null,
  decidida_em        timestamptz,
  encerrada_em       timestamptz,
  publicada_em       timestamptz,
  recusa_de          uuid,
  constraint revisao_de_foto_decidida check ((decisao is null) = (decidida_em is null))
);
comment on table privado.revisao_de_foto is
  'O pedido e a decisão de uma pessoa sobre uma foto: quando, quem, origem, decisão e motivo, sem a foto. Fica 5 anos.';
create unique index revisao_de_foto_aberta on privado.revisao_de_foto (midia_id) where decisao is null and encerrada_em is null;
-- Cada recusa dá a marca uma vez.
create unique index revisao_de_foto_recusa on privado.revisao_de_foto (recusa_de) where recusa_de is not null;
create unique index revisao_de_foto_marca on privado.revisao_de_foto (coalesce(estabelecimento_id, usuario_id))
  where origem = 'suporte_sem_arquivo' and midia_id is null and encerrada_em is null;
alter table privado.revisao_de_foto enable row level security;
revoke all on privado.revisao_de_foto from public, anon, authenticated, service_role;

create table privado.revisao_de_foto_abertura (
  revisao_id  uuid not null references privado.revisao_de_foto (id) on delete cascade,
  operador_id uuid references public.usuario (id) on delete set null,
  aberta_em   timestamptz not null default privado.agora()
);
comment on table privado.revisao_de_foto_abertura is 'Quem abriu a foto para decidir, e quando.';
alter table privado.revisao_de_foto_abertura enable row level security;
revoke all on privado.revisao_de_foto_abertura from public, anon, authenticated, service_role;

-- A foto é da pessoa: há pedido aberto sem decisão, ou aprovação ainda não publicada. Só o caminho da pessoa muda o estado dela.
create function privado.foto_e_da_pessoa(p_midia uuid)
returns boolean language sql security definer set search_path to '' as $$
  select exists (select 1 from privado.revisao_de_foto r
                  where r.midia_id = p_midia and r.encerrada_em is null
                    and (r.decisao is null or (r.decisao = 'aprovada' and r.publicada_em is null)))
$$;

-- A conferência automática não decide o que já é de uma pessoa: a mudança não acontece, e quem a pediu lê que nada mudou.
create function privado.deixar_foto_com_a_pessoa()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if privado.foto_e_da_pessoa(old.id) then
    return null;
  end if;
  return new;
end $$;
create trigger midia_da_pessoa before update of estado on privado.midia
  for each row when (old.estado = 'em_analise' and new.estado in ('aprovada', 'recusada', 'nao_publicada'))
  execute function privado.deixar_foto_com_a_pessoa();

-- Há quem esperar: a conta existe, ou a casa da foto tem alguém.
create function privado.foto_tem_conta(p_midia uuid)
returns boolean language sql security definer set search_path to '' as $$
  select exists (
    select 1 from privado.midia m
     where m.id = p_midia
       and (m.estabelecimento_id is null and exists (select 1 from public.usuario u where u.id = m.dono_usuario_id and u.estado <> 'anonimizada')
            or exists (select 1 from public.membro_estabelecimento x join public.usuario u on u.id = x.usuario_id
                        where x.estabelecimento_id = m.estabelecimento_id and u.estado <> 'anonimizada')))
$$;

-- Da equipe, ativa, que não é o dono nem membro da casa da foto.
create function privado.exigir_equipe_da_foto(p_operador uuid, p_usuario uuid, p_estabelecimento uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, p_usuario);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = p_estabelecimento and m.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

-- O que espera uma pessoa: a nova análise que saiu da fila automática ou passou do teto, e o que foi pedido ao suporte.
-- A conta da foto continua existindo? Trava a linha dela, para a exclusão em curso terminar antes da resposta. A exclusão trava a
-- conta antes de mexer nas fotos; quem chama aqui trava na mesma ordem, conta e depois foto. A foto da casa é da casa: vale
-- enquanto ela tiver membro.
create function privado.travar_conta_da_foto(p_usuario uuid, p_estabelecimento uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  if p_estabelecimento is null then
    perform 1 from public.usuario u where u.id = p_usuario for share;
    return exists (select 1 from public.usuario u where u.id = p_usuario and u.estado <> 'anonimizada');
  end if;
  perform 1 from public.usuario u
    where u.id = p_usuario or u.id in (select x.usuario_id from public.membro_estabelecimento x where x.estabelecimento_id = p_estabelecimento)
    order by u.id for share;
  return exists (select 1 from public.membro_estabelecimento x join public.usuario u on u.id = x.usuario_id
                  where x.estabelecimento_id = p_estabelecimento and u.estado <> 'anonimizada');
end $$;

-- A recusa que a equipe entende. Foto que não existe segue adiante, para a resposta de sempre.
create function privado.exigir_conta_da_foto(p_midia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_m privado.midia%rowtype;
begin
  select * into v_m from privado.midia m where m.id = p_midia;
  if v_m.id is not null and not privado.travar_conta_da_foto(v_m.dono_usuario_id, v_m.estabelecimento_id) then
    perform public.erro(409, 'conta_excluida', 'midia_id');
  end if;
end $$;

create function privado.fotos_para_pessoa()
returns table (midia_id uuid, origem text, pedida_em timestamptz, da_casa boolean, em_analise_por uuid, em_analise_ate timestamptz)
language sql stable security definer set search_path to '' as $$
  select m.id, coalesce(r.origem, 'nova_analise'), coalesce(r.pedida_em, m.nova_analise_pedida_em), m.estabelecimento_id is not null,
         case when r.analise_ate > privado.agora() then r.analise_por end,
         case when r.analise_ate > privado.agora() then r.analise_ate end
    from privado.midia m
    left join privado.revisao_de_foto r on r.midia_id = m.id and r.decisao is null and r.encerrada_em is null
   where m.estado = 'em_analise' and m.nova_analise_pedida_em is not null
     -- Conta excluída, ou casa sem ninguém: não há quem esperar.
     and (m.estabelecimento_id is null and exists (select 1 from public.usuario u where u.id = m.dono_usuario_id and u.estado <> 'anonimizada')
          or exists (select 1 from public.membro_estabelecimento x join public.usuario u on u.id = x.usuario_id
                      where x.estabelecimento_id = m.estabelecimento_id and u.estado <> 'anonimizada'))
     and not exists (select 1 from privado.revisao_de_foto d where d.midia_id = m.id and d.decisao is not null and d.encerrada_em is null)
     and (r.origem in ('suporte', 'suporte_sem_arquivo')
          or m.nova_analise_pedida_em <= privado.agora() - privado.teto_da_nova_analise()
          or not exists (select 1 from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = m.id::text))
   order by 3, 1
$$;
comment on function privado.fotos_para_pessoa() is 'As fotos que esperam a decisão de uma pessoa da equipe. Só o service_role executa.';

-- O pedido de revisão que chegou ao suporte. A hora que vale é a da chegada do e-mail.
create function privado.operacao_registrar_pedido_de_foto(usuario_id uuid, chegou_em timestamptz, operador_id uuid, estabelecimento_id uuid default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_usuario uuid := operacao_registrar_pedido_de_foto.usuario_id;
  v_casa    uuid := operacao_registrar_pedido_de_foto.estabelecimento_id;
  v_chegou  timestamptz := operacao_registrar_pedido_de_foto.chegou_em;
  v_dono    uuid;
  v_m       privado.midia%rowtype;
  v_id      uuid;
begin
  if v_usuario is null or v_chegou is null or v_chegou > privado.agora() then
    perform public.erro(422, 'campo_invalido', case when v_usuario is null then 'usuario_id' else 'chegou_em' end);
  end if;
  perform privado.exigir_equipe_da_foto(operacao_registrar_pedido_de_foto.operador_id, v_usuario, v_casa);
  if not exists (select 1 from public.usuario u where u.id = v_usuario)
     or (v_casa is not null and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = v_casa and x.usuario_id = v_usuario)) then
    perform public.erro(404, 'nao_encontrado', 'usuario_id');
  end if;
  v_dono := coalesce(v_casa, v_usuario);
  perform pg_advisory_xact_lock(hashtextextended('revisao de foto ' || v_dono, 0));
  if not privado.travar_conta_da_foto(v_usuario, v_casa) then
    perform public.erro(409, 'conta_excluida', 'usuario_id');
  end if;

  select m.* into v_m from privado.midia m
   where m.tipo = 'foto_perfil' and coalesce(m.estabelecimento_id, m.dono_usuario_id) = v_dono
     and m.dono_tipo = case when v_casa is null then 'profissional' else 'estabelecimento' end
     and m.recusada_em is not null and v_chegou >= m.recusada_em and v_chegou <= m.recusada_em + interval '24 hours'
     and (m.estado in ('recusada', 'nao_publicada', 'expurgada') or (m.estado = 'em_analise' and m.nova_analise_pedida_em is not null))
   order by m.recusada_em desc limit 1 for update;
  if not found then
    perform public.erro(404, 'sem_recusa_no_prazo', 'chegou_em');
  end if;
  -- A recusa que veio de denúncia se contesta pelo app, e não é a da conferência.
  if exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = v_m.id and e.decisao = 'retirar') then
    perform public.erro(409, 'decisao_de_denuncia', 'midia_id');
  end if;
  if exists (select 1 from privado.revisao_de_foto r where r.midia_id = v_m.id and r.decisao is not null) then
    perform public.erro(409, 'ja_decidida_por_pessoa', 'midia_id');
  end if;
  if exists (select 1 from privado.midia n
              where n.tipo = 'foto_perfil' and n.dono_tipo = v_m.dono_tipo and coalesce(n.estabelecimento_id, n.dono_usuario_id) = v_dono
                and n.criado_em > v_m.criado_em and n.estado in ('em_analise', 'aprovada', 'ocultada')) then
    perform public.erro(409, 'foto_trocada', 'midia_id');
  end if;

  if v_m.estado = 'expurgada' then
    select r.id into v_id from privado.revisao_de_foto r
     where coalesce(r.estabelecimento_id, r.usuario_id) = v_dono and r.origem = 'suporte_sem_arquivo' and r.midia_id is null and r.encerrada_em is null;
    if found and exists (select 1 from privado.revisao_de_foto r where r.id = v_id and r.vale_ate <= privado.agora()) then
      update privado.revisao_de_foto r set encerrada_em = privado.agora() where r.id = v_id;
      v_id := null;
    end if;
    if v_id is null then
      -- A marca se dá uma vez: nem de novo pela mesma recusa, nem pela foto que entrou por uma marca.
      if exists (select 1 from privado.revisao_de_foto r where r.recusa_de = v_m.id or (r.midia_id = v_m.id and r.origem = 'suporte_sem_arquivo')) then
        return jsonb_build_object('resultado', 'reenvio_ja_concedido', 'responda_assim', 'Recebemos a sua mensagem. Quando o arquivo da foto já foi apagado, o reenvio para uma pessoa da equipe vale uma vez para cada recusa, por até 7 dias. Para esta recusa, ele já foi usado ou o prazo acabou. Você pode mandar outra foto pelo app quando quiser. Se a conferência automática recusar, você pode pedir a revisão por uma pessoa em até 24 horas.');
      end if;
      insert into privado.revisao_de_foto (usuario_id, estabelecimento_id, origem, pedida_em, registrada_por, vale_ate, recusa_de)
      values (v_usuario, v_casa, 'suporte_sem_arquivo', v_chegou, operacao_registrar_pedido_de_foto.operador_id, privado.agora() + interval '7 days', v_m.id)
      returning id into v_id;
    end if;
    -- A resposta já saiu e o prazo corre desde ela: o texto traz a data e a hora, e não "em até 7 dias" outra vez.
    if exists (select 1 from privado.revisao_de_foto r where r.id = v_id and r.respondida_em is not null) then
      return (select jsonb_build_object('resultado', 'arquivo_ja_apagado', 'pedido_id', r.id, 'prazo_ate', r.vale_ate,
                       'responda_assim', replace('Você ainda pode mandar a foto de novo pelo app até [data e hora]. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.', '[data e hora]', to_char(r.vale_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY "às" HH24:MI')))
                from privado.revisao_de_foto r where r.id = v_id);
    end if;
    return jsonb_build_object('resultado', 'arquivo_ja_apagado', 'pedido_id', v_id, 'responda_assim', 'Recebemos o seu pedido de revisão, mas o arquivo da foto já tinha sido apagado. Se quiser continuar, mande a foto de novo pelo app em até 7 dias. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.');
  end if;

  select r.id into v_id from privado.revisao_de_foto r where r.midia_id = v_m.id and r.decisao is null and r.encerrada_em is null;
  if found then
    update privado.revisao_de_foto r
       set origem = 'suporte', pedida_em = v_chegou, registrada_por = operacao_registrar_pedido_de_foto.operador_id
     where r.id = v_id and r.origem = 'nova_analise';
  else
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, registrada_por)
    values (v_m.id, v_usuario, v_casa, 'suporte', v_chegou, operacao_registrar_pedido_de_foto.operador_id)
    returning id into v_id;
  end if;
  if v_m.estado <> 'em_analise' then
    update privado.midia m
       set estado = 'em_analise', motivo_recusa = null, motivo_codigo = null, nova_analise_pedida_em = v_chegou,
           expurgo_ate = null, recusa_expurgo_ate = v_m.recusada_em + interval '24 hours', atualizado_em = privado.agora()
     where m.id = v_m.id;
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  end if;
  -- A pessoa pediu uma pessoa: o que estava na fila automática sai dela.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = v_m.id::text;
  return jsonb_build_object('resultado', 'na_fila_da_equipe', 'pedido_id', v_id, 'midia_id', v_m.id);
end $$;
comment on function privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid) is
  'Registra o pedido de revisão de foto que chegou ao suporte até 24 horas depois da recusa. Com o arquivo guardado, segura-o; apagado, marca a conta para a próxima foto. Só o service_role executa.';

-- A hora em que a equipe respondeu: é dela que contam os 7 dias da marca.
create function privado.operacao_registrar_resposta_de_foto(pedido_id uuid, respondida_em timestamptz, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_r privado.revisao_de_foto%rowtype;
begin
  select * into v_r from privado.revisao_de_foto r where r.id = operacao_registrar_resposta_de_foto.pedido_id for update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'pedido_id');
  end if;
  perform privado.exigir_equipe_da_foto(operacao_registrar_resposta_de_foto.operador_id, v_r.usuario_id, v_r.estabelecimento_id);
  if operacao_registrar_resposta_de_foto.respondida_em is null or operacao_registrar_resposta_de_foto.respondida_em > privado.agora()
     or operacao_registrar_resposta_de_foto.respondida_em < v_r.pedida_em then
    perform public.erro(422, 'campo_invalido', 'respondida_em');
  end if;
  update privado.revisao_de_foto r
     set respondida_em = operacao_registrar_resposta_de_foto.respondida_em,
         vale_ate = case when r.origem = 'suporte_sem_arquivo' and r.midia_id is null and r.encerrada_em is null
                         then operacao_registrar_resposta_de_foto.respondida_em + interval '7 days' else r.vale_ate end
   where r.id = v_r.id and r.respondida_em is null;
  -- Falso: a resposta já estava registrada, e o prazo conta da primeira.
  return found;
end $$;

-- A próxima foto da conta marcada vai direto à pessoa. A marca some ao usar.
create function privado.levar_foto_para_pessoa(p_midia uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid;
begin
  select r.id into v_id from privado.revisao_de_foto r join privado.midia m on m.id = p_midia
   where r.origem = 'suporte_sem_arquivo' and r.midia_id is null and r.encerrada_em is null and r.vale_ate > privado.agora()
     and coalesce(r.estabelecimento_id, r.usuario_id) = coalesce(m.estabelecimento_id, m.dono_usuario_id)
     and m.dono_tipo = case when r.estabelecimento_id is null then 'profissional' else 'estabelecimento' end
     for update of r;
  if not found then
    return false;
  end if;
  update privado.midia m set nova_analise_pedida_em = privado.agora(), recusa_expurgo_ate = privado.agora() + interval '24 hours' where m.id = p_midia;
  update privado.revisao_de_foto r set midia_id = p_midia where r.id = v_id;
  perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', p_midia, 'acao', 'preparar'));
  return true;
end $$;

-- Abrir é assumir: marca a foto por 30 minutos, registra quem viu e devolve um link de 10 minutos para o arquivo.
create function privado.operacao_abrir_foto(midia_id uuid, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_midia uuid := operacao_abrir_foto.midia_id;
  v_op    uuid := operacao_abrir_foto.operador_id;
  v_m     privado.midia%rowtype;
  v_r     privado.revisao_de_foto%rowtype;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  perform privado.exigir_conta_da_foto(v_midia);
  perform privado.travar_conteudo('foto_perfil', v_midia);
  -- A linha travada: a conferência automática em voo espera, e depois lê que a foto é da pessoa.
  select * into v_m from privado.midia m where m.id = v_midia for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  perform privado.exigir_equipe_da_foto(v_op, v_m.dono_usuario_id, v_m.estabelecimento_id);
  -- A foto de um caso cujo arquivo já tinha saído: quem é da equipe lê isso, com a data, e não um erro.
  if v_m.estado = 'expurgada' and not v_m.guardada_pelo_caso
     and exists (select 1 from public.ocorrencia o where o.tipo = 'denuncia' and o.midia_id = v_midia) then
    return jsonb_build_object('resultado', 'arquivo_ja_apagado',
      'aviso', 'O arquivo já tinha sido apagado quando a denúncia chegou.',
      'apagado_em', to_char(v_m.arquivo_apagado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'));
  end if;
  if not exists (select 1 from privado.fotos_para_pessoa() f where f.midia_id = v_midia) then
    perform public.erro(409, 'nao_espera_pessoa', 'midia_id');
  end if;
  select * into v_r from privado.revisao_de_foto r where r.midia_id = v_midia and r.decisao is null and r.encerrada_em is null for update;
  if not found then
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em)
    values (v_midia, v_m.dono_usuario_id, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em)
    returning * into v_r;
  end if;
  if v_r.analise_ate > privado.agora() and v_r.analise_por is distinct from v_op then
    perform public.erro(409, 'em_analise_por_outra_pessoa', 'midia_id');
  end if;
  update privado.revisao_de_foto r set analise_por = v_op, analise_ate = privado.agora() + interval '30 minutes' where r.id = v_r.id;
  insert into privado.revisao_de_foto_abertura (revisao_id, operador_id) values (v_r.id, v_op);
  insert into privado.midia_link_leitura (token_hash, midia_id, leitor_id, expira_em, equipe)
  values (encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_midia, v_op, privado.agora() + interval '10 minutes', true);
  return jsonb_build_object(
    'url', privado.url_ler_midia() || '?midia_id=' || v_midia || '&token=' || v_token,
    'link_ate', privado.agora() + interval '10 minutes',
    'em_analise_ate', privado.agora() + interval '30 minutes',
    'origem', v_r.origem);
end $$;
comment on function privado.operacao_abrir_foto(uuid, uuid) is
  'Assume a foto por 30 minutos e devolve um link de 10 minutos para o arquivo. Registra quem abriu. Só o service_role executa.';

create function privado.caminho_para_a_equipe(p_midia uuid, p_operador uuid)
returns text language sql stable security definer set search_path to '' as $$
  -- O prefixo diz à ler-midia que este é o link da equipe: sem ele, só a miniatura sai.
  select 'equipe:' || m.storage_path
    from privado.midia m
    join privado.revisao_de_foto r on r.midia_id = m.id and r.decisao is null and r.encerrada_em is null
   where m.id = p_midia and m.estado = 'em_analise' and r.analise_por = p_operador and r.analise_ate > privado.agora()
     and exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     and m.dono_usuario_id <> p_operador
     and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = m.estabelecimento_id and x.usuario_id = p_operador)
$$;

-- A nota é curta e não cita pessoa, caso nem protocolo.
create function privado.conferir_nota_da_foto(p_nota text, p_midia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_nota text := nullif(btrim(regexp_replace(coalesce(p_nota, ''), '\s+', ' ', 'g')), '');
  v_liso text;
begin
  if v_nota is null then
    return null;
  end if;
  if length(v_nota) > 200 then
    perform public.erro(422, 'campo_invalido', 'nota');
  end if;
  if not privado.texto_sem_contato_ou_pix(v_nota) then
    perform public.erro(422, 'motivo_revela', 'contato');
  end if;
  v_liso := ' ' || privado.normalizar(v_nota) || ' ';
  if v_liso ~ ' (casos?|protocolo|denunci[a-z]*) ' or v_nota ~* '\m[0-9a-f]{8}\M' then
    perform public.erro(422, 'motivo_revela', 'caso');
  end if;
  if exists (
    select 1 from privado.midia m
      join public.usuario u on u.id = m.dono_usuario_id
        or u.id in (select o.autor_id from public.ocorrencia o where o.tipo = 'denuncia' and o.midia_id = m.id)
        or u.id in (select x.usuario_id from public.membro_estabelecimento x where x.estabelecimento_id = m.estabelecimento_id)
     cross join lateral regexp_split_to_table(privado.normalizar(u.nome), ' ') n (parte)
     where m.id = p_midia and length(n.parte) >= 3 and n.parte not in ('das', 'dos') and v_liso like '% ' || n.parte || ' %'
  ) or exists (
    select 1 from privado.midia m join public.estabelecimento e on e.id = m.estabelecimento_id
     where m.id = p_midia and length(privado.normalizar(e.nome)) >= 3 and v_liso like '% ' || privado.normalizar(e.nome) || ' %'
  ) then
    perform public.erro(422, 'motivo_revela', 'nome');
  end if;
  return v_nota;
end $$;

-- Aprovar manda publicar (a miniatura é da moderar-midia, sem o provedor). Recusar é final: sem nova análise, e o arquivo sai
-- 24 horas depois.
create function privado.operacao_decidir_foto(midia_id uuid, decisao text, motivo text, nota text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_midia  uuid := operacao_decidir_foto.midia_id;
  v_op     uuid := operacao_decidir_foto.operador_id;
  v_pedido text := operacao_decidir_foto.decisao;
  v_motivo text := nullif(btrim(operacao_decidir_foto.motivo), '');
  v_nota   text;
  v_m      privado.midia%rowtype;
  v_r      privado.revisao_de_foto%rowtype;
begin
  perform privado.exigir_conta_da_foto(v_midia);
  perform privado.travar_conteudo('foto_perfil', v_midia);
  select * into v_m from privado.midia m where m.id = v_midia;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  perform privado.exigir_equipe_da_foto(v_op, v_m.dono_usuario_id, v_m.estabelecimento_id);
  select * into v_r from privado.revisao_de_foto r where r.midia_id = v_midia and r.encerrada_em is null order by r.registrada_em desc limit 1 for update;
  if v_r.decisao is not null then
    return jsonb_build_object('midia_id', v_midia, 'ja_estava_decidida', true, 'decisao', v_r.decisao);
  end if;
  if v_m.estado <> 'em_analise' then
    perform public.erro(409, 'foto_trocada', 'midia_id');
  end if;
  if v_r.analise_ate > privado.agora() and v_r.analise_por is distinct from v_op then
    perform public.erro(409, 'em_analise_por_outra_pessoa', 'midia_id');
  end if;
  if v_r.id is null or v_r.analise_por is distinct from v_op or v_r.analise_ate <= privado.agora() then
    perform public.erro(409, 'abra_a_foto', 'midia_id');
  end if;
  if v_pedido is null or v_pedido not in ('aprovar', 'recusar') then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  if v_pedido = 'aprovar' then
    v_motivo := 'sem_problema';
  elsif v_motivo is null or v_motivo not in ('foto_inadequada', 'texto_ou_dado_pessoal', 'nao_e_pessoa_ou_servico') then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  v_nota := privado.conferir_nota_da_foto(operacao_decidir_foto.nota, v_midia);
  if privado.foto_presa_a_caso(v_midia) then
    perform public.erro(409, 'resolva_o_caso', 'midia_id');
  end if;

  update privado.revisao_de_foto r
     set decisao = case v_pedido when 'aprovar' then 'aprovada' else 'recusada' end, motivo = v_motivo, nota = v_nota,
         decidida_por = v_op, decidida_em = privado.agora(), analise_ate = null
   where r.id = v_r.id;
  if v_pedido = 'aprovar' then
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_midia, 'acao', 'publicar'));
  else
    update privado.midia m
       set estado = 'recusada', motivo_codigo = 'conteudo_improprio', motivo_recusa = v_motivo,
           expurgo_ate = privado.agora() + interval '24 hours', recusa_expurgo_ate = null, atualizado_em = privado.agora()
     where m.id = v_midia;
  end if;
  return jsonb_build_object('midia_id', v_midia, 'ja_estava_decidida', false, 'decisao', case v_pedido when 'aprovar' then 'aprovada' else 'recusada' end);
end $$;
comment on function privado.operacao_decidir_foto(uuid, text, text, text, uuid) is
  'A decisão de quem abriu a foto: aprovar ou recusar, com motivo de lista fechada e nota curta. Recusa com caso aberto. Só o service_role executa.';

-- O passo final da aprovação, depois de a miniatura estar gravada: numa transação, tira a anterior e publica esta.
create function privado.publicar_foto_decidida(p_midia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_m privado.midia%rowtype;
  v_r uuid;
  v_id uuid;
begin
  if not exists (select 1 from privado.midia m where m.id = p_midia and privado.travar_conta_da_foto(m.dono_usuario_id, m.estabelecimento_id)) then
    return 'mudou';
  end if;
  perform privado.travar_conteudo('foto_perfil', p_midia);
  select * into v_m from privado.midia m where m.id = p_midia;
  select r.id into v_r from privado.revisao_de_foto r where r.midia_id = p_midia and r.decisao = 'aprovada' and r.encerrada_em is null;
  if v_r is null or v_m.id is null or v_m.estado <> 'em_analise' then
    return 'mudou';
  end if;
  -- Um caso aberto depois da decisão: ela se desfaz, e a foto volta a esperar.
  if privado.foto_presa_a_caso(p_midia) then
    update privado.revisao_de_foto r set decisao = null, motivo = null, nota = null, decidida_por = null, decidida_em = null where r.id = v_r;
    return 'caso';
  end if;
  -- Aprovada e publicada são coisas diferentes: entre uma e outra a decisão pode se desfazer, ou a foto ser trocada. Gravada
  -- antes do estado, a hora da publicação tira a foto da espera pela pessoa.
  update privado.revisao_de_foto r set publicada_em = privado.agora() where r.id = v_r;
  for v_id in
    select m.id from privado.midia m
     where m.tipo = 'foto_perfil' and m.estado = 'aprovada' and m.dono_tipo = v_m.dono_tipo and m.id <> p_midia
       and coalesce(m.estabelecimento_id, m.dono_usuario_id) = coalesce(v_m.estabelecimento_id, v_m.dono_usuario_id)
       for update
  loop
    update privado.midia m set estado = 'removida', atualizado_em = privado.agora() where m.id = v_id;
    perform privado.pedir_expurgo_da_foto(v_id);
  end loop;
  update privado.midia m
     set estado = 'aprovada', motivo_recusa = null, motivo_codigo = null, expurgo_ate = null, recusa_expurgo_ate = null, atualizado_em = privado.agora()
   where m.id = p_midia;
  return 'publicada';
end $$;

-- O arquivo da foto que espera a pessoa não serve: ela sai como a conferência a recusaria, sem decisão registrada. Se veio de
-- uma marca de reenvio, a marca volta a esperar no prazo que resta.
create function privado.recusar_foto_da_pessoa(p_midia uuid, p_codigo text, p_motivo text)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_m privado.midia%rowtype;
  v_r privado.revisao_de_foto%rowtype;
begin
  if not exists (select 1 from privado.midia m where m.id = p_midia and privado.travar_conta_da_foto(m.dono_usuario_id, m.estabelecimento_id)) then
    return 'mudou';
  end if;
  perform privado.travar_conteudo('foto_perfil', p_midia);
  select * into v_m from privado.midia m where m.id = p_midia for no key update;
  select * into v_r from privado.revisao_de_foto r
   where r.midia_id = p_midia and r.encerrada_em is null and (r.decisao is null or (r.decisao = 'aprovada' and r.publicada_em is null))
     for update;
  if v_r.id is null or v_m.estado <> 'em_analise' then
    return 'mudou';
  end if;
  -- A foto de um caso é do caso: a aprovação se desfaz, e nada mais muda.
  if privado.foto_presa_a_caso(p_midia) then
    update privado.revisao_de_foto r set decisao = null, motivo = null, nota = null, decidida_por = null, decidida_em = null where r.id = v_r.id;
    return 'caso';
  end if;
  update privado.revisao_de_foto r
     set encerrada_em = privado.agora(), analise_ate = null, decisao = null, motivo = null, nota = null, decidida_por = null, decidida_em = null
   where r.id = v_r.id;
  update privado.midia m
     set estado = 'recusada', motivo_codigo = p_codigo, motivo_recusa = p_motivo, expurgo_ate = privado.agora() + interval '24 hours',
         recusa_expurgo_ate = null, atualizado_em = privado.agora()
   where m.id = p_midia;
  if v_r.origem = 'suporte_sem_arquivo' and v_r.vale_ate > privado.agora() then
    insert into privado.revisao_de_foto (usuario_id, estabelecimento_id, origem, pedida_em, registrada_por, respondida_em, vale_ate)
    values (v_r.usuario_id, v_r.estabelecimento_id, v_r.origem, v_r.pedida_em, v_r.registrada_por, v_r.respondida_em, v_r.vale_ate)
    on conflict do nothing;
  end if;
  return 'recusada';
end $$;

-- A foto que saiu da conferência sem decisão encerra o pedido dela.
create function privado.encerrar_revisao_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update privado.revisao_de_foto r set encerrada_em = privado.agora(), analise_ate = null
   where r.midia_id = old.id and r.decisao is null and r.encerrada_em is null;
  return null;
end $$;
create trigger midia_encerra_revisao after update of estado on privado.midia
  for each row when (old.estado = 'em_analise' and new.estado <> 'em_analise') execute function privado.encerrar_revisao_da_foto();

-- A gravação que o cliente deu por perdida pode terminar depois de o arquivo ser apagado. Todo apagamento de foto ganha um
-- segundo pedido, dez minutos depois, pelo mesmo validador: a de caso segue guardada, e apagar o que já não existe não é erro.
create function privado.apagar_a_foto_de_novo()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform pgmq.send('expurgo_midia', jsonb_build_object(
    'verificacao_id', new.id::text, 'bucket', 'midia-perfil',
    'caminhos', jsonb_build_array(new.storage_path, replace(new.storage_path, '.jpg', '_thumb.jpg')), 'origem', 'foto_perfil'), 600);
  return null;
end $$;
create trigger midia_apaga_de_novo after update of estado on privado.midia
  for each row when (old.estado not in ('removida', 'expurgada') and new.estado in ('removida', 'expurgada'))
  execute function privado.apagar_a_foto_de_novo();

-- Conta excluída, ou casa que ficou sem ninguém: o pedido que esperava se encerra sem decisão, a marca da próxima foto também, e o
-- prazo da foto vence agora. A rotina de sempre apaga o arquivo; o de caso aberto ou separado continua guardado. Substitui o
-- usuario_devolve_prazo_da_foto, que devolvia o prazo da recusa: ele só valia para as mesmas fotos, e o prazo daqui vence antes.
create function privado.encerrar_pedidos_de_foto_sem_conta()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_fotos uuid[];
begin
  select coalesce(array_agg(m.id), '{}') into v_fotos
    from privado.midia m
   where m.estado = 'em_analise' and m.nova_analise_pedida_em is not null
     and (m.estabelecimento_id is null and m.dono_usuario_id = new.id
          or m.estabelecimento_id in (select e.id from public.estabelecimento e
                                       where e.sem_membros_em is not null
                                         and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)));
  update privado.midia m set expurgo_ate = privado.agora() where m.id = any (v_fotos);
  update privado.revisao_de_foto r set encerrada_em = privado.agora(), analise_ate = null
   where r.encerrada_em is null and (r.decisao is null or (r.decisao = 'aprovada' and r.publicada_em is null))
     and (r.midia_id = any (v_fotos)
          or r.estabelecimento_id is null and r.usuario_id = new.id
          or r.estabelecimento_id in (select e.id from public.estabelecimento e
                                       where e.sem_membros_em is not null
                                         and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)));
  -- A nova análise automática não a vê mais. A mensagem da pessoa fica: sem gravar nada enquanto a foto espera o apagamento, é
  -- por ela que o que tenha sobrado sai do Storage.
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' in (select x::text from unnest(v_fotos) x);
  return null;
end $$;
create trigger usuario_encerra_pedidos_de_foto after update of estado on public.usuario
  for each row when (old.estado <> 'anonimizada' and new.estado = 'anonimizada') execute function privado.encerrar_pedidos_de_foto_sem_conta();

drop trigger usuario_devolve_prazo_da_foto on public.usuario;
drop function privado.devolver_prazo_na_exclusao(), privado.devolver_prazo_das_fotos_sem_conta();
comment on column privado.midia.recusa_expurgo_ate is
  'Só com nova análise pedida: o prazo que a recusa tinha. Na conta excluída o prazo vence na hora; este volta a valer se a migração que o criou for desfeita.';

create function privado.apagar_revisoes_de_foto_vencidas(p_limite integer default 1000)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  with alvo as (
    select r.id from privado.revisao_de_foto r where r.registrada_em <= privado.agora() - interval '5 years'
     order by r.registrada_em limit least(greatest(coalesce(p_limite, 1000), 1), 5000) for update of r skip locked
  )
  delete from privado.revisao_de_foto r using alvo a where r.id = a.id;
  get diagnostics v_total = row_count;
  return v_total;
end $$;
comment on function privado.apagar_revisoes_de_foto_vencidas(integer) is 'Apaga o pedido e a decisão sobre foto 5 anos depois. Passo da rotina diária.';

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('public.confirmar_upload_midia(uuid)'::regprocedure,
$a$  perform pgmq.send('moderacao_midia',jsonb_build_object('midia_id',v_m.id));$a$,
$b$  -- A conta marcada manda a próxima foto direto para uma pessoa, sem a conferência automática.
  if not privado.levar_foto_para_pessoa(v_m.id) then
    perform pgmq.send('moderacao_midia',jsonb_build_object('midia_id',v_m.id));
  end if;$b$),
      ('privado.disparar_moderar_midia()'::regprocedure,
$a$  v_parada boolean;
begin
$a$,
$b$  v_parada boolean;
begin
  -- A fila da pessoa não usa o provedor: a função é chamada mesmo com a moderação parada.
  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp()) then
    return privado.chamar_moderar_midia(jsonb_build_object('origem', 'pessoa'), 5000);
  end if;

$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$  v_prof     uuid;
begin$a$,
$b$  v_prof     uuid;
  v_equipe   boolean;
begin$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$returning l.leitor_id into v_leitor;$a$,
$b$returning l.leitor_id, l.equipe into v_leitor, v_equipe;$b$),
      ('privado.resolver_link_leitura_midia(uuid, text)'::regprocedure,
$a$  select m.* into v_m from privado.midia m where m.id = p_midia_id;
$a$,
$b$  -- O link de quem da equipe está decidindo a foto serve o arquivo enviado, e não a miniatura.
  if v_equipe then
    return privado.caminho_para_a_equipe(p_midia_id, v_leitor);
  end if;

  select m.* into v_m from privado.midia m where m.id = p_midia_id;
$b$),
      ('privado.encerrar_fotos_presas(uuid[])'::regprocedure,
$a$from privado.conferir_fotos_presas(p_ids) f where f.situacao <> 'encerrar';$a$,
$b$from privado.conferir_fotos_presas(p_ids) f where f.situacao <> 'encerrar' and not privado.foto_e_da_pessoa(f.midia_id);$b$),
      ('privado.encerrar_fotos_presas(uuid[])'::regprocedure,
$a$  perform privado.encerrar_foto_sem_analise(i.id) from (select distinct unnest(p_ids) as id) i;
  return (select count(distinct x) from unnest(p_ids) x);$a$,
$b$  -- A foto que espera uma pessoa não é desta lista: fica como está, sem desfazer o resto.
  perform privado.encerrar_foto_sem_analise(i.id) from (select distinct unnest(p_ids) as id) i where not privado.foto_e_da_pessoa(i.id);
  return (select count(distinct x) from unnest(p_ids) x where not privado.foto_e_da_pessoa(x));$b$),
      ('privado.executar_retencao_diaria()'::regprocedure,
$a$'privado.apagar_decisoes_da_foto_vencidas(1000)']$a$,
$b$'privado.apagar_decisoes_da_foto_vencidas(1000)'],
    ['revisoes_de_foto_vencidas',        'privado.apagar_revisoes_de_foto_vencidas(1000)']$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

revoke all on function privado.anotar_hora_da_foto(), privado.exigir_equipe_da_foto(uuid, uuid, uuid), privado.fotos_para_pessoa(), privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid), privado.operacao_registrar_resposta_de_foto(uuid, timestamptz, uuid), privado.levar_foto_para_pessoa(uuid), privado.operacao_abrir_foto(uuid, uuid), privado.caminho_para_a_equipe(uuid, uuid), privado.conferir_nota_da_foto(text, uuid), privado.operacao_decidir_foto(uuid, text, text, text, uuid), privado.publicar_foto_decidida(uuid), privado.encerrar_revisao_da_foto(), privado.apagar_revisoes_de_foto_vencidas(integer), privado.travar_conta_da_foto(uuid, uuid), privado.exigir_conta_da_foto(uuid), privado.foto_e_da_pessoa(uuid), privado.foto_tem_conta(uuid), privado.deixar_foto_com_a_pessoa(), privado.recusar_foto_da_pessoa(uuid, text, text), privado.apagar_a_foto_de_novo(), privado.encerrar_pedidos_de_foto_sem_conta()
  from public, anon, authenticated, service_role;
grant execute on function privado.fotos_para_pessoa(), privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid), privado.operacao_registrar_resposta_de_foto(uuid, timestamptz, uuid), privado.operacao_abrir_foto(uuid, uuid), privado.operacao_decidir_foto(uuid, text, text, text, uuid), privado.recusar_foto_da_pessoa(uuid, text, text) to service_role;
