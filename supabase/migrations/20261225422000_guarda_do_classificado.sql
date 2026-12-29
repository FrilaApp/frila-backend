-- Guarda do conteúdo classificado (20261225422000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225414000.

-- ── 1. O que se registra ─────────────────────────────────────────────────────
create table privado.guarda_do_classificado (
  conteudo   text        not null,
  referencia uuid        not null,
  desde      timestamptz not null,
  solta_em   timestamptz,
  primary key (conteudo, referencia)
);
comment on table privado.guarda_do_classificado is 'Guarda do conteúdo classificado. A regra está no roteiro interno.';
alter table privado.guarda_do_classificado enable row level security;
revoke all on privado.guarda_do_classificado from public, anon, authenticated, service_role;

-- O teto muda só aqui. Nulo: sem teto.
create function privado.teto_da_guarda_do_classificado()
returns interval language sql immutable set search_path to '' as $$ select null::interval $$;

create function privado.classificado_como_crianca(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
           select 1 from privado.conteudo_escondido e
            where e.conteudo = p_conteudo and e.referencia = p_referencia and e.devolvido_em is null
              and (e.classificacao = 'crianca' or e.classificacao is null and e.decisao = 'retirar' and e.regra_aplicada = 'crianca'))
      or p_conteudo = 'foto_perfil' and exists (
           select 1 from privado.decisao_da_foto f
            where f.midia_id = p_referencia and f.classificacao = 'crianca' and f.situacao = 'retirado')
$$;

create function privado.casos_do_classificado(p_conteudo text, p_referencia uuid)
returns table (ocorrencia_id uuid, criada_em timestamptz, marca text, validado boolean)
language sql stable security definer set search_path to '' as $$
  select o.id, o.criada_em, g.marca, g.validado_em is not null
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.guarda_menor g on g.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and (d.separada_em is not null or g.ocorrencia_id is not null)
     and (d.escondido_id in (select e.id from privado.conteudo_escondido e
                              where e.conteudo = p_conteudo and e.referencia = p_referencia)
          or p_conteudo = 'foto_perfil' and o.midia_id = p_referencia)
$$;

create function privado.analise_registrada(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(bool_or(c.marca in ('indicio', 'sem_indicio')), false)
         and bool_and(coalesce(c.marca, '') in ('indicio', 'sem_indicio', 'repetido'))
    from privado.casos_do_classificado(p_conteudo, p_referencia) c
$$;

create function privado.guarda_do_classificado_vale(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.classificado_como_crianca(p_conteudo, p_referencia)
         and not coalesce(privado.analise_registrada(p_conteudo, p_referencia), false)
         and coalesce(privado.agora() < (select g.desde from privado.guarda_do_classificado g
                                          where g.conteudo = p_conteudo and g.referencia = p_referencia)
                                        + privado.teto_da_guarda_do_classificado(), true)
      or exists (select 1 from privado.guarda_do_classificado g
                  where g.conteudo = p_conteudo and g.referencia = p_referencia
                    and g.solta_em > privado.agora() - interval '8 days')
         and not exists (select 1 from privado.casos_do_classificado(p_conteudo, p_referencia) c
                          where c.marca = 'indicio' and c.validado)
$$;

-- ── 2. O registro acompanha o que muda ───────────────────────────────────────
create function privado.acompanhar_guarda_do_classificado(p_conteudo text, p_referencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_referencia is null then
    return;
  end if;
  if privado.classificado_como_crianca(p_conteudo, p_referencia)
     and not coalesce(privado.analise_registrada(p_conteudo, p_referencia), false) then
    insert into privado.guarda_do_classificado as g (conteudo, referencia, desde)
    values (p_conteudo, p_referencia, privado.agora())
    on conflict (conteudo, referencia) do update
      set desde = case when g.solta_em is null then g.desde else excluded.desde end, solta_em = null;
  else
    update privado.guarda_do_classificado g set solta_em = privado.agora()
     where g.conteudo = p_conteudo and g.referencia = p_referencia and g.solta_em is null;
    if found then
      -- O aviso de apagamento já enviado não conta.
      update privado.conteudo_escondido e set aviso_de_apagamento_em = null
       where e.conteudo = p_conteudo and e.referencia = p_referencia and e.aviso_de_apagamento_em is not null;
    end if;
  end if;
end $$;

create function privado.acompanhar_guarda_pelo_registro()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.acompanhar_guarda_do_classificado(new.conteudo, new.referencia);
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
    select e.conteudo, e.referencia from privado.denuncia_detalhe d
      join privado.conteudo_escondido e on e.id = d.escondido_id
     where d.ocorrencia_id = v_oc
    union
    select 'foto_perfil', o.midia_id from public.ocorrencia o where o.id = v_oc and o.midia_id is not null
  loop
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.referencia);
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

-- O que já existe começa a contar na aplicação.
create function privado.semear_guarda_do_classificado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  r   record;
  v_n integer := 0;
begin
  for r in
    select e.conteudo, e.referencia from privado.conteudo_escondido e
    union
    select 'foto_perfil', f.midia_id from privado.decisao_da_foto f
  loop
    perform privado.acompanhar_guarda_do_classificado(r.conteudo, r.referencia);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ── 3. O aviso à equipe ──────────────────────────────────────────────────────
-- Só o tipo, o prazo e o protocolo curto. A guarda não depende do envio.
create function privado.vigiar_guarda_do_classificado()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora     timestamptz := privado.agora();
  v_total     integer := 0;
  v_ultimo    timestamptz;
  v_protocolo text;
  v_codigo    text;
  r           record;
begin
  for r in select g.conteudo, g.referencia, g.desde from privado.guarda_do_classificado g
            where g.solta_em is null and g.desde <= v_agora - interval '12 hours' loop
    continue when not privado.guarda_do_classificado_vale(r.conteudo, r.referencia);
    v_protocolo := left(replace(coalesce(
        (select c.ocorrencia_id from privado.casos_do_classificado(r.conteudo, r.referencia) c order by c.criada_em, c.ocorrencia_id limit 1),
        (select e.id from privado.conteudo_escondido e where e.conteudo = r.conteudo and e.referencia = r.referencia
          order by e.escondido_em, e.id limit 1),
        (select f.retirada_id from privado.decisao_da_foto f where f.midia_id = r.referencia order by f.id limit 1))::text, '-', ''), 8);
    v_codigo := 'classificado_sem_analise_' || v_protocolo;
    select a.ultimo_em into v_ultimo from privado.alerta_emitido a where a.codigo = v_codigo and a.ultimo_em >= r.desde;
    if v_ultimo is null
       or v_agora >= r.desde + interval '24 hours' and v_ultimo < r.desde + interval '24 hours'
       or v_ultimo <= v_agora - interval '24 hours' then
      v_total := v_total + privado.emitir_alerta(v_codigo, jsonb_build_object(
        'prazo', to_char((r.desde + interval '24 hours') at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
        'revisar', exists (select 1 from privado.casos_do_classificado(r.conteudo, r.referencia) c where c.marca = 'nao_menor'),
        'chamar', v_agora >= r.desde + interval '7 days'))::int;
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
     E'select privado.guarda_do_classificado_vale(e.conteudo, e.referencia)\n      or privado.contestacao_pendente(e.id)', 1),
    ('privado.foto_presa_a_caso(uuid)',
     'or privado.foto_guardada_por_decisao(p_midia)',
     E'or privado.foto_guardada_por_decisao(p_midia)\n      or privado.guarda_do_classificado_vale(''foto_perfil'', p_midia)', 1),
    ('privado.o_que_segura_a_decisao(uuid)',
     'when exists (select 1 from e where e.nao_voltou is not null',
     E'when exists (select 1 from e where privado.guarda_do_classificado_vale(e.conteudo, e.referencia)) then ''guarda_do_classificado''\n    when exists (select 1 from e where e.nao_voltou is not null', 1),
    ('privado.apagar_decisoes_da_foto_vencidas(integer)',
     'where f.em <= privado.agora() - interval ''5 years''',
     E'where f.em <= privado.agora() - interval ''5 years''\n       and not privado.guarda_do_classificado_vale(''foto_perfil'', f.midia_id)', 1),
    ('privado.vigiar_guarda_menor()',
     'return v_total;',
     E'v_total := v_total + privado.vigiar_guarda_do_classificado();\n  return v_total;', 1),
    -- A recusa é a mesma do comando que devolve.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$if not v_e.original ? 'nome' then$a$,
     $b$if privado.conteudo_separado(v_e.id) or privado.classificado_como_crianca(v_e.conteudo, v_e.referencia)
         or exists (select 1 from privado.casos_do_classificado(v_e.conteudo, v_e.referencia) c where c.marca in ('indicio', 'sem_indicio')) then
        perform public.erro(409, 'caso_separado');
      end if;
      if not v_e.original ? 'nome' then$b$, 1),
    ('privado.desfazer_reanalise(uuid,text,uuid,text)',
     $a$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'$a$,
     $b$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or privado.classificado_como_crianca(v_e.conteudo, v_e.referencia)$b$, 1),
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
  privado.teto_da_guarda_do_classificado(), privado.classificado_como_crianca(text, uuid), privado.casos_do_classificado(text, uuid),
  privado.analise_registrada(text, uuid), privado.guarda_do_classificado_vale(text, uuid),
  privado.acompanhar_guarda_do_classificado(text, uuid), privado.acompanhar_guarda_pelo_registro(), privado.acompanhar_guarda_pela_foto(),
  privado.acompanhar_guarda_pelo_caso(), privado.semear_guarda_do_classificado(), privado.vigiar_guarda_do_classificado()
  from public, anon, authenticated;

select privado.semear_guarda_do_classificado();
