-- Anulação dos telefones gravados (decisão do Cauê, 08/12/2026; migração 20261208090000).
--
-- O que este arquivo prova:
--   1. Depois da migração, nenhuma conta tem telefone (as de demonstração incluídas); a COLUNA segue existindo,
--      nula, com o comentário novo; `minha_conta` segue com a chave `telefone` vazia e a exportação com `null`.
--   2. A migração é reexecutável (roda de novo e continua em 0) e mantém dono, ACL, `security definer` e
--      `search_path` de `privado.renovar_dados_demonstracao`.
--   3. `criar_conta` sem telefone segue ok e a conta fica com telefone nulo.
--   4. A renovação das contas de demonstração roda, e quando ela CRIA as duas contas (o caminho do `insert`) elas
--      nascem sem telefone e continuam entrando.
--   5. O mesmo vale para `privado.semear_vagas_demonstracao`, que também cria a casa de demonstração.
--   6. Mutante, para cada uma das duas funções: uma que voltasse a gravar telefone seria pega pelo mesmo cenário
--      (o detector não é vazio).
--
-- A migração é aplicada de novo aqui pelas instruções que a própria CLI guardou em
-- `supabase_migrations.schema_migrations.statements`: o teste lê o arquivo da migração, não uma cópia dele.
--
-- Telefone sintético: +5500000000000 (não é de ninguém). Nenhum número é impresso.
-- Ids próprios, começando em `c9310000`.

begin;
select plan(31);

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

-- Roda de novo, uma a uma, as instruções da migração (a CLI as guarda ao aplicá-la).
create function pg_temp.reaplicar_migracao() returns void
language plpgsql as $$
declare v_instrucoes text[]; v_i text;
begin
  select statements into v_instrucoes
    from supabase_migrations.schema_migrations where version = '20261208090000';
  if coalesce(array_length(v_instrucoes, 1), 0) = 0 then
    raise exception 'a migração 20261208090000 não está registrada com as instruções';
  end if;
  foreach v_i in array v_instrucoes loop
    execute v_i;
  end loop;
end $$;

-- A renovação CRIANDO as contas de demonstração: tira as duas linhas (com as chaves estrangeiras desligadas só
-- aqui, na transação do teste), renova, e conta quantas das duas voltaram com telefone.
create function pg_temp.demonstracao_recriada_com_telefone() returns int
language plpgsql as $$
begin
  set local session_replication_role = replica;
  delete from public.usuario
   where id in ('de000000-0000-4000-8000-000000000001', 'de000000-0000-4000-8000-000000000002');
  set local session_replication_role = origin;
  perform privado.renovar_dados_demonstracao();
  if (select count(*) from public.usuario where demonstracao) <> 2 then
    raise exception 'a renovação não recriou as duas contas de demonstração';
  end if;
  return (select count(*)::int from public.usuario where demonstracao and telefone is not null);
end $$;

-- A semeadura CRIANDO a casa de demonstração: tira só a linha dela (chaves estrangeiras desligadas só aqui),
-- semeia, e diz se a conta voltou com telefone.
create function pg_temp.casa_recriada_pela_semeadura_com_telefone() returns int
language plpgsql as $$
begin
  set local session_replication_role = replica;
  delete from public.usuario where id = 'de000000-0000-4000-8000-000000000001';
  set local session_replication_role = origin;
  perform privado.semear_vagas_demonstracao(1, null, 1);
  if not exists (select 1 from public.usuario where id = 'de000000-0000-4000-8000-000000000001') then
    raise exception 'a semeadura não recriou a casa de demonstração';
  end if;
  return (select count(*)::int from public.usuario
           where id = 'de000000-0000-4000-8000-000000000001' and telefone is not null);
end $$;

-- ── 1. Antes: uma conta nova sem telefone e telefones sintéticos guardados ────

select pg_temp.autenticar('c9310000-0000-4000-8000-0000000000d1', 'dona@c931.test');
select pg_temp.como('c9310000-0000-4000-8000-0000000000d1',
  $$ select public.criar_conta(perfil => 'contratante', nome => 'Dona 931', nascimento => '1980-01-01', termos_versao => '2026-09-22') $$);

select is(
  (select telefone from public.usuario where id = 'c9310000-0000-4000-8000-0000000000d1'),
  null,
  'criar_conta sem telefone segue ok e a conta fica com telefone nulo');

-- Quem se cadastrou antes: um telefone guardado numa conta comum e nas duas de demonstração.
update public.usuario set telefone = '+5500000000000'
 where id in ('c9310000-0000-4000-8000-0000000000d1',
              'de000000-0000-4000-8000-000000000001', 'de000000-0000-4000-8000-000000000002');

select cmp_ok(
  (select count(*)::int from public.usuario where telefone is not null), '>=', 3,
  'antes: há telefone gravado (a conta sintética e as duas de demonstração)');

select cmp_ok(
  (select array_length(statements, 1) from supabase_migrations.schema_migrations where version = '20261208090000'),
  '>=', 3,
  'a migração 20261208090000 está registrada com as suas instruções');

-- ── 2. A migração aplicada ────────────────────────────────────────────────────

select lives_ok($$ select pg_temp.reaplicar_migracao() $$, 'a migração roda');

select is(
  (select count(*)::int from public.usuario where telefone is not null), 0,
  'depois da migração: nenhuma conta tem telefone');

select is(
  (select count(*)::int from public.usuario
    where demonstracao and telefone is not null), 0,
  'as contas de demonstração também ficaram sem telefone');

select has_column('public', 'usuario', 'telefone', 'a coluna usuario.telefone continua existindo');

select is(
  (select col_description('public.usuario'::regclass, a.attnum)
     from pg_attribute a where a.attrelid = 'public.usuario'::regclass and a.attname = 'telefone'),
  'não coletado desde 08/12/2026; mantido nulo, pode voltar a ser pedido',
  'o comentário da coluna diz que o telefone não é mais coletado');

select is(
  pg_temp.como('c9310000-0000-4000-8000-0000000000d1', 'select public.minha_conta()')->'telefone',
  '""'::jsonb,
  'minha_conta segue com a chave telefone, vazia');

select is(
  privado.meus_dados('c9310000-0000-4000-8000-0000000000d1')->'conta'->'telefone',
  'null'::jsonb,
  'a exportação dos próprios dados segue com a chave telefone, nula');

-- ── 3. Reexecutável, e a função mantém dono, ACL e atributos ──────────────────

update public.usuario set telefone = '+5500000000000' where id = 'c9310000-0000-4000-8000-0000000000d1';
select lives_ok($$ select pg_temp.reaplicar_migracao() $$, 'a migração reexecuta sem erro');
select is(
  (select count(*)::int from public.usuario where telefone is not null), 0,
  'reexecutada, anula o que voltou e continua em 0');

select is(
  (select pg_get_userbyid(p.proowner)::text || ' ' || p.prosecdef::text || ' ' || p.proconfig::text || ' ' || p.proacl::text
     from pg_proc p where p.oid = 'privado.renovar_dados_demonstracao(timestamptz)'::regprocedure),
  'postgres true {"search_path=\"\""} {postgres=X/postgres,service_role=X/postgres}',
  'renovar_dados_demonstracao: mesmo dono, security definer, search_path vazio e só service_role executa');

select is(
  (select pg_get_userbyid(p.proowner)::text || ' ' || p.prosecdef::text || ' ' || p.proconfig::text || ' ' || p.proacl::text
     from pg_proc p where p.oid = 'privado.semear_vagas_demonstracao(integer,timestamptz,integer)'::regprocedure),
  'postgres true {"search_path=\"\""} {postgres=X/postgres,service_role=X/postgres}',
  'semear_vagas_demonstracao: mesmo dono, security definer, search_path vazio e só service_role executa');

-- ── 4. A renovação das contas de demonstração ─────────────────────────────────

select lives_ok($$ select privado.renovar_dados_demonstracao() $$, 'a renovação das contas de demonstração roda');
select is(
  (select count(*)::int from public.usuario where telefone is not null), 0,
  'depois da renovação sobre contas que já existem, o telefone segue nulo');

select is(pg_temp.demonstracao_recriada_com_telefone(), 0,
  'a renovação que cria as duas contas de demonstração as cria sem telefone');

select is(
  (select string_agg(perfil::text || ':' || estado::text, ',' order by perfil::text) from public.usuario where demonstracao),
  'contratante:ativa,profissional:ativa',
  'as contas de demonstração continuam ativas, uma de cada perfil');

select is(
  pg_temp.como('de000000-0000-4000-8000-000000000002', 'select public.minha_conta()')->>'perfil',
  'profissional',
  'o profissional de demonstração entra e lê a própria conta');

select is(
  pg_temp.como('de000000-0000-4000-8000-000000000001', 'select public.minha_conta()')->>'perfil',
  'contratante',
  'a casa de demonstração entra e lê a própria conta');

select is(pg_temp.casa_recriada_pela_semeadura_com_telefone(), 0,
  'a semeadura que cria a casa de demonstração a cria sem telefone');

-- ── 5. Mutante: a função voltando a gravar telefone tem de ser pega ───────────

create temp table antes_do_mutante as
select md5(pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure)) as md5_certo;

create temp table mutante as
select replace(replace(replace(
         pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure),
         'insert into public.usuario (id, perfil, nome, email, nascimento,',
         'insert into public.usuario (id, perfil, nome, telefone, email, nascimento,'),
         $$'Casa de Demonstração',
     'revisao-contratante@frilabr.com'$$,
         $$'Casa de Demonstração',
     '+5500000000000', 'revisao-contratante@frilabr.com'$$),
         $$'Perfil de Demonstração',
     'revisao-profissional@frilabr.com'$$,
         $$'Perfil de Demonstração',
     '+5500000000000', 'revisao-profissional@frilabr.com'$$) as def;

select isnt(
  (select def from mutante),
  pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure),
  'o mutante é de fato diferente da função (as trocas de texto casaram)');

select lives_ok($$ do $m$ begin execute (select def from mutante); end $m$ $$,
  'a função mutante (que grava telefone) é instalada');

select cmp_ok(pg_temp.demonstracao_recriada_com_telefone(), '>', 0,
  'o cenário pega a função que volta a gravar telefone');

select lives_ok($$ select pg_temp.reaplicar_migracao() $$, 'a migração roda de novo sobre a função mutante');

select is(
  (select md5(pg_get_functiondef('privado.renovar_dados_demonstracao(timestamptz)'::regprocedure))),
  (select md5_certo from antes_do_mutante),
  'a migração devolve a função certa depois do mutante');

-- O mesmo, para a semeadura.
create temp table antes_do_mutante_semear as
select md5(pg_get_functiondef('privado.semear_vagas_demonstracao(integer,timestamptz,integer)'::regprocedure)) as md5_certo;

create temp table mutante_semear as
select replace(replace(
         pg_get_functiondef('privado.semear_vagas_demonstracao(integer,timestamptz,integer)'::regprocedure),
         'insert into public.usuario (id, perfil, nome, email, nascimento,',
         'insert into public.usuario (id, perfil, nome, telefone, email, nascimento,'),
         $$'Casa de Demonstração',
          'revisao-contratante@frilabr.com'$$,
         $$'Casa de Demonstração',
          '+5500000000000', 'revisao-contratante@frilabr.com'$$) as def;

select isnt(
  (select def from mutante_semear),
  pg_get_functiondef('privado.semear_vagas_demonstracao(integer,timestamptz,integer)'::regprocedure),
  'o mutante da semeadura é de fato diferente da função (as trocas de texto casaram)');

select lives_ok($$ do $m$ begin execute (select def from mutante_semear); end $m$ $$,
  'a semeadura mutante (que grava telefone) é instalada');

select cmp_ok(pg_temp.casa_recriada_pela_semeadura_com_telefone(), '>', 0,
  'o cenário pega a semeadura que volta a gravar telefone');

select lives_ok($$ select pg_temp.reaplicar_migracao() $$, 'a migração roda de novo sobre a semeadura mutante');

select is(
  (select md5(pg_get_functiondef('privado.semear_vagas_demonstracao(integer,timestamptz,integer)'::regprocedure))),
  (select md5_certo from antes_do_mutante_semear),
  'a migração devolve a semeadura certa depois do mutante');

select * from finish();
rollback;
