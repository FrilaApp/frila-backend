-- 983_marca_de_sessao_sai_com_a_sessao.sql
--
-- A marca de sessão confirmada sai na rotina diária depois que a sessão acaba (20261224292000; Jurídico, 24/12/2026, G4).
--   11  sessão viva      12  sessão que acabou      13  sessão que acabou, conta com guarda pedida por autoridade
--   14  sessão que acabou, conta com guarda que já venceu
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
select plan(11);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.marcas() returns text language sql as
  $$ select string_agg(right(session_id::text, 2), ',' order by session_id) from privado.sessoes_verificadas where usuario_id::text like '98300000-%' $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c983-' || n || '@frila.test', now(), now(), false, false from generate_series(11, 14) n;
insert into auth.sessions (id, user_id, created_at, updated_at) select pg_temp.id(20 + n), pg_temp.id(n), privado.agora(), privado.agora() from generate_series(11, 14) n;
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em) select pg_temp.id(20 + n), pg_temp.id(n), privado.agora() - interval '1 minute' from generate_series(11, 14) n;
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia) values
  (pg_temp.id(13), privado.agora() - interval '1 day', privado.agora() + interval '30 days', 'Ordem sintética 983'),
  (pg_temp.id(14), privado.agora() - interval '30 days', privado.agora(), 'Ordem sintética 983');

select is(privado.apagar_marcas_de_sessao_encerrada(), 0, '1 com as sessões abertas, nada sai');
select is(pg_temp.marcas(), '31,32,33,34', '2 e as quatro marcas continuam');
delete from auth.sessions where id in (pg_temp.id(32), pg_temp.id(33), pg_temp.id(34));
select is(privado.apagar_marcas_de_sessao_encerrada(1), 1, '3 o limite da rodada vale');
select is((select privado.executar_retencao_diaria() ->> 'marcas_de_sessao_encerrada'), '1', '4 a rotina diária apaga a outra');
select is(pg_temp.marcas(), '31,33', '5 fica a da sessão viva e a da conta com guarda em vigor');
select set_config('frila.agora', '2027-02-11 12:00:00+00', true);
select is(privado.apagar_marcas_de_sessao_encerrada(), 1, '6 vencida a guarda, a marca sai');
select is(pg_temp.marcas(), '31', '7 e a da sessão viva continua');
select is((select count(*)::int from auth.sessions where id = pg_temp.id(31)), 1, '8 nenhuma sessão é encerrada por esta rotina');

-- Sem enxergar as sessões ou a guarda, a rotina apagaria o que não deve.
alter table privado.registro_acesso_guarda rename to guarda_fora;
select throws_ok('select privado.apagar_marcas_de_sessao_encerrada()', '42501', 'sem_acesso_as_sessoes', '9 sem ver a guarda, falha em vez de apagar');
alter table privado.guarda_fora rename to registro_acesso_guarda;
select is(pg_temp.marcas(), '31', '10 e a marca continua');
select ok(not has_function_privilege('authenticated', 'privado.apagar_marcas_de_sessao_encerrada(integer)', 'execute')
  and not has_function_privilege('anon', 'privado.apagar_marcas_de_sessao_encerrada(integer)', 'execute'), '11 ninguém do app executa');

select * from finish();
rollback;
