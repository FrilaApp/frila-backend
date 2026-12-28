-- O reenvio do registro que já está gravado devolve o que está gravado, mesmo depois do prazo.
--
-- Reenvio é o mesmo turno, da mesma conta, com a mesma hora do toque (`registrado_em`). Nada passa a ser aceito fora do
-- prazo: a primeira chegada e a primeira saída tardias seguem recusadas, e o reenvio não grava nada.
--
-- Ids próprios, começando em `ce580000`.

begin;
set local frila.agendador_secret = 'segredo-de-teste';
select plan(24);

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

-- A resposta como está, ou a recusa de public.erro como "status codigo motivo".
create function pg_temp.responde(conta uuid, sql text) returns text
language plpgsql as $$
declare msg text; det text;
begin
  return pg_temp.como(conta, sql)::text;
exception when sqlstate 'PGRST' then
  get stacked diagnostics msg = message_text, det = pg_exception_detail;
  return concat_ws(' ', det::jsonb ->> 'status', msg::jsonb ->> 'code', msg::jsonb ->> 'details');
end $$;

select pg_temp.autenticar('ce580000-0000-4000-8000-0000000000d1','dona@reenvio.test');
select pg_temp.autenticar('ce580000-0000-4000-8000-0000000000e1','e1@reenvio.test');
select pg_temp.autenticar('ce580000-0000-4000-8000-0000000000e2','e2@reenvio.test');

select pg_temp.como('ce580000-0000-4000-8000-0000000000d1',
  $$ select public.criar_conta('contratante','Dona do Reenvio','+5561944580001','1980-01-01','2026-09-22') $$);
select pg_temp.como('ce580000-0000-4000-8000-0000000000e1',
  $$ select public.criar_conta('profissional','Reenvio Um','+5561944580011','1995-01-01','2026-09-22') $$);
select pg_temp.como('ce580000-0000-4000-8000-0000000000e2',
  $$ select public.criar_conta('profissional','Reenvio Dois','+5561944580012','1995-01-01','2026-09-22') $$);

create temp table fn as select (select id from public.funcao where nome = 'garçom') as garcom;

create function pg_temp.perfil(conta uuid) returns void
language plpgsql as $corpo$
begin
  perform pg_temp.como(conta, format(
    $sql$ select public.criar_perfil_profissional(array[%L]::uuid[],
            '{"latitude":-15.7900,"longitude":-47.8850}'::jsonb) $sql$, (select garcom from fn)));
end $corpo$;

select pg_temp.perfil('ce580000-0000-4000-8000-0000000000e1');
select pg_temp.perfil('ce580000-0000-4000-8000-0000000000e2');

create temp table casa as
  select (pg_temp.como('ce580000-0000-4000-8000-0000000000d1',
    $$ select public.cadastrar_estabelecimento('Casa do Reenvio','04252011000110','food_service',
         'SCLN 406','{"latitude":-15.7910,"longitude":-47.8860}') $$)->>'id')::uuid as id;

create temp table quando as
  select (privado.agora() + interval '2 days')         as ini,
         (privado.agora() + interval '2 days 6 hours') as fim;

create function pg_temp.publicar(chave uuid) returns uuid
language plpgsql as $corpo$
begin
  return (pg_temp.como('ce580000-0000-4000-8000-0000000000d1', format(
    $sql$ select public.publicar_vaga(%L, %L, %L, %L, 'CLN 406',
         '{"latitude":-15.7910,"longitude":-47.8860}'::jsonb,
         18000, 1, true, true, false, 'Seu Zé', 'urgencia', %L) $sql$,
    (select id from casa), (select garcom from fn),
    (select ini from quando), (select fim from quando), chave))->>'vaga_id')::uuid;
end $corpo$;

-- `um`: chegada e saída gravadas no prazo. `dois`: chegada gravada e saída nunca enviada.
create temp table t as
  select (pg_temp.como('ce580000-0000-4000-8000-0000000000e1',
            format($$ select public.candidatar(%L) $$,
                   pg_temp.publicar('ce580000-0000-4000-8000-000000000001')))->>'turno_id')::uuid as um,
         (pg_temp.como('ce580000-0000-4000-8000-0000000000e2',
            format($$ select public.candidatar(%L) $$,
                   pg_temp.publicar('ce580000-0000-4000-8000-000000000002')))->>'turno_id')::uuid as dois;

-- A resposta em jsonb; a recusa vira {"recusa": ...}, para a comparação falhar em vez de quebrar o arquivo.
create function pg_temp.j(texto text) returns jsonb language sql as $$
  select case when texto like '{%' then texto::jsonb else jsonb_build_object('recusa', texto) end $$;

create function pg_temp.relogio(instante timestamptz) returns void language sql as $$
  select set_config('frila.agora', instante::text, true) $$;

create function pg_temp.chegada(conta uuid, turno uuid, toque timestamptz, distancia int default 150) returns text
language sql as $$
  select pg_temp.responde(conta, format('select public.fazer_checkin(%L, %s, %L)', turno, distancia, toque)) $$;

create function pg_temp.saida(conta uuid, turno uuid, toque timestamptz, distancia int default 350) returns text
language sql as $$
  select pg_temp.responde(conta, format('select public.fazer_checkout(%L, %s, %L)', turno, distancia, toque)) $$;

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

-- ── No prazo ──────────────────────────────────────────────────────────────────
select pg_temp.relogio(ini - interval '30 minutes') from quando;

create temp table resposta (o_que text primary key, texto text);
insert into resposta
  select 'chegada', pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes')
    from t, quando q;
insert into resposta
  select 'chegada dois', pg_temp.chegada('ce580000-0000-4000-8000-0000000000e2', t.dois, q.ini - interval '31 minutes')
    from t, quando q;

select is((select texto::jsonb ->> 'verificacao' from resposta where o_que = 'chegada'), 'pendente',
  'preparo: a chegada com o código ligado fica pendente');

select pg_temp.relogio(ini - interval '20 minutes') from quando;
select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes') from t, quando q;
select is((select x.checkin_recebido_em from public.turno x, t where x.id = t.um),
          (select ini - interval '20 minutes' from quando),
  'dentro do prazo, o reenvio da chegada continua renovando a proximidade, como antes');

select pg_temp.relogio(fim - interval '5 minutes') from quando;
insert into resposta
  select 'saída', pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '5 minutes')
    from t, quando q;

select is((select texto::jsonb ->> 'distancia_m' from resposta where o_que = 'saída'), '350',
  'preparo: a saída é gravada no prazo');

create temp table antes as
  select x.* from public.turno x, t where x.id in (t.um, t.dois);
create temp table avisos as select count(*) as n from public.notificacao;

-- ── A chegada reenviada depois do fim ─────────────────────────────────────────
select pg_temp.relogio(fim + interval '1 minute') from quando;

select is(
  (select pg_temp.j(pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes', 999))
            ->> 'registrado_em' from t, quando q),
  (select texto::jsonb ->> 'registrado_em' from resposta where o_que = 'chegada'),
  'depois do fim, o reenvio da chegada devolve a hora gravada');

select is(
  (select pg_temp.j(pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes', 999))
            - 'codigo_disponivel' from t, quando q),
  (select texto::jsonb - 'codigo_disponivel' from resposta where o_que = 'chegada'),
  'e o resto da resposta é o gravado, não o que o reenvio trouxe');

select is(
  (select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '31 minutes') from t, quando q),
  '422 fora_da_janela',
  'outra hora de toque não é reenvio: recusada como antes');

select is(
  (select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e2', t.um, q.ini - interval '32 minutes') from t, quando q),
  '404 nao_encontrado',
  'outra pessoa não recebe o registro');

-- ── A saída reenviada depois do prazo ─────────────────────────────────────────
select pg_temp.relogio(fim + interval '3 hours') from quando;

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '5 minutes', 999)
     from t, quando q),
  (select texto from resposta where o_que = 'saída'),
  'depois do prazo, o reenvio da saída devolve exatamente o que foi gravado');

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '4 minutes') from t, quando q),
  '422 fora_da_janela',
  'outra hora de toque não é reenvio: recusada como antes');

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, null) from t, quando q),
  '422 campo_obrigatorio registrado_em',
  'sem a hora do toque não há como reconhecer o reenvio');

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e2', t.um, q.fim - interval '5 minutes') from t, quando q),
  '404 nao_encontrado',
  'outra pessoa não recebe o registro');

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e2', t.dois, q.fim - interval '5 minutes') from t, quando q),
  '422 fora_da_janela',
  'a primeira saída tardia segue recusada, mesmo com a hora já usada em outro turno');

-- ── Nada muda no banco ────────────────────────────────────────────────────────
select results_eq(
  $$ select x.* from public.turno x, t where x.id in (t.um, t.dois) order by x.id $$,
  $$ select * from antes order by id $$,
  'nenhum reenvio e nenhuma recusa altera os turnos');

select is((select count(*) from public.notificacao), (select n from avisos),
  'nem gera aviso novo');

-- ── Posição cancelada, ou com falta: como antes ───────────────────────────────
update public.posicao set estado = 'cancelada'
 where id = (select x.posicao_id from public.turno x, t where x.id = t.um);

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '5 minutes') from t, quando q),
  '422 fora_da_janela',
  'cancelada: o reenvio tardio da saída continua recusado');

select is(
  (select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes') from t, quando q),
  '422 fora_da_janela',
  'cancelada: o da chegada também');

update public.posicao set falta = true
 where id = (select x.posicao_id from public.turno x, t where x.id = t.um);

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '5 minutes') from t, quando q),
  '422 fora_da_janela',
  'falta marcada: o reenvio tardio da saída continua recusado');

select is(
  (select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes') from t, quando q),
  '422 fora_da_janela',
  'falta marcada: o da chegada também');

-- Dentro do prazo, a resposta que já existia em posição cancelada também não muda.
select pg_temp.relogio(fim - interval '1 minute') from quando;

select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e1', t.um, q.fim - interval '5 minutes') from t, quando q),
  (select texto from resposta where o_que = 'saída'),
  'no prazo, o reenvio da saída em posição cancelada responde o gravado, como antes');

select is(
  (select pg_temp.j(pg_temp.chegada('ce580000-0000-4000-8000-0000000000e1', t.um, q.ini - interval '32 minutes')) ->> 'registrado_em'
     from t, quando q),
  (select texto::jsonb ->> 'registrado_em' from resposta where o_que = 'chegada'),
  'e o da chegada também, como antes');

-- ── Permissões ────────────────────────────────────────────────────────────────
select is(
  (select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('fazer_checkin','fazer_checkout') and p.prosecdef
      and has_function_privilege('authenticated', p.oid, 'execute')
      and not has_function_privilege('anon', p.oid, 'execute')),
  2,
  'as duas continuam definer, abertas a quem entrou e fechadas a quem não entrou');

select is(
  (select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace
      and p.proname in ('fazer_checkin','fazer_checkout')),
  2,
  'sem sobrecarga nova');

select pg_temp.relogio(fim + interval '3 hours') from quando;
select is(
  (select pg_temp.saida('ce580000-0000-4000-8000-0000000000e2', t.dois, q.fim - interval '5 minutes') from t, quando q),
  '422 fora_da_janela',
  'ao fim de tudo, o turno sem saída continua sem saída');

-- A conta de demonstração atravessa a janela: o reenvio dela depois do fim segue renovando a chegada, como antes.
update public.usuario set demonstracao = true where id = 'ce580000-0000-4000-8000-0000000000e2';
select pg_temp.relogio(fim + interval '4 hours') from quando;
select pg_temp.chegada('ce580000-0000-4000-8000-0000000000e2', t.dois, q.ini - interval '31 minutes') from t, quando q;
select is((select x.checkin_recebido_em from public.turno x, t where x.id = t.dois),
          (select fim + interval '4 hours' from quando),
  'na conta de demonstração, o reenvio da chegada depois do fim continua renovando');

select set_config('frila.agora', '', true);

select * from finish();
rollback;
