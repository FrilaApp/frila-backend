-- 942_exigir_conta_real_be05.sql
--
-- Barreira fail-closed `privado.exigir_conta_real(uuid)` (PR-02 / BE-05 Parte A).
--
-- Escopo explícito: esta função cobre APENAS real vs demonstração, nulo ou inexistente em
-- `public.usuario`. Conta suspensa ou excluída/anonimizada continua coberta por
-- `privado.exigir_conta_ativa()`.
--
-- Cobre:
-- 1. Metadados de segurança (`security definer`, `search_path = ''`) e permissões
--    (revogada de `public`, `anon` e `authenticated`; concedida a `service_role`; recusa 42501
--    em chamadas diretas como `anon` e `authenticated`).
-- 2. Casos negativos (todos retornam PGRST / 403 sem_permissao):
--    - `p_usuario_id` nulo;
--    - UUID inexistente em `auth.users` e `public.usuario`;
--    - conta só em `auth.users` sem linha em `public.usuario`;
--    - conta com `public.usuario.demonstracao = true`.
-- 3. Independência de `auth.uid()`:
--    - sob `service_role` com `auth.uid() IS NULL`, aceita conta real e recusa demo/nulo/inexistente;
--    - com `auth.uid()` apontando para conta real, recusa `p_usuario_id` demo;
--    - com `auth.uid()` apontando para conta demo, aceita `p_usuario_id` real.
-- 4. Preservação da `privado.conta_de_demonstracao()` existente (conta ausente continua `false`).
--
-- IDs próprios começando em `94200000`.

begin;
select plan(18);

create function pg_temp.criar_auth(p_id uuid, p_email text) returns void
language plpgsql as $$
begin
  insert into auth.users (
    instance_id, id, aud, role, email, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
    is_sso_user, is_anonymous
  )
  values (
    '00000000-0000-0000-0000-000000000000', p_id, 'authenticated', 'authenticated',
    p_email, now(), '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false
  );
end $$;

create function pg_temp.criar_usuario(
  p_id           uuid,
  p_email        text,
  p_telefone     text,
  p_demonstracao boolean default false
) returns void
language plpgsql as $$
begin
  perform pg_temp.criar_auth(p_id, p_email);
  insert into public.usuario (
    id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, demonstracao
  )
  values (
    p_id, 'contratante', 'Conta ' || p_email, p_telefone, p_email,
    date '1990-01-01', '2026-09-22', now(), p_demonstracao
  );
end $$;

create temp table c as select
  '94200000-0000-4000-8000-000000000001'::uuid as u_real,
  '94200000-0000-4000-8000-000000000002'::uuid as u_demo,
  '94200000-0000-4000-8000-000000000003'::uuid as u_so_auth,
  '94200000-0000-4000-8000-000000000004'::uuid as u_inexistente;

select pg_temp.criar_usuario((select u_real from c), 'real-942@barreira-demo.test', '+5561994200001', false);
select pg_temp.criar_usuario((select u_demo from c), 'demo-942@barreira-demo.test', '+5561994200002', true);
select pg_temp.criar_auth((select u_so_auth from c), 'so-auth-942@barreira-demo.test');

-- ── 1. Segurança de catálogo e permissões ────────────────────────────────────

select is(
  (select prosecdef from pg_proc where oid = 'privado.exigir_conta_real(uuid)'::regprocedure),
  true,
  'exigir_conta_real é SECURITY DEFINER'
);

select ok(
  (select proconfig from pg_proc where oid = 'privado.exigir_conta_real(uuid)'::regprocedure)
    @> array['search_path=""'],
  'exigir_conta_real fixa search_path vazio'
);

select is(
  has_function_privilege('public', 'privado.exigir_conta_real(uuid)', 'execute'),
  false,
  'public não pode executar exigir_conta_real'
);

select is(
  has_function_privilege('anon', 'privado.exigir_conta_real(uuid)', 'execute'),
  false,
  'anon não pode executar exigir_conta_real'
);

select is(
  has_function_privilege('authenticated', 'privado.exigir_conta_real(uuid)', 'execute'),
  false,
  'authenticated não pode executar exigir_conta_real'
);

select is(
  has_function_privilege('service_role', 'privado.exigir_conta_real(uuid)', 'execute'),
  true,
  'service_role pode executar exigir_conta_real'
);

-- Execução real como anon e authenticated deve falhar com 42501 (permission denied)
set local role anon;
select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000001'::uuid)$$,
  '42501',
  null,
  'chamada direta como anon é recusada por permissão (42501)'
);
reset role;

set local role authenticated;
select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000001'::uuid)$$,
  '42501',
  null,
  'chamada direta como authenticated é recusada por permissão (42501)'
);
reset role;

-- ── 2. Casos negativos e positivo sob service_role (auth.uid() IS NULL) ──────

select set_config('request.jwt.claims', '', true);
set local role service_role;

select lives_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000001'::uuid)$$,
  'service_role com auth.uid() nulo aceita conta real'
);

select throws_ok(
  $$select privado.exigir_conta_real(null)$$,
  'PGRST',
  '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : null, "hint" : null}',
  'recusa p_usuario_id nulo com 403 sem_permissao'
);

select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000004'::uuid)$$,
  'PGRST',
  '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : null, "hint" : null}',
  'recusa UUID inexistente com 403 sem_permissao'
);

select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000003'::uuid)$$,
  'PGRST',
  '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : null, "hint" : null}',
  'recusa conta só em auth.users sem linha em public.usuario com 403 sem_permissao'
);

select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000002'::uuid)$$,
  'PGRST',
  '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : null, "hint" : null}',
  'recusa conta com usuario.demonstracao = true com 403 sem_permissao'
);

-- ── 3. Independência de auth.uid() ───────────────────────────────────────────

select set_config(
  'request.jwt.claims',
  json_build_object('sub', '94200000-0000-4000-8000-000000000001', 'role', 'authenticated')::text,
  true
);

select throws_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000002'::uuid)$$,
  'PGRST',
  '{"code" : "sem_permissao", "message" : "sem_permissao", "details" : null, "hint" : null}',
  'ignora auth.uid() real quando o p_usuario_id explícito é de demonstração'
);

select set_config(
  'request.jwt.claims',
  json_build_object('sub', '94200000-0000-4000-8000-000000000002', 'role', 'authenticated')::text,
  true
);

select lives_ok(
  $$select privado.exigir_conta_real('94200000-0000-4000-8000-000000000001'::uuid)$$,
  'ignora auth.uid() demo quando o p_usuario_id explícito é conta real'
);

reset role;

-- ── 4. Preservação de privado.conta_de_demonstracao() ────────────────────────

select set_config(
  'request.jwt.claims',
  json_build_object('sub', '94200000-0000-4000-8000-000000000004', 'role', 'authenticated')::text,
  true
);
select is(
  privado.conta_de_demonstracao(),
  false,
  'privado.conta_de_demonstracao() preservada: conta ausente continua tratada como real'
);

select set_config(
  'request.jwt.claims',
  json_build_object('sub', '94200000-0000-4000-8000-000000000002', 'role', 'authenticated')::text,
  true
);
select is(
  privado.conta_de_demonstracao(),
  true,
  'privado.conta_de_demonstracao() preservada: conta demo continua verdadeira'
);

select set_config('request.jwt.claims', '', true);
select is(
  privado.conta_de_demonstracao(),
  false,
  'privado.conta_de_demonstracao() preservada: sessão sem auth.uid() continua falsa'
);

select * from finish();
rollback;
