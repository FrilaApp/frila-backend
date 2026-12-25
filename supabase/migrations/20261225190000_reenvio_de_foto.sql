-- A foto que a equipe retirou não entra de novo, por qualquer conta, e a foto nova espera a decisão sobre a anterior.
--
-- Desenho: frila-docs, arquitetura/desenho-denuncia-urgente.md. Só foto; o texto vem em outra entrega, e a condição `reenvio` só se
-- cumpre com as duas. Até lá a chave da denúncia urgente não liga.
--
--   * O código só vale depois de a equipe retirar, ou enquanto o caso segue separado. Decisão desfeita: o código sai. Apagado o caso,
--     sobram o código, o mês em que foi criado e a data da última revisão. Continua sendo dado pessoal.
--   * O código fica ligado só ao caso, em tabela própria. A foto barrada fica ligada ao código até a decisão, se houver pedido, ou até o
--     arquivo sair.
--   * A foto barrada é recusada e fica guardada, escondida, por até 72 horas, para a equipe registrar o pedido que chegou nas primeiras
--     24. O pedido de revisão vai a uma pessoa da equipe.
--   * A marca de barrada no registro é interna: a origem guardada é por onde a pessoa pediu.
--   * Uma trava por dono vem antes de qualquer linha em quem esconde, decide, devolve e conclui a foto.
--   * O quanto duas marcas podem diferir não está aqui: é preenchido à mão em cada servidor, numa tabela que nenhum papel lê.
--     Sem valor, só o arquivo idêntico é barrado, e a condição `reenvio` não se cumpre.
--   * Foto de conta excluída não é publicada: a conclusão relê a conta depois da trava do dono.
--   * Desligada a chave, nada se calcula, se compara nem espera.
--
-- Publicação: esta migração vai ANTES da função moderar-midia, e junto dos textos da Política sobre o prazo da foto barrada. Volta: supabase/operacao/voltar-reenvio-de-foto.sql.

select set_config('lock_timeout', '2s', true);

-- Fila própria: a função anterior não a lê, e não trataria o pedido de código como uma moderação.
select pgmq.create('codigo_de_foto');

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

create table privado.codigo_de_reenvio (
  id         uuid primary key default gen_random_uuid(),
  exato      text not null constraint codigo_de_reenvio_exato check (exato ~ '^[0-9a-f]{64}$'),
  marca      bit(64),
  criado_em  timestamptz not null default privado.agora(),
  revisto_em timestamptz
);
create index codigo_de_reenvio_por_exato on privado.codigo_de_reenvio (exato);
comment on table privado.codigo_de_reenvio is
  'O código que impede o reenvio de foto retirada. Dado pessoal: sem nome, conta, motivo nem protocolo, não aponta para nada, e nenhum papel lê.';
comment on column privado.codigo_de_reenvio.marca is 'Para reconhecer a cópia. Nula quando não distinguiria nada.';

create table privado.codigo_do_caso (
  escondido_id uuid primary key references privado.conteudo_escondido (id) on delete cascade,
  codigo_id    uuid not null constraint codigo_do_caso_um unique references privado.codigo_de_reenvio (id) on delete cascade
);
comment on table privado.codigo_do_caso is 'A ligação entre o código e o caso, só enquanto o caso está guardado. Nenhum papel lê.';

create table privado.foto_barrada (
  midia_id   uuid primary key references privado.midia (id) on delete cascade,
  codigo_id  uuid references privado.codigo_de_reenvio (id) on delete set null,
  barrada_em timestamptz not null default privado.agora(),
  liberada   boolean not null default false,
  constraint foto_barrada_liberada check (not liberada or codigo_id is null)
);
comment on table privado.foto_barrada is
  'Foto recusada por ser igual ou muito parecida com uma retirada. A ligação com o código sai na decisão do pedido de revisão, ou com o arquivo. Liberada, fica só a marca.';

create table privado.foto_conferida (
  midia_id     uuid primary key references privado.midia (id) on delete cascade,
  exatos       text[] not null,
  marca        bit(64),
  conferida_em timestamptz not null default privado.agora()
);
comment on table privado.foto_conferida is 'O que se leu da foto que ainda está em análise, para conferir de novo na hora de publicar. Sai quando ela deixa a análise.';

alter table privado.conteudo_escondido add column codigo_em timestamptz, add column codigo_falhou boolean not null default false;
comment on column privado.conteudo_escondido.codigo_em is 'Quando o código de reenvio ficou pronto, ou se desistiu dele. Nulo: a caminho, ou a chave estava desligada.';
comment on column privado.conteudo_escondido.codigo_falhou is 'O arquivo não pôde ser lido: uma pessoa confere.';

create table privado.reenvio_limite (
  unico      boolean primary key default true constraint reenvio_limite_unico check (unico),
  distancia  smallint not null constraint reenvio_limite_distancia check (distancia between 0 and 63),
  gravado_em timestamptz not null default privado.agora()
);
comment on table privado.reenvio_limite is
  'Quanto duas marcas podem diferir e ainda ser a mesma foto. Preenchido à mão em cada servidor, e nenhum papel lê. Sem linha, só o arquivo idêntico é barrado, e a condição reenvio não se cumpre.';

-- Cada parte confirma a sua. A condição só se cumpre com as duas, e com o limite preenchido.
create table privado.reenvio_confirmacao (
  parte         text primary key constraint reenvio_confirmacao_parte check (parte in ('foto', 'texto')),
  confirmada_em timestamptz not null default privado.agora()
);

alter table privado.revisao_de_foto add column barrada boolean not null default false;
comment on column privado.revisao_de_foto.barrada is
  'Revisão de foto barrada. Interna: não sai no app, na exportação nem na resposta do suporte, porque revelaria a retirada.';

alter table privado.codigo_de_reenvio enable row level security;
alter table privado.codigo_do_caso enable row level security;
alter table privado.foto_barrada enable row level security;
alter table privado.foto_conferida enable row level security;
alter table privado.reenvio_confirmacao enable row level security;
alter table privado.reenvio_limite enable row level security;
revoke all on privado.codigo_de_reenvio, privado.codigo_do_caso, privado.foto_barrada, privado.foto_conferida, privado.reenvio_confirmacao, privado.reenvio_limite
  from public, anon, authenticated, service_role;

-- ── 2. A chave e a trava ──────────────────────────────────────────────────────

create function privado.reenvio_ligado()
returns boolean language sql stable security definer set search_path to '' as $$
  select c.ligada from privado.denuncia_urgente_chave c where c.unica
$$;

create function privado.confirmar_reenvio(p_parte text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.reenvio_confirmacao (parte) values (p_parte) on conflict (parte) do nothing;
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora()
   where c.codigo = 'reenvio' and c.cumprida_em is null
     and (select count(*) from privado.reenvio_confirmacao) = 2 and exists (select 1 from privado.reenvio_limite);
end $$;

-- Sem o limite, a condição deixa de estar cumprida.
create function privado.reenvio_ficou_sem_limite()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update privado.denuncia_urgente_condicao c set cumprida_em = null where c.codigo = 'reenvio';
  return null;
end $$;
create trigger reenvio_limite_sem_valor after delete on privado.reenvio_limite
  for each statement execute function privado.reenvio_ficou_sem_limite();

-- A moderar-midia a chama na primeira leitura de fila de cada execução: confirma que sabe comparar fotos e lê a chave.
create function privado.chave_do_reenvio()
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform privado.confirmar_reenvio('foto');
  return privado.reenvio_ligado();
end $$;
comment on function privado.chave_do_reenvio() is 'Confirma a parte de foto da condição reenvio e devolve se a chave está ligada. Só o service_role executa.';

-- Ordem única: a trava do dono antes de qualquer linha.
create function privado.travar_dono_da_foto(p_dono uuid)
returns void language sql security definer set search_path to '' as $$
  select pg_advisory_xact_lock(hashtextextended('foto ' || p_dono, 0))
$$;
comment on function privado.travar_dono_da_foto(uuid) is
  'Trava de transação por dono de foto (a casa, ou a pessoa). Quem esconde, decide, devolve ou conclui a pega antes de travar qualquer linha.';

create function privado.dono_da_foto(p_midia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(m.estabelecimento_id, m.dono_usuario_id) from privado.midia m where m.id = p_midia
$$;

-- ── 3. As perguntas ───────────────────────────────────────────────────────────

-- Sem ligação, o código veio de uma retirada cujo caso já saiu. Com ligação, vale o retirado e o caso separado.
create function privado.codigo_vale(p_codigo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not exists (select 1 from privado.codigo_do_caso k where k.codigo_id = p_codigo)
         or exists (select 1 from privado.codigo_do_caso k join privado.conteudo_escondido e on e.id = k.escondido_id
                     where k.codigo_id = p_codigo and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id)))
$$;

-- A comparação: o mesmo arquivo, ou uma cópia dele.
create function privado.codigo_que_casa(p_exatos text[], p_marca bit(64))
returns uuid language sql stable security definer set search_path to '' as $$
  select c.id
    from privado.codigo_de_reenvio c left join privado.codigo_do_caso k on k.codigo_id = c.id
   where (c.exato = any (p_exatos) or bit_count(c.marca # p_marca) <= (select l.distancia from privado.reenvio_limite l)) and privado.codigo_vale(c.id)
   order by (c.exato = any (p_exatos)) desc, coalesce(privado.conteudo_separado(k.escondido_id), false) desc, c.criado_em
   limit 1
$$;

-- Por quanto tempo um conteúdo sem código segura as outras fotos.
create function privado.teto_do_codigo()
returns interval language sql immutable set search_path to '' as $$ select interval '30 minutes' $$;

-- A foto nova de quem tem outra à espera da decisão, ou retirada e ainda sem código, não entra no ar.
create function privado.foto_espera_decisao(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1
                   from privado.midia n
                   join privado.midia x on x.dono_tipo = n.dono_tipo and x.id <> n.id
                    and coalesce(x.estabelecimento_id, x.dono_usuario_id) = coalesce(n.estabelecimento_id, n.dono_usuario_id)
                   join privado.conteudo_escondido e on e.conteudo = 'foto_perfil' and e.referencia = x.id and e.devolvido_em is null
                  where n.id = p_midia
                    and (e.decisao is null
                         or (e.decisao = 'retirar' and e.codigo_em is null and e.decidido_em > privado.agora() - privado.teto_do_codigo())))
$$;

-- Caso separado de foto ainda sem código: nenhuma foto vai a terceiro antes dele.
create function privado.ha_caso_separado_sem_codigo()
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'foto_perfil' and e.devolvido_em is null and e.codigo_em is null and privado.conteudo_separado(e.id)
                    and greatest(e.escondido_em, (select max(d.separada_em) from privado.denuncia_detalhe d where d.escondido_id = e.id))
                        > privado.agora() - privado.teto_do_codigo())
$$;

-- ── 4. O código ───────────────────────────────────────────────────────────────

create function privado.pedir_codigo(p_escondido uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_midia uuid;
begin
  select e.referencia into v_midia from privado.conteudo_escondido e
   where e.id = p_escondido and e.conteudo = 'foto_perfil' and e.devolvido_em is null and e.codigo_em is null;
  if v_midia is not null then
    perform pgmq.send('codigo_de_foto', jsonb_build_object('midia_id', v_midia));
  end if;
end $$;

-- A moderar-midia devolve o que leu. Sem `p_exato`, o arquivo não pôde ser lido, e o caso sai da espera para uma pessoa conferir.
create function privado.guardar_codigo_da_foto(p_midia uuid, p_exato text, p_marca text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_e  uuid;
  v_id uuid;
begin
  perform privado.travar_conteudo('foto_perfil', p_midia);
  for v_e in
    select e.id from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.referencia = p_midia and e.devolvido_em is null and e.codigo_em is null and privado.reenvio_ligado()
       for no key update
  loop
    if p_exato is not null then
      insert into privado.codigo_de_reenvio (exato, marca) values (p_exato, ('x' || p_marca)::bit(64)) returning id into v_id;
      insert into privado.codigo_do_caso (escondido_id, codigo_id) values (v_e, v_id);
    end if;
    update privado.conteudo_escondido e set codigo_em = privado.agora(), codigo_falhou = p_exato is null where e.id = v_e;
  end loop;
end $$;
comment on function privado.guardar_codigo_da_foto(uuid, text, text) is
  'Guarda o código da foto escondida. Só o service_role executa.';

-- Devolve à fila as fotos em análise que ninguém mais segura: antecipa a mensagem que espera, ou cria uma.
create function privado.soltar_fotos_que_esperam(p_midia uuid default null)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_n record;
begin
  for v_n in
    select n.id, n.nova_analise_pedida_em is not null as reanalise
      from privado.midia n
      left join privado.midia x on x.id = p_midia
     where n.estado = 'em_analise' and n.tipo = 'foto_perfil'
       -- Com prazo vencendo, a foto espera ser apagada: não volta ao provedor.
       and n.expurgo_ate is null
       and (p_midia is null or (n.dono_tipo = x.dono_tipo and n.id <> x.id and coalesce(n.estabelecimento_id, n.dono_usuario_id) = coalesce(x.estabelecimento_id, x.dono_usuario_id)))
       and not (privado.reenvio_ligado() and privado.foto_espera_decisao(n.id))
       and not exists (select 1 from privado.revisao_de_foto r where r.midia_id = n.id and r.encerrada_em is null and (r.decisao is null or r.decisao = 'aprovada'))
  loop
    perform pgmq.set_vt('moderacao_midia', q.msg_id, 0) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = v_n.id::text;
    if not found then
      perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_n.id, 'reanalise', v_n.reanalise));
    end if;
  end loop;
end $$;

create function privado.acompanhar_escondido()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_op = 'DELETE' then
    -- O caso sai do banco. Da retirada fica o código, só com o mês; do que nunca foi retirado, nada.
    if old.decisao = 'retirar' and old.devolvido_em is null then
      update privado.codigo_de_reenvio c set criado_em = date_trunc('month', c.criado_em, 'America/Sao_Paulo')
       where c.id in (select k.codigo_id from privado.codigo_do_caso k where k.escondido_id = old.id);
    else
      delete from privado.codigo_de_reenvio c using privado.codigo_do_caso k where k.escondido_id = old.id and c.id = k.codigo_id;
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if privado.reenvio_ligado() then
      perform privado.pedir_codigo(new.id);
    end if;
    return null;
  end if;
  if (new.devolvido_em is not null and old.devolvido_em is null) or (old.decisao = 'retirar' and new.decisao is distinct from 'retirar') then
    delete from privado.codigo_de_reenvio c using privado.codigo_do_caso k where k.escondido_id = new.id and c.id = k.codigo_id;
  end if;
  if new.conteudo = 'foto_perfil' then
    perform privado.soltar_fotos_que_esperam(new.referencia);
  end if;
  return null;
end $$;
create trigger conteudo_escondido_ganha_codigo after insert on privado.conteudo_escondido
  for each row execute function privado.acompanhar_escondido();
create trigger conteudo_escondido_acompanha_decisao after update of decisao, devolvido_em, codigo_em on privado.conteudo_escondido
  for each row when ((old.decisao, old.devolvido_em, old.codigo_em) is distinct from (new.decisao, new.devolvido_em, new.codigo_em))
  execute function privado.acompanhar_escondido();
create trigger conteudo_escondido_solta_codigo before delete on privado.conteudo_escondido
  for each row execute function privado.acompanhar_escondido();

-- ── 5. A foto que chega ───────────────────────────────────────────────────────

-- A foto igual a uma retirada: recusada, o arquivo sai em até 72 horas, e a ligação fica até lá ou até a decisão do pedido de revisão.
create function privado.barrar_foto(p_midia uuid, p_codigo uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.foto_barrada (midia_id, codigo_id) values (p_midia, p_codigo)
  on conflict (midia_id) do update set codigo_id = excluded.codigo_id, liberada = false;
  -- O pedido que esperava sobre esta foto se encerra sem decisão, e o dono pode pedir a revisão da barrada.
  update privado.revisao_de_foto r set encerrada_em = privado.agora(), analise_ate = null
   where r.midia_id = p_midia and r.encerrada_em is null and r.decisao is null;
  update privado.midia m
     set estado = 'recusada', motivo_recusa = 'foto_inadequada', motivo_codigo = 'conteudo_retirado',
         -- Até 72 horas guardada, com a limpeza terminando dentro disso: a rotina é de hora em hora, e 2 horas cobrem uma que falhe.
         expurgo_ate = privado.agora() + interval '70 hours', recusa_expurgo_ate = null, atualizado_em = privado.agora(),
         -- O pedido de revisão da barrada é outro: o que já tinha sido pedido sobre esta foto não o gasta.
         nova_analise_pedida_em = null
   where m.id = p_midia and m.estado = 'em_analise';
  -- O caso com roteiro próprio voltou a aparecer: a equipe sabe na hora.
  perform privado.avisar_caso_separado(d.ocorrencia_id)
     from privado.codigo_do_caso k join privado.denuncia_detalhe d on d.escondido_id = k.escondido_id
    where k.codigo_id = p_codigo and d.separada_em is not null
    order by d.separada_em limit 1;
end $$;

-- Antes do provedor, e antes de uma pessoa decidir. `espera`: nada vai a terceiro agora. `barrada`: já recusada aqui. `segue`.
create function privado.conferir_foto(p_midia uuid, p_exatos text[], p_marca text, p_msg bigint default null)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_marca  bit(64) := ('x' || p_marca)::bit(64);
  v_codigo uuid;
begin
  perform privado.travar_conteudo('foto_perfil', p_midia);
  if not exists (select 1 from privado.midia m where m.id = p_midia and m.estado = 'em_analise') then
    return 'segue';
  end if;
  if not privado.reenvio_ligado() then
    return 'segue';
  end if;
  if privado.ha_caso_separado_sem_codigo() then
    if p_msg is not null then
      perform pgmq.set_vt('moderacao_midia', p_msg, 120);
    end if;
    return 'espera';
  end if;
  insert into privado.foto_conferida (midia_id, exatos, marca) values (p_midia, p_exatos, v_marca)
  on conflict (midia_id) do update set exatos = excluded.exatos, marca = excluded.marca, conferida_em = privado.agora();
  -- O pedido de revisão da barrada, e a que uma pessoa já liberou, não passam de novo pela comparação.
  if exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia) then
    return 'segue';
  end if;
  -- A conferência automática não barra o que já é de uma pessoa, e a aprovada que espera publicar é relida na publicação.
  if privado.foto_e_da_pessoa(p_midia)
     and (p_msg is not null or exists (select 1 from privado.revisao_de_foto r
                                        where r.midia_id = p_midia and r.encerrada_em is null and r.decisao = 'aprovada')) then
    return 'segue';
  end if;
  v_codigo := privado.codigo_que_casa(p_exatos, v_marca);
  if v_codigo is null then
    return 'segue';
  end if;
  perform privado.barrar_foto(p_midia, v_codigo);
  if p_msg is not null then
    perform pgmq.delete('moderacao_midia', p_msg);
  end if;
  return 'barrada';
end $$;
comment on function privado.conferir_foto(uuid, text[], text, bigint) is
  'Antes do provedor e antes da decisão de uma pessoa: espera, barra ou deixa seguir. Só o service_role executa.';

-- Se a foto ainda em análise casa com um código que vale agora, e não é a revisão da própria barrada.
create function privado.codigo_da_conferida(p_midia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select privado.codigo_que_casa(f.exatos, f.marca)
    from privado.foto_conferida f
   where f.midia_id = p_midia and not exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia)
$$;

-- O fim da moderação automática, numa transação: trava do dono, relê chave, espera e código, e publica, recusa ou adia.
-- A mensagem só some com a foto decidida.
create function privado.concluir_foto(p_msg bigint, p_midia uuid, p_aprovada boolean, p_motivo_codigo text default null, p_motivo_recusa text default null)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_m      privado.midia%rowtype;
  v_codigo uuid;
  v_antiga record;
  v_ativa  boolean;
begin
  -- Trava o dono, depois a conta, depois a foto (travar_conta_da_foto pega as duas primeiras).
  v_ativa := exists (select 1 from privado.midia m where m.id = p_midia and privado.travar_conta_da_foto(m.dono_usuario_id, m.estabelecimento_id));
  perform privado.travar_conteudo('foto_perfil', p_midia);
  select * into v_m from privado.midia m where m.id = p_midia for no key update;
  if v_m.id is null or v_m.estado <> 'em_analise' or (p_aprovada and not v_ativa) or privado.foto_e_da_pessoa(p_midia) then
    perform pgmq.delete('moderacao_midia', p_msg);
    return 'mudou';
  end if;
  if not p_aprovada then
    update privado.midia m set estado = 'recusada', motivo_codigo = p_motivo_codigo, motivo_recusa = p_motivo_recusa, atualizado_em = privado.agora()
     where m.id = p_midia;
    perform pgmq.delete('moderacao_midia', p_msg);
    return 'recusada';
  end if;
  if privado.reenvio_ligado() then
    if privado.ha_caso_separado_sem_codigo() or privado.foto_espera_decisao(p_midia) then
      perform pgmq.set_vt('moderacao_midia', p_msg, 120);
      return 'espera';
    end if;
    v_codigo := privado.codigo_da_conferida(p_midia);
    if v_codigo is not null then
      perform privado.barrar_foto(p_midia, v_codigo);
      perform pgmq.delete('moderacao_midia', p_msg);
      return 'barrada';
    end if;
  end if;
  for v_antiga in
    select m.id, m.storage_path from privado.midia m
     where m.tipo = 'foto_perfil' and m.estado = 'aprovada' and m.dono_tipo = v_m.dono_tipo and m.id <> p_midia
       and coalesce(m.estabelecimento_id, m.dono_usuario_id) = coalesce(v_m.estabelecimento_id, v_m.dono_usuario_id)
       for update
  loop
    update privado.midia m set estado = 'removida', atualizado_em = privado.agora() where m.id = v_antiga.id;
    perform privado.pedir_expurgo_da_foto(v_antiga.id);
  end loop;
  update privado.midia m set estado = 'aprovada', motivo_codigo = null, motivo_recusa = null, atualizado_em = privado.agora() where m.id = p_midia;
  perform pgmq.delete('moderacao_midia', p_msg);
  return 'publicada';
end $$;
comment on function privado.concluir_foto(bigint, uuid, boolean, text, text) is
  'Conclui a moderação automática de uma foto. Só o service_role executa.';

-- A foto que sai da análise leva o que se leu dela; o arquivo que sai leva a ligação com o código.
create function privado.soltar_o_que_se_leu()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.estado <> 'em_analise' then
    delete from privado.foto_conferida f where f.midia_id = new.id;
  end if;
  if new.estado = 'expurgada' then
    delete from privado.foto_barrada b where b.midia_id = new.id;
  end if;
  return null;
end $$;
create trigger midia_solta_o_que_se_leu after update of estado on privado.midia
  for each row when (old.estado is distinct from new.estado) execute function privado.soltar_o_que_se_leu();

-- A barrada igual à foto de um caso separado não é apagada: entra naquele caso e segue o prazo dele.
create or replace function privado.foto_presa_a_caso(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.ocorrencia o
     where o.tipo = 'denuncia'
       and (o.midia_id = p_midia
            or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                        where d.ocorrencia_id = o.id and e.conteudo = 'foto_perfil' and e.referencia = p_midia))
       and (o.resolvido_em is null or privado.denuncia_separada(o.id)))
  or exists (select 1 from privado.foto_barrada b join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
              where b.midia_id = p_midia and privado.conteudo_separado(k.escondido_id))
$$;

-- ── 6. A equipe fica sabendo ──────────────────────────────────────────────────

create function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
begin
  -- Passado o teto, o conteúdo sem código não segura mais ninguém: uma pessoa confere.
  select count(*) into v_n from privado.conteudo_escondido e
   where e.conteudo = 'foto_perfil' and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id))
     and (e.codigo_falhou or (e.codigo_em is null and e.escondido_em <= v_agora - privado.teto_do_codigo()));
  if privado.reenvio_ligado() and v_n > 0 and privado.emitir_alerta('reenvio_sem_codigo', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Passadas 72 horas, o arquivo não pode mais existir, tenha a rotina pedido o apagamento ou não.
  select count(*) into v_n from privado.midia m
   where m.motivo_codigo = 'conteudo_retirado' and m.estado in ('recusada', 'expurgada') and not m.guardada_pelo_caso
     and m.recusada_em <= v_agora - interval '72 hours' and not privado.foto_presa_a_caso(m.id)
     and (m.estado = 'recusada' or exists (select 1 from storage.objects o where o.bucket_id = 'midia-perfil'
                                              and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))));
  if v_n > 0 and privado.emitir_alerta('foto_barrada_sem_apagar', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Antes de fazer um ano, e o aviso uma vez por dia até alguém rever.
  select count(*) into v_n from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= v_agora - interval '11 months';
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'codigos_de_reenvio_para_rever' and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta('codigos_de_reenvio_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

-- Desligar solta quem esperava e esquece a confirmação da função: religar pede que ela rode de novo, porque pode ter voltado a uma
-- versão que não compara. A parte que mora no banco não se perde.
create function privado.zerar_reenvio()
returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from privado.reenvio_confirmacao where parte = 'foto';
  if found then
    update privado.denuncia_urgente_condicao c set cumprida_em = null where c.codigo = 'reenvio';
  end if;
  perform privado.soltar_fotos_que_esperam();
end $$;

-- ── 7. As funções que mudam num trecho ────────────────────────────────────────

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('privado.travar_conteudo(text, uuid)'::regprocedure,
$a$  case p_conteudo
$a$,
$b$  if p_conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(privado.dono_da_foto(p_referencia));
  end if;
  case p_conteudo
$b$),
      -- A trava do dono vem antes da conta, em todos os que perguntam se a conta existe.
      ('privado.travar_conta_da_foto(uuid, uuid)'::regprocedure,
$a$begin
  if p_estabelecimento is null then$a$,
$b$begin
  perform privado.travar_dono_da_foto(coalesce(p_estabelecimento, p_usuario));
  if p_estabelecimento is null then$b$),
      ('privado.esconder_conteudo(uuid)'::regprocedure,
$a$  if v_d.conteudo = 'foto_perfil' then
    select m.id into v_ref$a$,
$b$  if v_d.conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(coalesce(privado.dono_da_foto(v_o.midia_id), v_o.estabelecimento_id, v_o.usuario_id));
    select m.id into v_ref$b$),
      ('privado.devolver_conteudo(uuid)'::regprocedure,
$a$  case v_e.conteudo
    when 'foto_perfil'         then perform 1$a$,
$b$  if v_e.conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(privado.dono_da_foto(v_e.referencia));
  end if;
  case v_e.conteudo
    when 'foto_perfil'         then perform 1$b$),
      ('privado.mudar_denuncia_urgente(boolean, text)'::regprocedure,
$a$  return p_ligar;
$a$,
$b$  if p_ligar then
    perform privado.pedir_codigo(e.id) from privado.conteudo_escondido e where e.devolvido_em is null and e.codigo_em is null;
  else
    perform privado.zerar_reenvio();
  end if;
  return p_ligar;
$b$),
      -- A barrada vai a uma pessoa, e não de novo à mesma comparação.
      ('public.pedir_nova_analise_midia(uuid)'::regprocedure,
$a$  perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));$a$,
$b$  if privado.reenvio_ligado() and exists (select 1 from privado.foto_barrada b where b.midia_id = v_m.id) then
    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, barrada)
    values (v_m.id, v_m.dono_usuario_id, v_m.estabelecimento_id, 'nova_analise', v_m.nova_analise_pedida_em, true);
    perform pgmq.send('foto_pessoa', jsonb_build_object('midia_id', v_m.id, 'acao', 'preparar'));
  else
    perform pgmq.send('moderacao_midia', jsonb_build_object('midia_id', v_m.id, 'reanalise', true));
  end if;$b$),
      ('privado.fotos_para_pessoa()'::regprocedure,
$a$(r.origem in ('suporte', 'suporte_sem_arquivo')$a$,
$b$(r.barrada or r.origem in ('suporte', 'suporte_sem_arquivo')$b$),
      -- A equipe vê que é uma barrada; o registro guarda por onde a pessoa pediu.
      ('privado.fotos_para_pessoa()'::regprocedure,
$a$select m.id, coalesce(r.origem, 'nova_analise'),$a$,
$b$select m.id, case when r.barrada then 'barrada' else coalesce(r.origem, 'nova_analise') end,$b$),
      ('privado.operacao_abrir_foto(uuid, uuid)'::regprocedure,
$a$'origem', v_r.origem);$a$,
$b$'origem', case when v_r.barrada then 'barrada' else v_r.origem end);$b$),
      -- A barrada com o arquivo guardado vai à pessoa como barrada; apagado, não ganha a marca da próxima foto.
      ('privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid)'::regprocedure,
$a$  if v_m.estado = 'expurgada' then
$a$,
$b$  if v_m.estado = 'expurgada' and v_m.motivo_codigo = 'conteudo_retirado' then
    return jsonb_build_object('resultado', 'barrada_sem_arquivo', 'responda_assim', 'Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo da foto já tinha sido apagado quando o registramos. Por isso, uma pessoa da equipe não consegue mais olhar essa foto. O atraso foi nosso, não seu. Você pode continuar a usar o app sem foto ou pôr outra foto no perfil quando quiser.');
  end if;

  if v_m.estado = 'expurgada' then
$b$),
      ('privado.operacao_registrar_pedido_de_foto(uuid, timestamptz, uuid, uuid)'::regprocedure,
$a$    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, registrada_por)
    values (v_m.id, v_usuario, v_casa, 'suporte', v_chegou, operacao_registrar_pedido_de_foto.operador_id)$a$,
$b$    insert into privado.revisao_de_foto (midia_id, usuario_id, estabelecimento_id, origem, pedida_em, registrada_por, barrada)
    values (v_m.id, v_usuario, v_casa, 'suporte', v_chegou, operacao_registrar_pedido_de_foto.operador_id,
            exists (select 1 from privado.foto_barrada b where b.midia_id = v_m.id))$b$),
      -- A decisão de uma pessoa: aprovar pede a foto conferida, e confere o código de novo. Na barrada, é a decisão da revisão.
      ('privado.operacao_decidir_foto(uuid, text, text, text, uuid)'::regprocedure,
$a$  update privado.revisao_de_foto r
     set decisao =$a$,
$b$  -- Na barrada, a pessoa lê sempre o mesmo motivo: outro daria a entender que houve algo além da foto.
  if v_r.barrada and v_pedido = 'recusar' and v_motivo <> 'foto_inadequada' then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  if v_pedido = 'aprovar' and privado.reenvio_ligado() and not v_r.barrada then
    if not exists (select 1 from privado.foto_conferida f where f.midia_id = v_midia) then
      perform public.erro(409, 'foto_nao_conferida', 'midia_id');
    end if;
    if privado.codigo_da_conferida(v_midia) is not null then
      perform privado.barrar_foto(v_midia, privado.codigo_da_conferida(v_midia));
      return jsonb_build_object('midia_id', v_midia, 'ja_estava_decidida', false, 'decisao', 'barrada');
    end if;
  end if;
  if v_r.barrada then
    if v_pedido = 'aprovar' then
      update privado.foto_barrada b set liberada = true, codigo_id = null where b.midia_id = v_midia;
    else
      delete from privado.foto_barrada b where b.midia_id = v_midia;
    end if;
  end if;

  update privado.revisao_de_foto r
     set decisao =$b$),
      -- Ao publicar, relê decisão e código.
      ('privado.publicar_foto_decidida(uuid)'::regprocedure,
$a$  update privado.revisao_de_foto r set publicada_em = privado.agora() where r.id = v_r;$a$,
$b$  if privado.reenvio_ligado() then
    if privado.ha_caso_separado_sem_codigo() or privado.foto_espera_decisao(p_midia) then
      return 'espera';
    end if;
    if privado.codigo_da_conferida(p_midia) is not null then
      update privado.revisao_de_foto r set encerrada_em = privado.agora() where r.id = v_r;
      perform privado.barrar_foto(p_midia, privado.codigo_da_conferida(p_midia));
      return 'barrada';
    end if;
  end if;
  update privado.revisao_de_foto r set publicada_em = privado.agora() where r.id = v_r;$b$),
      ('privado.validar_expurgo_midia_perfil(uuid, text, jsonb)'::regprocedure,
$a$  if privado.foto_presa_a_caso(p_id) then$a$,
$b$  -- O arquivo da foto escondida só se apaga depois de lido, dentro do teto.
  if privado.reenvio_ligado()
     and exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'foto_perfil' and e.referencia = p_id and e.devolvido_em is null and e.codigo_em is null
                    and e.escondido_em > privado.agora() - privado.teto_do_codigo()) then
    return false;
  end if;

  if privado.foto_presa_a_caso(p_id) then$b$),
      -- A fila de código não usa o provedor.
      ('privado.disparar_moderar_midia()'::regprocedure,
$a$  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp()) then$a$,
$b$  if exists (select 1 from pgmq.q_foto_pessoa q where q.vt <= clock_timestamp())
     or (privado.reenvio_ligado() and exists (select 1 from pgmq.q_codigo_de_foto q where q.vt <= clock_timestamp())) then$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

-- A saúde vem inteira, como na 20261225185000, com a vigilância do reenvio: sem recorte, o corpo não depende da ordem de aplicação.
CREATE OR REPLACE FUNCTION privado.verificar_saude()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_alertas               int := 0;
  v_idade_despacho        interval;
  v_idade_email           interval;
  v_falhas_cron           int;
  v_notif_falhas          int;
  v_fcm_config_falhas     int;
  v_despachos_travados    int;
  v_falhas_exec           int;
  v_moderacoes_vencidas   int;
  v_contestacoes_vencidas int;
  v_tentativas            int;
  v_pgnet_transporte_falhas int;
  v_pgnet_recusadas_falhas  int;
  v_agora                 timestamptz := privado.agora();
  v_teto_janela           interval;
  v_coleta                privado.registro_acesso_coleta%rowtype;
  v_atraso_mb             numeric;
  v_gatilhos_ausentes     int := 0;
  v_com_nome_ou_foto      int := 0;
  v_entradas_antigas      int := 0;
  v_conferiu_nome_e_foto  boolean := true;
  v_lock_timeout          text;
begin
  -- 0. Autoproteção do slot do registro de acessos (20261108110000). Vem antes de qualquer alerta, porque recriar
  --    o slot exige uma transação sem escrita. Se falhar aqui, o item 11 ainda alerta pelo atraso.
  begin
    perform privado.proteger_slot_registro_acesso('verificar_saude');
  exception when others then
    null;
  end;

  -- 1. Job de despacho ativo (RNF12)
  if not exists (
    select 1 from cron.job
     where jobname = 'reprocessar_despacho' and active = true
  ) then
    if privado.emitir_alerta('job_despacho_parado', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 2. Idade da mensagem mais velha nas filas pgmq (teto de 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_despacho') then
    select v_agora - min(enqueued_at) into v_idade_despacho from pgmq.q_despacho;
    if v_idade_despacho is not null and v_idade_despacho > interval '15 minutes' then
      if privado.emitir_alerta('fila_despacho_antiga', extract(epoch from v_idade_despacho)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_email') then
    select v_agora - min(enqueued_at) into v_idade_email from pgmq.q_email;
    if v_idade_email is not null and v_idade_email > interval '15 minutes' then
      if privado.emitir_alerta('fila_email_antiga', extract(epoch from v_idade_email)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 3. Falhas recentes em cron.job_run_details (últimos 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'cron' and tablename = 'job_run_details') then
    select count(*) into v_falhas_cron
      from cron.job_run_details
     where status = 'failed'
       and end_time > v_agora - interval '15 minutes';
    if v_falhas_cron > 0 then
      if privado.emitir_alerta('job_cron_falhou', v_falhas_cron) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 4. Notificações com estado 'falhou' na última hora, menos as que não tinham aparelho capaz de receber
  --    ('sem_dispositivo', 'versao_nao_suportada'): não são falha de entrega nossa (B-119). 'is distinct from'
  --    para motivo nulo (ou motivo novo) continuar contando.
  select count(*) into v_notif_falhas
    from public.notificacao
   where estado_entrega = 'falhou'
     and motivo_falha is distinct from 'sem_dispositivo'
     and motivo_falha is distinct from 'versao_nao_suportada'
     and enviada_em > v_agora - interval '1 hour';
  if v_notif_falhas > 0 then
    if privado.emitir_alerta('notificacao_push_falhou', v_notif_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 4b. Falha de configuração do FCM (projeto inexistente ou URL incorreta):
  -- Notificações que falharam com motivo 'NOT_FOUND' nos últimos 15 minutos (sugestão do Oráculo).
  select count(*) into v_fcm_config_falhas
    from public.notificacao
   where motivo_falha = 'NOT_FOUND'
     and estado_entrega = 'falhou'
     and enviada_em > v_agora - interval '15 minutes';
  if v_fcm_config_falhas > 0 then
    if privado.emitir_alerta('fcm_configuracao_suspeita', v_fcm_config_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 5. Despachos esperando além do teto de RN23
  v_teto_janela := coalesce(privado.parametro_de_notificacao('teto_janela'), interval '30 minutes');
  select count(*) into v_despachos_travados
    from public.despacho d
    join public.vaga v on v.id = d.vaga_id
   where d.notificacao_id is null
     and v.estado = 'publicada'
     and v.inicio_em > v_agora
     and d.criado_em < v_agora - (v_teto_janela + interval '15 minutes');
  if v_despachos_travados > 0 then
    if privado.emitir_alerta('despacho_esperando_alem_do_teto', v_despachos_travados) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 6. Falhas de execução registradas por Edge Functions nos últimos 15 minutos
  select count(*) into v_falhas_exec
    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes' and origem <> 'limite_documento';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Alerta próprio para o limite de tentativas ao informar o documento: um por código, sem disputar a vez de outra falha.
  declare v_limite record;
  begin
    for v_limite in
      select f.codigo, count(*) as total from privado.falha_execucao f
       where f.origem = 'limite_documento' and f.criada_em > v_agora - interval '15 minutes'
       group by f.codigo
    loop
      if privado.emitir_alerta(left('limite_documento_' || v_limite.codigo, 60), v_limite.total) then
        v_alertas := v_alertas + 1;
      end if;
    end loop;
  end;

  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Documento de teste: avisa sempre que houver linha na tabela.
  declare v_documentos_de_teste integer;
  begin
    select count(*) into v_documentos_de_teste from privado.documento_de_teste;
    if v_documentos_de_teste > 0 and privado.emitir_alerta('documento_de_teste_no_banco', v_documentos_de_teste) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Nova análise de foto esperando: a equipe sabe com 24 horas de espera, de novo no 5º dia e, passado o teto, uma vez por dia.
  declare
    v_analises integer;
    v_marca    record;
  begin
    for v_marca in
      select * from (values ('nova_analise_24h', interval '24 hours'), ('nova_analise_5_dias', interval '96 hours')) t (codigo, espera)
    loop
      -- Só quem chegou à marca depois do último aviso dela.
      select count(*) into v_analises from privado.midia m
       where m.estado = 'em_analise' and m.nova_analise_pedida_em + v_marca.espera <= v_agora
         and m.nova_analise_pedida_em + v_marca.espera
             > coalesce((select a.ultimo_em from privado.alerta_emitido a where a.codigo = v_marca.codigo), '-infinity');
      if v_analises > 0 and privado.emitir_alerta(v_marca.codigo, v_analises) then v_alertas := v_alertas + 1; end if;
    end loop;

    select count(*) into v_analises from privado.midia m
     where m.estado = 'em_analise' and m.nova_analise_pedida_em <= v_agora - privado.teto_da_nova_analise();
    if v_analises > 0
       and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'nova_analise_espera_pessoa' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('nova_analise_espera_pessoa', v_analises) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  v_alertas := v_alertas + privado.vigiar_reenvio();

  -- 7. Denúncias abertas além do prazo do tipo (Diretriz 1.2 da App Store, Item 21; regra do Cauê, 24/11/2026):
  --    a regra mora em privado.denuncia_prazo_ate (a mesma que a fila de plantão, privado.moderacao_pendente,
  --    e o console consultar-ocorrencias.sql usam): motivo 'outro' sem foto vence depois de 5 dias úteis; todo o
  --    resto (foto, risco_seguranca, assedio, discriminacao e motivo irreconhecível, falha fechada) vence em 24 h.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia
   where tipo = 'denuncia'
     and resolvido_em is null
     and v_agora > privado.denuncia_decidir_ate(id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('moderacao_vencida', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7b. Denúncia urgente aberta com o conteúdo ainda no ar: repete a cada hora até alguém agir, sem esperar vencer.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and o.resolvido_em is null
     and privado.motivo_urgente(o.motivo)
     and d.conteudo <> 'nenhum'
     and not privado.denuncia_esconde(o.id)
     and not privado.denuncia_de_conteudo_mantido(o.id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('denuncia_urgente_aberta', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7c. Conteúdo escondido e sem decisão perto do fim das 24 horas.
  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();

  -- 8. Contestações de suspensão abertas há mais de 5 dias úteis sem resolução (RN13, Item 21b)
  select count(*) into v_contestacoes_vencidas
    from public.ocorrencia
   where tipo = 'contestacao'
     and resolvido_em is null
     and (v_agora at time zone 'America/Sao_Paulo')::date > privado.prazo_de_resposta(criada_em);
  if v_contestacoes_vencidas > 0 then
    if privado.emitir_alerta('contestacao_vencida', v_contestacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 9. Falhas assíncronas do pg_net em net._http_response nos últimos 15 min (Item 22)
  begin
    if (
      exists (select 1 from privado.ambiente where eh_teste)
      and coalesce(current_setting('frila.simular_sem_pgnet', true), 'off') = 'on'
    ) then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    elsif exists (select 1 from pg_tables where schemaname = 'net' and tablename = '_http_response')
       and has_table_privilege('postgres', 'net._http_response', 'select') then
      if (
        exists (select 1 from privado.ambiente where eh_teste)
        and coalesce(current_setting('frila.simular_excecao_pgnet', true), 'off') = 'on'
      ) then
        raise exception 'simulacao de erro pgnet em tempo de execucao';
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and (
             timed_out = true
             or error_msg is not null
             or status_code >= 500
           )
      $dyn$ into v_pgnet_transporte_falhas using v_agora;

      if v_pgnet_transporte_falhas >= 3 then
        if privado.emitir_alerta('pgnet_falha_transporte', v_pgnet_transporte_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and status_code in (401, 403, 404)
      $dyn$ into v_pgnet_recusadas_falhas using v_agora;

      if v_pgnet_recusadas_falhas > 0 then
        if privado.emitir_alerta('pgnet_resposta_recusada', v_pgnet_recusadas_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    else
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 10. Tentativas recusadas de demonstração nos últimos 15 min (demonstracao_sob_ataque)
  select count(*) into v_tentativas
    from public.entrada_demonstracao
   where aceita = false
     and em >= v_agora - interval '15 minutes';

  if v_tentativas >= 10 then
    if privado.emitir_alerta(
      'demonstracao_sob_ataque',
      jsonb_build_object(
        'tentativas_recusadas_15min', v_tentativas,
        'teto', 10
      )
    ) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 11. Registro de acessos (Marco Civil art. 15, 20261108110000), só com a coleta ligada:
  --  a) o consumidor não consome há mais de 15 minutos;
  --  b) o atraso do slot passou da metade do teto (a autoproteção derruba no teto).
  -- Os buracos já entram em privado.falha_execucao e acendem o item 6.
  begin
    select c.* into v_coleta from privado.registro_acesso_coleta c where c.unica;
    if coalesce(v_coleta.ligada, false) then
      if coalesce(v_coleta.consumido_em, v_coleta.alterada_em) < v_agora - interval '15 minutes' then
        if privado.emitir_alerta('registro_acesso_parado', jsonb_build_object(
             'valor', round(extract(epoch from v_agora - coalesce(v_coleta.consumido_em, v_coleta.alterada_em)) / 60),
             'unidade', 'minutos')) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
      -- Pelo restart_lsn, que é o que retém o WAL (Lince AG 2, E7b).
      select round(pg_wal_lsn_diff(pg_current_wal_lsn(), s.restart_lsn) / 1048576.0, 1)
        into v_atraso_mb
        from pg_catalog.pg_replication_slots s
       where s.slot_name = privado.slot_registro_acesso();
      if v_atraso_mb is not null and v_atraso_mb > v_coleta.teto_wal_mb / 2.0 then
        if privado.emitir_alerta('registro_acesso_wal_atrasado', jsonb_build_object(
             'valor', v_atraso_mb, 'teto_mb', v_coleta.teto_wal_mb)) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('registro_acesso_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 12. Nome e foto do login social (Política 1.8, 20/12/2026; migrações 20261220110000 e 20261220110500). Só
  --     contagens. Falha na própria conferência (o Auth mudou uma tabela, a função sumiu, a tabela está travada) também
  --     avisa e não derruba o resto.
  --
  --     A rodada é uma transação só: esperar por uma tabela do Auth travada (um `alter table` de atualização) seguraria
  --     os alertas dos itens acima. Por isso a leitura espera trava por no máximo 2 s, só aqui; o valor de quem chamou
  --     volta no fim (na falha, o próprio rollback do bloco o devolve). Limite deste cuidado: o `statement_timeout` do
  --     comando inteiro, se estourar, ainda derruba a rodada toda, porque o `when others` não pega o cancelamento.
  --     Os avisos saem fora do bloco, para uma falha na leitura não desfazer o que já foi medido.
  v_lock_timeout := current_setting('lock_timeout');
  begin
    perform set_config('lock_timeout', '2s', true);

    -- a) gatilho ausente ou desligado, em qualquer das três tabelas do Auth.
    select count(*) into v_gatilhos_ausentes
      from (values ('auth.users'), ('auth.identities'), ('auth.audit_log_entries')) t(tabela)
     where not exists (select 1 from pg_catalog.pg_trigger g
                        where g.tgrelid = to_regclass(t.tabela) and g.tgname = 'frila_sem_nome_nem_foto'
                          and g.tgenabled in ('O', 'A'));

    -- b) a rotina diária deixou entrada não terminada com mais de 2 dias. Entre o agendamento e a primeira rodada as
    --    antigas ainda estão lá: enquanto o job está ativo e nunca rodou, não é falha. O histórico do pg_cron é
    --    guardado por 7 dias, então um job diário que já rodou sempre tem registro.
    select count(*) into v_entradas_antigas
      from auth.flow_state f
     where f.created_at < v_agora - interval '2 days'
       and not exists (
         select 1 from cron.job j
          where j.jobname = 'apagar_entradas_nao_terminadas' and j.active
            and not exists (select 1 from cron.job_run_details d where d.jobid = j.jobid));

    -- c) ligação social ou conta que guarda o que os gatilhos teriam tirado. Por último: são as tabelas mais usadas,
    --    e o que foi medido acima sai mesmo se esta leitura falhar.
    select (select count(*) from auth.identities i
             where i.provider not in ('email', 'phone')
               and i.identity_data is distinct from privado.ligacao_sem_nome_nem_foto(i.identity_data))
         + (select count(*) from auth.users u
             where u.raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(u.raw_user_meta_data))
      into v_com_nome_ou_foto;

    perform set_config('lock_timeout', v_lock_timeout, true);
  exception
    when others then
      v_conferiu_nome_e_foto := false;
  end;

  if v_gatilhos_ausentes > 0 then
    if privado.emitir_alerta('nome_foto_gatilho_ausente', v_gatilhos_ausentes) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_com_nome_ou_foto > 0 then
    if privado.emitir_alerta('nome_foto_guardado', v_com_nome_ou_foto) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_entradas_antigas > 0 then
    if privado.emitir_alerta('entrada_nao_terminada_antiga', v_entradas_antigas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if not v_conferiu_nome_e_foto then
    if privado.emitir_alerta('nome_foto_monitor_indisponivel', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma
  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.
  declare v_guarda_cegos int;
  begin
    select count(*) into v_guarda_cegos from public.ocorrencia o
     where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
       and floor(extract(epoch from (v_agora - o.criada_em)) / 86400) > 30
       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where floor(extract(epoch from (k.conferida_em - o.criada_em)) / 86400) > 30)
       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);
    if v_guarda_cegos > 0 and privado.emitir_alerta('caso_guarda_sem_conferencia', v_guarda_cegos) then
      v_alertas := v_alertas + 1;
    end if;
  exception when others then null;
  end;
  -- Conferência da guarda atrasada: só existe com caso aberto. Passam mais de 10 dias desde o mais recente entre a última
  -- conferência e o caso aberto mais antigo: um caso recém-chegado não herda o atraso de uma conferência velha. Só a contagem
  -- de dias (nunca qual caso).
  declare v_aberto_desde timestamptz; v_dias_sem numeric;
  begin
    select min(o.criada_em) into v_aberto_desde from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null;
    if v_aberto_desde is not null then
      -- greatest ignora nulo: nunca conferida, conta desde o caso.
      select extract(epoch from (v_agora - greatest(v_aberto_desde, max(c.conferida_em)))) / 86400 into v_dias_sem
        from privado.guarda_da_apuracao_conferencia c;
      if v_dias_sem > 10 and privado.emitir_alerta('conferencia_da_guarda_atrasada', round(v_dias_sem)) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception when others then null;
  end;
  return v_alertas;
end $function$;;

-- ── 8. Quem executa ───────────────────────────────────────────────────────────

revoke all on function privado.reenvio_ligado(), privado.confirmar_reenvio(text), privado.chave_do_reenvio(), privado.travar_dono_da_foto(uuid), privado.dono_da_foto(uuid),
  privado.codigo_vale(uuid), privado.codigo_que_casa(text[], bit), privado.teto_do_codigo(), privado.foto_espera_decisao(uuid), privado.ha_caso_separado_sem_codigo(),
  privado.pedir_codigo(uuid), privado.guardar_codigo_da_foto(uuid, text, text), privado.soltar_fotos_que_esperam(uuid), privado.acompanhar_escondido(),
  privado.barrar_foto(uuid, uuid), privado.conferir_foto(uuid, text[], text, bigint), privado.codigo_da_conferida(uuid), privado.concluir_foto(bigint, uuid, boolean, text, text),
  privado.soltar_o_que_se_leu(), privado.vigiar_reenvio(), privado.zerar_reenvio(), privado.reenvio_ficou_sem_limite()
  from public, anon, authenticated, service_role;
grant execute on function privado.chave_do_reenvio(), privado.guardar_codigo_da_foto(uuid, text, text), privado.conferir_foto(uuid, text[], text, bigint),
  privado.concluir_foto(bigint, uuid, boolean, text, text) to service_role;
