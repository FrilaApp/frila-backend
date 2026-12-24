-- 988_painel_cartao_uma_vez_por_pessoa.sql
--
-- O painel da casa monta o cartão de cada pessoa uma vez por chamada, com a mesma resposta de antes (20261225110000).
--   Casa 21, conta 1. Profissionais: 11 em três lugares; 12 com a conta excluída; 13 com a conta suspensa; 14 bloqueada pela casa; 15 que bloqueou a
--   casa; 16 com falta e avaliação; 17 só fora do período.   Casa 22, conta 2: vaga sem ninguém.   Casa 23, conta 3: sem vaga.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-988';
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
select plan(19);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || chr(65 + n), 'c988-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3, 11, 12, 13, 14, 15, 16, 17]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa 988 ' || n, '9880000000012' || n, 'food_service', 'Rua Sintética 988', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from generate_series(1, 3) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from generate_series(1, 3) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, cursos) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética', array['Curso sintético'] from generate_series(11, 17) n;
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + n), f.id from generate_series(11, 17) n, (select id from public.funcao where nome in ('garçom', 'bartender')) f;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(casa), (select id from public.funcao where nome = 'garçom'), ini::timestamptz, ini::timestamptz + interval '5 hours', 'Rua Sintética 988', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 3, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(dono), ini::timestamptz - interval '5 days', estado::public.estado_vaga
  from (values (31, 21, 1, '2027-01-05 21:00+00', 'encerrada'), (32, 21, 1, '2027-01-06 21:00+00', 'encerrada'), (33, 21, 1, '2027-01-07 21:00+00', 'encerrada'), (34, 21, 1, '2026-11-01 21:00+00', 'encerrada'),
               (35, 22, 2, '2027-01-12 21:00+00', 'publicada')) v(n, casa, dono, ini, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, falta, profissional_id, confirmado_em)
select pg_temp.id(x.n), g.id, g.inicio_em, g.fim_em, x.estado::public.estado_posicao, x.falta, pg_temp.id(100 + x.prof), g.publicado_em
  from (values (401, 31, 11, 'cumprida', false), (402, 32, 11, 'cumprida', false), (403, 33, 11, 'cancelada', false), (404, 31, 12, 'cumprida', false), (405, 31, 13, 'cumprida', false), (406, 32, 14, 'cumprida', false),
               (407, 32, 15, 'cumprida', false), (408, 33, 16, 'cancelada', true), (409, 34, 17, 'cumprida', false)) x(n, vaga, prof, estado, falta) join public.vaga g on g.id = pg_temp.id(x.vaga);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(410 + n), g.id, g.inicio_em, g.fim_em from generate_series(1, 2) n, public.vaga g where g.id = pg_temp.id(35);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(5000 + n), pg_temp.id(n), 15000, 'verificado', p.inicio_em, 'geolocalizado', 20 from generate_series(401, 409) n join public.posicao p on p.id = pg_temp.id(n) where p.estado = 'cumprida';
insert into public.ocorrencia (tipo, posicao_id, usuario_id, autor_id, motivo) values ('cancelamento', pg_temp.id(403), pg_temp.id(11), pg_temp.id(11), 'Motivo sintético'), ('cancelamento', pg_temp.id(408), pg_temp.id(16), pg_temp.id(16), 'Problema de saúde: sintético');
insert into public.bloqueio (autor_id, bloqueado_id) values (pg_temp.id(1), pg_temp.id(14)), (pg_temp.id(15), pg_temp.id(1));
select privado.excluir_conta(pg_temp.id(12));
update public.usuario set estado = 'suspensa' where id = pg_temp.id(13);
update public.profissional set aval_total = 4, aval_positivas = 3 where id = pg_temp.id(116);
-- A mesma função, com a montagem direta a cada lugar: o painel de antes.
do $$ declare v text := pg_get_functiondef('public.painel_estabelecimento(uuid,timestamptz,timestamptz)'::regprocedure); begin
  v := replace(v, 'x.id::text, privado.cartao_basico_profissional(x.id)', 'x.id::text, null::jsonb');
  execute replace(replace(v, 'coalesce(v_cartoes -> p.profissional_id::text, privado.cartao_basico_profissional(p.profissional_id))', 'privado.cartao_basico_profissional(p.profissional_id)'),
                  'FUNCTION public.painel_estabelecimento', 'FUNCTION pg_temp.painel_estabelecimento');
end $$;
grant execute on function pg_temp.painel_estabelecimento(uuid, timestamptz, timestamptz) to authenticated;
create function pg_temp.le(esquema text, casa int, de timestamptz default '2027-01-01', ate timestamptz default '2027-02-01') returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(casa - 20), 'role', 'authenticated')::text, true);
  execute format('select %s.painel_estabelecimento(%L, %L, %L)::text', esquema, pg_temp.id(casa), de, ate) into r;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
create function pg_temp.cartao(prof int) returns jsonb language sql as
  $$ select p -> 'profissional' from jsonb_array_elements(pg_temp.le('public', 21)::jsonb -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p where p -> 'profissional' ->> 'id' = pg_temp.id(100 + prof)::text limit 1 $$;

-- ── A. A resposta é a mesma, letra por letra ───────────────────────────────────
select ok(pg_get_functiondef('pg_temp.painel_estabelecimento(uuid,timestamptz,timestamptz)'::regprocedure) !~ 'v_cartoes ->|cartao_basico_profissional\(x\.id\)', 'A1 (a função de comparação monta o cartão a cada lugar)');
select is((select count(*)::int from jsonb_array_elements(pg_temp.le('public', 21)::jsonb -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p where jsonb_typeof(p -> 'profissional') = 'object'), 8, 'A2 (oito lugares com pessoa no período)');
select is(pg_temp.le('public', 21), pg_temp.le('pg_temp', 21), 'A3 com lugares repetidos, conta excluída, suspensa, bloqueio dos dois lados, falta e avaliação, a resposta é idêntica');
select is(pg_temp.le('public', 21, '2026-10-01', '2027-02-01'), pg_temp.le('pg_temp', 21, '2026-10-01', '2027-02-01'), 'A4 num período maior também');
select is(pg_temp.le('public', 22), pg_temp.le('pg_temp', 22), 'A5 na casa com vaga e sem ninguém também');
select is((select count(*)::int from jsonb_array_elements(pg_temp.le('public', 22)::jsonb -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p where p -> 'profissional' = 'null'::jsonb), 2, 'A6 e os lugares vazios seguem com a pessoa nula');
select is(pg_temp.le('public', 23), pg_temp.le('pg_temp', 23), 'A7 na casa sem vaga também');
select is(pg_temp.cartao(11) ->> 'nome', 'Pessoa Sintética L', 'A8 quem trabalhou na casa aparece com o nome completo');
select is(pg_temp.cartao(12) ->> 'nome', 'Conta encerrada', 'A9 a conta excluída, como Conta encerrada');
select is((select count(*)::int from unnest(array[13, 14, 15]) n where pg_temp.cartao(n) ->> 'nome' = 'Pessoa Sintética ' || chr(65 + n)), 3, 'A10 a suspensa e as duas do bloqueio, como antes');
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.cartao(16)) k), array['funcoes', 'id', 'nome', 'reputacao', 'tipo'], 'A11 e o cartão tem só os cinco campos');
-- Quem está no painel já trabalhou na casa e tem o nome completo liberado. Sem a liberação, o nome curto passa igual.
create or replace function privado.leitor_ve_nome_completo(p_profissional uuid, p_leitor uuid) returns boolean language sql stable security definer set search_path to '' as $$ select false $$;
select is(pg_temp.cartao(11) ->> 'nome', 'Pessoa L.', 'A12 sem o nome completo liberado, sai o nome curto');
select is(pg_temp.le('public', 21), pg_temp.le('pg_temp', 21), 'A13 e a resposta também é idêntica');

-- ── B. Uma vez por pessoa ──────────────────────────────────────────────────────
create temp sequence montagens;
grant usage on sequence montagens to public;
alter function privado.cartao_basico_profissional(uuid) rename to cartao_basico_de_verdade;
create function privado.cartao_basico_profissional(p_profissional uuid) returns jsonb language plpgsql volatile security definer set search_path to '' as $$
begin perform nextval('pg_temp.montagens'); return privado.cartao_basico_de_verdade(p_profissional); end $$;
create function pg_temp.conta(esquema text, casa int, de timestamptz default '2027-01-01') returns bigint language plpgsql as $$
begin perform setval('pg_temp.montagens', 1, false); perform pg_temp.le(esquema, casa, de); return nextval('pg_temp.montagens') - 1; end $$;
select is(pg_temp.conta('pg_temp', 21), 8::bigint, 'B1 antes, um cartão por lugar');
select is(pg_temp.conta('public', 21), 6::bigint, 'B2 agora, um por pessoa');
select is(pg_temp.conta('public', 21, '2026-10-01'), 7::bigint, 'B3 só das pessoas do período pedido');
select is(pg_temp.conta('public', 22), 0::bigint, 'B4 e nenhum na casa sem ninguém');

-- ── C. Quem é confirmado enquanto os cartões são montados ──────────────────────
create or replace function privado.cartao_basico_profissional(p_profissional uuid) returns jsonb language plpgsql volatile security definer set search_path to '' as $$
begin
  update public.posicao set estado = 'confirmada', profissional_id = '98800000-0000-4000-8000-000000000117', confirmado_em = privado.agora() where id = '98800000-0000-4000-8000-000000000411' and estado = 'aberta';
  return privado.cartao_basico_de_verdade(p_profissional);
end $$;
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.id(111), confirmado_em = privado.agora() where id = pg_temp.id(412);
create temp table corrida as select p from jsonb_array_elements(pg_temp.le('public', 22)::jsonb -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p;
select is((select p ->> 'estado' from corrida where p ->> 'id' = pg_temp.id(411)::text), 'confirmada', 'C1 (a pessoa entrou depois de os cartões ficarem prontos)');
select is((select p -> 'profissional' ->> 'id' from corrida where p ->> 'id' = pg_temp.id(411)::text), pg_temp.id(117)::text, 'C2 e o lugar dela sai com o cartão, montado na hora');
select * from finish();
rollback;
