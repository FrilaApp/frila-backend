-- S2 · Backend · Turnos não verificados, faltas e reconciliação da taxa de comparecimento
-- Cartão: https://trello.com/c/NDx7TJ4d
--
-- Critérios cobertos:
--   (1) Turno manual não confirmado até o fim fica `nao_verificado` e a taxa não muda.
--   (2) Turno confirmado sem check-in até o fim: cancelamento por no-show com falta (decisão 8zLfn0mt Opção 2).
--       Posição cancelada, falta=true, ocorrência registrada, taxa recalculada.
--   (3) Reconciliação sobre o seed não encontra divergência; divergência forçada é corrigida e registrada.
--   (4) Perfil público lê a taxa sem agregação na leitura (EXPLAIN).
--   (5) pgTAP passando.
--
-- Triggers transacionais mantêm os contadores de reputação em profissional:
--   - avaliacao (avaliacao_soma_na_reputacao)
--   - cancelamento (posicao_recalcula_comparecimento)
--   - fechamento de turno / check-in (turno_recalcula_comparecimento)
--
-- Ids próprios, começando em `b6000000`.

begin;
select plan(54);
-- Fluxo legado do check-in (geolocalizado a até 200 m, verificado na hora): desde 20261112230000 a chave
-- checkin_por_codigo nasce ligada para todas as casas; este teste prova o fluxo sem o código, então a desliga aqui.
update privado.recurso set ligado = false where chave = 'checkin_por_codigo';

insert into privado.ambiente (eh_teste) values (true);

-- ── Funções auxiliares do teste ──────────────────────────────────────────────────

create function pg_temp.autenticar(conta uuid, email text) returns void
language plpgsql as $$
begin
  insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                          is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', conta, 'authenticated', 'authenticated',
          email, now(), '{"provider":"email"}'::jsonb, '{}'::jsonb, now(), now(), false, false)
  on conflict (id) do nothing;
end $$;

create function pg_temp.como(conta uuid, sql text) returns jsonb
language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L',
                 json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute sql into r;
  reset role;
  execute 'reset request.jwt.claims';
  return r;
end $$;

-- ── Contas e perfis de teste ─────────────────────────────────────────────────────

select pg_temp.autenticar('b6000000-0000-4000-8000-0000000000d1','dona@reconcilia.test');
select pg_temp.autenticar('b6000000-0000-4000-8000-0000000000e1','prof@reconcilia.test');

select pg_temp.como('b6000000-0000-4000-8000-0000000000d1',
  $$ select public.criar_conta('contratante','Dona Reconcilia','+5561966660001','1982-03-15','2026-09-22') $$);
select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  $$ select public.criar_conta('profissional','Prof Reconcilia','+5561966660011','1994-06-20','2026-09-22') $$);

select pg_temp.como('b6000000-0000-4000-8000-0000000000d1',
  $$ select public.cadastrar_estabelecimento(
       'Bar da Reconciliação', '11222333000181', 'food_service',
       'CLN 405 Bloco C, Asa Norte',
       '{"latitude":-15.7700,"longitude":-47.8800}'::jsonb) $$);

select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  format($$ select public.criar_perfil_profissional(
       array[%L]::uuid[],
       '{"latitude":-15.7720,"longitude":-47.8810}'::jsonb) $$,
       (select id from public.funcao where nome = 'garçom')));

create temp table ids as select
  (select id from public.estabelecimento where documento = '11222333000181') as estab,
  (select id from public.profissional where usuario_id = 'b6000000-0000-4000-8000-0000000000e1') as prof,
  (select id from public.funcao where nome = 'garçom') as funcao;

-- ── 1. Estrutura das tabelas e funções de reconciliação ──────────────────────────

select has_table('privado', 'divergencia_reputacao',
  'tabela privado.divergencia_reputacao existe');

select has_function('privado', 'fechar_turnos_passados', array[]::text[],
  'função privado.fechar_turnos_passados existe');

select has_function('privado', 'reconciliar_comparecimento', array[]::text[],
  'função privado.reconciliar_comparecimento existe');

select ok(
  'turno_nao_verificado' = any (enum_range(null::public.tipo_notificacao)::text[]),
  'tipo_notificacao inclui turno_nao_verificado'
);

-- ACLs: authenticated não tem acesso a jobs ou tabela de divergência
select is(
  has_function_privilege('authenticated', 'privado.fechar_turnos_passados()', 'execute'),
  false,
  'authenticated não pode executar privado.fechar_turnos_passados');

select is(
  has_function_privilege('service_role', 'privado.fechar_turnos_passados()', 'execute'),
  true,
  'service_role pode executar privado.fechar_turnos_passados');

select is(
  has_function_privilege('authenticated', 'privado.reconciliar_comparecimento()', 'execute'),
  false,
  'authenticated não pode executar privado.reconciliar_comparecimento');

select is(
  has_function_privilege('service_role', 'privado.reconciliar_comparecimento()', 'execute'),
  true,
  'service_role pode executar privado.reconciliar_comparecimento');

select is(
  has_table_privilege('authenticated', 'privado.divergencia_reputacao', 'select'),
  false,
  'authenticated não pode consultar privado.divergencia_reputacao');

select is(
  has_table_privilege('service_role', 'privado.divergencia_reputacao', 'select'),
  true,
  'service_role pode consultar privado.divergencia_reputacao');

select is(
  has_function_privilege('anon', 'privado.fechar_turnos_passados()', 'execute'),
  false,
  'anon não pode executar privado.fechar_turnos_passados');

select is(
  has_function_privilege('anon', 'privado.reconciliar_comparecimento()', 'execute'),
  false,
  'anon não pode executar privado.reconciliar_comparecimento');

-- ── 2. Critério (3): Reconciliação sobre o seed não encontra divergência ──────────

select is(
  privado.reconciliar_comparecimento(),
  0,
  'Critério 3: reconciliação sobre o seed/cenários não encontra divergência'
);

select is(
  (select count(*)::int from privado.divergencia_reputacao),
  0,
  'nenhuma divergência registrada inicialmente'
);

-- ── 3. Critério (1): Turno manual não confirmado até o fim fica nao_verificado ───
--
-- Montamos dois turnos para o mesmo profissional:
--   Turno 1: Presença verificada (check-in geolocalizado cumprido). Taxa = 1.000, realizados = 1.
--   Turno 2: Check-in manual pendente. O turno termina sem confirmação da casa.
-- Ao fechar turnos passados:
--   O turno 2 vira `nao_verificado`.
--   A taxa de comparecimento NÃO muda (continua 1.000, turnos_realizados = 1).

-- Horários: âncora controlada
create temp table horarios as select
  timestamptz '2026-10-02 18:00:00-03' as t1_inicio,
  timestamptz '2026-10-02 23:00:00-03' as t1_fim,
  timestamptz '2026-10-03 18:00:00-03' as t2_inicio,
  timestamptz '2026-10-03 23:00:00-03' as t2_fim;

-- O relógio do produto fica antes da vaga 1: sem isto, `candidatar` lia o relógio real e a
-- vaga de 02/10 às 18h virava `vaga_encerrada` para sempre depois dessa hora (o teste
-- passou a falhar em toda execução, e a CI da develop ficou vermelha). Mais adiante o
-- relógio é movido para cada horário do cenário.
select set_config('frila.agora', '2026-10-02 12:00:00-03', true);

-- Vaga 1 (Turno verificado)
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
                         valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, participa_rateio,
                         modo, estado, publicado_em, chave_cliente, publicado_por)
select 'b6000000-0000-4000-8000-000000000011'::uuid, ids.estab, ids.funcao,
       h.t1_inicio, h.t1_fim, 'Bar Reconcilia', 'POINT(-47.8800 -15.7700)'::extensions.geography,
       15000, 1, true, false, false, 'Dona', null, false,
       'urgencia', 'publicada', h.t1_inicio - interval '2 days', gen_random_uuid(),
       'b6000000-0000-4000-8000-0000000000d1'::uuid
  from ids, horarios h;

insert into public.posicao (vaga_id, inicio_em, fim_em)
select 'b6000000-0000-4000-8000-000000000011'::uuid, h.t1_inicio, h.t1_fim
  from horarios h;

select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  $$ select public.candidatar('b6000000-0000-4000-8000-000000000011') $$);

create temp table turnos_teste as select
  (select t.id from public.turno t
    join public.posicao p on p.id = t.posicao_id
   where p.vaga_id = 'b6000000-0000-4000-8000-000000000011') as turno1;

-- Check-in geolocalizado no turno 1 (distância 50m <= 200m)
select set_config('frila.agora', (select t1_inicio::text from horarios), true);
select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  format($$ select public.fazer_checkin(%L, 50, %L) $$,
         (select turno1 from turnos_teste), (select t1_inicio from horarios)));

select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  null,
  'no meio do turno 1, o check-in verificado ainda não muda a taxa'
);

select is(
  (select p.turnos_realizados from public.profissional p where p.id = (select prof from ids)),
  0,
  'nem conta como turno realizado'
);

-- Vaga 2 (Turno manual sem confirmação)
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
                         valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, participa_rateio,
                         modo, estado, publicado_em, chave_cliente, publicado_por)
select 'b6000000-0000-4000-8000-000000000012'::uuid, ids.estab, ids.funcao,
       h.t2_inicio, h.t2_fim, 'Bar Reconcilia', 'POINT(-47.8800 -15.7700)'::extensions.geography,
       15000, 1, true, false, false, 'Dona', null, false,
       'urgencia', 'publicada', h.t2_inicio - interval '2 days', gen_random_uuid(),
       'b6000000-0000-4000-8000-0000000000d1'::uuid
  from ids, horarios h;

insert into public.posicao (vaga_id, inicio_em, fim_em)
select 'b6000000-0000-4000-8000-000000000012'::uuid, h.t2_inicio, h.t2_fim
  from horarios h;

select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  $$ select public.candidatar('b6000000-0000-4000-8000-000000000012') $$);

alter table turnos_teste add column turno2 uuid;
update turnos_teste set turno2 = (
  select t.id from public.turno t
    join public.posicao p on p.id = t.posicao_id
   where p.vaga_id = 'b6000000-0000-4000-8000-000000000012'
);

-- Check-in manual (distância 500m > 200m)
select set_config('frila.agora', (select t2_inicio::text from horarios), true);
select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  format($$ select public.fazer_checkin(%L, 500, %L) $$,
         (select turno2 from turnos_teste), (select t2_inicio from horarios)));

select is(
  (select t.verificacao::text from public.turno t where t.id = (select turno2 from turnos_teste)),
  'pendente',
  'check-in manual nasce pendente'
);

-- O turno 2 termina e a casa NÃO confirmou. Com a confirmação tardia de 24h (20261112100000),
-- o turno permanece pendente durante as 24h após fim_em. O relógio avança além da tolerância de 24h.
select set_config('frila.agora', (select (t2_fim + interval '24 hours 10 minutes')::text from horarios), true);

-- Executa o job de fechamento de turnos passados
select ok(
  privado.fechar_turnos_passados() >= 1,
  'job de fechamento de turnos passados fecha pelo menos 1 turno'
);

select is(
  (select t.verificacao::text from public.turno t where t.id = (select turno2 from turnos_teste)),
  'nao_verificado',
  'Critério 1: check-in manual não confirmado após fim + 24h vira nao_verificado'
);

select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  1.000::numeric,
  'Critério 1: a taxa de comparecimento NÃO muda com turno nao_verificado'
);

select is(
  (select p.turnos_realizados from public.profissional p where p.id = (select prof from ids)),
  1,
  'Critério 1: turnos_realizados continua 1 (nao_verificado fica fora)'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno2 from turnos_teste)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000e1'),
  1::bigint,
  'Critério 1: profissional recebe turno_nao_verificado após check-in manual expirado'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno2 from turnos_teste)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000d1'),
  1::bigint,
  'Critério 1: contratante recebe turno_nao_verificado após check-in manual expirado'
);

-- Deduplicação atômica e idempotência: segunda execução de fechar_turnos_passados não duplica avisos
select is(
  privado.fechar_turnos_passados(),
  0,
  'Critério 1: segunda execução imediata de fechar_turnos_passados retorna 0 afetados'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno2 from turnos_teste)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000e1'),
  1::bigint,
  'Critério 1: profissional continua com exatamente 1 notificação após reexecução'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno2 from turnos_teste)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000d1'),
  1::bigint,
  'Critério 1: contratante continua com exatamente 1 notificação após reexecução'
);

-- Prova que privado.marca_notificacao registrou a marca durável atômica
select is(
  (select count(*) from privado.marca_notificacao m
    where m.tipo = 'turno_nao_verificado'
      and m.referencia_id = (select turno2 from turnos_teste)),
  2::bigint,
  'Critério 1: marca_notificacao gravou exatamente 1 marca por destinatário (profissional + contratante)'
);

-- Tentativa de chamada direta simultânea a privado.notificar é deduplicada atomicamente
select ok(
  privado.notificar(
    'b6000000-0000-4000-8000-0000000000e1',
    'turno_nao_verificado',
    (select turno2 from turnos_teste),
    jsonb_build_object('turno_id', (select turno2 from turnos_teste))
  ) is not null,
  'privado.notificar retorna id da notificação existente sem erro'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno2 from turnos_teste)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000e1'),
  1::bigint,
  'privado.notificar não duplica notificação para o mesmo usuário e referência'
);

-- ── 4. Critério (2): Turno confirmado sem check-in até o fim → cancelamento por no-show ──
--
-- Decisão 8zLfn0mt Opção 2 aprovada pela PO e liderança.
-- Cria vaga/posição confirmada para o profissional, sem check-in.
-- Avança o relógio além do fim e executa fechar_turnos_passados().
-- Valida: posicao cancelada com falta, turno nao_verificado, ocorrência registrada,
-- e taxa de comparecimento cai proporcionalmente.

-- Vaga 4 (no-show: posição confirmada, profissional não faz check-in)
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
                         valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, participa_rateio,
                         modo, estado, publicado_em, chave_cliente, publicado_por)
select 'b6000000-0000-4000-8000-000000000014'::uuid, ids.estab, ids.funcao,
       timestamptz '2026-10-05 18:00:00-03', timestamptz '2026-10-05 23:00:00-03',
       'Bar Reconcilia', 'POINT(-47.8800 -15.7700)'::extensions.geography,
       15000, 1, true, false, false, 'Dona', null, false,
       'urgencia', 'publicada', timestamptz '2026-10-03 18:00:00-03', gen_random_uuid(),
       'b6000000-0000-4000-8000-0000000000d1'::uuid
  from ids;

insert into public.posicao (vaga_id, inicio_em, fim_em)
select 'b6000000-0000-4000-8000-000000000014'::uuid,
       timestamptz '2026-10-05 18:00:00-03', timestamptz '2026-10-05 23:00:00-03';

-- Profissional se candidata (cria posição confirmada + turno)
select pg_temp.como('b6000000-0000-4000-8000-0000000000e1',
  $$ select public.candidatar('b6000000-0000-4000-8000-000000000014') $$);

-- Salva os IDs do turno e posição do no-show
create temp table noshow_ids as
  select t.id as turno_id, p.id as posicao_id
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
   where p.vaga_id = 'b6000000-0000-4000-8000-000000000014';

-- NÃO faz check-in. Avança o relógio para depois do fim do turno.
select set_config('frila.agora', '2026-10-05 23:10:00-03', true);

-- Executa o job de fechamento
select ok(
  privado.fechar_turnos_passados() >= 1,
  'Critério 2: job de fechamento processa pelo menos 1 no-show'
);

-- Valida posicao.estado = 'cancelada'
select is(
  (select p.estado::text from public.posicao p where p.id = (select posicao_id from noshow_ids)),
  'cancelada',
  'Critério 2: posição sem check-in é cancelada por no-show'
);

-- Valida posicao.falta = true
select is(
  (select p.falta from public.posicao p where p.id = (select posicao_id from noshow_ids)),
  true,
  'Critério 2: posição cancelada por no-show marca falta = true'
);

-- Valida turno.verificacao = 'nao_verificado'
select is(
  (select t.verificacao::text from public.turno t where t.id = (select turno_id from noshow_ids)),
  'nao_verificado',
  'Critério 2: turno sem check-in fica nao_verificado'
);

-- Valida ocorrencia.motivo = 'no_show_sem_checkin'
select is(
  (select o.motivo from public.ocorrencia o
    where o.posicao_id = (select posicao_id from noshow_ids)
      and o.tipo = 'cancelamento'
    order by o.id desc limit 1),
  'no_show_sem_checkin',
  'Critério 2: ocorrência registrada com motivo no_show_sem_checkin'
);

-- Valida que a taxa de comparecimento cai proporcionalmente
-- Estado antes: 1 turno verificado (turno 1), 0 faltas → taxa = 1.000
-- Estado agora: 1 turno verificado (turno 1), 1 falta (no-show) → taxa = 1/(1+1) = 0.500
select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  0.500::numeric,
  'Critério 2: taxa de comparecimento cai para 0.500 com a falta por no-show (1 verificado / 2 denominador)'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno_id from noshow_ids)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000e1'),
  1::bigint,
  'Critério 2: profissional recebe turno_nao_verificado após cancelamento por no-show'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and n.referencia_id = (select turno_id from noshow_ids)
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000d1'),
  1::bigint,
  'Critério 2: contratante recebe turno_nao_verificado após cancelamento por no-show'
);

-- Deduplicação no cancelamento por no-show:
select is(
  privado.fechar_turnos_passados(),
  0,
  'Critério 2: segunda execução imediata de fechar_turnos_passados não reprocessa no-show'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and (n.referencia_id = (select turno_id from noshow_ids)
           or n.payload->>'posicao_id' = (select posicao_id::text from noshow_ids))
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000e1'),
  1::bigint,
  'Critério 2: profissional continua com exatamente 1 notificação após reexecução de no-show'
);

select is(
  (select count(*) from public.notificacao n
    where n.tipo = 'turno_nao_verificado'
      and (n.referencia_id = (select turno_id from noshow_ids)
           or n.payload->>'posicao_id' = (select posicao_id::text from noshow_ids))
      and n.usuario_id = 'b6000000-0000-4000-8000-0000000000d1'),
  1::bigint,
  'Critério 2: contratante continua com exatamente 1 notificação após reexecução de no-show'
);

-- ── 5. Critério (3): Reconciliação corrige divergência forçada e a registra ───────

-- Força divergência na taxa e em turnos_realizados
update public.profissional
   set taxa_comparecimento = 0.800,
       turnos_realizados   = 10
 where id = (select prof from ids);

select is(
  privado.reconciliar_comparecimento(),
  1,
  'Critério 3: reconciliação detecta e corrige 1 divergência forçada'
);

select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  0.500::numeric,
  'Critério 3: taxa_comparecimento restaurada para o valor canônico (0.500 após no-show)'
);

select is(
  (select p.turnos_realizados from public.profissional p where p.id = (select prof from ids)),
  1,
  'Critério 3: turnos_realizados restaurado para o valor canônico (1)'
);

select is(
  (select count(*)::int from privado.divergencia_reputacao where profissional_id = (select prof from ids)),
  1,
  'Critério 3: divergência foi registrada em privado.divergencia_reputacao'
);

select is(
  (select taxa_anterior from privado.divergencia_reputacao where profissional_id = (select prof from ids)),
  0.800::numeric,
  'divergência registrada guardou taxa_anterior (0.800)'
);

-- Segunda execução é idempotente
select is(
  privado.reconciliar_comparecimento(),
  0,
  'segunda execução da reconciliação é idempotente e encontra 0 divergências'
);

-- ── 6. Critério (4): Perfil público lê a taxa sem agregação na leitura ───────────

select is(
  (select (r->'reputacao'->>'taxa_comparecimento')::numeric
     from pg_temp.como('b6000000-0000-4000-8000-0000000000d1',
       format($$ select public.perfil_publico(%L) $$, (select prof from ids))) as r),
  0.500::numeric,
  'Critério 4: perfil_publico devolve taxa_comparecimento correta (0.500 após no-show)'
);

-- Prova do caminho real de public.perfil_publico:
-- (a) public.perfil_publico delega a privado.perfil_publico_profissional
select matches(
  pg_get_functiondef('public.perfil_publico'::regproc),
  'privado\.perfil_publico_profissional',
  'Critério 4: public.perfil_publico delega para privado.perfil_publico_profissional'
);

-- (b) privado.perfil_publico_profissional delega a reputação a privado.reputacao_profissional (0.2.88, o helper único
--     do perfil e do cartão da busca; a conta mora em reputacao_profissional_para), que lê taxa_comparecimento diretamente de public.profissional p
--     sem funções agregadas (avg, sum, count) sobre a taxa e sem varrer public.turno
select ok(
  pg_get_functiondef('privado.perfil_publico_profissional'::regproc) ~* 'privado\.reputacao_profissional\(p\.id\)'
  and pg_get_functiondef('privado.reputacao_profissional'::regproc) ~* 'select privado\.reputacao_profissional_para\(p_profissional'
  and pg_get_functiondef('privado.reputacao_profissional_para'::regproc) ~* '''taxa_comparecimento'',\s*p\.taxa_comparecimento'
  and pg_get_functiondef('privado.reputacao_profissional_para'::regproc) ~* '''turnos_realizados'',\s*p\.turnos_realizados'
  and pg_get_functiondef('privado.reputacao_profissional_para'::regproc) !~* '(avg|sum)\s*\([^)]*taxa'
  and pg_get_functiondef('privado.reputacao_profissional_para'::regproc) !~* 'from\s+public\.turno'
  and pg_get_functiondef('privado.perfil_publico_profissional'::regproc) !~* '(avg|sum)\s*\([^)]*taxa'
  and pg_get_functiondef('privado.perfil_publico_profissional'::regproc) !~* 'from\s+public\.turno',
  'Critério 4: perfil_publico_profissional delega a privado.reputacao_profissional, e os dois corpos leem taxa_comparecimento em cache de profissional sem agregação'
);

-- (c) EXPLAIN da chamada real de public.perfil_publico não gera nó Aggregate
create function pg_temp.plano_perfil_publico() returns text
language plpgsql as $$
declare
  lin text;
  plano text := '';
begin
  for lin in
    explain (costs off)
      select public.perfil_publico('e0000000-0000-4000-8000-000000000001'::uuid)
  loop
    plano := plano || ' ' || lin;
  end loop;
  return plano;
end $$;

select ok(
  pg_temp.plano_perfil_publico() !~* 'aggregate',
  'Critério 4: EXPLAIN da chamada de public.perfil_publico não gera nó Aggregate'
);

-- (d) EXPLAIN do SELECT executado por privado.perfil_publico_profissional lê taxa diretamente sem nó Aggregate
create function pg_temp.plano_taxa_perfil() returns text
language plpgsql as $$
declare
  lin text;
  plano text := '';
begin
  for lin in
    explain (costs off)
      select p.taxa_comparecimento, p.turnos_realizados
        from public.profissional p
        join public.usuario u on u.id = p.usuario_id
       where p.id = 'e0000000-0000-4000-8000-000000000001'::uuid
  loop
    plano := plano || ' ' || lin;
  end loop;
  return plano;
end $$;

select ok(
  pg_temp.plano_taxa_perfil() !~* 'aggregate',
  'Critério 4: SELECT executado por perfil_publico_profissional lê taxa sem nó Aggregate'
);

-- ── 7. Triggers transacionais mantêm comparecimento na escrita ──────────

-- Teste do trigger posicao_recalcula_comparecimento:
-- Insere vaga 3 e posicao 3 para o profissional, e cancela com falta
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
                         valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, traje, participa_rateio,
                         modo, estado, publicado_em, chave_cliente, publicado_por)
select 'b6000000-0000-4000-8000-000000000013'::uuid, ids.estab, ids.funcao,
       timestamptz '2026-10-04 18:00:00-03', timestamptz '2026-10-04 23:00:00-03',
       'Bar Reconcilia', 'POINT(-47.8800 -15.7700)'::extensions.geography,
       15000, 1, true, false, false, 'Dona', null, false,
       'urgencia', 'publicada', timestamptz '2026-10-02 18:00:00-03', gen_random_uuid(),
       'b6000000-0000-4000-8000-0000000000d1'::uuid
  from ids;

insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select 'b6000000-0000-4000-8000-000000000033'::uuid,
       'b6000000-0000-4000-8000-000000000013'::uuid,
       timestamptz '2026-10-04 18:00:00-03', timestamptz '2026-10-04 23:00:00-03',
       'confirmada', (select prof from ids), now();

update public.posicao
   set estado = 'cancelada',
       falta  = true
 where id = 'b6000000-0000-4000-8000-000000000033'::uuid;

select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  0.333::numeric,
  'trigger posicao_recalcula_comparecimento recalcula taxa para 0.333 ao marcar falta em posicao (2 faltas, 1 verificado)'
);

-- Teste do trigger turno_recalcula_comparecimento:
-- Altera verificacao do turno2 para verificado
update public.turno
   set checkin_confirmado_em = now(),
       verificacao           = 'verificado'
 where id = (select turno2 from turnos_teste);

select is(
  (select p.turnos_realizados from public.profissional p where p.id = (select prof from ids)),
  2,
  'trigger turno_recalcula_comparecimento atualiza turnos_realizados para 2 ao alterar verificacao'
);

select is(
  (select p.taxa_comparecimento from public.profissional p where p.id = (select prof from ids)),
  0.500::numeric,
  'trigger turno_recalcula_comparecimento recalcula taxa para 0.500 ao alterar verificacao (2 verificados, 2 faltas)'
);

select set_config('frila.agora', '', true);

select * from finish();
rollback;
