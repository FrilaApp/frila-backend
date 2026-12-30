-- 950_endereco_da_vaga_na_confirmacao.sql
--
-- Contrato 0.2.131: o que da vaga aparece antes e depois da confirmação do turno.
--   A  casa com CPF, profissional sem turno: sem endereço, ponto, distância exata nem quem recebe, em todos os caminhos
--   B  casa com CNPJ, profissional sem turno: endereço, ponto e distância sim; quem recebe não
--   C  turno confirmado: recebe tudo; cancelado, volta à regra de quem não confirmou
--   D  o ponto de referência não distingue duas casas da mesma região: lista, ordem, filtro, faixa e avisos
--   E  nada muda para a casa
--   G  a lista com casas dos dois tipos: ordem pela distância mostrada, filtro e páginas
--   H  chamada direta em casa com CPF: antes do aceite, confirmada e cancelada
--   I  casa cujo documento muda de tipo
--   F  documento, centros das regiões e privilégios
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste';
select set_config('frila.agora', '2027-03-01 12:00:00+00', true);
select plan(96);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('set local request.jwt.claims = %L', json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text);
  execute 'set local role authenticated';
  execute sql into r;
  reset role;
  execute 'reset request.jwt.claims';
  return r;
end $$;

-- 1 e 2: donas das casas; 11: sem turno; 12: confirmado; 13: cancelado; 14: candidatura pendente.
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c950-' || n || '@frila.test',
       now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from unnest(array[1, 2, 11, 12, 13, 14]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, estado, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta ' || n,
       'c950-' || n || '@frila.test', '1990-01-01', 'ativa', '2026-09-22', now()
  from unnest(array[1, 2, 11, 12, 13, 14]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.88 -15.79)' from unnest(array[11, 12, 13, 14]) n;

-- 21 e 22: casas com CPF nas duas pontas de Planaltina, a uns 27 km uma da outra. 23: casa com CNPJ na mesma ponta da 21.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(21), 'Casa Um',   '95000000021',    'evento', 'Rua Sintética 21', 'POINT(-47.72 -15.52)', 'Planaltina'),
  (pg_temp.id(22), 'Casa Dois', '95000000022',    'evento', 'Rua Sintética 22', 'POINT(-47.52 -15.67)', 'Planaltina'),
  (pg_temp.id(23), 'Bar Três',  '95000000000123', 'food_service', 'Rua Sintética 23', 'POINT(-47.72 -15.52)', 'Planaltina');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(1), pg_temp.id(23), 'administrador'),
  (pg_temp.id(2), pg_temp.id(22), 'administrador');

-- Vaga 3x é da casa 2x. A 33 é no dia seguinte: os mesmos profissionais têm turno na 31 e nela.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(e.n + 10), pg_temp.id(e.n), (select id from public.funcao order by nome limit 1),
       h.ini, h.ini + interval '6 hours', x.endereco, x.ponto, x.regiao_administrativa, 20000, 3, true, false, false,
       'Pessoa Sintética ' || e.n, 'urgencia', gen_random_uuid(), pg_temp.id(case when e.n = 22 then 2 else 1 end),
       '2027-03-01 11:00:00+00', 'publicada'
  from unnest(array[21, 22, 23]) e(n) join public.estabelecimento x on x.id = pg_temp.id(e.n)
 cross join lateral (select '2027-03-05 12:00:00+00'::timestamptz + case when e.n = 23 then interval '1 day' else interval '0' end as ini) h;

-- Em cada vaga: uma posição do confirmado (12), uma do cancelado (13) e uma aberta com candidatura pendente (14).
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + k), g.id, g.inicio_em, g.fim_em,
       (array['confirmada', 'cancelada', 'aberta'])[k]::public.estado_posicao,
       case k when 1 then pg_temp.id(112) when 2 then pg_temp.id(113) end, case when k < 3 then privado.agora() end
  from unnest(array[31, 33]) v join public.vaga g on g.id = pg_temp.id(v) cross join generate_series(1, 3) k;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado)
values (pg_temp.id(3203), pg_temp.id(32), '2027-03-05 12:00:00+00', '2027-03-05 18:00:00+00', 'aberta');
insert into public.turno (id, posicao_id, valor_acordado_centavos)
select pg_temp.id(v * 1000 + k), pg_temp.id(v * 100 + k), 20000 from unnest(array[31, 33]) v, generate_series(1, 2) k;
insert into public.candidatura (id, posicao_id, profissional_id, estado)
select pg_temp.id(v * 10000 + k), pg_temp.id(v * 100 + k), pg_temp.id(111 + k), case k when 3 then 'pendente' else 'aceita' end::public.estado_candidatura
  from unnest(array[31, 33]) v, generate_series(1, 3) k;

create function pg_temp.detalhe(conta int, vaga int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.detalhe_vaga(%L)', pg_temp.id(vaga))) $$;
create function pg_temp.na_lista(conta int, vaga int) returns jsonb language sql as
  $$ select i from jsonb_array_elements(pg_temp.como(conta, 'select public.vagas_abertas(limite => 100)')) i where i->>'id' = pg_temp.id(vaga)::text $$;
create function pg_temp.linha(conta int, vaga int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select to_jsonb(v) from public.vaga v where v.id = %L', pg_temp.id(vaga))) $$;
create function pg_temp.candidatura(conta int, vaga int) returns jsonb language sql as
  $$ select i->'vaga' from jsonb_array_elements(pg_temp.como(conta, 'select public.minhas_candidaturas()')) i where i->'vaga'->>'id' = pg_temp.id(vaga)::text $$;
create temp view centro as
  select privado.ponto_em_json(c.ponto) as ponto from privado.centro_da_regiao c join public.regiao_administrativa r on r.id = c.regiao_id where r.nome = 'Planaltina';
grant select on centro to authenticated;

-- ── A. Casa com CPF, sem turno confirmado ──────────────────────────────────────
create temp table a as select c.conta, pg_temp.detalhe(c.conta, 31) d, pg_temp.na_lista(c.conta, 31) l
  from (values (11), (13), (14)) c(conta);
select is((select count(*)::int from a where d->>'id' = pg_temp.id(31)::text and l->>'id' = pg_temp.id(31)::text), 3, 'A0 as três contas leem a vaga na lista e no detalhe');
select is((select array_agg(distinct d->>'local') from a), array['Endereço após a confirmação'], 'A1 detalhe: sem o endereço');
select is((select array_agg(distinct l->>'local') from a), array['Endereço após a confirmação'], 'A2 lista: sem o endereço');
select is((select array_agg(distinct d->'ponto') from a), (select array[ponto] from centro), 'A3 detalhe: o ponto é o centro da região');
select is((select array_agg(distinct d->>'responsavel_local') from a), array['Informado após a confirmação'], 'A4 detalhe: sem quem recebe');
select is((select array_agg(distinct d->'endereco_liberado') || array_agg(distinct l->'endereco_liberado') from a), array['false', 'false']::jsonb[], 'A5 endereco_liberado é falso nos dois');
select is((select array_agg(distinct d->'distancia_km') || array_agg(distinct l->'distancia_km') from a), array['35', '35']::jsonb[], 'A6 a distância vem em degraus de 5 km, até o centro');
select is((select array_agg(distinct d->>'distancia_faixa') || array_agg(distinct l->>'distancia_faixa') from a), array['mais_de_15_km', 'mais_de_15_km'], 'A7 e com a faixa');
select is((select count(*)::int from a where d->>'regiao_administrativa' = 'Planaltina' and l->>'regiao_administrativa' = 'Planaltina'), 3, 'A8 a região continua aparecendo');
select is((select count(*)::int from a where (d::text || l::text) ~ 'Rua Sintética|Pessoa Sintética|47\.72|15\.52'), 0, 'A9 nada da casa em nenhum outro campo');
select is(pg_temp.linha(11, 31), null, 'A10 leitura direta: quem não tem turno não lê a linha');
select is(pg_temp.linha(14, 31), null, 'A11 nem quem só se candidatou');
select is(pg_temp.linha(13, 31), null, 'A12 nem quem teve o turno cancelado');
select is(pg_temp.candidatura(14, 31)->>'local', 'Endereço após a confirmação', 'A13 minhas_candidaturas: pendente, sem o endereço');
select is(pg_temp.como(14, format('select public.retirar_candidatura(%L)', pg_temp.id(310003)))->'vaga'->>'local', 'Endereço após a confirmação', 'A14 retirar_candidatura: sem o endereço');
select is((select array_agg(distinct i->'vaga'->>'local') from jsonb_array_elements(privado.meus_dados(pg_temp.id(14))->'candidaturas') i where i->'vaga'->>'id' = pg_temp.id(31)::text),
  array['Endereço após a confirmação'], 'A15 exportação: a candidatura sai sem o endereço');

-- ── B. Casa com CNPJ, sem turno confirmado ─────────────────────────────────────
create temp table b as select pg_temp.detalhe(11, 33) d, pg_temp.na_lista(11, 33) l;
select is((select array[d->>'local', l->>'local'] from b), array['Rua Sintética 23', 'Rua Sintética 23'], 'B1 o endereço aparece na lista e no detalhe');
select is((select d->'ponto' from b), '{"latitude": -15.520000, "longitude": -47.720000}'::jsonb, 'B2 o ponto é o da vaga');
select is((select d->'distancia_km' from b), (select to_jsonb(round((extensions.st_distance(ponto, 'POINT(-47.88 -15.79)'::extensions.geography, false) / 1000)::numeric, 2)) from public.vaga where id = pg_temp.id(33)), 'B3 a distância é a exata');
select is((select l->'distancia_km' from b), (select d->'distancia_km' from b), 'B4 e a da lista é a mesma');
select is((select array[d->'endereco_liberado', l->'endereco_liberado'] from b), array['true', 'true']::jsonb[], 'B5 endereco_liberado é verdadeiro');
select is((select d->>'responsavel_local' from b), 'Informado após a confirmação', 'B6 detalhe: sem quem recebe');
select is((select count(*)::int from b where (d::text || l::text) ~ 'Pessoa Sintética'), 0, 'B7 nem em outro campo do detalhe ou da lista');
select is(array[pg_temp.linha(11, 33), pg_temp.linha(14, 33)], array[null, null]::jsonb[], 'B8 leitura direta: sem turno, sem a linha');
select is(pg_temp.candidatura(14, 33)->>'local', 'Rua Sintética 23', 'B9 minhas_candidaturas: o endereço continua');

-- ── C. Turno confirmado e turno cancelado ──────────────────────────────────────
create temp table c as select pg_temp.detalhe(12, 31) d, pg_temp.na_lista(12, 31) l, pg_temp.linha(12, 31) t;
select is((select array[d->>'local', l->>'local', t->>'local'] from c), array_fill('Rua Sintética 21'::text, array[3]), 'C1 confirmado: o endereço no detalhe, na lista e na leitura direta');
select is((select array[d->>'responsavel_local', t->>'responsavel_local'] from c), array_fill('Pessoa Sintética 21'::text, array[2]), 'C2 e quem recebe');
select is((select d->'ponto' from c), '{"latitude": -15.520000, "longitude": -47.720000}'::jsonb, 'C3 e o ponto da vaga');
select ok((select (d->>'distancia_km')::numeric between 34.4 and 34.6 and d->'distancia_km' = l->'distancia_km' from c), 'C4 e a distância exata, igual nos dois');
select is((select array[d->'endereco_liberado', l->'endereco_liberado'] from c), array['true', 'true']::jsonb[], 'C5 e endereco_liberado verdadeiro');
select is(pg_temp.candidatura(12, 31)->>'local', 'Rua Sintética 21', 'C6 minhas_candidaturas: aceita, com o endereço');
select is(pg_temp.detalhe(12, 33)->>'responsavel_local', 'Pessoa Sintética 23', 'C7 na casa com CNPJ, o confirmado vê quem recebe');
select is(privado.turno_em_json(pg_temp.id(31001), pg_temp.id(12))->'vaga'->>'local', 'Rua Sintética 21', 'C8 meus_turnos: confirmado, com o endereço');
select is(privado.turno_em_json(pg_temp.id(31002), pg_temp.id(13))->'vaga'->>'local', 'Endereço após a confirmação', 'C9 meus_turnos: cancelado em casa com CPF, sem o endereço');
select is(privado.turno_em_json(pg_temp.id(33002), pg_temp.id(13))->'vaga'->>'local', 'Rua Sintética 23', 'C10 cancelado em casa com CNPJ: o endereço continua');
select is(pg_temp.candidatura(13, 31)->>'local', 'Endereço após a confirmação', 'C11 minhas_candidaturas do cancelado: sem o endereço');
update public.posicao set estado = 'cumprida' where id = pg_temp.id(3101);
select is(pg_temp.detalhe(12, 31)->>'local', 'Rua Sintética 21', 'C12 turno cumprido continua com o endereço');

-- ── D. O ponto de referência não distingue as duas casas ───────────────────────
create temp table refs as
  select row_number() over () as n, la as lat, lo as lon
    from generate_series(-15.95, -15.45, 0.05) la, generate_series(-48.05, -47.45, 0.1) lo;
create temp table d as
  select r.n, i->>'id' as vaga, i->'distancia_km' as km, i->>'distancia_faixa' as faixa
    from refs r, jsonb_array_elements(pg_temp.como(11, format('select public.vagas_abertas(latitude => %s, longitude => %s, limite => 100)', r.lat, r.lon))) i
   where i->>'id' in (pg_temp.id(31)::text, pg_temp.id(32)::text);
select is((select count(*)::int from d), 2 * (select count(*)::int from refs), 'D0 as duas casas aparecem em toda consulta');
-- A ordem entre as duas também não pode dizer de que lado cada uma está: no mesmo centro, quem desempata é o id.
create temp table ordem_das_duas as
  select r.n, string_agg(right(i.v->>'id', 2), ' ' order by i.o) as ordem
    from refs r, jsonb_array_elements(pg_temp.como(11, format('select public.vagas_abertas(latitude => %s, longitude => %s, limite => 100)', r.lat, r.lon))) with ordinality i(v, o)
   where i.v->>'id' in (pg_temp.id(31)::text, pg_temp.id(32)::text)
   group by r.n;
select is((select array_agg(distinct ordem) from ordem_das_duas), array['31 32'], 'D0b a ordem entre as duas casas é a mesma de qualquer ponto de referência');
select is((select count(*) from ordem_das_duas), (select count(*) from refs), 'D0c conferida em todos os pontos');
select is((select count(*)::int from (select n from d group by n having count(distinct (km, faixa)) > 1) x), 0, 'D1 de 77 pontos, a distância e a faixa das duas são sempre iguais');
select ok((select count(distinct km) from d) >= 5, 'D2 e a distância varia com a referência: a prova não é de um valor fixo');
select is((select count(*)::int from d where (km::text)::numeric % 5 <> 0), 0, 'D3 sempre em degraus de 5 km');
select is((select count(*)::int from refs r, unnest(array[1, 3, 7, 12, 15, 20]) raio,
    lateral (select count(*) q from jsonb_array_elements(pg_temp.como(11, format('select public.vagas_abertas(latitude => %s, longitude => %s, distancia_max_km => %s, limite => 100)', r.lat, r.lon, raio))) i
              where i->>'id' in (pg_temp.id(31)::text, pg_temp.id(32)::text)) f
    where r.n % 7 = 0 and f.q = 1), 0, 'D4 o filtro de distância traz as duas ou nenhuma');
select is((select count(distinct ponto_publico::text)::int from public.vaga where id in (pg_temp.id(31), pg_temp.id(32))), 1, 'D5 o ponto público das duas é o mesmo');

-- O centro é um só por região, e quem está em cima dele lê 5 km, e não zero.
select is((select i->'distancia_km' from jsonb_array_elements(pg_temp.como(11, format('select public.vagas_abertas(latitude => %s, longitude => %s, limite => 100)',
            (select ponto->>'latitude' from centro), (select ponto->>'longitude' from centro)))) i where i->>'id' = pg_temp.id(31)::text), '5'::jsonb, 'D9 a distância mínima é 5 km');
select is((select array_agg(column_name::text order by ordinal_position) from information_schema.columns where table_schema = 'privado' and table_name = 'centro_da_regiao'),
  array['regiao_id', 'ponto', 'fonte'], 'D10 um centro por região, sem dado de casa');

-- Avisos: em cada referência, os elegíveis das duas vagas são os mesmos.
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(111), funcao_id from public.vaga where id = pg_temp.id(31);
insert into public.disponibilidade (profissional_id, dia_semana, hora_inicio, hora_fim) select pg_temp.id(111), g, '00:00', '23:59' from generate_series(0, 6) g;
create function pg_temp.avisado(vaga int) returns boolean language sql as
  $$ select exists (select 1 from privado.elegiveis(pg_temp.id(vaga)) e where e.profissional_id = pg_temp.id(111)) $$;
create function pg_temp.avisos() returns table (um boolean, dois boolean, bar boolean) language plpgsql as $$
declare r record;
begin
  for r in select * from refs loop
    update public.profissional set ponto_base = extensions.st_setsrid(extensions.st_makepoint(r.lon, r.lat), 4326) where id = pg_temp.id(111);
    return query select pg_temp.avisado(31), pg_temp.avisado(32), pg_temp.avisado(33);
  end loop;
end $$;
create temp table avisos as select * from pg_temp.avisos();
select is((select count(*)::int from avisos where um <> dois), 0, 'D6 mudar o ponto base não distingue as duas casas pelos avisos');
select ok((select count(*) filter (where um) > 0 and count(*) filter (where not um) > 0 from avisos), 'D7 e há referências dentro e fora do raio');
select ok((select count(*) from avisos where um <> bar) > 0, 'D8 a casa com CNPJ na mesma ponta segue avisando pelo ponto dela');

-- Medida, sem veredito: de 77 pontos base em volta, quantos mudam de lado no raio de 15 km ao sair do ponto da casa para o
-- centro da região. As duas casas são pontas de Planaltina, o pior caso.
select diag(format('raio dos avisos, vaga %s: %s pontos base dentro pelo ponto da casa, %s pelo centro da região, %s em comum',
         v.id, count(*) filter (where e.casa), count(*) filter (where e.centro), count(*) filter (where e.casa and e.centro)))
  from public.vaga v cross join refs r
 cross join lateral (select extensions.st_setsrid(extensions.st_makepoint(r.lon, r.lat), 4326)::extensions.geography as g) x
 cross join lateral (select extensions.st_dwithin(x.g, v.ponto, 15000) as casa, extensions.st_dwithin(x.g, v.ponto_publico, 15000) as centro) e
 where v.id in (pg_temp.id(31), pg_temp.id(32)) group by v.id order by v.id;

-- ── E. Nada muda para a casa ───────────────────────────────────────────────────
select is((select array[t->>'local', t->>'responsavel_local'] from (select pg_temp.linha(1, 31) t) x), array['Rua Sintética 21', 'Pessoa Sintética 21'], 'E1 a casa lê a própria vaga inteira');
select is(pg_temp.linha(2, 31), null, 'E2 e a outra casa não a lê, como antes');
select is(privado.turno_em_json(pg_temp.id(31002), pg_temp.id(1))->'vaga'->>'local', 'Rua Sintética 21', 'E3 a casa vê o endereço até no turno cancelado');
select ok(pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-03-01', '2027-03-10'))::text ~ 'Rua Sintética 21', 'E4 o painel da casa continua com o endereço');

-- ── G. A lista com casas dos dois tipos ────────────────────────────────────────
-- Duas casas com CNPJ perto do centro de Planaltina, a menos de 5 km: quem está no centro lê as duas antes da casa com CPF.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(24), 'Bar Quatro', '95000000000124', 'food_service', 'Rua Sintética 24', 'POINT(-47.6504 -15.6240)', 'Planaltina'),
  (pg_temp.id(25), 'Bar Cinco',  '95000000000125', 'food_service', 'Rua Sintética 25', 'POINT(-47.6504 -15.6020)', 'Planaltina');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(e.n + 10), pg_temp.id(e.n), g.funcao_id, g.inicio_em, g.fim_em, x.endereco, x.ponto, x.regiao_administrativa, 20000, 1,
       true, false, false, 'Pessoa Sintética ' || e.n, 'urgencia', gen_random_uuid(), pg_temp.id(1), g.publicado_em, 'publicada'
  from unnest(array[24, 25]) e(n) join public.estabelecimento x on x.id = pg_temp.id(e.n) join public.vaga g on g.id = pg_temp.id(31);
insert into public.posicao (vaga_id, inicio_em, fim_em, estado) select id, inicio_em, fim_em, 'aberta' from public.vaga where id in (pg_temp.id(34), pg_temp.id(35));

create function pg_temp.lista(conta int, la numeric, lo numeric, resto text default '') returns table (ordem bigint, id uuid, km numeric) language sql as $$
  select i.n, (i.v->>'id')::uuid, (i.v->>'distancia_km')::numeric
    from jsonb_array_elements(pg_temp.como(conta, format('select public.vagas_abertas(latitude => %s, longitude => %s%s)', la, lo, resto))) with ordinality i(v, n) $$;
create function pg_temp.daqui(conta int, resto text default '') returns text language sql as $$
  select string_agg(right(l.id::text, 2), ' ' order by l.ordem) from centro c, pg_temp.lista(conta, (c.ponto->>'latitude')::numeric, (c.ponto->>'longitude')::numeric, resto) l
   where l.id in (pg_temp.id(31), pg_temp.id(32), pg_temp.id(33), pg_temp.id(34), pg_temp.id(35)) $$;
create temp table g as
  select c.conta, r.n, l.* from refs r, (values (11), (12)) c(conta), pg_temp.lista(c.conta, r.lat::numeric, r.lon::numeric, ', limite => 100') l;
select is(pg_temp.daqui(11, ', limite => 100'), '34 35 31 32 33', 'G1 do centro: 0,5 km e 3 km (CNPJ), depois as duas com CPF (5 km) e a de 14 km');
select is((select count(*)::int from g a join g b on b.conta = a.conta and b.n = a.n and b.ordem = a.ordem + 1 where a.conta = 11 and b.km < a.km), 0, 'G2 de 77 pontos, a distância mostrada nunca diminui ao descer a lista');
select is((select count(*)::int from g a join g b on b.conta = a.conta and b.n = a.n and b.ordem = a.ordem + 1 where a.conta = 12 and b.km < a.km), 0, 'G3 nem para quem tem turno confirmado em casa com CPF e lê a distância exata dela');
select is((select count(*)::int from (select n from g where conta = 12 group by n having count(*) <> count(distinct id)) x), 0, 'G4 e a vaga em que ele está confirmado aparece uma vez só');
select is(
  (select string_agg(l.id::text, ' ' order by p.pg, l.ordem) from centro c, generate_series(0, 60, 2) p(pg),
     pg_temp.lista(12, (c.ponto->>'latitude')::numeric, (c.ponto->>'longitude')::numeric, format(', limite => 2, deslocamento => %s', p.pg)) l),
  (select string_agg(l.id::text, ' ' order by l.ordem) from centro c, pg_temp.lista(12, (c.ponto->>'latitude')::numeric, (c.ponto->>'longitude')::numeric, ', limite => 62') l),
  'G5 de duas em duas, as páginas somam a lista inteira, sem repetir nem pular');
select is(pg_temp.daqui(11, ', limite => 100, distancia_max_km => 1'), '34 31 32', 'G6 filtro de 1 km no centro: as duas com CPF entram juntas, pelo centro, e a CNPJ de 3 km não');
select is((select string_agg(right(l.id::text, 2), ' ' order by l.ordem) from pg_temp.lista(11, -15.52, -47.72, ', limite => 100, distancia_max_km => 2') l where l.id in (pg_temp.id(31), pg_temp.id(32), pg_temp.id(33))), '33',
  'G7 filtro de 2 km em cima da casa com CPF: ela não aparece; a CNPJ no mesmo ponto, sim');
select is((select l.km from pg_temp.lista(12, -15.52, -47.72, ', limite => 100, distancia_max_km => 2') l where l.id = pg_temp.id(31)), 0.00, 'G8 para quem está confirmado nela, o filtro usa a distância até a vaga');

select is(pg_temp.como(11, 'select public.vagas_abertas(latitude => -15.6, longitude => -47.6, deslocamento => 10000)'), '[]'::jsonb, 'G8b deslocamento de 10.000: página vazia, sem erro');
select throws_ok($$ select pg_temp.como(11, 'select public.vagas_abertas(latitude => -15.6, longitude => -47.6, deslocamento => 10001)') $$, 'PGRST', null, 'G8c acima disso, recusado');
reset role;
select throws_ok($$ select pg_temp.como(11, 'select public.vagas_abertas(latitude => -15.6, longitude => -47.6, limite => 100, deslocamento => 2147483647)') $$, 'PGRST', null, 'G8d no maior inteiro, recusado, e não um erro do servidor');
reset role;

-- As bordas da página. 45 vagas a mais na casa com CPF: todas no mesmo ponto, o centro. E duas casas com CNPJ longe
-- das outras, a 11 km do ponto (-47.30, -15.30), uma ao norte e outra a leste: na esfera a do leste é a mais perto, no
-- elipsoide é a do norte. O corte da página e a ordem usam a mesma medida.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(61), 'Bar Norte', '95000000000161', 'food_service', 'Rua Sintética 61', 'POINT(-47.30 -15.20)', 'Planaltina'),
  (pg_temp.id(62), 'Bar Leste', '95000000000162', 'food_service', 'Rua Sintética 62', 'POINT(-47.19654 -15.30)', 'Planaltina');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(600 + e.n), x.id, g.funcao_id, g.inicio_em, g.fim_em, x.endereco, x.ponto, x.regiao_administrativa, 20000, 1,
       true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), g.publicado_em, 'publicada'
  from generate_series(1, 47) e(n)
  join public.estabelecimento x on x.id = pg_temp.id(case e.n when 46 then 61 when 47 then 62 else 21 end)
  join public.vaga g on g.id = pg_temp.id(31);
insert into public.posicao (vaga_id, inicio_em, fim_em, estado)
select id, inicio_em, fim_em, 'aberta' from public.vaga where id between pg_temp.id(601) and pg_temp.id(647);
create temp table inteira as
  select l.* from centro c, pg_temp.lista(11, (c.ponto->>'latitude')::numeric, (c.ponto->>'longitude')::numeric, ', limite => 100') l;
create temp table em_paginas as
  select row_number() over (order by p.pg, l.ordem) as ordem, l.id, l.km from centro c, generate_series(0, 60) p(pg),
    pg_temp.lista(11, (c.ponto->>'latitude')::numeric, (c.ponto->>'longitude')::numeric, format(', limite => 1, deslocamento => %s', p.pg)) l;
select ok((select count(*) from inteira where id between pg_temp.id(601) and pg_temp.id(647)) = 47, 'G9 as 47 vagas novas entram na lista');
select is((select string_agg(p.id::text, ' ' order by p.ordem) from em_paginas p), (select string_agg(i.id::text, ' ' order by i.ordem) from inteira i where i.ordem <= 61),
  'G10 de uma em uma, as páginas são a lista inteira: o empate de dezenas de vagas no centro não repete nem pula nenhuma');
select is((select count(*)::int from inteira a join inteira b on b.ordem = a.ordem + 1 where b.km < a.km), 0, 'G11 e a distância mostrada segue sem diminuir');
select is((select string_agg(right(l.id::text, 3), ' ' order by p.pg) from generate_series(0, 1) p(pg), pg_temp.lista(11, -15.30, -47.30, format(', limite => 1, deslocamento => %s', p.pg)) l),
  '647 646', 'G12 com o corte entre as casas do norte e do leste, cada página traz uma: a medida do corte é a da ordem');
delete from public.posicao where vaga_id between pg_temp.id(601) and pg_temp.id(647);
delete from public.vaga where id between pg_temp.id(601) and pg_temp.id(647);

-- ── H. Chamada direta em casa com CPF ──────────────────────────────────────────
update privado.recurso set ligado = true where chave = 'chamada_direta';
-- 41 e 42: as casas com CPF das duas pontas; 43: a CNPJ. Quem é chamado é o profissional 14.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado, origem)
select pg_temp.id(20 + e.n), pg_temp.id(e.n), g.funcao_id, g.inicio_em + interval '9 days', g.fim_em + interval '9 days', x.endereco, x.ponto,
       x.regiao_administrativa, 20000, 1, true, false, false, 'Pessoa Sintética ' || e.n, 'urgencia', gen_random_uuid(),
       pg_temp.id(case when e.n = 22 then 2 else 1 end), g.publicado_em, 'publicada', 'chamada_direta'
  from unnest(array[21, 22, 23]) e(n) join public.estabelecimento x on x.id = pg_temp.id(e.n) join public.vaga g on g.id = pg_temp.id(31);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado) select pg_temp.id(4100 + n), g.id, g.inicio_em, g.fim_em, 'aberta'
  from unnest(array[41, 42, 43]) n join public.vaga g on g.id = pg_temp.id(n);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
select pg_temp.id(500 + n), pg_temp.id(n), pg_temp.id(114), pg_temp.id(n - 20), pg_temp.id(case when n = 42 then 2 else 1 end), '2027-03-02 12:00:00+00', gen_random_uuid()
  from unnest(array[41, 42, 43]) n;
create function pg_temp.chamada(conta int, n int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.detalhe_chamada(%L)', pg_temp.id(500 + n))) $$;
create function pg_temp.faixas() returns table (n bigint, um text, dois text, bar text) language plpgsql as $$
declare r record;
begin
  for r in select * from refs loop
    update public.profissional p set ponto_base = extensions.st_setsrid(extensions.st_makepoint(r.lon, r.lat), 4326) where p.id = pg_temp.id(114);
    return query select r.n, pg_temp.chamada(14, 41)->>'distancia_faixa', pg_temp.chamada(14, 42)->>'distancia_faixa', pg_temp.chamada(14, 43)->>'distancia_faixa';
  end loop;
end $$;
create temp table h as select * from pg_temp.faixas();
select is((select count(*)::int from h where um is distinct from dois), 0, 'H1 antes do aceite, a faixa das duas casas com CPF é a mesma de qualquer ponto base');
select ok((select count(distinct um) from h) = 3, 'H2 e passa pelas três faixas');
select ok((select count(*) from h where um <> bar) > 0, 'H3 a casa com CNPJ na mesma ponta usa o ponto dela');
select ok(not (pg_temp.chamada(14, 41) ?| array['local', 'ponto', 'responsavel_local']), 'H4 antes do aceite, sem endereço, ponto nem quem recebe');
update public.profissional set ponto_base = 'POINT(-47.72 -15.52)' where id = pg_temp.id(114);
select is(pg_temp.chamada(14, 41)->>'distancia_faixa', 'de_5_a_15_km', 'H5 em cima da casa com CPF, a faixa é a do centro');
update public.chamada set estado = 'aceita', respondida_em = privado.agora() where id = pg_temp.id(541);
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.id(114), confirmado_em = privado.agora() where id = pg_temp.id(4141);
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(41001), pg_temp.id(4141), 20000);
create function pg_temp.de_novo() returns jsonb language sql as
  $$ select pg_temp.como(14, format('select public.responder_chamada(%L, ''aceitar'')', pg_temp.id(541))) $$;
create temp table h2 as select pg_temp.chamada(14, 41) d, pg_temp.de_novo() r, pg_temp.chamada(1, 41) casa;
select is((select array[d->>'local', d->>'responsavel_local', r->>'local', r->>'responsavel_local'] from h2), array['Rua Sintética 21', 'Pessoa Sintética 21', 'Rua Sintética 21', 'Pessoa Sintética 21'], 'H6 confirmado: endereço e quem recebe no detalhe e na resposta');
select is((select array[d->'ponto', r->'ponto'] from h2), array_fill('{"latitude": -15.520000, "longitude": -47.720000}'::jsonb, array[2]), 'H7 e o ponto da vaga');
select is((select d->>'distancia_faixa' from h2), 'ate_5_km', 'H8 e a faixa até a vaga');
update public.posicao set estado = 'cancelada' where id = pg_temp.id(4141);
create temp table h3 as select pg_temp.chamada(14, 41) d, pg_temp.de_novo() r, pg_temp.chamada(1, 41) casa;
select is((select array[d->>'local', d->>'responsavel_local', r->>'local', r->>'responsavel_local'] from h3),
  array['Endereço após a confirmação', 'Informado após a confirmação', 'Endereço após a confirmação', 'Informado após a confirmação'], 'H9 cancelado: nem o detalhe nem a resposta repetida trazem o endereço');
select is((select array[d->'ponto', r->'ponto'] from h3), (select array[ponto, ponto] from centro), 'H10 e o ponto volta a ser o centro');
select is((select casa->>'local' from h3), 'Rua Sintética 21', 'H11 a casa continua lendo o endereço');

-- ── I. O documento da casa muda de tipo ────────────────────────────────────────
update public.estabelecimento set documento = '95000000024' where id = pg_temp.id(24);
select is((select (mostra_endereco, privado.ponto_em_json(ponto_publico))::text from public.vaga where id = pg_temp.id(34)), (select (false, ponto)::text from centro), 'I1 de CNPJ para CPF: a vaga já publicada passa ao centro da região');
select is(pg_temp.detalhe(11, 34)->>'local', 'Endereço após a confirmação', 'I2 e o endereço some do detalhe');
update public.estabelecimento set documento = '95000000000124' where id = pg_temp.id(24);
select is(pg_temp.detalhe(11, 34)->>'local', 'Rua Sintética 24', 'I3 de volta a CNPJ, o endereço volta');

-- ── F. Documento, centros e privilégios ────────────────────────────────────────
select ok(not privado.casa_mostra_endereco(pg_temp.id(21)) and privado.casa_mostra_endereco(pg_temp.id(23)), 'F1 só o documento de 14 caracteres mostra o endereço');
select ok(not privado.casa_mostra_endereco(pg_temp.id(99)), 'F2 casa que não existe: não mostra');
select is((select count(*)::int from public.regiao_administrativa r left join privado.centro_da_regiao c on c.regiao_id = r.id where r.ativo and c.ponto is null), 0, 'F3 toda região ativa tem centro');
update public.vaga set ponto = 'POINT(-47.60 -15.60)', ponto_publico = 'POINT(-47.60 -15.60)' where id in (pg_temp.id(31), pg_temp.id(33));
select is((select privado.ponto_em_json(ponto_publico) from public.vaga where id = pg_temp.id(31)), (select ponto from centro), 'F4 gravar o ponto público à mão não vale: na casa com CPF fica o centro');
select is((select ponto_publico::text from public.vaga where id = pg_temp.id(33)), (select ponto::text from public.vaga where id = pg_temp.id(33)), 'F5 e na casa com CNPJ ele acompanha o ponto');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname in ('casa_mostra_endereco', 'turno_confirmado_na_vaga', 'ponto_publico', 'vaga_na_lista', 'refazer_ponto_publico_da_casa', 'local_da_vaga', 'ponto_da_vaga', 'responsavel_da_vaga', 'distancia_da_vaga_km')
              and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))), 0, 'F6 os auxiliares não são chamáveis pela API');
select ok(has_function_privilege('authenticated', 'privado.tenho_turno_confirmado_na_vaga(uuid)', 'execute')
      and not has_function_privilege('anon', 'privado.tenho_turno_confirmado_na_vaga(uuid)', 'execute'), 'F7 só a da política, que responde sobre a própria sessão');
select ok(not has_table_privilege('authenticated', 'privado.centro_da_regiao', 'select') and (select relrowsecurity from pg_class where oid = 'privado.centro_da_regiao'::regclass), 'F8 a tabela de centros é fechada, com RLS');
select is((select count(*)::int from public.estabelecimento e left join public.regiao_administrativa r on r.nome = e.regiao_administrativa
            where length(e.documento) is distinct from 14 and r.id is null), 0, 'F10 nenhuma casa sem CNPJ está em região fora do catálogo');
select throws_ok($$ update public.estabelecimento set regiao_administrativa = 'Região Inventada' where id = pg_temp.id(21) $$, '23503', null, 'F11 e o banco não aceita região fora do catálogo');
insert into public.regiao_administrativa (id, numero, nome) values (950, 'DCCCCL', 'Região Sem Centro');
select throws_ok($$ update public.vaga set regiao_administrativa = 'Região Sem Centro' where id = pg_temp.id(31) $$, 'PGRST', null, 'F12 região sem centro: a vaga da casa com CPF é recusada, e o ponto dela não vira reserva');
select lives_ok($$ update public.vaga set regiao_administrativa = 'Região Sem Centro' where id = pg_temp.id(33) $$, 'F13 a casa com CNPJ não depende do centro');
select throws_ok($$ update privado.centro_da_regiao set fonte = 'outra' where regiao_id = 1 $$, '23514', null, 'F9 a fonte do centro é uma das duas conhecidas');

select * from finish();
rollback;
