-- 944_exclusao_apaga_login_na_mesma_transacao.sql
--
-- A Edge Function `excluir-conta` anonimiza os dados (`privado.excluir_conta`) e apaga a credencial
-- (`delete from auth.users`) numa transação só. Este arquivo prova o que ela precisa do banco: o papel que a
-- função usa pode apagar o login, o que depende dele sai junto, e desfazer a transação desfaz os dois.
--
-- Ids próprios, começando em `94400000`.

begin;
select plan(10);

create temp table c as select
  '94400000-0000-4000-8000-000000000001'::uuid as com_cadastro,
  '94400000-0000-4000-8000-000000000002'::uuid as so_login,
  '94400000-0000-4000-8000-000000000003'::uuid as alheia;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x.id, 'authenticated', 'authenticated',
       'c' || right(x.id::text, 1) || '@exclusao-atomica.test', now(),
       '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false
  from (select com_cadastro as id from c union all select so_login from c union all select alheia from c) x;

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select x.id, 'contratante', 'Conta Sintética', 'c' || right(x.id::text, 1) || '@exclusao-atomica.test',
       date '1990-01-01', '2026-09-22', now()
  from (select com_cadastro as id from c union all select alheia from c) x;

insert into privado.dispositivos_confiaveis (usuario_id, token_hash, plataforma, expira_em)
select com_cadastro, 'sintetico-944', 'web', now() + interval '30 days' from c;

select ok(has_table_privilege('postgres', 'auth.users', 'delete'),
  'o papel da Edge Function pode apagar a credencial');

-- ── Desfazer a transação desfaz a anonimização e o apagamento ────────────────

savepoint antes;
select lives_ok($$select privado.excluir_conta((select com_cadastro from c))$$, 'anonimiza');
select lives_ok($$delete from auth.users where id = (select com_cadastro from c)$$, 'e apaga o login');
select is((select estado::text from public.usuario where id = (select com_cadastro from c)), 'anonimizada',
  'dentro da transação, a conta está anonimizada');
rollback to savepoint antes;

select is((select estado::text from public.usuario where id = (select com_cadastro from c)), 'ativa',
  'desfeita a transação, a conta volta a ser a de antes');
select is((select count(*)::int from auth.users where id = (select com_cadastro from c)), 1,
  'e o login continua lá');

-- ── Confirmada, sai tudo o que é da pessoa, e só dela ────────────────────────

select privado.excluir_conta(com_cadastro) from c;
delete from auth.users where id = (select com_cadastro from c);
select is((select count(*)::int from privado.dispositivos_confiaveis where usuario_id = (select com_cadastro from c)), 0,
  'os aparelhos lembrados saem com o login');
select is((select estado::text from public.usuario where id = (select com_cadastro from c)), 'anonimizada',
  'o registro anonimizado fica');

select privado.excluir_conta(so_login) from c;
delete from auth.users where id = (select so_login from c);
select is((select count(*)::int from auth.users where id = (select so_login from c)), 0,
  'conta sem cadastro também sai');
select is((select count(*)::int from auth.users where id = (select alheia from c)), 1,
  'a conta de outra pessoa não é tocada');

select * from finish();
rollback;
