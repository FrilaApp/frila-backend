-- 987_ligacoes_que_nao_se_perdem.sql
--
-- O turno, a posição e a chamada saem antes da ocorrência, e a ligação dela com um caso ou uma ordem não se perde (20261224291000).
--   A  ordem sobre a vaga ou a casa segura os registros do turno   B  a ligação se grava no instante em que se solta, sem a rotina
--   C  o passo das ligações falha: as limpezas esperam             D  a foto com denúncia presa por ordem
--   E  a reativação que espera uma de duas suspensões
-- Usa a guarda da apuração de verdade. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-987';
select plan(40);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia;
select set_config('privado.retencao', 'off', true);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.em(quando text) returns void language sql as $$ select set_config('frila.agora', quando || '+00', true) $$;
create function pg_temp.lista(de int, ate int) returns text language sql as $$
  select string_agg(right(v.ocorrencia_id::text, 3) || ' ' || coalesce(v.presa_por, 'sai'), ', ' order by v.ocorrencia_id)
    from privado.ocorrencias_vencidas() v where v.ocorrencia_id between pg_temp.id(de) and pg_temp.id(ate) $$;
create function pg_temp.existem(de int, ate int) returns text language sql as $$
  select string_agg(right(o.id::text, 3), ',' order by o.id) from public.ocorrencia o where o.id between pg_temp.id(de) and pg_temp.id(ate) $$;

-- 1 é a equipe, e 4, outra pessoa dela; 2 administra a casa 21, e 3, a 22; 11 a 18 são profissionais. Todas as vagas acabaram em 01/02/2027.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c987-' || n || '@frila.test', '1990-01-01', '2026-11-13', now(), '2025-01-01' from unnest(array[1, 2, 3, 4, 11, 12, 13, 14, 15, 16, 17, 18]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)), (pg_temp.id(4));
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 18) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 987 ' || n, '987000000001' || n, 'food_service', 'Rua Sintética 987', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(2), pg_temp.id(21), 'administrador'), (pg_temp.id(3), pg_temp.id(22), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(case when n = 32 then 22 else 21 end), (select id from public.funcao where nome = 'garçom'), '2027-02-01 07:00:00+00', '2027-02-01 12:00:00+00',
       'Rua Sintética 987', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(),
       pg_temp.id(case when n = 32 then 3 else 2 end), '2027-01-20 12:00:00+00', 'encerrada' from generate_series(31, 37) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), pg_temp.id(n), '2027-02-01 07:00:00+00', '2027-02-01 12:00:00+00', 'cumprida', pg_temp.id(80 + n), '2027-01-20 12:00:00+00' from generate_series(31, 33) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(3000 + n), pg_temp.id(300 + n), 15000, 'verificado', '2027-02-01 07:00:00+00', 'geolocalizado', 20 from generate_series(31, 33) n;

-- ── A. Ordem sobre a vaga ou a casa ───────────────────────────────────────────
-- Em cada vaga, o suporte do turno (vence em 01/06/2032) e o cancelamento da posição (01/02/2032). Nenhum diz a casa nem a vaga.
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, turno_id, posicao_id, criada_em, resolvido_em, motivo)
select pg_temp.id(500 + n), 'suporte'::public.tipo_ocorrencia, 'app', pg_temp.id(12), null, pg_temp.id(3000 + n), null, '2027-02-02'::timestamptz, '2031-06-01'::timestamptz, 'atraso' from unnest(array[31, 32, 33]) n
union all select pg_temp.id(540 + n), 'cancelamento', null, pg_temp.id(12), pg_temp.id(11), null, pg_temp.id(300 + n), '2027-01-31', null, 'Mudança de planos' from unnest(array[31, 32, 33]) n;
create temp table o as select privado.operacao_marcar_ordem('vaga', pg_temp.id(31), 'Ofício sintético 1', null, pg_temp.id(1)) as vaga,
                              privado.operacao_marcar_ordem('estabelecimento', pg_temp.id(22), 'Ofício sintético 2', null, pg_temp.id(1)) as casa,
                              privado.operacao_marcar_ordem('vaga', pg_temp.id(33), 'Ofício sintético 3', null, pg_temp.id(1), array['vaga']) as outra_peca,
                              privado.operacao_marcar_ordem('vaga', pg_temp.id(33), 'Ofício sintético 4', '2027-06-01', pg_temp.id(1)) as vencida;
select is((select string_agg(distinct l.vaga_id::text || coalesce(l.estabelecimento_id::text, ''), ',') from privado.lugares_da_ocorrencia(pg_temp.id(531)) l), pg_temp.id(31)::text || pg_temp.id(21), 'A0 partida: o suporte sabe de que vaga e de que casa é o turno dele');
select pg_temp.em('2032-01-20 12:00:00');
update public.ocorrencia set resolvido_em = '2030-06-01' where id between pg_temp.id(531) and pg_temp.id(533);
select is(pg_temp.lista(531, 533), '531 ordem, 532 ordem, 533 sai', 'A1 com o turno no banco, a ordem sobre a vaga e a ordem sobre a casa seguram o suporte');
update public.ocorrencia set resolvido_em = '2031-06-01' where id between pg_temp.id(531) and pg_temp.id(533);
select pg_temp.em('2032-02-04 12:00:00');
create temp table a as select privado.executar_retencao_diaria() as j;
select is((select j -> 'falhas' from a), '[]'::jsonb, 'A2 a rotina roda sem falha');
select is((select count(*)::int from public.turno where id between pg_temp.id(3031) and pg_temp.id(3033)), 0, 'A3 e os três turnos saem');
select is(pg_temp.existem(571, 573), '571,572', 'A4 o cancelamento sem ordem saiu; os da vaga e da casa com ordem ficam');
select is(pg_temp.lista(571, 573), '571 ordem, 572 ordem', 'A5 e a lista diz por quê, sem o turno no banco');
select pg_temp.em('2032-06-02 12:00:00');
select is(pg_temp.lista(531, 533), '531 ordem, 532 ordem, 533 sai', 'A6 o suporte também, meses depois; a ordem que não pede ocorrência e a que venceu não seguram');
select ok(privado.operacao_encerrar_ordem((select vaga from o), pg_temp.id(1)), 'A7 acaba a ordem sobre a vaga');
select isnt(privado.apagar_ocorrencias_vencidas(), null, 'A8 a rotina roda');
select is(pg_temp.existem(531, 573), '532,572', 'A9 e só o que era dela sai');
select ok(privado.operacao_encerrar_ordem((select casa from o), pg_temp.id(1)) and (privado.apagar_ocorrencias_vencidas() ->> 'apagadas')::int = 2, 'A10 acaba a da casa, e sai o resto');

-- ── B. No instante em que se solta ────────────────────────────────────────────
-- O passo da rotina passa a não gravar nada: quem grava é o gatilho.
create or replace function privado.guardar_ligacoes_das_ocorrencias() returns jsonb language sql as $$ select '{}'::jsonb $$;
-- O turno 34 saiu na rotina de cima; este é outro, na mesma vaga.
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(334), pg_temp.id(34), '2027-02-01 07:00:00+00', '2027-02-01 12:00:00+00', 'cumprida', pg_temp.id(114), '2027-01-20 12:00:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m) values (pg_temp.id(3034), pg_temp.id(334), 15000, 'verificado', '2027-02-01 07:00:00+00', 'geolocalizado', 20);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
select pg_temp.id(n), pg_temp.id(37), pg_temp.id(71 + n), pg_temp.id(21), pg_temp.id(2), 'expirada', '2027-02-02', '2027-02-01', gen_random_uuid() from unnest(array[41, 42]) n;
insert into public.ocorrencia (id, tipo, origem, autor_id, usuario_id, turno_id, posicao_id, chamada_id, criada_em, resolvido_em, motivo) values
  (pg_temp.id(601), 'cancelamento', null,  pg_temp.id(2),  pg_temp.id(11), null, pg_temp.id(334), null, '2027-01-31', null, 'Mudança de planos'),
  (pg_temp.id(602), 'suporte',      'app', pg_temp.id(11), null,           pg_temp.id(3034), null, null, '2027-02-02', '2027-07-01', 'atraso'),
  (pg_temp.id(603), 'denuncia',     null,  pg_temp.id(12), pg_temp.id(2),  pg_temp.id(3034), null, null, '2027-02-03', null, 'outro'),
  (pg_temp.id(604), 'denuncia',     null,  pg_temp.id(12), pg_temp.id(2),  null, null, pg_temp.id(41), '2027-02-01', '2027-02-02', 'outro'),
  (pg_temp.id(605), 'denuncia',     null,  pg_temp.id(13), pg_temp.id(3),  null, null, pg_temp.id(41), '2027-02-03', null, 'outro'),
  (pg_temp.id(606), 'denuncia',     null,  pg_temp.id(12), pg_temp.id(13), null, null, pg_temp.id(42), '2027-02-01', '2027-02-02', 'outro');
select ok(privado.expurgar_turnos_antigos(5, 500) >= 0 and privado.limpar_chamadas_expurgadas(90) = 2, 'B1 as duas limpezas rodam sem o passo das ligações');
select is((select count(*)::int from public.ocorrencia where id between pg_temp.id(601) and pg_temp.id(606) and (turno_id is not null or posicao_id is not null or chamada_id is not null)), 0, 'B2 e nenhuma das seis aponta mais para nada');
select is((select string_agg(right(ocorrencia_id::text, 3) || '-' || right(caso_id::text, 3), ',' order by ocorrencia_id) from privado.ocorrencia_ligada where ocorrencia_id between pg_temp.id(601) and pg_temp.id(606)), '601-603,602-603,604-605', 'B3 o que estava ligado a um caso aberto ficou gravado, pela posição, pelo turno e pela chamada');
select is(pg_temp.lista(601, 602) || ', ' || pg_temp.lista(604, 606), '601 apuracao, 604 apuracao, 606 sai', 'B4 e continua preso; a outra chamada, sem caso, sai');
select is((select classe from privado.prazo_da_ocorrencia(pg_temp.id(602))), 'suporte_ligado', 'B5 o suporte do turno denunciado continua com 5 anos');
create temp table oc as select privado.operacao_marcar_ordem('vaga', pg_temp.id(37), 'Ofício sintético 5', null, pg_temp.id(1)) as id;
select is(pg_temp.lista(606, 606), '606 ordem', 'B6 a ordem marcada depois que a chamada saiu também a alcança');
select ok(privado.operacao_encerrar_ordem((select id from oc), pg_temp.id(1)), 'B7 acaba a ordem');
-- A vaga oculta: solta a marca, a decisão continua sabendo de que vaga é.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, criada_em, resolvido_em, motivo) values (pg_temp.id(607), 'suporte', pg_temp.id(1), pg_temp.id(13), '2027-02-01', '2027-02-01', 'Moderação Diretriz 1.2: sintético');
insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em) values (pg_temp.id(37), pg_temp.id(607), '2027-02-01');
delete from privado.vaga_ocultada where vaga_id = pg_temp.id(37);
select is((select vaga_id from privado.lugares_da_ocorrencia(pg_temp.id(607))), pg_temp.id(37), 'B8 a decisão sobre a vaga também guarda qual era');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, criada_em, resolvido_em, motivo) values (pg_temp.id(618), 'suporte', pg_temp.id(1), pg_temp.id(13), '2027-02-01', '2027-02-01', 'Moderação Diretriz 1.2 (texto): sintético');
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local) values (pg_temp.id(37), pg_temp.id(618), '2027-02-01', 'Pessoa Sintética');
delete from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(37);
select is((select vaga_id from privado.lugares_da_ocorrencia(pg_temp.id(618))), pg_temp.id(37), 'B8b e a decisão sobre o texto dela também');

-- A ordem sobre uma chamada só. 45 e 46 são da vaga 37 e saem aos 90 dias; a 47 é da vaga 36 e sai com a limpeza da vaga, depois do turno.
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
select pg_temp.id(n), pg_temp.id(case when n = 47 then 36 else 37 end), pg_temp.id(70 + n), pg_temp.id(21), pg_temp.id(2), 'expirada', '2032-06-02', '2032-06-01', gen_random_uuid() from unnest(array[45, 46, 47]) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(336), pg_temp.id(36), '2027-02-01 07:00:00+00', '2027-02-01 12:00:00+00', 'cumprida', pg_temp.id(115), '2027-01-20 12:00:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m) values (pg_temp.id(3036), pg_temp.id(336), 15000, 'verificado', '2027-02-01 07:00:00+00', 'geolocalizado', 20);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, chamada_id, turno_id, criada_em, resolvido_em, motivo) values
  (pg_temp.id(611), 'denuncia', pg_temp.id(12), pg_temp.id(13), pg_temp.id(45), null, '2027-02-01', '2027-02-02', 'outro'),
  (pg_temp.id(612), 'denuncia', pg_temp.id(12), pg_temp.id(13), pg_temp.id(46), null, '2027-02-01', '2027-02-02', 'outro'),
  (pg_temp.id(613), 'denuncia', pg_temp.id(12), pg_temp.id(13), pg_temp.id(47), pg_temp.id(3036), '2027-02-01', '2027-02-02', 'outro');
create temp table och as select privado.operacao_marcar_ordem('chamada', pg_temp.id(n), 'Ofício sintético 8', null, pg_temp.id(1)) as id from unnest(array[45, 47]) n;
select is(pg_temp.lista(611, 613), '611 ordem, 612 sai, 613 ordem', 'B9 a ordem sobre a chamada segura a denúncia dela, e só ela');
select is(privado.expurgar_turnos_antigos(5, 500), 1, 'B10 sai o turno, e a chamada da mesma vaga vai depois dele');
select is((select string_agg(right(id::text, 2), ',' order by id) from public.chamada where id between pg_temp.id(45) and pg_temp.id(47)), '45,46', 'B11 as outras duas esperam os 90 dias');
select is(pg_temp.lista(613, 613), '613 ordem', 'B12 a ordem continua segurando a denúncia, com o turno e a chamada fora do banco');
select pg_temp.em('2032-09-01 12:00:00');
select is(privado.limpar_chamadas_expurgadas(90), 2, 'B13 aos 90 dias, saem as duas');
select is(pg_temp.lista(611, 613), '611 ordem, 612 sai, 613 ordem', 'B14 e a ordem segura do mesmo jeito que antes');
select ok((select bool_and(privado.operacao_encerrar_ordem(id, pg_temp.id(1))) from och) and privado.apagar_ocorrencias_vencidas() is not null and pg_temp.existem(611, 613) is null, 'B15 acaba a ordem, e as três saem');

-- ── C. O passo das ligações falha ─────────────────────────────────────────────
create or replace function privado.guardar_ligacoes_das_ocorrencias() returns jsonb language plpgsql as $$ begin raise exception 'falha forçada no 987' using errcode = 'U0987'; end $$;
insert into public.vaga select (jsonb_populate_record(v, jsonb_build_object('id', pg_temp.id(38), 'chave_cliente', gen_random_uuid(), 'local', 'Rua Sintética 38', 'responsavel_local', 'Pessoa'))).* from public.vaga v where v.id = pg_temp.id(37);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(338), pg_temp.id(38), '2027-02-01 07:00:00+00', '2027-02-01 12:00:00+00', 'cumprida', pg_temp.id(118), '2027-01-20 12:00:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m) values (pg_temp.id(3038), pg_temp.id(338), 15000, 'verificado', '2027-02-01 07:00:00+00', 'geolocalizado', 20);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
values (pg_temp.id(48), pg_temp.id(38), pg_temp.id(112), pg_temp.id(21), pg_temp.id(2), 'expirada', '2027-02-02', '2027-02-01', gen_random_uuid());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, posicao_id, criada_em, motivo) values (pg_temp.id(608), 'denuncia', pg_temp.id(12), pg_temp.id(2), pg_temp.id(338), '2027-02-03', 'outro');
create temp table c as select privado.executar_retencao_diaria() as j;
select is((select string_agg(f ->> 'passo' || ' ' || (f ->> 'sqlstate'), ', ') from c, jsonb_array_elements(j -> 'falhas') f),
  'ligacoes_das_ocorrencias U0987, expurgo_chamadas_nao_aceitas 55000, expurgo_turnos_antigos 55000, expurgo_vagas_antigas 55000', 'C1 as três limpezas não rodam, e cada uma aparece como falha');
select ok(exists (select 1 from public.turno where id = pg_temp.id(3038)) and exists (select 1 from public.chamada where id = pg_temp.id(48)) and (select local from public.vaga where id = pg_temp.id(38)) = 'Rua Sintética 38', 'C2 o turno, a chamada e a vaga continuam');
select ok((select j -> 'expurgo_registros_acesso' from c) <> 'null' and (select j ? 'ocorrencias_vencidas' from c), 'C3 e os outros passos rodam');
create or replace function privado.guardar_ligacoes_das_ocorrencias() returns jsonb language sql as $$ select '{}'::jsonb $$;
-- O gatilho falha: o que ia sair não sai.
create temp table corpo as select pg_get_functiondef('privado.guardar_ligacoes_da_ocorrencia(uuid)'::regprocedure) as d;
create or replace function privado.guardar_ligacoes_da_ocorrencia(p_ocorrencia uuid) returns void language plpgsql as $$ begin raise exception 'falha forçada no 987' using errcode = 'U0987'; end $$;
select is((select string_agg(f ->> 'passo', ', ') from jsonb_array_elements(privado.executar_retencao_diaria() -> 'falhas') f), 'expurgo_turnos_antigos', 'C4 se o gatilho não grava, a limpeza dos turnos falha');
select ok(exists (select 1 from public.turno where id = pg_temp.id(3038)), 'C5 e o turno continua');
do $$ begin execute (select d from corpo); end $$;
select is((select privado.executar_retencao_diaria() -> 'falhas'), '[]'::jsonb, 'C6 consertado, a rotina roda inteira');
select ok(not exists (select 1 from public.turno where id = pg_temp.id(3038)) and (select vaga_id from privado.ocorrencia_lugar where ocorrencia_id = pg_temp.id(608)) = pg_temp.id(38), 'C7 o turno sai, e a denúncia sabe de que vaga era');

-- ── D. A foto com denúncia presa por ordem ────────────────────────────────────
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(701), pg_temp.id(13), 'profissional', 'foto_perfil', 'sintetico/987-701.jpg', 'image/jpeg', 1000, 'recusada');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, criada_em, resolvido_em, motivo) values (pg_temp.id(702), 'denuncia', pg_temp.id(12), pg_temp.id(13), pg_temp.id(701), '2027-03-01', '2027-03-02', 'outro');
insert into privado.decisao_da_foto (midia_id, situacao, em) values (pg_temp.id(701), 'retirado', '2027-03-02');
create temp table od as select privado.operacao_marcar_ordem('conta', pg_temp.id(13), 'Ofício sintético 6', null, pg_temp.id(1), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
select is(privado.apagar_decisoes_da_foto_vencidas(), 0, 'D1 a denúncia encerrada, mas presa por ordem, segura o dia da decisão sobre a foto');
select ok(privado.operacao_encerrar_ordem((select id from od), pg_temp.id(1)) and privado.apagar_decisoes_da_foto_vencidas() = 1, 'D2 sem a ordem, ele sai');

-- ── E. Uma reativação, duas suspensões ────────────────────────────────────────
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, criada_em, resolvido_em, motivo) values
  (pg_temp.id(801), 'suspensao', pg_temp.id(1), pg_temp.id(11), '2027-03-01', '2027-03-01', 'Agressão verbal'),
  (pg_temp.id(802), 'suspensao', pg_temp.id(1), pg_temp.id(11), '2027-03-02', '2027-03-02', 'Agressão verbal'),
  (pg_temp.id(803), 'suporte',   pg_temp.id(1), pg_temp.id(11), '2027-04-01', '2027-04-01', 'Reativação de conta: sintética');
-- A 1 aplicou as suspensões: a ordem sobre uma delas é marcada e encerrada pela 4.
create temp table oe as select privado.operacao_marcar_ordem('ocorrencia', pg_temp.id(802), 'Ofício sintético 7', null, pg_temp.id(4)) as id;
create function pg_temp.recusa(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when others then
  return (sqlerrm::jsonb) ->> 'code';
end $$;
select is(pg_temp.recusa(format('select privado.operacao_marcar_ordem(''ocorrencia'', %L, ''Ofício sintético 9'', null, %L)', pg_temp.id(802), pg_temp.id(1)))
    || ' ' || pg_temp.recusa(format('select privado.operacao_encerrar_ordem(%L, %L)', (select id from oe), pg_temp.id(1))),
  'sem_permissao nao_encontrado', 'E0 quem aplicou a suspensão não marca nem encerra ordem sobre ela');
select is(pg_temp.lista(801, 803), '801 sai, 802 ordem, 803 suspensao_guardada', 'E1 uma suspensão sai, a outra está presa, e a reativação espera por ela');
select ok(privado.apagar_ocorrencias_vencidas() is not null and pg_temp.existem(801, 803) = '802,803', 'E2 sai só a primeira');
select ok(privado.operacao_encerrar_ordem((select id from oe), pg_temp.id(4)) and privado.apagar_ocorrencias_vencidas() is not null and pg_temp.existem(801, 803) is null, 'E3 solta a segunda, saem ela e a reativação');

select * from finish();
rollback;
