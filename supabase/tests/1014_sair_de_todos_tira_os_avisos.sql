-- 1014_sair_de_todos_tira_os_avisos.sql
--
-- "Sair de todos os dispositivos" tira a conta da lista de avisos, e o registro de aparelho exige a sessão de quem chama aberta
-- (20261225320000). A sessão antiga e a nova têm ids diferentes. Ids próprios (`e1014000`); só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-12-28 12:00:00+00', true);

select plan(17);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1014000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- Registra o aparelho como o app faz, com o token da sessão `sessao`. Devolve 'registrou' ou o código da recusa. Nunca 'ok': solto
-- num select, o pg_prove contaria como um teste a mais.
create function pg_temp.registrar(n int, aparelho text, sessao int) returns text language plpgsql as $$
declare r text := 'registrou'; msg text;
begin
  perform set_config('request.jwt.claims',
    jsonb_strip_nulls(jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated', 'session_id', pg_temp.id(sessao)))::text, true);
  execute 'set local role authenticated';
  begin
    perform public.registrar_dispositivo('token-de-faz-de-conta-' || aparelho, 'ios', '1.3.0');
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    r := msg::jsonb ->> 'code';
  end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;
-- Para quantos aparelhos vai o que está na fila de avisos da conta.
create function pg_temp.destinos(n int) returns int language sql as
  $$ select count(*)::int from public.notificacao x join public.dispositivo d on d.usuario_id = x.usuario_id where x.usuario_id = pg_temp.id(n) $$;
create function pg_temp.aparelhos(n int) returns int language sql as
  $$ select count(*)::int from public.dispositivo where usuario_id = pg_temp.id(n) $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1014.invalid',
       privado.agora(), privado.agora(), false, false
  from generate_series(1, 2) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta ' || n, 'p' || n || '@t1014.invalid', '+55619990014' || lpad(n::text, 2, '0'),
       '1990-02-03', '2026-09-22', privado.agora()
  from generate_series(1, 2) n;
insert into auth.sessions (id, user_id, created_at, updated_at)
select pg_temp.id(100 + n), pg_temp.id(n), now(), now() from generate_series(1, 2) n;
insert into privado.dispositivos_confiaveis (usuario_id, token_hash, plataforma, expira_em)
select pg_temp.id(n), 'resumo-de-faz-de-conta-' || n, 'ios', privado.agora() + interval '30 days' from generate_series(1, 2) n;

select pg_temp.registrar(1, 'um-da-conta-a', 101);
select pg_temp.registrar(1, 'dois-da-conta-a', 101);
select pg_temp.registrar(2, 'um-da-conta-b', 102);
select privado.notificar(pg_temp.id(1), 'reativacao'::public.tipo_notificacao, pg_temp.id(201), '{}'::jsonb);

select is(pg_temp.aparelhos(1) || ' ' || pg_temp.aparelhos(2), '2 1', 'A0: duas linhas numa conta, uma na outra');
select is(pg_temp.destinos(1), 2, 'A1: o aviso na fila iria para os dois aparelhos');
select is(privado.revogar_todos_dispositivos(pg_temp.id(1)), 1, 'A2: o retorno segue sendo o de aparelhos confiáveis revogados');
select is(pg_temp.aparelhos(1), 0, 'A3: a conta fica sem aparelho');
select is(pg_temp.aparelhos(2), 1, 'A4: o aparelho de outra conta fica');
select is(pg_temp.destinos(1), 0, 'A5: o que estava na fila não tem aparelho para onde ir');
select is((select count(*)::int from auth.sessions where user_id in (pg_temp.id(1), pg_temp.id(2))), 1,
  'A6: só as sessões da conta saem, como antes');
select is(privado.revogar_todos_dispositivos(pg_temp.id(1)), 0, 'A7: repetir não muda nada');

-- O acesso de antes da saída ainda não venceu, mas a sessão dele não existe mais.
select is(pg_temp.registrar(1, 'um-da-conta-a', 101), 'nao_autenticado', 'B1: o acesso antigo não registra o aparelho de novo');
select is(pg_temp.aparelhos(1), 0, 'B2: e a conta segue sem aparelho');

-- Entrar de novo: sessão nova.
insert into auth.sessions (id, user_id, created_at, updated_at) values (pg_temp.id(111), pg_temp.id(1), now(), now());
select is(pg_temp.registrar(1, 'um-da-conta-a', 111), 'registrou', 'B3: a sessão nova registra');
select is(pg_temp.aparelhos(1) || ' ' || pg_temp.destinos(1), '1 1', 'B4: e o aviso volta a ter destino');
select is(pg_temp.registrar(1, 'um-da-conta-a', null), 'nao_autenticado', 'B5: token sem sessão não registra');
select is(pg_temp.registrar(1, 'um-da-conta-a', 102), 'nao_autenticado', 'B6: nem com a sessão de outra conta');
update auth.sessions set not_after = privado.agora() - interval '1 minute' where id = pg_temp.id(111);
select is(pg_temp.registrar(1, 'tres-da-conta-a', 111), 'nao_autenticado', 'B7: nem com a sessão vencida');
select ok((select position('for key share' in p.prosrc) > 0
              and position('for key share' in p.prosrc) < position('insert into public.dispositivo' in p.prosrc)
             from pg_proc p where p.oid = 'public.registrar_dispositivo(text,text,text)'::regprocedure),
  'B8: a sessão é travada antes de gravar');
select ok(not has_function_privilege('anon', 'privado.revogar_todos_dispositivos(uuid)', 'execute')
          and not has_function_privilege('authenticated', 'privado.revogar_todos_dispositivos(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.registrar_dispositivo(text,text,text)', 'execute')
          and has_function_privilege('authenticated', 'public.registrar_dispositivo(text,text,text)', 'execute'),
  'B9: as permissões das duas funções são as de antes');

select * from finish();
rollback;
