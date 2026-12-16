begin;
select plan(15);

create function pg_temp.autenticar_934(conta uuid, email text) returns void
language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', conta, 'authenticated', 'authenticated',
          email, now(), '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false)
  on conflict (id) do nothing;
end $$;

create function pg_temp.como_934(conta uuid, sql text) returns jsonb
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

-- A ausência do pepper é traduzida sem tentativa de fallback ou hash alternativo.
delete from vault.secrets where name = 'documento_pepper';
select is((privado.resolver_login_por_documento('52998224725', repeat('a', 64))->>'status'), '503',
  'resolução sem pepper falha fechada com 503');
select is((privado.resolver_login_por_documento('52998224724', repeat('a', 64))->>'status'), '422',
  'documento inválido é recusado antes de calcular HMAC');
select vault.create_secret('pepper-sintetico-934', 'documento_pepper');

-- Seis membros candidatos pela casa; o primeiro também tem o mesmo documento pessoal.
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000001', 'admin@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000002', 'operador1@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000003', 'operador2@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000004', 'operador3@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000005', 'operador4@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000006', 'operador5@example.test');
select pg_temp.autenticar_934('e9340000-0000-4000-8000-000000000007', 'conta-excluida@example.test');

select pg_temp.como_934('e9340000-0000-4000-8000-000000000001',
  $$ select public.criar_conta('contratante','Administrador',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000002',
  $$ select public.criar_conta('contratante','Operador 1',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000003',
  $$ select public.criar_conta('contratante','Operador 2',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000004',
  $$ select public.criar_conta('contratante','Operador 3',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000005',
  $$ select public.criar_conta('contratante','Operador 4',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000006',
  $$ select public.criar_conta('contratante','Operador 5',null,'1990-01-01','2026-12-16') $$);
select pg_temp.como_934('e9340000-0000-4000-8000-000000000007',
  $$ select public.criar_conta('contratante','Conta Pessoal Excluída',null,'1990-01-01','2026-12-16') $$);

create temporary table casa_934 as
select pg_temp.como_934('e9340000-0000-4000-8000-000000000001',
  $$ select public.cadastrar_estabelecimento('Casa Login','12ABC34501DE35','food_service',
       'Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $$) as j;
insert into public.membro_estabelecimento(usuario_id, estabelecimento_id, papel)
select ids.id, (h.j->>'id')::uuid, 'operador'
  from casa_934 h
  cross join (values
    ('e9340000-0000-4000-8000-000000000002'::uuid),
    ('e9340000-0000-4000-8000-000000000003'::uuid),
    ('e9340000-0000-4000-8000-000000000004'::uuid),
    ('e9340000-0000-4000-8000-000000000005'::uuid),
    ('e9340000-0000-4000-8000-000000000006'::uuid)
  ) as ids(id);

update public.usuario
   set criado_em = case id
     when 'e9340000-0000-4000-8000-000000000001' then '2026-01-01'::timestamptz
     when 'e9340000-0000-4000-8000-000000000002' then '2026-01-02'::timestamptz
     when 'e9340000-0000-4000-8000-000000000003' then '2026-01-03'::timestamptz
     when 'e9340000-0000-4000-8000-000000000004' then '2026-01-04'::timestamptz
     when 'e9340000-0000-4000-8000-000000000005' then '2026-01-05'::timestamptz
     when 'e9340000-0000-4000-8000-000000000006' then '2026-01-06'::timestamptz
     else criado_em end
 where id in (
   'e9340000-0000-4000-8000-000000000001', 'e9340000-0000-4000-8000-000000000002',
   'e9340000-0000-4000-8000-000000000003', 'e9340000-0000-4000-8000-000000000004',
   'e9340000-0000-4000-8000-000000000005', 'e9340000-0000-4000-8000-000000000006'
 );

select pg_temp.como_934('e9340000-0000-4000-8000-000000000001',
  $$ select public.informar_documento('12ABC34501DE35') $$);
select is((select count(*)::int from privado.identificador_documento
            where usuario_id = 'e9340000-0000-4000-8000-000000000001'
              and documento_hmac = privado.documento_hmac('12ABC34501DE35')), 2,
  'a mesma conta pode aparecer pelas origens pessoal e casa');
select is((pg_temp.como_934('e9340000-0000-4000-8000-000000000001',
  $$ select public.informar_documento('12.ABC.345/01DE-35') $$)->>'documento_mascarado'), '**.***.***/****-**',
  'reenviar o mesmo documento mantém resposta idempotente sob o lock da conta');
select ok(position('for update' in lower(pg_get_functiondef('public.informar_documento(text)'::regprocedure))) > 0,
  'informar_documento serializa chamadas concorrentes bloqueando a linha do usuário');

create temporary table resolucao_934 as
select privado.resolver_login_por_documento('12.ABC.345/01DE-35', repeat('a', 64)) as r;
select is((select jsonb_array_length(r->'candidatas') from resolucao_934), 5,
  'resolução deduplica e aplica K=5 às seis contas da casa');
select is((select array_agg(x->>'usuario_id' order by ord)
            from resolucao_934 cross join lateral jsonb_array_elements(r->'candidatas') with ordinality t(x, ord)),
          array['e9340000-0000-4000-8000-000000000001','e9340000-0000-4000-8000-000000000002',
                'e9340000-0000-4000-8000-000000000003','e9340000-0000-4000-8000-000000000004',
                'e9340000-0000-4000-8000-000000000005'],
  'ordena por criado_em ascendente e id; a sexta conta usa e-mail');

select is((select bool_and((privado.resolver_login_por_documento('12ABC34501DE35', repeat('b', 64))->>'status') = '200')
            from generate_series(1, 10)), true, 'as primeiras dez tentativas do mesmo documento/IP passam');
select is((privado.resolver_login_por_documento('12ABC34501DE35', repeat('b', 64))->>'status'), '429',
  'a 11ª tentativa do mesmo documento/IP responde 429');
select is((select coalesce(sum(contagem), 0)::int from privado.rate_limit_auth
            where chave = 'auth:senha:documento-global:' || encode(privado.documento_hmac('12ABC34501DE35'), 'hex')),
          11, 'bloqueio do balde documento/IP não consome o limite global');
select is((privado.resolver_login_por_documento('12ABC34501DE35', repeat('c', 64))->>'status'), '200',
  'outro IP continua permitido para o mesmo documento');

select pg_temp.como_934('e9340000-0000-4000-8000-000000000007',
  $$ select public.informar_documento('52998224725') $$);
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora()
 where id = 'e9340000-0000-4000-8000-000000000007';
select is(jsonb_array_length(privado.resolver_login_por_documento('52998224725', repeat('d', 64))->'candidatas'), 0,
  'após exclusão/anonimização o documento pessoal não resolve mais uma conta');
select is((select bool_and((privado.resolver_login_por_documento('52998224725', lpad(to_hex(i), 64, '0'))->>'status') = '200')
            from generate_series(1, 99) i), true, 'cem tentativas globais do documento passam com IPs distintos');
select is((privado.resolver_login_por_documento('52998224725', lpad(to_hex(100), 64, '0'))->>'status'), '429',
  'a 101ª tentativa global por documento responde 429');

select throws_ok(
  $$ select pg_temp.como_934('e9340000-0000-4000-8000-000000000002',
       $x$ select public.informar_documento('52998224725') $x$) $$,
  'PGRST',
  '{"code" : "perfil_incompativel", "message" : "perfil_incompativel", "details" : null, "hint" : null}',
  'operador não consegue informar documento da conta');

select * from finish();
rollback;
