-- 992_valores_para_comparar.sql
--
-- A tabela da convenção coletiva para comparar ao publicar a vaga (20261225100000): só texto de apoio, desligada por padrão.
--   Casa 21, conta 1. Profissional 11.
-- Só dados sintéticos; a tabela é a da convenção.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-992';
select set_config('frila.agora', '2027-04-10 12:00:00+00', true);
select plan(36);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c992-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 992', '99200000000121', 'food_service', 'Rua Sintética 992', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', case when conta is null then '{}' else jsonb_build_object('sub', conta, 'role', 'authenticated')::text end, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := jsonb_build_object('erro', sqlerrm::jsonb ->> 'code', 'http', sqlerrm::jsonb ->> 'details');
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
create function pg_temp.le(conta uuid default pg_temp.id(1)) returns jsonb language sql as $$ select pg_temp.como(conta, 'select public.valores_para_comparar()') $$;
create function pg_temp.config(p text, v text) returns text language sql as $$ select public.configuracao_do_app(p, v)::text $$;

-- ── A. Desligada por padrão ────────────────────────────────────────────────────
select is((select ligado from privado.recurso where chave = 'valor_sugerido'), false, 'A1 a chave nasce desligada');
select is((select count(*)::int from privado.recurso_versao_minima where recurso = 'valor_sugerido'), 0, 'A2 e nenhuma plataforma tem versão mínima');
select is(pg_temp.le(), '[]'::jsonb, 'A3 desligada, a leitura vem vazia, sem erro');
-- A mesma função, sem o trecho novo: a resposta de antes.
do $$ begin
  execute replace(regexp_replace(pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure), 'case when privado\.recurso_na_versao\(''valor_sugerido''.*?end \|\| ', ''),
                  'FUNCTION public.configuracao_do_app', 'FUNCTION pg_temp.configuracao_do_app');
end $$;
select ok(pg_get_functiondef('pg_temp.configuracao_do_app(text,text)'::regprocedure) !~ 'valor_sugerido', 'A4 (a função de comparação não tem o trecho novo)');
select is((select string_agg(pg_temp.config(p, v), '|' order by p, v) from unnest(array['ios', 'android', 'web']) p, unnest(array['1.0', '1.2.0', '9.9.9', 'x']) v),
          (select string_agg(pg_temp.configuracao_do_app(p, v)::text, '|' order by p, v) from unnest(array['ios', 'android', 'web']) p, unnest(array['1.0', '1.2.0', '9.9.9', 'x']) v),
          'A5 desligada, configuracao_do_app responde como antes, letra por letra, para todas as plataformas e versões');
select is(public.configuracao_do_app('ios')::text, pg_temp.configuracao_do_app('ios')::text, 'A6 inclusive para o app que não manda a versão');

-- ── B. Publicar com a chave desligada, para comparar depois ────────────────────
create function pg_temp.publica(n int, valor bigint, dia int) returns jsonb language plpgsql as $$
declare r jsonb; v uuid;
begin
  r := pg_temp.como(pg_temp.id(1), format($q$select to_jsonb(public.publicar_vaga(%L, %L, %L, %L, 'Rua Sintética 992', '{"latitude": -15.7942, "longitude": -47.8822}', %s, 1, true, false, false, 'Pessoa Sintética', 'urgencia', %L, regiao_administrativa => 'Plano Piloto'))$q$,
    pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), timestamptz '2027-04-15 21:00+00' + make_interval(days => dia), timestamptz '2027-04-16 02:00+00' + make_interval(days => dia), valor, pg_temp.id(n)));
  v := coalesce(r ->> 'id', r ->> 'vaga_id')::uuid;
  return jsonb_build_object(
    'chaves', (select jsonb_agg(k order by k) from jsonb_object_keys(r) k),
    'vaga', (select to_jsonb(g) - 'id' - 'chave_cliente' from public.vaga g where g.id = v),
    'avisos', (select count(*) from public.notificacao x where x.payload ->> 'vaga_id' = v::text),
    'posicoes', (select count(*) from public.posicao p where p.vaga_id = v),
    'eventos', (select count(*) from public.evento_app e where e.vaga_id = v));
end $$;
create temp table desligada as select v.valor, pg_temp.publica(600 + v.n, v.valor, v.n) as r from (values (1, 4000::bigint), (2, 17800), (3, 17850), (4, 250000)) v(n, valor);
select is((select array_agg((r -> 'vaga' ->> 'valor_centavos')::int order by valor) from desligada), array[4000, 17800, 17850, 250000], 'B1 (as quatro vagas saem com o valor digitado)');

-- ── C. Ligada: as dez funções e os valores da convenção ────────────────────────
update privado.recurso set ligado = true where chave = 'valor_sugerido';
create temp table lida as select x from jsonb_array_elements(pg_temp.le()) x;
select is((select jsonb_object_agg(f.nome, jsonb_build_array(x ->> 'valor_no_estabelecimento_centavos', x ->> 'valor_fora_centavos')) from lida join public.funcao f on f.id = (x ->> 'funcao_id')::uuid),
  '{"garçom": ["17800", "25200"], "garçonete": ["17800", "25200"], "chapeiro": ["17800", "25200"], "bartender": ["17800", "25200"],
    "auxiliar de cozinha": ["14600", "20200"], "auxiliar de bar": ["14600", "20200"], "copeiro": ["14600", "20200"],
    "churrasqueiro": ["22000", "30500"], "cozinheiro de festa": ["22000", "30500"], "maître": ["26500", "37500"]}'::jsonb, 'C1 as dez funções, com os dois valores da tabela do Jurídico');
select is((select count(*)::int from lida join public.funcao f on f.id = (x ->> 'funcao_id')::uuid where x ->> 'titulo' = 'Para comparar: ' || f.nome || ' em serviço de bufê no DF'), 10, 'C2 com o título pronto de cada uma');
select is((select array_agg(distinct (x - 'funcao_id' - 'titulo' - 'valor_no_estabelecimento_centavos' - 'valor_fora_centavos')::text) from lida),
  array['{"fonte_url": "https://sindhobar.com.br/wp-content/uploads/2026/06/CCT-2026-2028.pdf", "valido_ate": "2027-04-30", "horas_limite": 7}'], 'C3 até 7 horas, com a fonte e a validade');
select is((select count(*)::int from lida join public.funcao f on f.id = (x ->> 'funcao_id')::uuid where f.nome in ('faxina residencial', 'hostess')), 0, 'C4 função fora da tabela não vem');
select is(pg_temp.le(pg_temp.id(11)), pg_temp.le(), 'C5 quem está logado lê o mesmo');
select is(pg_temp.le(null) ->> 'erro', 'nao_autenticado', 'C6 sem conta, 401');
update public.funcao set ativo = false where nome = 'copeiro';
select is(jsonb_array_length(pg_temp.le()), 9, 'C7 função que saiu do catálogo sai da lista');
update public.funcao set ativo = true where nome = 'copeiro';

-- ── D. A validade, no horário de Brasília ──────────────────────────────────────
select set_config('frila.agora', '2027-04-30 23:59:59-03', true);
select is(jsonb_array_length(pg_temp.le()), 10, 'D1 em 30/04/2027, às 23h59, ainda aparece');
select set_config('frila.agora', '2027-05-01 00:00:00-03', true);
select is(pg_temp.le(), '[]'::jsonb, 'D2 em 01/05/2027, à 0h, não aparece mais');
select set_config('frila.agora', '2027-04-10 12:00:00+00', true);

-- ── E. O sinal na configuração ─────────────────────────────────────────────────
select is(pg_temp.config('ios', '9.9.9')::jsonb -> 'recursos' ? 'valor_sugerido', false, 'E1 só com a chave, sem versão mínima, o campo não vem');
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('valor_sugerido', 'ios', '1.4.0');
select is(pg_temp.config('ios', '1.4.0')::jsonb -> 'recursos' -> 'valor_sugerido', 'true'::jsonb, 'E2 com a versão mínima, vem ligado');
select is(pg_temp.config('ios', '1.3.9')::jsonb -> 'recursos' ? 'valor_sugerido', false, 'E3 numa versão antiga, não vem');
select is(pg_temp.config('android', '1.4.0')::jsonb -> 'recursos' ? 'valor_sugerido', false, 'E4 nem noutra plataforma');
select is(pg_temp.config('ios', '1.4.0')::jsonb #- '{recursos,valor_sugerido}', pg_temp.configuracao_do_app('ios', '1.4.0'), 'E5 e o resto da resposta não muda');

-- ── F. O valor da vaga continua livre, e nada o compara com a tabela ───────────
create temp table ligada as select v.valor, pg_temp.publica(700 + v.n, v.valor, v.n) as r from (values (1, 4000::bigint), (2, 17800), (3, 17850), (4, 250000)) v(n, valor);
select is((select jsonb_agg(r order by valor) from ligada), (select jsonb_agg(r order by valor) from desligada), 'F1 com a chave ligada, publicar com qualquer valor grava a mesma vaga, os mesmos avisos e os mesmos registros');
select is((select array_agg(p.oid::regprocedure::text order by 1) from pg_proc p where p.pronamespace::regnamespace::text in ('public', 'privado', 'metrica', 'requisicao') and p.prosrc ~* 'valor_para_comparar|valores_para_comparar'),
  array['valores_para_comparar()'], 'F2 só a leitura usa a tabela: nenhuma outra função a conhece');
select ok((select prosrc !~* 'public\.vaga|posicao|insert |update |delete |notificar|pgmq' from pg_proc where oid = 'public.valores_para_comparar()'::regprocedure), 'F3 e a leitura não olha vaga nem grava nada');
select is((select count(*)::int from pg_depend d join pg_rewrite w on w.oid = d.objid where d.refobjid = 'privado.valor_para_comparar'::regclass), 0, 'F4 nenhuma visão usa a tabela');
select is((select count(*)::int from pg_trigger where tgrelid = 'privado.valor_para_comparar'::regclass and not tgisinternal), 0, 'F5 nenhum gatilho');
select is((select array_agg(c.relname || '.' || a.attname order by 1) from pg_attribute a join pg_class c on c.oid = a.attrelid where c.relnamespace::regnamespace::text in ('public', 'privado', 'metrica') and c.relkind in ('r', 'v', 'm', 'p')
             and a.attnum > 0 and not a.attisdropped and c.relname <> 'valor_para_comparar' and a.attname ~* 'para_comparar|sugerid|convencao|acima|abaixo|faixa_de_valor'), null, 'F6 nenhuma coluna guarda a comparação');
select is(pg_get_function_arguments('public.valores_para_comparar()'::regprocedure), '', 'F7 a leitura não recebe a função escolhida nem o valor digitado');

-- ── G. Quem escreve e o que a tabela recusa ────────────────────────────────────
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) p, unnest(array['select', 'insert', 'update', 'delete', 'truncate']) x where has_table_privilege(p, 'privado.valor_para_comparar', x)), 0, 'G1 ninguém além do dono do banco lê ou escreve na tabela');
select ok((select relrowsecurity from pg_class where oid = 'privado.valor_para_comparar'::regclass), 'G2 com RLS ligada');
select ok(not has_function_privilege('anon', 'public.valores_para_comparar()', 'execute') and has_function_privilege('authenticated', 'public.valores_para_comparar()', 'execute'), 'G3 a leitura é de quem está logado');
create function pg_temp.troca(sql text) returns text language plpgsql as $$
declare c text;
begin execute 'update privado.valor_para_comparar set ' || sql; return 'ok'; exception when check_violation then get stacked diagnostics c = constraint_name; return c; end $$;
select is(pg_temp.troca('valor_no_estabelecimento_centavos = 0'), 'valor_para_comparar_no_estabelecimento', 'G4 recusa valor zero no estabelecimento');
select is(pg_temp.troca('valor_fora_centavos = 0'), 'valor_para_comparar_fora', 'G5 e fora dele');
select is(pg_temp.troca('horas_limite = 0'), 'valor_para_comparar_horas', 'G6 limite de horas zero');
select is(pg_temp.troca($$titulo = 'Piso do garçom'$$), 'valor_para_comparar_titulo', 'G7 título que não começa com "Para comparar: "');
select is(pg_temp.troca($$fonte_url = 'http://exemplo.test/x'$$), 'valor_para_comparar_fonte', 'G8 e fonte sem https');
select * from finish();
rollback;
