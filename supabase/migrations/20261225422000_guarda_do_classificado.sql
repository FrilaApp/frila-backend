-- Guarda do conteúdo classificado (20261225422000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225414000.

-- ── 1. O que se registra ─────────────────────────────────────────────────────
-- `alvo`: a retirada; na foto, o arquivo.
create table privado.guarda_do_classificado (
  conteudo            text        not null,
  alvo                uuid        not null,
  desde               timestamptz,
  solta_em            timestamptz,
  analisada_em        timestamptz,
  avisado_em          timestamptz,
  aviso_emitido_em    timestamptz,
  aviso_confirmado_em timestamptz,
  primary key (conteudo, alvo)
);
comment on table privado.guarda_do_classificado is 'Guarda do conteúdo classificado. A regra está no roteiro interno.';
alter table privado.guarda_do_classificado enable row level security;
revoke all on privado.guarda_do_classificado from public, anon, authenticated, service_role;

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
$$;

-- Algum registro do mesmo lugar.
create function privado.classificado_no_lugar(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = p_conteudo and e.referencia = p_referencia
                    and privado.classificado_como_crianca(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia)))
$$;

create function privado.casos_do_classificado(p_conteudo text, p_alvo uuid)
returns table (ocorrencia_id uuid, criada_em timestamptz, marca text, validado boolean)
language sql stable security definer set search_path to '' as $$
  with retirada (id) as (
    select e.id from privado.conteudo_escondido e
     where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
    union
    select f.retirada_id from privado.decisao_da_foto f where p_conteudo = 'foto_perfil' and f.midia_id = p_alvo
  )
  select o.id, o.criada_em, g.marca, g.validado_em is not null
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.guarda_menor g on g.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and (d.separada_em is not null or g.ocorrencia_id is not null)
     and (d.escondido_id in (select r.id from retirada r)
          or exists (select 1 from privado.retirada_ligada_a_denuncia l
                      where l.ocorrencia_id = o.id and l.retirada in (select r.id from retirada r))
          or p_conteudo = 'foto_perfil' and o.midia_id = p_alvo)
$$;

create function privado.analise_registrada(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not coalesce(bool_or(coalesce(c.marca, '') not in ('indicio', 'sem_indicio', 'repetido')), false)
         and (coalesce(bool_or(c.marca in ('indicio', 'sem_indicio')), false)
              or exists (select 1 from privado.guarda_do_classificado g
                          where g.conteudo = p_conteudo and g.alvo = p_alvo and g.analisada_em is not null))
    from privado.casos_do_classificado(p_conteudo, p_alvo) c
$$;

create function privado.guarda_propria_do_classificado(p_conteudo text, p_alvo uuid)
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
         and not (p_conteudo = 'foto_perfil'
                  and exists (select 1 from privado.casos_do_classificado(p_conteudo, p_alvo) c
                               where c.marca = 'indicio' and c.validado))
$$;

create function privado.guarda_do_classificado_vale(p_conteudo text, p_alvo uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.guarda_propria_do_classificado(p_conteudo, p_alvo)
      or p_conteudo = 'foto_perfil' and exists (
           select 1 from privado.foto_barrada b
             join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
             join privado.conteudo_escondido e on e.id = k.escondido_id
            where b.midia_id = p_alvo and (b.identica or b.comparada = 'do_caso') and b.comparada is distinct from 'fora'
              and e.referencia <> p_alvo and privado.guarda_propria_do_classificado('foto_perfil', e.referencia))
$$;

create function privado.protocolo_do_classificado(p_conteudo text, p_alvo uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(
    (select c.ocorrencia_id from privado.casos_do_classificado(p_conteudo, p_alvo) c order by c.criada_em, c.ocorrencia_id limit 1),
    (select e.id from privado.conteudo_escondido e
      where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
      order by e.escondido_em, e.id limit 1),
    (select f.retirada_id from privado.decisao_da_foto f
      where p_conteudo = 'foto_perfil' and f.midia_id = p_alvo and f.retirada_id is not null order by f.id limit 1),
    p_alvo)
$$;

-- ── 2. O registro acompanha o que muda ───────────────────────────────────────
create function privado.acompanhar_guarda_do_classificado(p_conteudo text, p_alvo uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_analisada boolean;
begin
  if p_alvo is null then
    return;
  end if;
  v_analisada := privado.analise_registrada(p_conteudo, p_alvo);
  if v_analisada then
    insert into privado.guarda_do_classificado as g (conteudo, alvo, analisada_em)
    values (p_conteudo, p_alvo, privado.agora())
    on conflict (conteudo, alvo) do update set analisada_em = excluded.analisada_em where g.analisada_em is null;
  elsif exists (select 1 from privado.casos_do_classificado(p_conteudo, p_alvo) c
                 where coalesce(c.marca, '') not in ('indicio', 'sem_indicio', 'repetido')) then
    update privado.guarda_do_classificado g set analisada_em = null
     where g.conteudo = p_conteudo and g.alvo = p_alvo and g.analisada_em is not null;
  end if;
  if not v_analisada and privado.classificado_como_crianca(p_conteudo, p_alvo) then
    insert into privado.guarda_do_classificado as g (conteudo, alvo, desde)
    values (p_conteudo, p_alvo, privado.agora())
    on conflict (conteudo, alvo) do update
      set desde = excluded.desde, solta_em = null, avisado_em = null, aviso_emitido_em = null, aviso_confirmado_em = null
      where g.desde is null or g.solta_em is not null;
  else
    update privado.guarda_do_classificado g set solta_em = privado.agora()
     where g.conteudo = p_conteudo and g.alvo = p_alvo and g.desde is not null and g.solta_em is null;
    if found then
      -- Reinicia o aviso de apagamento.
      update privado.conteudo_escondido e set aviso_de_apagamento_em = null
       where e.conteudo = p_conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = p_alvo
         and e.aviso_de_apagamento_em is not null;
    end if;
  end if;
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

create function privado.acompanhar_guarda_pelo_caso()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_oc uuid := case when tg_op = 'DELETE' then old.ocorrencia_id else new.ocorrencia_id end;
  r    record;
begin
  for r in
    with retirada (id) as (
      select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_oc
      union
      select l.retirada from privado.retirada_ligada_a_denuncia l where l.ocorrencia_id = v_oc
    )
    select e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) as alvo
      from retirada x join privado.conteudo_escondido e on e.id = x.id
    union
    select 'foto_perfil', f.midia_id from retirada x join privado.decisao_da_foto f on f.retirada_id = x.id
    union
    select 'foto_perfil', o.midia_id from public.ocorrencia o where o.id = v_oc and o.midia_id is not null
  loop
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.alvo);
  end loop;
  return null;
end $$;

create trigger guarda_do_classificado_no_registro
  after insert or update of classificacao, regra_aplicada, decisao, devolvido_em on privado.conteudo_escondido
  for each row execute function privado.acompanhar_guarda_pelo_registro();
create trigger guarda_do_classificado_na_foto
  after insert or update of classificacao, situacao on privado.decisao_da_foto
  for each row execute function privado.acompanhar_guarda_pela_foto();
create trigger guarda_do_classificado_na_marca
  after insert or update or delete on privado.guarda_menor
  for each row execute function privado.acompanhar_guarda_pelo_caso();
create trigger guarda_do_classificado_no_caso
  after insert or update of separada_em, escondido_id on privado.denuncia_detalhe
  for each row execute function privado.acompanhar_guarda_pelo_caso();
create trigger guarda_do_classificado_na_ligacao
  after insert on privado.retirada_ligada_a_denuncia
  for each row execute function privado.acompanhar_guarda_pelo_caso();

-- Registra o que já existe.
create function privado.semear_guarda_do_classificado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  r   record;
  v_n integer := 0;
begin
  for r in
    select e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) as alvo from privado.conteudo_escondido e
    union
    select 'foto_perfil', f.midia_id from privado.decisao_da_foto f
  loop
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.alvo);
    v_n := v_n + 1;
  end loop;
  return v_n;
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
  for r in select g.conteudo, g.alvo from privado.guarda_do_classificado g
            where g.solta_em is not null and g.aviso_confirmado_em is null
              and (g.aviso_emitido_em is null or g.aviso_emitido_em < g.solta_em or g.aviso_emitido_em <= v_agora - interval '24 hours')
              and privado.guarda_do_classificado_vale(g.conteudo, g.alvo)
              and (exists (select 1 from privado.conteudo_escondido e
                            where e.conteudo = g.conteudo and privado.alvo_da_guarda(e.conteudo, e.id, e.referencia) = g.alvo)
                   or g.conteudo = 'foto_perfil' and exists (select 1 from privado.decisao_da_foto f where f.midia_id = g.alvo))
              for update of g skip locked loop
    if privado.emitir_alerta('apagamento_em_7_dias_guarda_' || replace(privado.protocolo_do_classificado(r.conteudo, r.alvo)::text, '-', ''), '{}'::jsonb) then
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
    ('privado.o_que_segura_a_decisao(uuid)',
     'when exists (select 1 from e where e.nao_voltou is not null',
     E'when exists (select 1 from e where privado.guarda_do_classificado_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))) then ''guarda_do_classificado''\n    when exists (select 1 from e where e.nao_voltou is not null', 1),
    ('privado.apagar_decisoes_da_foto_vencidas(integer)',
     'where f.em <= privado.agora() - interval ''5 years''',
     E'where f.em <= privado.agora() - interval ''5 years''\n       and not privado.guarda_do_classificado_vale(''foto_perfil'', f.midia_id)', 1),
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
     where g.solta_em is not null and g.aviso_confirmado_em is null and g.aviso_emitido_em >= g.solta_em
       and replace(privado.protocolo_do_classificado(g.conteudo, g.alvo)::text, '-', '') = right(p_codigo, 32);
    return;
  end if;
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$b$, 1),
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
  privado.classificado_no_lugar(text, uuid), privado.casos_do_classificado(text, uuid), privado.analise_registrada(text, uuid),
  privado.guarda_propria_do_classificado(text, uuid), privado.guarda_do_classificado_vale(text, uuid),
  privado.protocolo_do_classificado(text, uuid), privado.acompanhar_guarda_do_classificado(text, uuid),
  privado.acompanhar_guarda_pelo_registro(), privado.acompanhar_guarda_pela_foto(), privado.acompanhar_guarda_pelo_caso(),
  privado.semear_guarda_do_classificado(), privado.vigiar_guarda_do_classificado()
  from public, anon, authenticated;

select privado.semear_guarda_do_classificado();
