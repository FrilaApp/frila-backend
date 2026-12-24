-- 952_casa_sem_metros_do_checkin.sql
--
-- Contrato 0.2.132: os metros entre o profissional e o local, na chegada e na saída, são só dele. A casa sabe se a presença
-- está confirmada e como, sem o número.
--   A  o profissional continua a receber os metros do próprio turno
--   B  a casa recebe o campo nulo em meus_turnos, na exportação e ao confirmar a chegada
--   C  ninguém lê os metros direto da tabela; o resto da linha continua legível
--   D  o servidor continua guardando os metros
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste';
select set_config('frila.agora', '2027-01-11 21:30:00+00', true);
select plan(19);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c952-' || n || '@frila.test',
       now(), '{"provider":"email"}', '{}', now(), now(), false, false from unnest(array[1, 11]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta ' || n,
       'c952-' || n || '@frila.test', '1990-01-01', '2026-09-22', now() from unnest(array[1, 11]) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.88 -15.77)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.id(21), 'Bar 952', '95200000000121', 'food_service', 'Rua Sintética 952', 'POINT(-47.88 -15.77)');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
values (pg_temp.id(22), pg_temp.id(21), (select id from public.funcao order by nome limit 1), '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00',
        'Rua Sintética 952', 'POINT(-47.88 -15.77)', 15000, 1, false, false, false, 'Gerente', 'urgencia', gen_random_uuid(), pg_temp.id(1),
        '2027-01-10 12:00:00+00', 'publicada');
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
values (pg_temp.id(23), pg_temp.id(22), 'confirmada', pg_temp.id(111), '2027-01-10 13:00:00+00', '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, checkin_em, checkin_recebido_em, checkin_tipo, checkin_distancia_m,
                          checkout_em, checkout_recebido_em, checkout_distancia_m)
values (pg_temp.id(24), pg_temp.id(23), 15000, '2027-01-11 21:05:00+00', '2027-01-11 21:05:00+00', 'manual', 4321,
        '2027-01-11 21:20:00+00', '2027-01-11 21:20:00+00', 8765);

create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute sql into r;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
create temp table lido as
  select pg_temp.como(11, $$ select public.meus_turnos() $$)->0 as dele,
         pg_temp.como(1, format('select public.meus_turnos(estabelecimento_id => %L)', pg_temp.id(21)))->0 as da_casa;

-- ── A. O profissional ──────────────────────────────────────────────────────────
select is((select dele->'checkin_distancia_m' from lido), '4321'::jsonb, 'A1 o profissional vê os metros da própria chegada');
select is((select dele->'checkout_distancia_m' from lido), '8765'::jsonb, 'A2 e os da saída');
select is(privado.turno_em_json(pg_temp.id(24), pg_temp.id(11))->'checkin_distancia_m', '4321'::jsonb, 'A3 a exportação dele também');

-- ── B. A casa ──────────────────────────────────────────────────────────────────
select is((select da_casa->>'id' from lido), pg_temp.id(24)::text, 'B1 a casa lê o turno');
select ok((select da_casa ? 'checkin_distancia_m' and da_casa ? 'checkout_distancia_m' from lido), 'B2 os dois campos continuam na resposta: app instalado não quebra');
select is((select array[da_casa->'checkin_distancia_m', da_casa->'checkout_distancia_m'] from lido), array['null', 'null']::jsonb[], 'B3 e vêm nulos');
select is((select da_casa->>'checkin_tipo' || '|' || (da_casa->>'verificacao') from lido), 'manual|pendente', 'B4 a casa segue sabendo como está a presença');
select is(privado.turno_em_json(pg_temp.id(24), pg_temp.id(1))->'checkin_distancia_m', 'null'::jsonb, 'B5 a exportação da casa não leva os metros');
create temp table confirma as select pg_temp.como(1, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(24))) as r;
select is((select r->>'verificacao' from confirma), 'verificado', 'B6 a casa confirma a chegada');
select ok((select r ? 'distancia_m' and r->'distancia_m' = 'null'::jsonb from confirma), 'B7 e a resposta traz distancia_m nula');
select is((select count(*)::int from lido, confirma where da_casa::text || r::text ~ '4321|8765'), 0, 'B8 o número não aparece em nenhum outro campo');
-- Confirmar de novo passa por outro ramo da função, o da presença já confirmada.
create temp table repete as select pg_temp.como(1, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(24))) as r;
select ok((select r ? 'distancia_m' and r->'distancia_m' = 'null'::jsonb and r::text !~ '4321|8765' from repete), 'B9 confirmar de novo também traz distancia_m nula');
select is((select r.r from repete r), (select c.r from confirma c), 'B10 e a mesma resposta da primeira vez');

-- ── C. A tabela ────────────────────────────────────────────────────────────────
select throws_ok(format($$ select pg_temp.como(1, 'select to_jsonb(t.checkin_distancia_m) from public.turno t where t.id = ''%s''') $$, pg_temp.id(24)), '42501', null, 'C1 a casa não lê a coluna da chegada');
reset role;
select is((select array_agg(column_name::text order by column_name) from information_schema.columns c
            where c.table_schema = 'public' and c.table_name = 'turno'
              and not has_column_privilege('authenticated', 'public.turno', c.column_name, 'select')),
  array['checkin_distancia_m', 'checkout_distancia_m'], 'C2 só as duas colunas de metros ficam fechadas');
select is(pg_temp.como(1, format('select to_jsonb(t.verificacao) from public.turno t where t.id = %L', pg_temp.id(24))), '"verificado"'::jsonb, 'C3 o resto da linha continua legível pela casa');
select ok(not has_table_privilege('anon', 'public.turno', 'select'), 'C4 anon segue sem ler a tabela');

-- ── D. O que fica guardado ─────────────────────────────────────────────────────
select is((select (checkin_distancia_m, checkout_distancia_m)::text from public.turno where id = pg_temp.id(24)), '(4321,8765)', 'D1 o servidor continua guardando os metros');
select is(privado.turno_em_json(pg_temp.id(24), pg_temp.id(11))->'checkin_distancia_m', '4321'::jsonb, 'D2 e, confirmada a presença, o profissional ainda os vê');

select * from finish();
rollback;
