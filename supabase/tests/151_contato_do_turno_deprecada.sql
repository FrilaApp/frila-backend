-- `contato_do_turno` desativada na 0.2.122: o catálogo e a estrutura.
--
-- Decisão de produto de 04/11/2026 (issue #396): o contato não é trocado pelo app. Na 0.2.49 a função ficou
-- `deprecated` e seguia respondendo como antes; este arquivo travava as duas metades, com um arame de tropeço para
-- ninguém parar de entregar o contato sem versão própria do contrato.
--
-- A versão própria é a 0.2.122 (30/11/2026), com a decisão do Cauê de 13/11/2026 de não exigir versão mínima. Por
-- isso as expectativas antigas viraram as opostas, uma a uma: a função continua publicada (o app instalado ainda
-- pode chamá-la e recebe 410), e `candidatar`, `escolher_candidato` e o turno deixam de montar contato ou prazo.
-- O comportamento da resposta (410 e 401) é de 150.

begin;
select plan(9);

select has_function('public', 'contato_do_turno', array['uuid'],
  'contato_do_turno segue publicada para os apps já instalados');

select ok(
  has_function_privilege('authenticated', 'public.contato_do_turno(uuid)', 'execute'),
  'authenticated segue executando contato_do_turno');

select ok(
  not has_function_privilege('anon', 'public.contato_do_turno(uuid)', 'execute'),
  'anon continua sem executar contato_do_turno');

-- Antes: '^DEPRECADA na 0\.2\.49'. A 0.2.122 a desativou.
select matches(
  obj_description('public.contato_do_turno(uuid)'::regprocedure, 'pg_proc'),
  '^DESATIVADA na 0\.2\.122',
  'o comentário da função abre dizendo que ela está desativada na 0.2.122');

-- Antes: o comentário citava 403 contato_expirado, o comportamento vigente. O vigente agora é o 410.
select matches(
  obj_description('public.contato_do_turno(uuid)'::regprocedure, 'pg_proc'),
  '410 contato_descontinuado',
  'o comentário descreve o comportamento vigente (410 contato_descontinuado)');

-- ── A estrutura da Fase 2 ─────────────────────────────────────────────────────
--
-- Antes, estas três travavam o contrário: o servidor tinha de continuar montando contato e prazo enquanto houvesse
-- app que os decodificasse como obrigatórios. Com a 0.2.122 a exceção de compatibilidade está registrada no
-- contrato; o arame agora é para ninguém voltar a entregar contato.

select doesnt_match(
  pg_get_functiondef('public.candidatar(uuid)'::regprocedure),
  'contato_do_(estabelecimento|profissional)',
  'candidatar não monta mais o contato');

select doesnt_match(
  pg_get_functiondef('public.escolher_candidato(uuid)'::regprocedure),
  'contato_do_(estabelecimento|profissional)',
  'escolher_candidato não monta mais o contato');

select matches(
  pg_get_functiondef('privado.turno_em_json(uuid,uuid)'::regprocedure),
  '''contato_visivel_ate'',\s+null,',
  'o turno mantém a chave contato_visivel_ate, sempre null');

select is(
  (select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = 'contato_do_turno'),
  1,
  'há uma contato_do_turno só: ganhar default no turno_id não criou outra assinatura, e não há _v2');

select * from finish();
rollback;
