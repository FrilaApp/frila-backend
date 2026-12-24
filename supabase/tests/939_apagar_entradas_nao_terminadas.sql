-- 939_apagar_entradas_nao_terminadas.sql
--
-- Entrada começada e não terminada (auth.flow_state) sai depois de completar 1 dia (migração 20261220110500), com ou
-- sem a chave de acesso do provedor. A recente fica. As chaves daqui são inventadas e nunca são impressas.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
insert into privado.ambiente (eh_teste) values (true) on conflict do nothing;
select set_config('frila.agora', '2027-06-01 12:00:00+00', true);
select plan(16);

delete from auth.flow_state;

create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('c9390000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.entrada(n integer, idade interval, provedor text default 'google',
                                metodo text default 'oauth', chave text default null) returns void
language sql as $$
  insert into auth.flow_state (id, user_id, auth_code, code_challenge_method, code_challenge, provider_type,
                               authentication_method, provider_access_token, provider_refresh_token, created_at, updated_at)
  values (pg_temp.id(n), case when metodo = 'oauth' then null else pg_temp.id(900) end, 'cod-939-' || n, 's256',
          repeat('c', 43), provedor, metodo, chave, chave, privado.agora() - idade, privado.agora() - idade);
$$;
create function pg_temp.ficaram() returns integer[] language sql as $$
  select coalesce(array_agg(right(id::text, 12)::integer order by id), '{}') from auth.flow_state
$$;

insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(900), 'authenticated', 'authenticated',
        'entradas939@test.invalid', '{}', '{}', privado.agora() - interval '90 days', privado.agora(), false, false);

-- ── 1. Estrutura, acesso e agendamento ────────────────────────────────────────
select is_definer('privado', 'apagar_entradas_nao_terminadas', array['integer'], '1.1 é SECURITY DEFINER');
select ok((select proconfig from pg_proc where oid = 'privado.apagar_entradas_nao_terminadas(integer)'::regprocedure)
          @> array['search_path=""'], '1.2 opera com search_path vazio');
select is(has_function_privilege('service_role', 'privado.apagar_entradas_nao_terminadas(integer)', 'execute'), true,
          '1.3 service_role executa');
select ok(not has_function_privilege('anon', 'privado.apagar_entradas_nao_terminadas(integer)', 'execute')
          and not has_function_privilege('authenticated', 'privado.apagar_entradas_nao_terminadas(integer)', 'execute'),
          '1.4 anon e authenticated não executam');
select is((select schedule || ' ' || command from cron.job where jobname = 'apagar_entradas_nao_terminadas'),
          '38 5 * * * select privado.apagar_entradas_nao_terminadas()', '1.5 roda uma vez por dia no pg_cron');

-- ── 2. A massa ────────────────────────────────────────────────────────────────
select pg_temp.entrada(1, interval '52 days');                                        -- antiga, sem chave
select pg_temp.entrada(2, interval '2 days', chave => 'chave-inventada-939');         -- largada no meio, com chave
select pg_temp.entrada(3, interval '1 day');                                          -- completou 1 dia: sai
select pg_temp.entrada(4, interval '1 day' - interval '1 second', chave => 'chave-inventada-939'); -- fica
select pg_temp.entrada(5, interval '5 minutes', chave => 'chave-inventada-939');      -- em curso: fica
select pg_temp.entrada(6, interval '2 days', 'email', 'email/signup');                -- confirmação de e-mail
select pg_temp.entrada(7, interval '2 days', 'email_change', 'email_change');         -- troca de e-mail
select pg_temp.entrada(8, interval '2 days', 'recovery', 'recovery');                 -- recuperação de senha
select pg_temp.entrada(9, interval '2 days', 'magiclink', 'magiclink');               -- link mágico
select pg_temp.entrada(10, interval '2 days', 'sso/saml', 'sso/saml');                -- SAML
insert into auth.sso_providers (id, created_at, updated_at) values (pg_temp.id(800), now(), now());
insert into auth.saml_relay_states (id, sso_provider_id, request_id, flow_state_id, created_at, updated_at)
values (pg_temp.id(801), pg_temp.id(800), 'pedido-939', pg_temp.id(10), now(), now());

-- ── 3. Lote ───────────────────────────────────────────────────────────────────
select is(privado.apagar_entradas_nao_terminadas(1),
          '{"entradas_apagadas": 1, "entradas_vencidas_restantes": 7}'::jsonb, '3.1 lote de 1 apaga uma e diz quantas faltam');
select is(pg_temp.ficaram(), array[2,3,4,5,6,7,8,9,10], '3.2 a mais antiga sai primeiro');

-- ── 4. A rodada ───────────────────────────────────────────────────────────────
select is((select count(*)::int from auth.flow_state where id = pg_temp.id(2) and provider_access_token is not null), 1,
          '4.1 antes: a entrada largada tem chave de acesso');
select is(privado.apagar_entradas_nao_terminadas(),
          '{"entradas_apagadas": 7, "entradas_vencidas_restantes": 0}'::jsonb, '4.2 a rodada apaga todas as vencidas');
select is((select count(*)::int from auth.flow_state where id = pg_temp.id(2)), 0,
          '4.3 depois: a entrada com chave de acesso sumiu');
select is(pg_temp.ficaram(), array[4,5], '4.4 ficam só as que não completaram 1 dia');
select is((select count(*)::int from auth.saml_relay_states where id = pg_temp.id(801)), 0,
          '4.5 o estado SAML da entrada apagada sai junto');
select is((select count(*)::int from auth.users where id = pg_temp.id(900)), 1, '4.6 a conta não é tocada');
select is(privado.apagar_entradas_nao_terminadas(),
          '{"entradas_apagadas": 0, "entradas_vencidas_restantes": 0}'::jsonb, '4.7 repetir não apaga mais nada');

-- ── 5. Limites do lote ────────────────────────────────────────────────────────
select pg_temp.entrada(11, interval '3 days');
select is(privado.apagar_entradas_nao_terminadas(0) ->> 'entradas_apagadas', '1', '5.1 lote zero vira 1');
select pg_temp.entrada(12, interval '3 days');
select is(privado.apagar_entradas_nao_terminadas(null) ->> 'entradas_apagadas', '1', '5.2 lote nulo vira o padrão');

select * from finish();
rollback;
