-- 963_troca_de_senha_em_aberto.sql
--
-- A troca de senha que perdeu a resposta do Auth pode ser concluída (20261224231000). Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
select plan(17);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c963-' || n || '@frila.test',
       case when n < 3 then 'cifrada-antiga-' || n end, now(), now(), false, false
  from generate_series(1, 3) n;
insert into privado.contas_senha_pendente (usuario_id, motivo) values (pg_temp.id(1), 'recuperacao'), (pg_temp.id(3), 'cadastro');

select ok(not privado.senha_mudou_na_troca(pg_temp.id(1)), 'A1 sem troca aberta, nada mudou');
select lives_ok($$ select privado.abrir_troca_de_senha(pg_temp.id(n)) from generate_series(1, 3) n $$, 'A2 a troca é aberta, também na conta que ainda não tem senha');
select ok(not privado.senha_mudou_na_troca(pg_temp.id(1)), 'A3 aberta e sem a senha nova, nada mudou');
select ok((select bool_and(senha_antes ~ '^[0-9a-f]{64}$') from privado.troca_de_senha_aberta where usuario_id in (pg_temp.id(1), pg_temp.id(3))), 'A4 só o resumo fica guardado');
update auth.users set encrypted_password = 'cifrada-nova' where id in (pg_temp.id(1), pg_temp.id(3));
select ok(privado.senha_mudou_na_troca(pg_temp.id(1)), 'A5 a senha entrou no Auth: a troca mostra');
select ok(privado.senha_mudou_na_troca(pg_temp.id(3)), 'A6 e na conta que não tinha senha também');
select ok(not privado.senha_mudou_na_troca(pg_temp.id(2)), 'A7 a conta de outra pessoa não muda junto');

select privado.abrir_troca_de_senha(pg_temp.id(1));
select ok(privado.senha_mudou_na_troca(pg_temp.id(1)), 'B1 pedir de novo não apaga a troca sem desfecho');
select ok((privado.concluir_definicao_senha(pg_temp.id(1), null, null)->>'ok')::boolean, 'B2 a definição é concluída');
select is((select count(*)::int from privado.troca_de_senha_aberta where usuario_id = pg_temp.id(1)), 0, 'B3 e fecha a troca');
select is((select count(*)::int from privado.contas_senha_pendente where usuario_id = pg_temp.id(1)), 0, 'B4 e a pendência, como antes');
select is((select count(*)::int from privado.troca_de_senha_aberta where usuario_id in (pg_temp.id(2), pg_temp.id(3))), 2, 'B5 só a da própria conta');

select set_config('frila.agora', '2027-01-12 12:00:00+00', true);
select ok(not privado.senha_mudou_na_troca(pg_temp.id(3)), 'C1 depois de 1 dia a troca não vale mais');
select privado.abrir_troca_de_senha(pg_temp.id(1));
select is((select count(*)::int from privado.troca_de_senha_aberta where usuario_id in (pg_temp.id(2), pg_temp.id(3))), 0, 'C2 e sai do banco na próxima troca de qualquer conta');
delete from auth.users where id = pg_temp.id(1);
select is((select count(*)::int from privado.troca_de_senha_aberta where usuario_id = pg_temp.id(1)), 0, 'C3 apagada a conta no Auth, a linha sai junto');

select ok((select relrowsecurity from pg_class where oid = 'privado.troca_de_senha_aberta'::regclass)
      and not has_table_privilege('authenticated', 'privado.troca_de_senha_aberta', 'select') and not has_table_privilege('anon', 'privado.troca_de_senha_aberta', 'select'), 'D1 o app não lê a tabela');
select ok(not exists (select 1 from unnest(array['impressao_da_senha', 'abrir_troca_de_senha', 'senha_mudou_na_troca']) f cross join unnest(array['anon', 'authenticated']) r
                       where has_function_privilege(r, format('privado.%s(uuid)', f), 'execute')), 'D2 nem executa as funções');
select * from finish();
rollback;
