-- 1009_sessao_encerrada_corte_imediato.sql
--
-- YzW5Am3U (20261225270000_sessao_encerrada_corte_imediato.sql):
-- requisicao.conferir_limite() (pgrst.db_pre_request) recusa leitura e escrita na hora
-- com 401 nao_autenticado logo após sair da conta, sair de todos os aparelhos ou trocar a senha
-- (sessão removida de auth.sessions), ou quando session_id está ausente/inválido/de outra conta/expirado.
-- Só dados sintéticos.
begin;
select plan(17);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10090000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

-- Duas contas sintéticas em auth.users e sessões em auth.sessions.
insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at) values
  (pg_temp.id(1), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 's1009-1@frila.test', now(), now()),
  (pg_temp.id(2), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 's1009-2@frila.test', now(), now());

-- Conta 1 tem duas sessões vivas (aparelho A = 101, aparelho B = 102) e uma vencida por not_after (103).
-- Conta 2 tem uma sessão viva (201).
insert into auth.sessions (id, user_id, created_at, updated_at, not_after) values
  (pg_temp.id(101), pg_temp.id(1), now(), now(), null),
  (pg_temp.id(102), pg_temp.id(1), now(), now(), now() + interval '1 day'),
  (pg_temp.id(103), pg_temp.id(1), now() - interval '2 days', now() - interval '2 days', now() - interval '1 second'),
  (pg_temp.id(201), pg_temp.id(2), now(), now(), null);

create function pg_temp.chamar(conta uuid, sessao text, papel text, metodo text) returns jsonb
language plpgsql as $$
declare
  v_msg text;
  v_det text;
  v_sqlstate text;
  v_claims jsonb;
begin
  v_claims := jsonb_strip_nulls(jsonb_build_object(
    'sub', conta,
    'role', papel,
    'session_id', sessao
  ));
  execute format('set local role %I', papel);
  perform set_config('request.jwt.claims', v_claims::text, true);
  perform set_config('request.method', metodo, true);
  perform set_config('request.path', '/rpc/minha_conta', true);
  begin
    perform requisicao.conferir_limite();
  exception when others then
    get stacked diagnostics v_msg = message_text, v_det = pg_exception_detail, v_sqlstate = returned_sqlstate;
    reset role;
    return jsonb_build_object('sqlstate', v_sqlstate, 'message', v_msg::jsonb, 'detail', v_det::jsonb);
  end;
  reset role;
  return null;
end $$;

-- 1) Sessão viva: leitura (GET) e escrita (POST) passam.
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'GET'), null,
  'sessão viva: leitura (GET) passa');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'POST'), null,
  'sessão viva: escrita (POST) passa');

-- 2) Sair da conta (aparelho A = 101 removido de auth.sessions): leitura e escrita recusadas na hora com 401 nao_autenticado.
delete from auth.sessions where id = pg_temp.id(101);

select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'após sair da conta: leitura (GET) devolve HTTP 401');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'GET') -> 'message' ->> 'code', 'nao_autenticado',
  'após sair da conta: leitura (GET) devolve code=nao_autenticado');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'POST') -> 'detail' ->> 'status', '401',
  'após sair da conta: escrita (POST) devolve HTTP 401');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(101)::text, 'authenticated', 'POST') -> 'message' ->> 'code', 'nao_autenticado',
  'após sair da conta: escrita (POST) devolve code=nao_autenticado');

-- Outro aparelho da mesma conta (102) ainda vivo continua funcionando.
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(102)::text, 'authenticated', 'GET'), null,
  'outro aparelho da mesma conta com sessão viva continua passando');

-- 3) Sessão ainda presente em auth.sessions, porém vencida por not_after <= now(): recusada com 401.
-- Exercitada antes do DELETE global para garantir que a recusa vem de not_after, não de ausência da linha.
select ok(
  exists (select 1 from auth.sessions where id = pg_temp.id(103) and user_id = pg_temp.id(1) and not_after <= now()),
  'sessão 103 existe em auth.sessions com not_after vencido no momento da asserção'
);
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(103)::text, 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'sessão existente com not_after vencido devolve 401');

-- 4) Sair de todos os aparelhos / trocar a senha (todas as sessões da conta 1 removidas): aparelho B também cai na hora.
delete from auth.sessions where user_id = pg_temp.id(1);

select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(102)::text, 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'após sair de todos os aparelhos/trocar senha: leitura (GET) do aparelho B devolve 401');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(102)::text, 'authenticated', 'POST') -> 'detail' ->> 'status', '401',
  'após sair de todos os aparelhos/trocar senha: escrita (POST) do aparelho B devolve 401');

-- 5) Fail-closed: session_id ausente, malformado ou pertencente a outra conta (201 é da conta 2).
select is(pg_temp.chamar(pg_temp.id(1), null, 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'JWT authenticated sem session_id devolve 401 (fail-closed)');
select is(pg_temp.chamar(pg_temp.id(1), 'nao-eh-uuid', 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'JWT authenticated com session_id malformado devolve 401 sem erro 500');
select is(pg_temp.chamar(pg_temp.id(1), pg_temp.id(201)::text, 'authenticated', 'GET') -> 'detail' ->> 'status', '401',
  'session_id de outra conta devolve 401');

-- 6) anon e service_role continuam passando sem sessão em auth.sessions.
select is(pg_temp.chamar(null, null, 'anon', 'GET'), null,
  'anon sem sessão continua passando');
select is(pg_temp.chamar(null, null, 'service_role', 'POST'), null,
  'service_role sem sessão continua passando');

-- 7) Segurança e privilégios preservados.
select ok(
  (select prosecdef from pg_proc where oid = 'requisicao.conferir_limite()'::regprocedure)
  and has_function_privilege('authenticated', 'requisicao.conferir_limite()', 'execute')
  and not has_function_privilege('public', 'requisicao.conferir_limite()', 'execute'),
  'requisicao.conferir_limite preserva security definer e privilégios'
);

select * from finish();
rollback;
