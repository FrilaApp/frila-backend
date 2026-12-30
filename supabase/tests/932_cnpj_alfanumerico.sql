-- Fonte oficial: manual da Receita/Serpro, páginas 3–4.
-- https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/documentos-tecnicos/cnpj/manual-dv-cnpj.pdf
-- Exemplo oficial de DV: 12.ABC.345/01DE-35. Demais entradas são sintéticas
-- ou regressões da suíte 778; não representam consulta cadastral.
begin;
select plan(91);

select is(privado.normalizar_documento(null), null::text, 'normalização: 1');

select is(privado.normalizar_documento(''), ''::text, 'normalização: 2');

select is(privado.normalizar_documento(' 12.abc.345/01de-35 '), '12ABC34501DE35'::text, 'normalização: 3');

select is(privado.normalizar_documento(E'12.abc.345/01de-35\t\n'), E'12ABC34501DE35\t\n'::text, 'normalização: 4');

select is(privado.normalizar_documento('529.982.247-25'), '52998224725'::text, 'normalização: 5');

select is(privado.normalizar_documento('11.222.333/0001-81'), '11222333000181'::text, 'normalização: 6');

select is(privado.normalizar_documento('12@abc34501de35'), '12@ABC34501DE35'::text, 'normalização: 7');

select is(privado.documento_valido('12ABC34501DE35'), true, 'validação 12ABC34501DE35');

select is(privado.documento_valido('52998224725'), true, 'validação 52998224725');

select is(privado.documento_valido('00000000191'), true, 'validação 00000000191');

select is(privado.documento_valido('11222333000181'), true, 'validação 11222333000181');

select is(privado.documento_valido('00000000000604'), true, 'validação 00000000000604');

select is(privado.documento_valido('04252011000110'), true, 'validação 04252011000110');

select is(privado.documento_valido('12ABC34501DE25'), false, 'validação 12ABC34501DE25');

select is(privado.documento_valido('12ABC34501DE34'), false, 'validação 12ABC34501DE34');

select is(privado.documento_valido('12ABC34501DEA5'), false, 'validação 12ABC34501DEA5');

select is(privado.documento_valido('12ABC34501DE3A'), false, 'validação 12ABC34501DE3A');

select is(privado.documento_valido('12abc34501de35'), false, 'validação 12abc34501de35');

select is(privado.documento_valido('12.ABC.345/01DE-35'), false, 'validação 12.ABC.345/01DE-35');

select is(privado.documento_valido('12ABC34501DE3'), false, 'validação 12ABC34501DE3');

select is(privado.documento_valido('12ABC34501DE350'), false, 'validação 12ABC34501DE350');

select is(privado.documento_valido('12@BC34501DE35'), false, 'validação 12@BC34501DE35');

select is(privado.documento_valido('12ÁBC34501DE35'), false, 'validação 12ÁBC34501DE35');

select is(privado.documento_valido('5299822472A'), false, 'validação 5299822472A');

select is(privado.documento_valido('52998224724'), false, 'validação 52998224724');

select is(privado.documento_valido('11222333000182'), false, 'validação 11222333000182');

select is(privado.documento_valido(''), false, 'validação vazio');

select is(privado.documento_valido('AAAAAAAAAAAAAA'), false, 'letras nos DVs: regex recusa antes da regra de todos iguais');

select is(privado.documento_valido('00000000000'), false, 'validação 00000000000');

select is(privado.documento_valido('11111111111'), false, 'validação 11111111111');

select is(privado.documento_valido('22222222222'), false, 'validação 22222222222');

select is(privado.documento_valido('33333333333'), false, 'validação 33333333333');

select is(privado.documento_valido('44444444444'), false, 'validação 44444444444');

select is(privado.documento_valido('55555555555'), false, 'validação 55555555555');

select is(privado.documento_valido('66666666666'), false, 'validação 66666666666');

select is(privado.documento_valido('77777777777'), false, 'validação 77777777777');

select is(privado.documento_valido('88888888888'), false, 'validação 88888888888');

select is(privado.documento_valido('99999999999'), false, 'validação 99999999999');

select is(privado.documento_valido('00000000000000'), false, 'zeros passam no regex numérico e são recusados pela regra de todos iguais');

select is(privado.documento_valido('11111111111111'), false, 'validação 11111111111111');

select is(privado.documento_valido('22222222222222'), false, 'validação 22222222222222');

select is(privado.documento_valido('33333333333333'), false, 'validação 33333333333333');

select is(privado.documento_valido('44444444444444'), false, 'validação 44444444444444');

select is(privado.documento_valido('55555555555555'), false, 'validação 55555555555555');

select is(privado.documento_valido('66666666666666'), false, 'validação 66666666666666');

select is(privado.documento_valido('77777777777777'), false, 'validação 77777777777777');

select is(privado.documento_valido('88888888888888'), false, 'validação 88888888888888');

select is(privado.documento_valido('99999999999999'), false, 'validação 99999999999999');

select is(privado.documento_valido(null), false, 'validador recusa NULL');

select ok(privado.documento_valido(privado.normalizar_documento(' 12.abc.345/01de-35 ')), 'normalizar e validar o exemplo oficial');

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

-- a1: contratante que cadastra · a2: outro contratante · p1: profissional
select pg_temp.autenticar('e0000000-0000-4000-8000-0000000000a1','dona@t.test');
select pg_temp.autenticar('e0000000-0000-4000-8000-0000000000a2','outro@t.test');
select pg_temp.autenticar('e0000000-0000-4000-8000-0000000000b1','garcom@t.test');

select pg_temp.como('e0000000-0000-4000-8000-0000000000a1',
  $$ select public.criar_conta('contratante','Dona do Bar',null,'1980-01-01','2026-09-22') $$);
select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $$ select public.criar_conta('contratante','Outro Dono',null,'1981-01-01','2026-09-22') $$);
select pg_temp.como('e0000000-0000-4000-8000-0000000000b1',
  $$ select public.criar_conta('profissional','Garçom',null,'1995-01-01','2026-09-22') $$);


create temp table casa_alfa as select pg_temp.como('e0000000-0000-4000-8000-0000000000a1',
  $$ select public.cadastrar_estabelecimento('Casa Sintética Alfa',' 12.abc.345/01de-35 ',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $$) as j;

select is((select j->>'documento' from casa_alfa), '12ABC34501DE35', 'RPC retorna CNPJ canônico');

select is((select documento from public.estabelecimento where id = (select (j->>'id')::uuid from casa_alfa)), '12ABC34501DE35', 'CHECK aceita e armazenamento preserva letras');

select is(pg_temp.como('e0000000-0000-4000-8000-0000000000a1',
  $$ select public.cadastrar_estabelecimento('Casa Sintética Alfa','12ABC34501DE35',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $$)->>'id',
  (select j->>'id' from casa_alfa), 'repetição canônica do mesmo dono é idempotente');

-- A recusa por documento não levanta exceção (20261225300000): sai o status de response.status e o corpo de sempre.
create function pg_temp.recusa_de_documento(conta uuid, comando text) returns text language plpgsql as $f$
declare r jsonb;
begin
  perform set_config('response.status', '', true);
  r := pg_temp.como(conta, comando);
  return coalesce(nullif(current_setting('response.status', true), ''), '200') || ' ' || r::text;
end $f$;
create function pg_temp.corpo_409() returns text language sql as $f$
  select '409 ' || '{"code":"documento_ja_cadastrado","message":"documento_ja_cadastrado","details":null,"hint":null}'::jsonb::text
$f$;

select is(
  pg_temp.recusa_de_documento('e0000000-0000-4000-8000-0000000000a2',
    $x$ select public.cadastrar_estabelecimento('Outra Casa','12.abc.345/01de-35',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$),
  pg_temp.corpo_409(),
  'máscara/caixa não permitem duplicar documento de outro dono');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Outra Casa','12.ABC.345/01DE-34',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'DV errado é rejeitado pela RPC antes da persistência');

select ok(not has_function_privilege('anon', 'privado.normalizar_documento(text)', 'execute'), 'normalizador não concede execução anônima');

select ok(not has_function_privilege('authenticated', 'privado.normalizar_documento(text)', 'execute'), 'normalizador é auxiliar privado da RPC');

-- Casos adicionais DOC-01..08. Os DVs sintéticos foram calculados fora do banco
-- com ASCII - 48 e os pesos do manual; valores literais evitam oráculo circular.
select ok(privado.documento_valido('ZABCDEFGHIJK26'), 'sintético calculado pelo manual: ZABCDEFGHIJK26');

select ok(privado.documento_valido('ZABCDEF0000408'), 'sintético calculado pelo manual: ZABCDEF0000408');

select ok(privado.documento_valido('ZABCDEF0000670'), 'sintético calculado pelo manual: ZABCDEF0000670');

select ok(privado.documento_valido('ZABCDEF0004900'), 'sintético calculado pelo manual: ZABCDEF0004900');

select ok(privado.documento_valido('Z2345678000124'), 'sintético Z na posição 1: Z2345678000124');

select ok(privado.documento_valido('1Z345678000134'), 'sintético Z na posição 2: 1Z345678000134');

select ok(privado.documento_valido('12Z45678000126'), 'sintético Z na posição 3: 12Z45678000126');

select ok(privado.documento_valido('123Z5678000108'), 'sintético Z na posição 4: 123Z5678000108');

select ok(privado.documento_valido('1234Z678000163'), 'sintético Z na posição 5: 1234Z678000163');

select ok(privado.documento_valido('12345Z78000174'), 'sintético Z na posição 6: 12345Z78000174');

select ok(privado.documento_valido('123456Z8000166'), 'sintético Z na posição 7: 123456Z8000166');

select ok(privado.documento_valido('1234567Z000130'), 'sintético Z na posição 8: 1234567Z000130');

select ok(privado.documento_valido('12345678Z00188'), 'sintético Z na posição 9: 12345678Z00188');

select ok(privado.documento_valido('123456780Z0160'), 'sintético Z na posição 10: 123456780Z0160');

select ok(privado.documento_valido('1234567800Z141'), 'sintético Z na posição 11: 1234567800Z141');

select ok(privado.documento_valido('12345678000Z42'), 'sintético Z na posição 12: 12345678000Z42');

select is(privado.documento_valido('1234567890'), false, 'regex recusa tamanho/letra no CPF: 1234567890');

select is(privado.documento_valido('123456789012'), false, 'regex recusa tamanho/letra no CPF: 123456789012');

select is(privado.documento_valido('5299A224725'), false, 'regex recusa tamanho/letra no CPF: 5299A224725');

select ok(has_function_privilege('service_role', 'privado.normalizar_documento(text)', 'execute'), 'service_role pode normalizar documento');

select throws_ok($$ select convert_from(decode('00', 'hex'), 'UTF8') $$, '22021', null, 'LIMITE: NUL é rejeitado pelo tipo text antes da RPC');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', E'12ABC34501DE35\n',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa LF com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', E'12ABC34501DE35\r',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa CR com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', E'12ABC34501DE35\t',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa TAB com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', '12ABC34501DE35' || chr(1),
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa SOH com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', '12ABC34501DE35' || chr(127),
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa DEL com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', '12ABC34501DE35' || chr(160),
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa espaço não ASCII com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', '12@abc.345/01de-35',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa arroba com 422 documento');

select throws_ok($$ select pg_temp.como('e0000000-0000-4000-8000-0000000000a2',
  $x$ select public.cadastrar_estabelecimento('Casa Sintética', ' .-/ ',
       'outro','Endereço sintético','{"latitude":-15.78,"longitude":-47.88}') $x$) $$,
  'PGRST', '{"code" : "campo_obrigatorio", "message" : "campo_obrigatorio", "details" : "documento", "hint" : null}',
  'RPC recusa só máscara com 422 documento');

select throws_ok($$ update public.estabelecimento set documento = '12abc34501de35'
  where id = (select (j->>'id')::uuid from casa_alfa) $$,
  '23514', null, 'CHECK direto recusa minúsculas');

select throws_ok($$ update public.estabelecimento set documento = '12ABC34501DE3A'
  where id = (select (j->>'id')::uuid from casa_alfa) $$,
  '23514', null, 'CHECK direto recusa letra nos DVs');

select throws_ok($$ update public.estabelecimento set documento = '5299A224725'
  where id = (select (j->>'id')::uuid from casa_alfa) $$,
  '23514', null, 'CHECK direto recusa letra no CPF');

select throws_ok($$ update public.estabelecimento set documento = '12.ABC.345/01DE-35'
  where id = (select (j->>'id')::uuid from casa_alfa) $$,
  '23514', null, 'CHECK direto recusa pontuação');

-- Prova exaustiva dos controles ASCII representáveis em text (1..31 e DEL).
-- Além do envelope, verifica o status entregue pelo banco ao PostgREST.
create function pg_temp.recusa_controle(doc text) returns boolean
language plpgsql as $$
declare mensagem text; detalhe text;
begin
  perform pg_temp.como('e0000000-0000-4000-8000-0000000000a2', format(
    'select public.cadastrar_estabelecimento(%L, %L, %L, %L, %L::jsonb)',
    'Casa Sintética', doc, 'outro', 'Endereço sintético',
    '{"latitude":-15.78,"longitude":-47.88}'));
  return false;
exception when sqlstate 'PGRST' then
  get stacked diagnostics mensagem = message_text, detalhe = pg_exception_detail;
  return (detalhe::jsonb->>'status') = '422'
     and (mensagem::jsonb->>'details') = 'documento';
end $$;
select ok((select bool_and(pg_temp.recusa_controle('12ABC34501DE35' || chr(c)))
             from (select generate_series(1, 31) as c union all select 127) controles),
          'RPC recusa todos os controles ASCII representáveis com 422 documento');

select * from finish();
rollback;
