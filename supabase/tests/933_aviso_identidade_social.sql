begin;
select plan(19);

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
select is((select count(*) from avisos_933), 1::bigint, 'primeira vinculação grava um aviso');
select is((select message from fila_933 limit 1),
  '{"tipo":"identidade_social_vinculada","usuario_id":"93300000-0000-4000-8000-000000000001","provedor":"apple"}'::jsonb,
  'fila recebe só tipo, ID opaco e provedor');

select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000001', '93300000-0000-4000-8000-000000000102', 'apple'
)->>'ok', 'true', 'login repetido segue permitido');
select is((select count(*) from avisos_933), 1::bigint, 'login repetido não grava novo aviso');
select is((select count(*) from fila_933), 1::bigint, 'login repetido não reenfileira');

select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000002', '93300000-0000-4000-8000-000000000103', 'apple'
)->>'ok', 'true', 'conta social-only pode entrar');
select is((select count(*) from avisos_933), 1::bigint, 'conta social-only não gera aviso');
select is((select count(*) from fila_933), 1::bigint, 'conta social-only não enfileira aviso');

select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000001', 'apple'),
  'titular-933@frila.test', 'ambiente de envio resolve endereço em auth.users');
do $$
begin
  perform privado.registrar_aviso_identidade_social_enviado('93300000-0000-4000-8000-000000000001', 'apple');
end $$;
select is((select enviado_em from avisos_933), privado.agora(), 'marcação preenche enviado_em');
select is(privado.dados_do_aviso_identidade_social('93300000-0000-4000-8000-000000000001', 'apple'),
  null::text, 'aviso já enviado não é elegível');

create function pg_temp.recusar_aviso_933() returns trigger language plpgsql as $$
begin
  raise exception 'fila indisponível no teste';
end $$;
create trigger recusar_aviso_933 before insert on pgmq.q_email
  for each row when (new.message->>'tipo' = 'identidade_social_vinculada')
  execute function pg_temp.recusar_aviso_933();

select is(privado.concluir_login_social(
  '93300000-0000-4000-8000-000000000003', '93300000-0000-4000-8000-000000000104', 'google', repeat('a', 64)
)->>'ok', 'true', 'falha real de insert na fila não derruba login');
select ok(exists (select 1 from privado.sessoes_verificadas
  where session_id = '93300000-0000-4000-8000-000000000104'), 'falha preserva a sessão verificada');
select ok(exists (select 1 from privado.tokens_sociais_consumidos
  where token_hash = repeat('a', 64) and usuario_id = '93300000-0000-4000-8000-000000000003'),
  'falha preserva o registro antirreplay');
select is((select count(*) from avisos_933), 1::bigint, 'falha desfaz o registro do aviso');
select is((select count(*) from fila_933), 1::bigint, 'falha não deixa mensagem na fila');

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

select ok(
  has_function_privilege('service_role', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and has_function_privilege('service_role', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'privado.dados_do_aviso_identidade_social(uuid,text)', 'EXECUTE')
  and not has_function_privilege('anon', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE')
  and not has_function_privilege('authenticated', 'privado.registrar_aviso_identidade_social_enviado(uuid,text)', 'EXECUTE'),
  'somente service_role pode executar as RPCs entre os papéis da API');

select * from finish();
rollback;
