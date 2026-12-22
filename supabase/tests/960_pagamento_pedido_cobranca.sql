-- 960_pagamento_pedido_cobranca.sql
-- PR-08a: outbox de pedido de cobrança, idempotência, recusa definitiva, pausa em 401/403,
-- consultas +15/+45/+120 s -> revisao_manual, proteção contra varredura em envio incerto,
-- varredura periódica (1 agenda por transação) e barreira anti-demo.

begin;
select plan(27);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('96000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Contas reais: Casa (1), Profissional A (2/3), Profissional B (5/6), Casa Demo (7)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa Real',   '+5561996000001', 'c1_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A',      '+5561996000002', 'p2_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B',      '+5561996000005', 'p5_960@example.test', '1990-01-01', '2026-09-22', now());

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, demonstracao)
values
  (pg_temp.chave(7), 'contratante',  'Casa Demo',   '+5561996000007', 'cd_960@example.test', '1990-01-01', '2026-09-22', now(), true);

insert into public.profissional (id, usuario_id, ponto_base)
values
  (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)'),
  (pg_temp.chave(6), pg_temp.chave(5), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 960', 'TESTE960000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 5) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 5) i
  join public.vaga on id = pg_temp.chave(10 + i);

-- ── 1. Segurança e desligado por padrão ───────────────────────────────────────
select ok(
  not has_function_privilege('anon', 'privado.registrar_pedido_cobranca(uuid, text, text, date)', 'execute')
  and not has_function_privilege('authenticated', 'privado.registrar_pedido_cobranca(uuid, text, text, date)', 'execute')
  and has_function_privilege('service_role', 'privado.registrar_pedido_cobranca(uuid, text, text, date)', 'execute'),
  'registrar_pedido_cobranca restrito a service_role'
);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10)),
  0,
  'desligado por padrão: reivindicar_pedidos_cobranca retorna 0 linhas'
);

-- Liga pagamento com taxa configurável de 375 bps (3,75%, nunca 10% fixo)
insert into privado.pagamento_configuracao (ativo, taxa_bps, pagador_taxa)
values (true, 375, 'casa')
on conflict (id) do update set ativo = true, taxa_bps = 375, pagador_taxa = 'casa';

-- ── 2. Cotação + cobrança + registro de pedido idempotente e divergente ───────
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(31), pg_temp.chave(21), pg_temp.chave(1), pg_temp.chave(3));

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(41), pg_temp.chave(31), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');

select is(
  (privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_casa_1', 'wal_prof_a', date '2026-12-25')).valor_total_centavos,
  13488::bigint,
  'pedido herda valor_total_centavos da cotação (taxa configurável 375 bps)'
);

select is(
  (privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_casa_1', 'wal_prof_a', date '2026-12-25')).id,
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'repetição com mesmos parâmetros devolve o mesmo pedido'
);

select throws_ok(
  $$ select privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_outro', 'wal_prof_a', date '2026-12-25') $$,
  'PGRST',
  null,
  'repetição com parâmetros divergentes é recusada'
);

-- ── 3. Reivindicação (pendente -> enviando) e ciclo incerto +15/+45/+120 s -> revisao_manual ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10) where cobranca_id = pg_temp.chave(41)),
  'criar',
  '1ª reivindicação devolve acao = criar e move para enviando'
);

select is(
  (select estado from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'enviando',
  'pedido fica em enviando antes do HTTP (no máximo 1 POST)'
);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10)),
  0,
  'pedido em enviando não é reivindicado novamente'
);

-- POST deu timeout -> incerto agendado para +15 s
select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
    'incerto', null, null, null, null, 'tempo'
  )).proxima_consulta_em,
  timestamptz '2026-12-22 10:00:15+00',
  '1ª consulta agendada para +15 s'
);

-- Varredura periódica NÃO pode expirar cobrança com envio incerto, mesmo após pix_expira_em
select set_config('frila.agora', '2026-12-22 10:00:14+00', true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10)),
  0,
  'antes de +15 s não reivindica consulta'
);

-- +15 s: 1ª consulta ainda sem resposta -> +45 s
select set_config('frila.agora', '2026-12-22 10:00:15+00', true);
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10) where cobranca_id = pg_temp.chave(41)),
  'consultar',
  'em +15 s reivindica acao = consultar (nunca criar)'
);
select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
    'incerto', null, null, null, 200, 'nao_encontrada_consulta'
  )).proxima_consulta_em,
  timestamptz '2026-12-22 10:00:45+00',
  '2ª consulta agendada para +45 s'
);

-- +45 s: 2ª consulta ainda sem resposta -> +120 s
select set_config('frila.agora', '2026-12-22 10:00:45+00', true);
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10) where cobranca_id = pg_temp.chave(41)),
  'consultar',
  'em +45 s reivindica acao = consultar'
);
select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
    'incerto', null, null, null, 200, 'nao_encontrada_consulta'
  )).proxima_consulta_em,
  timestamptz '2026-12-22 10:02:00+00',
  '3ª consulta agendada para +120 s'
);

-- Mesmo se pix_expira_em já passou enquanto está incerto, varredura NÃO expira a cobrança!
select set_config('frila.agora', '2026-12-22 10:30:00+00', true);
select is(
  privado.varrer_reservas_pagamento_vencidas(),
  0,
  'varredura periódica não libera cobrança com envio incerto'
);

-- +120 s (3ª consulta) ainda sem resposta -> revisao_manual na cobrança e no pedido
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10) where cobranca_id = pg_temp.chave(41)),
  'consultar',
  'em +120 s reivindica 3ª consulta'
);
select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
    'incerto', null, null, null, 200, 'nao_encontrada_consulta'
  )).estado,
  'revisao_manual',
  'após +120 s sem resposta, pedido vai para revisao_manual'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(41)),
  'revisao_manual',
  'após +120 s sem resposta, cobrança vai para revisao_manual (bloqueia posição)'
);

-- ── 4. Recusa definitiva (400/422): libera posição e agenda via expirada + alerta ──
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(32), pg_temp.chave(22), pg_temp.chave(1), pg_temp.chave(3));

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(42), pg_temp.chave(32), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');

select privado.registrar_pedido_cobranca(pg_temp.chave(42), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select * from privado.reivindicar_pedidos_cobranca(10);

select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(42)),
    'recusado', null, null, null, 400, 'invalid_customer'
  )).estado,
  'recusado',
  'recusa definitiva marca pedido como recusado'
);

select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(42)),
  'expirada',
  'recusa definitiva move cobrança para expirada (libera posição e agenda)'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'pedido_cobranca'
       and codigo = 'cobranca_recusada'
       and detalhes->>'cobranca_id' = pg_temp.chave(42)::text
  ),
  'recusa definitiva grava alerta interno sem dado pessoal'
);

-- Prova que a posição 22 ficou livre para nova cobrança após recusa definitiva
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(43), pg_temp.chave(32), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(43)),
  'aguardando_pix',
  'nova cobrança na mesma posição é aceita após recusa definitiva liberar a anterior'
);

-- ── 5. Atomicidade: se outra transação já mudou a cobrança (ex.: suspensão -> revisao_manual), não sobrescreve ──
select privado.registrar_pedido_cobranca(pg_temp.chave(43), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select * from privado.reivindicar_pedidos_cobranca(10);

update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual' where id = pg_temp.chave(43);

select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(43)),
  'recusado', null, null, null, 422, 'invalid_value'
);

select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(43)),
  'revisao_manual',
  'concluir_pedido_cobranca não sobrescreve estado já alterado por outra transação'
);

-- ── 6. Varredura periódica: 1 agenda por transação (2 profissionais vencidos -> expira 1 por chamada) ──
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values
  (pg_temp.chave(34), pg_temp.chave(24), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(35), pg_temp.chave(25), pg_temp.chave(1), pg_temp.chave(6));

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values
  (pg_temp.chave(44), pg_temp.chave(34), 'asaas', 'wal_prof_a', privado.agora() + interval '5 minutes'),
  (pg_temp.chave(45), pg_temp.chave(35), 'asaas', 'wal_prof_b', privado.agora() + interval '5 minutes');

select set_config('frila.agora', '2026-12-22 10:40:00+00', true);

select is(
  privado.varrer_reservas_pagamento_vencidas(),
  1,
  '1ª varredura expira apenas a 1ª agenda vencida (no máximo 1 agenda por transação)'
);

select is(
  privado.varrer_reservas_pagamento_vencidas(),
  1,
  '2ª varredura expira a 2ª agenda vencida em chamada separada'
);

-- ── 7. 401/403 pausa novos envios (pagamento_configuracao.ativo = false) ──────
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(46), pg_temp.chave(34), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(46), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select * from privado.reivindicar_pedidos_cobranca(10);

select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(46)),
  'credencial_recusada', null, null, null, 401, 'unauthorized', true
);

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  '401/403 desliga pagamento_configuracao.ativo para parar novos envios'
);

-- ── 8. Conta de demonstração nunca registra pedido (nem cotação/cobrança) ─────
update privado.pagamento_configuracao set ativo = true where id;
select throws_ok(
  $$ insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
     values (pg_temp.chave(39), pg_temp.chave(25), pg_temp.chave(7), pg_temp.chave(3)) $$,
  'PGRST',
  null,
  'conta de demonstração nunca gera cotação/pedido de cobrança'
);

select * from finish();
rollback;
