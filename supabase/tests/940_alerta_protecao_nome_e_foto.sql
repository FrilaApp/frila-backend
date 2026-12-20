-- 940_alerta_protecao_nome_e_foto.sql
--
-- A privado.verificar_saude avisa a equipe quando a proteção de nome e foto do login social para de valer (migração
-- 20261220120000): gatilho ausente, ligação ou conta com nome ou foto, e entrada não terminada com mais de 2 dias.
-- O aviso leva só contagem. Massa sintética; o arquivo desfaz tudo no rollback.

begin;
insert into privado.ambiente (eh_teste) values (true) on conflict do nothing;
select plan(25);

delete from auth.flow_state;
delete from cron.job_run_details where jobid in
  (select jobid from cron.job where jobname = 'apagar_entradas_nao_terminadas');

create function pg_temp.id(n integer) returns uuid language sql immutable as $$
  select ('c9400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;
create function pg_temp.conta(n integer, metadados jsonb default '{}') returns void language sql as $$
  insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at,
                          updated_at, is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated',
          'nome940-' || n || '@test.invalid', '{}', metadados, now(), now(), false, false);
$$;
create function pg_temp.ligacao(n integer, provedor text, dados jsonb) returns void language sql as $$
  insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
  values (pg_temp.id(n), provedor || '-940-' || n, dados, provedor, now(), now());
$$;
create function pg_temp.entrada(n integer, idade interval) returns void language sql as $$
  insert into auth.flow_state (id, auth_code, code_challenge_method, code_challenge, provider_type,
                               authentication_method, created_at, updated_at)
  values (pg_temp.id(n), 'cod-940-' || n, 's256', repeat('c', 43), 'google', 'oauth',
          privado.agora() - idade, privado.agora() - idade);
$$;
-- Roda a saúde com o teto de 1 por hora zerado e devolve o valor do aviso com o código pedido (null: não avisou).
create function pg_temp.aviso(codigo_pedido text) returns numeric language plpgsql as $$
declare v numeric;
begin
  delete from privado.alerta_emitido;
  delete from pgmq.q_email;
  perform privado.verificar_saude();
  select (message ->> 'valor')::numeric into v from pgmq.q_email
   where message ->> 'tipo' = 'alerta' and message ->> 'codigo' = codigo_pedido;
  return v;
end $$;
create function pg_temp.religar(tabela text, funcao text) returns void language plpgsql as $$
begin
  execute format('create trigger frila_sem_nome_nem_foto before insert or update on auth.%I
                  for each row execute function privado.%I()', tabela, funcao);
end $$;

-- ── 1. Tudo em ordem: nenhum dos três avisos ─────────────────────────────────
select pg_temp.conta(1);
select pg_temp.ligacao(1, 'google', '{"sub":"g","email":"nome940-1@test.invalid","name":"Nome Sintetico"}');
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), null, '1.1 com os três gatilhos não avisa');
select is(pg_temp.aviso('nome_foto_guardado'), null, '1.2 com os gatilhos, o nome não fica e não há aviso');
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), null, '1.3 sem entrada antiga não avisa');
set local lock_timeout = '7s';
select privado.verificar_saude() is not null as rodou \gset
select is(current_setting('lock_timeout'), '7s', '1.4 o limite de trava do item 12 não sobra para quem chamou');

-- ── 2. Gatilho ausente, um de cada vez ───────────────────────────────────────
savepoint s;
drop trigger frila_sem_nome_nem_foto on auth.users;
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), 1::numeric, '2.1 falta o de auth.users');
rollback to s;
drop trigger frila_sem_nome_nem_foto on auth.identities;
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), 1::numeric, '2.2 falta o de auth.identities');
rollback to s;
drop trigger frila_sem_nome_nem_foto on auth.audit_log_entries;
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), 1::numeric, '2.3 falta o de auth.audit_log_entries');
rollback to s;
drop trigger frila_sem_nome_nem_foto on auth.users;
drop trigger frila_sem_nome_nem_foto on auth.identities;
drop trigger frila_sem_nome_nem_foto on auth.audit_log_entries;
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), 3::numeric, '2.4 faltam os três');
rollback to s;

-- ── 3. Nome ou foto guardados (entraram sem passar pelo gatilho) ─────────────
drop trigger frila_sem_nome_nem_foto on auth.identities;
select pg_temp.conta(2);
select pg_temp.ligacao(2, 'apple', '{"sub":"a","full_name":"Nome Sintetico"}');
select pg_temp.religar('identities', 'gatilho_ligacao_sem_nome_nem_foto');
select is(pg_temp.aviso('nome_foto_guardado'), 1::numeric, '3.1 ligação social com nome avisa');
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), null, '3.2 e o aviso é o do dado, não o do gatilho');
drop trigger frila_sem_nome_nem_foto on auth.users;
select pg_temp.conta(3, '{"avatar_url":"https://exemplo.invalid/f.jpg"}');
select pg_temp.religar('users', 'gatilho_conta_sem_nome_nem_foto');
select is(pg_temp.aviso('nome_foto_guardado'), 2::numeric, '3.3 conta com foto soma');
select ok(not exists (select 1 from pgmq.q_email
                       where message::text ~* 'nome sintetico|nome940|exemplo\.invalid|c9400000'),
          '3.4 o aviso leva só contagem: nem nome, nem e-mail, nem foto, nem identificador');
rollback to s;
-- Ligação de e-mail não é social: o que o cadastro por e-mail mandar nela não conta.
drop trigger frila_sem_nome_nem_foto on auth.identities;
select pg_temp.conta(4);
select pg_temp.ligacao(4, 'email', '{"sub":"e","full_name":"Nome Sintetico"}');
select pg_temp.religar('identities', 'gatilho_ligacao_sem_nome_nem_foto');
select is(pg_temp.aviso('nome_foto_guardado'), null, '3.5 ligação de e-mail não conta');
rollback to s;

-- ── 4. Entrada não terminada com mais de 2 dias ──────────────────────────────
select pg_temp.entrada(10, interval '52 days');
select pg_temp.entrada(11, interval '1 day 23 hours');
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), null,
          '4.1 rotina recém-agendada, que ainda não rodou: sem aviso');
-- O runid vai explícito: o postgres não usa a sequência do pg_cron.
insert into cron.job_run_details (runid, jobid, status, start_time, end_time)
select 9400001, jobid, 'succeeded', privado.agora() - interval '1 hour', privado.agora() - interval '1 hour'
  from cron.job where jobname = 'apagar_entradas_nao_terminadas';
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), 1::numeric,
          '4.2 a rotina já rodou e sobrou linha com mais de 2 dias (a de 1 dia e 23 h não conta)');
delete from auth.flow_state where id = pg_temp.id(10);
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), null, '4.3 só linha com menos de 2 dias: sem aviso');
rollback to s;
select pg_temp.entrada(10, interval '3 days');
select cron.unschedule('apagar_entradas_nao_terminadas');
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), 1::numeric, '4.4 sem a rotina agendada, avisa');
rollback to s;
select pg_temp.entrada(10, interval '3 days');
select cron.alter_job((select jobid from cron.job where jobname = 'apagar_entradas_nao_terminadas'), active => false);
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), 1::numeric, '4.5 com a rotina desligada, avisa');
rollback to s;

-- ── 5. A própria conferência quebrada não derruba a saúde ────────────────────
drop function privado.metadados_sem_nome_nem_foto(jsonb);
select cron.unschedule('reprocessar_despacho');
select is(pg_temp.aviso('nome_foto_monitor_indisponivel'), 1::numeric, '5.1 avisa que não conseguiu conferir');
select is(pg_temp.aviso('job_despacho_parado'), 1::numeric, '5.2 e os outros itens seguem avisando');
select is(current_setting('lock_timeout'), '7s', '5.3 na falha o limite de quem chamou também volta');
drop trigger frila_sem_nome_nem_foto on auth.users;
select pg_temp.entrada(10, interval '3 days');
select cron.unschedule('apagar_entradas_nao_terminadas');
select is(pg_temp.aviso('nome_foto_gatilho_ausente'), 1::numeric,
          '5.4 o que foi medido antes da falha sai: gatilho ausente');
select is(pg_temp.aviso('entrada_nao_terminada_antiga'), 1::numeric, '5.5 e a entrada antiga');
rollback to s;

select ok(not has_function_privilege('anon', 'privado.verificar_saude()', 'execute')
          and not has_function_privilege('authenticated', 'privado.verificar_saude()', 'execute'),
          '6.1 anon e authenticated seguem sem executar');
select ok((select prosecdef and proconfig @> array['search_path=""'] from pg_proc
            where oid = 'privado.verificar_saude()'::regprocedure), '6.2 segue SECURITY DEFINER com search_path vazio');

select * from finish();
rollback;
