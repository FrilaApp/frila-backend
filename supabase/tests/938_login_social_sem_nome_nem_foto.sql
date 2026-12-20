-- 938_login_social_sem_nome_nem_foto.sql
--
-- Nome e foto que a Apple ou o Google mandam não ficam guardados (migração 20261220110000). As escritas abaixo são as
-- que o GoTrue faz em cada entrada: cria ou atualiza a ligação, mescla os metadados na conta e grava a auditoria.
-- O caminho inteiro, com o GoTrue de verdade, é scripts/entrada-social-sem-nome.py.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
select plan(26);

create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('c9380000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.conta(n integer, metadados jsonb default '{}', senha text default '') returns void
language sql as $$
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data,
                          created_at, updated_at, is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated',
          'nome938-' || n || '@test.invalid', senha, '{}', metadados, now(), now(), false, false);
$$;
create function pg_temp.ligacao(n integer, provedor text, dados jsonb) returns void language sql as $$
  insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
  values (pg_temp.id(n), provedor || '-938-' || n, dados, provedor, now(), now());
$$;
create function pg_temp.meta(n integer) returns jsonb language sql as $$
  select raw_user_meta_data from auth.users where id = pg_temp.id(n)
$$;
create function pg_temp.dados(n integer, provedor text) returns jsonb language sql as $$
  select identity_data from auth.identities where user_id = pg_temp.id(n) and provider = provedor
$$;

-- O que o GoTrue monta para cada provedor (campos de internal/api/provider, v2.197.0).
create function pg_temp.do_google() returns jsonb language sql immutable as $$
  select '{"iss":"https://accounts.google.com","sub":"g-938","provider_id":"g-938","email":"nome938@test.invalid",
           "email_verified":true,"phone_verified":false,"name":"Nome Sintetico","full_name":"Nome Sintetico",
           "given_name":"Nome","family_name":"Sintetico","middle_name":"M","nickname":"nick",
           "preferred_username":"pref","user_name":"usr","slug":"slug","profile":"https://exemplo.invalid/perfil",
           "website":"https://exemplo.invalid","picture":"https://exemplo.invalid/foto.jpg",
           "avatar_url":"https://exemplo.invalid/foto.jpg","locale":"pt-BR","custom_claims":{"hd":"test.invalid"}}'::jsonb
$$;
create function pg_temp.da_apple() returns jsonb language sql immutable as $$
  select '{"iss":"https://appleid.apple.com","sub":"a-938","provider_id":"a-938","email":"nome938@test.invalid",
           "email_verified":true,"phone_verified":false,"name":"Nome Sintetico","full_name":"Nome Sintetico",
           "custom_claims":{"is_private_email":true,"auth_time":1800000000}}'::jsonb
$$;
create function pg_temp.limpo_google() returns jsonb language sql immutable as $$
  select '{"iss":"https://accounts.google.com","sub":"g-938","provider_id":"g-938","email":"nome938@test.invalid",
           "email_verified":true,"phone_verified":false}'::jsonb
$$;
create function pg_temp.limpo_apple() returns jsonb language sql immutable as $$
  select '{"iss":"https://appleid.apple.com","sub":"a-938","provider_id":"a-938","email":"nome938@test.invalid",
           "email_verified":true,"phone_verified":false,"custom_claims":{"is_private_email":true}}'::jsonb
$$;

-- ── 1. Estrutura ──────────────────────────────────────────────────────────────
select set_eq(
  $$select tgrelid::regclass::text from pg_trigger where tgname = 'frila_sem_nome_nem_foto' and tgenabled = 'O'$$,
  array['auth.users', 'auth.identities', 'auth.audit_log_entries'],
  '1.1 os três gatilhos estão ligados');
select is(
  (select count(*)::int from pg_trigger t
     join pg_depend d on d.classid = 'pg_trigger'::regclass and d.objid = t.oid and d.refobjsubid > 0
    where t.tgname = 'frila_sem_nome_nem_foto'), 0,
  '1.2 nenhum depende de coluna do Auth (a atualização dele não é barrada)');
select is(
  (select count(*)::int from pg_proc p where p.pronamespace = 'privado'::regnamespace
      and p.proname in ('gatilho_ligacao_sem_nome_nem_foto', 'gatilho_conta_sem_nome_nem_foto', 'gatilho_auditoria_sem_nome')
      and p.prosecdef and p.proconfig @> array['search_path=""']), 3,
  '1.3 as três funções de gatilho são SECURITY DEFINER com search_path vazio');
select ok(
  not has_function_privilege('anon', 'privado.metadados_sem_nome_nem_foto(jsonb)', 'execute')
  and not has_function_privilege('authenticated', 'privado.ligacao_sem_nome_nem_foto(jsonb)', 'execute'),
  '1.4 anon e authenticated não executam');

-- ── 2. Google: duas entradas seguidas ─────────────────────────────────────────
select pg_temp.conta(1, pg_temp.do_google());
select pg_temp.ligacao(1, 'google', pg_temp.do_google());
select is(pg_temp.dados(1, 'google'), pg_temp.limpo_google(), '2.1 1ª entrada: a ligação fica só com o permitido');
select is(pg_temp.meta(1), pg_temp.limpo_google() || '{"locale":"pt-BR"}',
          '2.2 1ª entrada: a conta fica sem nome e sem foto');

update auth.identities set identity_data = pg_temp.do_google(), last_sign_in_at = now() where user_id = pg_temp.id(1);
update auth.users set raw_user_meta_data = raw_user_meta_data || pg_temp.do_google() where id = pg_temp.id(1);
select is(pg_temp.dados(1, 'google'), pg_temp.limpo_google(), '2.3 2ª entrada: a ligação segue limpa');
select is(pg_temp.meta(1), pg_temp.limpo_google() || '{"locale":"pt-BR"}', '2.4 2ª entrada: a conta segue limpa');
select is((select email from auth.identities where user_id = pg_temp.id(1)), 'nome938@test.invalid',
          '2.5 a coluna de e-mail gerada a partir da ligação continua preenchida');

-- ── 3. Apple, permitindo o nome ───────────────────────────────────────────────
select pg_temp.conta(2, pg_temp.da_apple());
select pg_temp.ligacao(2, 'apple', pg_temp.da_apple());
select is(pg_temp.dados(2, 'apple'), pg_temp.limpo_apple(), '3.1 a ligação guarda que o e-mail é oculto, e não o nome');
select is(pg_temp.meta(2), pg_temp.limpo_apple(), '3.2 a conta também');

-- ── 4. Ligação a uma conta que já existia por senha ───────────────────────────
select pg_temp.conta(3, '{"preferencia":"fica","sub":"conta-938"}', 'hash-sintetico');
select pg_temp.ligacao(3, 'email', '{"sub":"conta-938","email":"nome938-3@test.invalid","nome":"como veio"}');
select pg_temp.ligacao(3, 'google', pg_temp.do_google());
update auth.users set raw_user_meta_data = raw_user_meta_data || pg_temp.do_google() where id = pg_temp.id(3);
select is(pg_temp.dados(3, 'google'), pg_temp.limpo_google(), '4.1 a ligação nova entra limpa');
select is(pg_temp.meta(3), pg_temp.limpo_google() || '{"locale":"pt-BR","preferencia":"fica"}',
          '4.2 a conta perde nome e foto e mantém o que já tinha');
select is(pg_temp.dados(3, 'email'), '{"sub":"conta-938","email":"nome938-3@test.invalid","nome":"como veio"}'::jsonb,
          '4.3 a ligação por e-mail não é tocada');

-- ── 5. Entrada por senha: nada muda ───────────────────────────────────────────
select pg_temp.conta(4, '{"preferencia":"fica","email_verified":true}', 'hash-sintetico');
update auth.users set last_sign_in_at = now() where id = pg_temp.id(4);
select is(pg_temp.meta(4), '{"preferencia":"fica","email_verified":true}'::jsonb, '5.1 metadados iguais');
select is((select encrypted_password from auth.users where id = pg_temp.id(4))::text, 'hash-sintetico', '5.2 senha igual');

-- ── 6. Auditoria do Auth ──────────────────────────────────────────────────────
insert into auth.audit_log_entries (instance_id, id, payload, created_at, ip_address) values
  ('00000000-0000-0000-0000-000000000000', pg_temp.id(61),
   '{"action":"login","actor_name":"Nome Sintetico","actor_username":"nome938@test.invalid"}', now(), ''),
  ('00000000-0000-0000-0000-000000000000', pg_temp.id(62), '{"action":"logout"}', now(), '');
select is((select payload::jsonb from auth.audit_log_entries where id = pg_temp.id(61)),
          '{"action":"login","actor_username":"nome938@test.invalid"}'::jsonb, '6.1 actor_name não é gravado');
select is((select payload::text from auth.audit_log_entries where id = pg_temp.id(62)), '{"action":"logout"}',
          '6.2 registro sem nome fica byte a byte');

-- ── 7. Entradas estranhas ─────────────────────────────────────────────────────
select is(privado.metadados_sem_nome_nem_foto(null), null, '7.1 metadados nulos ficam nulos');
select is(privado.metadados_sem_nome_nem_foto('{"custom_claims":"texto","name":"x"}'), '{}'::jsonb,
          '7.2 custom_claims fora do formato sai inteiro');

-- ── 8. Uma falha na limpeza não impede a entrada ──────────────────────────────
-- Como se o Auth tivesse renomeado a coluna: o gatilho roda numa tabela que não tem o campo que ele lê.
create temp table sem_coluna (id integer);
create trigger t_conta before insert on sem_coluna for each row execute function privado.gatilho_conta_sem_nome_nem_foto();
create trigger t_ligacao before insert on sem_coluna for each row execute function privado.gatilho_ligacao_sem_nome_nem_foto();
create trigger t_auditoria before insert on sem_coluna for each row execute function privado.gatilho_auditoria_sem_nome();
select lives_ok($$insert into sem_coluna values (1)$$, '8.1 coluna sumida: a gravação passa');
select is((select count(*)::int from sem_coluna), 1, '8.2 e a linha é gravada');

create or replace function privado.ligacao_sem_nome_nem_foto(p_dados jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$ begin raise exception 'quebrada'; end $$;
create or replace function privado.metadados_sem_nome_nem_foto(p_dados jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$ begin raise exception 'quebrada'; end $$;
select lives_ok($$select pg_temp.conta(5, pg_temp.do_google())$$, '8.3 função quebrada: a conta é criada');
select lives_ok($$select pg_temp.ligacao(5, 'google', pg_temp.do_google())$$, '8.4 e a ligação também');
select is(pg_temp.meta(5), pg_temp.do_google(), '8.5 gravadas como vieram');
select lives_ok($$update auth.users set last_sign_in_at = now() where id = pg_temp.id(4)$$,
                '8.6 a entrada por senha segue gravando');

select * from finish();
rollback;
