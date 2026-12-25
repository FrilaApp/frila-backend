-- 979_alerta_do_limite_de_documento.sql
--
-- Alerta próprio para o limite de tentativas ao informar o documento (20261225150000). Chama só a função do limite e o vigia:
-- nenhum documento entra aqui.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-02-09 12:35:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-979a';
select plan(19);
delete from privado.falha_execucao;
delete from privado.alerta_emitido;
delete from privado.rate_limit_auth;
delete from pgmq.q_email;
select vault.create_secret(repeat('cd', 32), 'ip_visitante_hmac_a');

-- A chave da contagem: no IPv6, a rede é o /64.
create function pg_temp.rede(ip text) returns text language sql as
  $$ select 'documento:rede:' || encode(sha256(convert_to(case when family(ip::inet) = 6 then network(set_masklen(ip::inet, 64))::text else ip end, 'UTF8')), 'hex') $$;
-- Uma tentativa, com a conta dada, pela conexão dada; com a_web = true, vai junto uma assinatura da web que não vale.
create function pg_temp.tentar(n integer, ip text, a_web boolean default false) returns boolean language plpgsql as $$
begin
  perform set_config('request.headers', case when a_web
    then json_build_object('cf-connecting-ip', ip, 'x-frila-ip-visitante', '203.0.113.80',
           'x-frila-ip-carimbo', floor(extract(epoch from clock_timestamp()))::bigint::text, 'x-frila-ip-assinatura', 'v1;k=a;' || repeat('0', 64))::text
    else json_build_object('cf-connecting-ip', ip)::text end, true);
  return privado.limite_de_documento_excedido(('e979a000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid);
end $$;
create function pg_temp.na_metade(ip text, n integer, a_web boolean default false) returns boolean language plpgsql as $$
begin
  perform pg_temp.tentar(n, ip, a_web);
  update privado.rate_limit_auth set contagem = 99 where chave = pg_temp.rede(ip);
  return pg_temp.tentar(n + 100, ip, a_web);
end $$;
create function pg_temp.avisos() returns text language sql as
  $$ select coalesce(string_agg(codigo, ' ' order by codigo), '-') from privado.falha_execucao where origem = 'limite_documento' $$;
create function pg_temp.alertado(c text) returns boolean language sql as
  $$ select exists (select 1 from privado.alerta_emitido where codigo = c and ultimo_em = privado.agora()) $$;

-- Um alerta de outra origem saiu há 10 minutos, e outra conexão já gastou o aviso da hora dela.
insert into privado.alerta_emitido (codigo, ultimo_em) values ('falha_execucao_edge_function', privado.agora() - interval '10 minutes');
select is(pg_temp.na_metade('198.51.100.60', 1), false, 'uma conexão chega à metade e segue');
select is(pg_temp.avisos(), 'contagem_na_metade', 'com o aviso dela');
select pg_temp.na_metade('198.51.100.61', 2);
select is(pg_temp.avisos(), 'contagem_na_metade', 'uma segunda, na mesma hora, não repete');
select pg_temp.na_metade('198.51.100.62', 3, true);
select is(pg_temp.avisos(), 'contagem_na_metade contagem_na_metade_web', 'a da assinatura que não vale tem a vez dela');
select pg_temp.na_metade('198.51.100.63', 4, true);
select is(pg_temp.avisos(), 'contagem_na_metade contagem_na_metade_web', 'e uma só vez por hora');
select privado.verificar_saude();
select ok(pg_temp.alertado('limite_documento_contagem_na_metade'), 'alerta próprio, apesar do alerta de outra origem há 10 minutos');
select ok(pg_temp.alertado('limite_documento_contagem_na_metade_web'), 'e o da web, separado');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'alerta' and message ->> 'codigo' like 'limite\_documento\_%'), 2, 'os dois vão para a fila da equipe');

-- As nossas linhas não acendem nem gastam o alerta das outras falhas.
delete from privado.alerta_emitido;
select privado.verificar_saude();
select ok(not pg_temp.alertado('falha_execucao_edge_function'), 'o alerta geral não acende por causa do limite');
insert into privado.falha_execucao (origem, codigo, criada_em) values ('outra_origem', 'falha_sintetica', privado.agora());
select privado.verificar_saude();
select ok(pg_temp.alertado('falha_execucao_edge_function'), 'e continua acendendo pelas outras');

-- Endereço que não veio: código próprio também.
delete from privado.falha_execucao;
delete from privado.alerta_emitido;
select set_config('request.headers', '', true);
select is(privado.limite_de_documento_excedido('e979a000-0000-4000-8000-000000000009'), false, 'sem o endereço, segue');
select privado.verificar_saude();
select ok(pg_temp.alertado('limite_documento_rede_nao_conhecida'), 'com o alerta próprio');
select is((select count(*)::int from privado.falha_execucao where origem = 'limite_documento' and detalhes is not null), 0, 'nenhum aviso leva dado');
select ok(not has_function_privilege('authenticated', 'privado.limite_de_documento_excedido(uuid)', 'execute'), 'a função não é do app');

-- A rede de saída dos Workers conta como web para o aviso, mesmo sem cabeçalho da web, e com a vez das outras já gasta.
delete from privado.falha_execucao;
delete from privado.alerta_emitido;
delete from privado.rate_limit_auth;
delete from pgmq.q_email;
select pg_temp.na_metade('198.51.100.70', 5);
select is(pg_temp.avisos(), 'contagem_na_metade', 'as outras conexões já gastaram a vez delas');
select is(pg_temp.na_metade('2a06:98c0:3600::103', 6), false, 'pela rede de Workers, sem cabeçalho da web, segue');
select is(pg_temp.avisos(), 'contagem_na_metade contagem_na_metade_web', 'com o aviso e o código da web');
select is((select sum(contagem)::int from privado.rate_limit_auth where chave = pg_temp.rede('2a06:98c0:3600::103')), 100, 'a contagem é a de qualquer rede');

-- As outras origens continuam no alerta geral, todas, e só elas.
insert into privado.falha_execucao (origem, codigo, criada_em)
select o, 'falha_sintetica', privado.agora() from unnest(array['executar_retencao_diaria', 'enviar_email', 'saude']) o;
select privado.verificar_saude();
select is((select (message ->> 'valor')::int from pgmq.q_email where message ->> 'codigo' = 'falha_execucao_edge_function'), 3,
  'o alerta geral conta as três de outras origens, e nenhuma do limite');

select * from finish();
rollback;
