-- 979_documento_de_teste.sql
--
-- Documento reservado para teste (20261225160000): só a família de noves que não passa na validação, e só quando a equipe põe a
-- linha na tabela. Nenhum número que passe no dígito aparece aqui.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-02-10 12:35:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-979t';
select plan(19);

create function pg_temp.conta(n integer) returns uuid language sql immutable as
  $$ select ('e979b000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.conta(n), 'authenticated', 'authenticated',
       'teste979-' || n || '@example.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from generate_series(1, 6) n;
-- A chamada como o app: devolve 200 ou o status da recusa.
create function pg_temp.status(n integer, comando text) returns text language plpgsql as $$
declare msg text; det text; r text;
begin
  perform set_config('response.status', '', true);
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.conta(n), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute comando;
    r := coalesce(nullif(current_setting('response.status', true), ''), '200');
    reset role;
    return r;
  exception when others then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    reset role;
    if msg !~ '^\s*\{' then return sqlstate; end if;
    return det::jsonb ->> 'status';
  end;
end $$;
create function pg_temp.conta_nova(n integer, perfil text, doc text) returns text language sql as $$
  select pg_temp.status(n, format('select public.criar_conta(%L, ''Pessoa Inventada'', null, ''1990-01-01'', ''2026-12-16'', null, %L)', perfil, doc)) $$;
create function pg_temp.casa(n integer, doc text) returns text language sql as $$
  select pg_temp.status(n, format('select public.cadastrar_estabelecimento(''Casa Inventada'', %L, ''food_service'', ''Endereço inventado'', ''{"latitude":-15.78,"longitude":-47.88}'')', doc)) $$;

select is((select count(*)::int from privado.documento_de_teste), 0, 'a tabela nasce vazia');
select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r
    where has_table_privilege(r, 'privado.documento_de_teste', 'select') or has_table_privilege(r, 'privado.documento_de_teste', 'insert')
       or has_function_privilege(r, 'privado.documento_aceito(text)', 'execute')), 'nem o app nem o serviço leem, escrevem ou perguntam');

select throws_ok($$ insert into privado.documento_de_teste (documento) values ('NAOEUMNUMERO') $$, '23514', null, 'fora da família não entra');
select throws_ok($$ insert into privado.documento_de_teste (documento) values ('00000000000') $$, '23514', null, 'nem outro número que também não valida');
-- A segunda metade da restrição, com a validação SIMULADA: o que passasse na validação não entraria.
create temp table validador as select pg_get_functiondef('privado.documento_valido(text)'::regprocedure) as d;
create or replace function privado.documento_valido(doc text) returns boolean language sql immutable set search_path = '' as 'select true';
select throws_ok($$ insert into privado.documento_de_teste (documento) values ('99999999900') $$, '23514', null, 'da família, mas válido: não entra');
do $$ begin execute (select d from validador); end $$;

select is(pg_temp.conta_nova(1, 'profissional', '99999999900'), '422', 'sem a linha, o número da família é recusado no cadastro');
select is(privado.resolver_login_por_documento('99999999900', repeat('a', 64)) ->> 'status', '422', 'e na entrada');
insert into privado.documento_de_teste (documento) values ('99999999900'), ('99999999902'), ('99999999999900');
select vault.create_secret('chave-inventada-979t', 'documento_pepper');

select is(pg_temp.conta_nova(1, 'profissional', '99999999900'), '200', 'com a linha, o cadastro aceita');
select is(privado.resolver_login_por_documento('99999999900', repeat('b', 64)) ->> 'status', '200', 'a entrada aceita');
select is(privado.conta_do_documento('99999999900', 'profissional'), pg_temp.conta(1), 'o suporte acha a conta');
select is(pg_temp.conta_nova(2, 'profissional', null) || ' ' || pg_temp.status(2, 'select public.informar_documento(''99999999902'')'), '200 200', 'informar depois aceita');
select is(pg_temp.conta_nova(3, 'contratante', null) || ' ' || pg_temp.casa(3, '99999999999900'), '200 200', 'a casa aceita o CNPJ reservado');
select is(pg_temp.conta_nova(4, 'contratante', null) || ' ' || pg_temp.casa(4, '99999999999901'), '200 422', 'e recusa o da família que não está na tabela');
select is(pg_temp.conta_nova(5, 'profissional', '99999999901'), '422', 'um número da família fora da tabela segue recusado');

delete from privado.alerta_emitido where codigo = 'documento_de_teste_no_banco';
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'documento_de_teste_no_banco' and ultimo_em = privado.agora()), 1, 'havendo linha, o vigia avisa');
select is((select (message ->> 'valor')::int from pgmq.q_email where message ->> 'codigo' = 'documento_de_teste_no_banco' order by msg_id desc limit 1), 3, 'com a contagem');
delete from privado.documento_de_teste;
delete from privado.alerta_emitido where codigo = 'documento_de_teste_no_banco';
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'documento_de_teste_no_banco'), 0, 'sem linha, não avisa');
select is(privado.documento_aceito('99999999900'), false, 'sem a linha, volta a ser recusado');

select is_empty(
  $$ select p.oid::regprocedure::text from pg_proc p where p.prosrc ~* '(insert\s+into|update|copy)\s+privado\.documento_de_teste' $$,
  'nenhuma função do banco põe número na lista: ele entra só à mão');

select * from finish();
rollback;
