-- Contratos 0.2.122 e 0.2.123 (issue #396): o Frila não troca contato entre as partes e não pede telefone.
--
-- O que este arquivo prova:
--   1. conta nova nasce sem telefone; minha_conta traz `telefone: ""`; a exportação traz `telefone: null`;
--   2. conta antiga mantém o telefone guardado, que sai só na exportação dos próprios dados (LGPD art. 18);
--      criar_conta e minha_conta devolvem "", antes e depois de uma futura anulação da coluna;
--   3. candidatar (inclusive o reenvio), escolher_candidato, meus_turnos e a exportação não levam o telefone
--      da outra parte, mesmo quando ela tem um guardado;
--   4. contato_do_turno responde 410 igual para turno próprio, alheio, inexistente, `turno_id` ausente e
--      bloqueio, e para a conta suspensa; sem sessão, sem conta, encerrada e anonimizada, 401;
--   5. no catálogo, nenhuma função que o cliente executa monta telefone ou WhatsApp.
--
-- Telefones sintéticos. Ids próprios, começando em `c9300000`.

begin;
set local frila.agendador_secret = 'segredo-de-teste';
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

-- A recusa inteira (envelope e status), para comparar duas chamadas entre si.
create function pg_temp.recusa(conta uuid, sql text) returns text
language plpgsql as $$
declare v_det text; v_msg text;
begin
  perform pg_temp.como(conta, sql);
  return 'SEM RECUSA';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_det = pg_exception_detail;
  v_msg := sqlerrm;
  return (v_msg::jsonb->>'code') || ' ' || (v_det::jsonb->>'status');
end $$;

-- Dona (contratante), um profissional que se candidata, outro que é terceiro, e um sem perfil de nada.
select pg_temp.autenticar('c9300000-0000-4000-8000-0000000000d1', 'dona@c930.test');
select pg_temp.autenticar('c9300000-0000-4000-8000-0000000000e1', 'um@c930.test');
select pg_temp.autenticar('c9300000-0000-4000-8000-0000000000e2', 'dois@c930.test');
select pg_temp.autenticar('c9300000-0000-4000-8000-0000000000e3', 'semconta@c930.test');

select pg_temp.como('c9300000-0000-4000-8000-0000000000d1',
  $$ select public.criar_conta(perfil => 'contratante', nome => 'Dona Antiga', nascimento => '1980-01-01', termos_versao => '2026-09-22') $$);
select pg_temp.como('c9300000-0000-4000-8000-0000000000e1',
  $$ select public.criar_conta(perfil => 'profissional', nome => 'Prof Antigo', nascimento => '1995-01-01', termos_versao => '2026-09-22') $$);
select pg_temp.como('c9300000-0000-4000-8000-0000000000e2',
  $$ select public.criar_conta(perfil => 'profissional', nome => 'Prof Novo', nascimento => '1995-01-01', termos_versao => '2026-09-22') $$);

-- ── 1. Conta nova, sem telefone ───────────────────────────────────────────────
select is(
  (select count(*)::int from public.usuario
    where id::text like 'c9300000-%' and estado = 'ativa' and telefone is null),
  3,
  'conta ativa nasce sem telefone');

-- A chave fica, vazia: os apps instalados leem `Usuario.telefone` como texto obrigatório (iOS e Android).
select is(
  pg_temp.como('c9300000-0000-4000-8000-0000000000e2', 'select public.minha_conta()')->'telefone',
  '""'::jsonb,
  'conta nova: minha_conta traz telefone = ""');

select is(
  privado.meus_dados('c9300000-0000-4000-8000-0000000000e2')->'conta'->'telefone',
  'null'::jsonb,
  'a exportação da conta nova traz telefone: null (chave presente)');

-- ── 2. Conta antiga: o telefone guardado fica ─────────────────────────────────
-- Simula quem se cadastrou antes da 0.2.123.
update public.usuario set telefone = '+5561993000001' where id = 'c9300000-0000-4000-8000-0000000000d1';
update public.usuario set telefone = '+5561993000011' where id = 'c9300000-0000-4000-8000-0000000000e1';

select is(
  pg_temp.como('c9300000-0000-4000-8000-0000000000d1', 'select public.minha_conta()')->'telefone',
  '""'::jsonb,
  'conta antiga: minha_conta devolve telefone = "", e não o número guardado');

select is(
  privado.meus_dados('c9300000-0000-4000-8000-0000000000d1')->'conta'->>'telefone',
  '+5561993000001',
  'conta antiga: a exportação dos próprios dados preserva o telefone (LGPD art. 18)');

select is(
  pg_temp.como('c9300000-0000-4000-8000-0000000000d1',
    $$ select public.criar_conta('contratante','Dona Antiga','+5561993009999','1980-01-01','2026-09-22') $$)->'telefone',
  '""'::jsonb,
  'o reenvio do cadastro pelo app antigo devolve telefone = ""');

select is(
  (select telefone from public.usuario where id = 'c9300000-0000-4000-8000-0000000000d1'),
  '+5561993000001',
  'e não troca o telefone guardado');

-- Uma futura anulação dos números gravados não muda a resposta: o valor é constante, não vem da coluna. Feita e
-- desfeita aqui, porque os casos de baixo precisam do número guardado.
update public.usuario set telefone = null where id = 'c9300000-0000-4000-8000-0000000000d1';
select is(
  pg_temp.como('c9300000-0000-4000-8000-0000000000d1', 'select public.minha_conta()')->'telefone',
  '""'::jsonb,
  'com a coluna anulada, minha_conta continua devolvendo "", e não null');
select is(
  (select telefone from public.usuario where id = 'c9300000-0000-4000-8000-0000000000d1'),
  null,
  'e a coluna estava mesmo nula');
update public.usuario set telefone = '+5561993000001' where id = 'c9300000-0000-4000-8000-0000000000d1';

-- ── 3. Nada da outra parte ────────────────────────────────────────────────────
create temp table fn as select (select id from public.funcao where nome = 'garçom') as garcom;

select pg_temp.como(c, format(
  $sql$ select public.criar_perfil_profissional(array[%L]::uuid[],
          '{"latitude":-15.7900,"longitude":-47.8850}'::jsonb) $sql$, (select garcom from fn)))
  from unnest(array['c9300000-0000-4000-8000-0000000000e1',
                    'c9300000-0000-4000-8000-0000000000e2']::uuid[]) c;

create temp table casa as
  select (pg_temp.como('c9300000-0000-4000-8000-0000000000d1',
    $$ select public.cadastrar_estabelecimento('Casa 930','04252011000110','food_service',
         'SCLN 406','{"latitude":-15.7910,"longitude":-47.8860}') $$)->>'id')::uuid as id;

create function pg_temp.vaga(modo text, dias int, chave uuid) returns uuid
language sql as $$
  select (pg_temp.como('c9300000-0000-4000-8000-0000000000d1', format(
    $sql$ select public.publicar_vaga(%L, %L, %L, %L, 'CLN 406',
            '{"latitude":-15.7910,"longitude":-47.8860}'::jsonb,
            18000, 1, true, true, false, 'Seu Zé', %L, %L) $sql$,
    (select id from casa), (select garcom from fn),
    privado.agora() + make_interval(days => dias),
    privado.agora() + make_interval(days => dias, hours => 5), modo, chave))->>'vaga_id')::uuid
$$;

create temp table v as
  select pg_temp.vaga('urgencia', 3, 'c9300000-0000-4000-8000-000000000901') as urgencia,
         pg_temp.vaga('selecao',  6, 'c9300000-0000-4000-8000-000000000902') as selecao;

create temp table r as
  select pg_temp.como('c9300000-0000-4000-8000-0000000000e1',
    format('select public.candidatar(%L)', (select urgencia from v))) as j;

select ok(
  (select j ? 'contato' and j->'contato' = 'null'::jsonb and j::text !~ '993000001' from r),
  'candidatar: contato null e sem o telefone guardado da casa');

select ok(
  (select x ? 'contato' and x->'contato' = 'null'::jsonb and x::text !~ '993000001'
     from (select pg_temp.como('c9300000-0000-4000-8000-0000000000e1',
             format('select public.candidatar(%L)', (select urgencia from v))) as x) s),
  'candidatar, reenvio idempotente: contato null também');

create temp table cand as
  select (pg_temp.como('c9300000-0000-4000-8000-0000000000e1',
    format('select public.candidatar(%L)', (select selecao from v)))->>'candidatura_id')::uuid as id;

create temp table escolha as
  select pg_temp.como('c9300000-0000-4000-8000-0000000000d1',
    format('select public.escolher_candidato(%L)', (select id from cand))) as j;

select ok(
  (select j ? 'contato' and j->'contato' = 'null'::jsonb and j::text !~ '993000011' from escolha),
  'escolher_candidato: contato null e sem o telefone guardado do profissional');

create temp table turnos_prof as
  select pg_temp.como('c9300000-0000-4000-8000-0000000000e1', 'select public.meus_turnos()') as j;
create temp table turnos_casa as
  select pg_temp.como('c9300000-0000-4000-8000-0000000000d1',
    format('select public.meus_turnos(null, null, %L)', (select id from casa))) as j;

select ok(
  (select jsonb_array_length(j) = 2 and j::text !~ '993000001'
          and not exists (select 1 from jsonb_array_elements(j) e
                           where not (e ? 'contato_visivel_ate') or e->'contato_visivel_ate' <> 'null'::jsonb)
     from turnos_prof),
  'meus_turnos do profissional: contato_visivel_ate null e sem o telefone da casa');

select ok(
  (select jsonb_array_length(j) = 2 and j::text !~ '993000011'
          and not exists (select 1 from jsonb_array_elements(j) e
                           where e->'contato_visivel_ate' <> 'null'::jsonb)
     from turnos_casa),
  'meus_turnos da casa: contato_visivel_ate null e sem o telefone do profissional');

select ok(
  privado.meus_dados('c9300000-0000-4000-8000-0000000000e1')::text !~ '993000001',
  'a exportação do profissional não leva o telefone da casa');

select ok(
  privado.meus_dados('c9300000-0000-4000-8000-0000000000d1')::text !~ '993000011',
  'a exportação da casa não leva o telefone do profissional');

-- ── 4. contato_do_turno ───────────────────────────────────────────────────────
create temp table t as select (j->>'turno_id')::uuid as id from r;
create temp table q as select format('select public.contato_do_turno(%L::uuid)', (select id from t)) as sql;

select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e1', (select sql from q)),
  'contato_descontinuado 410', 'turno próprio: 410');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e2', (select sql from q)),
  'contato_descontinuado 410', 'turno alheio: o mesmo 410');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e1',
    $$ select public.contato_do_turno('c9300000-0000-4000-8000-00000000ffff') $$),
  'contato_descontinuado 410', 'turno inexistente: o mesmo 410');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e1', 'select public.contato_do_turno()'),
  'contato_descontinuado 410', 'turno_id ausente: o mesmo 410, e não 422');

insert into public.bloqueio (autor_id, bloqueado_id)
values ('c9300000-0000-4000-8000-0000000000e1', 'c9300000-0000-4000-8000-0000000000d1');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e1', (select sql from q)),
  'contato_descontinuado 410', 'com bloqueio: o mesmo 410');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000d1', (select sql from q)),
  'contato_descontinuado 410', 'com bloqueio, do outro lado: o mesmo 410');

update public.usuario set estado = 'suspensa' where id = 'c9300000-0000-4000-8000-0000000000e2';
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e2', (select sql from q)),
  'contato_descontinuado 410', 'conta suspensa: 410, e não 403');

select throws_ok(
  'select public.contato_do_turno()',
  'PGRST', '{"code" : "nao_autenticado", "message" : "nao_autenticado", "details" : null, "hint" : null}',
  'sem sessão: 401');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e3', (select sql from q)),
  'nao_autenticado 401', 'sessão sem conta no produto: 401');

-- Conta encerrada pelo caminho de verdade (excluir_conta anonimiza).
select privado.excluir_conta('c9300000-0000-4000-8000-0000000000e2');
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e2', (select sql from q)),
  'nao_autenticado 401', 'conta encerrada: 401');

update public.usuario set estado = 'anonimizada', anonimizado_em = now()
 where id = 'c9300000-0000-4000-8000-0000000000e1';
select is(
  pg_temp.recusa('c9300000-0000-4000-8000-0000000000e1', (select sql from q)),
  'nao_autenticado 401', 'conta anonimizada: 401');

select ok(
  not has_function_privilege('anon', 'public.contato_do_turno(uuid)', 'execute'),
  'anon segue sem executar contato_do_turno');

-- ── 5. Catálogo ───────────────────────────────────────────────────────────────
-- Funções que o cliente (anon ou authenticated) executa cujo código cita telefone, WhatsApp ou as funções de
-- contato. Lista vazia: nenhuma saída de telefone alcançável pelo app.
select is(
  (select coalesce(string_agg(n.nspname || '.' || p.proname, ', ' order by 1), '')
     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname in ('public', 'privado')
      and (has_function_privilege('authenticated', p.oid, 'execute')
           or has_function_privilege('anon', p.oid, 'execute'))
      -- Sem os comentários do corpo (`detalhe_chamada` anota "Nunca telefone" num deles) e sem a única linha que
      -- referencia o parâmetro ignorado de `criar_conta`, só para o lint. Qualquer outro uso reprova.
      and replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), 'perform criar_conta.telefone;', '')
            ~* '\mtelefone\M|whatsapp|wa\.me|contato_do_(estabelecimento|profissional)'),
  '',
  'nenhuma função executável pelo cliente cita telefone, WhatsApp ou as funções de contato');

select ok(
  pg_get_functiondef('public.conta_em_json(public.usuario)'::regprocedure) !~ '\.telefone',
  'conta_em_json, usada por criar_conta e minha_conta, não lê a coluna telefone');

-- A restrição saiu, o formato ficou.
select ok(
  not exists (select 1 from pg_constraint where conname = 'telefone_ate_anonimizar')
  and exists (select 1 from pg_constraint where conname = 'telefone_e164'),
  'telefone_ate_anonimizar saiu e telefone_e164 ficou');

select * from finish();
rollback;
