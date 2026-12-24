-- Documento da conta: limite de tentativas ao informar e operações do suporte (20261224280000).
begin;
select plan(24);

create function pg_temp.conta_979(n integer) returns uuid language sql immutable as
  $$ select ('e9790000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.conta_979(n), 'authenticated', 'authenticated',
       'doc979-' || n || '@example.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from generate_series(1, 40) n;

-- Devolve {status, corpo}, tanto da recusa por exceção como da que responde por response.status.
create function pg_temp.chama_979(n integer, comando text, ip text default null) returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('response.status', '', true);
  perform set_config('request.headers', case when ip is null then '' else json_build_object('cf-connecting-ip', ip)::text end, true);
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.conta_979(n), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute comando into r;
    reset role;
    return jsonb_build_object('status', coalesce(nullif(current_setting('response.status', true), ''), '200')::int, 'corpo', r);
  exception when others then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    reset role;
    return jsonb_build_object('status', (det::jsonb ->> 'status')::int, 'corpo', msg::jsonb);
  end;
end $$;
create function pg_temp.informar_979(n integer, doc text, ip text default null) returns jsonb language sql as
  $$ select pg_temp.chama_979(n, format('select public.informar_documento(%L)', doc), ip) $$;
create function pg_temp.criar_979(n integer, doc text, ip text default null) returns jsonb language sql as
  $$ select pg_temp.chama_979(n, format('select public.criar_conta(''profissional'', ''Pessoa Inventada'', null, ''1990-01-01'', ''2026-12-16'', null, %L)', doc), ip) $$;
create function pg_temp.contagem_979(chave_ text) returns integer language sql as
  $$ select coalesce(sum(contagem), 0)::int from privado.rate_limit_auth where chave = chave_ $$;

select vault.create_secret('chave-inventada-979', 'documento_pepper');
select pg_temp.criar_979(n, null) from generate_series(1, 30) n;

-- A titular da linha 1 tem o documento; as outras contas tentam o mesmo.
select is(pg_temp.informar_979(1, '529.982.247-25') ->> 'status', '200', 'documento livre é aceito');
select is(pg_temp.informar_979(2, '52998224725') -> 'corpo',
  '{"code":"documento_ja_em_uso","message":"documento_ja_em_uso","details":null,"hint":null}'::jsonb,
  'documento de outra conta: o mesmo corpo de antes');
select is(pg_temp.informar_979(2, '52998224725') ->> 'status', '409', 'e o mesmo status de antes');
select is(pg_temp.contagem_979('documento:conta:' || pg_temp.conta_979(2)), 2, 'a tentativa recusada fica contada');
select is((select count(*)::int from privado.identificador_documento where usuario_id = pg_temp.conta_979(2)), 0,
  'a recusa não grava documento');
select pg_temp.informar_979(2, '52998224725') from generate_series(1, 3);
select is(pg_temp.informar_979(2, '52998224725') ->> 'status', '429', 'a 6ª tentativa da conta na mesma hora é recusada');
select is(pg_temp.informar_979(2, '11144477735') -> 'corpo' ->> 'code', 'limite_excedido', 'também com um documento livre');
select is((select count(*)::int from privado.identificador_documento where usuario_id = pg_temp.conta_979(2)), 0,
  'e nada é gravado acima do limite');

-- O que não conta.
select pg_temp.informar_979(1, '52998224725') from generate_series(1, 8);
select is(pg_temp.contagem_979('documento:conta:' || pg_temp.conta_979(1)), 1, 'repetir o próprio documento não conta');
select pg_temp.informar_979(3, '52998224724') from generate_series(1, 8);
select is(pg_temp.contagem_979('documento:conta:' || pg_temp.conta_979(3)), 0, 'número com dígito errado não conta');

-- Por endereço de rede, somando contas diferentes.
select pg_temp.informar_979(n, '52998224725', '203.0.113.9') from generate_series(4, 23) n;
select is(pg_temp.informar_979(24, '52998224725', '203.0.113.9') ->> 'status', '429', 'a 21ª tentativa do mesmo endereço é recusada');
select is(pg_temp.informar_979(25, '52998224725', '203.0.113.10') ->> 'status', '409', 'outro endereço segue');
select is((select count(*)::int from privado.rate_limit_auth where chave like '%203.0.113%' or chave like '%52998224725%'), 0,
  'a contagem não guarda o endereço nem o documento');

-- criar_conta: a mesma recusa, sem conta pela metade.
select is(pg_temp.criar_979(31, '52998224725') ->> 'status', '409', 'cadastro com documento de outra conta é recusado');
select is((select count(*)::int from public.usuario where id = pg_temp.conta_979(31)), 0, 'e não deixa conta criada');
select pg_temp.criar_979(31, '52998224725') from generate_series(1, 4);
select is(pg_temp.criar_979(31, '52998224725') ->> 'status', '429', 'o cadastro tem o mesmo limite');
select is(pg_temp.criar_979(31, null) ->> 'status', '200', 'e sem documento o cadastro continua aberto');

-- Suporte.
select is(privado.conta_do_documento('529.982.247-25', 'profissional'), pg_temp.conta_979(1), 'o suporte acha a conta do documento contestado');
select is(privado.conta_do_documento('529.982.247-25', 'contratante'), null, 'só no tipo de conta pedido');
select throws_ok(format('select privado.retirar_documento_da_conta(%L, ''correcao'', %L)', pg_temp.conta_979(1), pg_temp.conta_979(1)),
  '22023', null, 'ninguém atende a própria conta');
select is(privado.retirar_documento_da_conta(pg_temp.conta_979(1), 'contestado', pg_temp.conta_979(30)) ->> 'motivo', 'contestado',
  'o suporte retira o documento');
select is((select public.conta_em_json(u) ->> 'falta_documento' from public.usuario u where u.id = pg_temp.conta_979(1)), 'true',
  'a conta segue ativa, sem documento');
select is(pg_temp.informar_979(26, '52998224725') ->> 'status', '200', 'e o documento fica livre para outra conta');
select ok(not has_function_privilege('authenticated', 'privado.retirar_documento_da_conta(uuid,text,uuid)', 'execute')
      and not has_function_privilege('authenticated', 'privado.conta_do_documento(text,public.perfil_conta)', 'execute')
      and not has_function_privilege('anon', 'privado.limite_de_documento_excedido(uuid)', 'execute'),
  'nenhuma das operações é do app');

select * from finish();
rollback;
