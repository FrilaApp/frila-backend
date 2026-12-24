-- 937_apagar_registros_de_aparelho.sql
--
-- Retenção dos registros de aparelho da entrada (migrações 20261219234000 e 20261224270000):
--   · aparelho: sai 30 dias depois de vencer ou de ser revogado, o que vier primeiro;
--   · pedido de confirmação: sai 30 dias depois de vencer ou de ser usado;
--   · a sessão aberta não segura o aparelho: a marca dela tem prazo próprio (sessoes_verificadas.vale_ate), e a
--     sessão não verificada segue não verificada depois que o registro do aparelho sai;
--   · vencer, revogar ou estender o aparelho muda o prazo da marca; marca ligada a aparelho tem de ter prazo;
--   · conta, sessão e marca de sessão não são apagadas.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
insert into privado.ambiente (eh_teste) values (true) on conflict do nothing;
select set_config('frila.agora', '2027-06-01 12:00:00+00', true);
select plan(42);

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', 'c9370000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
        'aparelhos937@test.invalid', '2027-01-01 12:00:00+00', '{"provider":"email"}'::jsonb, '{}'::jsonb,
        '2027-01-01 12:00:00+00', '2027-01-01 12:00:00+00', false, false);

create function pg_temp.id(grupo text, n integer) returns uuid language sql immutable as $$
  select ('c9370000-0000-4000-8' || grupo || '-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Aparelho: vencimento e revogação como intervalo a partir de agora (negativo = no passado).
create function pg_temp.aparelho(n integer, expira interval, revogado interval default null) returns void
language sql as $$
  insert into privado.dispositivos_confiaveis (id, usuario_id, token_hash, plataforma, criado_em, expira_em, revogado_em)
  values (pg_temp.id('001', n), 'c9370000-0000-4000-8000-000000000001', 'hash937-' || n, 'ios',
          privado.agora() - interval '200 days', privado.agora() + expira,
          case when revogado is null then null else privado.agora() + revogado end);
$$;
create function pg_temp.pedido(n integer, expira interval, usado interval default null) returns void
language sql as $$
  insert into privado.desafios_dispositivo (id, usuario_id, email_normalizado, email_hash, plataforma, criado_em, expira_em, usado_em)
  values (pg_temp.id('002', n), 'c9370000-0000-4000-8000-000000000001', 'aparelhos937@test.invalid', 'hash-email-937', 'ios',
          privado.agora() - interval '200 days', privado.agora() + expira,
          case when usado is null then null else privado.agora() + usado end);
$$;
-- Sessão do Auth e a marca que a liga ao aparelho.
create function pg_temp.sessao(n integer) returns void language sql as $$
  insert into auth.sessions (id, user_id, created_at, updated_at)
  values (pg_temp.id('003', n), 'c9370000-0000-4000-8000-000000000001', '2027-01-01 12:00:00+00', '2027-01-01 12:00:00+00');
$$;
create function pg_temp.marca(sessao integer, aparelho integer) returns void language sql as $$
  insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id, vale_ate)
  select pg_temp.id('003', sessao), d.usuario_id, d.id, least(d.expira_em, d.revogado_em)
    from privado.dispositivos_confiaveis d where d.id = pg_temp.id('001', aparelho);
$$;
create function pg_temp.aparelhos_que_ficaram() returns integer[] language sql as $$
  select coalesce(array_agg(right(id::text, 12)::integer order by id), '{}')
    from privado.dispositivos_confiaveis where usuario_id = 'c9370000-0000-4000-8000-000000000001'
$$;
create function pg_temp.pedidos_que_ficaram() returns integer[] language sql as $$
  select coalesce(array_agg(right(id::text, 12)::integer order by id), '{}')
    from privado.desafios_dispositivo where usuario_id = 'c9370000-0000-4000-8000-000000000001'
$$;
create function pg_temp.verificada(n integer) returns boolean language sql as $$
  select privado.sessao_tem_dispositivo_verificado(pg_temp.id('003', n), 'c9370000-0000-4000-8000-000000000001')
$$;
create function pg_temp.marca_de(n integer) returns integer language sql as $$
  select right(dispositivo_id::text, 12)::integer from privado.sessoes_verificadas where session_id = pg_temp.id('003', n)
$$;

-- ── 1. Estrutura, acesso e agendamento ────────────────────────────────────────

select has_function('privado', 'apagar_registros_de_aparelho_vencidos', array['integer'], '1.1 a função existe');
select is_definer('privado', 'apagar_registros_de_aparelho_vencidos', array['integer'], '1.2 é SECURITY DEFINER');
select ok((select proconfig from pg_proc where oid = 'privado.apagar_registros_de_aparelho_vencidos(integer)'::regprocedure)
          @> array['search_path=""'], '1.3 opera com search_path vazio');
select is(has_function_privilege('service_role', 'privado.apagar_registros_de_aparelho_vencidos(integer)', 'execute'), true,
          '1.4 service_role executa');
select is(has_function_privilege('anon', 'privado.apagar_registros_de_aparelho_vencidos(integer)', 'execute'), false,
          '1.5 anon não executa');
select is(has_function_privilege('authenticated', 'privado.apagar_registros_de_aparelho_vencidos(integer)', 'execute'), false,
          '1.6 authenticated não executa');
select is((select schedule || ' ' || command from cron.job where jobname = 'apagar_registros_de_aparelho_vencidos'),
          '53 5 * * * select privado.apagar_registros_de_aparelho_vencidos()', '1.7 roda uma vez por dia no pg_cron');

-- ── 2. A massa ────────────────────────────────────────────────────────────────
--  1 venceu há 31 dias                                   → sai
--  2 venceu há 29 dias                                   → fica
--  3 venceu há exatamente 30 dias                        → sai
--  4 venceu há 30 dias menos 1 s                         → fica
--  5 ativo (vence em 10 dias)                            → fica
--  6 revogado há 31 dias, venceria em 10 dias            → sai (revogação)
--  7 revogado há 29 dias, venceria em 10 dias            → fica
--  8 venceu há 31 dias, revogado há 29                   → sai (o que veio primeiro)
--  9 revogado há 31 dias, venceu há 29                   → sai (o que veio primeiro)
select pg_temp.aparelho(1, interval '-31 days');
select pg_temp.aparelho(2, interval '-29 days');
select pg_temp.aparelho(3, interval '-30 days');
select pg_temp.aparelho(4, interval '-30 days' + interval '1 second');
select pg_temp.aparelho(5, interval '10 days');
select pg_temp.aparelho(6, interval '10 days', interval '-31 days');
select pg_temp.aparelho(7, interval '10 days', interval '-29 days');
select pg_temp.aparelho(8, interval '-31 days', interval '-29 days');
select pg_temp.aparelho(9, interval '-29 days', interval '-31 days');
-- 10 vencido há 40 dias, sessão VIVA                     → sai
-- 11 vencido há 40 dias, sessão já encerrada             → sai
-- 12 vencido há 40 dias, uma sessão viva e uma encerrada → sai
-- 13 ativo, sessão viva                                  → fica
-- 14 revogado há 40 dias, venceria em 10, sessão VIVA    → sai
select pg_temp.aparelho(10, interval '-40 days');
select pg_temp.aparelho(11, interval '-40 days');
select pg_temp.aparelho(12, interval '-40 days');
select pg_temp.aparelho(13, interval '10 days');
select pg_temp.aparelho(14, interval '10 days', interval '-40 days');
select pg_temp.sessao(n) from unnest(array[10, 12, 13, 14]) n;
select pg_temp.marca(10, 10);
select pg_temp.marca(11, 11);
select pg_temp.marca(12, 12);
select pg_temp.marca(92, 12);
select pg_temp.marca(13, 13);
select pg_temp.marca(14, 14);

-- Pedido: 1 vencido há 31 sai · 2 vencido há 29 fica · 3 sem uso e no prazo fica · 4 usado há 31 sai
--         5 usado há 29 fica · 6 usado há 31 e vencido há 29 sai (o que veio primeiro) · 7 vencido há exatamente 30 sai
--         8 vencido há 30 dias menos 1 s fica
select pg_temp.pedido(1, interval '-31 days');
select pg_temp.pedido(2, interval '-29 days');
select pg_temp.pedido(3, interval '10 minutes');
select pg_temp.pedido(4, interval '-31 days' + interval '10 minutes', interval '-31 days');
select pg_temp.pedido(5, interval '-29 days' + interval '10 minutes', interval '-29 days');
select pg_temp.pedido(6, interval '-29 days', interval '-31 days');
select pg_temp.pedido(7, interval '-30 days');
select pg_temp.pedido(8, interval '-30 days' + interval '1 second');

create temp table antes on commit drop as
  select (select count(*) from auth.users) as contas,
         (select count(*) from auth.sessions) as sessoes,
         (select count(*) from privado.sessoes_verificadas) as marcas;

select is(cardinality(pg_temp.aparelhos_que_ficaram()), 14, '2.1 antes: 14 aparelhos');
select is(cardinality(pg_temp.pedidos_que_ficaram()), 8, '2.2 antes: 8 pedidos');
select is(pg_temp.verificada(10), false, '2.3 antes: a sessão viva do aparelho vencido NÃO é verificada');
select is(pg_temp.verificada(14), false, '2.4 antes: a sessão viva do aparelho revogado NÃO é verificada');
select is(pg_temp.verificada(13), true, '2.5 antes: a sessão do aparelho ativo é verificada');

-- ── 3. A limpeza ──────────────────────────────────────────────────────────────

select is(privado.apagar_registros_de_aparelho_vencidos(),
          '{"dispositivos_apagados": 9, "desafios_apagados": 4}'::jsonb, '3.1 devolve as duas contagens');
select is(pg_temp.aparelhos_que_ficaram(), array[2, 4, 5, 7, 13],
          '3.2 saem todos os de 30 dias ou mais (vencido ou revogado), com ou sem sessão aberta');
select is(pg_temp.pedidos_que_ficaram(), array[2, 3, 5, 8], '3.3 saem os vencidos ou usados há 30 dias ou mais');
select is(pg_temp.verificada(10), false, '3.4 sem o aparelho vencido, a sessão aberta segue não verificada');
select is(pg_temp.verificada(14), false, '3.5 sem o aparelho revogado, a sessão aberta segue não verificada');
select is(pg_temp.verificada(13), true, '3.6 a sessão do aparelho ativo segue verificada');
select is(pg_temp.marca_de(10), null::integer, '3.7 a marca da sessão aberta fica sem o aparelho');
select is(pg_temp.marca_de(13), 13, '3.8 a marca do aparelho ativo segue ligada a ele');
select is((select count(*) from auth.users), (select contas from antes), '3.9 nenhuma conta apagada');
select is((select count(*) from auth.sessions), (select sessoes from antes), '3.10 nenhuma sessão apagada');
select is((select count(*) from privado.sessoes_verificadas), (select marcas from antes), '3.11 nenhuma marca apagada');
select is(privado.apagar_registros_de_aparelho_vencidos(),
          '{"dispositivos_apagados": 0, "desafios_apagados": 0}'::jsonb, '3.12 repetir não apaga mais nada');

-- ── 4. O prazo da marca ───────────────────────────────────────────────────────
-- O mesmo aparelho 13 vence, volta a valer e é revogado: a sessão dele acompanha.
update privado.dispositivos_confiaveis set expira_em = privado.agora() where id = pg_temp.id('001', 13);
select is(pg_temp.verificada(13), false, '4.1 aparelho vencido agora: a sessão deixa de ser verificada');
update privado.dispositivos_confiaveis set expira_em = privado.agora() + interval '10 days' where id = pg_temp.id('001', 13);
select is(pg_temp.verificada(13), true, '4.2 prazo estendido: a sessão volta a ser verificada');
select is(pg_temp.verificada(10), false, '4.2b e a marca de outro aparelho não muda');
update privado.dispositivos_confiaveis set revogado_em = privado.agora() where id = pg_temp.id('001', 13);
select is(pg_temp.verificada(13), false, '4.3 aparelho revogado: a sessão deixa de ser verificada');
delete from privado.dispositivos_confiaveis where id = pg_temp.id('001', 13);
select is(pg_temp.verificada(13), false, '4.4 apagar o aparelho revogado não devolve a verificação');

select throws_ok(
  $$ insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id)
     values (pg_temp.id('003', 93), 'c9370000-0000-4000-8000-000000000001', pg_temp.id('001', 5)) $$,
  '23514', null, '4.5 marca ligada a aparelho sem prazo é recusada');

-- Quem grava a marca grava o prazo do aparelho; sem aparelho, sem prazo.
select pg_temp.sessao(n) from unnest(array[30, 31]) n;
select is((privado.validar_e_marcar_dispositivo('c9370000-0000-4000-8000-000000000001', pg_temp.id('003', 30), 'hash937-5')
           ->> 'valido')::boolean, true, '4.6 a entrada com o aparelho lembrado passa');
select is((select vale_ate from privado.sessoes_verificadas where session_id = pg_temp.id('003', 30)),
          privado.agora() + interval '10 days', '4.7 e a marca leva o vencimento do aparelho');
select is((privado.concluir_desafio_e_registrar_sessao(null, 'c9370000-0000-4000-8000-000000000001', pg_temp.id('003', 31),
           'ios', 'hash937-novo') ->> 'ok')::boolean, true, '4.8 a confirmação que lembra o aparelho passa');
select is((select vale_ate from privado.sessoes_verificadas where session_id = pg_temp.id('003', 31)),
          privado.agora() + interval '30 days', '4.9 e a marca vale 30 dias');
select is((privado.concluir_desafio_e_registrar_sessao(null, 'c9370000-0000-4000-8000-000000000001', pg_temp.id('003', 31),
           'ios') ->> 'ok')::boolean, true, '4.10 a confirmação sem lembrar o aparelho passa');
select is((select row(dispositivo_id, vale_ate)::text from privado.sessoes_verificadas where session_id = pg_temp.id('003', 31)),
          '(,)', '4.11 e a marca fica sem aparelho e sem prazo');
select is(pg_temp.verificada(31), true, '4.12 a sessão confirmada sem lembrar o aparelho é verificada');
select privado.validar_e_marcar_dispositivo('c9370000-0000-4000-8000-000000000001', pg_temp.id('003', 31), 'hash937-5');
select is((select vale_ate from privado.sessoes_verificadas where session_id = pg_temp.id('003', 31)),
          privado.agora() + interval '10 days', '4.12b a mesma sessão, agora com o aparelho lembrado, leva o prazo dele');

-- A troca de senha que não mantém nenhum aparelho revoga o da sessão atual: a marca dela acompanha.
select privado.concluir_definicao_senha('c9370000-0000-4000-8000-000000000001', pg_temp.id('003', 30), null);
select is(pg_temp.verificada(30), false, '4.13 trocar a senha sem manter o aparelho tira a verificação da sessão atual');

-- ── 5. Lotes ──────────────────────────────────────────────────────────────────
select pg_temp.aparelho(20, interval '-35 days');
select pg_temp.aparelho(21, interval '-34 days');
select pg_temp.pedido(20, interval '-35 days');
select pg_temp.pedido(21, interval '-34 days');

select is(privado.apagar_registros_de_aparelho_vencidos(1),
          '{"dispositivos_apagados": 1, "desafios_apagados": 1}'::jsonb, '5.1 lote de 1: sai um de cada tabela');
select is(pg_temp.id('001', 21) in (select id from privado.dispositivos_confiaveis)
          and pg_temp.id('001', 20) not in (select id from privado.dispositivos_confiaveis), true, '5.2 sai o mais antigo');
select is(privado.apagar_registros_de_aparelho_vencidos(1),
          '{"dispositivos_apagados": 1, "desafios_apagados": 1}'::jsonb, '5.3 a rodada seguinte leva o resto');

select * from finish();
rollback;
