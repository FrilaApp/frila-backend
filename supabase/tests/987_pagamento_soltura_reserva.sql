-- 987_pagamento_soltura_reserva.sql
-- PR-09e: quando a reserva é solta (regra FINAL, 8 ajustes do CTO).
-- Cobre:
-- 1. Prazos configuráveis (5m + 5m), congelados na criação e imutáveis; prazo zero funciona.
-- 2. Bordas exatas (-1 s e +1 s) de pix_expira_em, reserva_ate e reserva_limite_em.
-- 3. Nunca saiu (sem pedido / pendente): solta em reserva_ate sem consulta e encerra pedido pendente.
-- 4. Saiu / enviando / incerto: consulta final em T1->T2 com marca e hora no banco; prioridade;
--    consulta antes de reserva_ate não solta; T2 com marca vencida não solta; aviso não solta.
-- 5. "Não paga" só PENDING/OVERDUE (ou NAO_ENCONTRADA em pedido incerto sem provedor_cobranca_id);
--    CONFIRMED, DESCONHECIDO, falha de provedor e 401/403 seguram até o teto (~1 min de retry).
-- 6. O teto vale sozinho: varredura parada + outra Casa reservando depois do teto funciona e alerta 1x.
-- 7. Pagamento entre a consulta e a soltura -> revisao_manual com recebimento gravado, sem ocupar vaga de outro.
-- 8. Processamento desligado com reservas vencendo: varredura solta no teto com alerta.
-- 9. 30 reservas vencendo juntas com provedor fora do ar: teto libera todas (pior tempo preso = 10 min).
-- 10. Cobertura de mutação das 3 novas constraints e privilégios das funções.

begin;
select plan(98);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('98700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Casa 1 (1/4), Casa 2 (7/8), Prof A (2/3), Prof B (5/6)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 1 987', '+5561998700001', 'c1_987@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A 987', '+5561998700002', 'p2_987@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B 987', '+5561998700005', 'p5_987@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(7), 'contratante',  'Casa 2 987', '+5561998700007', 'c2_987@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values
  (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)'),
  (pg_temp.chave(6), pg_temp.chave(5), 'POINT(-47 -15)');

insert into public.profissional_funcao (profissional_id, funcao_id)
select p.id, (select id from public.funcao where ativo limit 1)
  from public.profissional p
 where p.id in (pg_temp.chave(3), pg_temp.chave(6))
on conflict do nothing;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values
  (pg_temp.chave(4), 'Casa 1 987', 'TESTE987000001', 'outro', 'Local 1', 'POINT(-47 -15)'),
  (pg_temp.chave(8), 'Casa 2 987', 'TESTE987000002', 'outro', 'Local 2', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values
  (pg_temp.chave(1), pg_temp.chave(4), 'operador'),
  (pg_temp.chave(7), pg_temp.chave(8), 'operador');

-- 12 vagas Casa 1 (dias 1..12) + 2 vagas Casa 2 nos mesmos horários dos dias 1 e 2
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(100 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Local 1', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(100 + i), pg_temp.chave(1)
from generate_series(1, 12) i;

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(200 + i), pg_temp.chave(8), funcao_id, inicio_em, fim_em, 'Local 2', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 2', 'urgencia', pg_temp.chave(200 + i), pg_temp.chave(7)
  from generate_series(1, 2) i
  join public.vaga on id = pg_temp.chave(100 + i);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(300 + i), id, inicio_em, fim_em
  from generate_series(1, 12) i
  join public.vaga on id = pg_temp.chave(100 + i);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(400 + i), id, inicio_em, fim_em
  from generate_series(1, 2) i
  join public.vaga on id = pg_temp.chave(200 + i);

-- ── 1. Privilégios das funções novas/atualizadas ──────────────────────────────
select ok(
  not has_function_privilege('anon', 'privado.listar_cobrancas_para_reconciliacao(integer,interval)', 'execute')
  and not has_function_privilege('authenticated', 'privado.listar_cobrancas_para_reconciliacao(integer,interval)', 'execute')
  and has_function_privilege('service_role', 'privado.listar_cobrancas_para_reconciliacao(integer,interval)', 'execute'),
  'listar_cobrancas_para_reconciliacao restrita a service_role'
);

select ok(
  not has_function_privilege('anon', 'privado.reserva_pagamento_ativa(uuid,text,text,timestamptz,timestamptz,timestamptz)', 'execute')
  and not has_function_privilege('authenticated', 'privado.reserva_pagamento_ativa(uuid,text,text,timestamptz,timestamptz,timestamptz)', 'execute'),
  'reserva_pagamento_ativa bloqueada para anon/authenticated'
);

-- Liga pagamento com padrão 300s (5m) de tolerância + 300s (5m) de prazo extra
insert into privado.pagamento_configuracao (id, ativo, processamento_ativo, taxa_bps, pagador_taxa, tolerancia_reserva_segundos, prazo_extra_reserva_segundos)
values (true, true, true, 375, 'casa', 300, 300)
on conflict (id) do update
  set ativo = true, processamento_ativo = true, taxa_bps = 375, pagador_taxa = 'casa',
      tolerancia_reserva_segundos = 300, prazo_extra_reserva_segundos = 300;

-- ── 2. Congelamento na criação, imutabilidade e prazo zero ────────────────────
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(501), pg_temp.chave(301), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(601), pg_temp.chave(501), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_1', timestamptz '2026-12-22 10:10:00+00');

select results_eq(
  $$select pix_expira_em, reserva_ate, reserva_limite_em from privado.pagamento_cobranca where id = pg_temp.chave(601)$$,
  $$values (timestamptz '2026-12-22 10:10:00+00', timestamptz '2026-12-22 10:15:00+00', timestamptz '2026-12-22 10:20:00+00')$$,
  'cobrança congela reserva_ate (+5m) e reserva_limite_em (+10m) na criação'
);

-- Mudar configuração para tolerância 0 + prazo extra mínimo 60 s não altera cobrança existente, e funciona para nova cobrança
update privado.pagamento_configuracao set tolerancia_reserva_segundos = 0, prazo_extra_reserva_segundos = 60 where id;

select is(
  (select reserva_ate from privado.pagamento_cobranca where id = pg_temp.chave(601)),
  timestamptz '2026-12-22 10:15:00+00',
  'mudar configuração não altera reserva_ate de cobrança existente'
);

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(502), pg_temp.chave(302), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(602), pg_temp.chave(502), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:10:00+00');

select results_eq(
  $$select pix_expira_em, reserva_ate, reserva_limite_em from privado.pagamento_cobranca where id = pg_temp.chave(602)$$,
  $$values (timestamptz '2026-12-22 10:10:00+00', timestamptz '2026-12-22 10:10:00+00', timestamptz '2026-12-22 10:11:00+00')$$,
  'tolerância zero e prazo extra mínimo de 60 s funcionam na criação'
);

-- Prazo extra < 60 s (ex.: 0 ou 59) é recusado pela constraint
select throws_ok(
  $$update privado.pagamento_configuracao set prazo_extra_reserva_segundos = 59 where id$$,
  '23514', null,
  'prazo_extra_reserva_segundos < 60 é recusado (mínimo 60 s para garantir janela da consulta final)'
);

select throws_ok(
  $$update privado.pagamento_cobranca set reserva_ate = timestamptz '2026-12-22 10:16:00+00' where id = pg_temp.chave(601)$$,
  '23514', 'mudança de cobrança inválida',
  'reserva_ate é imutável após criação'
);

select throws_ok(
  $$update privado.pagamento_cobranca set reserva_limite_em = timestamptz '2026-12-22 10:25:00+00' where id = pg_temp.chave(601)$$,
  '23514', 'mudança de cobrança inválida',
  'reserva_limite_em é imutável após criação'
);

-- Volta configuração para 5m + 5m
update privado.pagamento_configuracao set tolerancia_reserva_segundos = 300, prazo_extra_reserva_segundos = 300 where id;

-- ── 3. Nunca saiu (pedido pendente): segura em pix_expira_em, solta em reserva_ate e encerra pedido ──
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(503), pg_temp.chave(303), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(603), pg_temp.chave(503), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:10:00+00');
select privado.registrar_pedido_cobranca(pg_temp.chave(603), 'cus_1', 'wal_prof_a', date '2026-12-25');

-- 1 s antes de reserva_ate (10:14:59): ainda ativa! Varredura não solta 603 (solta apenas 602 de prazo zero).
select set_config('frila.agora', '2026-12-22 10:14:59+00', true);
select is(
  privado.varrer_reservas_pagamento_vencidas(),
  1,
  'em 10:14:59 (1 s antes de reserva_ate de 603), varredura solta 602 (prazo zero) mas não solta 603'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(603)),
  'aguardando_pix',
  '603 (nunca saiu) ainda está ativa 1 s antes de reserva_ate'
);

-- Envio continua parando em pix_expira_em (10:10:00): em 10:14:59 pedido pendente é recusado sem POST
-- Em 10:15:00 (reserva_ate exato): varredura solta 603 sem consulta e encerra pedido pendente na mesma transação!
select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
select is(
  privado.varrer_reservas_pagamento_vencidas(),
  1,
  'em reserva_ate exato (10:15:00), varredura solta 603 (nunca saiu) sem consulta'
);
select results_eq(
  $$select c.cobranca_estado, p.estado, p.ultimo_motivo
      from privado.pagamento_cobranca c
      join privado.pagamento_pedido_cobranca p on p.cobranca_id = c.id
     where c.id = pg_temp.chave(603)$$,
  $$values ('expirada'::text, 'recusado'::text, 'reserva_vencida_sem_envio'::text)$$,
  'soltura de cobrança que nunca saiu encerra pedido pendente na mesma transação'
);
select is(
  (select count(*)::int from privado.falha_execucao where codigo = 'reserva_solta_por_teto' and detalhes->>'cobranca_id' = pg_temp.chave(603)::text),
  0,
  'soltura de cobrança que nunca saiu não gera alerta de teto'
);

-- ── 4. O teto vale sozinho (varredura parada + outra Casa disputando horário em cada borda) ──
-- 601 (pos 301, Prof A, dia 1, saiu pay_987_1): pix_expira=10:10, reserva_ate=10:15, reserva_limite=10:20.
-- Casa 2 tenta reservar pos 401 (dia 1, Prof A) em 10:10:01 (na tolerância), 10:15:01 (no prazo extra) e 10:19:59 (-1 s do teto): TODAS bloqueadas!
select set_config('frila.agora', '2026-12-22 10:10:01+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(591), pg_temp.chave(401), pg_temp.chave(7), pg_temp.chave(3));
select throws_ok(
  $$insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
    values (pg_temp.chave(691), pg_temp.chave(591), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:30:00+00')$$,
  '23P01', null,
  'outra Casa bloqueada na tolerância (10:10:01)'
);

select set_config('frila.agora', '2026-12-22 10:15:01+00', true);
select throws_ok(
  $$insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
    values (pg_temp.chave(691), pg_temp.chave(591), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:30:00+00')$$,
  '23P01', null,
  'outra Casa bloqueada no prazo extra (10:15:01) enquanto 601 aguarda consulta final'
);

select set_config('frila.agora', '2026-12-22 10:19:59+00', true);
select throws_ok(
  $$insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
    values (pg_temp.chave(691), pg_temp.chave(591), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:30:00+00')$$,
  '23P01', null,
  'outra Casa bloqueada 1 s antes do teto (10:19:59)'
);

-- Varredura NÃO rodou! Em 10:20:00 (teto exato), Casa 2 consegue reservar porque o teto vale sozinho!
select set_config('frila.agora', '2026-12-22 10:20:00+00', true);
select lives_ok(
  $$insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
    values (pg_temp.chave(691), pg_temp.chave(591), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:35:00+00')$$,
  'com varredura parada, outra Casa consegue reservar no teto exato (10:20:00)'
);

select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(601)),
  'expirada',
  '601 foi solta para expirada no teto pela troca'
);

select is(
  (select count(*)::int from privado.falha_execucao where codigo = 'reserva_solta_por_teto' and detalhes->>'cobranca_id' = pg_temp.chave(601)::text),
  1,
  'soltura no teto emitiu alerta reserva_solta_por_teto exatamente 1 vez'
);

-- ── 5. Consulta final T1->T2: marca no banco, antes de reserva_ate não solta, marca vencida não solta, aviso não solta ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
-- Cria cobrança 604 (pos 304, saiu pay_987_4, pix_expira=10:10, reserva_ate=10:15, reserva_limite=10:20)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(504), pg_temp.chave(304), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(604), pg_temp.chave(504), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_4', timestamptz '2026-12-22 10:10:00+00');

-- 5a) T1 iniciada ANTES de reserva_ate (10:08:00): T2 com PENDING em 10:15:01 NÃO solta (consulta iniciou antes de reserva_ate!)
select set_config('frila.agora', '2026-12-22 10:08:00+00', true);
create temp table pg_temp.marcas (k text primary key, m uuid);
insert into pg_temp.marcas (k, m)
select 'm604_antes', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(604);

select ok((select m is not null from pg_temp.marcas where k = 'm604_antes'), 'T1 gravou consulta_marca no banco');

select set_config('frila.agora', '2026-12-22 10:15:01+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(604), 'pay_987_4', pg_temp.chave(604)::text, 'wal_emissora', null,
    'PENDING', null, null, null, 'pending', 0, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm604_antes')
  ),
  'nao_pago',
  'consulta iniciada antes de reserva_ate não solta a reserva mesmo retornando após reserva_ate'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(604)),
  'aguardando_pix',
  '604 continua aguardando_pix porque a consulta iniciou antes de reserva_ate'
);

-- 5b) Consulta por causa de aviso (p_aviso_id not null) NUNCA solta a reserva
select privado.registrar_aviso_pagamento('asaas', 'evt_987_aviso_nao_solta', 'PAYMENT_OVERDUE', 'pay_987_4', pg_temp.chave(604)::text, 'OVERDUE', 13488);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_987_aviso_nao_solta'),
    pg_temp.chave(604), 'pay_987_4', pg_temp.chave(604)::text, 'wal_emissora', null,
    'OVERDUE', null, null, null, 'overdue'
  ),
  'nao_pago',
  'consulta disparada por aviso retorna nao_pago'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(604)),
  'aguardando_pix',
  'consulta de aviso nunca solta a reserva'
);

-- 5c) T1 em 10:15:01 (>= reserva_ate): T2 com marca vencida NÃO solta; T2 com marca válida e OVERDUE SOLTA!
insert into pg_temp.marcas (k, m)
select 'm604_final', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(604);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(604), 'pay_987_4', pg_temp.chave(604)::text, 'wal_emissora', null,
    'OVERDUE', null, null, null, 'overdue', 0, null, null, null, false, false,
    pg_temp.chave(9999)
  ),
  'marca_consulta_vencida',
  'T2 chegando com marca vencida retorna marca_consulta_vencida e não solta'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(604)),
  'aguardando_pix',
  '604 permanece aguardando_pix após T2 com marca vencida'
);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(604), 'pay_987_4', pg_temp.chave(604)::text, 'wal_emissora', null,
    'OVERDUE', null, null, null, 'overdue', 0, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm604_final')
  ),
  'reserva_solta',
  'T2 com marca válida de consulta final (>= reserva_ate) e OVERDUE solta a reserva'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(604)),
  'expirada',
  '604 foi solta para expirada pela consulta final'
);

-- 5d) Pagamento entre a consulta e a soltura: 604 já foi solta -> RECEIVED tardio vai para revisao_manual com recebimento gravado,
--     sem derrubar nova cobrança 694 na mesma posição!
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(594), pg_temp.chave(304), pg_temp.chave(1), pg_temp.chave(6));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(694), pg_temp.chave(594), 'asaas', 'wal_prof_b', timestamptz '2026-12-22 10:35:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(604), 'pay_987_4', pg_temp.chave(604)::text, 'wal_emissora', 'fat_4',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-22', false, false, null
  ),
  'revisao_tardia',
  'pagamento após soltura vai para revisao_tardia sem ocupar a vaga de outro'
);
select results_eq(
  $$select cobranca_estado, revisao_tardia, recebimento_gravado from privado.pagamento_cobranca where id = pg_temp.chave(604)$$,
  $$values ('revisao_manual'::text, true, true)$$,
  '604 fica em revisao_manual (tardia) com recebimento gravado'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(694)),
  'aguardando_pix',
  'nova cobrança 694 na mesma posição segue intacta'
);

-- ── 6. Pedido `incerto` sem provedor_cobranca_id: NAO_ENCONTRADA na consulta final solta e fecha pedido ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(505), pg_temp.chave(305), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(605), pg_temp.chave(505), 'asaas', 'wal_emissora', 'wal_prof_a', timestamptz '2026-12-22 10:10:00+00');
select privado.registrar_pedido_cobranca(pg_temp.chave(605), 'cus_1', 'wal_prof_a', date '2026-12-25');
update privado.pagamento_pedido_cobranca set estado = 'incerto', envio_iniciado_em = timestamptz '2026-12-22 10:01:00+00'
 where cobranca_id = pg_temp.chave(605);

select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm605_final', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(605);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(605), null, pg_temp.chave(605)::text, 'wal_emissora', null,
    'NAO_ENCONTRADA', null, null, null, 'nao_encontrada_reconciliacao', 0, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm605_final')
  ),
  'reserva_solta',
  'pedido incerto sem ID com busca vazia em reserva_ate solta a reserva'
);
select results_eq(
  $$select c.cobranca_estado, p.estado from privado.pagamento_cobranca c join privado.pagamento_pedido_cobranca p on p.cobranca_id = c.id where c.id = pg_temp.chave(605)$$,
  $$values ('expirada'::text, 'recusado'::text)$$,
  '605 incerta solta e fecha o pedido como recusado'
);

-- ── 7. CONFIRMED, DESCONHECIDO e CONSULTA_FALHOU seguram até o teto (~1 min de retry); prioridade sobre reconciliação normal ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
-- 606: aguardando_pix em consulta final (reserva_ate=10:15, reserva_limite=10:20)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(506), pg_temp.chave(306), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(606), pg_temp.chave(506), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_6', timestamptz '2026-12-22 10:10:00+00');

-- 607: expirada aguardando reconciliação normal (pix_expira=10:05 -> +5m = 10:10, mais antiga que 606!)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(507), pg_temp.chave(307), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(607), pg_temp.chave(507), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_7', timestamptz '2026-12-22 10:05:00+00');
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(607);

select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm606_t1', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(1)
 where cobranca_id = pg_temp.chave(606);

select ok(
  (select m is not null from pg_temp.marcas where k = 'm606_t1'),
  'consulta final (606) tem prioridade sobre reconciliação pós-soltura mais antiga (607)'
);

-- Regra única da marca (Prumo): com T1 nova (m606_t1) em voo, respostas atrasadas (marca vencida ou nula)
-- para CONSULTA_FALHOU e CONFIRMED NÃO apagam m606_t1 nem alteram pagamento_reconciliacao!
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true,
    pg_temp.chave(8888)
  ),
  'marca_consulta_vencida',
  'CONSULTA_FALHOU com marca vencida retorna marca_consulta_vencida'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true,
    null
  ),
  'marca_consulta_vencida',
  'CONSULTA_FALHOU sem marca enquanto há T1 em voo retorna marca_consulta_vencida'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONFIRMED', 13488, 'wal_prof_a', 13000, 'confirmed', 0, null, null, null, false, false,
    pg_temp.chave(8888)
  ),
  'marca_consulta_vencida',
  'CONFIRMED com marca vencida retorna marca_consulta_vencida'
);
select is(
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(606)),
  (select m from pg_temp.marcas where k = 'm606_t1'),
  'respostas atrasadas (CONSULTA_FALHOU/CONFIRMED com marca vencida ou nula) preservam a marca da T1 em voo'
);

-- CONFIRMED com marca válida em 10:15:00 segura 606, emite 1 alerta e reagenda em 1 min (10:16:00)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONFIRMED', 13488, 'wal_prof_a', 13000, 'confirmed', 0, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm606_t1')
  ),
  'alerta_apos_prazo',
  'CONFIRMED na janela da consulta final emite alerta e não solta'
);
select results_eq(
  $$select c.cobranca_estado, r.proxima_consulta_em
      from privado.pagamento_cobranca c
      join privado.pagamento_reconciliacao r on r.cobranca_id = c.id
     where c.id = pg_temp.chave(606)$$,
  $$values ('aguardando_pix'::text, timestamptz '2026-12-22 10:16:00+00')$$,
  'CONFIRMED segura 606 até o teto com nova tentativa em 1 min'
);

-- 2º CONFIRMED em 10:16:00 (com nova T1) NÃO gera 2º alerta status_nao_recebido_apos_prazo!
select set_config('frila.agora', '2026-12-22 10:16:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm606_t2', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(1)
 where cobranca_id = pg_temp.chave(606);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONFIRMED', 13488, 'wal_prof_a', 13000, 'confirmed', 0, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm606_t2')
  ),
  'alerta_apos_prazo',
  '2º CONFIRMED na janela até o teto segue aguardando'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos'
      and codigo = 'status_nao_recebido_apos_prazo'
      and detalhes->>'cobranca_id' = pg_temp.chave(606)::text),
  1,
  'status_nao_recebido_apos_prazo sai exatamente 1 vez por cobrança até o teto (não a cada minuto)'
);

-- CONSULTA_FALHOU em 10:17:00 (com nova T1) na janela da consulta final reagenda em 1 min (10:18:00), não 2/10/30 min!
select set_config('frila.agora', '2026-12-22 10:17:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm606_t3', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(1)
 where cobranca_id = pg_temp.chave(606);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(606), 'pay_987_6', pg_temp.chave(606)::text, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true,
    (select m from pg_temp.marcas where k = 'm606_t3')
  ),
  'consulta_falhou',
  'CONSULTA_FALHOU na consulta final retorna consulta_falhou'
);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(606)),
  timestamptz '2026-12-22 10:18:00+00',
  'falha de provedor na consulta final reagenda em 1 min (não 2/10/30 min)'
);

-- ── 8. Processamento desligado com reservas vencendo: varredura solta no teto com alerta ──
update privado.pagamento_configuracao set processamento_ativo = false where id;
select set_config('frila.agora', '2026-12-22 10:20:00+00', true);
select ok(
  privado.varrer_reservas_pagamento_vencidas() >= 1,
  'com processamento desligado, varredura solta 606 ao atingir o teto (10:20:00)'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(606)),
  'expirada',
  '606 solta para expirada no teto com processamento desligado'
);
select is(
  (select count(*)::int from privado.falha_execucao where codigo = 'reserva_solta_por_teto' and detalhes->>'cobranca_id' = pg_temp.chave(606)::text),
  1,
  '606 solta no teto com processamento desligado emitiu alerta reserva_solta_por_teto 1x'
);
update privado.pagamento_configuracao set processamento_ativo = true where id;

-- ── 9. Pago depois de pix_expira_em (dentro da tolerância) continua em revisao_manual com recebimento gravado (Ajuste 7) ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(508), pg_temp.chave(308), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(608), pg_temp.chave(508), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_8', timestamptz '2026-12-22 10:10:00+00');

select set_config('frila.agora', '2026-12-22 10:12:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(608), 'pay_987_8', pg_temp.chave(608)::text, 'wal_emissora', 'fat_8',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-22', false, false, null
  ),
  'revisao_apos_prazo',
  'no PR-09e, pago na tolerância (10:12) ainda vai para revisao_apos_prazo (confirmar é do PR-09c)'
);
select results_eq(
  $$select cobranca_estado, recebimento_gravado from privado.pagamento_cobranca where id = pg_temp.chave(608)$$,
  $$values ('revisao_manual'::text, true)$$,
  'pago na tolerância grava recebimento em revisao_manual'
);

-- ── 9b. RECEIVED com marca vencida ainda grava recebimento, sem apagar a marca de uma T1 nova em voo ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(509), pg_temp.chave(309), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(609), pg_temp.chave(509), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_9', timestamptz '2026-12-22 10:10:00+00');
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(609);

select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm609_nova', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(609);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(609), 'pay_987_9', pg_temp.chave(609)::text, 'wal_emissora', 'fat_9',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', 0, 'so_data', null, date '2026-12-22',
    false, false, pg_temp.chave(7777)
  ),
  'revisao_tardia',
  'RECEIVED com marca vencida ainda registra o fato do dinheiro (revisao_tardia)'
);
select results_eq(
  $$select c.recebimento_gravado, r.consulta_marca
      from privado.pagamento_cobranca c
      join privado.pagamento_reconciliacao r on r.cobranca_id = c.id
     where c.id = pg_temp.chave(609)$$,
  $$values (true, (select m from pg_temp.marcas where k = 'm609_nova'))$$,
  'RECEIVED com marca vencida grava recebimento E preserva consulta_marca da T1 nova em voo'
);

-- ── 10. 30 reservas vencendo juntas com provedor fora do ar: teto solta todas (pior tempo preso = 10 min após pix_expira_em) ──
select set_config('frila.agora', '2026-12-22 11:00:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(1000 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + ((20 + i) || ' days')::interval, now() + ((21 + i) || ' days')::interval, 'Local 30', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(1000 + i), pg_temp.chave(1)
from generate_series(1, 30) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(2000 + i), id, inicio_em, fim_em
  from generate_series(1, 30) i
  join public.vaga on id = pg_temp.chave(1000 + i);

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
select pg_temp.chave(3000 + i), pg_temp.chave(2000 + i), pg_temp.chave(1), pg_temp.chave(6)
from generate_series(1, 30) i;

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
select pg_temp.chave(4000 + i), pg_temp.chave(3000 + i), 'asaas', 'wal_emissora', 'wal_prof_b',
       'pay_30_' || i, timestamptz '2026-12-22 11:10:00+00'
from generate_series(1, 30) i;

-- Em 11:19:59 (1 s antes do teto): todas as 30 ainda estão ativas (provedor fora do ar)
select set_config('frila.agora', '2026-12-22 11:19:59+00', true);
select is(
  (select count(*)::int from privado.pagamento_cobranca c
    where c.id between pg_temp.chave(4001) and pg_temp.chave(4030)
      and privado.reserva_pagamento_ativa(c.id, c.cobranca_estado, c.provedor_cobranca_id, c.reserva_ate, c.reserva_limite_em, privado.agora())),
  30,
  '1 s antes do teto (11:19:59), todas as 30 reservas ainda estão ativas'
);

-- Em 11:20:00 (teto exato = pix_expira_em + 10 min): pior tempo preso = 600 s; nenhuma ativa e varredura solta todas as 30!
select set_config('frila.agora', '2026-12-22 11:20:00+00', true);
select is(
  (select count(*)::int from privado.pagamento_cobranca c
    where c.id between pg_temp.chave(4001) and pg_temp.chave(4030)
      and privado.reserva_pagamento_ativa(c.id, c.cobranca_estado, c.provedor_cobranca_id, c.reserva_ate, c.reserva_limite_em, privado.agora())),
  0,
  'no teto exato (11:20:00 = +10 min), 0 das 30 reservas seguem ativas (pior tempo preso: 10 min)'
);
-- Limpa eventuais agendas anteriores (ex.: Prof A) antes de medir a varredura de Prof B (30 reservas)
select ok(
  privado.varrer_reservas_pagamento_vencidas() >= 1,
  'varredura anterior libera agenda pendente de Prof A (1 agenda por transação)'
);
select is(
  privado.varrer_reservas_pagamento_vencidas(),
  30,
  'varredura solta todas as 30 reservas vencidas no teto em uma transação da agenda de Prof B'
);
select is(
  (select count(*)::int from privado.pagamento_cobranca
    where id between pg_temp.chave(4001) and pg_temp.chave(4030) and cobranca_estado = 'expirada'),
  30,
  'todas as 30 cobranças passaram para expirada'
);

-- ── 10b. Provas da Lupa: 1, 2, 3 e 4 falhas antes do vencimento (tolerância 0, 3 e 5 min) NUNCA pulam a consulta final ──
-- Tolerância 3 min (180 s) + extra 5 min (300 s): cobrança 610 (pix_expira=10:10, reserva_ate=10:13, reserva_limite=10:18)
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
update privado.pagamento_configuracao set tolerancia_reserva_segundos = 180, prazo_extra_reserva_segundos = 300 where id;
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(510), pg_temp.chave(310), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(610), pg_temp.chave(510), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_10', timestamptz '2026-12-22 10:10:00+00');

-- Tolerância 0 min (0 s) + extra 60 s: cobrança 611 (pix_expira=10:10, reserva_ate=10:10, reserva_limite=10:11)
update privado.pagamento_configuracao set tolerancia_reserva_segundos = 0, prazo_extra_reserva_segundos = 60 where id;
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(511), pg_temp.chave(311), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(611), pg_temp.chave(511), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_11', timestamptz '2026-12-22 10:10:00+00');

-- Tolerância 5 min (300 s) + extra 5 min (300 s): cobrança 612 (pix_expira=10:10, reserva_ate=10:15, reserva_limite=10:20)
update privado.pagamento_configuracao set tolerancia_reserva_segundos = 300, prazo_extra_reserva_segundos = 300 where id;
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(512), pg_temp.chave(312), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(612), pg_temp.chave(512), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_987_12', timestamptz '2026-12-22 10:10:00+00');

-- 4 falhas seguidas antes do vencimento em 610 (tolerância 3 min): em TODAS, proxima_consulta_em <= reserva_ate (10:13:00)!
do $$
declare
  v_i integer;
  v_t timestamptz := timestamptz '2026-12-22 10:07:00+00';
  v_prox timestamptz;
begin
  for v_i in 1..4 loop
    perform set_config('frila.agora', v_t::text, true);
    perform privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(610), 'pay_987_10', pg_temp.chave(610)::text, 'wal_emissora', null,
      'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true, null
    );
    select proxima_consulta_em into v_prox from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(610);
    if v_prox > timestamptz '2026-12-22 10:13:00+00' then
      raise exception 'falha % antes do vencimento pulou reserva_ate: proxima_consulta_em=%', v_i, v_prox;
    end if;
    v_t := v_t + interval '30 seconds';
  end loop;
end $$;
select pass('1, 2, 3 e 4 falhas antes do vencimento (tolerância 3 min) mantêm proxima_consulta_em <= reserva_ate');

-- Mesma garantia em 611 (tolerância 0 min -> teto 10:10:00) e 612 (tolerância 5 min -> teto 10:15:00)
select set_config('frila.agora', '2026-12-22 10:08:00+00', true);
do $$
declare v_i integer;
begin
  for v_i in 1..4 loop
    perform privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(611), 'pay_987_11', pg_temp.chave(611)::text, 'wal_emissora', null,
      'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true, null
    );
    perform privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(612), 'pay_987_12', pg_temp.chave(612)::text, 'wal_emissora', null,
      'CONSULTA_FALHOU', null, null, null, 'http_503', 0, null, null, null, false, true, null
    );
  end loop;
end $$;
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(611)),
  timestamptz '2026-12-22 10:10:00+00',
  '4 falhas antes do vencimento com tolerância 0 min limitam proxima_consulta_em a reserva_ate (10:10)'
);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(612)),
  timestamptz '2026-12-22 10:15:00+00',
  '4 falhas antes do vencimento com tolerância 5 min limitam proxima_consulta_em a reserva_ate (10:15)'
);

-- Provedor volta em reserva_ate (10:13 para 610 -> PENDING solta; 10:10 para 611 -> RECEIVED grava recebimento sem perder consulta!)
update privado.pagamento_reconciliacao_estado set falhas_provedor = 0, alerta_episodio_emitido = false where id;

select set_config('frila.agora', '2026-12-22 10:10:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm611_final', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(611);
select ok((select m is not null from pg_temp.marcas where k = 'm611_final'), '611 (tolerância 0) entra na consulta final em 10:10 após 4 falhas prévias');
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(611), 'pay_987_11', pg_temp.chave(611)::text, 'wal_emissora', 'fat_11',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', 0, 'so_data', null, date '2026-12-22',
    false, false, (select m from pg_temp.marcas where k = 'm611_final')
  ),
  'recebida',
  '611 paga nesse meio-tempo é encontrada na consulta final em 10:10 e não perde a vaga'
);

select set_config('frila.agora', '2026-12-22 10:13:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm610_final', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(610);
select ok((select m is not null from pg_temp.marcas where k = 'm610_final'), '610 (tolerância 3 min) entra na consulta final em 10:13 após 4 falhas prévias');
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(610), 'pay_987_10', pg_temp.chave(610)::text, 'wal_emissora', null,
    'PENDING', null, null, null, 'pending', 0, null, null, null,
    false, false, (select m from pg_temp.marcas where k = 'm610_final')
  ),
  'reserva_solta',
  '610 não paga é solta pela consulta final em 10:13 após 4 falhas prévias'
);

-- 612 (tolerância 5 min): provedor volta em 10:15 e solta
select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm612_final', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(612);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(612), 'pay_987_12', pg_temp.chave(612)::text, 'wal_emissora', null,
    'OVERDUE', null, null, null, 'overdue', 0, null, null, null,
    false, false, (select m from pg_temp.marcas where k = 'm612_final')
  ),
  'reserva_solta',
  '612 (tolerância 5 min) é solta pela consulta final em 10:15 após 4 falhas prévias'
);

-- ── 11. Cobertura de mutação das 3 novas constraints (conferindo nome exato) ─
-- 11a) pagamento_config_prazos_reserva_validos
do $$
declare v_constraint text;
begin
  begin
    update privado.pagamento_configuracao set tolerancia_reserva_segundos = -1 where id;
    raise exception 'esperava violação de pagamento_config_prazos_reserva_validos';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_config_prazos_reserva_validos' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_config_prazos_reserva_validos impede tolerância negativa');

-- 11b) pagamento_cobranca_prazos_reserva_validos: verifica o predicado real da constraint
--      (não apenas a existência em pg_constraint)
select ok(
  exists (
    select 1
      from pg_constraint
     where conname = 'pagamento_cobranca_prazos_reserva_validos'
       and conrelid = 'privado.pagamento_cobranca'::regclass
       and pg_get_constraintdef(oid) like '%isfinite(reserva_ate)%'
       and pg_get_constraintdef(oid) like '%isfinite(reserva_limite_em)%'
       and pg_get_constraintdef(oid) like '%pix_expira_em <= reserva_ate%'
       and pg_get_constraintdef(oid) like '%reserva_limite_em%'
       and (
         pg_get_constraintdef(oid) like '%00:01:00%'
         or pg_get_constraintdef(oid) like '%60 seconds%'
       )
  ),
  'constraint pagamento_cobranca_prazos_reserva_validos impõe finitude, ordem e prazo mínimo de 60s'
);

-- 11c) pagamento_reconciliacao_marca_coerente
do $$
declare v_constraint text;
begin
  begin
    update privado.pagamento_reconciliacao
       set consulta_marca = gen_random_uuid(),
           consulta_iniciada_em = null
     where cobranca_id = pg_temp.chave(604);
    raise exception 'esperava violação de pagamento_reconciliacao_marca_coerente';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_reconciliacao_marca_coerente' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_reconciliacao_marca_coerente exige consulta_marca e consulta_iniciada_em juntas');

-- ── 12. Decisão CPO #756: revisao_manual sem recebimento com evidência de possível POST ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(7100 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + ((200 + i) || ' days')::interval, now() + ((200 + i) || ' days')::interval + interval '8 hours',
  'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7100 + i), pg_temp.chave(1)
from generate_series(1, 3) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(7200 + i), id, inicio_em, fim_em
  from generate_series(1, 3) i
  join public.vaga on id = pg_temp.chave(7100 + i);

-- 691: revisao_manual sem recebimento COM evidência de possível POST (envio_iniciado_em preenchido)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(7301), pg_temp.chave(7201), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(7401), pg_temp.chave(7301), 'asaas', 'wal_emissora', 'wal_prof_a', timestamptz '2026-12-22 10:10:00+00');
select privado.registrar_pedido_cobranca(pg_temp.chave(7401), 'cus_1', 'wal_prof_a', date '2026-12-25');
update privado.pagamento_pedido_cobranca
   set estado = 'revisao_manual', envio_iniciado_em = timestamptz '2026-12-22 10:01:00+00'
 where cobranca_id = pg_temp.chave(7401);
update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual' where id = pg_temp.chave(7401);

-- 692: revisao_manual sem recebimento com ZERO POST provado (envio_iniciado_em null e provedor_cobranca_id null)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(7302), pg_temp.chave(7202), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(7402), pg_temp.chave(7302), 'asaas', 'wal_emissora', 'wal_prof_a', timestamptz '2026-12-22 10:10:00+00');
select privado.registrar_pedido_cobranca(pg_temp.chave(7402), 'cus_1', 'wal_prof_a', date '2026-12-25');
update privado.pagamento_pedido_cobranca set estado = 'revisao_manual' where cobranca_id = pg_temp.chave(7402);
update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual' where id = pg_temp.chave(7402);

-- 693: revisao_manual COM recebimento já gravado -> fora da reconciliação
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(7303), pg_temp.chave(7203), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(7403), pg_temp.chave(7303), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_693', timestamptz '2026-12-22 10:10:00+00');
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7403), 'pay_693', pg_temp.chave(7403)::text, 'wal_emissora', 'fat_693',
  'RECEIVED', 13500, 'wal_prof_a', 13000, 'received', null,
  'instante', timestamptz '2026-12-22 10:05:00+00', null, false, false
);

select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7401)),
  1,
  'revisao_manual sem recebimento com evidência de possível POST entra na reconciliação'
);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7402)),
  0,
  'revisao_manual com zero POST provado fica fora da reconciliação'
);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7403)),
  0,
  'revisao_manual com recebimento já gravado fica fora da reconciliação'
);

-- Pagamento tardio sem webhook em 691 grava recebimento imutável, mantém revisao_manual e zero intenção de estorno
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7401), 'pay_691', pg_temp.chave(7401)::text, 'wal_emissora', 'fat_691',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:08:00+00', null, false, false
  ),
  'recebido_em_revisao_manual',
  'pagamento tardio em revisao_manual com possível POST grava recebimento imutável e mantém revisao_manual'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos
      from privado.pagamento_cobranca where id = pg_temp.chave(7401)$$,
  $$values ('revisao_manual'::text, true, 13488::bigint)$$,
  '691 permanece em revisao_manual com recebimento imutável gravado'
);

select ok(
  not exists (select 1 from privado.pagamento_intencao_estorno where cobranca_id = pg_temp.chave(7401))
  and exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'pagamento_recebido_em_revisao_manual'
       and detalhes->>'cobranca_id' = pg_temp.chave(7401)::text
  ),
  '691 não cria estorno automático e alerta operação (pagamento_recebido_em_revisao_manual)'
);

-- Precedência de zero POST: mesmo com envio_iniciado_em preenchido, 'nao_enviado_limite_tentativas' fica fora
update privado.pagamento_pedido_cobranca
   set estado = 'revisao_manual',
       envio_iniciado_em = timestamptz '2026-12-22 10:01:00+00',
       ultimo_motivo = 'nao_enviado_limite_tentativas'
 where cobranca_id = pg_temp.chave(7402);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7402)),
  0,
  'revisao_manual com nao_enviado_limite_tentativas fica fora mesmo com envio_iniciado_em preenchido'
);
-- Mesmo com provedor_cobranca_id preenchido, prova de zero POST prevalece na seleção e releitura
update privado.pagamento_cobranca
   set provedor_cobranca_id = 'pay_692_fantasma'
 where id = pg_temp.chave(7402);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7402)),
  0,
  'revisao_manual com nao_enviado_limite_tentativas fica fora mesmo com provedor_cobranca_id preenchido'
);

-- Seed de 694, 695, 696 e 697 ANTES do vencimento (10:00 < 10:10)
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values
  (pg_temp.chave(7104), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '204 days', now() + interval '204 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7104), pg_temp.chave(1)),
  (pg_temp.chave(7105), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '205 days', now() + interval '205 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7105), pg_temp.chave(1)),
  (pg_temp.chave(7106), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '206 days', now() + interval '206 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7106), pg_temp.chave(1)),
  (pg_temp.chave(7107), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '207 days', now() + interval '207 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7107), pg_temp.chave(1));
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(7204), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7104)
union all
select pg_temp.chave(7205), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7105)
union all
select pg_temp.chave(7206), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7106)
union all
select pg_temp.chave(7207), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7107);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values
  (pg_temp.chave(7304), pg_temp.chave(7204), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(7305), pg_temp.chave(7205), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(7306), pg_temp.chave(7206), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(7307), pg_temp.chave(7207), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values
  (pg_temp.chave(7404), pg_temp.chave(7304), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_694', timestamptz '2026-12-22 10:10:00+00'),
  (pg_temp.chave(7405), pg_temp.chave(7305), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_695', timestamptz '2026-12-22 10:10:00+00'),
  (pg_temp.chave(7406), pg_temp.chave(7306), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_696', timestamptz '2026-12-22 10:10:00+00'),
  (pg_temp.chave(7407), pg_temp.chave(7307), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_697', timestamptz '2026-12-22 10:10:00+00');
update privado.pagamento_cobranca
   set cobranca_estado = 'revisao_manual'
 where id in (pg_temp.chave(7404), pg_temp.chave(7405), pg_temp.chave(7406));

-- Avança relógio para depois do vencimento (10:15 > 10:10)
select set_config('frila.agora', '2026-12-22 10:15:00+00', true);

-- Encerramento por cancelamento/remoção confirmada (REMOVIDA) na carteira verificada com marca real
insert into pg_temp.marcas (k, m)
select case cobranca_id
         when pg_temp.chave(7404) then 'm694_rem'
         when pg_temp.chave(7405) then 'm695_div'
       end,
       consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id in (pg_temp.chave(7404), pg_temp.chave(7405));
select ok(
  (select m is not null from pg_temp.marcas where k = 'm694_rem'),
  '694 recebe marca real vigente de listar_cobrancas_para_reconciliacao'
);
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7404), 'pay_694', pg_temp.chave(7404)::text, 'wal_emissora', 'fat_694',
  'REMOVIDA', null, null, null, 'removida', null, null, null, null, false, false,
  (select m from pg_temp.marcas where k = 'm694_rem')
);
select ok(
  (select encerrada_em is not null and proxima_consulta_em is null
     from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(7404)),
  'REMOVIDA com identidade e marca reais grava encerrada_em e limpa proxima_consulta_em'
);
select set_config('frila.agora', '2026-12-22 10:25:00+00', true);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(7404)),
  0,
  'revisao_manual com REMOVIDA confirmada permanece fora da reconciliação após vencimento do lease'
);

-- RECEIVED divergente sem identidade válida preserva acompanhamento (não encerra reconciliação)
select ok(
  (select m is not null from pg_temp.marcas where k = 'm695_div'),
  '695 recebe marca real vigente de listar_cobrancas_para_reconciliacao'
);
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7405), 'pay_695', 'ref_errada_outra_cobranca', 'wal_emissora', 'fat_695',
  'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
  'instante', timestamptz '2026-12-22 10:08:00+00', null, false, false,
  (select m from pg_temp.marcas where k = 'm695_div')
);
select ok(
  (select encerrada_em is null and proxima_consulta_em is not null
     from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(7405)),
  'RECEIVED divergente sem identidade válida preserva acompanhamento (encerrada_em null e proxima_consulta_em agendada)'
);

-- Guarda D1 em erro local de emissora: não incrementa falhas_provedor global
select is(
  (select falhas_provedor from privado.pagamento_reconciliacao_estado where id),
  (
    with antes as (select coalesce(falhas_provedor, 0) as f from privado.pagamento_reconciliacao_estado where id),
         chamada as (
           select privado.aplicar_consulta_cobranca_pagamento(
             null, pg_temp.chave(7404), 'pay_694', pg_temp.chave(7404)::text, 'wal_outra', null,
             'CONSULTA_FALHOU', null, null, null, 'emissora_divergente_reconciliacao', null, null, null, null, false, false
           )
         )
    select antes.f from antes, chamada
  ),
  'erro local emissora_divergente_reconciliacao não incrementa falhas_provedor global'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'vinculo_emissora_ausente_ou_divergente'
       and detalhes->>'cobranca_id' = pg_temp.chave(7404)::text
       and detalhes->>'motivo' = 'emissora_divergente_reconciliacao'
  ),
  'erro local emissora_divergente_reconciliacao emite alerta operacional vinculo_emissora_ausente_ou_divergente'
);

-- Aviso de cobrança conhecida com D1 incompatível (flags provedor/credencial = false):
-- avança 1h para nova janela; dois disparos na mesma janela emitem apenas 1 alerta (+1),
-- mantêm retry e preservam falhas_provedor do aviso e do disjuntor global.
select set_config('frila.agora', '2026-12-22 11:25:00+00', true);
select privado.registrar_aviso_pagamento(
  'asaas', 'evt_d1_incompat_987', 'PAYMENT_RECEIVED', 'pay_7404', pg_temp.chave(7404)::text, 'RECEIVED', 13488
);
create temp table pg_temp.d1_snap (
  k text primary key,
  falhas_global integer not null,
  alertas_d1 integer not null
);
insert into pg_temp.d1_snap
select 'antes',
       (select coalesce(falhas_provedor, 0) from privado.pagamento_reconciliacao_estado where id),
       (select count(*)::int from privado.falha_execucao
         where origem = 'aplicar_avisos'
           and codigo = 'vinculo_emissora_ausente_ou_divergente'
           and detalhes->>'cobranca_id' = pg_temp.chave(7404)::text);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_d1_incompat_987'),
    pg_temp.chave(7404), 'pay_7404', pg_temp.chave(7404)::text, 'wal_outra', null,
    'CONSULTA_FALHOU', null, null, null, 'emissora_divergente_reconciliacao', null, null, null, null,
    false, false, null
  ),
  'reagendado_falha_provedor',
  'aviso com D1 incompatível (flags false) é reagendado sem descartar o aviso'
);
insert into pg_temp.d1_snap
select 'depois',
       (select coalesce(falhas_provedor, 0) from privado.pagamento_reconciliacao_estado where id),
       (select count(*)::int from privado.falha_execucao
         where origem = 'aplicar_avisos'
           and codigo = 'vinculo_emissora_ausente_ou_divergente'
           and detalhes->>'cobranca_id' = pg_temp.chave(7404)::text);
select ok(
  (select d.alertas_d1 = a.alertas_d1 + 1 and d.falhas_global = a.falhas_global
     from pg_temp.d1_snap a join pg_temp.d1_snap d on a.k = 'antes' and d.k = 'depois')
  and (select estado = 'pendente' and tentativas = 0 and falhas_provedor = 0
              and ultimo_motivo = 'emissora_divergente_reconciliacao'
         from privado.pagamento_aviso_processamento
        where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_d1_incompat_987')),
  '1º disparo D1 na janela emite alerta (+1), mantém retry e deixa falhas_provedor do aviso e global intactos'
);

-- 2º disparo na mesma janela de 1h (11:40 < 12:25): suprimido (zero alerta duplicado)
select set_config('frila.agora', '2026-12-22 11:40:00+00', true);
select privado.aplicar_consulta_cobranca_pagamento(
  (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_d1_incompat_987'),
  pg_temp.chave(7404), 'pay_7404', pg_temp.chave(7404)::text, 'wal_outra', null,
  'CONSULTA_FALHOU', null, null, null, 'emissora_divergente_reconciliacao', null, null, null, null,
  false, false, null
);
insert into pg_temp.d1_snap
select 'depois_2',
       (select coalesce(falhas_provedor, 0) from privado.pagamento_reconciliacao_estado where id),
       (select count(*)::int from privado.falha_execucao
         where origem = 'aplicar_avisos'
           and codigo = 'vinculo_emissora_ausente_ou_divergente'
           and detalhes->>'cobranca_id' = pg_temp.chave(7404)::text);
select ok(
  (select d2.alertas_d1 = d1.alertas_d1 and d2.falhas_global = d1.falhas_global
     from pg_temp.d1_snap d1 join pg_temp.d1_snap d2 on d1.k = 'depois' and d2.k = 'depois_2')
  and (select suprimidos >= 1 from privado.alerta_emitido where codigo = 'vinculo_emissora_ausente_ou_divergente')
  and (select estado = 'pendente' and tentativas = 0 and falhas_provedor = 0
         from privado.pagamento_aviso_processamento
        where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_d1_incompat_987')),
  '2º disparo D1 na mesma janela de 1h é suprimido e preserva ambos contadores falhas_provedor'
);

-- REMOVIDA com identidade inválida em aguardando_pix (697) preserva estado e IDs originais
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7407), 'pay_697', 'ref_errada', 'wal_emissora', 'fat_errada',
    'REMOVIDA', null, null, null, 'removida', null, null, null, null, false, false, null
  ),
  'identidade_divergente',
  'REMOVIDA com referência inválida retorna identidade_divergente'
);
select results_eq(
  $$select cobranca_estado, conta_emissora_id, provedor_cobranca_id, numero_fatura_provedor
      from privado.pagamento_cobranca where id = pg_temp.chave(7407)$$,
  $$values ('aguardando_pix'::text, 'wal_emissora'::text, 'pay_697'::text, null::text)$$,
  'REMOVIDA com identidade inválida preserva cobranca_estado e IDs originais em 697'
);

-- Fronteira do backoff de CONSULTA_FALHOU limitado ao horizonte de 72h em 696
select set_config(
  'frila.agora',
  ((select reserva_ate from privado.pagamento_cobranca where id = pg_temp.chave(7406)) + interval '71 hours 59 minutes')::text,
  true
);
insert into pg_temp.marcas (k, m)
select 'm696_borda', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(7406);
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7406), 'pay_696', pg_temp.chave(7406)::text, 'wal_emissora', 'fat_696',
  'CONSULTA_FALHOU', null, null, null, 'consulta_falhou', null, null, null, null, false, true,
  (select m from pg_temp.marcas where k = 'm696_borda')
);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(7406)),
  (select reserva_ate + interval '72 hours' from privado.pagamento_cobranca where id = pg_temp.chave(7406)),
  'backoff de CONSULTA_FALHOU em revisao_manual é limitado exatamente a reserva_ate + 72h'
);

-- Teto de 72h após reserva_ate encerra fixture inédita 696 (sem recebimento) com marca real vigente
select set_config('frila.agora', '2026-12-25 10:15:00+00', true);
insert into pg_temp.marcas (k, m)
select 'm696_teto', consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id = pg_temp.chave(7406);
select ok(
  (select m is not null from pg_temp.marcas where k = 'm696_teto'),
  '696 (sem recebimento) recebe marca real vigente no teto de 72h'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7406), 'pay_696', pg_temp.chave(7406)::text, 'wal_emissora', 'fat_696',
    'CONSULTA_FALHOU', null, null, null, 'consulta_falhou', null, null, null, null, false, true,
    (select m from pg_temp.marcas where k = 'm696_teto')
  ),
  'reconciliacao_encerrada_teto',
  'falha persistente em revisao_manual após reserva_ate + 72h encerra reconciliação'
);
select ok(
  (select encerrada_em is not null and proxima_consulta_em is null and consulta_marca is null
     from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(7406))
  and (select cobranca_estado = 'revisao_manual' and not recebimento_gravado
         from privado.pagamento_cobranca where id = pg_temp.chave(7406))
  and exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'reconciliacao_revisao_manual_teto_72h'
       and detalhes->>'cobranca_id' = pg_temp.chave(7406)::text
  )
  and not exists (
    select 1 from privado.listar_cobrancas_para_reconciliacao(50)
     where cobranca_id = pg_temp.chave(7406)
  ),
  'revisao_manual 696 encerrada no teto de 72h limpa marca, preserva estado sem recebimento e emite alerta'
);

-- DUPLICADA, DIVERGENTE e ESTORNO_OU_DISPUTA em revisao_manual sem recebimento (faixa inédita 7108-7410):
-- respeitam cadência exata antes do teto (inelegíveis antes da hora) e encerram no teto de 72h.
select set_config('frila.agora', '2026-12-25 10:15:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values
  (pg_temp.chave(7108), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '208 days', now() + interval '208 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7108), pg_temp.chave(1)),
  (pg_temp.chave(7109), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '209 days', now() + interval '209 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7109), pg_temp.chave(1)),
  (pg_temp.chave(7110), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   now() + interval '210 days', now() + interval '210 days 8 hours',
   'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(7110), pg_temp.chave(1));
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(7208), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7108)
union all
select pg_temp.chave(7209), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7109)
union all
select pg_temp.chave(7210), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(7110);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values
  (pg_temp.chave(7308), pg_temp.chave(7208), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(7309), pg_temp.chave(7209), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(7310), pg_temp.chave(7210), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values
  (pg_temp.chave(7408), pg_temp.chave(7308), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_7408', timestamptz '2026-12-25 10:25:00+00'),
  (pg_temp.chave(7409), pg_temp.chave(7309), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_7409', timestamptz '2026-12-25 10:25:00+00'),
  (pg_temp.chave(7410), pg_temp.chave(7310), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_7410', timestamptz '2026-12-25 10:25:00+00');
update privado.pagamento_cobranca
   set cobranca_estado = 'revisao_manual'
 where id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410));

-- Antes do teto (10:30 >= reserva_ate): captura marcas na mesma listagem
select set_config('frila.agora', '2026-12-25 10:30:00+00', true);
insert into pg_temp.marcas (k, m)
select case cobranca_id
         when pg_temp.chave(7408) then 'm7408_pre'
         when pg_temp.chave(7409) then 'm7409_pre'
         when pg_temp.chave(7410) then 'm7410_pre'
       end,
       consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410));
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7408), 'pay_7408', pg_temp.chave(7408)::text, 'wal_emissora', null,
  'DUPLICADA', null, null, null, 'duplicada_reconciliacao', null, null, null, null, false, false,
  (select m from pg_temp.marcas where k = 'm7408_pre')
);
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7409), 'pay_7409', pg_temp.chave(7409)::text, 'wal_emissora', null,
  'DIVERGENTE', null, null, null, 'splits_divergentes', null, null, null, null, false, false,
  (select m from pg_temp.marcas where k = 'm7409_pre')
);
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(7410), 'pay_7410', pg_temp.chave(7410)::text, 'wal_emissora', null,
  'ESTORNO_OU_DISPUTA', null, null, null, 'refunded', null, null, null, null, false, false,
  (select m from pg_temp.marcas where k = 'm7410_pre')
);
select ok(
  (select count(*)::int from privado.pagamento_reconciliacao
    where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
      and encerrada_em is null
      and proxima_consulta_em is not null
      and consulta_marca is null) = 3
  and (select count(*)::int from privado.pagamento_cobranca
        where id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
          and cobranca_estado = 'revisao_manual'
          and not recebimento_gravado) = 3,
  'DUPLICADA, DIVERGENTE e ESTORNO_OU_DISPUTA antes do teto seguem cadência sem encerrar nem gravar dinheiro'
);
select is(
  (select count(*)::int from privado.pagamento_reconciliacao r
     join privado.pagamento_cobranca c on c.id = r.cobranca_id
    where r.cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
      and r.proxima_consulta_em = c.reserva_ate + interval '5 minutes'),
  3,
  'DUPLICADA, DIVERGENTE e ESTORNO_OU_DISPUTA agendam exatamente reserva_ate + 5 min (etapa 0)'
);
select set_config(
  'frila.agora',
  ((select reserva_ate from privado.pagamento_cobranca where id = pg_temp.chave(7408)) + interval '4 minutes 59 seconds')::text,
  true
);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50)
    where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))),
  0,
  '7408-7410 não são elegíveis para listagem antecipada (1s antes da próxima consulta)'
);

-- No teto de 72h: encerra com marca vigente, alerta e zero nova chamada pós-encerramento
select set_config('frila.agora', '2026-12-28 10:30:00+00', true);
insert into pg_temp.marcas (k, m)
select case cobranca_id
         when pg_temp.chave(7408) then 'm7408_teto'
         when pg_temp.chave(7409) then 'm7409_teto'
         when pg_temp.chave(7410) then 'm7410_teto'
       end,
       consulta_marca
  from privado.listar_cobrancas_para_reconciliacao(50)
 where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410));
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7408), 'pay_7408', pg_temp.chave(7408)::text, 'wal_emissora', null,
    'DUPLICADA', null, null, null, 'duplicada_reconciliacao', null, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm7408_teto')
  ),
  'reconciliacao_encerrada_teto',
  'DUPLICADA no teto de 72h encerra reconciliação com marca vigente'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7409), 'pay_7409', pg_temp.chave(7409)::text, 'wal_emissora', null,
    'DIVERGENTE', null, null, null, 'splits_divergentes', null, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm7409_teto')
  ),
  'reconciliacao_encerrada_teto',
  'DIVERGENTE no teto de 72h encerra reconciliação com marca vigente'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(7410), 'pay_7410', pg_temp.chave(7410)::text, 'wal_emissora', null,
    'ESTORNO_OU_DISPUTA', null, null, null, 'refunded', null, null, null, null, false, false,
    (select m from pg_temp.marcas where k = 'm7410_teto')
  ),
  'reconciliacao_encerrada_teto',
  'ESTORNO_OU_DISPUTA no teto de 72h encerra reconciliação com marca vigente'
);
select ok(
  (select count(*)::int from privado.pagamento_reconciliacao
    where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
      and encerrada_em is not null
      and proxima_consulta_em is null
      and consulta_marca is null) = 3
  and (select count(*)::int from privado.falha_execucao
        where origem = 'aplicar_avisos'
          and codigo = 'reconciliacao_revisao_manual_teto_72h'
          and detalhes->>'cobranca_id' in (pg_temp.chave(7408)::text, pg_temp.chave(7409)::text, pg_temp.chave(7410)::text)) = 3
  and not exists (
    select 1 from privado.pagamento_intencao_estorno
     where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
  )
  and not exists (
    select 1 from privado.listar_cobrancas_para_reconciliacao(50)
     where cobranca_id in (pg_temp.chave(7408), pg_temp.chave(7409), pg_temp.chave(7410))
  ),
  '7408-7410 encerradas no teto emitem alerta, zero estorno automático e nenhuma nova chamada'
);


select * from finish();
rollback;
