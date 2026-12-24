-- 968_cancelar_com_presenca_confirmada.sql
--
-- Com a presença confirmada ou a saída registrada, o turno não se cancela mais (20261224240000).
--   Turno das 21:00 às 02:00. Cada pessoa tem um turno cumprido na semana anterior: taxa 1,000, e 0,500 com uma falta.
--   11 a 13 chegam às 20:30 e a casa confirma    14 chega e a casa não confirma    15 não chega    16 sai com a chegada por confirmar
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-968';
select plan(20);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c968-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 14, 15, 16]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 968', '96800000000121', 'food_service', 'Rua Sintética 968', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 16) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), ini, ini + interval '5 hours', 'Rua Sintética 968', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 6, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), ini - interval '4 days', estado::public.estado_vaga
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz, 'encerrada'), (32, '2027-01-11 21:00:00+00', 'preenchida')) v(n, ini, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + n), g.id, g.inicio_em, g.fim_em, case v when 31 then 'cumprida' else 'confirmada' end::public.estado_posicao, pg_temp.id(100 + n), g.inicio_em - interval '3 days'
  from unnest(array[31, 32]) v join public.vaga g on g.id = pg_temp.id(v) cross join generate_series(11, 16) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(v * 1000 + n), pg_temp.id(v * 100 + n), 15000, case v when 31 then 'verificado' else 'pendente' end::public.verificacao_turno,
       case v when 31 then '2027-01-04 21:00:00+00'::timestamptz end, case v when 31 then 'geolocalizado' end::public.tipo_registro, case v when 31 then 20 end
  from unnest(array[31, 32]) v cross join generate_series(11, 16) n;
create function pg_temp.como(conta int, sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := sqlerrm::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return coalesce((r ->> 'code') || ' ' || coalesce(r ->> 'details', '-'), 'ok falta=' || coalesce(r ->> 'falta', '?'));
end $$;
create function pg_temp.cancelar(conta int, n int) returns text language sql as
  $$ select pg_temp.como(conta, format($q$ select public.cancelar_posicao(%L, 'Motivo sintético') $q$, pg_temp.id(3200 + n))) $$;
create function pg_temp.taxa(n int) returns numeric language sql as $$ select taxa_comparecimento from public.profissional where id = pg_temp.id(100 + n) $$;

-- A chegada e a confirmação da casa, pelas operações de verdade.
select pg_temp.agora('2027-01-11 20:30:00');
select is((select count(*)::int from unnest(array[11, 12, 13, 14, 16]) n where pg_temp.como(n, format('select public.fazer_checkin(%L, 30, %L)', pg_temp.id(32000 + n), privado.agora())) like 'ok%'), 5, 'partida: cinco chegam meia hora antes');
select is((select count(*)::int from unnest(array[11, 12, 13]) n where pg_temp.como(1, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(32000 + n))) like 'ok%'), 3, 'e a casa confirma três');
select is((select array_agg(verificacao::text order by id) from public.turno where id in (pg_temp.id(32011), pg_temp.id(32014))), array['verificado', 'pendente'], 'uma presença confirmada, outra por confirmar');
create temp table avisos as select count(*) as n from public.notificacao where tipo = 'cancelamento';

-- ── A. Presença confirmada, antes do início ────────────────────────────────────
select is(pg_temp.cancelar(11, 11), 'posicao_nao_cancelavel presenca_confirmada', 'A1 a pessoa não cancela');
select is(pg_temp.cancelar(1, 11), 'posicao_nao_cancelavel presenca_confirmada', 'A2 nem a casa');
select ok((select estado = 'confirmada' and not falta from public.posicao where id = pg_temp.id(3211)), 'A3 o turno segue confirmado e sem falta');
select is(pg_temp.taxa(11), 1.000, 'A4 e a taxa não muda');
select is((select count(*)::int from public.ocorrencia where posicao_id = pg_temp.id(3211)), 0, 'A5 nenhum cancelamento fica registrado');
select is((select count(*) from public.notificacao where tipo = 'cancelamento'), (select n from avisos), 'A6 ninguém é avisado');

-- ── B. Chegada por confirmar, e quem não chegou ────────────────────────────────
select is(pg_temp.cancelar(14, 14), 'ok falta=true', 'B1 com a chegada por confirmar, a pessoa ainda pode avisar que não vai, com a falta de sempre');
select is(pg_temp.cancelar(15, 15), 'ok falta=true', 'B2 e quem não chegou também');
select is(pg_temp.taxa(14), 0.500, 'B3 a falta conta como antes');

-- ── C. Depois do início ────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 22:00:00');
select is(pg_temp.cancelar(12, 12), 'posicao_nao_cancelavel presenca_confirmada', 'C1 no meio do turno, com a presença confirmada, também não');
select is((select count(*)::int from unnest(array[13, 16]) n where pg_temp.como(n, format('select public.fazer_checkout(%L, 30, %L)', pg_temp.id(32000 + n), privado.agora())) like 'ok%'), 2, 'C2 duas registram a saída');
select is(pg_temp.cancelar(13, 13), 'posicao_nao_cancelavel presenca_confirmada', 'C3 depois da saída, não');
select is(pg_temp.cancelar(16, 16), 'posicao_nao_cancelavel presenca_confirmada', 'C4 nem se a casa ainda não confirmou a chegada de quem já saiu');

-- ── D. O resto não muda ────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 02:05:00');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'D1 o fechamento roda');
select is((select array_agg(estado::text order by id) from public.posicao where id in (pg_temp.id(3211), pg_temp.id(3212), pg_temp.id(3213))), array_fill('cumprida'::text, array[3]), 'D2 os três turnos com presença terminam cumpridos');
select is(pg_temp.cancelar(11, 11), 'posicao_nao_cancelavel -', 'D3 cumprido, a recusa é a de antes');
select is(pg_temp.cancelar(14, 14), 'ok falta=true', 'D4 reenviar um cancelamento feito continua respondendo o mesmo');
select * from finish();
rollback;
