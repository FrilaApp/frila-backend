-- `contato_do_turno`: desativada na 0.2.122, 410 para toda chamada autenticada.
--
-- Este arquivo media a RN10: o telefone saía depois da confirmação e até 7 dias depois do fim; 404 antes, para
-- terceiros e com bloqueio; 403 contato_expirado depois do prazo. A decisão de 04/11/2026 (issue #396) acabou com a
-- troca de contato, e a 0.2.122 desativou a operação. Os 19 casos continuam, cada um com a expectativa nova:
--
--   sem token, conta encerrada ou anonimizada   401 nao_autenticado
--   qualquer outra chamada, ativa ou suspensa   410 contato_descontinuado, igual para turno próprio, alheio,
--                                               inexistente e com bloqueio, sem telefone nem nome da outra parte
--
-- Ids próprios, começando em `ae000000`.

begin;
set local frila.agendador_secret = 'segredo-de-teste';
select plan(19);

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

select pg_temp.autenticar('ae000000-0000-4000-8000-0000000000d1','dona@contato.test');
select pg_temp.autenticar('ae000000-0000-4000-8000-0000000000e1','e1@contato.test');
select pg_temp.autenticar('ae000000-0000-4000-8000-0000000000e2','e2@contato.test');

select pg_temp.como('ae000000-0000-4000-8000-0000000000d1',
  $$ select public.criar_conta('contratante','Dona do Contato','+5561955550001','1980-01-01','2026-09-22') $$);
select pg_temp.como('ae000000-0000-4000-8000-0000000000e1',
  $$ select public.criar_conta('profissional','Contato Um','+5561955550011','1995-01-01','2026-09-22') $$);
select pg_temp.como('ae000000-0000-4000-8000-0000000000e2',
  $$ select public.criar_conta('profissional','Contato Dois','+5561955550012','1995-01-01','2026-09-22') $$);

create temp table fn as select (select id from public.funcao where nome = 'garçom') as garcom;

create function pg_temp.perfil(conta uuid) returns void
language plpgsql as $corpo$
begin
  perform pg_temp.como(conta, format(
    $sql$ select public.criar_perfil_profissional(array[%L]::uuid[],
            '{"latitude":-15.7900,"longitude":-47.8850}'::jsonb) $sql$, (select garcom from fn)));
end $corpo$;

select pg_temp.perfil('ae000000-0000-4000-8000-0000000000e1');
select pg_temp.perfil('ae000000-0000-4000-8000-0000000000e2');

create temp table casa as
  select (pg_temp.como('ae000000-0000-4000-8000-0000000000d1',
    $$ select public.cadastrar_estabelecimento('Casa do Contato','04252011000110','food_service',
         'SCLN 406','{"latitude":-15.7910,"longitude":-47.8860}') $$)->>'id')::uuid as id;

create temp table quando as
  select (privado.agora() + interval '2 days')         as ini,
         (privado.agora() + interval '2 days 6 hours') as fim;

create temp table vaga as
  select (pg_temp.como('ae000000-0000-4000-8000-0000000000d1', format(
    $$ select public.publicar_vaga(%L, %L, %L, %L, 'CLN 406',
         '{"latitude":-15.7910,"longitude":-47.8860}'::jsonb,
         18000, 2, true, true, false, 'Seu Zé', 'urgencia',
         'ae000000-0000-4000-8000-000000000001') $$,
    (select id from casa), (select garcom from fn),
    (select ini from quando), (select fim from quando)))->>'vaga_id')::uuid as id;

-- A resposta inteira de uma chamada (envelope + status), para provar o que ela não carrega.
create function pg_temp.recusa(conta uuid, turno uuid) returns text
language plpgsql as $$
declare v_msg text; v_det text;
begin
  perform pg_temp.como(conta, format('select public.contato_do_turno(%L::uuid)', turno));
  reset role;
  return 'SEM RECUSA';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_det = pg_exception_detail;
  v_msg := sqlerrm;
  return v_msg || ' ' || v_det;
end $$;

create function pg_temp.erro(codigo text) returns text
language sql as $$
  select format('{"code" : "%s", "message" : "%s", "details" : null, "hint" : null}', codigo, codigo)
$$;

create function pg_temp.pedir(conta uuid, turno uuid) returns text
language sql as $$
  select format('select pg_temp.como(%L, %L)', conta,
                format('select public.contato_do_turno(%L::uuid)', turno))
$$;

-- ── Turno que não existe ──────────────────────────────────────────────────────
-- Antes: 404 nao_encontrado. Agora o turno nem é lido.
select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-000000000000'),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'turno que não existe recebe o mesmo 410');

create temp table t as
  select (pg_temp.como('ae000000-0000-4000-8000-0000000000e1',
    format($$ select public.candidatar(%L) $$, (select id from vaga)))->>'turno_id')::uuid as id;

-- ── Sem sessão ────────────────────────────────────────────────────────────────
select throws_ok(
  format($$ select public.contato_do_turno(%L) $$, (select id from t)),
  'PGRST', pg_temp.erro('nao_autenticado'),
  'sem token é 401, antes de qualquer outra coisa');

-- ── O profissional pede: nada da casa sai ─────────────────────────────────────
-- Antes, os cinco campos do schema Contato (nome, telefone, whatsapp_url, visivel_ate).
create temp table c as
  select pg_temp.recusa('ae000000-0000-4000-8000-0000000000e1', (select id from t)) as r;

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'o profissional confirmado recebe 410 contato_descontinuado, e não o contato');

select ok((select r not like '%Casa do Contato%' from c),
  'a recusa não leva o nome do estabelecimento');

select ok((select r not like '%+5561955550001%' and r not like '%5561955550001%' from c),
  'nem o telefone de quem publicou');

select ok((select r not like '%wa.me%' from c),
  'nem link do WhatsApp');

select ok((select r like '%"status" : 410%' or r like '%"status": 410%' from c),
  'o status HTTP pedido ao PostgREST é 410');

-- ── A casa pede: nada da pessoa sai ───────────────────────────────────────────
create temp table cd as
  select pg_temp.recusa('ae000000-0000-4000-8000-0000000000d1', (select id from t)) as r;

select ok((select r like '%contato_descontinuado%' and r not like '%Contato Um%' from cd),
  'a casa recebe a mesma recusa, sem o nome do profissional');

select ok((select r not like '%5561955550011%' from cd),
  'e sem o telefone do profissional confirmado');

-- ── Quem não é de nenhum dos lados ────────────────────────────────────────────
-- Antes: 404. Agora a resposta é a mesma do participante, e por isso não revela se o turno existe.
select is(
  pg_temp.recusa('ae000000-0000-4000-8000-0000000000e2', (select id from t)),
  (select r from c),
  'quem não é nenhum dos dois lados recebe resposta idêntica à do participante');

-- ── O bloqueio ────────────────────────────────────────────────────────────────
-- Antes: 404 nos dois sentidos. Agora o bloqueio não muda a resposta.
insert into public.bloqueio (autor_id, bloqueado_id)
values ('ae000000-0000-4000-8000-0000000000e1','ae000000-0000-4000-8000-0000000000d1');

select is(
  pg_temp.recusa('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  (select r from c),
  'com bloqueio, quem bloqueou recebe a mesma resposta');

select is(
  pg_temp.recusa('ae000000-0000-4000-8000-0000000000d1', (select id from t)),
  (select r from c),
  'e o outro lado também: a resposta não revela o bloqueio');

delete from public.bloqueio
 where autor_id = 'ae000000-0000-4000-8000-0000000000e1';

-- ── O prazo, que deixou de existir ────────────────────────────────────────────
insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

-- Antes: no último instante do sétimo dia o contato ainda saía.
select set_config('frila.agora',
  (select (fim + interval '7 days')::text from quando), true);

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'no sétimo dia: 410, o contato não sai mais');

-- Antes: oito dias depois, 403 contato_expirado, para os dois lados.
select set_config('frila.agora',
  (select (fim + interval '8 days')::text from quando), true);

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'oito dias depois do fim: 410, e não 403 contato_expirado');

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000d1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'e o mesmo para a casa');

select set_config('frila.agora', '', true);

-- Antes: com o relógio de volta o contato voltava.
select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'com o relógio de volta, continua 410: não é prazo, é descontinuação');

-- ── Conta anonimizada / excluída (B10, RNF08 / LGPD) ─────────────────────────
update public.usuario
   set estado = 'anonimizada',
       anonimizado_em = now()
 where id = 'ae000000-0000-4000-8000-0000000000e1';

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000e1', (select id from t)),
  'PGRST', pg_temp.erro('nao_autenticado'),
  'B10: token de conta excluída/anonimizada continua 401 nao_autenticado');

-- Antes: a contraparte ativa ainda lia o contato.
select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000d1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'a contraparte ativa recebe 410');

-- Antes: conta suspensa, 403 sem_permissao/conta_suspensa (RF24, RN13).
update public.usuario
   set estado = 'suspensa'
 where id = 'ae000000-0000-4000-8000-0000000000d1';

select throws_ok(
  pg_temp.pedir('ae000000-0000-4000-8000-0000000000d1', (select id from t)),
  'PGRST', pg_temp.erro('contato_descontinuado'),
  'conta suspensa recebe o mesmo 410, e não 403');

select * from finish();
rollback;
