-- 980_pagamento_aplicar_avisos.sql
-- PR-09b: aplicar avisos do Asaas à cobrança via consulta, agenda protegida por `recebida`,
-- prazo exato (-1 s vs +1 s), divergência, revisão tardia sem derrubar cobrança nova,
-- suspensão com cobrança recebida (só alerta), queda entre GET e gravação, desligado/religado.

begin;
select plan(70);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('98000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Casa 1 (1/4), Casa 2 (7/8), Prof A (2/3), Prof B (5/6)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 1', '+5561998000001', 'c1_980@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A', '+5561998000002', 'p2_980@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B', '+5561998000005', 'p5_980@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(7), 'contratante',  'Casa 2', '+5561998000007', 'c2_980@example.test', '1990-01-01', '2026-09-22', now());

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
  (pg_temp.chave(4), 'Casa 1 980', 'TESTE980000001', 'outro', 'Local 1', 'POINT(-47 -15)'),
  (pg_temp.chave(8), 'Casa 2 980', 'TESTE980000002', 'outro', 'Local 2', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values
  (pg_temp.chave(1), pg_temp.chave(4), 'operador'),
  (pg_temp.chave(7), pg_temp.chave(8), 'operador');

-- Vagas 11..15 na Casa 1 (dias 6..10); Vaga 16 na Casa 2 no MESMO horário da vaga 11 (dia 6)
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + ((i + 5) || ' days')::interval,
  greatest(now(), privado.agora()) + ((i + 6) || ' days')::interval,
  'Local 1', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 1', 'selecao', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 5) i;

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(16), pg_temp.chave(8), funcao_id, inicio_em, fim_em, 'Local 2', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 2', 'selecao', pg_temp.chave(16), pg_temp.chave(7)
  from public.vaga where id = pg_temp.chave(11);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 6) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into public.candidatura (posicao_id, profissional_id)
select pg_temp.chave(20 + i), pg_temp.chave(3)
  from generate_series(1, 6) i;

-- ── 1. Segurança e desligado por padrão ───────────────────────────────────────
select ok(
  not has_function_privilege('anon', 'privado.reivindicar_aviso_pagamento()', 'execute')
  and not has_function_privilege('authenticated', 'privado.reivindicar_aviso_pagamento()', 'execute')
  and has_function_privilege('service_role', 'privado.reivindicar_aviso_pagamento()', 'execute'),
  'reivindicar_aviso_pagamento restrito a service_role'
);

-- Aviso gravado enquanto desligado entra na fila, mas não é reivindicado até religar
select privado.registrar_aviso_pagamento('asaas', 'evt_guardado_1', 'PAYMENT_RECEIVED', 'pay_1', pg_temp.chave(41)::text, 'RECEIVED', 13488);
select privado.registrar_aviso_pagamento('asaas', 'evt_invalido_1', 'PAYMENT_RECEIVED', null, null, 'RECEIVED', null, null, 'cobranca_sem_id');

select is(
  (select count(*)::int from privado.pagamento_aviso_processamento where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_invalido_1')),
  0,
  'aviso com motivo_revisao não entra na fila de processamento'
);

select is(
  (select count(*)::int from privado.reivindicar_aviso_pagamento()),
  0,
  'desligado no banco: zero avisos reivindicados'
);

select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(10)),
  0,
  'desligado no banco: varredura de aviso perdido retorna 0 linhas'
);

-- Liga pagamento com taxa configurável 375 bps (valor_total = 13488, repasse = 13000)
insert into privado.pagamento_configuracao (ativo, processamento_ativo, taxa_bps, pagador_taxa)
values (true, true, 375, 'casa')
on conflict (id) do update set ativo = true, processamento_ativo = true, taxa_bps = 375, pagador_taxa = 'casa';

-- Cria cobrança 41 (pos 21, Prof A, pix_expira_em = 10:10:00)
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(31), pg_temp.chave(21), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(41), pg_temp.chave(31), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_1', timestamptz '2026-12-22 10:10:00+00');

-- Religado: reivindica o aviso guardado uma única vez
select is(
  (select recurso_id from privado.reivindicar_aviso_pagamento()),
  'pay_1',
  'religar processa aviso guardado enquanto estava desligado'
);

-- Queda entre GET e gravação: após >60 s em processando, recupera para pendente
select set_config('frila.agora', '2026-12-22 10:01:05+00', true);
select is(
  (select recurso_id from privado.reivindicar_aviso_pagamento()),
  'pay_1',
  'queda entre GET e gravação (>60 s) recupera aviso para nova tentativa'
);

-- ── 2. Gravação 1 segundo antes de pix_expira_em -> recebida; repetição é idempotente ──
select set_config('frila.agora', '2026-12-22 10:09:59+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_guardado_1'),
    pg_temp.chave(41), 'pay_1', pg_temp.chave(41)::text, 'wal_emissora', '111',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebida',
  'gravação 1 s antes de pix_expira_em com RECEIVED e valores conferidos -> recebida'
);

select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(41)),
  'recebida',
  'cobrança 41 passou para recebida'
);

select is(
  (select estado from public.posicao where id = pg_temp.chave(21)),
  'confirmada',
  'PR-09c confirma a posição/turno na mesma transação do recebimento'
);

-- Repetição do mesmo aviso já aplicado é idempotente
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_guardado_1'),
    pg_temp.chave(41), 'pay_1', pg_temp.chave(41)::text, 'wal_emissora', '111',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'ja_processado',
  'aviso já aplicado não é aplicado uma segunda vez'
);

-- ── 3. `recebida` segura a agenda (mesmo após pix_expira_em!) contra outra Casa, sem bloquear a própria posição ──
select set_config('frila.agora', '2026-12-22 10:30:00+00', true); -- bem depois de pix_expira_em!

-- 3a) Outra Casa tentando reservar Prof A no mesmo horário (vaga 16 / pos 26) -> 23P01 pela GIST!
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(36), pg_temp.chave(26), pg_temp.chave(7), pg_temp.chave(3));
select throws_ok(
  $$ insert into privado.pagamento_cobranca (cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
     values (pg_temp.chave(36), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes') $$,
  '23P01',
  null,
  'cobrança recebida bloqueia reserva de outra Casa no mesmo horário (GIST, sem depender de pix_expira_em)'
);

-- 3b) Outra Casa tentando confirmar Prof A na vaga 16 (pos 26) -> 23P01 em conferir_agenda_posicao!
select throws_ok(
  $$ update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(3), confirmado_em = privado.agora()
      where id = pg_temp.chave(26) $$,
  '23P01',
  null,
  'cobrança recebida bloqueia confirmação de outra Casa no mesmo horário (conferir_agenda_posicao)'
);

-- 3c) Outro profissional (Prof B) na MESMA posição 21 com cobrança recebida de Prof A -> 23P01!
select throws_ok(
  $$ update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(6), confirmado_em = privado.agora()
      where id = pg_temp.chave(21) $$,
  '23P01',
  null,
  'cobrança recebida bloqueia confirmação de outro profissional na mesma posição'
);

-- 3d) Própria posição 21 sendo confirmada para o MESMO profissional (Prof A) -> NÃO se bloqueia!
savepoint sp_confirma_propria;
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(3), confirmado_em = privado.agora()
 where id = pg_temp.chave(21);
select is(
  (select estado from public.posicao where id = pg_temp.chave(21)),
  'confirmada',
  'a própria posição da cobrança recebida não se bloqueia ao confirmar o mesmo profissional'
);
rollback to savepoint sp_confirma_propria;

-- 3e) Suspensão da conta com cobrança recebida: NÃO libera nem apaga nada, só alerta!
savepoint sp_susp_recebida;
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(2);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(41)),
  'recebida',
  'suspensão da conta com cobrança recebida não altera nem libera a cobrança'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'conta_alterada_com_cobranca_recebida'
       and detalhes->>'cobranca_id' = pg_temp.chave(41)::text
  ),
  'suspensão da conta com cobrança recebida grava alerta interno sem dado pessoal'
);
rollback to savepoint sp_susp_recebida;

-- ── 4. Gravação 1 segundo DEPOIS do teto da reserva (ainda aguardando_pix) -> revisao_manual + alerta ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(32), pg_temp.chave(22), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(42), pg_temp.chave(32), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_2', timestamptz '2026-12-22 10:10:00+00');

select set_config('frila.agora', '2026-12-22 10:20:01+00', true); -- 1 s depois do teto (10:20:00)!
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(42), 'pay_2', pg_temp.chave(42)::text, 'wal_emissora', '222',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_apos_prazo',
  'gravação 1 s após pix_expira_em (ainda aguardando_pix) -> revisao_manual (nunca recebida)'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(42)),
  'revisao_manual',
  'cobrança 42 ficou em revisao_manual após prazo'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos' and codigo = 'pagamento_recebido_apos_prazo'
       and detalhes->>'cobranca_id' = pg_temp.chave(42)::text
  ),
  'gravação após prazo gera alerta interno'
);

-- ── 5. Pago com cobrança já em revisao_manual: registra fato e alerta, sem avançar ──
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(42), 'pay_2', pg_temp.chave(42)::text, 'wal_emissora', '222',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebido_em_revisao_manual',
  'pago com cobrança já em revisao_manual registra fato sem avançar'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(42)),
  'revisao_manual',
  'cobrança permanece em revisao_manual'
);

-- ── 6. Aviso falso (PENDING), CONFIRMED, desconhecido, valor/split divergente, estornado ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(33), pg_temp.chave(23), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(43), pg_temp.chave(33), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_3', timestamptz '2026-12-22 10:10:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(43), 'pay_3', pg_temp.chave(43)::text, 'wal_emissora', null, 'PENDING', 13488, 'wal_prof_a', 13000),
  'nao_pago',
  'aviso falso com cobrança PENDING no provedor não muda estado'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(43), 'pay_3', pg_temp.chave(43)::text, 'wal_emissora', null, 'CONFIRMED', 13488, 'wal_prof_a', 13000),
  'aguardando_received',
  'CONFIRMED não avança para recebida'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(43), 'pay_3', pg_temp.chave(43)::text, 'wal_emissora', null, 'DESCONHECIDO', 13488, 'wal_prof_a', 13000),
  'aguardando_received',
  'status desconhecido não avança para recebida'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(43)),
  'aguardando_pix',
  'cobrança 43 segue aguardando_pix após PENDING, CONFIRMED e DESCONHECIDO'
);

-- Valor divergente -> revisao_manual + alerta
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(43), 'pay_3', pg_temp.chave(43)::text, 'wal_emissora', '333', 'RECEIVED', 99999, 'wal_prof_a', 13000),
  'revisao_manual_divergente',
  'valor divergente da cotação vai para revisao_manual'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(43)),
  'revisao_manual',
  'cobrança 43 foi para revisao_manual por valor divergente'
);

-- Split divergente -> revisao_manual
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(34), pg_temp.chave(24), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(44), pg_temp.chave(34), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_4', timestamptz '2026-12-22 10:10:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(44), 'pay_4', pg_temp.chave(44)::text, 'wal_emissora', '444', 'RECEIVED', 13488, 'wal_outra', 13000),
  'revisao_manual_divergente',
  'split com carteira divergente vai para revisao_manual'
);

-- ── 7. Pago tardio depois de `expirada` com cobrança NOVA na mesma posição ────
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(35), pg_temp.chave(25), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(45), pg_temp.chave(35), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_5_velha', timestamptz '2026-12-22 10:05:00+00');

-- Expira cobrança velha e cria cobrança nova na mesma posição 25
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(45);
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(46), pg_temp.chave(35), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_5_nova', timestamptz '2026-12-22 10:20:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(45), 'pay_5_velha', pg_temp.chave(45)::text, 'wal_emissora', '555', 'RECEIVED', 13488, 'wal_prof_a', 13000),
  'revisao_tardia',
  'pago depois de expirada vira revisao_tardia sem conflito com cobrança nova na posição'
);
select is(
  (select revisao_tardia from privado.pagamento_cobranca where id = pg_temp.chave(45)),
  true,
  'cobrança antiga marcada com revisao_tardia = true'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(46)),
  'aguardando_pix',
  'cobrança nova na mesma posição não é derrubada'
);

-- ── 8. Varredura de aviso perdido: expirada enviada, etapas 5m/30m/2h/24h/72h, falha não gasta etapa, limite e exclusões ──
select set_config('frila.agora', '2026-12-22 10:18:00+00', true); -- 2 min antes de 10:20 (dentro dos 3 min)
select is(
  (select cobranca_id from privado.listar_cobrancas_para_reconciliacao(10) where cobranca_id = pg_temp.chave(46)),
  pg_temp.chave(46),
  'varredura de aviso perdido encontra cobrança aguardando_pix enviada perto de vencer'
);

-- 8a) Cobrança 46 vence e é varrida para expirada; nova cobrança 53 entra na mesma pos 25;
--     na etapa de +5 min (10:25), 46 (expirada mas enviada!) ainda aparece na reconciliação;
--     paga com aviso perdido -> revisao_manual tardia com alerta, mantendo 53 intacta!
select set_config('frila.agora', '2026-12-22 10:25:00+00', true);
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(46);
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(53), pg_temp.chave(35), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_53_nova', timestamptz '2026-12-22 10:40:00+00');

select is(
  (select cobranca_id from privado.listar_cobrancas_para_reconciliacao(10) where cobranca_id = pg_temp.chave(46)),
  pg_temp.chave(46),
  'cobrança expirada e varrida (que chegou a ser enviada) entra na reconciliação em +5 min'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(46), 'pay_5_nova', pg_temp.chave(46)::text, 'wal_emissora', '556', 'RECEIVED', 13488, 'wal_prof_a', 13000),
  'revisao_tardia',
  'cobrança vencida e varrida paga com aviso perdido vira revisao_manual tardia'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(53)),
  'aguardando_pix',
  'cobrança nova 53 na mesma posição permanece intacta após revisão tardia da 46'
);

-- 8b) Recusada (sem provedor_cobranca_id) e nunca enviada -> ZERO consultas na reconciliação!
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values
  (pg_temp.chave(17), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   greatest(now(), privado.agora()) + interval '12 days', greatest(now(), privado.agora()) + interval '13 days', 'Local 1', 'POINT(-47 -15)',
   13000, 1, false, false, false, 'Casa 1', 'selecao', pg_temp.chave(17), pg_temp.chave(1)),
  (pg_temp.chave(18), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   greatest(now(), privado.agora()) + interval '14 days', greatest(now(), privado.agora()) + interval '15 days', 'Local 1', 'POINT(-47 -15)',
   13000, 1, false, false, false, 'Casa 1', 'selecao', pg_temp.chave(18), pg_temp.chave(1));
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(27), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(17)
union all
select pg_temp.chave(28), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(18);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values
  (pg_temp.chave(37), pg_temp.chave(27), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(38), pg_temp.chave(28), pg_temp.chave(1), pg_temp.chave(6));

-- 54: nunca enviada (sem provedor_cobranca_id, sem pedido); 55: enviada e expirada para testar etapas 5m/30m/2h/24h/72h
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(54), pg_temp.chave(37), 'asaas', 'wal_prof_a', timestamptz '2026-12-22 10:30:00+00');
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(55), pg_temp.chave(38), 'asaas', 'wal_emissora', 'wal_prof_b', 'pay_55', timestamptz '2026-12-22 10:30:00+00');
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id in (pg_temp.chave(54), pg_temp.chave(55));

select set_config('frila.agora', '2026-12-22 10:35:00+00', true); -- +5m de 10:30
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(54)),
  0,
  'cobrança nunca enviada (ou recusada vazia) gera zero consultas na reconciliação'
);

-- Consulta falha NÃO gasta a etapa 0 (+5m) de 55, e aplica espera crescente (2m, 10m, 30m, 1h):
-- simulando provedor fora por 1 h a partir de 10:35 -> apenas 4 consultas (10:35, 10:37, 10:47, 11:17; próxima só 12:17).
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'CONSULTA_FALHOU',
  null, null, null, null, null, null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55))
);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(55)),
  0,
  'após 1ª falha do provedor, cobrança aguarda 2 min (não volta imediatamente na mesma rodada)'
);
select set_config('frila.agora', '2026-12-22 10:37:00+00', true); -- +2 min -> 2ª tentativa falha -> espera 10 min
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'CONSULTA_FALHOU',
  null, null, null, null, null, null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55))
);
select set_config('frila.agora', '2026-12-22 10:47:00+00', true); -- +10 min -> 3ª tentativa falha -> espera 30 min + 1 alerta + disjuntor liga
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'CONSULTA_FALHOU',
  null, null, null, null, null, null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55))
);
select is(
  (select count(*)::int from privado.falha_execucao where origem = 'aplicar_avisos' and codigo = 'provedor_reconciliacao_indisponivel'),
  1,
  'após 3 falhas seguidas do provedor, emite exatamente 1 alerta para o episódio'
);
select set_config('frila.agora', '2026-12-22 11:17:00+00', true); -- +30 min -> 4ª falha -> espera 1 h (12:17), sem 2º alerta!
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'CONSULTA_FALHOU',
  null, null, null, null, null, null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55))
);
select is(
  (select count(*)::int from privado.falha_execucao where origem = 'aplicar_avisos' and codigo = 'provedor_reconciliacao_indisponivel'),
  1,
  '4ª falha no mesmo episódio não emite 2º alerta'
);
select is(
  (select etapa from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55)),
  0,
  '4 falhas em 1 h não gastaram a etapa 0 de reconciliação'
);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55)),
  timestamptz '2026-12-22 12:17:00+00',
  'após 4ª falha (2m, 10m, 30m), próxima consulta só em +1 h (4 consultas em 1 h simulada)'
);

-- Em 12:17, disjuntor está ativo (>=3 falhas): próxima listagem tenta apenas 1 cobrança (sonda)
select set_config('frila.agora', '2026-12-22 12:17:00+00', true);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(10)),
  1,
  'com disjuntor ativo (3+ falhas do provedor), próxima rodada reserva apenas 1 cobrança (sonda)'
);
-- Desarma disjuntor para testar reserva/queda de 60 s diretamente em 55 (sem competir com 53 pelo limite 1)
update privado.pagamento_reconciliacao_estado set falhas_provedor = 0, alerta_episodio_emitido = false where id;
do $$ begin perform 1 from privado.listar_cobrancas_para_reconciliacao(10); end $$;
-- Queda após reservar: antes de 60 s não lista de novo; após 60 s (12:18:01) libera!
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(10) where cobranca_id = pg_temp.chave(55)),
  0,
  'cobrança reservada não é entregue a outra execução dentro dos 60 s de reserva'
);
select set_config('frila.agora', '2026-12-22 12:18:01+00', true);
select is(
  (select cobranca_id from privado.listar_cobrancas_para_reconciliacao(10) where cobranca_id = pg_temp.chave(55)),
  pg_temp.chave(55),
  'queda após reservar libera a cobrança após 60 s'
);

-- Duas conclusões com a mesma etapa_esperada = 0: apenas a 1ª avança (0->1); a 2ª não pula etapa
-- e mesmo assim zera falhas_provedor (provedor respondeu com sucesso).
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'OVERDUE', null, null, null, null, 0,
  null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55))
);
update privado.pagamento_reconciliacao_estado set falhas_provedor = 2, alerta_episodio_emitido = true where id;
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'OVERDUE', null, null, null, null, 0),
  'etapa_ja_avancada',
  'segunda execução na mesma etapa_esperada não pula etapa'
);
select is(
  (select falhas_provedor from privado.pagamento_reconciliacao_estado where id),
  0,
  'mesmo quando etapa_ja_avancada, sucesso de consulta zera falhas_provedor'
);

-- Passa pelas etapas 30m (1->2) e 2h (2->3) sem pagamento; paga 3h depois -> achada na etapa de 24h!
select set_config('frila.agora', '2026-12-22 12:20:00+00', true);
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'OVERDUE', null, null, null, null, 1);
select set_config('frila.agora', '2026-12-22 12:30:00+00', true); -- +2h
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', null, 'OVERDUE', null, null, null, null, 2);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(55)),
  timestamptz '2026-12-23 10:35:00+00',
  'após 2h sem pagamento, próxima etapa é 24h após reserva_ate'
);

-- Em +24h de reserva_ate, acha o pagamento feito 3h depois -> revisao_tardia!
select set_config('frila.agora', '2026-12-23 10:35:00+00', true);
select is(
  (select cobranca_id from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(55)),
  pg_temp.chave(55),
  'cobrança paga 3h depois é listada na etapa de 24h'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(55), 'pay_55', pg_temp.chave(55)::text, 'wal_emissora', '5555', 'RECEIVED', 13488, 'wal_prof_b', 13000),
  'revisao_tardia',
  'pagamento feito 3h depois é encontrado na etapa de 24h e vira revisao_tardia'
);

-- 8c) Limite da rodada (1 por vez): 53 (venceu 10:40, +5m = 10:45) é listada e após 5 etapas (72h) encerra sem alerta
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(53);
select set_config('frila.agora', '2026-12-25 11:00:00+00', true); -- >72h depois
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(1)),
  1,
  'limite da rodada devolve 1 cobrança mais atrasada por vez sem esquecer as demais'
);
-- Consome as 5 etapas de 53 sem pagamento -> encerra sem alerta
select privado.aplicar_consulta_cobranca_pagamento(
  null, pg_temp.chave(53), 'pay_53_nova', pg_temp.chave(53)::text, 'wal_emissora', null, 'OVERDUE',
  null, null, null, null, null, null, null, null, false, false,
  (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(53))
);
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(53), 'pay_53_nova', pg_temp.chave(53)::text, 'wal_emissora', null, 'OVERDUE');
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(53), 'pay_53_nova', pg_temp.chave(53)::text, 'wal_emissora', null, 'OVERDUE');
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(53), 'pay_53_nova', pg_temp.chave(53)::text, 'wal_emissora', null, 'OVERDUE');
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(53), 'pay_53_nova', pg_temp.chave(53)::text, 'wal_emissora', null, 'OVERDUE'),
  'reconciliacao_encerrada',
  'após 72h sem pagamento, reconciliação encerra sem alerta'
);

-- 8d) RECEIVED divergente achado pela NOSSA referência externa grava emissora/provedor_cobranca_id quando vazio (nunca sobrescreve)
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(56), pg_temp.chave(37), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(56), 'pay_56_div', pg_temp.chave(56)::text, 'wal_emissora', '5656', 'RECEIVED', 77777, 'wal_prof_a', 13000);
select is(
  (select provedor_cobranca_id from privado.pagamento_cobranca where id = pg_temp.chave(56)),
  'pay_56_div',
  'RECEIVED divergente achado pela nossa referência grava provedor_cobranca_id quando estava vazio'
);
select is(
  (select conta_emissora_id from privado.pagamento_cobranca where id = pg_temp.chave(56)),
  'wal_emissora',
  'RECEIVED divergente achado pela nossa referência grava conta_emissora_id quando estava vazia'
);

-- ── 9. Aviso sem par local: nunca cria cobrança; 5 tentativas -> falhou + alerta ──
select privado.registrar_aviso_pagamento('asaas', 'evt_sem_par', 'PAYMENT_RECEIVED', 'pay_inexistente', 'ref_inexistente', 'RECEIVED', 13488);
do $$
declare
  v_aid bigint := (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_sem_par');
  i int;
begin
  for i in 1..5 loop
    perform privado.aplicar_consulta_cobranca_pagamento(v_aid, null, 'pay_inexistente', 'ref_inexistente', 'wal_emissora', null, 'RECEIVED', 13488, 'wal_prof_a', 13000);
  end loop;
end $$;

select is(
  (select estado from privado.pagamento_aviso_processamento where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_sem_par')),
  'falhou',
  'aviso sem par falha após 5 tentativas'
);
select ok(
  exists (select 1 from privado.falha_execucao where origem = 'aplicar_avisos' and codigo = 'aviso_sem_cobranca'),
  'aviso sem par emite alerta interno após esgotar tentativas'
);
select is(
  (select count(*)::int from privado.pagamento_cobranca where provedor_cobranca_id = 'pay_inexistente'),
  0,
  'aviso sem par nunca cria cobrança'
);

-- ── 10. CONFIRMED na conferência (p_aviso_id nulo): antes do prazo reagenda +5m; depois avança 5 etapas com 1 alerta/etapa e encerra ──
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(57), pg_temp.chave(35), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_57_conf', timestamptz '2026-12-25 12:00:00+00');

-- Antes do prazo (11:58): reagenda para pix_expira_em + 5 min (12:05) sem alerta
select set_config('frila.agora', '2026-12-25 11:58:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 0),
  'aguardando_received',
  'CONFIRMED na conferência antes do prazo devolve aguardando_received'
);
select is(
  (select proxima_consulta_em from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(57)),
  timestamptz '2026-12-25 12:05:00+00',
  'CONFIRMED na conferência antes do prazo reagenda para pix_expira_em + 5 min'
);

-- Depois do prazo (já solta): passa pelas 5 etapas (0->5), com 2 execuções na etapa 0 avançando só uma vez (1 alerta por etapa = 5 alertas no total)
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(57);
select set_config('frila.agora', '2026-12-25 12:05:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 0),
  'alerta_apos_prazo',
  'CONFIRMED após prazo na etapa 0 alerta e avança etapa'
);
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 0),
  'etapa_ja_avancada',
  'segunda execução de CONFIRMED na mesma etapa 0 não pula etapa nem duplica alerta'
);
do $$
begin
  perform privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 1);
  perform privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 2);
  perform privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 3);
end $$;
select is(
  privado.aplicar_consulta_cobranca_pagamento(null, pg_temp.chave(57), 'pay_57_conf', pg_temp.chave(57)::text, 'wal_emissora', null, 'CONFIRMED', null, null, null, null, 4),
  'reconciliacao_encerrada_alerta',
  'CONFIRMED na última etapa (72h) encerra a reconciliação com alerta'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos'
      and codigo = 'status_nao_recebido_apos_prazo'
      and detalhes->>'cobranca_id' = pg_temp.chave(57)::text),
  5,
  'CONFIRMED por todas as 5 etapas emite exatamente 1 alerta por etapa (5 no total)'
);
select is(
  (select cobranca_estado from privado.pagamento_cobranca where id = pg_temp.chave(57)),
  'expirada',
  'CONFIRMED nunca promove cobrança para recebida'
);

-- ── 11. Defesa contra mutação das restrições de 20261222170000 ────────────────
select throws_ok(
  $$ update privado.pagamento_aviso_processamento set estado = 'invalido'
      where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_sem_par') $$,
  '23514',
  'new row for relation "pagamento_aviso_processamento" violates check constraint "pagamento_aviso_proc_estado_valido"',
  'check pagamento_aviso_proc_estado_valido recusa estado inválido'
);
select throws_ok(
  $$ update privado.pagamento_aviso_processamento set tentativas = 6
      where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_sem_par') $$,
  '23514',
  'new row for relation "pagamento_aviso_processamento" violates check constraint "pagamento_aviso_proc_tentativas_validas"',
  'check pagamento_aviso_proc_tentativas_validas recusa tentativas fora de 0..5'
);
select throws_ok(
  $$ update privado.pagamento_aviso_processamento set ultimo_motivo = 'Motivo Inválido!'
      where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_sem_par') $$,
  '23514',
  'new row for relation "pagamento_aviso_processamento" violates check constraint "pagamento_aviso_proc_motivo_valido"',
  'check pagamento_aviso_proc_motivo_valido recusa motivo não sanitizado'
);
select throws_ok(
  $$ update privado.pagamento_reconciliacao set etapa = 6 where cobranca_id = pg_temp.chave(57) $$,
  '23514',
  'new row for relation "pagamento_reconciliacao" violates check constraint "pagamento_reconciliacao_etapa_valida"',
  'check pagamento_reconciliacao_etapa_valida recusa etapa fora de 0..5'
);
select throws_ok(
  $$ update privado.pagamento_reconciliacao set falhas_seguidas = -1 where cobranca_id = pg_temp.chave(57) $$,
  '23514',
  'new row for relation "pagamento_reconciliacao" violates check constraint "pagamento_reconciliacao_falhas_validas"',
  'check pagamento_reconciliacao_falhas_validas recusa falhas_seguidas negativa'
);
select throws_ok(
  $$ insert into privado.pagamento_reconciliacao_estado (id) values (false) $$,
  '23514',
  'new row for relation "pagamento_reconciliacao_estado" violates check constraint "pagamento_rec_estado_unico"',
  'check pagamento_rec_estado_unico garante linha única (id = true)'
);
select throws_ok(
  $$ update privado.pagamento_reconciliacao_estado set falhas_provedor = -1 where id $$,
  '23514',
  'new row for relation "pagamento_reconciliacao_estado" violates check constraint "pagamento_reconciliacao_estado_falhas_provedor_check"',
  'check pagamento_reconciliacao_estado_falhas_provedor_check recusa falhas_provedor negativa'
);

select * from finish();
rollback;
