-- 1077_rotina_diaria_mais_rapida.sql
--
-- As funções mais rápidas da rotina diária respondem igual à forma direta (20261225428000). A forma direta está copiada
-- aqui: o que mudar numa muda na outra. Ids `10770000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(30);
set local session_replication_role = 'replica';
select set_config('frila.agora', '2027-06-10 12:00:00+00', true);
delete from privado.ordem_de_autoridade;

create function pg_temp.vagas_da_denuncia_antiga(p_oc uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with direta (vaga) as (
    select x.vaga
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      left join lateral privado.conteudo_da_denuncia(o.id) c on true
     cross join lateral (values
        (d.vaga_id),
        ((select p.vaga_id from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id)),
        ((select ch.vaga_id from public.chamada ch where ch.id = o.chamada_id)),
        (case when c.conteudo = 'texto_vaga' then c.referencia end),
        (case when e.conteudo = 'texto_vaga' then e.referencia end),
        ((select ch.vaga_id from public.chamada ch where c.conteudo = 'recado_chamada' and ch.id = c.referencia))
      ) x (vaga)
     where o.id = p_oc and o.tipo = 'denuncia'
    union
    select case r.conteudo
             when 'texto_vaga' then r.referencia
             when 'recado_chamada' then (select ch.vaga_id from public.chamada ch where ch.id = r.referencia)
             else privado.vaga_da_retirada(l.retirada)
           end
      from privado.retirada_ligada_a_denuncia l
      left join privado.conteudo_escondido r on r.id = l.retirada
     where l.ocorrencia_id = p_oc
  )
  select vaga from direta where vaga is not null
  union
  select m.id from direta d cross join lateral privado.vagas_do_mesmo_texto(d.vaga) m (id) where d.vaga is not null
$$;

create function pg_temp.pendencia_antiga(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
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
            or e.conteudo = 'texto_vaga' and exists (select 1 from pg_temp.vagas_da_denuncia_antiga(o.id) x (id)
                                                      where x.id = any (privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id)))))
            or e.conteudo = 'recado_chamada' and o.chamada_id = e.referencia
            or e.conteudo = 'motivo_cancelamento' and o.turno_id in (
                 select u.id from public.ocorrencia c join public.turno u on u.posicao_id = c.posicao_id where c.id = e.referencia)
            or e.conteudo = 'texto_perfil' and d.conteudo = 'texto_perfil'
               and o.usuario_id = (select p.usuario_id from public.profissional p where p.id = e.referencia)))
$$;

do $direta$
declare
  c_novo  constant text := 'from privado.registros_a_perguntar_pela_ordem(p_escondido) m (id) where';
  v_def   text := pg_get_functiondef('privado.o_que_segura_a_decisao(uuid)'::regprocedure);
begin
  if position(c_novo in v_def) = 0 then
    raise exception '1077: o trecho do atalho não está em o_que_segura_a_decisao';
  end if;
  execute replace(replace(v_def, c_novo, 'from mesmo m where'),
                  'FUNCTION privado.o_que_segura_a_decisao(', 'FUNCTION pg_temp.o_que_segura_antiga(');
end $direta$;

create function pg_temp.ordem_direta(p uuid) returns boolean language sql stable as $$
  select exists (select 1 from privado.conteudo_escondido e
                   join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia
                  where e.id = p and privado.ordem_sobre_a_copia(r.id)) $$;
create function pg_temp.ordem_curta(p uuid) returns boolean language sql stable as $$
  select exists (select 1 from privado.registros_a_perguntar_pela_ordem(p) m (id) where privado.ordem_sobre_a_copia(m.id)) $$;

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10770000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1077.invalid', now(), now(), false, false
  from generate_series(1, 4) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n in (1, 3) then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1077.invalid', '+55619990077' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(1, 4) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[2, 4]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(50), 'Casa Sintética 1077', '99999999999977', 'food_service', 'Rua Sintética 1077', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');

create function pg_temp.vaga(n int, texto text default 'Recebe A', origem int default null, republicada int default null,
                             evento int default null, obs text default null, rua text default 'Rua Sintética')
returns void language sql as $$
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por,
    publicado_em, ponto_publico, mostra_endereco, vaga_origem_id, republicada_de, evento_id)
  values (pg_temp.id(n), pg_temp.id(50), (select id from public.funcao where nome = 'garçom'), '2027-01-10 18:00+00', '2027-01-10 23:00+00',
    rua, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, texto, obs, 'urgencia', 'encerrada', gen_random_uuid(),
    pg_temp.id(1), '2027-01-01 12:00+00', 'POINT(-47.8822 -15.7942)', false, pg_temp.id(origem), pg_temp.id(republicada), pg_temp.id(evento))
$$;
create function pg_temp.registro(n int, conteudo text, ref int, original jsonb default '{}', copia jsonb default null,
                                 decisao text default 'retirar') returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por,
                                          regra_aplicada, copia_sob_ordem)
  values (pg_temp.id(n), conteudo, pg_temp.id(ref), original, '2027-02-01 12:00+00', decisao, 'Motivo sintético', '2027-02-02 12:00+00',
          pg_temp.id(3), case when decisao = 'retirar' then 'ofensa' end, copia)
$$;
create function pg_temp.denuncia(n int, vaga int default null, registro int default null, encerrada boolean default false,
                                 separada boolean default false, conteudo text default 'texto_vaga') returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, criada_em, resolvido_em, resultado)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(2), pg_temp.id(50), 'assedio', 'Relato sintético', '2027-01-20 12:00+00',
          case when encerrada then timestamptz '2027-01-25 12:00+00' end, case when encerrada then 'Encerrada' end);
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, escondido_id, separada_em)
  values (pg_temp.id(n), conteudo, pg_temp.id(vaga), pg_temp.id(registro), case when separada then timestamptz '2027-01-26 12:00+00' end)
$$;
create function pg_temp.ordem(n int, alvo text, alvo_id int, encerrada boolean default false, vale date default null)
returns void language sql as $$
  insert into privado.ordem_de_autoridade (id, alvo, alvo_id, referencia, pecas, vale_ate, criada_por, criada_em, encerrada_por, encerrada_em)
  values (pg_temp.id(n), alvo, pg_temp.id(alvo_id), 'oficio sintetico 1077',
          array['vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto', 'perfil'], vale, pg_temp.id(3),
          '2027-03-01 12:00+00', case when encerrada then pg_temp.id(3) end, case when encerrada then timestamptz '2027-03-02 12:00+00' end)
$$;

create function pg_temp.sorte(s int, k text, n int) returns int language sql immutable as
  $$ select (abs(hashtext(s || ':' || k)::bigint) % n)::int $$;

create function pg_temp.mundo(s int) returns void language plpgsql as $$
declare
  c_textos constant text[] := array['Recebe A', 'Recebe A', 'Recebe A', 'recebe a', 'Recebe A ', 'Recebe B'];
  c_tipos  constant text[] := array['texto_vaga', 'texto_vaga', 'texto_vaga', 'texto_vaga', 'texto_perfil', 'texto_perfil',
                                    'recado_chamada', 'motivo_cancelamento', 'foto_perfil', 'nome'];
  c_ditos  constant text[] := array['texto_vaga', 'texto_vaga', 'texto_vaga', 'texto_perfil', 'recado_chamada', 'motivo_cancelamento',
                                    'nome', 'foto_perfil', null];
  c_alvos  constant text[] := array['conta', 'estabelecimento', 'vaga', 'vaga', 'vaga', 'chamada', 'ocorrencia', 'ocorrencia'];
  v_quieto boolean := pg_temp.sorte(s, 'quieto', 2) = 0;
  v_usados int[] := '{}';
  v_pai    int;
  v_como   int;
  v_tipo   text;
  v_ref    int;
  v_orig   jsonb;
  v_copia  jsonb;
  v_alvo   text;
  v_marca  text;
  i        int;
begin
  for i in 1..14 loop
    v_pai := null;
    v_como := pg_temp.sorte(s, 'como' || i, 3);
    if i > 1 and pg_temp.sorte(s, 'liga' || i, 2) = 0 then
      v_pai := 1000 + 1 + pg_temp.sorte(s, 'pai' || i, i - 1);
      if v_pai = any (v_usados) then v_pai := null; else v_usados := v_usados || v_pai; end if;
    end if;
    perform pg_temp.vaga(1000 + i, c_textos[1 + pg_temp.sorte(s, 'texto' || i, 6)],
      case when v_como = 0 then v_pai end, case when v_como = 1 then v_pai end,
      case when pg_temp.sorte(s, 'ev' || i, 6) = 0 then 1400 + pg_temp.sorte(s, 'qual_ev' || i, 2) end,
      case when pg_temp.sorte(s, 'obs' || i, 5) = 0 then 'Observação' end,
      'Rua Sintética ' || pg_temp.sorte(s, 'rua' || i, 2));
  end loop;
  insert into public.evento (id, estabelecimento_id, nome, data, local, vagas)
  select pg_temp.id(1400 + g), pg_temp.id(50), 'Evento sintético', date '2027-01-10', 'Rua Sintética', array(select v.id from public.vaga v where v.evento_id = pg_temp.id(1400 + g))
    from generate_series(0, 1) g;
  for i in 0..3 loop
    insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
    values (pg_temp.id(1500 + i), pg_temp.id(1001 + 3 * i + pg_temp.sorte(s, 'ch' || i, 3)), pg_temp.id(102), pg_temp.id(50), pg_temp.id(1),
            'expirada', 'Recado', '2027-01-11 12:00+00', '2027-01-09 12:00+00', gen_random_uuid());
    insert into public.posicao (id, vaga_id, inicio_em, fim_em)
    values (pg_temp.id(1600 + i), pg_temp.id(1001 + pg_temp.sorte(s, 'pos' || i, 14)), '2027-01-10 18:00+00', '2027-01-10 23:00+00');
    insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(1700 + i), pg_temp.id(1600 + i), 15000);
    insert into public.ocorrencia (id, tipo, autor_id, posicao_id, motivo, criada_em)
    values (pg_temp.id(1800 + i), 'cancelamento', pg_temp.id(2), pg_temp.id(1600 + i), 'Motivo', '2027-01-09 12:00+00');
  end loop;

  for i in 0..13 loop
    v_tipo := c_tipos[1 + pg_temp.sorte(s, 'tipo' || i, 10)];
    v_ref := case v_tipo
      when 'texto_vaga' then 1001 + pg_temp.sorte(s, 'ref' || i, 5)
      when 'texto_perfil' then 102 + 2 * pg_temp.sorte(s, 'ref' || i, 2)
      when 'recado_chamada' then 1500 + pg_temp.sorte(s, 'ref' || i, 4)
      when 'motivo_cancelamento' then 1800 + pg_temp.sorte(s, 'ref' || i, 4)
      when 'foto_perfil' then 1900 + pg_temp.sorte(s, 'ref' || i, 2)
      else 2 end;
    v_orig := jsonb_build_object('apresentacao', 'Texto ' || pg_temp.sorte(s, 'dito' || i, 3));
    if v_tipo = 'texto_vaga' and pg_temp.sorte(s, 'lista' || i, 3) = 0 then
      v_orig := v_orig || jsonb_build_object(
        (array['copias', 'locais', 'enderecos'])[1 + pg_temp.sorte(s, 'qual' || i, 3)],
        jsonb_build_array(pg_temp.id(1001 + pg_temp.sorte(s, 'copiada' || i, 14))));
    end if;
    if v_tipo = 'nome' then
      v_orig := v_orig || jsonb_build_object('nome', 'Nome sintético', 'ocorrencia_id', pg_temp.id(3000 + pg_temp.sorte(s, 'prot' || i, 40)));
    end if;
    v_copia := case when pg_temp.sorte(s, 'copia' || i, 4) = 0 then jsonb_build_object(
      'original', jsonb_build_object('copias', jsonb_build_array(pg_temp.id(1001 + pg_temp.sorte(s, 'c1' || i, 14))),
                                     'eventos', jsonb_build_array(jsonb_build_object('id', pg_temp.id(1400 + pg_temp.sorte(s, 'c2' || i, 2))))),
      'vagas', jsonb_build_array(jsonb_build_object('vaga_id', pg_temp.id(1001 + pg_temp.sorte(s, 'c3' || i, 14))))) end;
    perform pg_temp.registro(2000 + i, v_tipo, v_ref, v_orig, v_copia,
      case when pg_temp.sorte(s, 'dec' || i, 3) = 0 then 'manter' else 'retirar' end);
  end loop;

  for i in 0..19 loop
    perform pg_temp.denuncia(3000 + i,
      case when pg_temp.sorte(s, 'dv' || i, 3) > 0 then 1001 + pg_temp.sorte(s, 'dvq' || i, 14) end,
      case when not v_quieto and pg_temp.sorte(s, 'dr' || i, 3) = 0 then 2000 + pg_temp.sorte(s, 'drq' || i, 14) end,
      v_quieto or pg_temp.sorte(s, 'de' || i, 3) > 0,
      not v_quieto and pg_temp.sorte(s, 'ds' || i, 4) = 0,
      c_ditos[1 + pg_temp.sorte(s, 'dc' || i, 9)]);
    update public.ocorrencia o
       set usuario_id = case when pg_temp.sorte(s, 'du' || i, 3) = 0 then pg_temp.id(2 + 2 * pg_temp.sorte(s, 'duq' || i, 2)) end,
           chamada_id = case when pg_temp.sorte(s, 'dh' || i, 6) = 0 then pg_temp.id(1500 + pg_temp.sorte(s, 'dhq' || i, 4)) end,
           turno_id   = case when pg_temp.sorte(s, 'dt' || i, 6) = 0 then pg_temp.id(1700 + pg_temp.sorte(s, 'dtq' || i, 4)) end
     where o.id = pg_temp.id(3000 + i);
    if not v_quieto and pg_temp.sorte(s, 'dg' || i, 3) = 0 then
      v_marca := (array['nao_menor', 'indicio', 'sem_indicio'])[1 + pg_temp.sorte(s, 'dgm' || i, 3)];
      insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, validado_em, aviso_decisao)
      values (pg_temp.id(3000 + i), v_marca, pg_temp.id(3), '2027-01-27 12:00+00', 'Motivo sintético',
              case when pg_temp.sorte(s, 'dgv' || i, 2) = 0 then date '2027-02-01' end,
              case when pg_temp.sorte(s, 'dga' || i, 2) = 0 then 'Decidido' end);
    end if;
  end loop;

  for i in 1..pg_temp.sorte(s, 'ordens', 4) loop
    v_alvo := c_alvos[1 + pg_temp.sorte(s, 'oa' || i, 8)];
    v_como := pg_temp.sorte(s, 'oe' || i, 4);
    perform pg_temp.ordem(4000 + i, v_alvo, case v_alvo
        when 'conta' then 1 + pg_temp.sorte(s, 'oq' || i, 4)
        when 'estabelecimento' then 50
        when 'vaga' then 1001 + pg_temp.sorte(s, 'oq' || i, 14)
        when 'chamada' then 1500 + pg_temp.sorte(s, 'oq' || i, 4)
        else case when pg_temp.sorte(s, 'oc' || i, 3) = 0 then 1800 + pg_temp.sorte(s, 'oq' || i, 4)
                  else 3000 + pg_temp.sorte(s, 'oq' || i, 20) end end,
      v_como = 0, case when v_como = 1 then date '2027-06-09' when v_como = 2 then date '2027-06-10' end);
  end loop;
end $$;

create temp table conta_1077 (o_que text primary key, n bigint not null);
create temp table auxiliar_1077 (lado text primary key, definicao text not null);
insert into auxiliar_1077
select 'novo', pg_get_functiondef('privado.vagas_da_denuncia(uuid)'::regprocedure)
union all
select 'antigo', regexp_replace(pg_get_functiondef('pg_temp.vagas_da_denuncia_antiga(uuid)'::regprocedure),
                                'FUNCTION [^ (]*vagas_da_denuncia_antiga\(', 'FUNCTION privado.vagas_da_denuncia(');
create function pg_temp.usar(qual text) returns void language plpgsql as $$
begin
  execute (select definicao from auxiliar_1077 where lado = qual);
end $$;

do $gerador$
declare
  v_pend  bigint := 0; v_motivo bigint := 0; v_ordem bigint := 0; v_vagas bigint := 0;
  v_sim   bigint := 0; v_nao bigint := 0; v_so_ordem bigint := 0; v_pela_ordem bigint := 0; v_regs bigint := 0;
  r       record;
  s       int;
  a       boolean; b boolean; x text; y text;
  v_ref   jsonb;
begin
  for s in 1..80 loop
    begin
      perform pg_temp.mundo(s);
      perform pg_temp.usar('antigo');
      v_ref := '{}';
      for r in select c.id from privado.conteudo_escondido c where c.id::text like '10770000-%' loop
        v_ref := v_ref || jsonb_build_object(r.id::text, jsonb_build_array(
          pg_temp.pendencia_antiga(r.id), pg_temp.o_que_segura_antiga(r.id), pg_temp.ordem_direta(r.id)));
      end loop;
      perform pg_temp.usar('novo');
      for r in select c.id from privado.conteudo_escondido c where c.id::text like '10770000-%' loop
        v_regs := v_regs + 1;
        a := (v_ref -> r.id::text ->> 0)::boolean; b := privado.pendencia_no_registro(r.id);
        if a is distinct from b then v_pend := v_pend + 1; raise warning '1077 pendencia: mundo % registro % antes % depois %', s, right(r.id::text, 4), a, b; end if;
        if a then v_sim := v_sim + 1; else v_nao := v_nao + 1; end if;
        x := v_ref -> r.id::text ->> 1; y := privado.o_que_segura_a_decisao(r.id);
        if x is distinct from y then v_motivo := v_motivo + 1; raise warning '1077 motivo: mundo % registro % antes % depois %', s, right(r.id::text, 4), x, y; end if;
        if y = 'ordem_de_autoridade' then v_so_ordem := v_so_ordem + 1; end if;
        a := (v_ref -> r.id::text ->> 2)::boolean; b := pg_temp.ordem_curta(r.id);
        if a is distinct from b then v_ordem := v_ordem + 1; raise warning '1077 ordem: mundo % registro % antes % depois %', s, right(r.id::text, 4), a, b; end if;
        if a then v_pela_ordem := v_pela_ordem + 1; end if;
      end loop;
      for r in select o.id from public.ocorrencia o where o.tipo = 'denuncia' and o.id::text like '10770000-%' loop
        if array(select v from pg_temp.vagas_da_denuncia_antiga(r.id) v order by v)
           is distinct from array(select v from privado.vagas_da_denuncia(r.id) v order by v) then
          v_vagas := v_vagas + 1;
        end if;
      end loop;
      raise exception 'volta_1077';
    exception when raise_exception then
      if sqlerrm <> 'volta_1077' then raise; end if;
    end;
  end loop;
  insert into conta_1077 values ('pend', v_pend), ('motivo', v_motivo), ('ordem', v_ordem), ('vagas', v_vagas), ('sim', v_sim),
    ('nao', v_nao), ('so_ordem', v_so_ordem), ('pela_ordem', v_pela_ordem), ('regs', v_regs);
end $gerador$;

create function pg_temp.n(k text) returns bigint language sql as $$ select n from conta_1077 where o_que = k $$;
select diag('1077: ' || string_agg(o_que || '=' || n, ' ' order by o_que)) from conta_1077;
select is(pg_temp.n('pend'), 0::bigint, 'G1');
select is(pg_temp.n('motivo'), 0::bigint, 'G2');
select is(pg_temp.n('ordem'), 0::bigint, 'G3');
select is(pg_temp.n('vagas'), 0::bigint, 'G4');
select ok(pg_temp.n('sim') > 100 and pg_temp.n('nao') > 100 and pg_temp.n('so_ordem') > 20 and pg_temp.n('pela_ordem') > 100,
  'G5');

select pg_temp.vaga(10);
select pg_temp.registro(200, 'texto_vaga', 10);
select pg_temp.denuncia(300, 10);
create function pg_temp.pende(n int) returns boolean language sql as $$ select privado.pendencia_no_registro(pg_temp.id(n)) $$;
select ok(pg_temp.pende(200), 'A1');
update public.ocorrencia set resolvido_em = '2027-02-01 12:00+00', resultado = 'Encerrada' where id = pg_temp.id(300);
select ok(not pg_temp.pende(200), 'A2');
update public.ocorrencia set resolvido_em = null, resultado = null where id = pg_temp.id(300);
select ok(pg_temp.pende(200), 'A3');
update public.ocorrencia set resolvido_em = '2027-02-01 12:00+00', resultado = 'Encerrada' where id = pg_temp.id(300);
update privado.denuncia_detalhe set separada_em = '2027-02-01 12:00+00' where ocorrencia_id = pg_temp.id(300);
select ok(pg_temp.pende(200), 'A4');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(300), 'indicio', pg_temp.id(3), '2027-02-02 12:00+00', 'Motivo sintético');
select ok(pg_temp.pende(200), 'A5');
update privado.guarda_menor set validado_em = '2027-02-03' where ocorrencia_id = pg_temp.id(300);
select ok(not pg_temp.pende(200), 'A6');
update privado.guarda_menor set marca = 'sem_indicio' where ocorrencia_id = pg_temp.id(300);
select ok(pg_temp.pende(200), 'A7');
update privado.guarda_menor set aviso_decisao = 'Decidido' where ocorrencia_id = pg_temp.id(300);
select ok(not pg_temp.pende(200), 'A8');
update privado.guarda_menor set marca = 'nao_menor', aviso_decisao = null, validado_em = null where ocorrencia_id = pg_temp.id(300);
select ok(not pg_temp.pende(200), 'A9');

select pg_temp.vaga(20), pg_temp.vaga(21, 'Recebe A', origem => 20);
select pg_temp.registro(210, 'texto_vaga', 21);
select pg_temp.denuncia(310, 20);
select ok(pg_temp.pende(210), 'B1');
update public.vaga set responsavel_local = 'recebe a' where id = pg_temp.id(20);
select ok(not pg_temp.pende(210), 'B2');
update public.vaga set responsavel_local = 'Recebe A ' where id = pg_temp.id(20);
select ok(not pg_temp.pende(210), 'B3');
select pg_temp.vaga(30), pg_temp.vaga(31, 'Recebe B', origem => 30), pg_temp.vaga(32, 'Recebe C', origem => 31);
select pg_temp.registro(220, 'texto_vaga', 30);
select pg_temp.denuncia(320, 32);
select ok(pg_temp.pende(220), 'B4');
select pg_temp.vaga(42, 'Recebe B'), pg_temp.vaga(40, 'Recebe A', origem => 42), pg_temp.vaga(41, 'Recebe B', origem => 40);
select pg_temp.registro(230, 'texto_vaga', 40);
select pg_temp.denuncia(330, 42);
select ok(pg_temp.pende(230), 'B5');
select pg_temp.vaga(50), pg_temp.vaga(51);
select pg_temp.registro(240, 'texto_vaga', 50);
select pg_temp.denuncia(340, 51);
select ok(not pg_temp.pende(240), 'B6');
select pg_temp.registro(245, 'texto_vaga', 70), pg_temp.registro(246, 'texto_vaga', 70);
select pg_temp.denuncia(345, null, 246);
select ok(pg_temp.pende(245), 'B7');

create function pg_temp.pela_ordem(n int) returns boolean language sql as $$ select pg_temp.ordem_curta(pg_temp.id(n)) $$;
select pg_temp.vaga(60), pg_temp.vaga(61), pg_temp.vaga(62);
select pg_temp.registro(250, 'texto_vaga', 60);
select pg_temp.registro(251, 'texto_vaga', 60, jsonb_build_object('copias', jsonb_build_array(pg_temp.id(61))));
select is((select count(*) from privado.registros_a_perguntar_pela_ordem(pg_temp.id(250))), 0::bigint,
  'C1');
select pg_temp.ordem(400, 'vaga', 61);
select ok(pg_temp.pela_ordem(250), 'C2');
update privado.ordem_de_autoridade set vale_ate = '2027-06-09' where id = pg_temp.id(400);
select ok(not pg_temp.pela_ordem(250), 'C3');
update privado.ordem_de_autoridade set vale_ate = null, encerrada_em = '2027-03-02 12:00+00', encerrada_por = pg_temp.id(3) where id = pg_temp.id(400);
select ok(not pg_temp.pela_ordem(250), 'C4');
select pg_temp.registro(260, 'texto_vaga', 62);
select pg_temp.registro(261, 'texto_vaga', 62, '{}', jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('vaga_id', pg_temp.id(61)))));
select pg_temp.ordem(401, 'vaga', 61);
select ok(pg_temp.pela_ordem(260), 'C5');
update privado.ordem_de_autoridade set encerrada_em = '2027-03-02 12:00+00', encerrada_por = pg_temp.id(3) where id = pg_temp.id(401);
select pg_temp.registro(270, 'texto_perfil', 102, '{"apresentacao": "Texto um"}');
select pg_temp.registro(271, 'texto_perfil', 102, '{"apresentacao": "Texto dois"}');
select pg_temp.denuncia(350, null, 271, encerrada => true, conteudo => 'texto_perfil');
select pg_temp.ordem(402, 'ocorrencia', 350);
select ok(pg_temp.pela_ordem(270), 'C6');
select is((select count(*) from privado.registros_a_perguntar_pela_ordem(pg_temp.id(270))), 2::bigint,
  'C6b');
update privado.ordem_de_autoridade set encerrada_em = '2027-03-02 12:00+00', encerrada_por = pg_temp.id(3) where id = pg_temp.id(402);
select pg_temp.ordem(403, 'conta', 2);
select ok(pg_temp.pela_ordem(270), 'C7');
select is((select count(*) from privado.registros_a_perguntar_pela_ordem(pg_temp.id(270))), 1::bigint,
  'C8');

select * from finish();
rollback;
