-- Documento da conta: limite de tentativas ao informar e operações do suporte (20261224280000).
begin;
select plan(78);
-- Fora dos primeiros 10 minutos da hora, para a janela de 1 hora não se confundir com uma menor.
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-12 12:35:00+00', true);

create function pg_temp.conta_979(n integer) returns uuid language sql immutable as
  $$ select ('e9790000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.conta_979(n), 'authenticated', 'authenticated',
       'doc979-' || n || '@example.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from generate_series(1, 40) n;

-- Devolve {status, corpo}, tanto da recusa por exceção como da que responde por response.status.
create function pg_temp.chama_979(n integer, comando text, ip text default null, cabecalhos jsonb default null) returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('response.status', '', true);
  perform set_config('request.headers', coalesce(cabecalhos::text, case when ip is null then '' else json_build_object('cf-connecting-ip', ip)::text end), true);
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.conta_979(n), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute comando into r;
    reset role;
    return jsonb_build_object('status', coalesce(nullif(current_setting('response.status', true), ''), '200')::int, 'corpo', r);
  exception when others then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    reset role;
    -- Erro que não é recusa nossa sai com o código do banco.
    if msg !~ '^\s*\{' then return jsonb_build_object('status', sqlstate, 'corpo', null); end if;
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

select is((select distinct janela from privado.rate_limit_auth where chave = 'documento:conta:' || pg_temp.conta_979(2)),
  '2027-01-12 12:00:00+00'::timestamptz, 'a contagem é por hora cheia');

-- Por rede, somando contas diferentes: 200 por hora. A equipe inteira cabe; a 201ª tentativa espera a hora seguinte.
create function pg_temp.rede_979(rede text) returns text language sql as $$ select 'documento:rede:' || encode(sha256(convert_to(rede, 'UTF8')), 'hex') $$;
select pg_temp.informar_979(4, '52998224725', '203.0.113.9');
select is(pg_temp.contagem_979(pg_temp.rede_979('203.0.113.9')), 1, 'a tentativa conta na rede');
update privado.rate_limit_auth set contagem = 199 where chave = pg_temp.rede_979('203.0.113.9');
select is(pg_temp.informar_979(5, '52998224725', '203.0.113.9') ->> 'status', '409', 'a 200ª tentativa da rede passa');
select is(pg_temp.informar_979(6, '52998224725', '203.0.113.9') ->> 'status', '429', 'a 201ª é recusada');
select is(pg_temp.chama_979(31, 'select public.criar_conta(''profissional'', ''Pessoa Inventada'', null, ''1990-01-01'', ''2026-12-16'', null, null)', '203.0.113.9') ->> 'status',
  '200', 'nessa rede, o cadastro sem documento continua aberto');
select is(pg_temp.informar_979(7, '52998224725', '203.0.113.10') ->> 'status', '409', 'outra rede segue');
select is((select distinct janela from privado.rate_limit_auth where chave = pg_temp.rede_979('203.0.113.9')),
  '2027-01-12 12:00:00+00'::timestamptz, 'a contagem da rede também é por hora cheia');
select pg_temp.informar_979(17, '52998224725', '::ffff:203.0.113.60');
select is(pg_temp.contagem_979(pg_temp.rede_979('203.0.113.60')), 1, 'IPv4 escrito dentro de IPv6 conta na rede do IPv4');
select pg_temp.informar_979(8, '52998224725', '2001:db8:1:2::1'), pg_temp.informar_979(9, '52998224725', '2001:db8:1:2:ffff::9'), pg_temp.informar_979(10, '52998224725', '2001:db8:1:3::1');
select is(pg_temp.contagem_979(pg_temp.rede_979('2001:db8:1:2::/64')), 2, 'no IPv6, a rede é o /64');
select is(pg_temp.informar_979(11, '52998224725', 'isto não é endereço') ->> 'status', '429', 'endereço presente e que não se lê: 429');

-- Pela web: o endereço assinado; sem assinatura válida, o do servidor da web não vale.
select vault.create_secret(repeat('ab', 32), 'ip_visitante_hmac_a');
create function pg_temp.pela_web_979(n integer, visitante text, valida boolean) returns jsonb language plpgsql as $$
declare v_c text := floor(extract(epoch from clock_timestamp()))::bigint::text;
begin
  return pg_temp.chama_979(n, 'select public.informar_documento(''52998224725'')', null, jsonb_build_object('cf-connecting-ip', '198.51.100.1',
    'x-frila-ip-visitante', visitante, 'x-frila-ip-carimbo', v_c, 'x-frila-ip-assinatura', 'v1;k=a;' || case when valida
      then encode(extensions.hmac(convert_to('v1|' || visitante || '|' || v_c || '|' || pg_temp.conta_979(n), 'UTF8'), convert_to(repeat('ab', 32), 'UTF8'), 'sha256'), 'hex')
      else repeat('0', 64) end));
end $$;
select is(pg_temp.pela_web_979(12, '203.0.113.50', true) ->> 'status', '409', 'pela web, com assinatura válida');
select is(pg_temp.contagem_979(pg_temp.rede_979('203.0.113.50')), 1, 'conta na rede do visitante');
select is(pg_temp.pela_web_979(13, '203.0.113.51', false) ->> 'status', '409', 'pela web, com assinatura que não confere');
select is(pg_temp.contagem_979(pg_temp.rede_979('203.0.113.51')) || ' ' || pg_temp.contagem_979(pg_temp.rede_979('198.51.100.1')), '0 1',
  'sem assinatura que valha, conta pelo endereço da conexão');
select is(pg_temp.contagem_979('documento:conta:' || pg_temp.conta_979(13)), 1, 'mas conta na conta');
select is((select count(*)::int from privado.rate_limit_auth where chave ~ '203\.0\.113|2001:db8|52998224725'), 0,
  'a contagem não guarda o endereço nem o documento');

-- A contagem vale também quando a rede não é conhecida. Daqui até o fim da seção a validação do número é SIMULADA, só nesta
-- transação: entra um texto obviamente falso, e nenhum documento.
create temp table validador_979 as select pg_get_functiondef('privado.documento_valido(text)'::regprocedure) as d;
create or replace function privado.documento_valido(doc text) returns boolean language sql immutable set search_path = '' as 'select true';
delete from privado.rate_limit_auth where chave like 'documento:rede:%';
delete from privado.falha_execucao where origem = 'limite_documento';
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.conta_979(n), 'authenticated', 'authenticated',
       'doc979-' || n || '@example.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false
  from generate_series(41, 43) n;
select pg_temp.criar_979(n, null) from generate_series(41, 43) n;
delete from privado.rate_limit_auth where chave like 'documento:aviso:%';

-- O status da RPC com os cabeçalhos dados, em texto (assim cabe chave repetida).
create function pg_temp.status_979(n integer, cabecalhos text) returns text language plpgsql as $$
declare v_doc text := 'FALSODOC' || lpad(n::text, 3, '0'); msg text; det text; r text;
begin
  perform set_config('response.status', '', true);
  perform set_config('request.headers', cabecalhos, true);
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.conta_979(n), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    perform public.informar_documento(v_doc);
    r := coalesce(nullif(current_setting('response.status', true), ''), '200');
    reset role;
    return r;
  exception when others then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    reset role;
    if msg !~ '^\s*\{' then return sqlstate; end if;
    return det::jsonb ->> 'status';
  end;
end $$;
create function pg_temp.conexao_979(ip text) returns text language sql as $$ select json_build_object('cf-connecting-ip', ip)::text $$;
create function pg_temp.assinado_979(n integer, conexao text, visitante text, valida boolean) returns text language plpgsql as $$
declare v_c text := floor(extract(epoch from clock_timestamp()))::bigint::text;
begin
  return json_build_object('cf-connecting-ip', conexao, 'x-frila-ip-visitante', visitante, 'x-frila-ip-carimbo', v_c,
    'x-frila-ip-assinatura', 'v1;k=a;' || case when valida
      then encode(extensions.hmac(convert_to('v1|' || visitante || '|' || v_c || '|' || pg_temp.conta_979(n), 'UTF8'), convert_to(repeat('ab', 32), 'UTF8'), 'sha256'), 'hex')
      else repeat('0', 64) end)::text;
end $$;
create function pg_temp.avisos_979(codigo_ text) returns integer language sql as
  $$ select count(*)::int from privado.falha_execucao where origem = 'limite_documento' and codigo = codigo_ $$;
create function pg_temp.na_conta_979(n integer) returns integer language sql as
  $$ select pg_temp.contagem_979('documento:conta:' || pg_temp.conta_979(n)) $$;

-- A mesma conexão, com e sem assinatura, soma na mesma cota.
select is(pg_temp.status_979(18, pg_temp.assinado_979(18, '198.51.100.20', '203.0.113.61', false)), '200', 'sem assinatura que valha: 200');
select is(pg_temp.status_979(19, pg_temp.conexao_979('198.51.100.20')), '200', 'a mesma conexão sem assinatura: 200');
select is(pg_temp.status_979(20, pg_temp.assinado_979(20, '198.51.100.99', '198.51.100.20', true)), '200', 'assinada, com o mesmo endereço: 200');
select is(pg_temp.contagem_979(pg_temp.rede_979('198.51.100.20')), 3, 'as três somam na mesma cota');
-- Duas conexões sem assinatura não se atrapalham.
update privado.rate_limit_auth set contagem = 200 where chave = pg_temp.rede_979('198.51.100.20');
select is(pg_temp.status_979(21, pg_temp.conexao_979('198.51.100.20')), '429', 'conexão com a cota cheia: 429');
select is(pg_temp.status_979(21, pg_temp.assinado_979(21, '198.51.100.21', '203.0.113.62', false)), '200', 'outra conexão segue: 200');

-- Endereço que não veio: conta à parte, não recusa e avisa uma vez só.
delete from privado.falha_execucao where origem = 'limite_documento';
select is(pg_temp.status_979(22, ''), '200', 'sem cabeçalho nenhum: 200');
select is(pg_temp.status_979(23, '{"user-agent": "teste"}'), '200', 'sem o endereço da conexão: 200');
select is(pg_temp.contagem_979('documento:rede:desconhecida'), 2, 'as duas contam à parte');
select is(pg_temp.avisos_979('rede_nao_conhecida'), 1, 'um aviso para as duas, gravado depois do fim das chamadas');
update privado.rate_limit_auth set contagem = 500 where chave = 'documento:rede:desconhecida';
select is(pg_temp.status_979(24, ''), '200', 'sem endereço, não recusa nem acima de 200');

-- Presente e ilegível: 429, sem contar em lugar nenhum.
create temp table antes_979 as select sum(contagem) as total from privado.rate_limit_auth;
select is(pg_temp.status_979(25, '{"cf-connecting-ip": ""}'), '429', 'vazio: 429');
select is(pg_temp.status_979(25, pg_temp.conexao_979('203.0.113.9, 198.51.100.7')), '429', 'dois endereços juntos: 429');
select is(pg_temp.status_979(25, pg_temp.conexao_979(repeat('9', 8000))), '429', 'muito longo: 429');
select is((select sum(contagem) from privado.rate_limit_auth), (select total from antes_979), 'a recusa não conta em nenhuma cota');
-- Cabeçalho repetido no pedido: vale o último, como o banco o lê. Cabeçalhos da web muito longos: conta pela conexão.
select is(pg_temp.status_979(25, '{"cf-connecting-ip": "198.51.100.30", "cf-connecting-ip": "198.51.100.31"}'), '200', 'repetido: 200');
select is(pg_temp.contagem_979(pg_temp.rede_979('198.51.100.30')) || ' ' || pg_temp.contagem_979(pg_temp.rede_979('198.51.100.31')), '0 1', 'conta no último');
select is(pg_temp.status_979(26, json_build_object('cf-connecting-ip', '198.51.100.32', 'x-frila-ip-visitante', repeat('9', 8000),
  'x-frila-ip-carimbo', repeat('1', 8000), 'x-frila-ip-assinatura', repeat('a', 8000))::text), '200', 'cabeçalhos da web muito longos: 200');
select is(pg_temp.contagem_979(pg_temp.rede_979('198.51.100.32')), 1, 'conta pela conexão');

-- Aos 100 numa conexão sem assinatura que valha, um aviso por hora, sem endereço nem conta.
delete from privado.falha_execucao where origem = 'limite_documento';
delete from privado.rate_limit_auth where chave like 'documento:aviso:%';
select pg_temp.status_979(27, pg_temp.conexao_979('198.51.100.40'));
update privado.rate_limit_auth set contagem = 98 where chave = pg_temp.rede_979('198.51.100.40');
select is(pg_temp.status_979(28, pg_temp.conexao_979('198.51.100.40')) || ' ' || pg_temp.avisos_979('contagem_na_metade'), '200 0', 'na 99ª, nada');
select is(pg_temp.status_979(29, pg_temp.conexao_979('198.51.100.40')) || ' ' || pg_temp.avisos_979('contagem_na_metade'), '200 1', 'na 100ª, o aviso fica gravado');
select pg_temp.status_979(41, pg_temp.conexao_979('198.51.100.40'));
update privado.rate_limit_auth set contagem = 150 where chave = pg_temp.rede_979('198.51.100.21');
select pg_temp.status_979(42, pg_temp.conexao_979('198.51.100.21'));
select is(pg_temp.avisos_979('contagem_na_metade'), 1, 'na mesma hora, um só, para qualquer conexão');
select is((select count(*)::int from privado.falha_execucao where origem = 'limite_documento' and detalhes is not null), 0, 'o aviso não leva dado nenhum');
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'limite_documento_contagem_na_metade' and ultimo_em = privado.agora()), 1, 'o vigia avisa com o código próprio');
delete from privado.falha_execucao where origem = 'limite_documento';
delete from privado.rate_limit_auth where chave like 'documento:aviso:%';
update privado.rate_limit_auth set contagem = 150 where chave = pg_temp.rede_979('198.51.100.21');
select is(pg_temp.status_979(43, pg_temp.assinado_979(40, '198.51.100.99', '198.51.100.21', true)) || ' ' || pg_temp.avisos_979('contagem_na_metade'), '200 0',
  'com assinatura que vale, sem aviso');

do $$ begin execute (select d from validador_979); end $$;
select ok(not privado.documento_valido('FALSODOC001'), 'a validação de verdade voltou');
delete from privado.rate_limit_auth where chave like 'documento:rede:%' or chave like 'documento:aviso:%';
delete from privado.falha_execucao where origem = 'limite_documento';

-- A operação responde sempre inteira e só pela sua rota.
select is(pg_temp.informar_979(14, '52998224725') -> 'corpo' ->> 'details', 'filtro', 'chamada com filtro é recusada') /* pgrst_call where */;
select is(pg_temp.criar_979(32, '52998224725') -> 'corpo' ->> 'details', 'filtro', 'também no cadastro com documento') /* pgrst_call where */;

select set_config('request.path', '/rpc/graphql', true);
select is(pg_temp.informar_979(15, '52998224725') ->> 'status', '422', 'por outra rota, a operação não responde');
select is(pg_temp.criar_979(35, '52998224725') ->> 'status', '422', 'nem o cadastro com documento');
select set_config('request.path', '/rpc/informar_documento', true);
select is(pg_temp.informar_979(15, '52998224725') ->> 'status', '409', 'pela sua rota, responde');
select set_config('request.path', '/rest/v1/rpc/informar_documento', true);
select is(pg_temp.informar_979(16, '52998224725') ->> 'status', '409', 'também com o prefixo da API');
select set_config('request.path', '/rpc/criar_conta', true);
select is(pg_temp.criar_979(35, '52998224725') ->> 'status', '409', 'e o cadastro, pela dele');
select set_config('request.path', '', true);

-- criar_conta: a mesma recusa, sem conta pela metade.
select is(pg_temp.criar_979(33, '52998224725') ->> 'status', '409', 'cadastro com documento de outra conta é recusado');
select is((select count(*)::int from public.usuario where id = pg_temp.conta_979(33)), 0, 'e não deixa conta criada');
select pg_temp.criar_979(33, '52998224725') from generate_series(1, 4);
select is(pg_temp.criar_979(33, '52998224725') ->> 'status', '429', 'o cadastro tem o mesmo limite');
select is(pg_temp.criar_979(33, null) ->> 'status', '200', 'e sem documento o cadastro continua aberto');
-- Cadastro que não pode ser gravado responde igual, com o documento em uso ou livre.
create function pg_temp.sem_gravar_979(n integer, doc text) returns text language sql as $$
  select pg_temp.chama_979(n, format('select public.criar_conta(''profissional'', ''Pessoa Inventada'', null, ''1990-01-01'', %L, null, %L)',
    (select string_agg(md5(i::text), '') from generate_series(1, 400) i), doc)) ->> 'status' $$;
select isnt(pg_temp.sem_gravar_979(34, '11144477735'), '200', 'cadastro com campo grande demais não é gravado');
select is(pg_temp.sem_gravar_979(34, '52998224725'), pg_temp.sem_gravar_979(34, '11144477735'), 'e a resposta não muda com o documento');

-- Suporte. As contas 30 e 36 são da Equipe Frila; a 29, não. A 36 é contratante, informou um CPF e é da casa com o mesmo CPF.
-- A 37 é da outra casa e não informou nada.
select pg_temp.chama_979(n, 'select public.criar_conta(''contratante'', ''Pessoa Inventada'', null, ''1990-01-01'', ''2026-12-16'')') from generate_series(36, 38) n;
select is(privado.conta_do_documento('529.982.247-25', 'contratante'), null, 'só no tipo de conta pedido');
select pg_temp.informar_979(36, '52998224725');
insert into privado.conta_equipe (usuario_id) values (pg_temp.conta_979(30)), (pg_temp.conta_979(36));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.conta_979(901), 'Casa Inventada', '52998224725', 'servico_domestico', 'Endereço inventado', 'POINT(-47.88 -15.79)', 'Plano Piloto'),
  (pg_temp.conta_979(902), 'Outra Casa Inventada', '11144477735', 'servico_domestico', 'Endereço inventado', 'POINT(-47.88 -15.79)', 'Plano Piloto')
on conflict (documento) do nothing;  -- a semente do banco local pode já ter uma casa com o número
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.conta_979(case e.documento when '52998224725' then 36 else 37 end), e.id, 'administrador'
  from public.estabelecimento e where e.documento in ('52998224725', '11144477735');
select is(privado.conta_do_documento('529.982.247-25', 'profissional'), pg_temp.conta_979(1), 'o suporte acha a conta que informou o documento');
select is(privado.conta_do_documento('111.444.777-35', 'contratante'), null, 'documento de casa não aponta conta');
create function pg_temp.retirar_979(n integer, motivo text, operador integer) returns jsonb language plpgsql as $$
declare msg text;
begin
  return privado.retirar_documento_da_conta(pg_temp.conta_979(n), motivo, pg_temp.conta_979(operador));
exception when others then get stacked diagnostics msg = message_text; return msg::jsonb;
end $$;
select is(pg_temp.retirar_979(36, 'porque sim', 30) ->> 'details', 'motivo', 'só os três motivos');
select is(pg_temp.retirar_979(36, 'correcao', 36) ->> 'code', 'campo_invalido', 'ninguém atende a própria conta');
select is(pg_temp.retirar_979(36, 'correcao', 40) ->> 'code', 'campo_invalido', 'operador tem de existir');
select is(pg_temp.retirar_979(36, 'correcao', 29) ->> 'code', 'sem_permissao', 'operador tem de ser da Equipe Frila');
select ok(pg_temp.retirar_979(36, 'contestado', 30) ? 'aviso', 'o suporte retira, e é avisado de que a casa usa o mesmo documento');
select is((select array_agg(origem) from privado.identificador_documento where usuario_id = pg_temp.conta_979(36)), array['estabelecimento'],
  'sai só o documento da conta; o da casa fica');
select is((select count(*)::int from public.ocorrencia where autor_id = pg_temp.conta_979(30) and tipo = 'suporte' and usuario_id is null
            and motivo = 'Retirada do documento da conta ' || pg_temp.conta_979(36) || ': contestado'), 1, 'a retirada fica registrada, sem o número');
select is((select u.estado || ' ' || (public.conta_em_json(u) ? 'documento_mascarado') from public.usuario u where u.id = pg_temp.conta_979(36)), 'ativa false',
  'a conta segue ativa, sem documento');
select is(pg_temp.informar_979(38, '52998224725') ->> 'status', '200', 'e o documento fica livre para outra conta');
select ok(not has_function_privilege('authenticated', 'privado.retirar_documento_da_conta(uuid,text,uuid)', 'execute')
      and not has_function_privilege('authenticated', 'privado.conta_do_documento(text,public.perfil_conta)', 'execute')
      and not has_function_privilege('anon', 'privado.limite_de_documento_excedido(uuid)', 'execute'),
  'nenhuma das operações é do app');

select * from finish();
rollback;
