-- 985_pagamento_recebimento_e_interruptores.sql
-- PR-09d: gravar o recebimento (C3) e separar os dois interruptores (C6).
-- Cobre: dois interruptores nascendo desligados, geração desligada sem parar avisos/conferência,
-- processamento desligado mantendo avisos guardados, recusa de credencial (401/403) parando envios
-- com alerta sem perder avisos, recebimento em campos separados (instante, só data, ausente),
-- imutabilidade após gravado, gravação em revisao_manual (prévia, tardia, pós-prazo, divergente),
-- validação de parâmetros, privilégios e cobertura de mutação das constraints novas.

begin;
select plan(84);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('98500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Casa 1 (1/4), Prof A (2/3)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 1 985', '+5561998500001', 'c1_985@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A 985', '+5561998500002', 'p2_985@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.chave(3), (select id from public.funcao where ativo limit 1)
on conflict do nothing;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 1 985', 'TESTE985000001', 'outro', 'Local 1', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

-- 12 vagas em dias distintos para testar todos os cenários sem conflito de agenda
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Local 1', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 15) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 15) i
  join public.vaga on id = pg_temp.chave(10 + i);

-- ── 1. Privilégios da nova assinatura de aplicar_consulta_cobranca_pagamento ──
select ok(
  not has_function_privilege(
    'anon',
    'privado.aplicar_consulta_cobranca_pagamento(bigint,uuid,text,text,text,text,text,bigint,text,bigint,text,integer,text,timestamptz,date,boolean,boolean,uuid)',
    'execute'
  )
  and not has_function_privilege(
    'authenticated',
    'privado.aplicar_consulta_cobranca_pagamento(bigint,uuid,text,text,text,text,text,bigint,text,bigint,text,integer,text,timestamptz,date,boolean,boolean,uuid)',
    'execute'
  )
  and has_function_privilege(
    'service_role',
    'privado.aplicar_consulta_cobranca_pagamento(bigint,uuid,text,text,text,text,text,bigint,text,bigint,text,integer,text,timestamptz,date,boolean,boolean,uuid)',
    'execute'
  ),
  'nova assinatura de aplicar_consulta_cobranca_pagamento restrita a service_role'
);

-- ── 2. Dois interruptores nascem desligados ───────────────────────────────────
delete from privado.pagamento_configuracao;
insert into privado.pagamento_configuracao (taxa_bps, pagador_taxa)
values (375, 'casa');

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  'interruptor de geração (ativo) nasce desligado'
);

select is(
  (select processamento_ativo from privado.pagamento_configuracao where id),
  false,
  'interruptor de processamento (processamento_ativo) nasce desligado'
);

select throws_ok(
  $$insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
    values (pg_temp.chave(31), pg_temp.chave(21), pg_temp.chave(1), pg_temp.chave(3))$$,
  'PGRST',
  null,
  'geração desligada impede criar cotação'
);

-- Liga ambos para criar cobranças de teste (41..55, cotacoes 31..45)
update privado.pagamento_configuracao set ativo = true, processamento_ativo = true where id;

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
select pg_temp.chave(30 + i), pg_temp.chave(20 + i), pg_temp.chave(1), pg_temp.chave(3)
from generate_series(1, 15) i;

insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
select pg_temp.chave(40 + i), pg_temp.chave(30 + i), 'asaas', 'wal_emissora', 'wal_prof_a',
       'pay_985_' || i, timestamptz '2026-12-22 10:10:00+00'
from generate_series(1, 15) i;

-- ── 3. Desligar geração (ativo=false) NÃO para leitura de avisos nem conferência ──
select privado.registrar_aviso_pagamento('asaas', 'evt_985_1', 'PAYMENT_RECEIVED', 'pay_985_1', pg_temp.chave(41)::text, 'RECEIVED', 13488);

update privado.pagamento_configuracao set ativo = false, processamento_ativo = true where id;

select throws_ok(
  $$select privado.registrar_pedido_cobranca(pg_temp.chave(42), 'cus_1', 'wal_prof_a', date '2026-12-25')$$,
  'PGRST',
  null,
  'com ativo=false, registrar_pedido_cobranca é bloqueado'
);

select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1, 'wal_emissora')),
  0,
  'com ativo=false, reivindicar_pedidos_cobranca não libera envio'
);

select is(
  (select recurso_id from privado.reivindicar_aviso_pagamento()),
  'pay_985_1',
  'com ativo=false e processamento_ativo=true, leitura de avisos continua funcionando'
);

-- Em 10:08:00 (2 min antes do vencimento 10:10:00), conferência lista cobranças mesmo com ativo=false.
-- Antes, conclui o aviso evt_985_1 (que estava em processando em 10:00:00) para não ser recuperado após 60 s.
update privado.pagamento_aviso_processamento
   set estado = 'pendente', proxima_tentativa_em = timestamptz '2026-12-22 10:09:00+00'
 where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_1');

select set_config('frila.agora', '2026-12-22 10:08:00+00', true);
select ok(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(5)) >= 1,
  'com ativo=false e processamento_ativo=true, conferência (reconciliação) continua funcionando'
);

-- ── 4. Desligar processamento para leitura/conferência, mas avisos continuam guardados ──
update privado.pagamento_configuracao set ativo = true, processamento_ativo = false where id;

select is(
  privado.registrar_aviso_pagamento('asaas', 'evt_985_guardado', 'PAYMENT_RECEIVED', 'pay_985_2', pg_temp.chave(42)::text, 'RECEIVED', 13488),
  true,
  'com processamento_ativo=false, webhook continua guardando aviso recebido'
);

select is(
  (select count(*)::int from privado.pagamento_aviso_processamento
    where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_guardado')
      and estado = 'pendente'),
  1,
  'aviso guardado enquanto processamento_ativo=false permanece pendente na fila'
);

select is(
  (select count(*)::int from privado.reivindicar_aviso_pagamento()),
  0,
  'com processamento_ativo=false, reivindicar_aviso_pagamento retorna 0'
);

select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(5)),
  0,
  'com processamento_ativo=false, listar_cobrancas_para_reconciliacao retorna 0'
);

-- Religar processamento_ativo retoma o aviso guardado
update privado.pagamento_configuracao set processamento_ativo = true where id;
select is(
  (select recurso_id from privado.reivindicar_aviso_pagamento()),
  'pay_985_2',
  'religar processamento_ativo reivindica o aviso guardado'
);

-- ── 5. Recusa de credencial (401/403) para envios (ativo=false), avisa e mantém aviso guardado ──
select privado.registrar_aviso_pagamento('asaas', 'evt_985_cred_sem_par', 'PAYMENT_RECEIVED', 'pay_desconhecido_401', null, 'RECEIVED', 13488);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_guardado' limit 1),
    pg_temp.chave(42), 'pay_985_2', pg_temp.chave(42)::text, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'credencial_recusada', null,
    null, null, null, true, false,
    (select consulta_marca from privado.pagamento_reconciliacao where cobranca_id = pg_temp.chave(42))
  ),
  'reagendado_falha_provedor',
  '401/403 em consulta com aviso real reagenda sem perder o aviso'
);

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  '401/403 desliga geração/envios (ativo=false)'
);

select is(
  (select processamento_ativo from privado.pagamento_configuracao where id),
  true,
  '401/403 não apaga o estado independente de processamento_ativo'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'credencial_provedor_recusada'
       and detalhes->>'cobranca_id' = pg_temp.chave(42)::text
  ),
  '401/403 emite alerta operacional credencial_provedor_recusada'
);

-- Também desliga ativo=false e reagenda aviso sem gastar tentativas mesmo quando sem par local (v_cob_id is null)
update privado.pagamento_configuracao set ativo = true where id;
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_cred_sem_par'),
    null, 'pay_desconhecido_401', null, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'credencial_recusada', null,
    null, null, null, true, true
  ),
  'reagendado_falha_provedor',
  '401/403 em aviso sem par local reagenda por falha de provedor sem gastar tentativa'
);

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  '401/403 em aviso sem par local também para envios (ativo=false)'
);

select is(
  (select estado from privado.pagamento_aviso_processamento
    where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_cred_sem_par')),
  'pendente',
  'aviso permanece guardado e pendente na fila após 401/403'
);

-- ── 6. Gravar o recebimento: instante, só data e ausente (em campos separados) ──
-- 6a) Com instante exato do provedor (diferente de privado.agora())
select set_config('frila.agora', '2026-12-22 10:09:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_1'),
    pg_temp.chave(41), 'pay_985_1', pg_temp.chave(41)::text, 'wal_emissora', 'fat_1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:05:12+00', null, false
  ),
  'recebida',
  'RECEIVED com instante grava cobrança 41 como recebida'
);

select results_eq(
  $$select recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao,
           recebimento_provedor_em, recebimento_provedor_data, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(41)$$,
  $$values (true, 13488::bigint, 'instante'::text,
            timestamptz '2026-12-22 10:05:12+00', null::date, timestamptz '2026-12-22 10:09:00+00')$$,
  'recebimento com instante grava flag, valor, hora do provedor e hora em que soubemos em campos separados'
);

-- 6b) Só com data (nunca inventa hora!)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_guardado'),
    pg_temp.chave(42), 'pay_985_2', pg_temp.chave(42)::text, 'wal_emissora', 'fat_2',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-22', false
  ),
  'recebida',
  'RECEIVED só com data grava cobrança 42 como recebida'
);

select results_eq(
  $$select recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao,
           recebimento_provedor_em, recebimento_provedor_data, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(42)$$,
  $$values (true, 13488::bigint, 'so_data'::text,
            null::timestamptz, date '2026-12-22', timestamptz '2026-12-22 10:09:00+00')$$,
  'recebimento só com data mantém recebimento_provedor_em nulo (nunca inventa hora)'
);

-- 6c) Hora do provedor ausente (parâmetros omitidos -> explícito como ausente)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(43), 'pay_985_3', pg_temp.chave(43)::text, 'wal_emissora', 'fat_3',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebida',
  'RECEIVED sem hora do provedor grava cobrança 43 como recebida'
);

select results_eq(
  $$select recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao,
           recebimento_provedor_em, recebimento_provedor_data, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(43)$$,
  $$values (true, 13488::bigint, 'ausente'::text,
            null::timestamptz, null::date, timestamptz '2026-12-22 10:09:00+00')$$,
  'hora do provedor ausente fica explícita como ausente, com em/data nulos'
);

-- ── 7. Imutabilidade depois de gravada ────────────────────────────────────────
-- 7a) Novo RECEIVED mais tarde com outra hora NÃO altera nenhum campo de recebimento
select set_config('frila.agora', '2026-12-22 11:30:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(41), 'pay_985_1', pg_temp.chave(41)::text, 'wal_emissora', 'fat_1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-23', false
  ),
  'ja_recebida',
  'segundo RECEIVED em cobrança já recebida retorna ja_recebida'
);

select results_eq(
  $$select recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao,
           recebimento_provedor_em, recebimento_provedor_data, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(41)$$,
  $$values (true, 13488::bigint, 'instante'::text,
            timestamptz '2026-12-22 10:05:12+00', null::date, timestamptz '2026-12-22 10:09:00+00')$$,
  'segundo RECEIVED não sobrescreve nenhum campo do recebimento já gravado'
);

-- 7b) UPDATE direto em cada um dos 6 campos após recebimento_gravado=true é recusado pelo trigger
select throws_ok(
  $$update privado.pagamento_cobranca set recebimento_gravado = false,
           recebimento_valor_centavos = null, recebimento_provedor_precisao = null,
           recebimento_provedor_em = null, recebimento_provedor_data = null,
           recebimento_conhecido_em = null
     where id = pg_temp.chave(41)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite desmarcar recebimento_gravado depois de gravado'
);

select throws_ok(
  $$update privado.pagamento_cobranca set recebimento_valor_centavos = 13500 where id = pg_temp.chave(41)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite alterar recebimento_valor_centavos depois de gravado'
);

select throws_ok(
  $$update privado.pagamento_cobranca
       set recebimento_provedor_precisao = 'ausente', recebimento_provedor_em = null
     where id = pg_temp.chave(41)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite alterar recebimento_provedor_precisao depois de gravado'
);

select throws_ok(
  $$update privado.pagamento_cobranca
       set recebimento_provedor_em = timestamptz '2026-12-22 10:06:00+00'
     where id = pg_temp.chave(41)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite alterar recebimento_provedor_em depois de gravado'
);

select throws_ok(
  $$update privado.pagamento_cobranca
       set recebimento_provedor_data = date '2026-12-23'
     where id = pg_temp.chave(42)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite alterar recebimento_provedor_data depois de gravado'
);

select throws_ok(
  $$update privado.pagamento_cobranca
       set recebimento_conhecido_em = timestamptz '2026-12-22 12:00:00+00'
     where id = pg_temp.chave(41)$$,
  '23514', 'mudança de cobrança inválida',
  'não permite alterar recebimento_conhecido_em depois de gravado'
);

-- ── 8. Vale também para cobrança em revisao_manual (todos os caminhos) ────────
-- 8a) Já em revisao_manual antes do RECEIVED (ex.: suspensão de conta)
update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual' where id = pg_temp.chave(44);
select set_config('frila.agora', '2026-12-22 10:15:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(44), 'pay_985_4', pg_temp.chave(44)::text, 'wal_emissora', 'fat_4',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:04:00+00', null, false
  ),
  'recebido_em_revisao_manual',
  'RECEIVED em cobrança já em revisao_manual retorna recebido_em_revisao_manual'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos,
           recebimento_provedor_precisao, recebimento_provedor_em, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(44)$$,
  $$values ('revisao_manual'::text, true, 13488::bigint,
            'instante'::text, timestamptz '2026-12-22 10:04:00+00', timestamptz '2026-12-22 10:15:00+00')$$,
  'cobrança já em revisao_manual grava recebimento completo sem mudar de estado'
);

-- 8b) Expirada que recebe Pix tardio -> revisao_manual (revisao_tardia=true) COM recebimento gravado
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(45);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(45), 'pay_985_5', pg_temp.chave(45)::text, 'wal_emissora', 'fat_5',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-22', false
  ),
  'revisao_tardia',
  'RECEIVED após expirada retorna revisao_tardia'
);

select results_eq(
  $$select cobranca_estado, revisao_tardia, recebimento_gravado, recebimento_valor_centavos,
           recebimento_provedor_precisao, recebimento_provedor_data, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(45)$$,
  $$values ('revisao_manual'::text, true, true, 13488::bigint,
            'so_data'::text, date '2026-12-22', timestamptz '2026-12-22 10:15:00+00')$$,
  'revisão tardia grava recebimento completo'
);

-- 8c) Aguardando Pix após pix_expira_em -> revisao_manual COM recebimento gravado
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(46), 'pay_985_6', pg_temp.chave(46)::text, 'wal_emissora', 'fat_6',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'ausente', null, null, false
  ),
  'revisao_apos_prazo',
  'RECEIVED após pix_expira_em retorna revisao_apos_prazo'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos,
           recebimento_provedor_precisao, recebimento_conhecido_em
      from privado.pagamento_cobranca where id = pg_temp.chave(46)$$,
  $$values ('revisao_manual'::text, true, 13488::bigint,
            'ausente'::text, timestamptz '2026-12-22 10:15:00+00')$$,
  'revisão pós-prazo grava recebimento completo'
);

-- 8d) Divergente no valor (10000 != 13488) mas com identidade conferida -> revisao_manual COM valor real pago
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(47), 'pay_985_7', pg_temp.chave(47)::text, 'wal_emissora', 'fat_7',
    'RECEIVED', 10000, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:07:00+00', null, false
  ),
  'revisao_manual_divergente',
  'RECEIVED divergente no valor retorna revisao_manual_divergente'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao
      from privado.pagamento_cobranca where id = pg_temp.chave(47)$$,
  $$values ('revisao_manual'::text, true, 10000::bigint, 'instante'::text)$$,
  'divergente com identidade conferida grava o valor efetivamente recebido (10000)'
);

-- 8e) Divergente na referência externa (outra cobrança) -> revisao_manual SEM gravar recebimento
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(48), 'pay_985_8', 'ref_de_outra_cobranca', 'wal_emissora', 'fat_8',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:07:00+00', null, false
  ),
  'revisao_manual_divergente',
  'RECEIVED com referência de outra cobrança vai para revisao_manual_divergente'
);

select is(
  (select recebimento_gravado from privado.pagamento_cobranca where id = pg_temp.chave(48)),
  false,
  'divergente com referência externa de outra cobrança NÃO grava recebimento'
);

-- 8f) Status diferente de RECEIVED (ex.: CONFIRMED) nunca grava recebimento
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
    'CONFIRMED', 13488, 'wal_prof_a', 13000, 'confirmed', null,
    'instante', timestamptz '2026-12-22 10:07:00+00', null, false
  ),
  'alerta_apos_prazo',
  'CONFIRMED não vira recebida'
);

select is(
  (select recebimento_gravado from privado.pagamento_cobranca where id = pg_temp.chave(49)),
  false,
  'CONFIRMED nunca marca recebimento_gravado=true'
);

-- ── 9. Validação de parâmetros de hora do provedor em aplicar_consulta ────────
select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      'instante', null, null, false)$$,
  'PGRST', null,
  'precisão instante sem recebimento_provedor_em é recusada (422)'
);

select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      'so_data', null, null, false)$$,
  'PGRST', null,
  'precisão so_data sem recebimento_provedor_data é recusada (422)'
);

select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      'ausente', timestamptz '2026-12-22 10:00:00+00', null, false)$$,
  'PGRST', null,
  'precisão ausente com recebimento_provedor_em preenchido é recusada (422)'
);

select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      null, null, date '2026-12-22', false)$$,
  'PGRST', null,
  'precisão nula com recebimento_provedor_data preenchida é recusada (422)'
);

select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      'inventado', null, null, false)$$,
  'PGRST', null,
  'precisão fora da lista fechada é recusada (422)'
);

select throws_ok(
  $$select privado.aplicar_consulta_cobranca_pagamento(
      null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
      'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
      'instante', timestamptz 'infinity', null, false)$$,
  'PGRST', null,
  'instante infinito é recusado (422)'
);

-- ── 10. Cobertura de mutação das constraints novas (conferindo nome da regra) ─
-- 10a) pagamento_recebimento_estado_valido: aguardando_pix não pode ter recebimento_gravado=true
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set recebimento_gravado = true,
           recebimento_valor_centavos = 13488,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = timestamptz '2026-12-22 10:15:00+00'
     where id = pg_temp.chave(50);
    raise exception 'esperava violação de pagamento_recebimento_estado_valido';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_recebimento_estado_valido' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_recebimento_estado_valido impede recebimento_gravado em aguardando_pix');

-- 10b) pagamento_recebimento_campos_validos: valor <= 0 com recebimento_gravado=true
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           recebimento_gravado = true,
           recebimento_valor_centavos = 0,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = timestamptz '2026-12-22 10:15:00+00'
     where id = pg_temp.chave(50);
    raise exception 'esperava violação de pagamento_recebimento_campos_validos';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_recebimento_campos_validos' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_recebimento_campos_validos exige valor > 0 quando recebimento_gravado=true');

-- 10c) pagamento_recebimento_campos_validos: so_data com recebimento_provedor_em preenchido
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           recebimento_gravado = true,
           recebimento_valor_centavos = 13488,
           recebimento_provedor_precisao = 'so_data',
           recebimento_provedor_em = timestamptz '2026-12-22 00:00:00+00',
           recebimento_provedor_data = date '2026-12-22',
           recebimento_conhecido_em = timestamptz '2026-12-22 10:15:00+00'
     where id = pg_temp.chave(50);
    raise exception 'esperava violação de pagamento_recebimento_campos_validos';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_recebimento_campos_validos' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_recebimento_campos_validos impede misturar so_data com recebimento_provedor_em');

-- 10d) pagamento_recebimento_campos_validos: recebimento_gravado=false não pode ter campos preenchidos
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set recebimento_valor_centavos = 13488
     where id = pg_temp.chave(50);
    raise exception 'esperava violação de pagamento_recebimento_campos_validos';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_recebimento_campos_validos' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_recebimento_campos_validos impede valor preenchido com recebimento_gravado=false');

-- 10e) pagamento_recebimento_campos_validos: recebimento_conhecido_em obrigatório quando gravado
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           recebimento_gravado = true,
           recebimento_valor_centavos = 13488,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = null
     where id = pg_temp.chave(50);
    raise exception 'esperava violação de pagamento_recebimento_campos_validos';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_recebimento_campos_validos' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_recebimento_campos_validos exige recebimento_conhecido_em quando gravado');

-- ── 11. Revisão manual divergente em cobrança já em revisao_manual também grava recebimento ──
-- Cobrança 48 está em revisao_manual sem recebimento gravado; se chegar RECEIVED com identidade certa e valor diferente, grava!
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(48), 'pay_985_8', pg_temp.chave(48)::text, 'wal_emissora', 'fat_8',
    'RECEIVED', 9500, 'wal_prof_a', 13000, 'received', null,
    'so_data', null, date '2026-12-22', false
  ),
  'revisao_manual_divergente',
  'RECEIVED divergente em cobrança já em revisao_manual retorna revisao_manual_divergente'
);

select results_eq(
  $$select recebimento_gravado, recebimento_valor_centavos, recebimento_provedor_precisao, recebimento_provedor_data
      from privado.pagamento_cobranca where id = pg_temp.chave(48)$$,
  $$values (true, 9500::bigint, 'so_data'::text, date '2026-12-22')$$,
  'cobrança já em revisao_manual grava recebimento mesmo com valor divergente quando a identidade bate'
);

-- ── 12. 401/403 via reconciliação (p_aviso_id nulo) também desliga ativo e alerta ──
update privado.pagamento_configuracao set ativo = true where id;
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', null,
    'CONSULTA_FALHOU', null, null, null, 'credencial_recusada', 0,
    null, null, null, true
  ),
  'consulta_falhou',
  '401/403 via reconciliação retorna consulta_falhou'
);

select is(
  (select ativo from privado.pagamento_configuracao where id),
  false,
  '401/403 via reconciliação também desliga geração/envios (ativo=false)'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'credencial_provedor_recusada'
       and detalhes->>'cobranca_id' = pg_temp.chave(49)::text
  ),
  '401/403 via reconciliação emite alerta credencial_provedor_recusada'
);

-- ── 13. Proteção do Prumo: CONFIRMED com p_etapa_esperada nula após conferência encerrada não gera alerta novo ──
-- Encerra a reconciliação da cobrança 49 (etapa 5, encerrada_em preenchido)
update privado.pagamento_reconciliacao
   set etapa = 5,
       proxima_consulta_em = null,
       encerrada_em = timestamptz '2026-12-25 10:15:00+00',
       atualizado_em = timestamptz '2026-12-25 10:15:00+00'
 where cobranca_id = pg_temp.chave(49);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(49), 'pay_985_9', pg_temp.chave(49)::text, 'wal_emissora', 'fat_9',
    'CONFIRMED', 13488, 'wal_prof_a', 13000, 'confirmed', null
  ),
  'reconciliacao_ja_encerrada',
  'CONFIRMED com p_etapa_esperada nula após conferência encerrada retorna reconciliacao_ja_encerrada'
);

select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos'
      and codigo = 'status_nao_recebido_apos_prazo'
      and detalhes->>'cobranca_id' = pg_temp.chave(49)::text),
  1,
  'CONFIRMED com p_etapa_esperada nula após conferência encerrada não gera alerta novo (mantém apenas o 1 anterior)'
);

-- ── 14. Correção 1 (Lupa): RECEIVED com split vazio (0 ou 2+ splits no TS) grava recebimento e vai a revisao_manual ──
select set_config('frila.agora', '2026-12-22 10:08:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(51), 'pay_985_11', pg_temp.chave(51)::text, 'wal_emissora', 'fat_11',
    'RECEIVED', 13488, null, null, 'splits_divergentes', null,
    'so_data', null, date '2026-12-22', false, false
  ),
  'revisao_manual_divergente',
  'RECEIVED com split nulo (0 ou 2+ splits) vai para revisao_manual_divergente'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos,
           recebimento_provedor_precisao, recebimento_provedor_data
      from privado.pagamento_cobranca where id = pg_temp.chave(51)$$,
  $$values ('revisao_manual'::text, true, 13488::bigint, 'so_data'::text, date '2026-12-22')$$,
  'RECEIVED com split estranho (0 ou 2+ splits) SEMPRE grava o recebimento para permitir estorno'
);

-- ── 15. Correção 2 (Lupa): 10 falhas seguidas do provedor NÃO gastam tentativas e depois sucesso aplica o aviso ──
-- Zera o estado global de episódio para medir exatamente 1 alerta neste episódio
update privado.pagamento_reconciliacao_estado set falhas_provedor = 0, alerta_episodio_emitido = false where id;
delete from privado.falha_execucao where origem = 'aplicar_avisos' and codigo = 'provedor_reconciliacao_indisponivel';

select privado.registrar_aviso_pagamento('asaas', 'evt_985_10falhas', 'PAYMENT_RECEIVED', 'pay_985_12', pg_temp.chave(52)::text, 'RECEIVED', 13488);

do $$
declare
  v_aviso_id bigint;
  v_i integer;
  v_res text;
  v_t timestamptz := timestamptz '2026-12-22 10:01:00+00';
begin
  select id into strict v_aviso_id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas';
  for v_i in 1..10 loop
    perform set_config('frila.agora', v_t::text, true);
    v_res := privado.aplicar_consulta_cobranca_pagamento(
      v_aviso_id, pg_temp.chave(52), 'pay_985_12', pg_temp.chave(52)::text, 'wal_emissora', null,
      'CONSULTA_FALHOU', null, null, null, 'http_503', null,
      null, null, null, false, true
    );
    if v_res <> 'reagendado_falha_provedor' then
      raise exception 'esperava reagendado_falha_provedor na iteracao %, veio %', v_i, v_res;
    end if;
    -- Avança o relógio além da espera (até 1 h)
    v_t := v_t + interval '1 hour';
  end loop;
end $$;

select results_eq(
  $$select estado, tentativas, falhas_provedor
      from privado.pagamento_aviso_processamento
     where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas')$$,
  $$values ('pendente'::text, 0::int, 10::int)$$,
  'após 10 falhas seguidas do provedor, aviso segue pendente com tentativas=0 e falhas_provedor=10'
);

-- Confere teto de espera de 1 h na 10ª falha (t_10 = 10:01 + 9h = 19:01; próxima = 20:01)
select is(
  (select proxima_tentativa_em from privado.pagamento_aviso_processamento
    where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas')),
  timestamptz '2026-12-22 20:01:00+00',
  'espera por falha do provedor no aviso cresce até o teto de 1 h'
);

-- Exatamente 1 alerta por episódio durante as 10 falhas seguidas
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos' and codigo = 'provedor_reconciliacao_indisponivel'),
  1,
  '10 falhas seguidas do provedor emitem exatamente 1 alerta para o episódio'
);

-- Agora na 11ª chamada, o provedor volta com RECEIVED (dentro do prazo 10:09:00) -> aplica normalmente e zera episódio!
select set_config('frila.agora', '2026-12-22 10:09:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas'),
    pg_temp.chave(52), 'pay_985_12', pg_temp.chave(52)::text, 'wal_emissora', 'fat_12',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:05:00+00', null, false, false
  ),
  'recebida',
  'após 10 falhas do provedor, sucesso na 11ª chamada aplica o aviso e conclui como recebida'
);

select is(
  (select estado from privado.pagamento_aviso_processamento
    where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas')),
  'aplicado',
  'aviso fica aplicado após sucesso depois das 10 falhas do provedor'
);

select is(
  (select recebimento_gravado from privado.pagamento_cobranca where id = pg_temp.chave(52)),
  true,
  'cobrança 52 grava o recebimento após sucesso depois das 10 falhas do provedor'
);

select results_eq(
  $$select falhas_provedor, alerta_episodio_emitido from privado.pagamento_reconciliacao_estado where id$$,
  $$values (0::int, false)$$,
  'sucesso após episódio de falhas zera contador e alerta de episódio'
);

-- ── 16. Cobertura de mutação da nova constraint pagamento_aviso_proc_falhas_provedor_validas ──
do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_aviso_processamento
       set falhas_provedor = -1
     where aviso_id = (select id from privado.pagamento_aviso_recebido where provedor_evento_id = 'evt_985_10falhas');
    raise exception 'esperava violação de pagamento_aviso_proc_falhas_provedor_validas';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_aviso_proc_falhas_provedor_validas' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_aviso_proc_falhas_provedor_validas impede falhas_provedor negativo');

-- ── 17. Recebimento divergente da cotação (decisão Marika): revisao_manual, sem intenção automática e com alerta ──
-- 17a) Valor recebido MAIOR que a cotação (13500 > 13488)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(53), 'pay_985_13', pg_temp.chave(53)::text, 'wal_emissora', 'fat_13',
    'RECEIVED', 13500, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:05:00+00', null, false, false
  ),
  'revisao_manual_divergente',
  'valor recebido maior que a cotação vai para revisao_manual'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos
      from privado.pagamento_cobranca where id = pg_temp.chave(53)$$,
  $$values ('revisao_manual'::text, true, 13500::bigint)$$,
  'valor maior que a cotação preserva recebimento imutável com valor efetivamente recebido'
);

select ok(
  not exists (select 1 from privado.pagamento_intencao_estorno where cobranca_id = pg_temp.chave(53))
  and exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'cobranca_recebida_divergente'
       and detalhes->>'cobranca_id' = pg_temp.chave(53)::text
  ),
  'valor maior que a cotação não cria intenção automática de estorno e emite alerta'
);

-- 17b) Valor recebido MENOR que a cotação (13400 < 13488)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(54), 'pay_985_14', pg_temp.chave(54)::text, 'wal_emissora', 'fat_14',
    'RECEIVED', 13400, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:05:00+00', null, false, false
  ),
  'revisao_manual_divergente',
  'valor recebido menor que a cotação vai para revisao_manual'
);

select results_eq(
  $$select cobranca_estado, recebimento_gravado, recebimento_valor_centavos
      from privado.pagamento_cobranca where id = pg_temp.chave(54)$$,
  $$values ('revisao_manual'::text, true, 13400::bigint)$$,
  'valor menor que a cotação preserva recebimento imutável com valor efetivamente recebido'
);

select ok(
  not exists (select 1 from privado.pagamento_intencao_estorno where cobranca_id = pg_temp.chave(54))
  and exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'cobranca_recebida_divergente'
       and detalhes->>'cobranca_id' = pg_temp.chave(54)::text
  ),
  'valor menor que a cotação não cria intenção automática de estorno e emite alerta'
);

-- Tentativa explícita de criar intenção de estorno para valores divergentes (maior e menor) é rejeitada (guard #749)
select throws_ok(
  $$insert into privado.pagamento_intencao_estorno (cobranca_id, valor_centavos)
    values (pg_temp.chave(53), 13488)$$,
  '23514',
  null,
  'intenção de estorno para valor divergente maior que a cotação é rejeitada'
);

select throws_ok(
  $$insert into privado.pagamento_intencao_estorno (cobranca_id, valor_centavos)
    values (pg_temp.chave(54), 13400)$$,
  '23514',
  null,
  'intenção de estorno para valor divergente menor que a cotação é rejeitada'
);

-- Referência externa NULL em cobrança NOVA aguardando_pix falha fechado (nunca promove recebimento via SQL 3VL)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(55), 'pay_985_15', null, 'wal_emissora', 'fat_15',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:05:00+00', null, false, false
  ),
  'revisao_manual_divergente',
  'referência externa NULL em cobrança nova falha fechado como divergente (is true)'
);

select ok(
  (select not recebimento_gravado and recebimento_valor_centavos is null
     from privado.pagamento_cobranca where id = pg_temp.chave(55))
  and not exists (
    select 1 from privado.pagamento_evento
     where cobranca_id = pg_temp.chave(55) and estado_novo = 'recebida'
  )
  and not exists (
    select 1 from privado.pagamento_intencao_estorno
     where cobranca_id = pg_temp.chave(55)
  ),
  'referência externa NULL não grava recebimento, evento recebida nem intenção de estorno'
);

-- ── 18. Contagem exata de asserts (ajuste se adicionar novos) ─────────────────
select * from finish();
rollback;
