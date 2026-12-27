-- O aceite da regra do bloqueio (contrato 0.2.156): recurso desligado por padrão, parâmetro opcional em `bloquear`,
-- registro fechado, exportação e exclusão de conta. O aceite nunca impede o bloqueio.

begin;
select plan(22);

create function pg_temp.autenticar(conta uuid, email text) returns void
language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', conta, 'authenticated', 'authenticated',
          email, now(), '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false)
  on conflict (id) do nothing;
end $$;

create function pg_temp.como(conta uuid, sql text) returns jsonb
language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L',
                 json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute sql into r;
  reset role;
  execute 'reset request.jwt.claims';
  return r;
end $$;

create temp table ids as select
  'a0000000-0000-4000-8000-000000000001'::uuid as ana,
  'a0000000-0000-4000-8000-000000000011'::uuid as karen,
  'a0000000-0000-4000-8000-000000000008'::uuid as heitor,
  'b0000000-0000-4000-8000-000000000001'::uuid as zelia,
  'c0000000-0000-4000-8000-000000000001'::uuid as bar;
grant select on ids to authenticated;

select pg_temp.autenticar(ana,    'ana@frila.test')    from ids;
select pg_temp.autenticar(karen,  'karen@frila.test')  from ids;
select pg_temp.autenticar(heitor, 'heitor@frila.test') from ids;

create function pg_temp.aceites(conta uuid) returns text language sql as $$
  select coalesce(string_agg(versao, ','), '') from privado.aceite_regra_bloqueio where usuario_id = conta
$$;
create function pg_temp.bloqueios(conta uuid) returns boolean language sql as $$
  select exists (select 1 from public.bloqueio where autor_id = conta)
$$;

-- ── Uma função só, com as permissões de antes ────────────────────────────────
select is(
  (select count(*)::int from pg_proc where proname = 'bloquear' and pronamespace = 'public'::regnamespace), 1,
  'há uma única public.bloquear: o PostgREST não fica em dúvida');
select ok(has_function_privilege('authenticated', 'public.bloquear(text, uuid, text)', 'execute'), 'quem entrou bloqueia');
select ok(not has_function_privilege('anon', 'public.bloquear(text, uuid, text)', 'execute'), 'sem sessão, não');
select ok(not has_function_privilege('authenticated', 'privado.bloquear(text, uuid)', 'execute'),
  'o corpo antigo não é alcançável por fora');
select ok(not has_table_privilege('authenticated', 'privado.aceite_regra_bloqueio', 'select, insert, update, delete')
      and not has_table_privilege('anon', 'privado.aceite_regra_bloqueio', 'select, insert, update, delete'),
  'o app não lê nem grava o registro do aceite');
select ok(has_table_privilege('service_role', 'privado.aceite_regra_bloqueio', 'select'), 'a equipe lê');

-- ── O recurso ────────────────────────────────────────────────────────────────
select ok(not (public.configuracao_do_app('web', '1.0.0') -> 'recursos') ? 'aceite_do_bloqueio',
  'desligado, o campo não vem');
update privado.recurso set ligado = true where chave = 'aceite_do_bloqueio';
select is(
  (select string_agg(public.configuracao_do_app(p) -> 'recursos' ->> 'aceite_do_bloqueio', ',')
     from unnest(array['web', 'ios', 'android']) p),
  'true,true,true', 'ligado, vem nas três plataformas e sem versão do app');

-- ── App antigo, sem o campo ──────────────────────────────────────────────────
select is(
  pg_temp.como(karen, format($$ select public.bloquear(alvo_tipo => 'estabelecimento', alvo_id => %L) $$, bar)) ->> 'alvo_tipo',
  'estabelecimento', 'a chamada de dois campos continua bloqueando') from ids;
select ok(pg_temp.bloqueios(karen) and pg_temp.aceites(karen) = '', 'e não registra aceite') from ids;

-- ── Com o campo ──────────────────────────────────────────────────────────────
select is(
  (select string_agg(k, ',' order by k) from jsonb_object_keys(
     pg_temp.como(ana, format($$ select public.bloquear('estabelecimento', %L, '2026-12-27') $$, bar))) k),
  'alvo_id,alvo_tipo,criado_em', 'a resposta não muda') from ids;
select is(pg_temp.aceites(ana), '2026-12-27', 'guarda conta e versão') from ids;
select is((select aceito_em from privado.aceite_regra_bloqueio where usuario_id = ana), privado.agora(), 'e a hora do produto')
  from ids;
update privado.aceite_regra_bloqueio set aceito_em = aceito_em - interval '1 day' where usuario_id = (select ana from ids);
select pg_temp.como(ana, format($$ select public.bloquear('estabelecimento', %L, '2026-12-27') $$, bar)) from ids;
select is((select aceito_em from privado.aceite_regra_bloqueio where usuario_id = ana), privado.agora() - interval '1 day',
  'repetir o bloqueio mantém a primeira hora') from ids;
select is((select u.termos_versao from public.usuario u where u.id = ana),
          (select u.termos_versao from public.usuario u where u.id = karen), 'o aceite dos Termos não muda') from ids;

-- ── O aceite nunca impede o bloqueio ─────────────────────────────────────────
select pg_temp.como(heitor, format($$ select public.bloquear('estabelecimento', %L, 'outra') $$, bar)) from ids;
select ok(pg_temp.bloqueios(heitor) and pg_temp.aceites(heitor) = '', 'versão desconhecida: bloqueia e não registra') from ids;
delete from public.bloqueio where autor_id = (select heitor from ids);
alter table privado.aceite_regra_bloqueio add constraint falha_de_teste check (false) not valid;
select lives_ok(
  format($$ select pg_temp.como(%L, $q$ select public.bloquear('estabelecimento', %L, '2026-12-27') $q$) $$, heitor, bar),
  'falha no registro não vira erro') from ids;
reset role;
select ok(pg_temp.bloqueios(heitor) and pg_temp.aceites(heitor) = '', 'e a pessoa fica bloqueada') from ids;
alter table privado.aceite_regra_bloqueio drop constraint falha_de_teste;

-- ── Exportar e excluir ───────────────────────────────────────────────────────
select is((select privado.meus_dados(ana) -> 'aceites_do_bloqueio' -> 0 ->> 'versao' from ids), '2026-12-27',
  'o aceite entra em "Exportar meus dados"');
select is((select privado.meus_dados(karen) -> 'aceites_do_bloqueio' from ids), '[]'::jsonb,
  'e só o da própria conta');
select privado.excluir_conta(ana) from ids;
select is(pg_temp.aceites(ana), '', 'a exclusão de conta apaga o aceite') from ids;

-- ── A regra que a frase promete ──────────────────────────────────────────────
select ok(position('bloqueado_com_estabelecimento' in
    pg_get_functiondef('public.validar_codigo_checkin(uuid,text,integer)'::regprocedure)
    || pg_get_functiondef('public.gerar_codigo_checkin(uuid)'::regprocedure)) = 0,
  'o bloqueio não impede o código de um turno confirmado: é o que ligar-aceite-do-bloqueio.sql confere');

select * from finish();
rollback;
