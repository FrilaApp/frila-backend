-- 993_guarda_nada_se_perde.sql
--
-- A cópia que falha não deixa o original se perder, e entram na guarda a foto e os convites da casa e o evento (20261224255000).
--   Casa 21 (CPF), conta 1: vagas 31 e 32, do evento 51, e vaga 33, do evento 52. A 11 denuncia o turno da vaga 31 (denúncia 61).
--   Casa 22 (CPF), conta 2: vaga 34, sem caso.   Casa 23 (CNPJ), conta 3: denúncia 62 contra ela.   9 e 8: equipe; a 8 é da casa 23.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-993';
-- A limpeza da casa com CPF e caso aberto guarda o número embaralhado (20261225300000): precisa da chave.
select vault.create_secret('chave-inventada-993', 'documento_pepper');
select plan(86);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
delete from privado.falha_execucao;
update privado.configuracao_app set foto_de_perfil = true;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c993-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3, 4, 8, 9, 11, 12]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 993 ' || n, doc, 'evento', 'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from (values (21, '99300000121'), (22, '99300000122'), (23, '99300000000123'), (24, '99300000124')) v(n, doc);
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador'),
  (pg_temp.id(3), pg_temp.id(23), 'administrador'), (pg_temp.id(8), pg_temp.id(23), 'operador'), (pg_temp.id(4), pg_temp.id(24), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 12) n;
insert into public.evento (id, estabelecimento_id, nome, data, local, vagas)
values (pg_temp.id(51), pg_temp.id(21), 'Evento Sintético 51', '2027-01-01', 'Salão Sintético 51', array[pg_temp.id(31), pg_temp.id(32)]),
       (pg_temp.id(52), pg_temp.id(21), 'Evento Sintético 52', '2027-01-03', 'Salão Sintético 52', array[pg_temp.id(33)]);
insert into public.vaga (id, estabelecimento_id, evento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(casa), case when ev is not null then pg_temp.id(ev) end, (select id from public.funcao where nome = 'garçom'), ini::timestamptz, ini::timestamptz + interval '5 hours', 'Rua Sintética ' || n,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Responsável ' || n, 'Traje ' || n, 'Observação ' || n, 'urgencia', gen_random_uuid(), pg_temp.id(dono), ini::timestamptz - interval '3 days', 'encerrada'
  from (values (31, 21, 51, 1, '2027-01-01 21:00+00'), (32, 21, 51, 1, '2027-01-01 22:00+00'), (33, 21, 52, 1, '2027-01-03 21:00+00'), (34, 22, null, 2, '2027-01-02 21:00+00'), (35, 24, null, 4, '2027-01-02 21:00+00')) v(n, casa, ev, dono, ini);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4000 + n), g.id, g.inicio_em, g.fim_em, 'cancelada', pg_temp.id(111), g.publicado_em from (values (31), (35)) v(n) join public.vaga g on g.id = pg_temp.id(v.n);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) select pg_temp.id(5000 + n), pg_temp.id(4000 + n), 15000, 'nao_verificado' from (values (31), (35)) v(n);
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(61), 'denuncia', pg_temp.id(5031), pg_temp.id(21), pg_temp.id(11), 'assedio', 'Relato sintético 61', '2027-01-02 12:00+00'),
       (pg_temp.id(62), 'denuncia', null, pg_temp.id(23), pg_temp.id(12), 'outro', 'Relato sintético 62', '2027-01-10 12:00+00');
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, expira_em, criado_em)
select pg_temp.id(70 + n), pg_temp.id(20 + n), 'convidada-' || n || '@frila.test', 'operador', pg_temp.id(n), repeat(n::text, 64), '2027-01-17 12:00+00', '2027-01-10 12:00+00' from generate_series(1, 4) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(80 + n), pg_temp.id(n), pg_temp.id(20 + n), 'estabelecimento', 'foto_perfil', 'sintetica/993-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada' from generate_series(1, 4) n;
create function pg_temp.g(o text, n int) returns jsonb language sql as $$ select dados from privado.guarda_da_apuracao where origem = o and origem_id = pg_temp.id(n) $$;
create function pg_temp.guardadas() returns text language sql as $$ select string_agg(origem || right(origem_id::text, 2), ' ' order by origem, origem_id) from privado.guarda_da_apuracao $$;
create function pg_temp.pendentes() returns text language sql as $$ select string_agg(origem || right(origem_id::text, 2), ' ' order by origem, origem_id) from privado.guarda_pendente $$;
create function pg_temp.erro(sql text) returns text language plpgsql as $$
begin execute sql; return 'ok'; exception when sqlstate 'PGRST' then return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-'); when others then return sqlstate; end $$;
create function pg_temp.rotina() returns jsonb language sql as $$ select privado.executar_retencao_diaria() -> 'falhas' $$;
create function pg_temp.textos(n int) returns text language sql as $$ select concat_ws('|', local, responsavel_local, traje, observacoes) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.token(n int) returns text language sql as $$ select substring(privado.cunhar_link_leitura_midia(pg_temp.id(n), pg_temp.id(11)) from 'token=(.*)$') $$;
create temp table links as select pg_temp.token(81) as antigo;

-- ── A. No prazo, tudo some do app, e a cópia fica completa ─────────────────────
create temp table antes as select (select to_jsonb(v) from public.vaga v where v.id = pg_temp.id(31)) as vaga, (select to_jsonb(e) from public.evento e where e.id = pg_temp.id(51)) as evento;
select ok(privado.resolver_link_leitura_midia(pg_temp.id(81), (select antigo from links)) is not null, 'A1 (antes, o link da foto da casa abre)');
select lives_ok(format('select privado.excluir_conta(%L), privado.excluir_conta(%L)', pg_temp.id(1), pg_temp.id(2)), 'A2 as duas casas com CPF excluem a conta');
select is(privado.resolver_link_leitura_midia(pg_temp.id(81), (select antigo from links)), null, 'A3 a foto some para todos, também pelo link antigo');
select pg_temp.agora('2027-01-27 06:30:00');
select is(pg_temp.rotina(), '[]'::jsonb, 'A4 a rotina de 15 dias roda sem falha');
select is(pg_temp.textos(31) || ' ' || pg_temp.textos(34), '[removido por exclusão de conta]|[removido por exclusão de conta] [removido por exclusão de conta]|[removido por exclusão de conta]', 'A5 o texto das vagas sai');
select is((select string_agg(nome || '|' || local, ' ' order by id) from public.evento where id in (pg_temp.id(51), pg_temp.id(52))), repeat('[removido por exclusão de conta]|[removido por exclusão de conta]', 1) || ' ' || '[removido por exclusão de conta]|[removido por exclusão de conta]', 'A6 o nome e o local dos eventos também');
select is((select count(*)::int from privado.convite_membro where estabelecimento_id in (pg_temp.id(21), pg_temp.id(22))), 0, 'A7 e os convites');
select is((select string_agg(estado, ' ' order by id) from privado.midia where id in (pg_temp.id(81), pg_temp.id(82))), 'removida removida', 'A8 as duas fotos saem');
select is(pg_temp.g('vaga', 31), (select jsonb_build_object('local', vaga -> 'local', 'ponto', vaga -> 'ponto', 'responsavel_local', vaga -> 'responsavel_local', 'traje', vaga -> 'traje', 'observacoes', vaga -> 'observacoes') from antes), 'A9 a cópia da vaga do caso é igual ao original');
select is(pg_temp.g('evento', 51), (select jsonb_build_object('nome', evento -> 'nome', 'local', evento -> 'local') from antes), 'A10 a do evento com uma vaga no caso, também');
select is(pg_temp.g('convite', 71) - 'criado_em', jsonb_build_object('email', 'convidada-1@frila.test', 'papel', 'operador', 'convidado_por', pg_temp.id(1)), 'A11 e a do convite da casa do caso, sem o código de acesso dele');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(81), 'midia-perfil', null), false, 'A12 o arquivo da foto da casa do caso não se apaga');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(82), 'midia-perfil', null), true, 'A13 o da casa sem caso, sim');
select is(pg_temp.guardadas(), 'convite71 estabelecimento21 evento51 foto81 vaga31', 'A14 e nada além do que está ligado ao caso: nem o evento 52, nem a casa sem caso');
select is(privado.casos_que_prendem('foto', pg_temp.id(83)) || privado.casos_que_prendem('convite', pg_temp.id(73)), '{}'::uuid[], 'A15 a casa em uso, ou com CNPJ, não tem foto nem convite presos');

-- ── B. Quem lê ─────────────────────────────────────────────────────────────────
select is((select count(*)::int from privado.operacao_ler_guarda(pg_temp.id(61), 'Apuração sintética', pg_temp.id(9))), 5, 'B1 a equipe lê as cinco peças do caso');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(9), pg_temp.id(23), 'operador');
select is(pg_temp.erro(format('select * from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.id(62), 'Apuração', pg_temp.id(8))), 'sem_permissao operador_id', 'B2 quem é da casa denunciada não lê');
select is(pg_temp.erro(format('select privado.operacao_identificar_vaga(%L, %L, %L)', pg_temp.id(62), pg_temp.id(31), pg_temp.id(8))), 'sem_permissao operador_id', 'B3 nem diz de que vaga a denúncia trata');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(9);
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, criada_em) values (pg_temp.id(63), 'contestacao', pg_temp.id(3), pg_temp.id(3), 'Contestação de suspensão', '2027-01-20 12:00+00');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(36), pg_temp.id(23), g.funcao_id, g.inicio_em, g.fim_em, 'Rua Sintética 36', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Responsável 36', 'urgencia', gen_random_uuid(), pg_temp.id(3), g.publicado_em, 'encerrada' from public.vaga g where g.id = pg_temp.id(34);
select is(array[privado.tem_relacao_com_a_denuncia(pg_temp.id(63), pg_temp.id(12)), privado.tem_relacao_com_o_caso(pg_temp.id(63), pg_temp.id(12))], array[false, true], 'B4 a contestação leva a relação das denúncias de que trata: quem denunciou a casa também não a lê');
create temp table ordens as select a.alvo, privado.operacao_marcar_ordem(a.alvo, pg_temp.id(a.n), 'Ofício sintético', null, pg_temp.id(9), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id from (values ('conta', 3), ('estabelecimento', 23), ('vaga', 36), ('ocorrencia', 62)) a(alvo, n);
select is((select string_agg(alvo, ' ' order by alvo) from ordens where privado.tem_relacao_com_o_caso(id, pg_temp.id(8))), 'conta estabelecimento ocorrencia vaga', 'B5 e a ordem de autoridade, a de quem ela alcança');
select is((select count(*)::int from ordens where privado.tem_relacao_com_o_caso(id, pg_temp.id(9))), 0, 'B6 quem não tem relação lê todas');
select is((select string_agg(pg_temp.erro(format('select privado.operacao_encerrar_ordem(%L, %L)', id, pg_temp.id(8))), ', ') from ordens) || ' / ' || (select count(*) from privado.ordem_de_autoridade where encerrada_em is null), repeat('nao_encontrado ordem_id, ', 3) || 'nao_encontrado ordem_id / 4', 'B7 quem a ordem alcança não a encerra');
select is((select string_agg(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L, %L)', a.alvo, pg_temp.id(a.n), 'Ofício sintético 8', pg_temp.id(8), '{vaga}')), ', ') from (values ('conta', 3), ('conta', 8), ('estabelecimento', 23), ('vaga', 36), ('ocorrencia', 62)) a(alvo, n)) || ' / ' || (select count(*) from privado.ordem_de_autoridade), repeat('sem_permissao operador_id, ', 4) || 'sem_permissao operador_id / 4', 'B8 nem marca, e nada fica gravado');
select is((select string_agg(right(caso_id::text, 2), ' ' order by caso_id) from privado.operacao_casos_da_guarda(pg_temp.id(9)) where caso_id::text like '993%') || ' / ' || (select string_agg(right(caso_id::text, 2), ' ' order by caso_id) from privado.operacao_casos_da_guarda(pg_temp.id(8)) where caso_id::text like '993%'), '61 62 63 / 61', 'B9 o caso com que o operador tem relação não aparece na lista dele');
insert into privado.guarda_da_apuracao (origem, origem_id, dados, ordens, nunca_antes_de) select 'nome', pg_temp.id(3), '{"nome": "Pessoa Sintética 3"}', array[id], privado.agora() from ordens where alvo = 'conta';
create temp table conferidas as select n, privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(n))), pg_temp.id(n)) as c from unnest(array[8, 9]) n;
select is((select string_agg(concat_ws(' ', n, c ->> 'ordens_em_vigor', (c ->> 'casos_abertos')::int - (select count(*) from privado.operacao_casos_da_guarda(pg_temp.id(n)))), ', ' order by n) from conferidas), '8 0 0, 9 4 0', 'B10 nem entra nas contagens da conferência dele');
select is((select (b.c ->> 'copias')::int - (a.c ->> 'copias')::int from conferidas a, conferidas b where a.n = 8 and b.n = 9) || ' ' || (select c ->> 'copias' from conferidas where n = 8), '1 5', 'B11 as cópias do caso 61 contam para os dois, e a da ordem que alcança o operador, só para o outro');
select ok((select casos_ocultos from privado.guarda_da_apuracao_conferencia where operador_id = pg_temp.id(8)) > 0
      and (select casos_ocultos from privado.guarda_da_apuracao_conferencia where operador_id = pg_temp.id(9)) = 0,
      'B13 a conferência grava quantos casos o operador não pôde ver, e zero para quem vê todos');
select ok((select not (c ? 'casos_ocultos') from conferidas where n = 8), 'B13b e não devolve esse número ao operador');
delete from privado.guarda_da_apuracao where origem = 'nome';
select is((select count(*)::int from ordens where privado.operacao_encerrar_ordem(id, pg_temp.id(9))), 4, 'B12 quem não tem relação encerra');
delete from privado.ordem_de_autoridade;
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(63);

-- ── C. Quando sai ──────────────────────────────────────────────────────────────
create temp table ordem as select privado.operacao_marcar_ordem('vaga', pg_temp.id(31), 'Ofício sintético 31', null, pg_temp.id(9)) as id;
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id = pg_temp.id(61);
select pg_temp.agora('2027-01-28 06:30:00');
select is(pg_temp.rotina(), '[]'::jsonb, 'C1 encerrado o caso, a rotina seguinte');
select is(pg_temp.guardadas(), 'evento51 vaga31', 'C2 tira a foto, os convites e a casa; a ordem sobre a vaga segura a vaga e o evento dela');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(81), 'midia-perfil', null), true, 'C3 e o arquivo da foto já pode ser apagado');
select privado.operacao_encerrar_ordem((select id from ordem), pg_temp.id(9));
select pg_temp.rotina();
select is(pg_temp.guardadas(), null, 'C4 acabada a ordem, a guarda se esvazia');

-- ── D. A cópia falha na exclusão da conta ──────────────────────────────────────
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(64), 'denuncia', pg_temp.id(5035), pg_temp.id(24), pg_temp.id(11), 'assedio', 'Relato sintético 64', '2027-01-20 12:00+00');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(37), pg_temp.id(24), g.funcao_id, '2027-02-10 21:00+00', '2027-02-11 02:00+00', 'Rua Sintética 37', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Responsável 37', 'urgencia', gen_random_uuid(), pg_temp.id(4), '2027-01-19 12:00+00', 'publicada' from public.vaga g where g.id = pg_temp.id(34);
insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em) values (pg_temp.id(37), pg_temp.id(64), privado.agora());
alter table privado.guarda_da_apuracao add constraint falha_sintetica check (false) not valid;
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(4)), 'D1 a cópia falha, e a conta fecha na hora');
select is(pg_temp.textos(37), '[removido por exclusão de conta]|[removido por exclusão de conta]', 'D2 o texto já não aparece no app');
select is((select dados ->> 'local' || ' ' || (dados ->> 'responsavel_local') || ' ' || tentativas from privado.guarda_pendente where origem_id = pg_temp.id(37)), 'Rua Sintética 37 Responsável 37 0', 'D3 e o original fica pendente');
select is((select detalhes from privado.falha_execucao where codigo = 'guarda_nao_gravada'), '{"origem": "vaga", "sqlstate": "23514"}'::jsonb, 'D4 a equipe é avisada, sem dado pessoal');

-- ── E. A cópia falha na rotina de 15 dias ──────────────────────────────────────
update public.usuario set anonimizado_em = '2027-01-12 12:00+00' where id = pg_temp.id(4);
update public.estabelecimento set sem_membros_em = '2027-01-12 12:00+00' where id = pg_temp.id(24);
select pg_temp.agora('2027-01-29 06:30:00');
select is(pg_temp.rotina(), '[]'::jsonb, 'E1 a rotina não para: as outras peças seguem');
select is(pg_temp.textos(35) || ' ' || (select nome from public.estabelecimento where id = pg_temp.id(24)), '[removido por exclusão de conta]|[removido por exclusão de conta] Conta encerrada', 'E2 o texto sai do app no prazo');
select is(pg_temp.pendentes() || ' / ' || (select max(tentativas) from privado.guarda_pendente), 'estabelecimento24 vaga35 vaga37 / 1', 'E3 o que não se copiou fica pendente, e a tentativa de hoje foi contada');
select is((select count(*)::int from privado.convite_membro where id = pg_temp.id(74)), 1, 'E4 o convite que não se copiou não se apaga');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(84), 'midia-perfil', null), false, 'E5 nem o arquivo da foto');
alter table privado.guarda_da_apuracao drop constraint falha_sintetica;
select pg_temp.agora('2027-01-30 06:30:00');
select pg_temp.rotina(), privado.validar_expurgo_midia_perfil(pg_temp.id(84), 'midia-perfil', null);
select is(coalesce(pg_temp.pendentes(), '-') || ' / ' || pg_temp.guardadas(), '- / convite74 estabelecimento24 foto84 vaga35 vaga37', 'E6 no dia seguinte, com a guarda boa, tudo vai para ela');
select is((select nunca_antes_de from privado.guarda_da_apuracao where origem_id = pg_temp.id(37)), '2027-02-12 06:30+00'::timestamptz, 'E7 com o prazo contado da exclusão, e não da nova tentativa');

-- O que a excluir-conta faz: os dados e o acesso, tudo ou nada. Devolve 'ok' ou o erro com o tipo da peça.
create function pg_temp.exclui(n int) returns text language plpgsql as $$
declare v_peca text; v_hint text;
begin
  perform privado.excluir_conta(pg_temp.id(n));
  delete from auth.users where id = pg_temp.id(n);
  return 'ok';
exception when others then
  get stacked diagnostics v_peca = pg_exception_detail, v_hint = pg_exception_hint;
  -- 'verificada' quando a consulta de caso/ordem rodou; 'nao_verificada' quando ela falhou (pedido 40).
  return sqlstate || ' ' || v_peca || ' ' || replace(coalesce(v_hint, '-'), 'ligacao_', '');
end $$;

-- ── F. Não dá para saber se há caso; e nem a pendência se grava ────────────────
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where id in (pg_temp.id(62), pg_temp.id(64));
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, recado, expira_em, criada_em, respondida_em, chave, estado)
values (pg_temp.id(41), pg_temp.id(36), pg_temp.id(112), pg_temp.id(23), pg_temp.id(3), 'Recado sintético 41', '2026-10-02 12:00+00', '2026-10-01 12:00+00', '2026-10-01 13:00+00', gen_random_uuid(), 'recusada');
update privado.recurso set ligado = true where chave = 'chamada_direta';
-- O que a pessoa n vê da chamada c: quantas vezes na lista, e o detalhe.
create function pg_temp.ve(n int, c int) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  v := (select count(*) from jsonb_array_elements(public.minhas_chamadas() -> 'itens') i where i ->> 'id' = pg_temp.id(c)::text) || ' ' || pg_temp.erro(format('select public.detalhe_chamada(%L)', pg_temp.id(c)));
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;
select is(pg_temp.ve(12, 41) || ', ' || pg_temp.ve(3, 41), '1 ok, 1 ok', 'F0 (antes, os dois lados veem a chamada)');
alter table public.ocorrencia rename column chamada_id to chamada_id_993;
update public.chamada set recado = null where id = pg_temp.id(41);
select is(pg_temp.pendentes() || ' ' || pg_temp.ve(12, 41) || ', ' || pg_temp.ve(3, 41), 'chamada41 1 ok, 1 ok', 'F0b a que só perdeu o recado, e não ia ser apagada, continua na lista');
delete from privado.guarda_pendente;
update public.chamada set recado = 'Recado sintético 41' where id = pg_temp.id(41);
select lives_ok('select privado.limpar_chamadas_expurgadas(90)', 'F1 sem dar para saber se há caso, a rotina das chamadas segue');
select is((select coalesce(recado, 'sem recado') from public.chamada where id = pg_temp.id(41)) || ' / ' || pg_temp.pendentes(), 'sem recado / chamada41', 'F2 o recado sai do app, fica pendente, e a chamada espera por ele');
select is(pg_temp.ve(12, 41) || ', ' || pg_temp.ve(3, 41), '0 nao_encontrado -, 0 nao_encontrado -', 'F2a e, enquanto espera, não aparece para nenhum dos dois lados');
select privado.limpar_chamadas_expurgadas(90);
select is((select count(*)::int from public.chamada where id = pg_temp.id(41)), 1, 'F2b outra passada da rotina também não apaga a chamada que espera');
alter table public.ocorrencia rename column chamada_id_993 to chamada_id;
-- A conferência semanal conta a pendência com mais de 3 dias e avisa.
create function pg_temp.antigas() returns text language sql as $$
  select (privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(9))), pg_temp.id(9)) ->> 'pendentes_antigas') $$;
create function pg_temp.avisos() returns int language sql as $$ select count(*)::int from privado.alerta_emitido where codigo = 'guarda_pendente_antiga' $$;
update privado.guarda_pendente set criada_em = privado.agora() - interval '3 days';
select is(pg_temp.antigas() || ' ' || pg_temp.avisos(), '0 0', 'F2c com 3 dias certos, a conferência semanal ainda não avisa');
update privado.guarda_pendente set criada_em = privado.agora() - interval '3 days 1 minute';
select pg_temp.antigas();
select is((select pendentes_antigas from privado.guarda_da_apuracao_conferencia order by id desc limit 1) || ' ' || pg_temp.avisos(), '1 1', 'F2d passados os 3 dias, conta, anota e avisa a equipe');
select is((select q.message from pgmq.q_email q where q.message ->> 'codigo' = 'guarda_pendente_antiga'), '{"tipo": "alerta", "codigo": "guarda_pendente_antiga", "valor": 1}'::jsonb, 'F2e o aviso só leva a contagem');
select is(pg_temp.pendentes(), 'chamada41', 'F2f e nada se apaga sozinho');
alter table public.ocorrencia rename column chamada_id to chamada_id_993;
create or replace function pg_temp.quebra() returns trigger language plpgsql as $$ begin raise exception 'falha sintética'; end $$;
create trigger quebra before insert on privado.guarda_pendente for each row execute function pg_temp.quebra();
select throws_ok(format('update public.vaga set local = %L where id = %L', '[removido por exclusão de conta]', pg_temp.id(36)), 'P0001', 'falha sintética', 'F3 se nem a pendência se grava, a rotina para sem apagar');
select is(pg_temp.exclui(12), 'ZG001 email nao_verificada', 'F3b sem dar para saber (a consulta falha), trata como ligada e não conclui; o aviso dirá ligação não verificada');
drop trigger quebra on privado.guarda_pendente;
alter table public.ocorrencia rename column chamada_id_993 to chamada_id;
select is(pg_temp.rotina(), '[]'::jsonb, 'F4 na rotina seguinte, dá para saber');
select is(coalesce(pg_temp.pendentes(), '-') || ' ' || (select count(*) from privado.guarda_da_apuracao where origem = 'chamada') || ' ' || (select count(*) from public.chamada where id = pg_temp.id(41)), '- 0 0', 'F5 não há caso: o recado se apaga, e a chamada também');
-- ── G. Na exclusão da conta, nem a cópia nem a pendência se gravam ─────────────
-- Casa 25 (CPF), conta 5: vaga 38 no ar, com uma denúncia dela. Casa 26, conta 6: vaga 39, sem caso, e uma ordem sobre a conta 6.
-- Casa 27, conta 7: vaga 40, sem caso nem ordem.   13: profissional com uma ordem sobre a conta.   14: profissional sem nada.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c993-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[5, 6, 7, 13, 14]) n;
insert into auth.users (id, email) select pg_temp.id(n), 'c993-' || n || '@frila.test' from unnest(array[5, 6, 7, 13, 14]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[13, 14]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa 993 ' || n, '9930000013' || n, 'evento', 'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from generate_series(5, 7) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from generate_series(5, 7) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(80 + n), pg_temp.id(n), pg_temp.id(20 + n), 'estabelecimento', 'foto_perfil', 'sintetica/993-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada' from generate_series(5, 7) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(33 + n), pg_temp.id(20 + n), g.funcao_id, '2027-02-10 21:00+00', '2027-02-11 02:00+00', 'Rua Sintética ' || 33 + n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Responsável ' || 33 + n, 'urgencia', gen_random_uuid(), pg_temp.id(n), '2027-01-19 12:00+00', 'publicada'
  from generate_series(5, 7) n, public.vaga g where g.id = pg_temp.id(34);
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(65), 'denuncia', pg_temp.id(25), pg_temp.id(11), 'assedio', 'Relato sintético 65', '2027-01-20 12:00+00');
insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em) values (pg_temp.id(38), pg_temp.id(65), privado.agora());
select privado.operacao_marcar_ordem('conta', pg_temp.id(n), 'Ofício sintético ' || n, null, pg_temp.id(9), pecas) from (values (6, array['vaga']), (13, array['nome'])) o(n, pecas);
-- Tudo o que a exclusão mexe, com a foto, o acesso e a fila de arquivos a apagar.
create function pg_temp.retrato(n int) returns text language sql as $$
  select md5(concat_ws('|', (select u::text from public.usuario u where u.id = pg_temp.id(n)), (select a::text from auth.users a where a.id = pg_temp.id(n)),
    (select string_agg(m::text, ',' order by m::text) from public.membro_estabelecimento m where m.usuario_id = pg_temp.id(n)), (select e::text from public.estabelecimento e where e.id = pg_temp.id(20 + n)),
    (select string_agg(v::text, ',' order by v.id) from public.vaga v where v.publicado_por = pg_temp.id(n)), (select m::text from privado.midia m where m.id = pg_temp.id(80 + n)),
    (select f::text from public.profissional f where f.usuario_id = pg_temp.id(n)), (select count(*) from pgmq.q_expurgo_midia), (select count(*) from pgmq.q_email))) $$;
create temp table retratos as select n, pg_temp.retrato(n) as r from unnest(array[5, 6, 13]) n;
alter table privado.guarda_da_apuracao add constraint falha_sintetica check (false) not valid;
create trigger quebra before insert on privado.guarda_pendente for each row execute function pg_temp.quebra();
select is(pg_temp.exclui(5), 'ZG001 vaga verificada', 'G1 ligada a um caso, a exclusão não se conclui, e o erro só diz o tipo da peça');
select is(pg_temp.exclui(6), 'ZG001 vaga verificada', 'G2 ligada a uma ordem, também não');
select is(pg_temp.exclui(13), 'ZG001 nome verificada', 'G3 nem quando a peça é o nome, que sai no fim da exclusão');
select is((select string_agg(n::text, ' ' order by n) from retratos where r = pg_temp.retrato(n)), '5 6 13', 'G4 e nada mudou: o cadastro, a casa, a vaga, a foto, o acesso e os arquivos a apagar');
-- A peça sem caso nem ordem nem chega a ser copiada: para a falha alcançar também a dela, quem falha é a função inteira.
alter function privado.guardar_peca(text, uuid, uuid, jsonb, timestamptz) rename to guardar_peca_993;
select is(pg_temp.exclui(7), 'ok', 'G5 limite 1: a consulta responde não-ligada e a exclusão da casa segue, mesmo na falha dupla');
select is(pg_temp.exclui(14), 'ok', 'G6 e a do profissional também');
select is(pg_temp.textos(40) || ' ' || (select count(*) from auth.users where id in (pg_temp.id(7), pg_temp.id(14))), '[removido por exclusão de conta]|[removido por exclusão de conta] 0', 'G7 com o texto fora do app e o acesso encerrado');
alter function privado.guardar_peca_993(text, uuid, uuid, jsonb, timestamptz) rename to guardar_peca;
drop trigger quebra on privado.guarda_pendente;
select is(pg_temp.exclui(5), 'ok', 'G8 a pendência volta a funcionar: a pessoa tenta de novo e conclui, mesmo sem a cópia');
select is((select string_agg(origem, ' ' order by origem) from privado.guarda_pendente where origem_id = pg_temp.id(38)), 'vaga', 'G9 e o texto da vaga fica pendente');
alter table privado.guarda_da_apuracao drop constraint falha_sintetica;
select is(pg_temp.exclui(6) || ' ' || pg_temp.exclui(13), 'ok ok', 'G10 a cópia volta a funcionar: as outras duas também concluem');
select is(pg_temp.g('vaga', 39) ->> 'local' || ' / ' || (pg_temp.g('nome', 13) ->> 'nome'), 'Rua Sintética 39 / Pessoa Sintética 13', 'G11 com a cópia guardada');
select is((select count(*)::int from auth.users where id in (pg_temp.id(5), pg_temp.id(6), pg_temp.id(13))), 0, 'G12 e sem acesso');
select is((select count(*)::int from privado.falha_execucao where detalhes::text ~ '(Sintética|frila\.test|99300000)'), 0, 'G13 o que fica registrado não leva conteúdo nem conta');
select is(has_function_privilege('authenticated', 'privado.excluir_conta(uuid)', 'execute') or has_function_privilege('anon', 'privado.excluir_conta(uuid)', 'execute'), false, 'G14 o app não chama a exclusão direto: o erro ZG001 só chega à excluir-conta');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) p, unnest(array['select', 'insert', 'update', 'delete']) x where has_table_privilege(p, 'privado.guarda_pendente', x))
        + (select count(*)::int from pg_proc f, unnest(array['anon', 'authenticated', 'service_role']) p where f.pronamespace = 'privado'::regnamespace
             and f.proname in ('guardar_peca', 'avisar_guarda_nao_gravada', 'concluir_guarda_pendente', 'tem_relacao_com_o_caso') and has_function_privilege(p, f.oid, 'execute')), 0, 'F6 nenhum papel do app nem do serviço alcança a pendência');
-- ── H. O vigia vê o caso que nenhuma conferência pôde registrar (ponto cego das listas) ──
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where resolvido_em is null;
delete from privado.guarda_da_apuracao_conferencia;
delete from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia';
select pg_temp.agora('2027-03-01 06:30:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values (pg_temp.id(95), 'contratante', 'Pessoa Sintética 95', 'c993-95@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values (pg_temp.id(95), 'Casa 993 95', '99300000195', 'evento', 'Rua Sintética 95', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(95), pg_temp.id(95), 'administrador'), (pg_temp.id(9), pg_temp.id(95), 'operador');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(95), 'denuncia', pg_temp.id(95), pg_temp.id(11), 'assedio', 'Relato sintético 95', '2027-01-20 12:00+00');
select is((select count(*)::int from privado.operacao_casos_da_guarda(pg_temp.id(9)) where caso_id = pg_temp.id(95)), 0, 'H1 o caso some da lista do operador que tem relação com ele');
select privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(9))), pg_temp.id(9));
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia' and ultimo_em = privado.agora()), 1, 'H2 o vigia alerta, só com a contagem, o caso antigo que não entrou em nenhuma conferência');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(9) and estabelecimento_id = pg_temp.id(95);
delete from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia';
select privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(9))), pg_temp.id(9));
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia' and ultimo_em = privado.agora()), 0, 'H3 entrando numa conferência, o vigia não alerta mais');
delete from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia';
select pg_temp.agora('2027-04-10 06:30:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values (pg_temp.id(96), 'contratante', 'Pessoa Sintética 96', 'c993-96@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values (pg_temp.id(96), 'Casa 993 96', '99300000196', 'evento', 'Rua Sintética 96', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(96), pg_temp.id(96), 'administrador');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(96), 'denuncia', pg_temp.id(96), pg_temp.id(11), 'assedio', 'Relato sintético 96', '2027-03-05 12:00+00');
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia' and ultimo_em = privado.agora()), 0, 'H4 caso que virou antigo sem nenhuma conferência depois ainda não alerta (a janela espera a próxima)');

-- ── I. O mesmo corte de "antigo" na lista e no vigia, e a conferência que parou de ser feita ──
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where resolvido_em is null;
delete from privado.guarda_da_apuracao_conferencia;
delete from privado.alerta_emitido where codigo in ('caso_guarda_sem_conferencia', 'conferencia_da_guarda_atrasada');
select pg_temp.agora('2027-04-10 06:30:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values (pg_temp.id(97), 'contratante', 'Pessoa Sintética 97', 'c993-97@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values (pg_temp.id(97), 'Casa 993 97', '99300000197', 'evento', 'Rua Sintética 97', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(97), pg_temp.id(97), 'administrador');
-- Caso entre 30 e 31 dias: às 2027-04-10 06:30, criado 2027-03-10 12:00 tem ~30,8 dias (floor = 30).
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(97), 'denuncia', pg_temp.id(97), pg_temp.id(11), 'assedio', 'Relato sintético 97', '2027-03-10 12:00+00');
select is((select count(*)::int from privado.operacao_casos_da_guarda(pg_temp.id(9)) where caso_id = pg_temp.id(97) and dias > 30), 0, 'I1a a lista não chama de antigo o caso com menos de 31 dias completos');
select privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(9))), pg_temp.id(9));
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'caso_guarda_sem_conferencia' and ultimo_em = privado.agora()), 0, 'I1b o vigia usa o mesmo corte da lista: não alerta o caso de 30 a 31 dias');
delete from privado.guarda_da_apuracao_conferencia;
delete from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada';
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada' and ultimo_em = privado.agora()), 1, 'I2 sem nenhuma conferência e com caso aberto, o vigia alerta a conferência atrasada');
delete from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada';
select privado.operacao_conferir_guarda((select coalesce(jsonb_object_agg(caso_id, 'Aguarda resposta'), '{}') from privado.operacao_casos_da_guarda(pg_temp.id(9))), pg_temp.id(9));
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada' and ultimo_em = privado.agora()), 0, 'I3 feita a conferência, o vigia não alerta mais a conferência atrasada');
-- I4: nunca houve conferência, mas o caso é recém-aberto: conta os dias desde o caso aberto, não um número fixo, e não alerta.
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where resolvido_em is null;
delete from privado.guarda_da_apuracao_conferencia;
delete from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada';
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em) values (pg_temp.id(98), 'contratante', 'Pessoa Sintética 98', 'c993-98@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values (pg_temp.id(98), 'Casa 993 98', '99300000198', 'evento', 'Rua Sintética 98', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(98), pg_temp.id(98), 'administrador');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(98), 'denuncia', pg_temp.id(98), pg_temp.id(11), 'assedio', 'Relato sintético 98', privado.agora());
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada' and ultimo_em = privado.agora()), 0, 'I4 sem conferência mas com caso recém-aberto, o vigia conta os dias do caso (zero) e ainda não alerta');

-- ── I5 a I7: os cantos que faltam. Sem caso aberto não há alerta, e a conferência velha não pesa sobre o caso novo. ──
create function pg_temp.atrasada() returns int language plpgsql as $$
declare v int;
begin
  delete from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada';
  perform privado.verificar_saude();
  select count(*)::int into v from privado.alerta_emitido where codigo = 'conferencia_da_guarda_atrasada' and ultimo_em = privado.agora();
  return v;
end $$;
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada' where resolvido_em is null;
delete from privado.guarda_da_apuracao_conferencia;
select is(pg_temp.atrasada(), 0, 'I5 sem conferência e sem caso aberto, não alerta');
-- Uma conferência feita e 30 dias parados.
select privado.operacao_conferir_guarda('{}', pg_temp.id(9));
select pg_temp.agora('2027-05-10 06:30:00');
select is(pg_temp.atrasada(), 0, 'I6 conferência velha e nenhum caso aberto: não alerta');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em) values (pg_temp.id(99), 'denuncia', pg_temp.id(98), pg_temp.id(11), 'assedio', 'Relato sintético 99', privado.agora() - interval '1 day');
select is(pg_temp.atrasada(), 0, 'I7a conferência velha e caso de ontem: conta do caso, não alerta');
select pg_temp.agora('2027-05-20 06:30:00');
select is(pg_temp.atrasada(), 1, 'I7b passados mais de 10 dias do caso sem nova conferência, alerta');

select * from finish();
rollback;
