-- 936_turno_sem_contato_nome_e_origem.sql
--
-- `privado.turno_em_json` foi reescrita por três migrações que o real recebeu fora da ordem do nome
-- (20261126120000, 20261127072000 e 20261204210000). Aqui ficam juntas as três coisas que ela tem de devolver
-- em todo caminho que a usa, para uma reescrita nova não trocar uma pela outra:
--   - `contato_visivel_ate` presente e null (0.2.122: o Frila não troca contato entre as partes)
--   - `vaga.origem` (VagaResumo.origem, 0.2.55)
--   - o nome inteiro do profissional para a casa que tem turno com ele, também sem JWT (0.2.89, #519)
-- Caminhos: meus_turnos (profissional e casa) e a exportação (`privado.meus_dados`, dos dois).
-- Cenário (`cenarios.sql`): Ana (a…01) tem o turno f2…201 confirmado no Bar do Cerrado (c…01), da Zélia (b…01).
--
-- O `db reset` aplica pela ordem do nome e não mostra a regressão de ordem: quem a mostra é
-- `scripts/ensaio-ordem-do-real.sh`, que roda este arquivo no banco montado na ordem do real.
begin;
select plan(9);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L', json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute sql into r;
  reset role; execute 'reset request.jwt.claims';
  return r;
end $$;

create temp table ids as select
  'a0000000-0000-4000-8000-000000000001'::uuid as ana,
  'b0000000-0000-4000-8000-000000000001'::uuid as zelia,
  'f2000000-0000-4000-8000-000000000201'::uuid as turno;

create temp table saidas (caminho text, t jsonb);

insert into saidas
  select 'meus_turnos_prof', e
    from jsonb_array_elements(pg_temp.como((select ana from ids), $$ select public.meus_turnos() $$)) e
   where (e->>'id')::uuid = (select turno from ids);

insert into saidas
  select 'meus_turnos_casa', e
    from jsonb_array_elements(pg_temp.como((select zelia from ids),
           $$ select public.meus_turnos(null, null, 'c0000000-0000-4000-8000-000000000001') $$)) e
   where (e->>'id')::uuid = (select turno from ids);

insert into saidas
  select 'exportacao_prof', e
    from (select privado.meus_dados((select ana from ids)) as j) x, jsonb_array_elements(x.j->'turnos') e
   where (e->>'id')::uuid = (select turno from ids);

insert into saidas
  select 'exportacao_casa', e
    from (select privado.meus_dados((select zelia from ids)) as j) x, jsonb_array_elements(x.j->'turnos') e
   where (e->>'id')::uuid = (select turno from ids);

select is((select count(*) from saidas), 4::bigint, 'os quatro caminhos trazem o turno');

select is(
  (select t->'contato_visivel_ate' from saidas where caminho = c), 'null'::jsonb,
  c || ': contato_visivel_ate presente e null')
  from unnest(array['meus_turnos_prof', 'meus_turnos_casa', 'exportacao_prof', 'exportacao_casa']) as c;

select is(
  (select array_agg(caminho order by caminho) from saidas where t->'vaga'->>'origem' = 'publicacao'),
  array['exportacao_casa', 'exportacao_prof', 'meus_turnos_casa', 'meus_turnos_prof'],
  'os quatro caminhos trazem vaga.origem');

select is(
  (select array_agg(caminho || '=' || (t->'contraparte'->>'nome') order by caminho)
     from saidas where caminho like '%casa'),
  array['exportacao_casa=Ana Ribeiro', 'meus_turnos_casa=Ana Ribeiro'],
  'a casa lê o nome inteiro de quem tem turno com ela, com e sem JWT');

select ok(
  (select prosrc from pg_proc where oid = 'privado.turno_em_json(uuid, uuid)'::regprocedure)
    not like '%interval ''7 days''%',
  'o corpo da função não calcula mais o prazo de contato de 7 dias');

select ok(
  not has_function_privilege('anon', 'privado.turno_em_json(uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'privado.turno_em_json(uuid, uuid)', 'execute')
  and has_function_privilege('service_role', 'privado.turno_em_json(uuid, uuid)', 'execute'),
  'só o service_role executa turno_em_json');

select * from finish();
rollback;
