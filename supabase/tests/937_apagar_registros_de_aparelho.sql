-- 937_apagar_registros_de_aparelho.sql
--
-- Retenção dos registros de aparelho da entrada (migração 20261219234000):
--   · aparelho: sai 30 dias depois de vencer ou de ser revogado, o que vier primeiro;
--   · pedido de confirmação: sai 30 dias depois de vencer ou de ser usado;
--   · aparelho com sessão viva em auth.sessions ligada a ele fica: a FK é `on delete set null` e
--     sessao_tem_dispositivo_verificado trata dispositivo_id nulo como verificado. A sessão não verificada segue
--     não verificada depois da limpeza, e o aparelho sai na primeira rodada depois que a sessão acaba;
--   · conta, sessão e marca de sessão não são apagadas.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
insert into privado.ambiente (eh_teste) values (true) on conflict do nothing;
select set_config('frila.agora', '2027-06-01 12:00:00+00', true);
select plan(30);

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
  insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id)
  values (pg_temp.id('003', sessao), 'c9370000-0000-4000-8000-000000000001', pg_temp.id('001', aparelho));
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
-- 10 vencido há 40 dias, sessão VIVA                     → fica
-- 11 vencido há 40 dias, sessão já encerrada             → sai (a marca órfã fica, sem o aparelho)
-- 12 vencido há 40 dias, uma sessão viva e uma encerrada → fica
-- 13 ativo, sessão viva                                  → fica
-- 14 revogado há 40 dias, sessão VIVA                    → fica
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
          '{"dispositivos_apagados": 6, "desafios_apagados": 4, "dispositivos_mantidos_por_sessao": 3}'::jsonb,
          '3.1 devolve as três contagens');
select is(pg_temp.aparelhos_que_ficaram(), array[2, 4, 5, 7, 10, 12, 13, 14],
          '3.2 saem os de 30 dias ou mais (vencido ou revogado); ficam o de 29, o ativo e os com sessão viva');
select is(pg_temp.pedidos_que_ficaram(), array[2, 3, 5, 8], '3.3 saem os vencidos ou usados há 30 dias ou mais');
select is(pg_temp.verificada(10), false, '3.4 a sessão não verificada do aparelho vencido segue não verificada');
select is(pg_temp.verificada(14), false, '3.5 a sessão não verificada do aparelho revogado segue não verificada');
select is(pg_temp.verificada(13), true, '3.6 a sessão do aparelho ativo segue verificada');
select is(pg_temp.marca_de(10), 10, '3.7 a marca da sessão viva segue ligada ao aparelho');
select is(pg_temp.marca_de(11), null::integer, '3.8 a marca da sessão já encerrada fica sem o aparelho (set null)');
select is((select count(*) from auth.users), (select contas from antes), '3.9 nenhuma conta apagada');
select is((select count(*) from auth.sessions), (select sessoes from antes), '3.10 nenhuma sessão apagada');
select is((select count(*) from privado.sessoes_verificadas), (select marcas from antes), '3.11 nenhuma marca apagada');
select is(privado.apagar_registros_de_aparelho_vencidos(),
          '{"dispositivos_apagados": 0, "desafios_apagados": 0, "dispositivos_mantidos_por_sessao": 3}'::jsonb,
          '3.12 repetir não apaga mais nada');

-- ── 4. A sessão acaba e o aparelho sai na rodada seguinte ─────────────────────

delete from auth.sessions where id = pg_temp.id('003', 10);
select is(privado.apagar_registros_de_aparelho_vencidos(),
          '{"dispositivos_apagados": 1, "desafios_apagados": 0, "dispositivos_mantidos_por_sessao": 2}'::jsonb,
          '4.1 a primeira rodada depois do fim da sessão apaga o aparelho dela');
select is(pg_temp.aparelhos_que_ficaram(), array[2, 4, 5, 7, 12, 13, 14], '4.2 só o 10 saiu');

-- ── 5. Lotes ──────────────────────────────────────────────────────────────────
-- 12 e 14 (mantidos) venceram antes dos novos 20 e 21: não podem ocupar o lote.
select pg_temp.aparelho(20, interval '-35 days');
select pg_temp.aparelho(21, interval '-34 days');
select pg_temp.pedido(20, interval '-35 days');
select pg_temp.pedido(21, interval '-34 days');

select is(privado.apagar_registros_de_aparelho_vencidos(1),
          '{"dispositivos_apagados": 1, "desafios_apagados": 1, "dispositivos_mantidos_por_sessao": 2}'::jsonb,
          '5.1 lote de 1: sai um de cada tabela');
select is(pg_temp.aparelhos_que_ficaram(), array[2, 4, 5, 7, 12, 13, 14, 21],
          '5.2 sai o mais antigo que pode sair, e o mantido não ocupa o lote');
select is(privado.apagar_registros_de_aparelho_vencidos(1),
          '{"dispositivos_apagados": 1, "desafios_apagados": 1, "dispositivos_mantidos_por_sessao": 2}'::jsonb,
          '5.3 a rodada seguinte leva o resto');
select is(pg_temp.aparelhos_que_ficaram(), array[2, 4, 5, 7, 12, 13, 14], '5.4 antes e depois: ficam os 7 esperados');

select * from finish();
rollback;
