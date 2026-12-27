-- O que sai junto do endereço denunciado, o que segura o apagamento e o que a equipe fica sabendo ao retirar.
--   * Em outra vaga do mesmo evento ou origem com o mesmo endereço, o endereço e o ponto saem também, mesmo com o resto do texto
--     diferente. O aviso do que sobrou na casa lista também as que têm só o endereço igual.
--   * O arquivo de "Exportar meus dados" traz o endereço como era à casa e a quem se candidatou ou teve turno antes de ele sair.
--   * Vaga criada depois, a partir da chamada ou republicada, segue o ponto da origem.
--   * Denúncia aberta sobre o turno, a chamada ou a vaga segura o texto retirado, e o caso separado segura até ter fim. O
--     conteúdo validado só sai quando nenhum dos dois o alcança, nas cópias também.
--   * "reexibir-texto" recusa enquanto o registro segura o endereço. Devolver o que já foi apagado responde 409 conteudo_apagado.
--
-- Volta: supabase/operacao/voltar-endereco-igual-e-reservas.sql.

select set_config('lock_timeout', '2s', true);

create table privado.endereco_da_vaga_ocultado (
  vaga_id   uuid primary key references public.vaga(id) on delete cascade,
  oculto_em timestamptz not null,
  local     text,
  ponto     extensions.geography(point, 4326)
);
alter table privado.endereco_da_vaga_ocultado enable row level security;
revoke all on privado.endereco_da_vaga_ocultado from public, anon, authenticated;
comment on table privado.endereco_da_vaga_ocultado is
  'O endereço e o ponto de vaga que saíram sem o resto do texto: mesmo endereço de uma denunciada, ou vaga derivada dela.';

-- ── 1. Quais vagas ────────────────────────────────────────────────────────────

-- As vagas que o registro lista, além da própria.
create function privado.vagas_listadas(p_original jsonb)
returns uuid[] language sql immutable set search_path to '' as $$
  select coalesce(array_agg(x::uuid), '{}')
    from jsonb_array_elements_text(coalesce(p_original -> 'copias', '[]') || coalesce(p_original -> 'locais', '[]')
                                   || coalesce(p_original -> 'enderecos', '[]')) x
$$;

-- A vaga e as de que ela veio (chamada convertida e republicação).
create function privado.vagas_de_origem(p_vaga uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with recursive de (id) as (
    select p_vaga
    union
    select x.id from de join public.vaga v on v.id = de.id
     cross join lateral (values (v.vaga_origem_id), (v.republicada_de)) x (id)
     where x.id is not null
  )
  select id from de
$$;

-- As vagas e as que vieram delas.
create function privado.vagas_derivadas(p_vagas uuid[])
returns uuid[] language sql stable security definer set search_path to '' as $$
  with recursive vinda (id) as (
    select unnest(p_vagas)
    union
    select v.id from vinda join public.vaga v on v.vaga_origem_id = vinda.id or v.republicada_de = vinda.id
  )
  select coalesce(array_agg(id), '{}') from vinda
$$;

create function privado.endereco_comparavel(p_local text)
returns text language sql immutable set search_path to '' as $$
  select case when p_local in ('Texto não disponível', 'Expurgado (LGPD)', '[removido por exclusão de conta]') then null
         else lower(regexp_replace(btrim(p_local), '\s+', ' ', 'g')) end
$$;

-- O texto como foi escrito: o endereço pode estar guardado sozinho.
create or replace function privado.texto_escrito_na_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_array(
           case when g.vaga_id is null then v.responsavel_local else g.responsavel_local end,
           case when g.vaga_id is null then v.traje else g.traje end,
           case when g.vaga_id is null then v.observacoes else g.observacoes end,
           coalesce(g.local, a.local, v.local))
    from public.vaga v
    left join privado.texto_da_vaga_ocultado g on g.vaga_id = v.id
    left join privado.endereco_da_vaga_ocultado a on a.vaga_id = v.id
   where v.id = p_vaga
$$;

-- Mesmo evento ou origem, mesmo endereço e outro texto.
create function privado.vagas_so_do_mesmo_endereco(p_vaga uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select x.id from privado.vagas_da_mesma_origem(p_vaga) x (id)
   where privado.endereco_comparavel(privado.texto_escrito_na_vaga(x.id) ->> 3)
           = privado.endereco_comparavel(privado.texto_escrito_na_vaga(p_vaga) ->> 3)
     and x.id not in (select privado.vagas_do_mesmo_texto(p_vaga))
$$;

-- ── 2. Esconder e devolver o endereço sozinho ─────────────────────────────────

-- Devolve as vagas que o registro passa a listar, inclusive as que outro registro já tinha tirado.
create function privado.esconder_enderecos(p_vaga uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  c_texto constant text := 'Texto não disponível';
  v_vagas uuid[];
begin
  v_vagas := array(select privado.vagas_so_do_mesmo_endereco(p_vaga));
  insert into privado.endereco_da_vaga_ocultado (vaga_id, oculto_em, local)
  select v.id, privado.agora(), v.local from public.vaga v where v.id = any (v_vagas) and v.local <> c_texto
  on conflict (vaga_id) do update set local = coalesce(excluded.local, privado.endereco_da_vaga_ocultado.local);
  update public.vaga v set local = c_texto
   where v.id = any (v_vagas) and exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id = v.id and a.local = v.local);
  return to_jsonb(v_vagas);
end $$;

-- O texto da vaga saiu também: o endereço guardado sozinho passa para a linha do texto.
create function privado.juntar_endereco_ao_texto(p_vagas uuid[])
returns void language sql security definer set search_path to '' as $$
  with junto as (
    delete from privado.endereco_da_vaga_ocultado a
     where a.vaga_id = any (p_vagas) and exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = a.vaga_id)
    returning a.*
  )
  update privado.texto_da_vaga_ocultado t
     set local = coalesce(j.local, t.local), ponto = coalesce(j.ponto, t.ponto), oculto_em = least(t.oculto_em, j.oculto_em)
    from junto j where j.vaga_id = t.vaga_id
$$;

create function privado.devolver_enderecos(p_id uuid, p_original jsonb, p_vagas uuid[])
returns void language plpgsql security definer set search_path to '' as $$
declare
  c_texto constant text := 'Texto não disponível';
  v_repostas uuid[] := p_vagas || array(select x::uuid from jsonb_array_elements_text(coalesce(p_original -> 'locais', '[]')) x);
begin
  -- Só o que nenhum outro registro segura.
  with solto as (
    delete from privado.endereco_da_vaga_ocultado a
     where coalesce(p_original -> 'enderecos', '[]') ? a.vaga_id::text
       and not exists (select 1 from privado.conteudo_escondido r
                        where r.id <> p_id and r.conteudo = 'texto_vaga' and r.devolvido_em is null
                          and coalesce(r.original -> 'enderecos', '[]') ? a.vaga_id::text)
    returning a.*
  )
  update public.vaga v
     set local = case when v.local = c_texto then coalesce(s.local, v.local) else v.local end,
         ponto = coalesce(s.ponto, v.ponto)
    from solto s where v.id = s.vaga_id;

  -- O endereço que acabou de voltar e outro registro lista como igual ao denunciado sai de novo.
  insert into privado.endereco_da_vaga_ocultado (vaga_id, oculto_em, local)
  select v.id, privado.agora(), v.local from public.vaga v
   where v.id = any (v_repostas) and v.local <> c_texto
     and exists (select 1 from privado.conteudo_escondido r
                  where r.id <> p_id and r.conteudo = 'texto_vaga' and r.devolvido_em is null
                    and coalesce(r.original -> 'enderecos', '[]') ? v.id::text)
  on conflict (vaga_id) do nothing;
  update public.vaga v set local = c_texto
   where v.id = any (v_repostas) and exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id = v.id and a.local = v.local);
end $$;

-- As vagas cujo texto o registro guarda. As que ele só tem pelo endereço guardam o texto de outro, ou de ninguém.
create function privado.vagas_do_texto(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select e.referencia from privado.conteudo_escondido e where e.id = p_escondido and e.conteudo = 'texto_vaga'
  union
  select x::uuid from privado.conteudo_escondido e
   cross join lateral jsonb_array_elements_text(coalesce(e.original -> 'copias', '[]') || coalesce(e.original -> 'locais', '[]')) x
   where e.id = p_escondido and e.conteudo = 'texto_vaga'
$$;

-- O registro cujo prazo de apagar já chegou: retirada urgente com 6 meses, ou o conteúdo já validado, e nada a segurando.
create function privado.retirada_vencida(p_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.id = p_id and e.decisao = 'retirar' and e.devolvido_em is null
       and (privado.retirada_urgente(e.id) and e.decidido_em <= privado.agora() - interval '6 months' or privado.conteudo_validado(e.id))
       and not privado.retirada_ainda_presa(e.id))
$$;

-- Um dado de uma vaga só se apaga quando nenhum outro registro o segura. Segura todo registro que ainda o guarda e não venceu;
-- o endereço sem problema nele, além disso, fica enquanto durar o prazo do turno. Na dúvida, segura.
create function privado.dado_segurado_por_outro(p_vaga uuid, p_id uuid, p_texto boolean)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido r
     where r.id <> p_id and r.conteudo = 'texto_vaga' and r.devolvido_em is null and r.decisao is distinct from 'manter'
       and case when p_texto then p_vaga in (select privado.vagas_do_texto(r.id))
                else exists (select 1 from privado.vagas_de_origem(p_vaga) o (id)
                              where o.id = r.referencia or o.id = any (privado.vagas_listadas(r.original))) end
       and (not privado.retirada_vencida(r.id)
            or not p_texto and r.endereco_no_problema is false and privado.turno_no_prazo(p_vaga)))
$$;

-- O nome e o local do evento são uma cópia só, no registro que os tirou primeiro: ficam nele enquanto outro registro guarda
-- alguma vaga do evento.
create function privado.evento_segurado_por_outro(p_evento uuid, p_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.vaga v where v.evento_id = p_evento
                  and (privado.dado_segurado_por_outro(v.id, p_id, true) or privado.dado_segurado_por_outro(v.id, p_id, false)))
$$;

create function privado.apagar_enderecos(p_id uuid, p_fica boolean)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_vagas uuid[] := privado.vagas_derivadas(array(select privado.vagas_do_registro(p_id)));
  v_n     integer;
  v_mais  integer;
begin
  v_vagas := array(select v from unnest(v_vagas) v where not privado.dado_segurado_por_outro(v, p_id, false));
  select count(*) into v_n from privado.endereco_da_vaga_ocultado a
   where a.vaga_id = any (v_vagas) and a.local is not null and not (p_fica and privado.turno_no_prazo(a.vaga_id));
  update privado.endereco_da_vaga_ocultado a
     set local = case when p_fica and privado.turno_no_prazo(a.vaga_id) then a.local end,
         ponto = case when p_fica then a.ponto end
   where a.vaga_id = any (v_vagas);
  delete from privado.endereco_da_vaga_ocultado a where a.vaga_id = any (v_vagas) and a.local is null and a.ponto is null;
  -- A vaga que o registro só tem pelo endereço pode tê-lo junto do texto que outro guardou: sai só o endereço.
  update privado.texto_da_vaga_ocultado t set local = null, ponto = case when p_fica then t.ponto end
   where t.vaga_id = any (v_vagas) and t.vaga_id not in (select privado.vagas_do_texto(p_id))
     and t.local is not null and not (p_fica and privado.turno_no_prazo(t.vaga_id));
  get diagnostics v_mais = row_count;
  return v_n + v_mais;
end $$;

create or replace function privado.vagas_do_registro(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select e.referencia from privado.conteudo_escondido e where e.id = p_escondido and e.conteudo = 'texto_vaga'
  union
  select unnest(privado.vagas_listadas(e.original)) from privado.conteudo_escondido e
   where e.id = p_escondido and e.conteudo = 'texto_vaga'
$$;

create or replace function privado.outras_vagas_com_o_texto(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with sobrou as (
    select v.id
      from public.vaga alvo
      join public.vaga v on v.estabelecimento_id = alvo.estabelecimento_id and v.id <> alvo.id
     where alvo.id = p_vaga
       and not exists (select 1 from privado.texto_da_vaga_ocultado g where g.vaga_id = v.id)
       and not exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id = v.id)
       and (privado.texto_escrito_na_vaga(v.id) = privado.texto_escrito_na_vaga(alvo.id)
            or privado.endereco_comparavel(v.local) = privado.endereco_comparavel(privado.texto_escrito_na_vaga(alvo.id) ->> 3))
  )
  select case when count(*) = 0 then '{}'::jsonb else jsonb_build_object('outras_vagas_com_o_mesmo_texto', jsonb_build_object(
           'quantas', count(*), 'vagas', (select jsonb_agg(left(s.id::text, 8)) from (select id from sobrou order by id limit 20) s),
           'o_que_fazer', 'Estas não foram escondidas: confira. O texto sai com ocultar-texto; o endereço, com a vaga (ocultar).')) end
    from sobrou
$$;

-- ── 3. O arquivo de "Exportar meus dados" ─────────────────────────────────────

-- Até haver decisão, o endereço sai como era para a casa, que o escreveu, e para quem se candidatou ou teve turno antes de ele sair.
create function privado.enderecos_do_arquivo(p_usuario uuid, p_arquivo jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  with guardado as (
    select g.vaga_id, g.local, least(g.oculto_em, r.em) as saiu
      from (select vaga_id, local, oculto_em from privado.texto_da_vaga_ocultado
             union all select vaga_id, local, oculto_em from privado.endereco_da_vaga_ocultado) g
     cross join lateral (
        select min(e.escondido_em) as em, bool_or(e.decisao is null) as sem_decisao,
               -- Já decidido que o problema é o endereço: outra denúncia pendente não o faz voltar ao arquivo.
               coalesce(bool_or(e.decisao = 'retirar' and e.endereco_no_problema is not false), false) as no_problema
          from privado.conteudo_escondido e
         where e.conteudo = 'texto_vaga' and e.devolvido_em is null
           and (e.referencia = g.vaga_id or g.vaga_id = any (privado.vagas_listadas(e.original)))) r
     where g.local is not null and r.sem_decisao and not r.no_problema
  ), pode as (
    select g.vaga_id, g.local from guardado g
     where exists (select 1 from public.vaga v join public.membro_estabelecimento m on m.estabelecimento_id = v.estabelecimento_id
                    where v.id = g.vaga_id and m.usuario_id = p_usuario)
        or exists (select 1 from public.profissional pr where pr.usuario_id = p_usuario and (
                     exists (select 1 from public.posicao p join public.candidatura c on c.posicao_id = p.id
                              where p.vaga_id = g.vaga_id and c.profissional_id = pr.id and c.criada_em < g.saiu)
                     or exists (select 1 from public.posicao p
                                 where p.vaga_id = g.vaga_id and p.profissional_id = pr.id and p.confirmado_em < g.saiu)))
  )
  select p_arquivo || jsonb_object_agg(k.chave, (
           select coalesce(jsonb_agg(case when (x.o #>> '{vaga,local}' = 'Texto não disponível'
                                                or x.o #>> '{vaga,local}' = 'Endereço após a confirmação' and exists (select 1 from public.vaga w
                                                     where w.id = g.vaga_id and privado.casa_mostra_endereco(w.estabelecimento_id)))
                                               and g.local is not null
                                          then jsonb_set(x.o, '{vaga,local}', to_jsonb(g.local)) else x.o end order by x.n), '[]')
             from jsonb_array_elements(p_arquivo -> k.chave) with ordinality x (o, n)
             left join pode g on g.vaga_id = (x.o #>> '{vaga,id}')::uuid))
    from (values ('turnos'), ('candidaturas')) k (chave)
$$;

-- ── 4. O ponto segue a origem ─────────────────────────────────────────────────

-- Os registros em vigor que alcançam estas vagas, direto ou pela origem delas.
create function privado.registros_que_alcancam(p_vagas uuid[])
returns setof uuid language sql stable security definer set search_path to '' as $$
  select e.id from privado.conteudo_escondido e
   where e.conteudo = 'texto_vaga' and e.devolvido_em is null
     and exists (select 1 from unnest(p_vagas) x (vaga) cross join lateral privado.vagas_de_origem(x.vaga) o (id)
                  where o.id = e.referencia or o.id = any (privado.vagas_listadas(e.original)))
$$;

create or replace function privado.ponto_reservado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.conteudo = 'texto_vaga' and e.devolvido_em is null and e.decisao is null
       and e.regra::text in ('conteudo_intimo', 'violencia_mulher')
       and exists (select 1 from privado.vagas_de_origem(p_vaga) o (id)
                    where o.id = e.referencia or o.id = any (privado.vagas_listadas(e.original))))
$$;

create or replace function privado.acompanhar_ponto_da_vaga()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_vagas uuid[];
begin
  if new.conteudo <> 'texto_vaga' then
    return null;
  end if;
  v_vagas := privado.vagas_derivadas(array[new.referencia] || privado.vagas_listadas(new.original)
    || case when tg_op = 'UPDATE' then privado.vagas_listadas(old.original) else '{}'::uuid[] end);
  if new.decisao = 'retirar' and new.endereco_no_problema is not false and new.devolvido_em is null then
    -- Só guarda o que ainda não é o centro: o gatilho roda de novo quando o prazo apaga o registro.
    update privado.texto_da_vaga_ocultado t set ponto = v.ponto
      from public.vaga v
     where v.id = t.vaga_id and v.id = any (v_vagas) and t.ponto is null
       and not extensions.st_equals(v.ponto::extensions.geometry, privado.centro_para_a_vaga(v.regiao_administrativa)::extensions.geometry);
    insert into privado.endereco_da_vaga_ocultado as a (vaga_id, oculto_em, ponto)
    select v.id, privado.agora(), v.ponto from public.vaga v
     where v.id = any (v_vagas) and not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = v.id)
       and not extensions.st_equals(v.ponto::extensions.geometry, privado.centro_para_a_vaga(v.regiao_administrativa)::extensions.geometry)
    on conflict (vaga_id) do update set ponto = coalesce(a.ponto, excluded.ponto);
    update public.vaga v set ponto = privado.centro_para_a_vaga(v.regiao_administrativa) where v.id = any (v_vagas);
  else
    -- Deixou de ser "sim": o exato volta. O gatilho vaga_ponto_publico recalcula o que quem não confirmou vê.
    update public.vaga v set ponto = t.ponto from privado.texto_da_vaga_ocultado t
     where t.vaga_id = v.id and v.id = any (v_vagas) and t.ponto is not null;
    update privado.texto_da_vaga_ocultado t set ponto = null where t.vaga_id = any (v_vagas) and t.ponto is not null;
    update public.vaga v set ponto = a.ponto from privado.endereco_da_vaga_ocultado a
     where a.vaga_id = v.id and v.id = any (v_vagas) and a.ponto is not null;
    delete from privado.endereco_da_vaga_ocultado a where a.vaga_id = any (v_vagas) and a.local is null;
    update privado.endereco_da_vaga_ocultado a set ponto = null where a.vaga_id = any (v_vagas) and a.ponto is not null;
    update public.vaga v set mostra_endereco = v.mostra_endereco where v.id = any (v_vagas);
    -- Outro registro com o problema no endereço que alcance estas vagas volta a valer.
    update privado.conteudo_escondido e set original = e.original
     where e.id <> new.id and e.decisao = 'retirar' and e.endereco_no_problema is not false
       and e.id in (select privado.registros_que_alcancam(v_vagas));
  end if;
  return null;
end $$;

-- A vaga que nasce de outra (chamada convertida, republicação) entra na reserva do ponto da origem.
create function privado.ponto_segue_a_origem()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update privado.conteudo_escondido e set original = e.original
   where e.id in (select privado.registros_que_alcancam(array[new.id]));
  return null;
end $$;
create trigger vaga_ponto_segue_a_origem
  after insert or update of vaga_origem_id, republicada_de on public.vaga
  for each row when (new.vaga_origem_id is not null or new.republicada_de is not null)
  execute function privado.ponto_segue_a_origem();

-- ── 5. O que segura o apagamento, e o que a equipe fica sabendo ───────────────

-- Denúncia aberta, ou caso separado sem fim, que alcança o que o registro tirou: no próprio registro, nas cópias, no turno, na
-- chamada, no motivo ou no texto do perfil, mesmo sem dizer o conteúdo. O fim do caso separado é o da marca dele (validado, ou
-- aviso decidido); sem marca ninguém olhou ainda, e ele segura. A denúncia aberta segura sempre.
create function privado.pendencia_no_registro(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  -- Ordem de autoridade sobre qualquer vaga que o expurgo alcança, também as derivadas.
  select exists (select 1 from unnest(privado.vagas_derivadas(array(select privado.vagas_do_registro(p_escondido)))) v (id)
                  where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
    or exists (
    select 1
      from privado.conteudo_escondido e
      join public.ocorrencia o on o.tipo = 'denuncia'
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.guarda_menor g on g.ocorrencia_id = o.id
     where e.id = p_escondido
       and (o.resolvido_em is null
            or d.separada_em is not null and case when g.marca is null then true
                                                  when g.marca = 'indicio' then g.validado_em is null
                                                  when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                  else false end)
       and (d.escondido_id = e.id
            or e.conteudo = 'texto_vaga' and exists (select 1 from privado.vagas_da_denuncia(o.id) x (id)
                                                      where x.id = any (privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id)))))
            or e.conteudo = 'recado_chamada' and o.chamada_id = e.referencia
            or e.conteudo = 'motivo_cancelamento' and o.turno_id in (
                 select u.id from public.ocorrencia c join public.turno u on u.posicao_id = c.posicao_id where c.id = e.referencia)
            or e.conteudo = 'texto_perfil' and d.conteudo = 'texto_perfil'
               and o.usuario_id = (select p.usuario_id from public.profissional p where p.id = e.referencia)))
$$;

revoke execute on function privado.vagas_do_texto(uuid), privado.retirada_vencida(uuid), privado.dado_segurado_por_outro(uuid, uuid, boolean), privado.vagas_listadas(jsonb), privado.vagas_de_origem(uuid), privado.vagas_derivadas(uuid[]),
  privado.endereco_comparavel(text), privado.vagas_so_do_mesmo_endereco(uuid), privado.esconder_enderecos(uuid),
  privado.juntar_endereco_ao_texto(uuid[]), privado.devolver_enderecos(uuid, jsonb, uuid[]), privado.apagar_enderecos(uuid, boolean),
  privado.enderecos_do_arquivo(uuid, jsonb), privado.registros_que_alcancam(uuid[]), privado.ponto_segue_a_origem(),
  privado.pendencia_no_registro(uuid), privado.evento_segurado_por_outro(uuid, uuid)
  from public, anon, authenticated;

-- ── 6. Os pontos das funções em vigor. Cada um tem de estar uma vez só. ──────
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- As vagas só com o endereço igual entram nas travas e no registro.
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     'where v.id = any (v_vagas) order by v.id for no key update;',
     'where v.id = any (v_vagas || array(select privado.vagas_so_do_mesmo_endereco(p_vaga))) order by v.id for no key update;'),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$  v_locais  jsonb := '[]'::jsonb;$a$,
     $b$  v_locais  jsonb := '[]'::jsonb;
  v_enderecos jsonb := '[]'::jsonb;$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$  for v_ev in select e.id, e.nome, e.local from public.evento e$a$,
     $b$  perform privado.juntar_endereco_ao_texto(v_vagas);
  v_enderecos := privado.esconder_enderecos(p_vaga);

  for v_ev in select e.id, e.nome, e.local from public.evento e$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$'locais', nullif(v_locais, '[]'),$a$,
     $b$'locais', nullif(v_locais, '[]'),
           'enderecos', nullif(v_enderecos, '[]'),$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$if v_novo ? 'locais' and not v_novo$a$,
     $b$if v_novo ?| array['locais', 'enderecos'] and not v_novo$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$v_novo - array['copias', 'locais', 'eventos', 'ja_escondido'])$a$,
     $b$v_novo - array['copias', 'locais', 'enderecos', 'eventos', 'ja_escondido'])$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$'locais', nullif(coalesce(e.original -> 'locais', '[]') || v_locais, '[]'),$a$,
     $b$'locais', nullif(coalesce(e.original -> 'locais', '[]') || v_locais, '[]'),
                'enderecos', nullif(coalesce(e.original -> 'enderecos', '[]') || v_enderecos, '[]'),$b$),
    -- A primeira trava de quem esconde, decide ou devolve texto de vaga pega as do mesmo evento ou origem, em ordem de id.
    ('privado.esconder_conteudo(uuid)',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_do_mesmo_texto(v_ref)) order by v.id for no key update;',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_da_mesma_origem(v_ref)) order by v.id for no key update;'),
    ('privado.travar_conteudo(text,uuid)',
     'perform 1 from public.vaga v where v.id = p_referencia for no key update;',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_da_mesma_origem(p_referencia)) order by v.id for no key update;'),
    ('privado.travar_vagas_da_denuncia(uuid)',
     'cross join lateral privado.vagas_da_denuncia(x.oc) g (vaga))',
     'cross join lateral privado.vagas_da_denuncia(x.oc) d (vaga) cross join lateral privado.vagas_da_mesma_origem(d.vaga) g (vaga))'),
    -- Devolver: o apagado recusa; o endereço sozinho volta se ninguém mais o segura.
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     $a$  v_vagas := array(select p_vaga where p_original ? 'texto'$a$,
     $b$  if exists (select 1 from jsonb_array_elements(coalesce(p_original -> 'eventos', '[]')) x where not x ? 'nome')
     or not p_original ? 'eventos' and p_original ? 'evento_id' and not p_original ? 'evento_nome' then
    perform public.erro(409, 'conteudo_apagado');
  end if;
  v_vagas := array(select p_vaga where p_original ? 'texto'$b$),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     'for v_ev in',
     E'perform privado.devolver_enderecos(p_id, p_original, v_vagas);\n\n  for v_ev in'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     $a$or coalesce(e.original -> 'copias', '[]') ? v_vaga_id::text)) then$a$,
     $b$or v_vaga_id = any (privado.vagas_listadas(e.original)))) then$b$),
    ('privado.textos_do_arquivo(uuid,jsonb)',
     'privado.enderecos_do_arquivo(v_arquivo)',
     'privado.enderecos_do_arquivo(p_usuario, v_arquivo)'),
    ('privado.impressao_do_escondido(uuid)',
     $a$array['ja_oculta', 'copias', 'locais', 'eventos']$a$,
     $b$array['ja_oculta', 'copias', 'locais', 'enderecos', 'eventos']$b$),
    -- O que segura é o fim de cada caso, e não ele estar separado. A foto segue pela regra dela.
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.conteudo_segurado(e.id)',
     E'select privado.pendencia_no_registro(e.id)\n      or e.conteudo = ''foto_perfil'' and privado.foto_presa_a_caso(e.referencia)'),
    ('privado.conteudo_validado(uuid)',
     'where d.escondido_id = p_escondido and o.resolvido_em is null)',
     E'where d.escondido_id = p_escondido and o.resolvido_em is null)\n     and not privado.pendencia_no_registro(p_escondido)'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'where t.vaga_id in (select privado.vagas_do_registro(e.id)) and t.local is not null',
     'where t.vaga_id in (select privado.vagas_do_registro(e.id)) and t.local is not null and not privado.dado_segurado_por_outro(t.vaga_id, e.id, false)'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) then t.local end',
     'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) or privado.dado_segurado_por_outro(t.vaga_id, e.id, false) then t.local end'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'ponto = case when v_fica then t.ponto end',
     'ponto = case when v_fica or privado.dado_segurado_por_outro(t.vaga_id, e.id, false) then t.ponto end'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'set responsavel_local = c_texto, traje = null, observacoes = null,',
     E'set responsavel_local = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.responsavel_local else c_texto end,\n           traje = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.traje end,\n           observacoes = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.observacoes end,'),
    ('privado.apagar_conteudo_retirado_vencido()',
     E'where t.vaga_id in (select privado.vagas_do_registro(e.id))\n       and (t.responsavel_local',
     E'where t.vaga_id in (select privado.vagas_do_texto(e.id))\n       and not (privado.dado_segurado_por_outro(t.vaga_id, e.id, true) and privado.dado_segurado_por_outro(t.vaga_id, e.id, false))\n       and (t.responsavel_local'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'get diagnostics v_linhas = row_count;',
     E'get diagnostics v_linhas = row_count;\n    v_saiu := v_saiu + privado.apagar_enderecos(e.id, v_fica);'),
    -- Do evento que outro registro ainda guarda não saem o nome nem o local.
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$'motivo', 'evento_nome'];$a$,
     $b$'motivo']
      - case when privado.evento_segurado_por_outro((e.original ->> 'evento_id')::uuid, e.id) then '{}'::text[] else array['evento_nome'] end;$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$where x ? 'local' and not (v_fica$a$,
     $b$where x ? 'local' and not privado.evento_segurado_por_outro((x ->> 'id')::uuid, e.id) and not (v_fica$b$),
    -- A abertura e o fecho do case vão juntos: cada troca tem de deixar a função válida.
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x -> 'id', 'local',
                   case when v_fica and exists (select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))
                        then x -> 'local' end))), '[]')$a$,
     $b$select coalesce(jsonb_agg(case when privado.evento_segurado_por_outro((x ->> 'id')::uuid, e.id) then x else jsonb_strip_nulls(jsonb_build_object('id', x -> 'id', 'local',
                   case when v_fica and exists (select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))
                        then x -> 'local' end)) end), '[]')$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])',
     $a$delete from privado.texto_da_vaga_ocultado
   where vaga_id = any(v_vagas);$a$,
     $b$delete from privado.texto_da_vaga_ocultado
   where vaga_id = any(v_vagas);

  delete from privado.endereco_da_vaga_ocultado
   where vaga_id = any(v_vagas);$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop function privado.enderecos_do_arquivo(jsonb);

-- As vagas que já vieram de uma denunciada passam a seguir a regra do ponto.
update privado.conteudo_escondido set original = original where conteudo = 'texto_vaga' and devolvido_em is null;

-- A condição `copias` conta com o endereço igual e com o arquivo por quem viu: confere que as duas estão aqui.
do $confere$
begin
  if position('esconder_enderecos' in pg_get_functiondef('privado.esconder_texto_das_vagas(uuid,uuid)'::regprocedure)) = 0
     or position('enderecos_do_arquivo(p_usuario' in pg_get_functiondef('privado.textos_do_arquivo(uuid,jsonb)'::regprocedure)) = 0 then
    raise exception 'a condição copias pede o endereço igual e o arquivo por quem viu';
  end if;
end $confere$;
