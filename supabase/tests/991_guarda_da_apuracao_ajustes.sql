-- 991_guarda_da_apuracao_ajustes.sql
--
-- A guarda da apuração (20261224254000): a vaga que a triagem identifica, as peças da ordem de autoridade e a conferência semanal.
--   Casa 21, conta 1. Denúncia 61, da 11, contra a casa, sem dizer a vaga. Denúncia 62, da 12, igual.
--   31  antiga, com um turno da 11       32  antiga, com uma chamada direta à 11       33  no ar na hora das denúncias
--   34  antiga, sem nada com a 11        35  de outra casa
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-976';
select plan(46);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c976-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 9, 11, 12, 13, 14]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(9));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa 976 ' || n, '976000000001' || n, 'food_service', 'Rua Sintética 976', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador'), (pg_temp.id(2), pg_temp.id(22), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 14) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(case n when 35 then 22 else 21 end), (select id from public.funcao where nome = 'garçom'), d.ini, d.ini + interval '5 hours', 'Rua Sintética ' || n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(case n when 35 then 2 else 1 end), d.ini - interval '2 days', 'encerrada'
  from generate_series(31, 35) n, lateral (select case n when 33 then '2027-01-10 21:00+00' else '2026-12-20 21:00+00' end::timestamptz + (n - 31) * interval '6 hours' * (n <> 33)::int as ini) d;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4031), id, inicio_em, fim_em, 'cancelada', pg_temp.id(111), publicado_em from public.vaga where id = pg_temp.id(31);
insert into public.turno (id, posicao_id, valor_acordado_centavos) values (pg_temp.id(5031), pg_temp.id(4031), 15000);
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, recado, expira_em, criada_em, respondida_em, chave, estado)
select pg_temp.id(x.c), pg_temp.id(x.v), pg_temp.id(x.p), pg_temp.id(21), pg_temp.id(1), 'Recado sintético ' || x.c, '2026-12-20 12:00+00', '2026-12-19 12:00+00', '2026-12-19 13:00+00', gen_random_uuid(), 'recusada'
  from (values (42, 32, 111), (43, 32, 113)) x(c, v, p);
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(61), 'denuncia', null, pg_temp.id(21), pg_temp.id(11), 'outro', 'Relato sintético 61', '2027-01-10 18:00+00'),
       (pg_temp.id(62), 'denuncia', null, pg_temp.id(21), pg_temp.id(12), 'outro', 'Relato sintético 62', '2027-01-10 19:00+00'),
       (pg_temp.id(63), 'denuncia', pg_temp.id(5031), pg_temp.id(21), pg_temp.id(13), 'outro', 'Relato sintético 63', '2027-01-10 20:00+00');
update public.ocorrencia set resolvido_em = '2027-01-11 11:00+00', resultado = 'Encerrada' where id = pg_temp.id(63);
create function pg_temp.guardadas(o text) returns text language sql as
  $$ select string_agg(right(origem_id::text, 2) || ':' || (select string_agg(right(c::text, 2), '+' order by c) from unnest(casos) c), ' ' order by origem_id) from privado.guarda_da_apuracao where origem = o $$;
create function pg_temp.erro(sql text) returns text language plpgsql as $$
begin execute sql; return 'ok'; exception when sqlstate 'PGRST' then return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-'); when others then return sqlstate || ' ' || sqlerrm; end $$;
create function pg_temp.rotina() returns jsonb language sql as $$ select privado.executar_retencao_diaria() -> 'falhas' $$;

-- ── A. A denúncia da casa, sem dizer a vaga ────────────────────────────────────
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(1)), 'A1 a casa denunciada exclui a conta');
select pg_temp.agora('2027-01-27 06:30:00');
select is(pg_temp.rotina(), '[]'::jsonb, 'A2 a rotina diária roda sem falha');
select is(pg_temp.guardadas('vaga'), '31:61 32:61 33:61+62', 'A3 ficam a do turno, a da chamada direta e a que estava no ar; a sem ligação, não');
select is(pg_temp.guardadas('chamada'), '42:61', 'A4 e o recado da chamada a quem denunciou, não o da chamada a outra pessoa');

-- ── B. A triagem diz a vaga ────────────────────────────────────────────────────
select is(pg_temp.erro(format('select privado.operacao_identificar_vaga(%L, %L, %L)', pg_temp.id(61), pg_temp.id(31), pg_temp.id(13))), 'sem_permissao operador_id', 'B1 só a Equipe Frila identifica');
select is(pg_temp.erro(format('select privado.operacao_identificar_vaga(%L, %L, %L)', pg_temp.id(61), pg_temp.id(35), pg_temp.id(9))), 'nao_encontrado vaga_id', 'B2 a vaga tem de ser da casa denunciada');
select is(pg_temp.erro(format('select privado.operacao_identificar_vaga(%L, %L, %L)', pg_temp.id(63), pg_temp.id(31), pg_temp.id(9))), 'nao_encontrado denuncia_id', 'B3 e a denúncia, aberta');
select is(privado.operacao_identificar_vaga(pg_temp.id(61), pg_temp.id(31), pg_temp.id(9)), 3, 'B4 identificada a 31, a 32, a 33 e a chamada se soltam da denúncia');
select is((select string_agg(right(origem_id::text, 2) || ':' || coalesce((select string_agg(right(c::text, 2), '+' order by c) from unnest(casos) c), '-'), ' ' order by origem, origem_id) from privado.guarda_da_apuracao where origem in ('vaga', 'chamada')),
  '42:- 31:61 32:- 33:62', 'B5 a 33 continua presa pela outra denúncia');
select is((select identificada_por from privado.denuncia_vaga where denuncia_id = pg_temp.id(61)), pg_temp.id(9), 'B6 com o registro de quem identificou');
select is(pg_temp.rotina(), '[]'::jsonb, 'B7 a rotina seguinte');
select is(coalesce(pg_temp.guardadas('vaga'), '-') || ' / ' || coalesce(pg_temp.guardadas('chamada'), '-'), '31:61 33:62 / -', 'B8 apaga as que se soltaram');
select is(privado.casos_que_prendem('vaga', pg_temp.id(32)), '{}'::uuid[], 'B9 e a denúncia não volta a alcançar as outras vagas');
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, criada_em) values (pg_temp.id(64), 'denuncia', pg_temp.id(5031), pg_temp.id(21), pg_temp.id(13), 'outro', '2027-01-27 06:00+00');
select is(pg_temp.erro(format('select privado.operacao_identificar_vaga(%L, %L, %L)', pg_temp.id(64), pg_temp.id(31), pg_temp.id(9))), 'campo_invalido denuncia_id', 'B10 a denúncia de um turno já diz a vaga');

-- ── C. As peças da ordem de autoridade ─────────────────────────────────────────
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(80 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'sintetica/976-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada' from unnest(array[13, 14]) n;
create temp table ordens as
select privado.operacao_marcar_ordem('conta', pg_temp.id(13), 'Ofício sintético 13', null, pg_temp.id(9), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as so_padrao,
       privado.operacao_marcar_ordem('conta', pg_temp.id(14), 'Ofício sintético 14', null, pg_temp.id(9), array['nome', 'email', 'foto']) as com_pessoa;
savepoint c1;
select privado.operacao_marcar_ordem('vaga', pg_temp.id(31), 'Ofício sintético 31', null, pg_temp.id(9)) as ordem_c1 \gset
select pecas::text as pecas_c1 from privado.ordem_de_autoridade where id = :'ordem_c1' \gset
rollback to savepoint c1;
select is(:'pecas_c1'::text[], array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'], 'C1 nome, e-mail e foto só quando ditos');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L, %L)', 'conta', pg_temp.id(13), 'Ofício', pg_temp.id(9), '{}')), 'campo_invalido pecas', 'C2 a ordem pede ao menos uma peça');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L, %L)', 'conta', pg_temp.id(13), 'Ofício', pg_temp.id(9), '{senha}')), 'campo_invalido pecas', 'C3 de um tipo conhecido');
select is(pg_temp.erro(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L, %L)', 'vaga', pg_temp.id(31), 'Ofício', pg_temp.id(9), '{nome}')), 'campo_invalido pecas', 'C4 e nome e e-mail são de uma conta');
select privado.excluir_conta(pg_temp.id(13)), privado.excluir_conta(pg_temp.id(14));
select is((select string_agg(nome || coalesce(email, ''), ' ' order by id) from public.usuario where id in (pg_temp.id(13), pg_temp.id(14))), 'Conta encerrada Conta encerrada', 'C5 as duas contas perdem nome e e-mail na hora');
select is((select jsonb_object_agg(origem, dados) from privado.guarda_da_apuracao where origem in ('nome', 'email')), '{"nome": {"nome": "Pessoa Sintética 14"}, "email": {"email": "c976-14@frila.test"}}'::jsonb, 'C6 e só os da ordem que os pede vão para a guarda');
select is((select max(nunca_antes_de) from privado.guarda_da_apuracao where origem in ('nome', 'email')), privado.agora(), 'C7 sem prazo além do da ordem');
select pg_temp.agora('2027-02-12 06:30:00');
select is(pg_temp.rotina(), '[]'::jsonb, 'C8 aos 15 dias, a rotina tira as fotos do app');
select is((select string_agg(estado, ' ' order by id) from privado.midia where id in (pg_temp.id(93), pg_temp.id(94))), 'removida removida', 'C9 as duas');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(93), 'midia-perfil', null), true, 'C10 o arquivo da conta sem essa peça pode ser apagado');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(94), 'midia-perfil', null), false, 'C11 o da ordem que pede a foto, não');
select is((select dados from privado.guarda_da_apuracao where origem = 'foto'), '{"arquivo": "sintetica/976-14.jpg"}'::jsonb, 'C12 e a guarda diz qual é o arquivo');
select is((select string_agg(origem, ' ' order by origem) from privado.operacao_ler_guarda((select com_pessoa from ordens), 'Ofício sintético', pg_temp.id(9))), 'email foto nome', 'C13 a equipe lê as três peças daquela ordem');
select privado.operacao_encerrar_ordem((select com_pessoa from ordens), pg_temp.id(9));
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(94), 'midia-perfil', null), true, 'C14 acabada a ordem, o arquivo pode ser apagado');
select pg_temp.rotina();
select is((select count(*)::int from privado.guarda_da_apuracao where origem in ('nome', 'email', 'foto')), 0, 'C15 e nome, e-mail e foto saem da guarda');

-- A peça presa só pela ordem, com o texto saindo em duas vezes: a segunda parte se junta à primeira.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(36), pg_temp.id(22), g.funcao_id, g.inicio_em, g.fim_em, 'Rua Sintética 36', g.ponto, g.regiao_administrativa, g.valor_centavos, 1, true, false, false, 'Pessoa Sintética 36', 'Traje 36', 'Observação 36',
       'urgencia', gen_random_uuid(), pg_temp.id(2), g.publicado_em, 'encerrada' from public.vaga g where g.id = pg_temp.id(35);
create temp table ordem36 as select privado.operacao_marcar_ordem('vaga', pg_temp.id(36), 'Ofício sintético 36', null, pg_temp.id(9)) as id;
delete from privado.falha_execucao;
update public.vaga set local = '[removido por exclusão de conta]' where id = pg_temp.id(36);
update public.vaga set responsavel_local = '[removido por exclusão de conta]', traje = null, observacoes = null where id = pg_temp.id(36);
select is((select dados - 'ponto' from privado.guarda_da_apuracao where origem_id = pg_temp.id(36)),
  '{"local": "Rua Sintética 36", "responsavel_local": "Pessoa Sintética 36", "traje": "Traje 36", "observacoes": "Observação 36"}'::jsonb, 'C16 presa só por uma ordem, a peça que sai em duas vezes fica inteira na guarda');
select is((select casos::text || ordens::text from privado.guarda_da_apuracao where origem_id = pg_temp.id(36)), '{}{' || (select id from ordem36) || '}', 'C17 sem caso, presa pela ordem');
select is((select count(*)::int from privado.falha_execucao where codigo = 'guarda_nao_gravada'), 0, 'C18 e nenhuma cópia falha');
select privado.operacao_encerrar_ordem((select id from ordem36), pg_temp.id(9));

-- ── D. A conferência semanal ───────────────────────────────────────────────────
select is(pg_temp.erro(format('select privado.operacao_conferir_guarda(%L, %L)', '{}', pg_temp.id(12))), 'sem_permissao operador_id', 'D1 só a Equipe Frila confere');
select is((select string_agg(right(caso_id::text, 2) || ' ' || dias, ', ' order by caso_id) from privado.operacao_casos_da_guarda(pg_temp.id(9)) where caso_id::text like '976%'), '61 32, 62 32, 64 16', 'D2 a equipe vê os casos abertos e há quantos dias');
select is(pg_temp.erro(format('select privado.operacao_conferir_guarda(%L, %L)', jsonb_build_object(pg_temp.id(61), 'Aguarda resposta da casa'), pg_temp.id(9))), 'campo_obrigatorio motivos', 'D3 cada caso com mais de 30 dias precisa do motivo');
create temp table motivos as select jsonb_object_agg(caso_id, 'Aguarda resposta') as m from privado.operacao_casos_da_guarda(pg_temp.id(9)) where dias > 30;
select ok((privado.operacao_conferir_guarda((select m from motivos), pg_temp.id(9)) ->> 'casos_abertos')::int >= 3, 'D4 com os motivos, a conferência é aceita');
select is((select operador_id::text || ' ' || conferida_em || ' ' || (casos_antigos ->> pg_temp.id(61)::text) || ' ' || (casos_antigos ? pg_temp.id(64)::text) from privado.guarda_da_apuracao_conferencia),
  pg_temp.id(9)::text || ' ' || privado.agora() || ' Aguarda resposta false', 'D5 e fica anotada: quem, quando e por que os antigos seguem abertos');

-- ── E. A cópia que falha acende o alerta; e quem alcança ───────────────────────
delete from privado.alerta_emitido where codigo = 'falha_execucao_edge_function';
delete from privado.falha_execucao;
alter table privado.guarda_da_apuracao add constraint falha_sintetica check (false) not valid;
select privado.operacao_marcar_ordem('conta', pg_temp.id(2), 'Ofício sintético 2', null, pg_temp.id(9), array['nome']);
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(2)), 'E1 com a guarda quebrada, a exclusão segue');
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo = 'falha_execucao_edge_function' and ultimo_em = privado.agora()), 1, 'E2 e o alerta da equipe sai na conferência seguinte');
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) p, unnest(array['denuncia_vaga', 'guarda_da_apuracao_conferencia']) t where has_table_privilege(p, 'privado.' || t, 'select, insert, update, delete'))
        + (select count(*)::int from pg_proc f, unnest(array['anon', 'authenticated', 'service_role']) p where f.pronamespace = 'privado'::regnamespace
             and f.proname in ('operacao_identificar_vaga', 'operacao_casos_da_guarda', 'operacao_conferir_guarda', 'guardar_foto_da_ordem', 'operacao_marcar_ordem') and has_function_privilege(p, f.oid, 'execute')), 0, 'E3 nenhum papel do app nem do serviço alcança as tabelas e as funções novas');

-- ── F. O que a própria tabela recusa, mesmo sem passar pelas operações ────────
create function pg_temp.ordem(alvo text default 'conta', referencia text default 'Ofício sintético', pecas text default '{vaga}', encerrada timestamptz default null) returns text language sql as
  $$ select pg_temp.erro(format('insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por, encerrada_em) values (%L, %L, %L, %L, %L, %L)', alvo, pg_temp.id(9), referencia, pecas, pg_temp.id(9), encerrada)) $$;
select is(pg_temp.ordem(), 'ok', 'F1 a ordem completa entra');
select is(split_part(pg_temp.ordem(alvo => 'pessoa'), ' ', 1), '23514', 'F2 o alvo é de um tipo conhecido');
select is(split_part(pg_temp.ordem(referencia => '  a  '), ' ', 1), '23514', 'F3 a referência tem 3 letras ou mais');
select is(array[split_part(pg_temp.ordem(pecas => '{}'), ' ', 1), split_part(pg_temp.ordem(pecas => '{senha}'), ' ', 1)], array['23514', '23514'], 'F4 há ao menos uma peça, e de um tipo conhecido');
select is(split_part(pg_temp.ordem(encerrada => privado.agora()), ' ', 1), '23514', 'F5 a ordem encerrada diz quem a encerrou');
alter table privado.guarda_da_apuracao drop constraint falha_sintetica;
select is(split_part(pg_temp.erro(format('insert into privado.guarda_da_apuracao (origem, origem_id, dados, nunca_antes_de) values (%L, %L, %L, privado.agora())', 'senha', pg_temp.id(9), '{}')), ' ', 1), '23514', 'F6 e a guarda só aceita as peças conhecidas');
select * from finish();
rollback;
