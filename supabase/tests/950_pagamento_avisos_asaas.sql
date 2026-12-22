-- 950_pagamento_avisos_asaas.sql
--
-- Testa `privado.pagamento_aviso_recebido`, `privado.registrar_aviso_pagamento` e
-- `privado.limpar_avisos_pagamento_vencidos` (PR-09a).
--
-- Cobre:
-- 1. Segurança: RLS ativo, `SECURITY DEFINER`, `search_path=""`, `REVOKE ALL` de
--    `public`, `anon` e `authenticated`, e recusa `42501` em chamadas diretas.
-- 2. Idempotência (F-WH1): primeira gravação retorna `true`; repetições do mesmo
--    `(provedor, provedor_evento_id)` retornam `false` sem criar segunda linha.
-- 3. Independência de ordem (F-WH2/F-WH3): aceita `PAYMENT_SPLIT_DONE` antes de
--    `PAYMENT_RECEIVED` e eventos atrasados sem erro nem alteração de estado externo.
-- 4. Restrições de integridade (`CHECK`s de provedor, evento/tipo vazios, valor negativo,
--    recurso/referência/status vazios, lista fechada de `motivo_revisao` e coerência de
--    retenção) e limpeza diária de retenção (180 dias).

begin;
select plan(25);

-- ── 1. Segurança de catálogo, RLS e privilégios ──────────────────────────────

select is(
  (select c.relrowsecurity from pg_class c
     join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'privado' and c.relname = 'pagamento_aviso_recebido'),
  true,
  'RLS está habilitado em privado.pagamento_aviso_recebido'
);

select is(
  (select prosecdef from pg_proc
    where oid = 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)'::regprocedure),
  true,
  'registrar_aviso_pagamento é SECURITY DEFINER'
);

select ok(
  (select proconfig from pg_proc
    where oid = 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)'::regprocedure)
    @> array['search_path=""'],
  'registrar_aviso_pagamento fixa search_path vazio'
);

select is(
  has_function_privilege('public', 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)', 'execute'),
  false,
  'public não executa registrar_aviso_pagamento'
);

select is(
  has_function_privilege('anon', 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)', 'execute'),
  false,
  'anon não executa registrar_aviso_pagamento'
);

select is(
  has_function_privilege('authenticated', 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)', 'execute'),
  false,
  'authenticated não executa registrar_aviso_pagamento'
);

select is(
  has_function_privilege('service_role', 'privado.registrar_aviso_pagamento(text,text,text,text,text,text,bigint,timestamptz,text)', 'execute'),
  true,
  'service_role executa registrar_aviso_pagamento'
);

select is(
  has_function_privilege('authenticated', 'privado.limpar_avisos_pagamento_vencidos()', 'execute'),
  false,
  'authenticated não executa limpar_avisos_pagamento_vencidos'
);

set local role anon;
select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_anon', 'PAYMENT_RECEIVED')$$,
  '42501',
  null,
  'chamada direta como anon falha com 42501'
);
reset role;

set local role authenticated;
select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_auth', 'PAYMENT_RECEIVED')$$,
  '42501',
  null,
  'chamada direta como authenticated falha com 42501'
);
reset role;

-- ── 2. Idempotência e independência de ordem sob service_role ────────────────

set local role service_role;

select is(
  privado.registrar_aviso_pagamento(
    'asaas', 'evt_950_001', 'PAYMENT_SPLIT_DONE',
    'pay_950_001', 'ref_950_001', 'RECEIVED', 14300, '2026-12-21T20:00:00Z'::timestamptz
  ),
  true,
  'primeiro aviso (mesmo fora de ordem: PAYMENT_SPLIT_DONE) é gravado e devolve true'
);

select is(
  privado.registrar_aviso_pagamento(
    'asaas', 'evt_950_001', 'PAYMENT_SPLIT_DONE',
    'pay_950_001', 'ref_950_001', 'RECEIVED', 14300, '2026-12-21T20:00:00Z'::timestamptz
  ),
  false,
  'repetição do mesmo (provedor, provedor_evento_id) devolve false sem erro'
);

select is(
  (select count(*)::int from privado.pagamento_aviso_recebido
    where provedor = 'asaas' and provedor_evento_id = 'evt_950_001'),
  1,
  'repetição não cria segunda linha na tabela'
);

select is(
  privado.registrar_aviso_pagamento(
    'asaas', 'evt_950_002', 'PAYMENT_RECEIVED',
    'pay_950_001', 'ref_950_001', 'RECEIVED', 14300, '2026-12-21T19:59:00Z'::timestamptz
  ),
  true,
  'evento distinto para o mesmo recurso (PAYMENT_RECEIVED após SPLIT_DONE) é registrado'
);

select is(
  privado.registrar_aviso_pagamento(
    'asaas', 'sem_id:0123456789abcdef', 'desconhecido',
    null, null, null, null, null, 'valor_invalido'
  ),
  true,
  'aviso com motivo_revisao da lista fechada é registrado com sucesso'
);

-- ── 3. Restrições de integridade (CHECKs) ────────────────────────────────────

select throws_ok(
  $$select privado.registrar_aviso_pagamento('outro', 'evt_950_bad1', 'PAYMENT_RECEIVED')$$,
  '23514',
  null,
  'recusa provedor fora da lista permitida'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', '   ', 'PAYMENT_RECEIVED')$$,
  '23514',
  null,
  'recusa provedor_evento_id vazio'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad2', '  ')$$,
  '23514',
  null,
  'recusa tipo_evento vazio'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad3', 'PAYMENT_RECEIVED', 'pay_1', null, null, -1)$$,
  '23514',
  null,
  'recusa valor_centavos negativo'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad4', 'PAYMENT_RECEIVED', '  ')$$,
  '23514',
  null,
  'recusa recurso_id em branco'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad5', 'PAYMENT_RECEIVED', null, '  ')$$,
  '23514',
  null,
  'recusa referencia_externa em branco'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad6', 'PAYMENT_RECEIVED', null, null, '  ')$$,
  '23514',
  null,
  'recusa status_recurso em branco'
);

select throws_ok(
  $$select privado.registrar_aviso_pagamento('asaas', 'evt_950_bad7', 'PAYMENT_RECEIVED', null, null, null, null, null, 'motivo_inventado')$$,
  '23514',
  null,
  'recusa motivo_revisao fora da lista fechada (pagamento_aviso_motivo_revisao_valido)'
);

-- ── 4. Retenção (180 dias) e limpeza de vencidos ─────────────────────────────

reset role;
select throws_ok(
  $$insert into privado.pagamento_aviso_recebido (
      provedor, provedor_evento_id, tipo_evento, recebido_em, retencao_ate
    ) values (
      'asaas', 'evt_950_retencao_invalida', 'PAYMENT_CREATED',
      privado.agora(), privado.agora()
    )$$,
  '23514',
  null,
  'recusa retencao_ate menor ou igual a recebido_em (pagamento_aviso_retencao_coerente)'
);

insert into privado.pagamento_aviso_recebido (
  provedor, provedor_evento_id, tipo_evento, recebido_em, retencao_ate
)
values (
  'asaas', 'evt_950_vencido', 'PAYMENT_CREATED',
  privado.agora() - interval '181 days',
  privado.agora() - interval '1 day'
);

set local role service_role;
select is(
  privado.limpar_avisos_pagamento_vencidos(),
  1,
  'limpar_avisos_pagamento_vencidos remove apenas avisos com retencao_ate expirada'
);
reset role;

select * from finish();
rollback;
