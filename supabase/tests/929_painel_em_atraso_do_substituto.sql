-- 929_painel_em_atraso_do_substituto.sql
--
-- `painel_estabelecimento.em_atraso` e `reabrir_por_atraso` usam o MESMO limiar (cartão z4JBxNcv).
--
-- O painel marcava `em_atraso` 15 minutos depois do INÍCIO; `reabrir_por_atraso` recusa até 15 minutos depois de
-- `greatest(inicio_em, confirmado_em)`. O substituto que confirma depois do início fazia o app oferecer "Reabrir vaga"
-- num momento em que o servidor respondia `reabertura_antes_da_tolerancia`.
--
--   substituto  início 18:00, confirmado 18:10: não está em atraso aos 18:20 nem aos 18:24:59; está a partir de 18:25:00
--               (15 min da confirmação), e nesse instante `reabrir_por_atraso` aceita; aos 18:24:59 ainda recusa.
--   caso comum  início 18:00, confirmado na véspera: o limiar segue sendo 18:15:00 (sem mudança).
--
-- Prefixo de IDs: c9290000-0000-4000-8000-0000000000xx. Relógio parado em `frila.agora`.

begin;
set local frila.agendador_secret = 'segredo-de-teste';
select plan(10);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-11-12 18:20:00+00', true);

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

create function pg_temp.por(conta uuid, sql text) returns text
language sql as $$
  select format('select pg_temp.como(%L, %L)', conta, sql);
$$;

create function pg_temp.erro(codigo text, detalhe text default null) returns text
language sql as $$
  select format('{"code" : "%s", "message" : "%s", "details" : %s, "hint" : null}',
                codigo, codigo, coalesce('"' || detalhe || '"', 'null'));
$$;

-- `em_atraso` da posição, lido do painel como o gestor da casa.
create function pg_temp.em_atraso(posicao uuid) returns text
language sql as $$
  select p->>'em_atraso'
    from jsonb_array_elements(
           pg_temp.como('c9290000-0000-4000-8000-000000000001',
                        $q$ select public.painel_estabelecimento('c9290000-0000-4000-8000-000000000010',
                                                                 '2026-11-12 00:00:00+00', '2026-11-13 00:00:00+00') $q$)->'vagas') v,
         jsonb_array_elements(v->'posicoes') p
   where p->>'id' = posicao::text;
$$;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', c.id, 'authenticated', 'authenticated', c.email,
       '2026-10-01 10:00:00+00', '{"provider":"email"}'::jsonb, '{}'::jsonb,
       '2026-10-01 10:00:00+00', '2026-10-01 10:00:00+00', false, false
  from (values ('c9290000-0000-4000-8000-000000000001'::uuid, 'ze@barze929.test'),
               ('c9290000-0000-4000-8000-000000000002'::uuid, 'ana@prof929.test'),
               ('c9290000-0000-4000-8000-000000000003'::uuid, 'duda@prof929.test')) as c(id, email);

insert into public.usuario (id, perfil, estado, nome, telefone, email, nascimento, termos_versao, termos_aceite_em) values
  ('c9290000-0000-4000-8000-000000000001', 'contratante',  'ativa', 'Zé',   '+5561992900001', 'ze@barze929.test',   '1980-01-01', '2026-09-22', '2026-10-01 10:00:00+00'),
  ('c9290000-0000-4000-8000-000000000002', 'profissional', 'ativa', 'Ana',  '+5561992900002', 'ana@prof929.test',   '1995-05-10', '2026-09-22', '2026-10-01 10:00:00+00'),
  ('c9290000-0000-4000-8000-000000000003', 'profissional', 'ativa', 'Duda', '+5561992900003', 'duda@prof929.test',  '1994-04-12', '2026-09-22', '2026-10-01 10:00:00+00');

insert into public.profissional (id, usuario_id, ponto_base, turnos_realizados, taxa_comparecimento) values
  ('c9290000-0000-4000-8000-000000000020', 'c9290000-0000-4000-8000-000000000002', 'POINT(-47.88 -15.79)'::extensions.geography, 2, 1.000),
  ('c9290000-0000-4000-8000-000000000030', 'c9290000-0000-4000-8000-000000000003', 'POINT(-47.87 -15.78)'::extensions.geography, 1, 1.000);

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto) values
  ('c9290000-0000-4000-8000-000000000010', 'Bar do Zé 929', '92900000000101', 'food_service', 'CLN 201 Bloco A',
   'POINT(-47.8840 -15.7960)'::extensions.geography);

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  ('c9290000-0000-4000-8000-000000000001', 'c9290000-0000-4000-8000-000000000010', 'administrador');

-- Vaga de 12/11, 18h..23h, duas posições preenchidas: o substituto (confirmou às 18:10, já com o turno em andamento) e
-- a pessoa do caso comum (confirmou na véspera).
insert into public.vaga (
  id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
  exige_material_proprio, responsavel_local, modo, estado,
  chave_cliente, publicado_por, publicado_em
) values (
  'c9290000-0000-4000-8000-000000000100',
  'c9290000-0000-4000-8000-000000000010',
  (select id from public.funcao where ativo is true limit 1),
  '2026-11-12 18:00:00+00', '2026-11-12 23:00:00+00', 'CLN 201 Bloco A',
  'POINT(-47.8840 -15.7960)'::extensions.geography, 18000, 2,
  true, false, false, 'Seu Zé', 'urgencia', 'preenchida',
  'c9290000-0000-4000-8000-000000000900'::uuid,
  'c9290000-0000-4000-8000-000000000001'::uuid,
  '2026-11-07 10:00:00+00'
);

insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em) values
  ('c9290000-0000-4000-8000-000000000201', 'c9290000-0000-4000-8000-000000000100',
   '2026-11-12 18:00:00+00', '2026-11-12 23:00:00+00', 'confirmada',
   'c9290000-0000-4000-8000-000000000030', '2026-11-12 18:10:00+00'),
  ('c9290000-0000-4000-8000-000000000202', 'c9290000-0000-4000-8000-000000000100',
   '2026-11-12 18:00:00+00', '2026-11-12 23:00:00+00', 'confirmada',
   'c9290000-0000-4000-8000-000000000020', '2026-11-11 12:00:00+00');

insert into public.turno (id, posicao_id, checkin_tipo, checkin_em, checkin_distancia_m, verificacao, valor_acordado_centavos, checkin_confirmado_em) values
  ('c9290000-0000-4000-8000-000000000301', 'c9290000-0000-4000-8000-000000000201', null, null, null, 'pendente', 18000, null),
  ('c9290000-0000-4000-8000-000000000302', 'c9290000-0000-4000-8000-000000000202', null, null, null, 'pendente', 18000, null);

-- ── Substituto confirmado às 18:10 ────────────────────────────────────────────

-- 18:20 = 10 min da confirmação, 20 min do início: o servidor ainda recusaria reabrir, então o painel não pode estar em atraso.
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000201'), 'false',
  'substituto confirmado 10 min depois do inicio: aos 20 min de turno NAO esta em_atraso');

select set_config('frila.agora', '2026-11-12 18:24:59+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000201'), 'false',
  'substituto: a 14m59s da confirmacao (18:24:59) ainda nao esta em_atraso');

select throws_ok(
  pg_temp.por('c9290000-0000-4000-8000-000000000001', $$ select public.reabrir_por_atraso('c9290000-0000-4000-8000-000000000201'::uuid) $$),
  'PGRST',
  pg_temp.erro('reabertura_antes_da_tolerancia'),
  'substituto: a 14m59s da confirmacao reabrir_por_atraso recusa com 422 reabertura_antes_da_tolerancia'
);

select set_config('frila.agora', '2026-11-12 18:25:00+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000201'), 'true',
  'substituto: a 15m00s da confirmacao (18:25:00) esta em_atraso');

-- 26 min de turno (18:26): em atraso, e o botão "Reabrir vaga" que o painel justifica passa a funcionar.
select set_config('frila.agora', '2026-11-12 18:26:00+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000201'), 'true',
  'substituto: aos 26 min de turno esta em_atraso');

select is(
  (pg_temp.como('c9290000-0000-4000-8000-000000000001', $$ select public.reabrir_por_atraso('c9290000-0000-4000-8000-000000000201'::uuid) $$)->>'reaberta')::boolean,
  true,
  'substituto: nesse momento reabrir_por_atraso aceita'
);

-- ── Caso comum: confirmado antes do início, limiar segue sendo início + 15 min ────────────────────────────────────────

select set_config('frila.agora', '2026-11-12 18:14:59+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000202'), 'false',
  'confirmado antes do inicio: a 14m59s do inicio nao esta em_atraso');

select set_config('frila.agora', '2026-11-12 18:15:00+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000202'), 'true',
  'confirmado antes do inicio: a 15m00s do inicio esta em_atraso');

select set_config('frila.agora', '2026-11-12 18:26:00+00', true);
select is(pg_temp.em_atraso('c9290000-0000-4000-8000-000000000202'), 'true',
  'confirmado antes do inicio: aos 26 min continua em_atraso');

select is(
  (pg_temp.como('c9290000-0000-4000-8000-000000000001', $$ select public.reabrir_por_atraso('c9290000-0000-4000-8000-000000000202'::uuid) $$)->>'reaberta')::boolean,
  true,
  'confirmado antes do inicio: reabrir_por_atraso aceita no mesmo momento em que o painel marca em_atraso'
);

select * from finish();
rollback;
