-- A linha da guarda de registros de acesso sai 5 anos depois do fim do período (20261225437000). Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(19);
select set_config('frila.agora', '2033-06-01 12:00:00+00', true) \g /dev/null

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1083' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.guarda(nome text, desde timestamptz, ate timestamptz) returns void language sql as $$
  insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
  values (gen_random_uuid(), desde, ate, 't1083 ' || nome) $$;
create function pg_temp.ficaram() returns text language sql as $$
  select coalesce(string_agg(substr(referencia, 7), ' ' order by referencia), '-')
    from privado.registro_acesso_guarda where referencia like 't1083 %' $$;

select pg_temp.guarda('a', privado.agora() - interval '8 years', privado.agora() + interval '1 day');
select pg_temp.guarda('b', privado.agora() + interval '1 day', privado.agora() + interval '2 days');
select pg_temp.guarda('c', privado.agora() - interval '7 years', privado.agora() - interval '5 years' + interval '1 minute');
select pg_temp.guarda('d', privado.agora() - interval '7 years', privado.agora() - interval '5 years');
select pg_temp.guarda('e', privado.agora() - interval '9 years', privado.agora() - interval '6 years');

select is(pg_temp.ficaram(), 'a b c d e', 'G1');
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is(pg_temp.ficaram(), 'a b c', 'G2');
-- Sem data final: a tabela recusa a data nula, e a guarda sem fim nunca sai.
select throws_ok($$insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
  values (gen_random_uuid(), '2020-01-01', null, 't1083 nula')$$, '23502', null, 'G4');
select pg_temp.guarda('g', privado.agora() - interval '9 years', 'infinity');
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is(pg_temp.ficaram(), 'a b c g', 'G5');

-- A referência é uma denúncia ou um pedido sobre ela.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1083.invalid', now(), now(), false, false
  from unnest(array[1, 3]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Conta Sintética', 'p' || n || '@t1083.invalid', '+5561999083' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, origem)
values (pg_temp.id(11), 'denuncia', pg_temp.id(1), 'outro', 'Relato sintético', 'app');
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, origem, resolvido_em, resultado)
values (pg_temp.id(12), 'denuncia', pg_temp.id(1), 'outro', 'Relato sintético', 'app', privado.agora(), 'Resultado sintético'),
       (pg_temp.id(13), 'denuncia', pg_temp.id(1), 'outro', 'Relato sintético', 'app', privado.agora(), 'Resultado sintético');
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('ocorrencia', pg_temp.id(13), 'Ofício sintético', array['ocorrencia'], pg_temp.id(3));
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia, so_registros)
select gen_random_uuid(), privado.agora() - interval '9 years', privado.agora() - interval '6 years', pg_temp.id(n)::text, true
  from unnest(array[11, 12, 13]) n;
create function pg_temp.das_denuncias() returns text language sql as $$
  select coalesce(string_agg(substr(referencia, 5, 4), ' ' order by referencia), '-')
    from privado.registro_acesso_guarda where referencia like '1083%' $$;
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is(pg_temp.das_denuncias(), '0011 0013', 'D1');

-- O limite da noite conta só o que sai: as presas não ocupam a vez, e a mais antiga das que saem vai primeiro.
savepoint limite;
select pg_temp.guarda('i', privado.agora() - interval '7 years', privado.agora() - interval '5 years 6 months');
select pg_temp.guarda('j', privado.agora() - interval '7 years', privado.agora() - interval '5 years 1 month');
select is(privado.apagar_guardas_de_acesso_vencidas(1), 1, 'G6');
select is(pg_temp.ficaram(), 'a b c g j', 'G7');
rollback to savepoint limite;

-- O limite vale também quando o banco refaz a busca a cada linha.
savepoint lote;
-- O plano que passa do limite pede a estatística de uma tabela esvaziada. O truncate antes faz o rollback devolver a anterior.
truncate privado.registro_acesso_guarda;
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
select pg_temp.id(1), privado.agora() - interval '9 years', privado.agora() - interval '6 years', 'x' || n from generate_series(1, 200) n;
delete from privado.registro_acesso_guarda;
analyze privado.registro_acesso_guarda;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(1), 't1083 lote presa', array['nome'], pg_temp.id(3));
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
select pg_temp.id(1), privado.agora() - interval '9 years', privado.agora() - v, r
  from (values (1, 't1083 lote nova', interval '5 years' - interval '1 day'), (2, 't1083 lote presa', interval '6 years'),
               (3, 't1083 lote sai 1', interval '6 years'), (4, 't1083 lote sai 2', interval '6 years'),
               (5, 't1083 lote sai 3', interval '6 years')) x (o, r, v) order by o;
create function pg_temp.lote() returns text language sql volatile as
  $$ select string_agg(substr(referencia, 12), ';' order by referencia) from privado.registro_acesso_guarda where referencia like 't1083 lote %' $$;
set local enable_hashjoin = off;
set local enable_mergejoin = off;
set local enable_hashagg = off;
set local enable_sort = off;
set local enable_material = off;
discard plans;
select is(privado.apagar_guardas_de_acesso_vencidas(1), 1, 'G8');
select is((select count(*)::int from privado.registro_acesso_guarda where referencia like 't1083 lote sai%'), 2, 'G9');
select is(privado.apagar_guardas_de_acesso_vencidas(1), 1, 'G10');
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is(pg_temp.lote(), 'nova;presa', 'G11');
rollback to savepoint lote;
reset enable_hashjoin;
reset enable_mergejoin;
reset enable_hashagg;
reset enable_sort;
reset enable_material;
discard plans;

-- Pedido encerrado ou com a data vencida não segura mais; o que vale até hoje ainda segura.
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por, vale_ate, encerrada_por, encerrada_em)
values ('conta', pg_temp.id(1), 't1083 pedido encerrado', array['nome'], pg_temp.id(3), null, pg_temp.id(3), privado.agora()),
       ('conta', pg_temp.id(1), 't1083 pedido vencido', array['nome'], pg_temp.id(3), '2033-05-31', null, null),
       ('conta', pg_temp.id(1), 't1083 pedido de hoje', array['nome'], pg_temp.id(3), '2033-06-01', null, null);
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
select pg_temp.id(1), privado.agora() - interval '9 years', privado.agora() - interval '6 years', r
  from unnest(array['t1083 pedido encerrado', 't1083 pedido vencido', 't1083 pedido de hoje']) r;
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is((select string_agg(referencia, ';') from privado.registro_acesso_guarda where referencia like 't1083 pedido%'),
          't1083 pedido de hoje', 'D5');
delete from privado.registro_acesso_guarda where referencia like 't1083 pedido%';

-- Pedido em aberto: segura só a mesma referência na mesma conta.
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(1), 't1083 ofício 7', array['nome'], pg_temp.id(3));
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
select c, privado.agora() - interval '9 years', privado.agora() - interval '6 years', r
  from (values (pg_temp.id(1), 't1083 ofício 7'), (pg_temp.id(3), 't1083 ofício 7'), (pg_temp.id(1), 't1083 ofício 8')) v (c, r);
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is((select string_agg((usuario_id = pg_temp.id(1))::text || ' ' || right(referencia, 1), ';' order by usuario_id, referencia)
             from privado.registro_acesso_guarda where referencia like 't1083 ofício%'), 'true 7', 'D2');
delete from privado.registro_acesso_guarda where referencia like 't1083 ofício%';

-- Pedido sobre uma ocorrência, com a mesma referência em texto.
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('ocorrencia', pg_temp.id(12), 't1083 ofício 9', array['ocorrencia'], pg_temp.id(3));
select pg_temp.guarda('ofício 9', privado.agora() - interval '9 years', privado.agora() - interval '6 years');
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is((select count(*)::int from privado.registro_acesso_guarda where referencia = 't1083 ofício 9'), 1, 'D3');
-- A denúncia escrita em maiúsculas, com texto em volta.
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, origem)
values ('abcdef10-83aa-4bbb-8ccc-ddddeeeeffff', 'denuncia', pg_temp.id(1), 'outro', 'Relato sintético', 'app');
insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia)
values (gen_random_uuid(), privado.agora() - interval '9 years', privado.agora() - interval '6 years',
        'caso ABCDEF10-83AA-4BBB-8CCC-DDDDEEEEFFFF, ofício');
select privado.apagar_guardas_de_acesso_vencidas() \g /dev/null
select is((select count(*)::int from privado.registro_acesso_guarda where referencia like 'caso ABCDEF10%'), 1, 'D4');
delete from privado.registro_acesso_guarda where referencia = 't1083 ofício 9' or referencia like 'caso ABCDEF10%';

-- Sem a guarda das apurações, nada sai.
savepoint sem_guarda;
alter function privado.casos_que_prendem(text, uuid) rename to casos_que_prendem_fora;
select pg_temp.guarda('h', privado.agora() - interval '9 years', privado.agora() - interval '6 years');
select is(privado.apagar_guardas_de_acesso_vencidas(), 0, 'S1');
rollback to savepoint sem_guarda;

-- A rotina diária chama o passo.
select pg_temp.guarda('f', privado.agora() - interval '9 years', privado.agora() - interval '6 years');
create temp table r as select privado.executar_retencao_diaria() as j;
select is((select concat_ws(' ', j -> 'falhas', (j ->> 'guardas_de_acesso_vencidas') is not null) from r) || ' ' || pg_temp.ficaram(),
          '[] t a b c g', 'G3');
select is(has_function_privilege('authenticated', 'privado.apagar_guardas_de_acesso_vencidas(integer)', 'execute')
          or has_function_privilege('anon', 'privado.apagar_guardas_de_acesso_vencidas(integer)', 'execute'), false, 'P1');
select is(has_function_privilege('service_role', 'privado.apagar_guardas_de_acesso_vencidas(integer)', 'execute'), false, 'P2');

select * from finish();
rollback;
