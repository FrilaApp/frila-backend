-- 990_guarda_da_apuracao.sql
--
-- O texto ligado a um caso aberto some do app no prazo de sempre e fica numa guarda restrita até o caso acabar (20261224254000).
--   Casa 21 (CPF), conta 1, única pessoa. Vaga 31: turno da 11, denunciado por ela. Vaga 32: da mesma casa, sem caso, depois da denúncia.
--   Vaga 33: no ar e futura, denunciada pela 12 sem turno.   Casa 22, conta 2: vaga 34, com ordem de autoridade sobre a conta.
--   Chamada 41, da vaga 31 para a 11, denunciada. Chamada 42, da vaga 32 para a 13, e 43, da vaga 31 para a 13, sem caso.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-990';
-- A limpeza da casa com CPF e caso aberto guarda o número embaralhado (20261225300000): precisa da chave.
select vault.create_secret('chave-inventada-990', 'documento_pepper');
select plan(55);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c971-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 9, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 21', '97100000121', 'evento', 'Rua Sintética 21', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'),
       (pg_temp.id(22), 'Casa Sintética 22', '97100000000122', 'food_service', 'Rua Sintética 22', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 13) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(casa), (select id from public.funcao where nome = 'garçom'), ini::timestamptz, ini::timestamptz + interval '5 hours', 'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 1, true, false, false, 'Pessoa Sintética', 'Traje ' || n, 'Observação ' || n, 'urgencia', gen_random_uuid(), pg_temp.id(dono), pub::timestamptz, estado::public.estado_vaga
  from (values (31, 21, 1, '2027-01-01 21:00+00', '2026-12-28 12:00+00', 'encerrada'), (32, 21, 1, '2027-01-03 21:00+00', '2027-01-02 23:00+00', 'encerrada'),
               (33, 21, 1, '2027-01-20 21:00+00', '2027-01-10 12:00+00', 'publicada'), (34, 22, 2, '2027-01-20 21:00+00', '2027-01-10 12:00+00', 'publicada')) v(n, casa, dono, ini, pub, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4031), id, inicio_em, fim_em, 'cancelada', pg_temp.id(111), publicado_em from public.vaga where id = pg_temp.id(31);
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(4000 + n), pg_temp.id(n), inicio_em, fim_em from unnest(array[33, 34]) n join public.vaga g on g.id = pg_temp.id(n);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(5031), pg_temp.id(4031), 15000, 'nao_verificado');
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, recado, expira_em, criada_em, respondida_em, chave, estado)
values (pg_temp.id(41), pg_temp.id(31), pg_temp.id(111), pg_temp.id(21), pg_temp.id(1), 'Recado sintético 41', '2027-01-01 12:00+00', '2026-12-28 12:00+00', '2026-12-28 13:00+00', gen_random_uuid(), 'recusada'),
       (pg_temp.id(42), pg_temp.id(32), pg_temp.id(113), pg_temp.id(21), pg_temp.id(1), 'Recado sintético 42', '2027-01-03 12:00+00', '2027-01-02 23:00+00', '2027-01-03 10:00+00', gen_random_uuid(), 'recusada'),
       (pg_temp.id(43), pg_temp.id(31), pg_temp.id(113), pg_temp.id(21), pg_temp.id(1), 'Recado sintético 43', '2027-01-01 12:00+00', '2026-12-28 12:00+00', '2026-12-28 13:00+00', gen_random_uuid(), 'recusada');
-- 61: a 11 denuncia o turno da vaga 31. 62: a 11 denuncia a chamada 41. 63: a 12 denuncia a casa, com a vaga 33 no ar. 64: caso já resolvido, da 13.
insert into public.ocorrencia (id, tipo, turno_id, chamada_id, estabelecimento_id, usuario_id, autor_id, motivo, relato, criada_em, resolvido_em)
values (pg_temp.id(61), 'denuncia', pg_temp.id(5031), null, pg_temp.id(21), null, pg_temp.id(11), 'assedio', 'Relato sintético 61', '2027-01-02 12:00+00', null),
       (pg_temp.id(62), 'denuncia', null, pg_temp.id(41), pg_temp.id(21), null, pg_temp.id(11), 'outro', 'Relato sintético 62', '2027-01-02 13:00+00', null),
       (pg_temp.id(63), 'denuncia', null, null, pg_temp.id(21), null, pg_temp.id(12), 'outro', 'Relato sintético 63', '2027-01-10 18:00+00', null),
       (pg_temp.id(64), 'denuncia', null, null, pg_temp.id(22), null, pg_temp.id(13), 'outro', 'Relato sintético 64', '2026-12-01 12:00+00', '2026-12-05 12:00+00');
create function pg_temp.g(o text, n int) returns jsonb language sql as $$ select dados from privado.guarda_da_apuracao where origem = o and origem_id = pg_temp.id(n) $$;
create function pg_temp.casos(o text, n int) returns text language sql as
  $$ select (select string_agg(right(c::text, 2), ',' order by c) from unnest(casos) c) from privado.guarda_da_apuracao where origem = o and origem_id = pg_temp.id(n) $$;
create function pg_temp.erro(sql text) returns text language plpgsql as $$
begin execute sql; return 'ok'; exception when sqlstate 'PGRST' then return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-'); when others then return sqlstate; end $$;
create function pg_temp.rotina() returns void language plpgsql as $$ begin perform privado.executar_retencao_diaria(); end $$;

-- ── A. A marca de ordem de autoridade ──────────────────────────────────────────
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L)', 'conta', pg_temp.id(2), 'Ofício sintético 1', pg_temp.id(13))), 'sem_permissao operador_id', 'A1 só a Equipe Frila marca');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L, %L)', 'conta', pg_temp.id(99), 'Ofício sintético 1', pg_temp.id(9), '{vaga}')), 'nao_encontrado alvo_id', 'A2 o alvo tem de existir');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L)', 'pessoa', pg_temp.id(2), 'Ofício sintético 1', pg_temp.id(9))), 'campo_invalido alvo', 'A3 e ser de um tipo conhecido');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L)', 'conta', pg_temp.id(2), ' ', pg_temp.id(9))), 'campo_obrigatorio referencia', 'A4 com a referência');
create temp table ordem as select privado.operacao_marcar_ordem('conta', pg_temp.id(2), 'Ofício sintético 1', null, pg_temp.id(9), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
select is((select count(*)::int from privado.ordem_de_autoridade where alvo_id = pg_temp.id(2) and encerrada_em is null), 1, 'A5 a marca fica valendo');

-- ── B. A exclusão da conta nunca espera ────────────────────────────────────────
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(1)), 'B1 a casa denunciada exclui a conta');
select is((select estado::text || ' ' || nome || ' ' || coalesce(email, 'sem e-mail') from public.usuario where id = pg_temp.id(1)), 'anonimizada Conta encerrada sem e-mail', 'B2 a conta sai na hora');
select is((select concat_ws('|', local, responsavel_local, traje, observacoes) from public.vaga where id = pg_temp.id(33)), '[removido por exclusão de conta]|[removido por exclusão de conta]', 'B3 e o texto da vaga no ar some do app na hora');
select is(pg_temp.g('vaga', 33) - 'ponto', '{"local": "Rua Sintética 33", "traje": "Traje 33", "observacoes": "Observação 33", "responsavel_local": "Pessoa Sintética"}'::jsonb, 'B4 a cópia da vaga ligada ao caso fica na guarda');
-- O ponto no mapa sai do app junto com o endereço (20261224210000), e a cópia leva os dois.
select ok((select ponto operator(extensions.=) privado.ponto_expurgado() from public.vaga where id = pg_temp.id(33))
          and pg_temp.g('vaga', 33) -> 'ponto' = to_jsonb('POINT(-47.8822 -15.7942)'::extensions.geography), 'B4b com o ponto no mapa igual ao original, que já saiu da vaga');
select is(pg_temp.casos('vaga', 33), '63', 'B5 presa pela denúncia feita com ela no ar');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(2)), 'B6 a conta com ordem de autoridade também sai na hora');
select is(pg_temp.g('vaga', 34) ->> 'local', 'Rua Sintética 34', 'B7 e o texto da vaga dela vai para a guarda');
select is((select ordens from privado.guarda_da_apuracao where origem_id = pg_temp.id(34)), array[(select id from ordem)], 'B8 presa pela ordem');
select is((select nunca_antes_de from privado.guarda_da_apuracao where origem_id = pg_temp.id(33)), '2027-01-26 12:00+00'::timestamptz, 'B9 com os 15 dias ainda por correr');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(11)), 'B10 quem denunciou também exclui a conta');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(13)), 'B11 e a 13, de um caso já resolvido');

-- ── C. A limpeza de 15 dias ────────────────────────────────────────────────────
select pg_temp.agora('2027-01-27 06:30:00');
select lives_ok('select pg_temp.rotina()', 'C1 a rotina diária roda');
select is((select privado.executar_retencao_diaria() -> 'falhas'), '[]'::jsonb, 'C2 sem nenhum passo com falha');
select is((select count(*)::int from privado.falha_execucao where codigo = 'guarda_nao_gravada'), 0, 'C2b e sem nenhuma cópia perdida');
select is((select string_agg(local || responsavel_local || coalesce(traje, '') || coalesce(observacoes, ''), '' order by id) from public.vaga where id in (pg_temp.id(31), pg_temp.id(32))), repeat('[removido por exclusão de conta]', 4), 'C3 o texto das vagas sai do app no prazo');
select is((select count(*)::int from public.chamada where recado is not null and id in (pg_temp.id(41), pg_temp.id(42))), 0, 'C4 o recado das chamadas também');
select is((select string_agg(motivo || coalesce(relato, ''), '' order by id) from public.ocorrencia where id in (pg_temp.id(61), pg_temp.id(62), pg_temp.id(64))), repeat('[removido por exclusão de conta]', 3), 'C5 e o motivo e o relato de quem denunciou');
select is(pg_temp.g('vaga', 31) ->> 'local' || ' ' || pg_temp.casos('vaga', 31), 'Rua Sintética 31 61,62', 'C6 a vaga do turno denunciado fica na guarda');
select ok(pg_temp.g('vaga', 33) -> 'ponto' = to_jsonb('POINT(-47.8822 -15.7942)'::extensions.geography) and pg_temp.g('vaga', 31) -> 'ponto' = to_jsonb('POINT(-47.8822 -15.7942)'::extensions.geography),
  'C6b com o ponto original das duas: a limpeza não troca o que já estava guardado');
select is(pg_temp.g('vaga', 32), null, 'C7 a outra vaga da mesma casa, sem caso, não fica');
select is(pg_temp.g('chamada', 41) ->> 'recado', 'Recado sintético 41', 'C8 o recado da chamada denunciada fica');
select is(pg_temp.casos('chamada', 41), '61,62', 'C8b preso pela denúncia dela e pela do turno a que ela levou');
select is(pg_temp.g('chamada', 43), null, 'C8c o da chamada a outra pessoa, na mesma vaga, não');
select is(pg_temp.g('chamada', 42), null, 'C9 o da outra, não');
select is(pg_temp.g('ocorrencia', 61), '{"motivo": "assedio", "relato": "Relato sintético 61"}'::jsonb, 'C10 o motivo e o relato do caso aberto ficam');
select is(pg_temp.g('ocorrencia', 64), null, 'C11 os do caso resolvido, não');
select is(pg_temp.g('estabelecimento', 21) - 'ponto', '{"nome": "Casa Sintética 21", "endereco": "Rua Sintética 21", "documento": "97100000121"}'::jsonb, 'C12 os dados da casa com CPF denunciada ficam');
select is((select nome || coalesce(documento, '') from public.estabelecimento where id = pg_temp.id(21)), 'Conta encerrada', 'C13 e saem do cadastro no prazo');
select is((select count(*)::int from privado.guarda_da_apuracao), 7, 'C14 nada além das peças ligadas a um caso ou a uma ordem');

-- ── D. Quem lê ─────────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) p, unnest(array['guarda_da_apuracao', 'guarda_da_apuracao_leitura', 'ordem_de_autoridade']) t
            where has_table_privilege(p, 'privado.' || t, 'select, insert, update, delete')), 0, 'D1 nenhum papel do app nem do serviço lê ou escreve nas tabelas');
select is((select count(*)::int from pg_proc f, unnest(array['anon', 'authenticated', 'service_role']) p where f.pronamespace = 'privado'::regnamespace
            and f.proname in ('operacao_ler_guarda', 'operacao_marcar_ordem', 'operacao_encerrar_ordem', 'limpar_guarda_da_apuracao', 'casos_que_prendem', 'ordens_que_prendem', 'casos_em_apuracao') and has_function_privilege(p, f.oid, 'execute')), 0, 'D2 nem chama as funções');
select is(pg_temp.erro(format('select * from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.id(61), 'Apuração', pg_temp.id(12))), 'sem_permissao operador_id', 'D3 quem não é da equipe não lê');
select is(pg_temp.erro(format('select * from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.id(61), '', pg_temp.id(9))), 'campo_obrigatorio motivo', 'D4 a equipe diz por quê');
select is((select string_agg(origem, ' ' order by origem) from privado.operacao_ler_guarda(pg_temp.id(61), 'Apuração sintética', pg_temp.id(9))), 'chamada estabelecimento ocorrencia vaga', 'D5 e lê só as peças daquele caso');
select is((select count(*) || ' ' || max(linhas) || ' ' || max(motivo) from privado.guarda_da_apuracao_leitura), '1 4 Apuração sintética', 'D6 a leitura fica registrada, sem o conteúdo');

-- ── E. A saída ─────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-04-15 06:30:00');
select pg_temp.rotina();
select is((select count(*)::int from public.chamada where id = pg_temp.id(41)), 0, 'E1 a chamada é apagada aos 90 dias');
select is(pg_temp.g('chamada', 41) ->> 'recado', 'Recado sintético 41', 'E2 e o recado guardado continua, com o caso aberto');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id in (pg_temp.id(61), pg_temp.id(62));
select pg_temp.rotina();
select is((select string_agg(origem || right(origem_id::text, 2), ' ' order by origem, origem_id) from privado.guarda_da_apuracao), 'estabelecimento21 vaga33 vaga34', 'E3 encerrados os dois casos, saem na rotina seguinte; fica o que outro caso ou a ordem prende');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(63);
select pg_temp.rotina();
select is((select string_agg(origem || right(origem_id::text, 2), ' ') from privado.guarda_da_apuracao), 'vaga34', 'E4 encerrado o último caso, só resta o da ordem');
select ok(privado.operacao_encerrar_ordem((select id from ordem), pg_temp.id(9)), 'E5 a equipe encerra a ordem');
select pg_temp.rotina();
select is((select count(*)::int from privado.guarda_da_apuracao), 0, 'E6 e a guarda se esvazia');

-- ── F. Nunca antes dos 15 dias, a contestação, a falha ─────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c971-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[3, 4]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa Sintética ' || n, '9710000000012' || n, 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from generate_series(3, 4) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from generate_series(3, 4) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(32 + n), pg_temp.id(20 + n), (select id from public.funcao where nome = 'garçom'), '2027-04-20 21:00+00', '2027-04-21 02:00+00', 'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(n), '2027-04-14 12:00+00', 'publicada' from generate_series(3, 4) n;
-- A denúncia contra a casa 23 já foi resolvida, com a suspensão, e a pessoa contesta.
insert into public.ocorrencia (id, tipo, estabelecimento_id, usuario_id, autor_id, motivo, criada_em, resolvido_em)
values (pg_temp.id(65), 'denuncia', pg_temp.id(23), null, pg_temp.id(12), 'outro', '2027-04-14 18:00+00', '2027-04-14 19:00+00'),
       (pg_temp.id(66), 'contestacao', null, pg_temp.id(3), pg_temp.id(3), 'Contestação de suspensão', '2027-04-14 20:00+00', null),
       (pg_temp.id(67), 'denuncia', pg_temp.id(24), null, pg_temp.id(12), 'outro', '2027-04-14 18:00+00', null);
select privado.excluir_conta(pg_temp.id(3));
select is(pg_temp.casos('vaga', 35), '66', 'F1 a contestação aberta prende a vaga da denúncia que ela contesta');
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(66);
select pg_temp.rotina();
select is((select count(*)::int from privado.guarda_da_apuracao), 1, 'F2 o caso acaba, mas os 15 dias não: a cópia fica');
select pg_temp.agora('2027-04-30 06:31:00');
select pg_temp.rotina();
select is((select count(*)::int from privado.guarda_da_apuracao), 0, 'F3 e sai na rotina seguinte aos 15 dias');
-- A chamada não aceita, de contas que continuam aqui, é apagada aos 90 dias com o recado ainda nela.
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, recado, expira_em, criada_em, respondida_em, chave, estado)
select pg_temp.id(n), pg_temp.id(36), pg_temp.id(p), pg_temp.id(24), pg_temp.id(4), 'Recado sintético ' || n, '2027-04-16 12:00+00', '2027-04-15 12:00+00', '2027-04-15 13:00+00', gen_random_uuid(), 'recusada'
  from (values (45, 112), (46, 113)) v(n, p);
insert into public.ocorrencia (id, tipo, chamada_id, estabelecimento_id, autor_id, motivo, criada_em) values (pg_temp.id(68), 'denuncia', pg_temp.id(45), pg_temp.id(24), pg_temp.id(12), 'outro', '2027-04-15 14:00+00');
select pg_temp.agora('2027-07-20 06:30:00');
select pg_temp.rotina();
select is((select count(*)::int from public.chamada where id in (pg_temp.id(45), pg_temp.id(46))), 0, 'F3b as duas chamadas são apagadas no prazo');
select is(pg_temp.g('chamada', 45) ->> 'recado' || ' ' || pg_temp.casos('chamada', 45), 'Recado sintético 45 67,68', 'F3c o recado da denunciada vai para a guarda antes, preso também pela denúncia da casa feita por quem a recebeu');
select is(pg_temp.g('chamada', 46), null, 'F3d o da outra, não');
select pg_temp.agora('2027-04-15 06:30:00');
alter table privado.guarda_da_apuracao add constraint falha_sintetica check (false) not valid;
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(4)), 'F4 com a guarda quebrada, a exclusão da conta segue');
select is((select detalhes from privado.falha_execucao where codigo = 'guarda_nao_gravada'), '{"origem": "vaga", "sqlstate": "23514"}'::jsonb, 'F5 e a falha vai para o alerta da equipe, sem dado pessoal');
select * from finish();
rollback;
