-- 970_cancelar_vaga_poupa_quem_chegou.sql
--
-- Cancelar a vaga fecha o que resta dela e poupa quem já tem a presença confirmada ou a saída registrada (20261224242000).
--   Vaga 31, das 21:00 às 02:00: 11 presença confirmada, 12 chegou e a casa não confirmou, 13 não chegou, 14 saiu com a chegada por
--   confirmar, um lugar aberto com a candidatura da 15 e uma chamada aberta para a 16.
--   Vaga 32: só a 17, confirmada pela casa.   Vaga 33: ninguém chegou.   Vaga 34: a 18, de outra casa: ninguém mexe.
--   Vaga 35: só a 10, que saiu com a chegada por confirmar.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-970';
select plan(27);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 5 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c970-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa 970 ' || n, '9700000000012' || n, 'food_service', 'Rua Sintética 970', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from generate_series(1, 2) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(3), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(10, 19) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(casa), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'Rua Sintética 970', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 5, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(dono), '2027-01-07 21:00+00', estado::public.estado_vaga
  from (values (31, 21, 1, 'publicada'), (32, 21, 1, 'preenchida'), (33, 21, 1, 'preenchida'), (34, 22, 2, 'preenchida'), (35, 21, 1, 'preenchida')) v(n, casa, dono, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4000 + n), g.id, g.inicio_em, g.fim_em, 'confirmada', pg_temp.id(100 + n), g.inicio_em - interval '3 days'
  from (values (10, 35), (11, 31), (12, 31), (13, 31), (14, 31), (17, 32), (18, 34), (19, 33)) p(n, v) join public.vaga g on g.id = pg_temp.id(p.v);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(4099), id, inicio_em, fim_em from public.vaga where id = pg_temp.id(31);
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5000 + n), pg_temp.id(4000 + n), 15000 from unnest(array[10, 11, 12, 13, 14, 17, 18, 19]) n;
insert into public.candidatura (id, posicao_id, profissional_id, estado) values (pg_temp.id(6015), pg_temp.id(4099), pg_temp.id(115), 'pendente');
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, criada_em, chave, estado)
values (pg_temp.id(7016), pg_temp.id(31), pg_temp.id(116), pg_temp.id(21), pg_temp.id(1), '2027-01-12 01:00+00', '2027-01-11 12:00+00', gen_random_uuid(), 'aberta');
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
  return coalesce((r ->> 'code') || ' ' || coalesce(r ->> 'details', '-'), 'ok ' || coalesce(r ->> 'estado', '-') || ' ' || coalesce(r ->> 'posicoes_canceladas', '-'));
end $$;
create function pg_temp.cancelar(conta int, v int) returns text language sql as
  $$ select pg_temp.como(conta, format($q$ select public.cancelar_vaga(%L, 'Motivo sintético') $q$, pg_temp.id(v))) $$;
create function pg_temp.chegar(n int) returns text language sql as
  $$ select pg_temp.como(n, format('select public.fazer_checkin(%L, 300, %L)', pg_temp.id(5000 + n), privado.agora())) $$;
create function pg_temp.confirmar(casa int, n int) returns text language sql as
  $$ select pg_temp.como(casa, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(5000 + n))) $$;
create function pg_temp.pos(n int) returns text language sql as $$ select estado || ' ' || falta from public.posicao where id = pg_temp.id(4000 + n) $$;
create function pg_temp.avisos(n int) returns int language sql as
  $$ select count(*)::int from public.notificacao where usuario_id = pg_temp.id(n) and tipo in ('cancelamento', 'chamada_cancelada') $$;

select pg_temp.agora('2027-01-11 20:30:00');
select is((select count(*)::int from unnest(array[10, 11, 12, 14, 17, 18]) n where pg_temp.chegar(n) like 'ok%'), 6, 'partida: seis chegam meia hora antes');
select is(pg_temp.confirmar(1, 11) || pg_temp.confirmar(1, 17) || pg_temp.confirmar(2, 18), 'ok - -ok - -ok - -', 'e a casa confirma três');
select pg_temp.agora('2027-01-11 22:00:00');
select is((select count(*)::int from unnest(array[10, 14]) n where pg_temp.como(n, format('select public.fazer_checkout(%L, 30, %L)', pg_temp.id(5000 + n), privado.agora())) like 'ok%'), 2, 'duas saem com a chegada por confirmar');

-- ── A. No meio do turno, com gente presente ────────────────────────────────────
select is(pg_temp.cancelar(1, 31), 'ok preenchida 3', 'A1 a vaga se fecha: saem a chegada por confirmar, quem não chegou e o lugar aberto');
select is(pg_temp.pos(11), 'confirmada false', 'A2 quem tem a presença confirmada segue no turno');
select is(pg_temp.pos(14), 'confirmada false', 'A3 e quem já saiu também');
select is(pg_temp.pos(12) || ' ' || pg_temp.pos(13), 'cancelada false cancelada false', 'A4 os outros dois saem, sem falta');
select is((select estado::text from public.posicao where id = pg_temp.id(4099)), 'cancelada', 'A5 o lugar aberto fecha');
select is(pg_temp.avisos(11) + pg_temp.avisos(14), 0, 'A6 quem está no turno não recebe aviso de cancelamento');
select is(pg_temp.avisos(12) * 10 + pg_temp.avisos(13), 11, 'A7 quem saiu recebe um cada');
select is((select estado::text from public.candidatura where id = pg_temp.id(6015)), 'expirada', 'A8 a candidatura pendente expira');
select is((select estado from public.chamada where id = pg_temp.id(7016)) || pg_temp.avisos(16), 'encerrada1', 'A9 a chamada aberta se encerra, com aviso');
select is((select count(*)::int from public.ocorrencia o where o.posicao_id in (pg_temp.id(4011), pg_temp.id(4014))), 0, 'A10 nada fica registrado contra o turno poupado');
select is(pg_temp.cancelar(1, 31), 'ok preenchida 3', 'A11 o reenvio pela mesma pessoa responde igual');
select is(pg_temp.avisos(12) * 10 + pg_temp.avisos(13), 11, 'A12 e não avisa de novo');
select is(pg_temp.cancelar(3, 31), 'posicao_nao_cancelavel presenca_confirmada', 'A13 outra pessoa da casa lê que não há o que cancelar');

-- ── B. Só gente presente ───────────────────────────────────────────────────────
select is(pg_temp.cancelar(1, 32), 'posicao_nao_cancelavel presenca_confirmada', 'B1 a vaga inteira com presença confirmada não se cancela');
select is(pg_temp.pos(17) || ' ' || (select estado from public.vaga where id = pg_temp.id(32)), 'confirmada false preenchida', 'B2 e nada muda');
select is(pg_temp.cancelar(1, 35), 'posicao_nao_cancelavel presenca_confirmada', 'B3 nem a vaga de quem já saiu, mesmo sem a casa confirmar a chegada');

-- ── C. Ninguém presente: como antes ────────────────────────────────────────────
select is(pg_temp.cancelar(1, 33), 'ok cancelada 1', 'C1 a vaga vai a cancelada');
select is(pg_temp.pos(19) || pg_temp.avisos(19), 'cancelada false1', 'C2 com o turno cancelado e o aviso');
select is(pg_temp.cancelar(1, 33), 'ok cancelada 1', 'C3 e o reenvio responde igual');

-- ── D. O fim do turno ──────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 02:05:00');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'D1 o fechamento roda');
select is(concat_ws(' ', pg_temp.pos(11), pg_temp.pos(14), pg_temp.pos(17), pg_temp.pos(18)), 'cumprida false cumprida false cumprida false cumprida false', 'D2 os turnos poupados terminam cumpridos');
select is((select string_agg(estado::text, ' ' order by id) from public.vaga where id in (pg_temp.id(31), pg_temp.id(32), pg_temp.id(33))), 'encerrada encerrada cancelada', 'D3 e as vagas deles, encerradas');
select is((select count(*)::int from public.notificacao where tipo = 'avaliacao_disponivel' and referencia_id = pg_temp.id(5011)), 3, 'D4 a avaliação se abre para a pessoa e para as duas da casa');
select is((select taxa_comparecimento || ' ' || turnos_realizados from public.profissional where id = pg_temp.id(111)), '1.000 1', 'D5 e o turno conta para a pessoa');
select * from finish();
rollback;
