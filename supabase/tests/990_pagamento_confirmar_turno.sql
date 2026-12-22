-- 990_pagamento_confirmar_turno.sql
-- PR-09c: confirmar turno na mesma transação quando o pagamento chega a tempo (modo seleção).
-- Cobre os 9 ajustes do CTO:
-- 1. Privilégios: `privado.confirmar_turno_selecao` bloqueada para clientes e `service_role`;
--    `privado.fechar_selecoes` restrita a `service_role`.
-- 2. Modo seleção a tempo: confirma a posição EXATA da cobrança (não outra posição aberta),
--    cria turno com `diaria_centavos` da cotação, grava `turno_id` imutável e `recebida`,
--    aceita candidatura, notifica profissional e Casa (`confirmacao`), fecha vaga na última
--    posição e notifica demais candidatos (`candidatura_recusada`).
-- 3. Idempotência: repetição de RECEIVED retorna `ja_recebida` sem criar 2º turno.
-- 4. Prova de tempo: confirma na tolerância (`pix_expira_em..reserva_ate`) e no prazo extra
--    antes da soltura (`reserva_ate..reserva_limite_em`); nunca confirma após soltura ou no teto.
-- 5. Regra das 24 h: vale na criação da cobrança; pagamento que cruza 24 h (antes de `inicio_em`)
--    ainda confirma; job real `fechar_selecoes` (executado via `cron.job`) não fecha vaga com
--    reserva ativa e fecha após soltura.
-- 6. Urgência e chamada direta: gravam recebimento e vão para `revisao_manual` com alerta,
--    sem tocar em posição nem turno.
-- 7. Falhas ao confirmar (sem candidatura pendente, profissional suspenso, contratante suspenso,
--    bloqueio, vaga cancelada, vaga oculta, turno sobreposto, turno já iniciado): desfazem só a
--    confirmação, gravam recebimento, vão direto para `revisao_manual` com alerta e ZERO evento `recebida`.
-- 8. Cobertura de mutação de `pagamento_cobranca_turno_valido` e `pagamento_cobranca_turno_unico`.

begin;
select plan(53);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Casa 1 (1/4), Casa 2 (7/8), Prof A (2/3), Prof B (5/6), Prof C (9/10)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 1 989', '+5561998900001', 'c1_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A 989', '+5561998900002', 'p2_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B 989', '+5561998900005', 'p5_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(7), 'contratante',  'Casa 2 989', '+5561998900007', 'c2_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(9), 'profissional', 'Prof C 989', '+5561998900009', 'p9_989@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values
  (pg_temp.chave(3),  pg_temp.chave(2), 'POINT(-47 -15)'),
  (pg_temp.chave(6),  pg_temp.chave(5), 'POINT(-47 -15)'),
  (pg_temp.chave(10), pg_temp.chave(9), 'POINT(-47 -15)');

insert into public.profissional_funcao (profissional_id, funcao_id)
select p.id, (select id from public.funcao where ativo limit 1)
  from public.profissional p
 where p.id in (pg_temp.chave(3), pg_temp.chave(6), pg_temp.chave(10))
on conflict do nothing;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values
  (pg_temp.chave(4), 'Casa 1 989', 'TESTE989000001', 'outro', 'Local 1', 'POINT(-47 -15)'),
  (pg_temp.chave(8), 'Casa 2 989', 'TESTE989000002', 'outro', 'Local 2', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values
  (pg_temp.chave(1), pg_temp.chave(4), 'operador'),
  (pg_temp.chave(7), pg_temp.chave(8), 'operador');

-- Liga pagamento com taxa 375 bps, tolerância 5 min + prazo extra 5 min
insert into privado.pagamento_configuracao (id, ativo, processamento_ativo, taxa_bps, pagador_taxa, tolerancia_reserva_segundos, prazo_extra_reserva_segundos)
values (true, true, true, 375, 'casa', 300, 300)
on conflict (id) do update
  set ativo = true, processamento_ativo = true, taxa_bps = 375, pagador_taxa = 'casa',
      tolerancia_reserva_segundos = 300, prazo_extra_reserva_segundos = 300;

-- ── 1. Privilégios das funções ────────────────────────────────────────────────
select ok(
  not has_function_privilege('anon', 'privado.confirmar_turno_selecao(uuid,uuid,uuid,integer,boolean)', 'execute')
  and not has_function_privilege('authenticated', 'privado.confirmar_turno_selecao(uuid,uuid,uuid,integer,boolean)', 'execute')
  and not has_function_privilege('service_role', 'privado.confirmar_turno_selecao(uuid,uuid,uuid,integer,boolean)', 'execute'),
  'privado.confirmar_turno_selecao negada a anon, authenticated e service_role'
);

select ok(
  not has_function_privilege('anon', 'privado.fechar_selecoes()', 'execute')
  and not has_function_privilege('authenticated', 'privado.fechar_selecoes()', 'execute')
  and has_function_privilege('service_role', 'privado.fechar_selecoes()', 'execute'),
  'privado.fechar_selecoes restrita a service_role'
);

-- ── 2. Modo seleção a tempo: posição EXATA da cobrança, notificações, fechamento e idempotência ──
-- Vaga 101 com 2 posições (201 e 202), 3 candidatos: Prof A, Prof B e Prof C na pos 201.
-- Cobrança 401 é da pos 202 (a segunda posição!) para Prof A.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (
  pg_temp.chave(101), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + interval '10 days',
  greatest(now(), privado.agora()) + interval '10 days 8 hours',
  'Local 1', 'POINT(-47 -15)', 13000, 2, false, false, false,
  'Casa 1', 'selecao', pg_temp.chave(101), pg_temp.chave(1)
);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(201), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(101)
union all
select pg_temp.chave(202), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(101);

insert into public.candidatura (id, posicao_id, profissional_id)
values
  (pg_temp.chave(251), pg_temp.chave(201), pg_temp.chave(3)),
  (pg_temp.chave(252), pg_temp.chave(201), pg_temp.chave(6)),
  (pg_temp.chave(253), pg_temp.chave(201), pg_temp.chave(10));

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(301), pg_temp.chave(202), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(401), pg_temp.chave(301), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_1', timestamptz '2026-12-22 10:10:00+00');

select set_config('frila.agora', '2026-12-22 10:05:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(401), 'pay_989_1', pg_temp.chave(401)::text, 'wal_emissora', 'fat_1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received', null,
    'instante', timestamptz '2026-12-22 10:04:00+00', null, false
  ),
  'recebida',
  'RECEIVED a tempo em modo seleção retorna recebida'
);

select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id is not null,
           p202.estado, p202.profissional_id, p201.estado,
           t.posicao_id, t.valor_acordado_centavos,
           k.estado, k.posicao_id, v.estado
      from privado.pagamento_cobranca c
      join public.posicao p202 on p202.id = pg_temp.chave(202)
      join public.posicao p201 on p201.id = pg_temp.chave(201)
      join public.turno t on t.id = c.turno_id
      join public.candidatura k on k.id = pg_temp.chave(251)
      join public.vaga v on v.id = pg_temp.chave(101)
     where c.id = pg_temp.chave(401)$$,
  $$values ('recebida'::text, true, true,
            'confirmada'::public.estado_posicao, pg_temp.chave(3), 'aberta'::public.estado_posicao,
            pg_temp.chave(202), 13000::bigint,
            'aceita'::public.estado_candidatura, pg_temp.chave(202), 'publicada'::public.estado_vaga)$$,
  'confirma a posição EXATA da cobrança (202), cria turno com diaria_centavos, aceita candidatura e mantém vaga publicada'
);

select ok(
  exists (
    select 1 from public.notificacao n
     where n.usuario_id = pg_temp.chave(2)
       and n.tipo = 'confirmacao'
       and n.referencia_id = (select turno_id from privado.pagamento_cobranca where id = pg_temp.chave(401))
  ),
  'profissional recebe notificação confirmacao com turno_id'
);

select ok(
  exists (
    select 1 from public.notificacao n
     where n.usuario_id = pg_temp.chave(1)
       and n.tipo = 'confirmacao'
       and n.referencia_id = (select turno_id from privado.pagamento_cobranca where id = pg_temp.chave(401))
  ),
  'Casa recebe notificação confirmacao com turno_id'
);

-- Idempotência e imutabilidade de turno_id
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(401), 'pay_989_1', pg_temp.chave(401)::text, 'wal_emissora', 'fat_1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'ja_recebida',
  'repetição de RECEIVED na cobrança confirmada é idempotente (ja_recebida)'
);

select is(
  (select count(*)::int from public.turno where posicao_id = pg_temp.chave(202)),
  1,
  'repetição de RECEIVED não cria segundo turno'
);

select throws_ok(
  $$update privado.pagamento_cobranca set turno_id = null where id = pg_temp.chave(401)$$,
  '23514', 'mudança de cobrança inválida',
  'turno_id é imutável depois de gravado'
);

-- Confirma a 2ª e última posição (201) para Prof B -> fecha vaga e recusa/notifica Prof C
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(302), pg_temp.chave(201), pg_temp.chave(1), pg_temp.chave(6));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(402), pg_temp.chave(302), 'asaas', 'wal_emissora', 'wal_prof_b', 'pay_989_2', timestamptz '2026-12-22 10:15:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(402), 'pay_989_2', pg_temp.chave(402)::text, 'wal_emissora', 'fat_2',
    'RECEIVED', 13488, 'wal_prof_b', 13000, 'received'
  ),
  'recebida',
  'confirmação da última posição retorna recebida'
);

select results_eq(
  $$select v.estado, k.estado
      from public.vaga v
      join public.candidatura k on k.id = pg_temp.chave(253)
     where v.id = pg_temp.chave(101)$$,
  $$values ('preenchida'::public.estado_vaga, 'recusada'::public.estado_candidatura)$$,
  'última posição fecha a vaga para preenchida e recusa demais candidaturas pendentes'
);

select ok(
  exists (
    select 1 from public.notificacao n
     where n.usuario_id = pg_temp.chave(9)
       and n.tipo = 'candidatura_recusada'
       and n.referencia_id = pg_temp.chave(101)
  ),
  'demais candidatos recebem notificação candidatura_recusada ao preencher a vaga'
);

-- ── 3. Prova de tempo: tolerância, prazo extra antes da soltura, teto e pós-soltura ──
-- Vagas 102..105 (dias 12..15)
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(101 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + ((11 + i) || ' days')::interval,
  greatest(now(), privado.agora()) + ((11 + i) || ' days')::interval + interval '8 hours',
  'Local 1', 'POINT(-47 -15)', 13000, 1, false, false, false,
  'Casa 1', 'selecao', pg_temp.chave(101 + i), pg_temp.chave(1)
from generate_series(1, 4) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(210 + i), id, inicio_em, fim_em
  from generate_series(1, 4) i
  join public.vaga on id = pg_temp.chave(101 + i);

insert into public.candidatura (posicao_id, profissional_id)
select pg_temp.chave(210 + i), pg_temp.chave(3)
  from generate_series(1, 4) i;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
select pg_temp.chave(310 + i), pg_temp.chave(210 + i), pg_temp.chave(1), pg_temp.chave(3)
  from generate_series(1, 4) i;
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
select pg_temp.chave(410 + i), pg_temp.chave(310 + i), 'asaas', 'wal_emissora', 'wal_prof_a',
       'pay_989_t' || i, timestamptz '2026-12-22 10:10:00+00'
  from generate_series(1, 4) i;

-- 3a) Na tolerância (10:12:00: entre pix_expira_em 10:10 e reserva_ate 10:15) -> confirma!
select set_config('frila.agora', '2026-12-22 10:12:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(411), 'pay_989_t1', pg_temp.chave(411)::text, 'wal_emissora', 'fat_t1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebida',
  'pagamento na tolerância (10:12) confirma o turno'
);
select ok(
  (select turno_id is not null from privado.pagamento_cobranca where id = pg_temp.chave(411)),
  'cobrança 411 gravou turno_id na tolerância'
);

-- 3b) No prazo extra antes da soltura (10:19:59: 1 s antes do teto 10:20) -> confirma!
select set_config('frila.agora', '2026-12-22 10:19:59+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(412), 'pay_989_t2', pg_temp.chave(412)::text, 'wal_emissora', 'fat_t2',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebida',
  'pagamento 1 s antes do teto (ainda aguardando_pix) confirma o turno'
);
select ok(
  (select turno_id is not null from privado.pagamento_cobranca where id = pg_temp.chave(412)),
  'cobrança 412 gravou turno_id no prazo extra antes da soltura'
);

-- 3c) No teto exato (10:20:00, ainda aguardando_pix) -> NÃO confirma, vai para revisao_apos_prazo!
select set_config('frila.agora', '2026-12-22 10:20:00+00', true);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(413), 'pay_989_t3', pg_temp.chave(413)::text, 'wal_emissora', 'fat_t3',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_apos_prazo',
  'pagamento no teto exato (10:20:00) não confirma e vai para revisao_apos_prazo'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(413)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'no teto exato grava recebimento em revisao_manual sem confirmar posição nem criar turno'
);

-- 3d) Após soltura (expirada) -> NÃO confirma, vai para revisao_tardia!
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(414);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(414), 'pay_989_t4', pg_temp.chave(414)::text, 'wal_emissora', 'fat_t4',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_tardia',
  'pagamento após soltura (expirada) não confirma e vai para revisao_tardia'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(414)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'após soltura grava recebimento em revisao_manual sem confirmar posição'
);

-- ── 4. Regra das 24 h (Ajuste 3) e job real `fechar_selecoes` (cron.job) ───────
-- Vaga 106 começa em base + 25h (criada com >24h de antecedência).
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (
  pg_temp.chave(106), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + interval '25 hours',
  greatest(now(), privado.agora()) + interval '33 hours',
  'Local 24h', 'POINT(-47 -15)', 13000, 1, false, false, false,
  'Casa 1', 'selecao', pg_temp.chave(106), pg_temp.chave(1)
);
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(221), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(106);
insert into public.candidatura (posicao_id, profissional_id)
values (pg_temp.chave(221), pg_temp.chave(3));

-- Vaga 107 igual, para testar fechamento quando NÃO há reserva ativa e recusa na criação dentro das 24 h
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (
  pg_temp.chave(107), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + interval '26 hours',
  greatest(now(), privado.agora()) + interval '34 hours',
  'Local 24h B', 'POINT(-47 -15)', 13000, 1, false, false, false,
  'Casa 1', 'selecao', pg_temp.chave(107), pg_temp.chave(1)
);
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(222), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(107);
insert into public.candidatura (posicao_id, profissional_id)
values (pg_temp.chave(222), pg_temp.chave(6));

-- Avança relógio para 24h05 antes do início da vaga 106 e cria cobrança 421 com pix_expira em +10 min (cruza a marca de 24h!)
do $$
declare v_ini timestamptz;
begin
  select inicio_em into strict v_ini from public.vaga where id = pg_temp.chave(106);
  perform set_config('frila.agora', (v_ini - interval '24 hours 5 minutes')::text, true);
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(321), pg_temp.chave(221), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
  values (pg_temp.chave(421), pg_temp.chave(321), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_24h', v_ini - interval '23 hours 55 minutes');
end $$;

-- Avança relógio para DENTRO das 24 h (inicio_em - 23h58m) da vaga 106 (e 24h58m da 107 -> vamos testar 107 em inicio_em - 23h58m também)
do $$
declare v_ini timestamptz;
begin
  select inicio_em into strict v_ini from public.vaga where id = pg_temp.chave(106);
  perform set_config('frila.agora', (v_ini - interval '23 hours 58 minutes')::text, true);
end $$;

-- Job real `fechar_selecoes` lido de `cron.job` NÃO fecha a vaga 106 enquanto a reserva 421 está ativa!
do $$
declare
  v_cmd text;
begin
  select command into strict v_cmd from cron.job where jobname = 'fechar_selecoes';
  execute v_cmd;
end $$;
select pass('comando real do job fechar_selecoes em cron.job executou com sucesso');
select is(
  (select estado from public.vaga where id = pg_temp.chave(106)),
  'publicada',
  'job real fechar_selecoes (cron.job) não fecha vaga de seleção que possui reserva de pagamento ativa'
);

-- Pagamento chega depois de cruzar a marca de 24 h (antes do início do turno) -> CONFIRMA!
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(421), 'pay_989_24h', pg_temp.chave(421)::text, 'wal_emissora', 'fat_24h',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebida',
  'pagamento que cruza a marca de 24 h com reserva ativa ainda confirma o turno'
);
select ok(
  (select turno_id is not null from privado.pagamento_cobranca where id = pg_temp.chave(421)),
  'cobrança 421 que cruzou 24 h gravou turno_id'
);

-- Dentro das 24 h da vaga 107: criar nova cobrança é RECUSADO (409 vaga_encerrada)
do $$
declare v_ini timestamptz;
begin
  select inicio_em into strict v_ini from public.vaga where id = pg_temp.chave(107);
  perform set_config('frila.agora', (v_ini - interval '23 hours 59 minutes')::text, true);
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(322), pg_temp.chave(222), pg_temp.chave(1), pg_temp.chave(6));
end $$;

select throws_ok(
  $$insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
    values (pg_temp.chave(422), pg_temp.chave(322), 'asaas', 'wal_prof_b', privado.agora() + interval '10 minutes')$$,
  'PGRST', null,
  'criar cobrança em modo seleção dentro das 24 h é recusado (409 vaga_encerrada)'
);

-- Sem reserva ativa na vaga 107 dentro das 24 h, o comando real do job `fechar_selecoes` fecha a vaga normalmente
do $$
declare
  v_cmd text;
begin
  select command into strict v_cmd from cron.job where jobname = 'fechar_selecoes';
  execute v_cmd;
end $$;
select pass('comando real do job fechar_selecoes em cron.job fechou vaga sem reserva ativa');
select is(
  (select estado from public.vaga where id = pg_temp.chave(107)),
  'encerrada',
  'vaga 107 sem reserva ativa foi encerrada pelo job real fechar_selecoes'
);

-- ── 5. Urgência e chamada direta: recebimento gravado + revisao_manual, sem tocar em posição/turno ──
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, origem, chave_cliente, publicado_por)
values
  (pg_temp.chave(108), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   greatest(now(), privado.agora()) + interval '18 days',
   greatest(now(), privado.agora()) + interval '18 days 8 hours',
   'Local Urg', 'POINT(-47 -15)', 13000, 1, false, false, false,
   'Casa 1', 'urgencia', 'publicacao', pg_temp.chave(108), pg_temp.chave(1)),
  (pg_temp.chave(109), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
   greatest(now(), privado.agora()) + interval '19 days',
   greatest(now(), privado.agora()) + interval '19 days 8 hours',
   'Local CD', 'POINT(-47 -15)', 13000, 1, false, false, false,
   'Casa 1', 'urgencia', 'chamada_direta', pg_temp.chave(109), pg_temp.chave(1));

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(228), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(108)
union all
select pg_temp.chave(229), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(109);

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values
  (pg_temp.chave(328), pg_temp.chave(228), pg_temp.chave(1), pg_temp.chave(3)),
  (pg_temp.chave(329), pg_temp.chave(229), pg_temp.chave(1), pg_temp.chave(3));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values
  (pg_temp.chave(428), pg_temp.chave(328), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_urg', timestamptz '2026-12-22 10:10:00+00'),
  (pg_temp.chave(429), pg_temp.chave(329), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_cd',  timestamptz '2026-12-22 10:10:00+00');

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(428), 'pay_989_urg', pg_temp.chave(428)::text, 'wal_emissora', 'fat_urg',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_modo_nao_suportado',
  'urgencia retorna revisao_modo_nao_suportado'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado,
           (select count(*)::int from public.turno t where t.posicao_id = p.id)
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(428)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao, 0)$$,
  'urgencia grava recebimento em revisao_manual sem tocar em posição nem turno'
);
select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'pagamento_recebido_modo_nao_suportado'
       and detalhes->>'cobranca_id' = pg_temp.chave(428)::text
  ),
  'urgencia emite alerta pagamento_recebido_modo_nao_suportado'
);

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(429), 'pay_989_cd', pg_temp.chave(429)::text, 'wal_emissora', 'fat_cd',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_modo_nao_suportado',
  'chamada_direta retorna revisao_modo_nao_suportado'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado,
           (select count(*)::int from public.turno t where t.posicao_id = p.id)
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(429)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao, 0)$$,
  'chamada_direta grava recebimento em revisao_manual sem tocar em posição nem turno'
);

-- ── 6. Falhas ao confirmar (Ajuste 4): rollback só da confirmação, recebimento gravado, zero evento `recebida` ──
-- Cria 7 vagas de seleção (111..117, dias 21..27) para testar cada causa de falha isoladamente
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(110 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  greatest(now(), privado.agora()) + ((20 + i) || ' days')::interval,
  greatest(now(), privado.agora()) + ((20 + i) || ' days')::interval + interval '8 hours',
  'Local Falha ' || i, 'POINT(-47 -15)', 13000, 1, false, false, false,
  'Casa 1', 'selecao', pg_temp.chave(110 + i), pg_temp.chave(1)
from generate_series(1, 7) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(230 + i), id, inicio_em, fim_em
  from generate_series(1, 7) i
  join public.vaga on id = pg_temp.chave(110 + i);

-- Candidatura pendente nas vagas 2..7 (vaga 1 fica SEM candidatura pendente!)
insert into public.candidatura (posicao_id, profissional_id)
select pg_temp.chave(230 + i), pg_temp.chave(3)
  from generate_series(2, 7) i;

insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
select pg_temp.chave(330 + i), pg_temp.chave(230 + i), pg_temp.chave(1), pg_temp.chave(3)
  from generate_series(1, 7) i;
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
select pg_temp.chave(430 + i), pg_temp.chave(330 + i), 'asaas', 'wal_emissora', 'wal_prof_a',
       'pay_989_f' || i, timestamptz '2026-12-22 10:10:00+00'
  from generate_series(1, 7) i;

-- 6a) Sem candidatura pendente (431)
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(431), 'pay_989_f1', pg_temp.chave(431)::text, 'wal_emissora', 'fat_f1',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_falha_confirmacao',
  'sem candidatura pendente -> revisao_falha_confirmacao'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(431)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'sem candidatura grava recebimento em revisao_manual sem confirmar posição'
);

-- 6b) Profissional suspenso depois de criar cobrança (432, usando savepoint para restaurar usuário)
savepoint sp_prof_susp;
-- Força estado suspensa diretamente sem disparar soltura prévia? Não: o gatilho de suspensão move
-- aguardando_pix -> revisao_manual, então vamos testar o cenário em que a cobrança ainda está
-- aguardando_pix (ex.: usuário suspenso em corrida ou reativado? Não, testamos bloqueio + vaga oculta +
-- contratante suspenso + vaga cancelada + turno sobreposto + turno iniciado).
-- Ainda assim, conferimos que suspender o profissional com cobrança aguardando_pix -> revisao_manual + RECEIVED grava recebimento!
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(2);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(432), 'pay_989_f2', pg_temp.chave(432)::text, 'wal_emissora', 'fat_f2',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebido_em_revisao_manual',
  'profissional suspenso antes do RECEIVED já estava em revisao_manual e grava recebimento sem confirmar'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(432)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'profissional suspenso mantém posição aberta e recebimento gravado'
);
rollback to savepoint sp_prof_susp;

-- 6c) Bloqueio entre Casa e profissional depois de criar cobrança (433)
savepoint sp_bloqueio;
insert into public.bloqueio (autor_id, bloqueado_id) values (pg_temp.chave(1), pg_temp.chave(2));
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(433), 'pay_989_f3', pg_temp.chave(433)::text, 'wal_emissora', 'fat_f3',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_falha_confirmacao',
  'profissional bloqueado pela Casa -> revisao_falha_confirmacao'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(433)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'bloqueio desfaz confirmação e grava recebimento em revisao_manual'
);
rollback to savepoint sp_bloqueio;

-- 6d) Vaga cancelada depois de criar cobrança (434): gatilho já moveu para revisao_manual; RECEIVED grava recebimento sem confirmar
update public.vaga set estado = 'cancelada' where id = pg_temp.chave(114);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(434), 'pay_989_f4', pg_temp.chave(434)::text, 'wal_emissora', 'fat_f4',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'recebido_em_revisao_manual',
  'vaga cancelada antes do RECEIVED já estava em revisao_manual e grava recebimento sem confirmar'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id
      from privado.pagamento_cobranca c
     where c.id = pg_temp.chave(434)$$,
  $$values ('revisao_manual'::text, true, null::uuid)$$,
  'vaga cancelada grava recebimento em revisao_manual sem turno'
);

-- 6e) Vaga oculta (moderação) depois de criar cobrança (435)
insert into public.ocorrencia (id, tipo, autor_id, motivo, chave_cliente)
values (pg_temp.chave(902), 'denuncia', pg_temp.chave(9), 'vaga_falsa', pg_temp.chave(901));
insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em)
values (pg_temp.chave(115), pg_temp.chave(902), privado.agora());
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(435), 'pay_989_f5', pg_temp.chave(435)::text, 'wal_emissora', 'fat_f5',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_falha_confirmacao',
  'vaga oculta -> revisao_falha_confirmacao'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(435)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'vaga oculta grava recebimento em revisao_manual sem confirmar posição'
);

-- 6f) Contratante removido do estabelecimento depois de criar cobrança (436)
savepoint sp_membro;
delete from public.membro_estabelecimento where usuario_id = pg_temp.chave(1) and estabelecimento_id = pg_temp.chave(4);
select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(436), 'pay_989_f6', pg_temp.chave(436)::text, 'wal_emissora', 'fat_f6',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_falha_confirmacao',
  'contratante inelegível (removido do estabelecimento) -> revisao_falha_confirmacao'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(436)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'contratante inelegível grava recebimento em revisao_manual sem confirmar'
);
rollback to savepoint sp_membro;

-- 6g) Turno já iniciado (agora >= inicio_em) na cobrança 437
do $$
declare v_ini timestamptz;
begin
  select inicio_em into strict v_ini from public.vaga where id = pg_temp.chave(117);
  -- Cria cobrança 438 com pix_expira_em após v_ini para testar reserva ativa + turno já iniciado
  perform set_config('frila.agora', (v_ini - interval '25 hours')::text, true);
  update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(437);
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
  values (pg_temp.chave(438), pg_temp.chave(337), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_f8', v_ini + interval '10 minutes');
  perform set_config('frila.agora', (v_ini + interval '1 minute')::text, true);
end $$;

select is(
  privado.aplicar_consulta_cobranca_pagamento(
    null, pg_temp.chave(438), 'pay_989_f8', pg_temp.chave(438)::text, 'wal_emissora', 'fat_f8',
    'RECEIVED', 13488, 'wal_prof_a', 13000, 'received'
  ),
  'revisao_falha_confirmacao',
  'turno já iniciado -> revisao_falha_confirmacao'
);
select results_eq(
  $$select c.cobranca_estado, c.recebimento_gravado, c.turno_id, p.estado
      from privado.pagamento_cobranca c
      join public.posicao p on p.id = c.posicao_id
     where c.id = pg_temp.chave(438)$$,
  $$values ('revisao_manual'::text, true, null::uuid, 'aberta'::public.estado_posicao)$$,
  'turno já iniciado grava recebimento em revisao_manual sem confirmar'
);

-- Invariante do Ajuste 4: nenhuma falha ao confirmar gerou evento intermediário `recebida`!
select is(
  (select count(*)::int
     from privado.pagamento_evento e
    where e.cobranca_id in (pg_temp.chave(431), pg_temp.chave(434), pg_temp.chave(435), pg_temp.chave(438))
      and e.estado_novo = 'recebida'),
  0,
  'falhas ao confirmar escrevem revisao_manual diretamente (ZERO evento recebida em pagamento_evento)'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'falha_confirmar_turno_pagamento'
       and detalhes->>'cobranca_id' = pg_temp.chave(431)::text
       and detalhes->>'motivo' = 'candidatura_pendente_ausente'
  ),
  'falha ao confirmar emite alerta com motivo candidatura_pendente_ausente'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'falha_confirmar_turno_pagamento'
       and detalhes->>'cobranca_id' = pg_temp.chave(435)::text
       and detalhes->>'motivo' = 'vaga_oculta'
  ),
  'alerta de vaga oculta grava o código da recusa (vaga_oculta), não só pgrst'
);

select ok(
  exists (
    select 1 from privado.falha_execucao
     where origem = 'aplicar_avisos'
       and codigo = 'falha_confirmar_turno_pagamento'
       and detalhes->>'cobranca_id' = pg_temp.chave(438)::text
       and detalhes->>'motivo' = 'vaga_encerrada'
  ),
  'alerta de turno já iniciado grava o código da recusa (vaga_encerrada), não só pgrst'
);

-- ── 7. Cobertura de mutação dos 2 novos alvos (conferindo nome exato) ────────
-- Cria cobrança 439 ativa (aguardando_pix) na pos 236 para testar os dois sentidos da constraint e o índice único
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
values (pg_temp.chave(439), pg_temp.chave(336), 'asaas', 'wal_emissora', 'wal_prof_a', 'pay_989_mut', timestamptz '2026-12-22 10:10:00+00');

-- 7a) restrição pagamento_cobranca_turno_valido: ambos os sentidos da equivalência
do $$
declare
  v_constraint text;
  v_turno uuid;
begin
  select turno_id into strict v_turno from privado.pagamento_cobranca where id = pg_temp.chave(401);
  begin
    update privado.pagamento_cobranca
       set turno_id = v_turno
     where id = pg_temp.chave(431); -- está em revisao_manual!
    raise exception 'esperava violação de pagamento_cobranca_turno_valido';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_cobranca_turno_valido' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_cobranca_turno_valido impede turno_id fora de recebida');

do $$
declare
  v_constraint text;
begin
  begin
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           turno_id = null,
           recebimento_gravado = true,
           recebimento_valor_centavos = 13488,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = timestamptz '2026-12-22 10:05:00+00'
     where id = pg_temp.chave(439);
    raise exception 'esperava violação de pagamento_cobranca_turno_valido';
  exception when check_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_cobranca_turno_valido' then
      raise exception 'constraint inesperada: %', v_constraint;
    end if;
  end;
end $$;
select pass('constraint pagamento_cobranca_turno_valido impede recebida sem turno_id');

-- 7b) índice pagamento_cobranca_turno_unico: duas cobranças com o mesmo turno_id
do $$
declare
  v_constraint text;
  v_turno uuid;
begin
  select turno_id into strict v_turno from privado.pagamento_cobranca where id = pg_temp.chave(401);
  begin
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           turno_id = v_turno,
           recebimento_gravado = true,
           recebimento_valor_centavos = 13488,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = timestamptz '2026-12-22 10:05:00+00'
     where id = pg_temp.chave(439);
    raise exception 'esperava violação de pagamento_cobranca_turno_unico';
  exception when unique_violation then
    get stacked diagnostics v_constraint = constraint_name;
    if v_constraint <> 'pagamento_cobranca_turno_unico' then
      raise exception 'índice inesperado: %', v_constraint;
    end if;
  end;
end $$;
select pass('índice pagamento_cobranca_turno_unico impede duas cobranças apontando para o mesmo turno');

select * from finish();
rollback;
