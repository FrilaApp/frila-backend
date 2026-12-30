-- 960_ponto_sai_com_o_endereco.sql
--
-- A vaga que perde o endereço por exclusão de conta perde junto o ponto no mapa (20261224210000).
--   21  casa com CPF, uma pessoa só (1)         22  casa com CNPJ, uma pessoa só (2)
--   31 e 41  sem turno       32 e 42  turno com presença verificada       33  no ar quando a conta é excluída
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-960';
select plan(17);
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c960-' || n || '@frila.test', now(), now(), false, false
  from unnest(array[1, 2, 11]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c960-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(21), 'Casa 960 CPF',  '96000000021',    'evento',       'Rua Sintética 21', 'POINT(-47.72 -15.52)', 'Planaltina'),
  (pg_temp.id(22), 'Casa 960 CNPJ', '96000000000122', 'food_service', 'Rua Sintética 22', 'POINT(-47.52 -15.67)', 'Planaltina');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from generate_series(1, 2) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.65 -15.62)');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), e.id, (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours', e.endereco, e.ponto,
       'Planaltina', 15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(v.casa), v.ini - interval '3 days', v.estado::public.estado_vaga
  from (values (31, 1, '2026-12-20 21:00:00+00'::timestamptz, 'encerrada'), (32, 1, '2026-12-21 21:00:00+00', 'encerrada'), (33, 1, '2027-01-14 21:00:00+00', 'publicada'),
               (41, 2, '2026-12-20 21:00:00+00', 'encerrada'), (42, 2, '2026-12-22 21:00:00+00', 'encerrada')) v (n, casa, ini, estado)
  join public.estabelecimento e on e.id = pg_temp.id(20 + v.casa);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(g.n * 10), v.id, v.inicio_em, v.fim_em, g.estado::public.estado_posicao, case when g.estado = 'cumprida' then pg_temp.id(111) end, case when g.estado = 'cumprida' then v.publicado_em end
  from (values (31, 'cancelada'), (32, 'cumprida'), (33, 'aberta'), (41, 'cancelada'), (42, 'cumprida')) g (n, estado) join public.vaga v on v.id = pg_temp.id(g.n);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em)
select pg_temp.id(p.n * 100), pg_temp.id(p.n * 10), 15000, 'verificado', v.inicio_em, 'geolocalizado', 20, v.fim_em
  from unnest(array[32, 42]) p(n) join public.vaga v on v.id = pg_temp.id(p.n);

create function pg_temp.sem_ponto(n int) returns boolean language sql as
  $$ select ponto operator(extensions.=) privado.ponto_expurgado() from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.local(n int) returns text language sql as $$ select local from public.vaga where id = pg_temp.id(n) $$;

-- O ponto público só existe a partir de 20261224100000. Lido por EXECUTE, o teste serve ao banco com e sem ele.
create function pg_temp.tem_publico() returns boolean language sql as
  $$ select exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vaga' and column_name = 'ponto_publico') $$;
create function pg_temp.publico_e(n int, qual text) returns boolean language plpgsql as $$
declare r boolean;
begin
  if not pg_temp.tem_publico() then return true; end if;
  execute format('select v.ponto_publico operator(extensions.=) %s from public.vaga v where v.id = %L',
    case qual when 'neutro' then 'privado.ponto_expurgado()'
              else '(select c.ponto from privado.centro_da_regiao c join public.regiao_administrativa r on r.id = c.regiao_id where r.nome = ''Planaltina'')' end,
    pg_temp.id(n)) into r;
  return r;
end $$;

select ok(not (pg_temp.sem_ponto(31) or pg_temp.sem_ponto(32) or pg_temp.sem_ponto(33) or pg_temp.sem_ponto(41) or pg_temp.sem_ponto(42)), 'partida: todas as vagas têm o ponto da casa');

-- ── A. Na hora da exclusão: a vaga no ar ───────────────────────────────────────
select lives_ok($$ select privado.excluir_conta(pg_temp.id(1)); select privado.excluir_conta(pg_temp.id(2)) $$, 'A1 as duas contas são excluídas');
select is(pg_temp.local(33), '[removido por exclusão de conta]', 'A2 a vaga que estava no ar perde o endereço');
select ok(pg_temp.sem_ponto(33), 'A3 e o ponto no mapa');
select ok(pg_temp.publico_e(33, 'centro'), 'A4 o ponto público da casa com CPF continua sendo o centro da região');

-- ── B. Quinze dias depois: as vagas antigas ────────────────────────────────────
select set_config('frila.agora', '2027-01-27 12:00:00+00', true);
select lives_ok('select privado.limpar_contas_anonimizadas(15)', 'B1 a rotina diária roda');
select is(pg_temp.local(31) || pg_temp.local(41), repeat('[removido por exclusão de conta]', 2), 'B2 as vagas sem turno perdem o endereço');
select ok(pg_temp.sem_ponto(31), 'B3 e o ponto, na casa com CPF');
select ok(pg_temp.sem_ponto(41), 'B4 e na casa com CNPJ');
select ok(pg_temp.publico_e(41, 'neutro'), 'B5 na casa com CNPJ, o ponto público também');
select is(pg_temp.local(32) || ' ' || pg_temp.local(42), 'Rua Sintética 21 Rua Sintética 22', 'B6 a vaga com presença verificada mantém o endereço');
select ok(not (pg_temp.sem_ponto(32) or pg_temp.sem_ponto(42)), 'B7 e o ponto');

-- ── C. Ninguém devolve o ponto ─────────────────────────────────────────────────
update public.vaga set ponto = 'POINT(-47.72 -15.52)' where id = pg_temp.id(31);
select ok(pg_temp.sem_ponto(31), 'C1 gravar o ponto de novo numa vaga sem endereço não o traz de volta');
select ok(not has_function_privilege('authenticated', 'privado.ponto_sai_com_o_endereco()', 'execute'), 'C2 a função não é executável pelo app');

-- ── D. A regra não depende da coluna ponto_publico ─────────────────────────────
drop trigger if exists vaga_ponto_publico on public.vaga;
alter table public.vaga drop column if exists ponto_publico cascade;
update public.vaga set ponto = 'POINT(-47.72 -15.52)' where id = pg_temp.id(32);
select ok(not pg_temp.sem_ponto(32), 'D1 sem a coluna, a vaga com endereço aceita o ponto dela');
select lives_ok($$ update public.vaga set local = '[removido por exclusão de conta]' where id = pg_temp.id(32) $$, 'D2 e a troca do endereço funciona');
select ok(pg_temp.sem_ponto(32), 'D3 e leva o ponto junto');

select * from finish();
rollback;
