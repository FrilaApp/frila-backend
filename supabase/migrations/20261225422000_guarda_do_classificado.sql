-- Guarda do conteúdo classificado (20261225422000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225414000.

-- ── 1. O que se registra ─────────────────────────────────────────────────────
-- `alvo`: a retirada (na feita pela equipe, a ocorrência dela); na foto, o arquivo.
create table privado.guarda_do_classificado (
  conteudo            text        not null,
  alvo                uuid        not null,
  desde               timestamptz,
  solta_em            timestamptz,
  soltura             uuid,
  analisada_em        timestamptz,
  avisado_em          timestamptz,
  aviso_emitido_em    timestamptz,
  aviso_confirmado_em timestamptz,
  primary key (conteudo, alvo)
);
comment on table privado.guarda_do_classificado is 'Guarda do conteúdo classificado. A regra está no roteiro interno.';

-- Sem chave estrangeira.
create table privado.pendencia_do_classificado (
  conteudo      text not null,
  alvo          uuid not null,
  ocorrencia_id uuid not null,
  primary key (conteudo, alvo, ocorrencia_id)
);
comment on table privado.pendencia_do_classificado is 'Pendência da guarda. A regra está no roteiro interno.';

-- O caso a que um repetido foi ligado.
create table privado.repeticao_do_caso (
  ocorrencia_id uuid primary key,
  caso_id       uuid not null
);
comment on table privado.repeticao_do_caso is 'Caso repetido e o caso a que foi ligado. A regra está no roteiro interno.';

create table privado.copia_do_classificado (
  copia    uuid not null,
  origem   uuid not null,
  identica boolean not null,
  primary key (copia, origem)
);
comment on table privado.copia_do_classificado is 'Vínculo entre a foto barrada e a foto de origem. A regra está no roteiro interno.';

alter table privado.guarda_do_classificado enable row level security;
alter table privado.pendencia_do_classificado enable row level security;
alter table privado.repeticao_do_caso enable row level security;
alter table privado.copia_do_classificado enable row level security;
revoke all on privado.guarda_do_classificado, privado.pendencia_do_classificado, privado.repeticao_do_caso, privado.copia_do_classificado
  from public, anon, authenticated, service_role;

-- O teto muda só aqui. Nulo: sem teto.
create function privado.teto_da_guarda_do_classificado()
returns interval language sql immutable set search_path to '' as $$ select null::interval $$;

create function privado.alvo_da_guarda(p_conteudo text, p_retirada uuid, p_referencia uuid)
returns uuid language sql immutable set search_path to '' as $$
  select case when p_conteudo = 'foto_perfil' then p_referencia else p_retirada end
$$;

create function privado.classificado_como_crianca(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
           select 1 from privado.conteudo_escondido e
            where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo and e.devolvido_em is null
              and (e.classificacao = 'crianca' or e.classificacao is null and e.decisao = 'retirar' and e.regra_aplicada = 'crianca'))
      or p_conteudo = 'foto_perfil' and exists (
           select 1 from privado.decisao_da_foto f
            where f.midia_id = p_alvo and f.classificacao = 'crianca' and f.situacao = 'retirado')
      or p_conteudo = 'texto_vaga' and exists (
           select 1 from privado.regra_da_decisao r join public.ocorrencia o on o.id = r.ocorrencia_id
            where r.ocorrencia_id = p_alvo and r.regra = 'crianca' and o.tipo = 'suporte'
              and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado')
$$;

-- Algum registro do mesmo lugar.
create function privado.classificado_no_lugar(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = p_conteudo and e.referencia = p_referencia
                    and privado.classificado_como_crianca(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia)))
$$;

-- As retiradas a que uma denúncia está ligada.
create function privado.retiradas_do_caso(p_ocorrencia uuid)
returns table (conteudo text, alvo uuid)
language sql stable security definer set search_path to '' as $$
  with retirada (id) as (
    select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia
    union
    select l.retirada from privado.retirada_ligada_a_denuncia l where l.ocorrencia_id = p_ocorrencia
  )
  select e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia)
    from retirada x join privado.conteudo_escondido e on e.id = x.id
  union
  select 'foto_perfil', f.midia_id from retirada x join privado.decisao_da_foto f on f.retirada_id = x.id
  union
  select 'texto_vaga', r.ocorrencia_id from retirada x join privado.regra_da_decisao r on r.ocorrencia_id = x.id
  union
  select 'foto_perfil', o.midia_id from public.ocorrencia o where o.id = p_ocorrencia and o.midia_id is not null
$$;

-- As denúncias ligadas hoje a um alvo.
create function privado.casos_do_classificado(p_conteudo text, p_alvo uuid)
returns table (ocorrencia_id uuid, criada_em timestamptz, marca text, validado boolean)
language sql stable security definer set search_path to '' as $$
  with retirada (id) as (
    select e.id from privado.conteudo_escondido e
     where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
    union
    select f.retirada_id from privado.decisao_da_foto f where p_conteudo = 'foto_perfil' and f.midia_id = p_alvo
    union
    select p_alvo where p_conteudo = 'texto_vaga'
  )
  select o.id, o.criada_em, g.marca, g.validado_em is not null
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.guarda_menor g on g.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and (d.escondido_id in (select r.id from retirada r)
          or exists (select 1 from privado.retirada_ligada_a_denuncia l
                      where l.ocorrencia_id = o.id and l.retirada in (select r.id from retirada r))
          or p_conteudo = 'foto_perfil' and o.midia_id = p_alvo)
$$;

create function privado.analise_registrada(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.guarda_do_classificado g
                  where g.conteudo = p_conteudo and g.alvo = p_alvo and g.analisada_em is not null)
     and not exists (select 1 from privado.pendencia_do_classificado p where p.conteudo = p_conteudo and p.alvo = p_alvo)
$$;

-- `p_arquivo`: a pergunta é sobre o arquivo da foto, e não sobre o registro.
create function privado.guarda_propria_do_classificado(p_conteudo text, p_alvo uuid, p_arquivo boolean)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.classificado_como_crianca(p_conteudo, p_alvo)
         and not privado.analise_registrada(p_conteudo, p_alvo)
         and coalesce(privado.agora() < (select g.desde from privado.guarda_do_classificado g
                                          where g.conteudo = p_conteudo and g.alvo = p_alvo)
                                        + privado.teto_da_guarda_do_classificado(), true)
      or exists (select 1 from privado.guarda_do_classificado g
                  where g.conteudo = p_conteudo and g.alvo = p_alvo and g.solta_em is not null
                    and (privado.agora() < g.solta_em + interval '8 days'
                         or coalesce(privado.agora() < g.aviso_confirmado_em + interval '7 days', true)))
         and not (p_arquivo and p_conteudo = 'foto_perfil'
                  and exists (select 1 from privado.casos_do_classificado(p_conteudo, p_alvo) c
                               where c.marca = 'indicio' and c.validado))
$$;

-- O arquivo, o original e as cópias.
create function privado.guarda_do_classificado_vale(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.guarda_propria_do_classificado(p_conteudo, p_alvo, true)
      or p_conteudo = 'foto_perfil' and exists (
           select 1 from privado.copia_do_classificado v
            where v.copia = p_alvo and privado.guarda_propria_do_classificado('foto_perfil', v.origem, v.identica))
$$;

-- O registro, a decisão e o resto do caso.
create function privado.guarda_do_registro_vale(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.guarda_propria_do_classificado(p_conteudo, p_alvo, false)
$$;

-- A denúncia que ainda deve uma análise a algo guardado.
create function privado.denuncia_com_pendencia_guardada(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.pendencia_do_classificado p
                  where p.ocorrencia_id = p_ocorrencia and privado.guarda_do_registro_vale(p.conteudo, p.alvo))
$$;

-- Há retirada da equipe guardada nesta vaga.
create function privado.vaga_com_classificado_da_equipe(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.guarda_do_classificado g
     where g.conteudo = 'texto_vaga'
       and (exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = p_vaga and t.ocorrencia_id = g.alvo)
            or exists (select 1 from privado.vaga_ocultada v where v.vaga_id = p_vaga and v.ocorrencia_id = g.alvo)
            or exists (select 1 from privado.regra_da_decisao r
                        where r.ocorrencia_id = g.alvo and privado.vaga_da_retirada(r.ocorrencia_id) = p_vaga))
       and privado.guarda_do_registro_vale(g.conteudo, g.alvo))
$$;

-- A mesma recusa dos outros comandos que devolvem. `p_o_que`: 'vaga' ou 'texto', o que o comando desfaz.
create function privado.recusar_volta_do_classificado(p_vagas uuid[], p_o_que text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if exists (
    select 1 from (select v.vaga_id, v.ocorrencia_id from privado.vaga_ocultada v where p_o_que = 'vaga'
                   union all
                   select t.vaga_id, t.ocorrencia_id from privado.texto_da_vaga_ocultado t where p_o_que = 'texto') x
     where x.vaga_id = any (p_vagas)
       and (privado.classificado_como_crianca('texto_vaga', x.ocorrencia_id)
            or privado.guarda_do_registro_vale('texto_vaga', x.ocorrencia_id))) then
    perform public.erro(409, 'caso_separado');
  end if;
end $$;

-- A vaga inteira guardada: o texto dela está na própria vaga.
create function privado.vaga_inteira_guardada(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.vaga_ocultada v
                  where v.vaga_id = p_vaga and privado.guarda_do_registro_vale('texto_vaga', v.ocorrencia_id))
$$;

create function privado.protocolo_do_classificado(p_conteudo text, p_alvo uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select p.ocorrencia_id from privado.pendencia_do_classificado p
       left join public.ocorrencia o on o.id = p.ocorrencia_id
      where p.conteudo = p_conteudo and p.alvo = p_alvo order by o.criada_em, p.ocorrencia_id limit 1),
    (select c.ocorrencia_id from privado.casos_do_classificado(p_conteudo, p_alvo) c order by c.criada_em, c.ocorrencia_id limit 1),
    (select e.id from privado.conteudo_escondido e
      where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
      order by e.escondido_em, e.id limit 1),
    (select f.retirada_id from privado.decisao_da_foto f
      where p_conteudo = 'foto_perfil' and f.midia_id = p_alvo and f.retirada_id is not null order by f.id limit 1),
    p_alvo)
$$;

-- ── 2. O registro acompanha o que muda ───────────────────────────────────────
-- Se o caso repetido ainda deve a análise. A regra está no roteiro interno.
create function privado.repetido_sai(p_ocorrencia uuid, p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with recursive cadeia (id, n) as (
    select x.caso_id, 1 from privado.repeticao_do_caso x where x.ocorrencia_id = p_ocorrencia
    union all
    select x.caso_id, c.n + 1 from cadeia c
      join privado.guarda_menor g on g.ocorrencia_id = c.id and g.marca = 'repetido'
      join privado.repeticao_do_caso x on x.ocorrencia_id = c.id
     where c.n < 20
  ), fim as (select c.id from cadeia c order by c.n desc limit 1)
  select case when not exists (select 1 from fim)
    -- Sem a ligação gravada.
    then exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
                  where d.ocorrencia_id = p_ocorrencia and e.conteudo = p_conteudo
                    and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo)
    else exists (select 1 from fim cross join lateral privado.retiradas_do_caso(fim.id) f
                  where f.conteudo = p_conteudo and f.alvo = p_alvo) end
$$;

create function privado.acompanhar_guarda_do_classificado(p_conteudo text, p_alvo uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_classificado boolean;
begin
  if p_alvo is null then
    return;
  end if;
  v_classificado := privado.classificado_como_crianca(p_conteudo, p_alvo);
  if v_classificado then
    -- Espera quem está apagando uma denúncia ligada; as leituras seguintes já não veem a que saiu.
    perform 1 from public.ocorrencia o
     where o.id in (select c.ocorrencia_id from privado.casos_do_classificado(p_conteudo, p_alvo) c)
     order by o.id for key share;
    -- O que as denúncias ligadas já dizem.
    insert into privado.guarda_do_classificado as g (conteudo, alvo, analisada_em)
    select p_conteudo, p_alvo, privado.agora()
     where exists (select 1 from privado.casos_do_classificado(p_conteudo, p_alvo) c where c.marca in ('indicio', 'sem_indicio'))
    on conflict (conteudo, alvo) do update set analisada_em = excluded.analisada_em where g.analisada_em is null;
    insert into privado.pendencia_do_classificado (conteudo, alvo, ocorrencia_id)
    select p_conteudo, p_alvo, c.ocorrencia_id from privado.casos_do_classificado(p_conteudo, p_alvo) c
     where c.marca is null or c.marca = 'nao_menor'
        or c.marca = 'repetido' and not privado.repetido_sai(c.ocorrencia_id, p_conteudo, p_alvo)
    on conflict do nothing;
  end if;
  if v_classificado and not privado.analise_registrada(p_conteudo, p_alvo) then
    insert into privado.guarda_do_classificado as g (conteudo, alvo, desde)
    values (p_conteudo, p_alvo, privado.agora())
    on conflict (conteudo, alvo) do update
      set desde = excluded.desde, solta_em = null, soltura = null, avisado_em = null, aviso_emitido_em = null, aviso_confirmado_em = null
      where g.desde is null or g.solta_em is not null;
  else
    update privado.guarda_do_classificado g set solta_em = privado.agora(), soltura = gen_random_uuid()
     where g.conteudo = p_conteudo and g.alvo = p_alvo and g.desde is not null and g.solta_em is null;
    if found then
      -- Reinicia o aviso de apagamento.
      update privado.conteudo_escondido e set aviso_de_apagamento_em = null
       where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
         and e.aviso_de_apagamento_em is not null;
    end if;
  end if;
end $$;

-- Atualiza o que a denúncia tem com cada retirada.
create function privado.anotar_caso_do_classificado(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_marca text;
  r       record;
begin
  -- Espera quem está apagando a denúncia; a que já saiu não vira pendência.
  perform 1 from public.ocorrencia o where o.id = p_ocorrencia and o.tipo = 'denuncia' for key share;
  if not found then
    return;
  end if;
  select g.marca into v_marca from privado.guarda_menor g where g.ocorrencia_id = p_ocorrencia;
  for r in select p.conteudo, p.alvo from privado.pendencia_do_classificado p where p.ocorrencia_id = p_ocorrencia
           union
           select x.conteudo, x.alvo from privado.retiradas_do_caso(p_ocorrencia) x loop
    if v_marca in ('indicio', 'sem_indicio') then
      insert into privado.guarda_do_classificado as g (conteudo, alvo, analisada_em)
      values (r.conteudo, r.alvo, privado.agora())
      on conflict (conteudo, alvo) do update set analisada_em = excluded.analisada_em where g.analisada_em is null;
    end if;
    if v_marca in ('indicio', 'sem_indicio')
       or v_marca = 'repetido' and privado.repetido_sai(p_ocorrencia, r.conteudo, r.alvo) then
      delete from privado.pendencia_do_classificado p
       where p.ocorrencia_id = p_ocorrencia and p.conteudo = r.conteudo and p.alvo = r.alvo;
    elsif privado.classificado_como_crianca(r.conteudo, r.alvo) then
      insert into privado.pendencia_do_classificado (conteudo, alvo, ocorrencia_id)
      values (r.conteudo, r.alvo, p_ocorrencia) on conflict do nothing;
    end if;
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.alvo);
  end loop;
  -- Quem foi ligado a este segue a cadeia.
  if v_marca = 'repetido' then
    perform privado.anotar_caso_do_classificado(x.ocorrencia_id) from privado.repeticao_do_caso x
      join privado.guarda_menor g on g.ocorrencia_id = x.ocorrencia_id and g.marca = 'repetido'
     where x.caso_id = p_ocorrencia and x.caso_id is distinct from x.ocorrencia_id;
  end if;
end $$;

-- A denúncia que sustenta uma classificação (classificar e a correção): espera quem a está apagando, fica com ela
-- até o fim da transação e só então responde. A trava segue a ordem de quem decide: o conteúdo, depois a denúncia.
create or replace function privado.retirada_com_denuncia_liberada(p_retirada uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform 1 from public.ocorrencia o
   where o.id in (select d.ocorrencia_id from privado.denuncia_detalhe d
                   where d.vista_em is not null and p_retirada in (select privado.retiradas_ligadas(d.ocorrencia_id)))
   order by o.id for key share;
  return exists (select 1 from privado.denuncia_detalhe d
                  where d.vista_em is not null and p_retirada in (select privado.retiradas_ligadas(d.ocorrencia_id)));
end $$;

-- A foto barrada e a origem dela.
create function privado.guardar_vinculo_da_copia(p_midia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  delete from privado.copia_do_classificado v
   where v.copia = p_midia and exists (select 1 from privado.foto_barrada b where b.midia_id = p_midia and b.comparada = 'fora');
  insert into privado.copia_do_classificado as v (copia, origem, identica)
  select b.midia_id, e.referencia, b.identica
    from privado.foto_barrada b
    join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
    join privado.conteudo_escondido e on e.id = k.escondido_id
   where b.midia_id = p_midia and (b.identica or b.comparada = 'do_caso') and b.comparada is distinct from 'fora'
     and e.referencia <> p_midia
  on conflict (copia, origem) do update set identica = v.identica or excluded.identica;
end $$;

create function privado.acompanhar_guarda_pelo_registro()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.acompanhar_guarda_do_classificado(new.conteudo, privado.alvo_da_guarda(new.conteudo, new.id, new.referencia));
  return null;
end $$;

create function privado.acompanhar_guarda_pela_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.acompanhar_guarda_do_classificado('foto_perfil', new.midia_id);
  return null;
end $$;

create function privado.acompanhar_guarda_pela_equipe()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.acompanhar_guarda_do_classificado('texto_vaga', new.ocorrencia_id);
  return null;
end $$;

create function privado.acompanhar_guarda_pelo_caso()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.anotar_caso_do_classificado(case when tg_op = 'DELETE' then old.ocorrencia_id else new.ocorrencia_id end);
  return null;
end $$;

create function privado.acompanhar_guarda_pela_copia()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.guardar_vinculo_da_copia(new.midia_id);
  return null;
end $$;

create function privado.acompanhar_guarda_pelo_codigo()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.guardar_vinculo_da_copia(b.midia_id) from privado.foto_barrada b where b.codigo_id = new.codigo_id;
  return null;
end $$;

create trigger guarda_do_classificado_no_codigo
  after insert or update of codigo_id on privado.codigo_do_caso
  for each row execute function privado.acompanhar_guarda_pelo_codigo();
create trigger guarda_do_classificado_no_registro
  after insert or update of classificacao, regra_aplicada, decisao, devolvido_em on privado.conteudo_escondido
  for each row execute function privado.acompanhar_guarda_pelo_registro();
create trigger guarda_do_classificado_na_foto
  after insert or update of classificacao, situacao on privado.decisao_da_foto
  for each row execute function privado.acompanhar_guarda_pela_foto();
create trigger guarda_do_classificado_na_regra
  after insert or update of regra on privado.regra_da_decisao
  for each row execute function privado.acompanhar_guarda_pela_equipe();
create trigger guarda_do_classificado_na_marca
  after insert or update or delete on privado.guarda_menor
  for each row execute function privado.acompanhar_guarda_pelo_caso();
create trigger guarda_do_classificado_no_caso
  after insert or update of escondido_id on privado.denuncia_detalhe
  for each row execute function privado.acompanhar_guarda_pelo_caso();
create trigger guarda_do_classificado_na_ligacao
  after insert on privado.retirada_ligada_a_denuncia
  for each row execute function privado.acompanhar_guarda_pelo_caso();
create trigger guarda_do_classificado_na_copia
  after insert or update of codigo_id, comparada on privado.foto_barrada
  for each row execute function privado.acompanhar_guarda_pela_copia();

-- Registra o que já existe.
create function privado.semear_guarda_do_classificado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  r   record;
  v_n integer := 0;
begin
  insert into privado.repeticao_do_caso (ocorrencia_id, caso_id)
  select distinct on (g.ocorrencia_id) g.ocorrencia_id, substring(x.texto from 'ligado ao caso ([0-9a-f-]{36})')::uuid
    from privado.guarda_menor g
    cross join lateral (
      select o.resultado as texto, o.criada_em from public.ocorrencia o where o.id = g.ocorrencia_id
      union all
      select o.motivo, o.criada_em from public.ocorrencia o
       where o.tipo = 'suporte' and o.motivo like 'Denúncia ' || g.ocorrencia_id || '. Caso repetido, ligado ao caso %') x
   where g.marca = 'repetido' and x.texto ~ 'ligado ao caso [0-9a-f-]{36}'
   order by g.ocorrencia_id, x.criada_em desc
  on conflict do nothing;
  perform privado.anotar_caso_do_classificado(o.id) from public.ocorrencia o where o.tipo = 'denuncia';
  perform privado.guardar_vinculo_da_copia(b.midia_id) from privado.foto_barrada b;
  for r in
    select e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) as alvo from privado.conteudo_escondido e
    union
    select 'foto_perfil', f.midia_id from privado.decisao_da_foto f
    union
    select 'texto_vaga', x.ocorrencia_id from privado.regra_da_decisao x
  loop
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.alvo);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ── A limpeza diária ─────────────────────────────────────────────────────────
create function privado.limpar_guarda_do_classificado(p_limite integer)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_n     integer;
  v_total integer;
begin
  delete from privado.guarda_do_classificado g
   where (g.conteudo, g.alvo) in (
     select x.conteudo, x.alvo from privado.guarda_do_classificado x
      where not privado.classificado_como_crianca(x.conteudo, x.alvo) and not privado.guarda_do_registro_vale(x.conteudo, x.alvo)
      limit p_limite for update skip locked);
  get diagnostics v_total = row_count;
  delete from privado.pendencia_do_classificado p
   where (p.conteudo, p.alvo, p.ocorrencia_id) in (
     select x.conteudo, x.alvo, x.ocorrencia_id from privado.pendencia_do_classificado x
      where not privado.classificado_como_crianca(x.conteudo, x.alvo)
        and not exists (select 1 from privado.guarda_do_classificado g where g.conteudo = x.conteudo and g.alvo = x.alvo)
      limit p_limite for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;
  delete from privado.repeticao_do_caso r
   where r.ocorrencia_id in (
     select x.ocorrencia_id from privado.repeticao_do_caso x
      where not exists (select 1 from public.ocorrencia o where o.id = x.ocorrencia_id)
        and not exists (select 1 from privado.pendencia_do_classificado p where p.ocorrencia_id = x.ocorrencia_id)
      limit p_limite for update skip locked);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;
  -- Vínculos que já não servem.
  delete from privado.copia_do_classificado v
   where (v.copia, v.origem) in (
     select x.copia, x.origem from privado.copia_do_classificado x
      where exists (select 1 from privado.midia m where m.id = x.copia and m.arquivo_apagado_em is not null)
         or not exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = x.origem)
      limit p_limite for update skip locked);
  get diagnostics v_n = row_count;
  return v_total + v_n;
end $$;

-- ── 3. O aviso à equipe ──────────────────────────────────────────────────────
-- Só o tipo, a quantidade, o prazo e o protocolo curto. Não espera linha travada.
create function privado.vigiar_guarda_do_classificado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora   timestamptz := privado.agora();
  v_total   integer := 0;
  v_chaves  text[];
  v_curtos  text[];
  v_revisar text[];
  v_desde   timestamptz;
  v_devido  boolean;
  v_chamar  boolean;
  v_enviou  boolean;
  v_codigo  text;
  r         record;
begin
  with linha as (
    select g.conteudo, g.alvo, g.desde, g.avisado_em from privado.guarda_do_classificado g
     where g.solta_em is null and g.desde <= v_agora - interval '12 hours'
       and privado.guarda_do_classificado_vale(g.conteudo, g.alvo)
       for update of g skip locked
  ), item as (
    select l.*, left(replace(privado.protocolo_do_classificado(l.conteudo, l.alvo)::text, '-', ''), 8) as curto,
           exists (select 1 from privado.casos_do_classificado(l.conteudo, l.alvo) c where c.marca = 'nao_menor') as revisar
      from linha l
  )
  select array_agg(i.conteudo || ' ' || i.alvo order by i.desde, i.alvo),
         array_agg(i.curto order by i.desde, i.alvo),
         coalesce(array_agg(i.curto order by i.desde, i.alvo) filter (where i.revisar), '{}'),
         min(i.desde),
         bool_or(i.avisado_em is null
                 or v_agora >= i.desde + interval '24 hours' and i.avisado_em < i.desde + interval '24 hours'
                 or i.avisado_em <= v_agora - interval '24 hours'),
         bool_or(v_agora >= i.desde + interval '7 days')
    into v_chaves, v_curtos, v_revisar, v_desde, v_devido, v_chamar
    from item i;
  -- Um aviso só, com tudo o que está pendente.
  if v_devido then
    if cardinality(v_chaves) = 1 then
      v_codigo := 'classificado_sem_analise_' || v_curtos[1];
    else
      v_codigo := 'classificado_sem_analise_varios';
    end if;
    v_enviou := privado.emitir_alerta(v_codigo, jsonb_build_object(
      'prazo', to_char((v_desde + interval '24 hours') at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
      'chamar', v_chamar)
      || case when cardinality(v_chaves) = 1 then jsonb_build_object('revisar', cardinality(v_revisar) = 1)
              else jsonb_build_object('quantidade', cardinality(v_chaves), 'revisar', to_jsonb(v_revisar)) end);
    if v_enviou then
      update privado.guarda_do_classificado g set avisado_em = v_agora where g.conteudo || ' ' || g.alvo = any (v_chaves);
      v_total := v_total + 1;
    end if;
  end if;

  -- O aviso de apagamento depois da guarda.
  for r in select g.conteudo, g.alvo, g.soltura from privado.guarda_do_classificado g
            where g.solta_em is not null and g.aviso_confirmado_em is null
              and (g.aviso_emitido_em is null or g.aviso_emitido_em < g.solta_em or g.aviso_emitido_em <= v_agora - interval '24 hours')
              and privado.guarda_do_registro_vale(g.conteudo, g.alvo)
              and (exists (select 1 from privado.conteudo_escondido e
                            where e.conteudo = g.conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = g.alvo)
                   or g.conteudo = 'foto_perfil' and exists (select 1 from privado.decisao_da_foto f where f.midia_id = g.alvo)
                   or g.conteudo = 'texto_vaga' and exists (select 1 from privado.regra_da_decisao d where d.ocorrencia_id = g.alvo))
              for update of g skip locked loop
    if privado.emitir_alerta('apagamento_em_7_dias_guarda_' || replace(r.soltura::text, '-', ''),
         jsonb_build_object('protocolo', left(replace(privado.protocolo_do_classificado(r.conteudo, r.alvo)::text, '-', ''), 8))) then
      update privado.guarda_do_classificado g set aviso_emitido_em = v_agora where g.conteudo = r.conteudo and g.alvo = r.alvo;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;
end $$;

-- ── 4. Quem apaga passa a conferir ───────────────────────────────────────────
do $guarda$
declare
  r     record;
  v_def text;
  v_n   integer;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.contestacao_pendente(e.id)',
     E'select privado.guarda_do_classificado_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))\n      or privado.contestacao_pendente(e.id)', 1),
    ('privado.foto_presa_a_caso(uuid)',
     'or privado.foto_guardada_por_decisao(p_midia)',
     E'or privado.foto_guardada_por_decisao(p_midia)\n      or privado.guarda_do_classificado_vale(''foto_perfil'', p_midia)', 1),
    ('privado.excluir_conta(uuid)',
     'responsavel_local = case', E'responsavel_local = case when privado.vaga_inteira_guardada(g.id) then g.responsavel_local', 1),
    ('privado.excluir_conta(uuid)',
     E'traje             = case', E'traje             = case when privado.vaga_inteira_guardada(g.id) then g.traje', 1),
    ('privado.excluir_conta(uuid)',
     E'observacoes       = case', E'observacoes       = case when privado.vaga_inteira_guardada(g.id) then g.observacoes', 1),
    ('privado.excluir_conta(uuid)',
     E'local             = case\n', E'local             = case when privado.vaga_inteira_guardada(g.id) then g.local\n', 1),
    ('privado.excluir_conta(uuid)',
     $a$and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora;$a$,
     $b$and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora and not privado.vaga_inteira_guardada(g.id);$b$, 1),
    ('privado.executar_retencao_diaria()',
     $a$['decisoes_escondidas_vencidas',     'privado.apagar_decisoes_vencidas(500)'],$a$,
     E'[\'decisoes_escondidas_vencidas\',     \'privado.apagar_decisoes_vencidas(500)\'],\n    [\'guarda_do_classificado_encerrada\', \'privado.limpar_guarda_do_classificado(500)\'],', 1),
    ('privado.o_que_segura_a_decisao(uuid)',
     'when exists (select 1 from e where e.nao_voltou is not null',
     E'when exists (select 1 from e where privado.guarda_do_registro_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))) then ''guarda_do_classificado''\n    when exists (select 1 from e where e.nao_voltou is not null', 1),
    ('privado.apagar_decisoes_da_foto_vencidas(integer)',
     'where f.em <= privado.agora() - interval ''5 years''',
     E'where f.em <= privado.agora() - interval ''5 years''\n       and not privado.guarda_do_registro_vale(''foto_perfil'', f.midia_id)', 1),
    ('privado.vigiar_guarda_menor()',
     'return v_total;',
     E'v_total := v_total + privado.vigiar_guarda_do_classificado();\n  return v_total;', 1),
    -- A recusa é a mesma do comando que devolve.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$if not v_e.original ? 'nome' then$a$,
     $b$if privado.conteudo_separado(v_e.id) or privado.classificado_no_lugar(v_e.conteudo, v_e.referencia)
         or exists (select 1 from privado.conteudo_escondido x
                     cross join lateral privado.casos_do_classificado(x.conteudo, privado.alvo_da_guarda(x.conteudo, x.id, x.referencia)) c
                     where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia and c.marca in ('indicio', 'sem_indicio')) then
        perform public.erro(409, 'caso_separado');
      end if;
      if not v_e.original ? 'nome' then$b$, 1),
    ('privado.desfazer_reanalise(uuid,text,uuid,text)',
     $a$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'$a$,
     $b$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or privado.classificado_no_lugar(v_e.conteudo, v_e.referencia)$b$, 1),
    ('privado.confirmar_aviso_de_apagamento(text)',
     $a$if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$a$,
     $b$if p_codigo ~ '^apagamento_em_7_dias_guarda_[0-9a-f]{32}$' then
    update privado.guarda_do_classificado g set aviso_confirmado_em = privado.agora()
     where g.soltura = right(p_codigo, 32)::uuid and g.aviso_confirmado_em is null;
    return;
  end if;
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$b$, 1),
    -- Os dois caminhos da retirada feita pela equipe: os campos da vaga e o registro.
    ('privado.dado_segurado_por_outro(uuid,uuid,boolean)',
     'select exists (',
     'select privado.vaga_com_classificado_da_equipe(p_vaga) or exists (', 1),
    ('privado.por_que_fica(uuid)',
     'if v_motivo is not null then',
     E'if privado.guarda_do_registro_vale(''texto_vaga'', p_ocorrencia) or privado.denuncia_com_pendencia_guardada(p_ocorrencia) then\n    return ''guarda_do_classificado'';\n  end if;\n  if v_motivo is not null then', 1),
    -- Grava a que caso o repetido foi ligado, antes da marca.
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     'insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)',
     E'insert into privado.repeticao_do_caso (ocorrencia_id, caso_id) values (v_id, v_caso)\n  on conflict on constraint repeticao_do_caso_pkey do update set caso_id = excluded.caso_id;\n  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)', 1),
    -- Os comandos que devolvem a vaga ou o texto dela.
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     'delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     E'perform privado.recusar_volta_do_classificado(array[v_vaga_id], ''vaga'');\n    delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;', 1),
    -- A regra também espera quem está apagando a ocorrência, depois do conteúdo e antes de conferir o vínculo.
    ('privado.operacao_gravar_regra(uuid,text,uuid)',
     $a$ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'));$a$,
     $b$ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'))
     for key share;$b$, 1),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     'delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     E'perform privado.recusar_volta_do_classificado(array[v_vaga_id], ''texto'');\n    delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;', 1),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     'with guardado as (',
     E'perform privado.recusar_volta_do_classificado(v_vagas || array(select x::uuid from jsonb_array_elements_text(coalesce(p_original -> ''locais'', ''[]'')) x), ''texto'');\n  with guardado as (', 1),
    -- Sem cópia, não há vaga nem evento de cópia a procurar.
    ('privado.ordem_sobre_a_copia(uuid)',
     'or e.conteudo = ''texto_vaga'' and exists (',
     'or e.copia_sob_ordem is not null and e.conteudo = ''texto_vaga'' and exists (', 2)
  ) x (funcao, antes, depois, vezes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    v_n := (length(v_def) - length(replace(v_def, r.antes, ''))) / length(r.antes);
    if v_n <> r.vezes then
      raise exception 'guarda_do_classificado: o trecho esperado não está % vez(es) em %', r.vezes, r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $guarda$;

revoke all on function
  privado.teto_da_guarda_do_classificado(), privado.alvo_da_guarda(text, uuid, uuid), privado.classificado_como_crianca(text, uuid),
  privado.classificado_no_lugar(text, uuid), privado.retiradas_do_caso(uuid), privado.casos_do_classificado(text, uuid),
  privado.analise_registrada(text, uuid), privado.guarda_propria_do_classificado(text, uuid, boolean),
  privado.guarda_do_classificado_vale(text, uuid), privado.guarda_do_registro_vale(text, uuid),
  privado.denuncia_com_pendencia_guardada(uuid), privado.vaga_com_classificado_da_equipe(uuid), privado.vaga_inteira_guardada(uuid),
  privado.recusar_volta_do_classificado(uuid[], text), privado.protocolo_do_classificado(text, uuid),
  privado.repetido_sai(uuid, text, uuid), privado.acompanhar_guarda_do_classificado(text, uuid),
  privado.anotar_caso_do_classificado(uuid), privado.guardar_vinculo_da_copia(uuid), privado.limpar_guarda_do_classificado(integer),
  privado.acompanhar_guarda_pelo_registro(), privado.acompanhar_guarda_pela_foto(), privado.acompanhar_guarda_pela_equipe(),
  privado.acompanhar_guarda_pelo_caso(), privado.acompanhar_guarda_pela_copia(), privado.acompanhar_guarda_pelo_codigo(),
  privado.semear_guarda_do_classificado(), privado.vigiar_guarda_do_classificado()
  from public, anon, authenticated;

select privado.semear_guarda_do_classificado();
