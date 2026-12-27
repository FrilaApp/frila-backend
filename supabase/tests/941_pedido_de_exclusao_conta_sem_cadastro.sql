-- 941_pedido_de_exclusao_conta_sem_cadastro.sql
--
-- O pedido de exclusão não pode ficar "pendente" para sempre quando a conta não tinha nada a
-- anonimizar (RF25, LGPD).
--
-- O que acontecia (frila-dev, 20/12/2026: 5 pedidos pendentes, todos de conta criada pela Apple ou
-- pelo Google e excluída antes de preencher o cadastro): `privado.excluir_conta` tem dois retornos
-- antecipados, e nenhum deles fechava o pedido.
--
--   * a conta não tem linha em `public.usuario` (só login em `auth.users`): não há o que anonimizar;
--   * a conta já está anonimizada: idem, e o pedido pode ter sido registrado depois (conta
--     anonimizada antes de a tabela existir, ou por outro caminho).
--
-- O pedido só era fechado pelo gatilho `pedido_de_exclusao_concluido`, que dispara quando
-- `usuario.estado` vira `anonimizada`. Sem linha em `usuario` esse update nunca acontece.
--
-- Testado nos dois pontos que a Edge Function `excluir-conta` usa, na mesma ordem dela:
-- `privado.registrar_pedido_de_exclusao` e depois `privado.excluir_conta`. O retorno ao app não muda.
--
-- Ids próprios, começando em `94100000`.

begin;
select plan(22);

create function pg_temp.login(p_id uuid, p_email text) returns void
language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', p_id, 'authenticated', 'authenticated',
          p_email, now(), '{"provider":"apple"}'::jsonb, '{}'::jsonb, now(), now(), false, false);
end $$;

create function pg_temp.cadastro(p_id uuid, p_email text) returns void
language plpgsql as $$
begin
  perform pg_temp.login(p_id, p_email);
  insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
  values (p_id, 'contratante', 'Conta ' || p_email, '+5561966694101', p_email,
          date '1980-01-01', '2026-09-22', now());
end $$;

create temp table c as select
  '94100000-0000-4000-8000-000000000001'::uuid as so_login,
  '94100000-0000-4000-8000-000000000002'::uuid as so_login_alheia,
  '94100000-0000-4000-8000-000000000003'::uuid as anonimizada_antes;

select pg_temp.login((select so_login from c), 'so-login@pedido-sem-cadastro.test');
select pg_temp.login((select so_login_alheia from c), 'alheia@pedido-sem-cadastro.test');
select pg_temp.cadastro((select anonimizada_antes from c), 'anonimizada@pedido-sem-cadastro.test');

-- ── 1. Conta que só tem login, a do caso medido no frila-dev ─────────────────

select lives_ok(
  $$select privado.registrar_pedido_de_exclusao((select so_login from c))$$,
  'o pedido da conta sem cadastro é registrado');

select privado.registrar_pedido_de_exclusao((select so_login_alheia from c));

select is((select estado from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          'pendente',
          'antes da exclusão o pedido está pendente');

select is((select count(*)::int from public.usuario where id = (select so_login from c)),
          0,
          'a conta não tem linha em public.usuario: é o retorno antecipado de privado.excluir_conta');

create temp table r1 as
select privado.excluir_conta((select so_login from c)) as j;

select is((select array_agg(k order by k) from r1, jsonb_object_keys(r1.j) k),
          array['dados_apagados_ate', 'perfil_removido_em', 'turnos_cancelados'],
          'o retorno ao app tem as mesmas três chaves de sempre');

select is((select (j->>'turnos_cancelados')::int from r1),
          0,
          'e nenhum turno é cancelado');

select is((select (j->>'dados_apagados_ate')::date from r1),
          (select (j->>'perfil_removido_em')::timestamptz::date + 15 from r1),
          'e os dados são apagados 15 dias depois, como antes');

select is((select estado from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          'concluido',
          'a conta sem nada a anonimizar fecha o pedido: ele não fica pendente para sempre');

select isnt((select concluido_em from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
            null::timestamptz,
            'e o pedido tem a data da conclusão');

select is((select concluido_em from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          (select (j->>'perfil_removido_em')::timestamptz from r1),
          'a mesma data que o retorno ao app informa');

select is((select count(*)::int from privado.pedidos_de_exclusao_pendentes()
            where usuario_id = (select so_login from c)),
          0,
          'e o pedido sai da lista de pendentes');

-- O que não pode mudar junto: o pedido de outra conta.
select is((select estado from public.pedido_de_exclusao where usuario_id = (select so_login_alheia from c)),
          'pendente',
          'o pedido de outra conta, que ninguém excluiu, continua pendente');

-- ── 2. Repetir a exclusão (a Edge Function pode ser repetida) ────────────────

create temp table antes as
select concluido_em, tentativas from public.pedido_de_exclusao where usuario_id = (select so_login from c);

select privado.registrar_pedido_de_exclusao((select so_login from c));

create temp table r2 as
select privado.excluir_conta((select so_login from c)) as j;

select is((select tentativas from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          (select tentativas + 1 from antes),
          'o pedido repetido conta como tentativa, como antes');

select is((select estado from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          'concluido',
          'depois de repetir, o pedido segue concluído');

select is((select concluido_em from public.pedido_de_exclusao where usuario_id = (select so_login from c)),
          (select concluido_em from antes),
          'e a data original da conclusão não é sobrescrita');

select is((select array_agg(k order by k) from r2, jsonb_object_keys(r2.j) k),
          array['dados_apagados_ate', 'perfil_removido_em', 'turnos_cancelados'],
          'o retorno da repetição também não muda');

-- ── 3. Conta já anonimizada, com o pedido registrado depois ──────────────────
--
-- Sem pedido na hora da anonimização o gatilho não tem o que fechar. O pedido de quem insiste
-- depois nasce pendente, e a função volta pelo retorno antecipado da conta anonimizada.

select is((select (privado.excluir_conta((select anonimizada_antes from c))->>'turnos_cancelados')::int),
          0,
          'a conta com cadastro é anonimizada, ainda sem pedido registrado');

select is((select count(*)::int from public.pedido_de_exclusao where usuario_id = (select anonimizada_antes from c)),
          0,
          'e nenhum pedido existia: o gatilho não tinha o que fechar');

select privado.registrar_pedido_de_exclusao((select anonimizada_antes from c));

select is((select estado from public.pedido_de_exclusao where usuario_id = (select anonimizada_antes from c)),
          'pendente',
          'o pedido registrado depois nasce pendente');

create temp table r3 as
select privado.excluir_conta((select anonimizada_antes from c)) as j;

select is((select estado from public.pedido_de_exclusao where usuario_id = (select anonimizada_antes from c)),
          'concluido',
          'a conta que já estava anonimizada fecha o pedido');

select is((select (j->>'turnos_cancelados')::int from r3),
          0,
          'e o retorno ao app é o de sempre');

-- ── 4. Quem pode chamar não muda ─────────────────────────────────────────────

select is((select has_function_privilege('anon', 'privado.excluir_conta(uuid)', 'execute')
               or has_function_privilege('authenticated', 'privado.excluir_conta(uuid)', 'execute')
               or has_function_privilege('public', 'privado.excluir_conta(uuid)', 'execute')),
          false,
          'privado.excluir_conta segue fechada para anon, authenticated e public');

select is(has_function_privilege('service_role', 'privado.excluir_conta(uuid)', 'execute'),
          true,
          'e segue aberta para a Edge Function (service_role)');

select * from finish();
rollback;
