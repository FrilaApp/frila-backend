-- 960_pagamento_pedido_cobranca.sql
-- PR-08a: outbox de pedido de cobrança, idempotência, recusa definitiva, pausa em 401/403,
-- consultas +15/+45/+120 s -> revisao_manual, proteção contra varredura em envio incerto,
-- varredura periódica (1 agenda por transação) e barreira anti-demo.

begin;
select plan(65);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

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
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora')),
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

select throws_ok(
  $$ select privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_casa_1', 'wal_divergente', date '2026-12-25') $$,
  'PGRST',
  null,
  'carteira destino divergente da conta_recebedora_id congelada é recusada'
);

-- ── 3. Reivindicação (pendente -> enviando) e ciclo incerto +15/+45/+120 s -> revisao_manual ──
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora') where cobranca_id = pg_temp.chave(41)),
  'criar',
  '1ª reivindicação devolve acao = criar e move para enviando'
);

select is(
  (select estado from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'enviando',
  'pedido fica em enviando antes do HTTP (no máximo 1 POST)'
);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora')),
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
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora')),
  0,
  'antes de +15 s não reivindica consulta'
);

-- +15 s: 1ª consulta ainda sem resposta -> +45 s
select set_config('frila.agora', '2026-12-22 10:00:15+00', true);
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora') where cobranca_id = pg_temp.chave(41)),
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
  (select acao from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora') where cobranca_id = pg_temp.chave(41)),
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

-- Mesmo se pix_expira_em já passou enquanto está incerto (antes do teto reserva_limite_em = 10:20), varredura NÃO expira a cobrança!
select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
select is(
  privado.varrer_reservas_pagamento_vencidas(),
  0,
  'varredura periódica não libera cobrança com envio incerto'
);

-- +120 s (3ª consulta) ainda sem resposta -> revisao_manual na cobrança e no pedido
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora') where cobranca_id = pg_temp.chave(41)),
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
select * from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora');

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
select * from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora');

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

-- ── 7. 401/403 no 1º de 3 pedidos: desliga pagamento e os outros 2 seguem pendente ──
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(36), pg_temp.chave(23), pg_temp.chave(1), pg_temp.chave(3));

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values
  (pg_temp.chave(46), pg_temp.chave(34), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:50:00+00'),
  (pg_temp.chave(47), pg_temp.chave(35), 'asaas', 'wal_prof_b', timestamptz '2026-12-22 10:50:00+00'),
  (pg_temp.chave(48), pg_temp.chave(36), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:50:00+00');
select set_config('frila.agora', '2026-12-22 10:40:01+00', true);
select privado.registrar_pedido_cobranca(pg_temp.chave(46), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select set_config('frila.agora', '2026-12-22 10:40:02+00', true);
select privado.registrar_pedido_cobranca(pg_temp.chave(47), 'cus_casa_1', 'wal_prof_b', date '2026-12-25');
select set_config('frila.agora', '2026-12-22 10:40:03+00', true);
select privado.registrar_pedido_cobranca(pg_temp.chave(48), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');

-- Reivindica apenas 1 por vez (o 1º)
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(10, 'wal_emissora')),
  1,
  'reivindicar_pedidos_cobranca reivindica no máximo 1 pedido por chamada'
);

select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(46)),
  'credencial_recusada', null, null, null, 401, 'unauthorized', true
);

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  '401/403 desliga pagamento_configuracao.ativo para parar novos envios'
);

select is(
  (select count(*)::int from privado.pagamento_pedido_cobranca
    where cobranca_id in (pg_temp.chave(47), pg_temp.chave(48)) and estado = 'pendente'),
  2,
  'após 401 no 1º pedido, os outros 2 seguem pendente (nunca viram enviando/incerto)'
);

-- ── 8. Reconferência antes do POST: fronteira exata de 3 min, 2 min 59 s, vencida, suspensa e demo ──
update privado.pagamento_configuracao set ativo = true where id;

-- 8a) Fronteira exata de 3 min (10:40 + 10m = 10:50; em 10:47:00 restam exatos 3 min -> reivindica criar!)
select set_config('frila.agora', '2026-12-22 10:47:00+00', true);
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora') where cobranca_id = pg_temp.chave(47)),
  'criar',
  'com exatos 3 min até pix_expira_em, reivindicar libera envio (acao = criar)'
);
-- Conclui 47 como recusado para seguir o teste limpo
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(47)),
  'recusado', null, null, null, 400, 'invalid_customer'
);

-- 8b) Um segundo a menos (2 min 59 s restantes: 10:47:01 para pix_expira_em = 10:50:00) -> zero POST!
select set_config('frila.agora', '2026-12-22 10:47:01+00', true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora')),
  0,
  'com 2 min 59 s (1 s abaixo de 3 min), não dispara POST'
);
select is(
  (select ultimo_motivo from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(48)),
  'prazo_pix_insuficiente_antes_envio',
  'pedido com 2 min 59 s encerra com motivo próprio'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(48)),
  'expirada',
  'cobrança com 2 min 59 s vai para expirada sem POST'
);

-- 8c) Cobrança já vencida entre registrar e reivindicar -> zero POST
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(49), pg_temp.chave(34), 'asaas', 'wal_prof_a', privado.agora() + interval '5 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(49), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select set_config('frila.agora', '2026-12-22 10:55:00+00', true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora')),
  0,
  'cobrança vencida entre registrar e reivindicar não dispara POST'
);
select is(
  (select ultimo_motivo from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(49)),
  'cobranca_vencida_antes_envio',
  'pedido vencido encerra com motivo próprio'
);

-- 8d) Conta suspensa entre registrar e reivindicar -> zero POST
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(52), pg_temp.chave(34), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(52), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(2);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora')),
  0,
  'conta suspensa entre registrar e reivindicar não dispara POST'
);
update public.usuario set estado = 'ativa' where id = pg_temp.chave(2);

-- 8e) Conta virada demo entre registrar e reivindicar -> zero POST
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(50), pg_temp.chave(35), 'asaas', 'wal_prof_b', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(50), 'cus_casa_1', 'wal_prof_b', date '2026-12-25');
update public.usuario set demonstracao = true where id = pg_temp.chave(5);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora')),
  0,
  'conta virada demo entre registrar e reivindicar não dispara POST'
);
select is(
  (select estado from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(50)),
  'recusado',
  'pedido de conta virada demo encerra sem POST'
);
update public.usuario set demonstracao = false where id = pg_temp.chave(5);

-- ── 9. Mudança durante o envio (suspensão com POST em curso): grava ref, revisao_manual + alerta ──
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(51), pg_temp.chave(36), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(51), 'cus_casa_1', 'wal_prof_a', date '2026-12-25');
select * from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora');
-- Suspensão ocorre enquanto o POST está em curso (move cobrança para revisao_manual)
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(2);
select is(
  (privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(51)),
    'confirmado', 'wal_emissora', 'pay_durante_susp', '998877', 200, 'criada'
  )).estado,
  'revisao_manual',
  'POST confirmado após suspensão durante o envio deixa pedido em revisao_manual (não entrega Pix)'
);
select is(
  (select provedor_cobranca_id from privado.pagamento_cobranca where id = pg_temp.chave(51)),
  'pay_durante_susp',
  'referência do provedor é gravada na cobrança mesmo após mudança durante o envio'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(51)),
  'revisao_manual',
  'cobrança não volta para aguardando_pix após mudança durante o envio'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'pedido_cobranca'
       and codigo = 'cobranca_criada_apos_mudanca'
       and detalhes->>'cobranca_id' = pg_temp.chave(51)::text
  ),
  'mudança durante o envio grava alerta interno sem dado pessoal'
);
update public.usuario set estado = 'ativa' where id = pg_temp.chave(2);

-- ── 10. Conta de demonstração nunca registra pedido (nem cotação/cobrança) ────
select throws_ok(
  $$ insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
     values (pg_temp.chave(39), pg_temp.chave(25), pg_temp.chave(7), pg_temp.chave(3)) $$,
  'PGRST',
  null,
  'conta de demonstração nunca gera cotação/pedido de cobrança'
);

-- ── 11. Restrições da tabela pagamento_pedido_cobranca (defesa contra mutação) ──
select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos, estado)
     values (pg_temp.chave(44), 'ref_estado_inv', 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000, 'invalido') $$,
  '23514',
  'new row for relation "pagamento_pedido_cobranca" violates check constraint "pagamento_pedido_estado_valido"',
  'check pagamento_pedido_estado_valido recusa estado fora da lista'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos)
     values (pg_temp.chave(44), 'ref invalida!', 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000) $$,
  '23514',
  'new row for relation "pagamento_pedido_cobranca" violates check constraint "pagamento_pedido_ids_validos"',
  'check pagamento_pedido_ids_validos recusa identificador fora do padrão'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos, ultimo_motivo)
     values (pg_temp.chave(44), 'ref_motivo_inv', 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000, 'Motivo Inválido!') $$,
  '23514',
  'new row for relation "pagamento_pedido_cobranca" violates check constraint "pagamento_pedido_motivo_sanitizado"',
  'check pagamento_pedido_motivo_sanitizado recusa motivo não sanitizado'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos, tentativas_consulta)
     values (pg_temp.chave(44), 'ref_tent_inv', 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000, 4) $$,
  '23514',
  'new row for relation "pagamento_pedido_cobranca" violates check constraint "pagamento_pedido_tentativas_validas"',
  'check pagamento_pedido_tentativas_validas recusa tentativas fora de 0..3'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos)
     values (pg_temp.chave(44), 'ref_val_inv', 'cus_1', 'wal_1', date '2026-12-25', 100, 200) $$,
  '23514',
  'new row for relation "pagamento_pedido_cobranca" violates check constraint "pagamento_pedido_valores_validos"',
  'check pagamento_pedido_valores_validos recusa repasse maior que valor total'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos)
     values (pg_temp.chave(41), 'ref_dup_cobranca', 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000) $$,
  '23505',
  'duplicate key value violates unique constraint "pagamento_pedido_cobranca_cobranca_id_key"',
  'unicidade pagamento_pedido_cobranca_cobranca_id_key impede dois pedidos na mesma cobrança'
);

select throws_ok(
  $$ insert into privado.pagamento_pedido_cobranca
       (cobranca_id, referencia_externa, cliente_externo_id, carteira_destino_id, vencimento, valor_total_centavos, repasse_centavos)
     values (pg_temp.chave(44), pg_temp.chave(41)::text, 'cus_1', 'wal_1', date '2026-12-25', 13488, 13000) $$,
  '23505',
  'duplicate key value violates unique constraint "pagamento_pedido_cobranca_referencia_externa_key"',
  'unicidade pagamento_pedido_cobranca_referencia_externa_key impede referência externa repetida'
);

-- Primeira inserção via registrar_pedido_cobranca com carteira diferente da conta_recebedora_id congelada
select throws_ok(
  $$ select privado.registrar_pedido_cobranca(
       pg_temp.chave(44), 'cus_1', 'wal_carteira_errada', date '2026-12-25'
     ) $$,
  'PGRST',
  null,
  'primeira inserção com carteira divergente da cobrança é recusada'
);

-- D1 + D2: fixture NOVA isolada (vaga 71/pos 72/cot 73/cob 74) e relógio relativo
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (
  pg_temp.chave(71), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + interval '30 days', now() + interval '30 days 8 hours', 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(71), pg_temp.chave(1)
);
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(72), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(71);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(73), pg_temp.chave(72), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(74), pg_temp.chave(73), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(74), 'cus_1', 'wal_prof_a', date '2026-12-25');

-- D1 fail-closed: p_conta_emissora_id NULL não reivindica nem muta a cobrança 74
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, null)),
  0,
  'reivindicação com p_conta_emissora_id NULL retorna 0 sem mutação'
);
select is(
  (select conta_emissora_id from privado.pagamento_cobranca where id = pg_temp.chave(74)),
  null,
  'reivindicação com p_conta_emissora_id NULL preserva conta_emissora_id nula'
);

-- D1 positivo: p_conta_emissora_id explícita grava e devolve emissora verificada antes de enviando
select is(
  (select conta_emissora_id from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(74)),
  'wal_emissora_prov',
  'reivindicação com p_conta_emissora_id grava e devolve emissora verificada'
);

-- D2: nao_enviado #1 volta a pendente com +15s; emissora divergente em pendente não muta nem reivindica
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(74)),
  'nao_enviado', null, null, null, null, 'consulta_falhou', false
);
select set_config('frila.agora', (privado.agora() + interval '14 seconds')::text, true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(74)),
  0,
  'pedido nao_enviado não é reivindicado em +14s (antes da fronteira +15s)'
);
select set_config('frila.agora', (privado.agora() + interval '1 second')::text, true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_outra_emissora')
    where cobranca_id = pg_temp.chave(74)),
  0,
  'reivindicação com emissora divergente em pendente/vencido não reivindica cobrança 74'
);
select is(
  (select conta_emissora_id || ':' || (select estado from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(74))
     from privado.pagamento_cobranca where id = pg_temp.chave(74)),
  'wal_emissora_prov:pendente',
  'emissora divergente preserva emissora e estado pendente da cobrança 74'
);
select is(
  (select acao from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(74)),
  'criar',
  'pedido nao_enviado volta a ser reivindicável na fronteira +15s'
);

-- D2: nao_enviado #2 (+44s bloqueado, +45s liberado) e nao_enviado #3 -> revisao_manual com alerta
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(74)),
  'nao_enviado', null, null, null, null, 'consulta_falhou', false
);
select set_config('frila.agora', (privado.agora() + interval '44 seconds')::text, true);
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(74)),
  0,
  'pedido nao_enviado #2 não é reivindicado em +44s (antes da fronteira +45s)'
);
select set_config('frila.agora', (privado.agora() + interval '1 second')::text, true);
select privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov');
select is(
  (select estado from privado.concluir_pedido_cobranca(
     (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(74)),
     'nao_enviado', null, null, null, null, 'consulta_falhou', false
   )),
  'revisao_manual',
  '3º nao_enviado escala pedido para revisao_manual'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'pedido_cobranca'
       and codigo = 'nao_enviado_limite_tentativas'
       and detalhes->>'cobranca_id' = pg_temp.chave(74)::text
  ),
  '3º nao_enviado emite alerta operacional nao_enviado_limite_tentativas'
);

-- D1 estrito: enviando antigo e incerto com conta_emissora_id NULL não sofrem recuperação, lease ou mudança de prazo
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (
  pg_temp.chave(75), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + interval '35 days', now() + interval '35 days 8 hours', 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(75), pg_temp.chave(1)
);
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(76), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(75);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(77), pg_temp.chave(76), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(78), pg_temp.chave(77), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.registrar_pedido_cobranca(pg_temp.chave(78), 'cus_1', 'wal_prof_a', date '2026-12-25');
update privado.pagamento_pedido_cobranca
   set estado = 'enviando',
       envio_iniciado_em = privado.agora() - interval '120 seconds'
 where cobranca_id = pg_temp.chave(78);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(78)),
  0,
  'enviando antigo com conta_emissora_id NULL não é reivindicado nem recuperado'
);
select is(
  (select estado from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(78)),
  'enviando',
  'enviando antigo com conta_emissora_id NULL permanece inalterado'
);

update privado.pagamento_pedido_cobranca
   set estado = 'incerto',
       proxima_consulta_em = privado.agora() - interval '5 seconds'
 where cobranca_id = pg_temp.chave(78);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora_prov')
    where cobranca_id = pg_temp.chave(78)),
  0,
  'pedido incerto com conta_emissora_id NULL não é reivindicado'
);
select is(
  (select proxima_consulta_em from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(78)),
  privado.agora() - interval '5 seconds',
  'pedido incerto com conta_emissora_id NULL não altera proxima_consulta_em'
);

select * from finish();
rollback;
