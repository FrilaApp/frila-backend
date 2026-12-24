-- 970_cancelar_vaga_poupa_quem_chegou.sql
--
-- Cancelar a vaga fecha o que resta dela e poupa quem já tem a presença confirmada ou a saída registrada (20261224242000).
--   Vaga 31, das 21:00 às 02:00: 11 presença confirmada, 12 chegou e a casa não confirmou, 13 não chegou, 14 saiu com a chegada por
--   confirmar, um lugar aberto com a candidatura da 15 e uma chamada aberta para a 16.
--   Vaga 32: a 17, confirmada pela casa, e a 16, que não chegou e a casa cancela à parte.   Vaga 33: ninguém chegou.   Vaga 34: a 18, de outra casa: ninguém mexe.
--   Vaga 35: só a 10, que saiu com a chegada por confirmar.
--   Antes do início, com a presença já confirmada: vaga 36 (casa 23, de uma pessoa só, que é suspensa); vaga 37 (a 21 exclui a conta);
--   vaga 38 (a 22 é suspensa); vaga 39, de seleção (a casa fecha com a 23 presente); vagas 44 e 45 (casas de uma pessoa só, que fecha
--   a vaga com gente presente e depois é excluída, ou suspensa).
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-970';
select plan(51);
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
  from (values (10, 35), (11, 31), (12, 31), (13, 31), (14, 31), (17, 32), (16, 32), (18, 34), (19, 33)) p(n, v) join public.vaga g on g.id = pg_temp.id(p.v);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(4099), id, inicio_em, fim_em from public.vaga where id = pg_temp.id(31);
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5000 + n), pg_temp.id(4000 + n), 15000 from unnest(array[10, 11, 12, 13, 14, 16, 17, 18, 19]) n;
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

-- ── Antes do início ────────────────────────────────────────────────────────────
-- Outras quatro vagas, das 21:00 às 02:00, com uma pessoa presente e outra que não chegou em cada uma.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n in (4, 5) then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c970-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[4, 5, 40, 41, 42, 43, 50, 51, 52, 53]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(23), 'Casa 970 3', '97000000000123', 'food_service', 'Rua Sintética 970', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(4), pg_temp.id(23), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[40, 41, 42, 43, 50, 51, 52, 53]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(36 + n), pg_temp.id(case n when 0 then 23 else 21 end), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'Rua Sintética 970',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Pessoa Sintética', case n when 3 then 'selecao' else 'urgencia' end::public.modo_preenchimento,
       gen_random_uuid(), pg_temp.id(case n when 0 then 4 else 1 end), '2027-01-07 21:00+00', 'preenchida' from generate_series(0, 3) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4000 + k + n), pg_temp.id(36 + n), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'confirmada', pg_temp.id(100 + k + n), '2027-01-08 21:00+00' from generate_series(0, 3) n, unnest(array[40, 50]) k;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5000 + k + n), pg_temp.id(4000 + k + n), 15000 from generate_series(0, 3) n, unnest(array[40, 50]) k;
create temp table chegadas as select n, pg_temp.chegar(n) as r from generate_series(40, 43) n;
select is((select count(*)::int from chegadas where r like 'ok%' and pg_temp.confirmar(case n when 40 then 4 else 1 end, n) like 'ok%'), 4, 'E0 quatro chegam antes do início e a casa confirma');

-- A suspensão da casa continua cancelando tudo.
select lives_ok(format('select privado.operacao_suspender_conta(%L, %L, %L)', pg_temp.id(4), 'Motivo sintético', pg_temp.id(5)), 'E1 a conta da casa é suspensa');
select is(pg_temp.pos(40) || ' ' || pg_temp.pos(50) || ' ' || (select estado from public.vaga where id = pg_temp.id(36)), 'cancelada false cancelada false cancelada', 'E2 os dois turnos e a vaga saem, com ou sem presença');
select is(pg_temp.avisos(40) + pg_temp.avisos(50), 2, 'E3 e os dois são avisados');

-- A vaga que a casa fechou não volta ao ar.
create temp table filas as select count(*) as n from pgmq.q_despacho;
select is(pg_temp.cancelar(1, 37) || ', ' || pg_temp.cancelar(1, 38) || ', ' || pg_temp.cancelar(1, 39), 'ok preenchida 1, ok preenchida 1, ok preenchida 1', 'E4 a casa fecha três vagas com uma pessoa presente em cada');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(41)), 'E5 quem foi poupada na primeira exclui a conta');
select lives_ok(format('select privado.operacao_suspender_conta(%L, %L, %L)', pg_temp.id(42), 'Motivo sintético', pg_temp.id(5)), 'E6 e a da segunda é suspensa');
select is(pg_temp.pos(41) || ' ' || pg_temp.pos(42), 'cancelada false cancelada false', 'E7 os turnos das duas saem');
select is((select string_agg(estado::text, ' ' order by id) from public.vaga where id in (pg_temp.id(37), pg_temp.id(38), pg_temp.id(39))), 'cancelada cancelada preenchida', 'E8 as vagas delas acabam, e a terceira segue com a pessoa presente');
select is((select count(*)::int from public.posicao where vaga_id in (pg_temp.id(37), pg_temp.id(38)) and estado = 'aberta'), 0, 'E9 nenhum lugar reabre');
select is((select count(*) from pgmq.q_despacho), (select n from filas), 'E10 e nenhum despacho sai');
select is(pg_temp.cancelar(1, 37), 'ok cancelada 1', 'E11 o reenvio responde com a contagem da primeira vez');
select is((select restantes || ' ' || motivo from privado.republicacao_da_selecao(pg_temp.id(39))), '0 vaga_cancelada', 'E12 a seleção fechada pela casa não oferece republicar');
select ok(not has_table_privilege('service_role', 'privado.vaga_fechada_pela_casa', 'select') and not has_table_privilege('authenticated', 'privado.vaga_fechada_pela_casa', 'select'), 'E13 ninguém lê a marca direto');

-- A casa fecha a vaga com alguém presente e, ainda antes do início, exclui a conta (44) ou é suspensa (45).
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 60 then 'profissional' else 'contratante' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c970-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[44, 45, 54, 55, 64, 65]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 970 ' || n, '9700000000' || n || '99', 'food_service', 'Rua Sintética 970', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[74, 75]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(60 + n), pg_temp.id(70 + n), 'administrador' from generate_series(4, 5) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[44, 45, 54, 55]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(80 + n), pg_temp.id(70 + n), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'Rua Sintética 970', 'POINT(-47.8822 -15.7942)',
       'Plano Piloto', 15000, 2, true, false, false, 'Pessoa Sintética', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(), pg_temp.id(60 + n), '2027-01-07 21:00+00', 'preenchida' from generate_series(4, 5) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4000 + k + n), pg_temp.id(80 + n), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'confirmada', pg_temp.id(100 + k + n), '2027-01-08 21:00+00' from generate_series(4, 5) n, unnest(array[40, 50]) k;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5000 + k + n), pg_temp.id(4000 + k + n), 15000 from generate_series(4, 5) n, unnest(array[40, 50]) k;
create temp table chegadas2 as select n, pg_temp.chegar(40 + n) as r from generate_series(4, 5) n;
select is((select count(*)::int from chegadas2 where r like 'ok%' and pg_temp.confirmar(60 + n, 40 + n) like 'ok%'), 2, 'F0 uma pessoa chega em cada vaga e a casa confirma');
select is(pg_temp.cancelar(64, 84) || ', ' || pg_temp.cancelar(65, 85), 'ok preenchida 1, ok preenchida 1', 'F1 as duas casas fecham a vaga');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(64)), 'F2 a primeira casa exclui a conta');
select is((select concat_ws(' | ', estado, local, responsavel_local, traje, observacoes) from public.vaga where id = pg_temp.id(84)), 'cancelada | [removido por exclusão de conta] | [removido por exclusão de conta]',
          'F3 o endereço, quem recebe, o traje e as observações saem na hora');
select lives_ok(format('select privado.operacao_suspender_conta(%L, %L, %L)', pg_temp.id(65), 'Motivo sintético', pg_temp.id(5)), 'F4 a segunda é suspensa');
select is(pg_temp.pos(44) || pg_temp.avisos(44) || ' ' || pg_temp.pos(45) || pg_temp.avisos(45) || ' ' || (select estado from public.vaga where id = pg_temp.id(85)), 'cancelada false1 cancelada false1 cancelada',
          'F5 nos dois casos a pessoa presente sai com o aviso, e a vaga acaba');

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
select is(pg_temp.como(1, format('select public.cancelar_posicao(%L, %L)', pg_temp.id(4016), 'Motivo sintético')), 'ok - -', 'partida: a casa cancela, à parte, o turno da 16, que não chegou');
select is(pg_temp.cancelar(1, 32), 'posicao_nao_cancelavel presenca_confirmada', 'B1 a vaga inteira com presença confirmada não se cancela');
-- Cancelar antes um turno avulso da mesma vaga não vira reenvio do cancelamento da vaga.
select is(pg_temp.cancelar(1, 32), 'posicao_nao_cancelavel presenca_confirmada', 'B1b nem para quem já cancelou outro turno dela');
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
select pg_temp.agora('2027-01-18 01:59:00');
do $$ begin perform privado.higienizar_tabelas(); end $$;
select is((select count(*)::int from privado.vaga_fechada_pela_casa where vaga_id = pg_temp.id(31)), 1, 'D6 a marca fica até 7 dias depois do fim');
select pg_temp.agora('2027-01-19 02:01:00');
do $$ begin perform privado.higienizar_tabelas(); end $$;
select is((select count(*)::int from privado.vaga_fechada_pela_casa), 0, 'D7 e depois sai na higiene diária');
select * from finish();
rollback;
