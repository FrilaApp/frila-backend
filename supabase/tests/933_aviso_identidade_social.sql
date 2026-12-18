begin;
select plan(34);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agendador_secret', '', true);
select set_config('frila.agora', '2026-12-15 10:00:00+00', true);

insert into auth.users (id, email, encrypted_password, raw_app_meta_data, raw_user_meta_data)
values
  ('93300000-0000-4000-8000-000000000001', 'titular-933@frila.test', '', '{}', '{}'),
  ('93300000-0000-4000-8000-000000000002', 'social-933@frila.test', '', '{}', '{}'),
  ('93300000-0000-4000-8000-000000000003', 'fila-933@frila.test', '', '{}', '{}');

insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
select usuario_id::uuid, identidade, jsonb_build_object('sub', identidade), provedor,
       privado.agora(), privado.agora()
  from (values
    ('93300000-0000-4000-8000-000000000001', '933-email-1', 'email'),
    ('93300000-0000-4000-8000-000000000001', '933-apple-1', 'apple'),
    ('93300000-0000-4000-8000-000000000002', '933-apple-2', 'apple'),
    ('93300000-0000-4000-8000-000000000003', '933-email-3', 'email'),
    ('93300000-0000-4000-8000-000000000003', '933-google-3', 'google')
  ) as identidades(usuario_id, identidade, provedor);

create temp view avisos_933 as
select * from privado.aviso_identidade_social
 where usuario_id::text like '93300000-%';

create temp view fila_933 as
select message from pgmq.q_email
 where message->>'tipo' = 'identidade_social_vinculada'
   and message->>'usuario_id' like '93300000-%';

select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000001', '93300000-0000-4000-8000-000000000101', 'apple'
), '{"ok":true,"precisa_definir_senha":false}'::jsonb, 'primeiro login preserva o contrato');
select is((select count(*) from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000001'),
  1::bigint, 'primeira vinculação grava um aviso');
select is((select message from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000001' limit 1),
  '{"tipo":"identidade_social_vinculada","usuario_id":"93300000-0000-4000-8000-000000000001","provedor":"apple"}'::jsonb,
  'fila recebe só tipo, ID opaco e provedor');

select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000001', '93300000-0000-4000-8000-000000000102', 'apple'
)->>'ok', 'true', 'login repetido segue permitido');
select is((select count(*) from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000001'),
  1::bigint, 'login repetido não grava novo aviso');
select is((select count(*) from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000001'),
  1::bigint, 'login repetido não reenfileira');

-- Social-only apple (sem aviso, linha já conhecida) -> vincula google (avisa google) -> novo login apple (sem aviso falso)
select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000002', '93300000-0000-4000-8000-000000000103', 'apple'
)->>'ok', 'true', 'conta social-only pode entrar');
select is((select enviado_em from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000002' and provedor = 'apple'),
  privado.agora(), 'conta social-only registra identidade inicial como já conhecida');
select is((select count(*) from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000002'),
  0::bigint, 'conta social-only não enfileira aviso');
select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000002', 'apple'),
  null::text, 'identidade social-only já conhecida não é elegível para envio');

insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
values (
  '93300000-0000-4000-8000-000000000002', '933-google-2',
  jsonb_build_object('sub', '933-google-2'), 'google', privado.agora(), privado.agora()
);
select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000002', '93300000-0000-4000-8000-000000000106', 'google'
)->>'ok', 'true', 'vinculação de segundo provedor em conta social-only conclui login');
select ok(exists (
  select 1 from avisos_933
   where usuario_id = '93300000-0000-4000-8000-000000000002'
     and provedor = 'google'
     and enviado_em is null
), 'vinculação de google em conta social-only grava aviso pendente');
select is((select message from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000002' limit 1),
  '{"tipo":"identidade_social_vinculada","usuario_id":"93300000-0000-4000-8000-000000000002","provedor":"google"}'::jsonb,
  'vinculação de google enfileira aviso para google');
select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000002', '93300000-0000-4000-8000-000000000107', 'apple'
)->>'ok', 'true', 'novo login com apple após vincular google segue permitido');
select is((select count(*) from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000002'),
  1::bigint, 'novo login com apple já conhecida não dispara aviso falso');
select is((select count(*) from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000002'),
  2::bigint, 'conta social-only mantém exatamente apple conhecida e google vinculada');

select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000001', 'apple'),
  'titular-933@frila.test', 'ambiente de envio resolve endereço em auth.users');
do $$
begin
  perform privado.registrar_aviso_identidade_social_enviado('93300000-0000-4000-8000-000000000001', 'apple');
end $$;
select is((select enviado_em from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000001' and provedor = 'apple'),
  privado.agora(), 'marcação preenche enviado_em');
select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000001', 'apple'),
  null::text, 'aviso já enviado não é elegível');

-- Preservação e restauração de lock_timeout (menor 50ms e maior 5s) em sucesso
select set_config('lock_timeout', '50ms', true);
do $$
begin
  perform privado.concluir_login_social(
    '93300000-0000-4000-8000-000000000001', '93300000-0000-4000-8000-000000000108', 'apple'
  );
end $$;
select is(current_setting('lock_timeout'), '50ms', 'sucesso preserva lock_timeout menor (50ms)');

select set_config('lock_timeout', '5s', true);
do $$
begin
  perform privado.concluir_login_social(
    '93300000-0000-4000-8000-000000000001', '93300000-0000-4000-8000-000000000109', 'apple'
  );
end $$;
select is(current_setting('lock_timeout'), '5s', 'sucesso restaura lock_timeout maior (5s)');

create function pg_temp.recusar_aviso_933() returns trigger language plpgsql as $$
begin
  raise exception 'fila indisponível no teste';
end $$;
create trigger recusar_aviso_933 before insert on pgmq.q_email
  for each row when (new.message->>'tipo' = 'identidade_social_vinculada')
  execute function pg_temp.recusar_aviso_933();

-- Falha injetada com lock_timeout maior (5s)
select set_config('lock_timeout', '5s', true);
select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000003', '93300000-0000-4000-8000-000000000104', 'google', repeat('a', 64)
)->>'ok', 'true', 'falha real de insert na fila não derruba login');
select is(current_setting('lock_timeout'), '5s', 'falha injetada restaura lock_timeout maior (5s)');
select ok(exists (select 1 from privado.sessoes_verificadas
  where session_id = '93300000-0000-4000-8000-000000000104'), 'falha preserva a sessão verificada');
select ok(exists (select 1 from privado.tokens_sociais_consumidos
  where token_hash = repeat('a', 64) and usuario_id = '93300000-0000-4000-8000-000000000003'),
  'falha preserva o registro antirreplay');
select is((select count(*) from avisos_933 where usuario_id = '93300000-0000-4000-8000-000000000003'),
  0::bigint, 'falha desfaz o registro do aviso');
select is((select count(*) from fila_933 where message->>'usuario_id' = '93300000-0000-4000-8000-000000000003'),
  0::bigint, 'falha não deixa mensagem na fila');

-- Falha injetada com lock_timeout menor (50ms)
select set_config('lock_timeout', '50ms', true);
do $$
begin
  perform privado.concluir_login_social(
    '93300000-0000-4000-8000-000000000003', '93300000-0000-4000-8000-000000000105', 'google'
  );
end $$;
select is(current_setting('lock_timeout'), '50ms', 'falha injetada preserva lock_timeout menor (50ms)');
select set_config('lock_timeout', '0', true);

drop trigger recusar_aviso_933 on pgmq.q_email;

insert into public.usuario (
  id, perfil, nome, nascimento, termos_versao, termos_aceite_em, estado, anonimizado_em
) values (
  '93300000-0000-4000-8000-000000000003', 'contratante', 'Conta encerrada',
  '1990-01-01', '2026-11-16', privado.agora(), 'anonimizada', privado.agora()
);
insert into privado.aviso_identidade_social (usuario_id, provedor, enfileirado_em)
values ('93300000-0000-4000-8000-000000000003', 'google', privado.agora());
select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000003', 'google'),
  null::text, 'conta anonimizada não é elegível mesmo com aviso pendente e auth.users.email');

select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000002', 'google'),
  'social-933@frila.test', 'conta ativa com aviso pendente resolve endereço antes de deleted_at');
update auth.users set deleted_at = privado.agora()
 where id = '93300000-0000-4000-8000-000000000002';
select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000002', 'google'),
  null::text, 'conta com auth.users.deleted_at preenchido não é elegível');

select throws_ok(
  $$ insert into privado.aviso_identidade_social (usuario_id, provedor, enfileirado_em)
     values ('93300000-0000-4000-8000-000000000001', 'externo', privado.agora()) $$,
  '23514', null, 'CHECK provedor em aviso_identidade_social recusa valor inválido'
);

select ok(
  has_function_privilege('service_role', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and has_function_privilege('service_role', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE'),
  'somente service_role pode executar as RPCs entre os papéis da API');

select ok(
  not has_table_privilege('anon', 'privado.aviso_identidade_social', 'SELECT, INSERT, UPDATE, DELETE')
  and not has_table_privilege('authenticated', 'privado.aviso_identidade_social', 'SELECT, INSERT, UPDATE, DELETE')
  and not has_table_privilege('service_role', 'privado.aviso_identidade_social', 'SELECT, INSERT, UPDATE, DELETE'),
  'nenhum papel da API tem privilégio direto na tabela privado.aviso_identidade_social');

select * from finish();
rollback;
