-- A ordem de autoridade sobre a denúncia segura o conteúdo denunciado e as cópias dele, e os comandos da equipe conferem quem os
-- usa (20261225413000). Ids `10630000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1063';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(64);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10630000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 é da casa; 3 é da equipe e não tem relação com caso nenhum; 4 publicou as vagas sem ser da casa; 5 criou a chamada;
-- 6 disse que conhece a parte; 7 passou o caso por falta de tempo. 12 a 18 são denunciados, 21 a 27 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1063.invalid', now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || chr(64 + n),
       'p' || n || '@t1063.invalid', '+5561999063' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 4, 5, 6, 7, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 4, 5, 6, 7]) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from unnest(array[12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30]) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(116), (select id from public.funcao where nome = 'garçom');
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote)
select pg_temp.id(116), (select id from public.funcao where nome = 'garçom'), 'diaria', 15000, 'Pacote sintético denunciado';
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(51), 'Casa Sintética 1063', '99999999999900', 'food_service', 'Rua Sintética 1063', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(51), 'administrador');
update privado.recurso set ligado = true where chave = 'perfil_rico';
update privado.configuracao_app set foto_de_perfil = true;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(51), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1063, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false,
       'Recebe Sintético', 'Texto sintético da vaga ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(4), '2027-01-10 12:00+00'
  from unnest(array[31, 32, 33]) v;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
select pg_temp.id(70 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1063-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada', '2027-01-10 12:00+00'
  from unnest(array[13, 17]) n;
insert into storage.objects (bucket_id, name) select 'midia-perfil', 'perfil/1063-' || n || '.jpg' from unnest(array[13, 17]) n on conflict do nothing;
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(60), pg_temp.id(32), pg_temp.id(115), pg_temp.id(51), pg_temp.id(5), 'expirada', 'Recado sintético denunciado',
        '2027-01-11 11:00+00', '2027-01-10 12:00+00', gen_random_uuid());

create temp table caso (k text primary key, oc uuid, esc uuid, ordem uuid);
create function pg_temp.denuncia(conta int, alvo_tipo text, alvo int, conteudo text, motivo text, vaga int default null, chamada int default null) returns uuid
language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
  v_vaga uuid := pg_temp.id(vaga);
  v_chamada uuid := pg_temp.id(chamada);
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => alvo_tipo, alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, vaga_id => v_vaga, chamada_id => v_chamada, parece_menor => 'nao',
    papel => case when motivo in ('conteudo_intimo', 'violencia_mulher') then 'outra_pessoa' end);
  reset role;
  perform pg_temp.como(null);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$ select esc from caso c where c.k = esc.k $$;

-- Os cinco conteúdos, denunciados e retirados. Só a denúncia vai levar a ordem.
insert into caso (k, oc) values ('perfil', pg_temp.denuncia(21, 'profissional', 112, 'texto_perfil', 'outro')),
                                ('foto', pg_temp.denuncia(22, 'profissional', 113, 'foto_perfil', 'outro')),
                                ('vaga', pg_temp.denuncia(23, 'estabelecimento', 51, 'texto_vaga', 'outro', 31)),
                                ('nome', pg_temp.denuncia(24, 'profissional', 114, 'nome', 'violencia_mulher')),
                                ('recado', pg_temp.denuncia(15, 'estabelecimento', 51, 'recado_chamada', 'outro', null, 60));
update privado.denuncia_detalhe d set automatico = 'limite' from caso c where d.ocorrencia_id = c.oc and c.k in ('perfil', 'vaga', 'recado');
set local frila.problema_no_endereco = 'nao';
create function pg_temp.retira(k text) returns uuid language sql as $$
  select privado.aplicar_decisao(pg_temp.oc(k), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', false, 'ofensa');
  select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k);
$$;
update caso set esc = pg_temp.retira(k) where k <> 'nome';
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'trocar', 'motivo sintético') \g /dev/null
select privado.operacao_trocar_nome(pg_temp.oc('nome'), pg_temp.id(3), 'retirar', 'motivo sintético') \g /dev/null
select privado.operacao_encerrar_denuncia(pg_temp.oc('nome'), 'Caso sintético encerrado', pg_temp.id(3)) \g /dev/null
update caso set esc = (select e.id from privado.conteudo_escondido e where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = caso.oc::text) where k = 'nome';

create function pg_temp.sobra(k text) returns text language sql as $$
  select case k
    when 'vaga' then coalesce((select t.observacoes from privado.texto_da_vaga_ocultado t where t.vaga_id = pg_temp.id(31)), '')
    when 'foto' then (select estado::text from privado.midia where id = pg_temp.id(83))
    else coalesce((select e.original ->> case k when 'perfil' then 'apresentacao' when 'nome' then 'nome' else 'recado' end
                     from privado.conteudo_escondido e where e.id = pg_temp.esc(k)), '') end
$$;
create function pg_temp.os_cinco() returns text language sql as
  $$ select concat_ws(' | ', pg_temp.sobra('vaga'), pg_temp.sobra('foto'), pg_temp.sobra('perfil'), pg_temp.sobra('nome'), pg_temp.sobra('recado')) $$;

-- Só a denúncia, com as peças que o comando marca sem dizer nenhuma: nem foto nem nome estão nelas.
update caso set ordem = privado.operacao_marcar_ordem('ocorrencia', oc, 'oficio sintetico 1063', null, pg_temp.id(3));

select is((select cardinality(privado.ordens_que_prendem('vaga', pg_temp.id(31)))), 1, 'A1: a ordem na denúncia alcança a vaga denunciada');
select is((select cardinality(privado.ordens_que_prendem('vaga', pg_temp.id(32)))), 0, 'A2: e não alcança outra vaga da casa');
select is(cardinality(privado.ordens_que_prendem('nome', pg_temp.id(12)) || privado.ordens_que_prendem('email', pg_temp.id(12))
                      || privado.ordens_que_prendem('estabelecimento', pg_temp.id(51))), 0,
          'A3: nem o nome e o e-mail de quem publicou, quando não são o conteúdo, nem os dados da casa');
select is(cardinality(privado.ordens_que_prendem('foto', pg_temp.id(83))), 1, 'A4: a foto denunciada está alcançada');

select pg_temp.agora('2027-07-12 12:00:00');
select privado.vigiar_contestacoes() \g /dev/null
select pg_temp.agora('2027-07-21 12:00:00');
savepoint antes_de_apagar;
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.sobra('vaga'), 'Texto sintético da vaga 31', 'B1: com a ordem na denúncia, o texto da vaga fica');
select is(pg_temp.sobra('foto'), 'ocultada', 'B2: a foto fica');
select is(pg_temp.sobra('perfil'), 'Apresentação sintética 12', 'B3: o texto do perfil fica');
select is(pg_temp.sobra('nome'), 'Conta Sintética N', 'B4: o nome fica');
select is(pg_temp.sobra('recado'), 'Recado sintético denunciado', 'B5: o recado fica');
select is((select string_agg(coalesce(privado.o_que_prende_a_ocorrencia(oc), '-'), ',' order by k) from caso), 'ordem,ordem,ordem,ordem,ordem',
          'B6: e a denúncia também');

select privado.operacao_encerrar_ordem(ordem, pg_temp.id(3)) from caso \g /dev/null
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.sobra('vaga'), '', 'C1: ordem encerrada, o texto da vaga sai');
select is(pg_temp.sobra('foto'), 'removida', 'C2: a foto sai');
select is(pg_temp.sobra('perfil'), '', 'C3: o texto do perfil sai');
select is(pg_temp.sobra('nome'), '', 'C4: o nome sai');
select is(pg_temp.sobra('recado'), '', 'C5: o recado sai');
rollback to savepoint antes_de_apagar;

-- ── D. O autor troca o conteúdo ainda no ar ──────────────────────────────────
select pg_temp.agora('2027-01-11 13:00:00');
-- Com o esconder desligado, o que se denuncia continua no ar.
update privado.denuncia_urgente_chave set ligada = false where unica;
insert into caso (k, oc) values ('perfil_no_ar', pg_temp.denuncia(25, 'profissional', 116, 'texto_perfil', 'outro')),
                                ('foto_no_ar', pg_temp.denuncia(26, 'profissional', 117, 'foto_perfil', 'outro')),
                                ('vaga_no_ar', pg_temp.denuncia(27, 'estabelecimento', 51, 'texto_vaga', 'outro', 33)),
                                ('nome_no_ar', pg_temp.denuncia(21, 'profissional', 118, 'nome', 'outro'));
update public.ocorrencia o set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' from caso c where o.id = c.oc and c.k like '%_no_ar';
select pg_temp.agora('2027-01-11 14:00:00');
update caso set ordem = privado.operacao_marcar_ordem('ocorrencia', oc, 'oficio sintetico 1063 b', null, pg_temp.id(3)) where k like '%_no_ar';

select pg_temp.como(16);
set local role authenticated;
select public.atualizar_apresentacao_profissional('{"apresentacao": "Texto trocado depois"}') \g /dev/null
reset role;
select pg_temp.como(null);
update public.profissional_servico set descricao_pacote = 'Pacote trocado depois' where profissional_id = pg_temp.id(116);
update privado.midia set estado = 'removida', atualizado_em = privado.agora() where id = pg_temp.id(87);
-- O texto da vaga e o nome o app não deixa editar: o autor os troca ao excluir a conta.
update public.vaga set responsavel_local = '[removido por exclusão de conta]', observacoes = '[removido por exclusão de conta]' where id = pg_temp.id(33);
update public.usuario set nome = 'Conta encerrada', estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(18);

create function pg_temp.copia(origem text, id int, chave text) returns text language sql as
  $$ select g.dados ->> chave from privado.guarda_da_apuracao g where g.origem = copia.origem and g.origem_id = pg_temp.id(copia.id) $$;
create function pg_temp.do_perfil(prof int, oc uuid, chave text) returns text language sql as
  $$ select g.dados ->> chave from privado.guarda_da_apuracao g where g.origem = 'perfil' and g.origem_id = md5(pg_temp.id(prof)::text || ':' || oc::text)::uuid $$;
select is(pg_temp.do_perfil(116, pg_temp.oc('perfil_no_ar'), 'apresentacao'), 'Apresentação sintética 16', 'D1: o texto do perfil denunciado fica copiado');
select ok(pg_temp.do_perfil(116, pg_temp.oc('perfil_no_ar'), 'servicos') like '%Pacote sintético denunciado%', 'D2: e o dos serviços, como estava');
select ok(not privado.validar_expurgo_midia_perfil(pg_temp.id(87), 'midia-perfil'), 'D3: a foto denunciada e trocada não se apaga');
select is(pg_temp.copia('vaga', 33, 'observacoes'), 'Texto sintético da vaga 33', 'D4: o texto da vaga denunciado fica copiado');
select is(pg_temp.copia('nome', 18, 'nome'), 'Conta Sintética R', 'D5: o nome denunciado fica copiado');
savepoint com_ordem;
select pg_temp.agora('2027-03-01 12:00:00');
select privado.limpar_guarda_da_apuracao() \g /dev/null
create function pg_temp.copias_do_d() returns int language sql as $$
  select count(*)::int from privado.guarda_da_apuracao
   where origem_id in (md5(pg_temp.id(116)::text || ':' || pg_temp.oc('perfil_no_ar')::text)::uuid, pg_temp.id(33), pg_temp.id(18)) $$;
select is(pg_temp.copias_do_d(), 3,
          'D6: com a ordem, as cópias ficam na guarda');
select privado.operacao_encerrar_ordem(ordem, pg_temp.id(3)) from caso where k like '%_no_ar' \g /dev/null
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.copias_do_d(), 0,
          'D7: ordem encerrada, as cópias saem');
select ok(privado.validar_expurgo_midia_perfil(pg_temp.id(87), 'midia-perfil'), 'D8: e a foto pode ser apagada');
rollback to savepoint com_ordem;
update privado.denuncia_urgente_chave set ligada = true where unica;

-- ── E. O registro da decisão na limpeza de 5 anos ────────────────────────────
-- Registro sem denúncia ligada; outra denúncia, sobre o mesmo conteúdo, leva a ordem.
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
values (pg_temp.id(200), 'texto_perfil', pg_temp.id(118), '{}', privado.agora(), 'manter', 'Motivo sintético', privado.agora(), pg_temp.id(3), privado.agora());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
values (pg_temp.id(801), 'denuncia', pg_temp.id(27), pg_temp.id(18), 'outro', 'Relato sintético', privado.agora(), 'Encerrada no teste');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values (pg_temp.id(801), 'texto_perfil');
select is(privado.o_que_segura_a_decisao(pg_temp.id(200)), null, 'E1: sem ordem, nada segura o registro');
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.id(801), 'oficio sintetico 1063 c', null, pg_temp.id(3)) \g /dev/null
select is(privado.o_que_segura_a_decisao(pg_temp.id(200)), 'ordem_de_autoridade', 'E2: a ordem na denúncia do mesmo conteúdo segura');

-- ── F. Os comandos da ordem ──────────────────────────────────────────────────
select is((select privado.operacao_resumo_da_ordem(ordem, pg_temp.id(3)) -> 'registros' from caso where k = 'vaga'), '{"texto_vaga": 1}'::jsonb,
          'F1: o resumo diz o que só esta ordem segura, em número');
select is((select privado.operacao_resumo_da_ordem(ordem, pg_temp.id(3)) -> 'copias' from caso where k = 'perfil_no_ar'), '{"perfil": 1}'::jsonb,
          'F2: e as cópias na guarda');
select ok((select encerrada_em is null from privado.ordem_de_autoridade where id = (select ordem from caso where k = 'vaga')),
          'F3: ver o resumo não encerra a ordem');
select ok(exists (select 1 from privado.operacao_listar_ordens(pg_temp.id(3)) l where l.ordem_id = (select ordem from caso where k = 'vaga')),
          'F4: a lista mostra a ordem a quem não tem relação');
select ok(not exists (select 1 from privado.operacao_listar_ordens(pg_temp.id(4)) l where l.ordem_id = (select ordem from caso where k = 'vaga')),
          'F5: e não a quem tem');
select is((select pg_temp.tenta(format('select privado.operacao_encerrar_ordem(%L, %L)', ordem, pg_temp.id(4))) from caso where k = 'vaga'),
          'nao_encontrado ordem_id', 'F6: quem tem relação não encerra, e a resposta é a de ordem inexistente');
select is((select pg_temp.tenta(format('select privado.operacao_resumo_da_ordem(%L, %L)', ordem, pg_temp.id(4))) from caso where k = 'vaga'),
          'nao_encontrado ordem_id', 'F8: nem vê o que ela guarda');
savepoint vencida;
select privado.operacao_marcar_ordem('conta', pg_temp.id(12), 'oficio sintetico vencido', (privado.agora() at time zone 'America/Sao_Paulo')::date - 1, pg_temp.id(3)) \g /dev/null
select ok(not exists (select 1 from privado.operacao_listar_ordens(pg_temp.id(3)) l where l.referencia = 'oficio sintetico vencido'),
          'F9: a ordem vencida não está na lista');
rollback to savepoint vencida;

select is(pg_temp.tenta(format('select privado.operacao_marcar_ordem(%L, %L, %L, null, %L)', 'ocorrencia', pg_temp.oc('vaga'), 'oficio sintetico 1063 d',
                               pg_temp.id(4))), 'sem_permissao operador_id', 'F7: nem marca');

-- ── G. O nome escolhido depois da retirada ───────────────────────────────────
create function pg_temp.novo(nome text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_trocar_nome(%L, %L, %L, %L, %L)', pg_temp.oc('nome'), pg_temp.id(3), 'novo', 'motivo sintético', nome)) $$;
select is(array[pg_temp.novo('Maria 61 98888-7777'), pg_temp.novo('maria@exemplo.invalid'), pg_temp.novo('@mariasintetica'),
                pg_temp.novo('Maria www.exemplo.com.br'), pg_temp.novo('M')],
          array_fill('campo_invalido nome'::text, array[5]), 'G1: telefone, e-mail, @, endereço de site e uma letra só são recusados');
select is(pg_temp.novo('Maria Corrigida Sintetica'), 'ok', 'G2: um nome de verdade entra');
select is(pg_temp.novo('Maria Acertada Sintetica'), 'ok', 'G3: e dá para corrigir depois');
select is((select nome from public.usuario where id = pg_temp.id(14)), 'Maria Acertada Sintetica', 'G4: vale o último');

-- ── H. Liberar um caso separado ──────────────────────────────────────────────
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato)
values (pg_temp.id(802), 'denuncia', pg_temp.id(27), pg_temp.id(12), 'outro', 'Relato sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, separada_em) values (pg_temp.id(802), 'nenhum', privado.agora());
select is(pg_temp.tenta(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(802), 'Liberado no teste', pg_temp.id(3), 'sem-retirada')),
          'marque_antes -', 'H1: sem a marca, o caso sem conteúdo escondido não é liberado');
select privado.operacao_marcar_menor(pg_temp.id(802), 'nao_menor', 'Olhado pela equipe no teste', pg_temp.id(3)) \g /dev/null
select ok(not privado.denuncia_separada(pg_temp.id(802)), 'H2: com a marca, sai da separação');

-- ── I. Quem não decide o caso ────────────────────────────────────────────────
insert into caso (k, oc) values ('parte', pg_temp.denuncia(26, 'estabelecimento', 51, 'texto_vaga', 'violencia_mulher', 32));
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('parte'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('parte'), pg_temp.id(6), 'conheco'), (pg_temp.oc('parte'), pg_temp.id(7), 'sem_tempo');
create function pg_temp.separa(n int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_separar_denuncia(%L, %L, %L, true)', pg_temp.oc('parte'), 'Separado no teste de relação', pg_temp.id(n))) $$;
create function pg_temp.encerra(n int, k text) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_encerrar_denuncia(%L, %L, %L)', pg_temp.oc(k), 'Encerrado no teste de relação', pg_temp.id(n))) $$;
savepoint relacao;
select is(pg_temp.separa(4), 'sem_permissao operador_id', 'I1: quem publicou a vaga não separa');
select is(pg_temp.separa(6), 'sem_permissao operador_id', 'I2: nem quem disse que conhece a parte');
select is(pg_temp.encerra(4, 'parte'), 'sem_permissao operador_id', 'I3: nem encerra');
select is(pg_temp.encerra(6, 'parte'), 'sem_permissao operador_id', 'I4: idem quem conhece');
select is(pg_temp.encerra(5, 'recado'), 'sem_permissao operador_id', 'I5: nem quem criou a chamada denunciada');
select is(pg_temp.tenta(format('select privado.aplicar_decisao(%L, %L, %L, %L, %L, false, %L)', pg_temp.oc('parte'), 'manter',
                               'O texto está dentro das regras', pg_temp.id(4), '{}', null)), 'sem_permissao operador_id', 'I6: decidir também não');
select is(pg_temp.tenta(format('select privado.operacao_tirar_do_arquivo(%L, %L)', pg_temp.oc('vaga'), pg_temp.id(4))), 'sem_permissao operador_id',
          'I7: nem tirar do arquivo');
select is(pg_temp.tenta(format('select privado.operacao_classificar_retirada(%L, %L, %L)', pg_temp.esc('vaga'), 'ofensa', pg_temp.id(4))), 'sem_permissao operador_id',
          'I8: nem classificar a retirada');
select is(pg_temp.separa(7), 'ok', 'I9: quem passou o caso por falta de tempo continua podendo');

-- ── J. Cada ordem na sua versão ──────────────────────────────────────────────
create function pg_temp.presa(k text) returns boolean language sql as $$ select privado.ordem_na_denuncia_do_registro(pg_temp.esc(k)) $$;
create function pg_temp.marca_ordem(k text) returns void language sql as
  $$ update caso c set ordem = privado.operacao_marcar_ordem('ocorrencia', c.oc, 'oficio sintetico 1063 j', null, pg_temp.id(3)) where c.k = marca_ordem.k $$;
create function pg_temp.encerra_ordem(k text) returns boolean language sql as
  $$ select privado.operacao_encerrar_ordem(ordem, pg_temp.id(3)) from caso c where c.k = encerra_ordem.k $$;
create function pg_temp.fecha(k text) returns void language sql as
  $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc(k) $$;
create function pg_temp.escreve(n int, texto text) returns void language plpgsql as $$
begin
  perform pg_temp.como(n);
  set local role authenticated;
  perform public.atualizar_apresentacao_profissional(jsonb_build_object('apresentacao', texto));
  reset role;
  perform pg_temp.como(null);
end $$;

-- O perfil no ar, em duas versões denunciadas.
savepoint versoes;
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.agora('2027-01-13 10:00:00');
insert into caso (k, oc) values ('v1', pg_temp.denuncia(29, 'profissional', 128, 'texto_perfil', 'outro'));
select pg_temp.fecha('v1');
select pg_temp.marca_ordem('v1');
select pg_temp.agora('2027-01-13 11:00:00');
select pg_temp.escreve(28, 'Segunda versão sintética');
select pg_temp.agora('2027-01-13 12:00:00');
insert into caso (k, oc) values ('v2', pg_temp.denuncia(30, 'profissional', 128, 'texto_perfil', 'outro'));
select pg_temp.fecha('v2');
select pg_temp.marca_ordem('v2');
select pg_temp.agora('2027-01-13 13:00:00');
select pg_temp.escreve(28, 'Terceira versão sintética');
select is(pg_temp.do_perfil(128, pg_temp.oc('v1'), 'apresentacao'), 'Apresentação sintética 28', 'J1: a primeira versão denunciada fica copiada');
select is(pg_temp.do_perfil(128, pg_temp.oc('v2'), 'apresentacao'), 'Segunda versão sintética', 'J2: e a segunda também, cada uma com a sua ordem');
select pg_temp.encerra_ordem('v1');
select pg_temp.agora('2027-03-01 12:00:00');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(array[pg_temp.do_perfil(128, pg_temp.oc('v1'), 'apresentacao'), pg_temp.do_perfil(128, pg_temp.oc('v2'), 'apresentacao')],
          array[null, 'Segunda versão sintética'], 'J3: encerrada uma, sai a versão dela e fica a da outra');
rollback to savepoint versoes;

-- O nome retirado, o nome novo posto pela equipe e a segunda retirada.
savepoint nomes;
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.agora('2027-01-13 10:00:00');
insert into caso (k, oc) values ('a1', pg_temp.denuncia(29, 'profissional', 119, 'nome', 'violencia_mulher')),
                                ('a2', pg_temp.denuncia(30, 'profissional', 119, 'nome', 'violencia_mulher'));
create function pg_temp.troca(k text, acao text, novo text default null) returns void language sql as
  $$ select privado.operacao_trocar_nome(pg_temp.oc(k), pg_temp.id(3), acao, 'motivo sintético', novo) $$;
create function pg_temp.registro_do_nome(k text) returns void language sql as
  $$ update caso c set esc = (select e.id from privado.conteudo_escondido e where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = c.oc::text)
      where c.k = registro_do_nome.k $$;
select pg_temp.troca('a1', 'trocar'), pg_temp.troca('a1', 'retirar'), pg_temp.registro_do_nome('a1');
select privado.operacao_encerrar_denuncia(pg_temp.oc('a1'), 'Caso sintético encerrado', pg_temp.id(3)) \g /dev/null
select privado.operacao_encerrar_denuncia(pg_temp.oc('a2'), 'Caso sintético encerrado', pg_temp.id(3)) \g /dev/null
select pg_temp.agora('2027-01-13 11:00:00');
select pg_temp.troca('a1', 'novo', 'Nome Segundo Sintetico');
select pg_temp.marca_ordem('a1');
savepoint saida;
update public.usuario set nome = 'Conta encerrada', estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(19);
select is((select count(*)::int from privado.guarda_da_apuracao where origem = 'nome' and origem_id = pg_temp.id(19)), 0,
          'J4: a ordem sobre o primeiro nome não copia o que a equipe gravou depois');
rollback to savepoint saida;
select pg_temp.agora('2027-01-13 12:00:00');
insert into caso (k, oc) values ('b', pg_temp.denuncia(29, 'profissional', 119, 'nome', 'violencia_mulher'));
select pg_temp.troca('b', 'trocar'), pg_temp.troca('b', 'retirar'), pg_temp.registro_do_nome('b');
select privado.operacao_encerrar_denuncia(pg_temp.oc('b'), 'Caso sintético encerrado', pg_temp.id(3)) \g /dev/null
select is(array[pg_temp.presa('a1'), pg_temp.presa('b')], array[true, false], 'J5: a ordem sobre o primeiro nome prende o registro dele, e não o do segundo');
select pg_temp.encerra_ordem('a1');
select pg_temp.marca_ordem('a2');
update caso set esc = (select esc from caso where k = 'a1') where k = 'a2';
select is(array[pg_temp.presa('a2'), pg_temp.presa('b')], array[true, false], 'J6: a outra denúncia do mesmo nome continua protegendo');
rollback to savepoint nomes;

-- O mesmo no texto do perfil: cada versão retirada tem o seu registro.
savepoint perfis;
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.agora('2027-01-13 10:00:00');
insert into caso (k, oc) values ('p1', pg_temp.denuncia(29, 'profissional', 120, 'texto_perfil', 'outro'));
update privado.denuncia_detalhe set automatico = 'limite' where ocorrencia_id = pg_temp.oc('p1');
update caso set esc = pg_temp.retira(k) where k = 'p1';
select pg_temp.agora('2027-01-13 11:00:00');
select pg_temp.escreve(20, 'Texto escrito depois');
select pg_temp.marca_ordem('p1');
select pg_temp.agora('2027-01-13 12:00:00');
select pg_temp.escreve(20, 'Terceiro texto sintético');
select is(pg_temp.do_perfil(120, pg_temp.oc('p1'), 'apresentacao'), null, 'J7: não copia o que veio depois de o texto denunciado sair do ar');
insert into caso (k, oc) values ('p2', pg_temp.denuncia(30, 'profissional', 120, 'texto_perfil', 'outro'));
update privado.denuncia_detalhe set automatico = 'limite' where ocorrencia_id = pg_temp.oc('p2');
update caso set esc = pg_temp.retira(k) where k = 'p2';
select is(array[pg_temp.presa('p1'), pg_temp.presa('p2')], array[true, false], 'J8: a ordem prende a versão denunciada do texto, e não a escrita depois');
rollback to savepoint perfis;

-- O nome da casa, com a conta excluída.
savepoint casa;
update privado.denuncia_urgente_chave set ligada = false where unica;
insert into caso (k, oc) values ('casa', pg_temp.denuncia(29, 'estabelecimento', 51, 'nome', 'outro'));
select pg_temp.fecha('casa');
select pg_temp.marca_ordem('casa');
update public.estabelecimento set nome = 'Conta encerrada', documento = null, endereco = '[removido por exclusão de conta]', ponto = null,
                                  sem_membros_em = privado.agora(), anonimizado_em = privado.agora() where id = pg_temp.id(51);
select is((select dados ->> 'nome' from privado.guarda_da_apuracao where origem = 'nome' and origem_id = pg_temp.id(51)), 'Casa Sintética 1063',
          'J9: o nome denunciado da casa fica copiado');
-- A casa pode estar copiada por outro caso aberto; a ordem sobre o nome é que não pode segurar documento e endereço.
select is((select count(*)::int from privado.guarda_da_apuracao g where g.origem = 'estabelecimento' and g.origem_id = pg_temp.id(51)
              and (select ordem from caso where k = 'casa') = any (g.ordens)), 0,
          'J10: a ordem não segura o documento nem o endereço, que não são o conteúdo');
rollback to savepoint casa;

-- O motivo de cancelamento, com a ordem só na denúncia.
savepoint motivo;
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.agora('2027-01-11 15:00:00');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(332), pg_temp.id(32), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(121), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(432), pg_temp.id(332), 15000, 'pendente');
insert into public.ocorrencia (id, tipo, posicao_id, autor_id, motivo) values (pg_temp.id(811), 'cancelamento', pg_temp.id(332), pg_temp.id(1), 'Motivo sintético denunciado');
insert into public.ocorrencia (id, tipo, turno_id, autor_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(812), 'denuncia', pg_temp.id(432), pg_temp.id(21), pg_temp.id(51), 'outro', 'Relato sintético');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo, decidido_em, decidido_por,
  aviso_de_apagamento_em)
values (pg_temp.id(210), 'motivo_cancelamento', pg_temp.id(811), '{"motivo": "Motivo sintético denunciado"}', privado.agora(), 'retirar', 'ofensa',
  'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), privado.agora() + interval '6 months');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values (pg_temp.id(812), 'motivo_cancelamento', pg_temp.id(210));
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.id(812);
insert into caso (k, oc, esc) values ('motivo', pg_temp.id(812), pg_temp.id(210));
select pg_temp.marca_ordem('motivo');
select pg_temp.agora('2027-07-21 12:00:00');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is((select original ->> 'motivo' from privado.conteudo_escondido where id = pg_temp.id(210)), 'Motivo sintético denunciado',
          'J11: o motivo de cancelamento denunciado fica');
select pg_temp.encerra_ordem('motivo');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is((select original ->> 'motivo' from privado.conteudo_escondido where id = pg_temp.id(210)), null, 'J12: e sai com a ordem encerrada');
rollback to savepoint motivo;

-- ── K. O serviço do perfil, mudado ou apagado ────────────────────────────────
create function pg_temp.servico_denunciado() returns void language plpgsql as $$
begin
  insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(128), id from public.funcao where nome = 'garçom';
  insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, descricao_pacote)
  select pg_temp.id(128), id, 'diaria', 15000, 'Pacote sintético como estava' from public.funcao where nome = 'garçom';
  insert into caso (k, oc) values ('servico', pg_temp.denuncia(29, 'profissional', 128, 'texto_perfil', 'outro'));
  perform pg_temp.fecha('servico');
  perform pg_temp.marca_ordem('servico');
end $$;
savepoint servico_mudado;
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.servico_denunciado() \g /dev/null
update public.profissional_servico set descricao_pacote = 'Pacote trocado' where profissional_id = pg_temp.id(128);
select ok(pg_temp.do_perfil(128, pg_temp.oc('servico'), 'servicos') like '%Pacote sintético como estava%', 'K1: o serviço mudado fica como a denúncia o viu');
rollback to savepoint servico_mudado;
savepoint servico_apagado;
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.servico_denunciado() \g /dev/null
delete from public.profissional_servico where profissional_id = pg_temp.id(128);
select ok(pg_temp.do_perfil(128, pg_temp.oc('servico'), 'servicos') like '%Pacote sintético como estava%', 'K2: e o serviço apagado também');
rollback to savepoint servico_apagado;

-- A marcação judicial pede a trava das ordens antes de tudo.
select ok(position('in row exclusive mode' in (select prosrc from pg_proc where oid = 'privado.operacao_marcar_ordem_judicial(uuid,uuid)'::regprocedure))
          between 1 and position('update privado.ordem_de_autoridade' in (select prosrc from pg_proc where oid = 'privado.operacao_marcar_ordem_judicial(uuid,uuid)'::regprocedure)),
          'J13: a marcação judicial trava as ordens antes de gravar');

select * from finish();
rollback;
