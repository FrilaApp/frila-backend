-- O registro do conteúdo escondido sai 5 anos depois da última decisão (20261225409000), e fica enquanto algo o segura.
-- Ids `10590000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1059';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(28);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10590000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-10 12:00:00+00', true);

-- 1 é da casa, 3 é da equipe, 2 denuncia; 11 a 30 publicaram, um por caso.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1059.invalid', now(), now(), false, false
  from unnest(array[1, 2, 3] || array(select generate_series(11, 30))) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 24 then 'Nome retirado' else 'Conta Sintética' end,
       'p' || n || '@t1059.invalid', '+55619990059' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 3] || array(select generate_series(11, 30))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 30) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(50), 'Casa Sintética 1059', '99999999999900', 'food_service', 'Rua Sintética 1059', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(50), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(60), pg_temp.id(50), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1059', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético', null,
       'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(70), pg_temp.id(22), 'profissional', 'foto_perfil', 'perfil/1059.jpg', 'image/jpeg', 1000, 'expurgada');

-- Um registro decidido. `k` é o número do caso e de quem publicou.
create function pg_temp.registro(k int, decisao text, quando timestamptz, original jsonb default '{}', devolvido boolean default true,
                                 nao_voltou jsonb default null, conteudo text default 'texto_perfil', referencia uuid default null)
returns uuid language plpgsql as $$
begin
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, devolvido_em, nao_voltou)
  values (pg_temp.id(200 + k), conteudo, coalesce(referencia, pg_temp.id(100 + k)), original, '2027-01-09 12:00+00', decisao,
          case when decisao = 'retirar' then 'ofensa' end, case when decisao is not null then 'Motivo sintético da decisão' end,
          quando, case when decisao is not null then pg_temp.id(3) end, case when devolvido then quando end, nao_voltou);
  return pg_temp.id(200 + k);
end $$;
create function pg_temp.denuncia(n int, k int, registro uuid, aberta boolean default false) returns uuid language plpgsql as $$
begin
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, resolvido_em, resultado)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(2), pg_temp.id(k), 'violencia_mulher', 'Relato sintético',
          case when aberta then null else privado.agora() end, case when aberta then null else 'Encerrada no teste' end);
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values (pg_temp.id(n), 'texto_perfil', registro);
  return pg_temp.id(n);
end $$;
create function pg_temp.segura(k int) returns text language sql as $$ select privado.o_que_segura_a_decisao(pg_temp.id(200 + k)) $$;
create function pg_temp.restam() returns text language sql as $$
  select string_agg((right(id::text, 3)::int - 200)::text, ',' order by id) from privado.conteudo_escondido where id::text like '10590000-%' $$;

-- 11: mantido, e o conteúdo voltou à tela. 12: retirado, original já apagado, com o código geral. 13: a 5 anos exatos.
-- 14: falta um segundo. 15: sem decisão. Os demais têm algo que segura.
select pg_temp.registro(11, 'manter', '2027-01-10 12:00+00', '{"apresentacao": "Texto que voltou sintético"}') \g /dev/null
update privado.conteudo_escondido set reanalises_desfeitas = '[{"regra": "ofensa", "desfeita_em": "2027-01-10"}]' where id = pg_temp.id(211);
select pg_temp.registro(12, 'retirar', '2027-01-10 12:00+00', '{}', false) \g /dev/null
insert into privado.codigo_de_texto (codigo, escondido_id, criado_em) values (repeat('a', 64), pg_temp.id(212), '2027-01-10 12:00+00');
select pg_temp.registro(13, 'manter', '2027-02-01 12:00:00+00') \g /dev/null
select pg_temp.registro(14, 'manter', '2027-02-01 12:00:01+00') \g /dev/null
select pg_temp.registro(15, null, null, '{}', false) \g /dev/null
select pg_temp.registro(16, 'manter', '2027-01-10 12:00+00') \g /dev/null
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values (pg_temp.id(216), privado.agora() + interval '30 days', privado.agora(), pg_temp.id(3), 'Contestação sintética');
select pg_temp.denuncia(801, 17, pg_temp.registro(17, 'manter', '2027-01-10 12:00+00')) \g /dev/null
select pg_temp.registro(18, 'manter', '2027-01-10 12:00+00') \g /dev/null
select pg_temp.denuncia(802, 18, null, true) \g /dev/null
select pg_temp.registro(19, 'manter', '2027-01-10 12:00+00') \g /dev/null
select pg_temp.denuncia(803, 19, null) \g /dev/null
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(803);
select pg_temp.registro(20, 'manter', '2027-01-10 12:00+00') \g /dev/null
select pg_temp.denuncia(804, 20, null) \g /dev/null
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(804), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Caso sintético do teste');
select pg_temp.registro(21, 'manter', '2027-01-10 12:00+00') \g /dev/null
select privado.operacao_marcar_ordem('conta', pg_temp.id(21), 'oficio sintetico 1059', null, pg_temp.id(3), array['vaga']) \g /dev/null
select pg_temp.registro(22, 'manter', '2027-01-10 12:00+00', '{}', true, null, 'foto_perfil', pg_temp.id(70)) \g /dev/null
insert into privado.decisao_da_foto (midia_id, situacao, escondido_id) values (pg_temp.id(70), 'voltou', pg_temp.id(222));
select pg_temp.registro(23, 'retirar', '2027-01-10 12:00+00', '{"apresentacao": "Texto ainda guardado sintético"}', false) \g /dev/null
select pg_temp.registro(24, 'retirar', '2027-01-10 12:00+00', '{"casa": false}', false, null, 'nome', pg_temp.id(24)) \g /dev/null
select pg_temp.registro(25, 'retirar', '2027-01-10 12:00+00', '{}', false) \g /dev/null
insert into privado.codigo_de_texto (codigo, escondido_id, so_do_autor) values (repeat('b', 64), pg_temp.id(225), true);
select pg_temp.registro(26, 'retirar', '2027-01-10 12:00+00', '{}', false, null, 'texto_vaga', pg_temp.id(60)) \g /dev/null
select pg_temp.registro(27, 'manter', '2027-01-10 12:00+00', '{}', true, '{"apresentacao": "Cópia que não voltou sintética"}') \g /dev/null

-- 28: a vaga já limpa, ela e sem cópia. 29: decisão antiga desfeita há pouco.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(61), pg_temp.id(50), (select id from public.funcao where nome = 'garçom'), '2026-12-12 21:00+00', '2026-12-13 02:00+00',
       'Expurgado (LGPD)', privado.ponto_expurgado(), 'Plano Piloto', 15000, 1, true, false, false, 'Expurgado (LGPD)', null,
       'urgencia', 'encerrada', gen_random_uuid(), pg_temp.id(1), '2026-12-10 12:00+00';
select pg_temp.registro(28, 'retirar', '2027-01-10 12:00+00', '{}', false, null, 'texto_vaga', pg_temp.id(61)) \g /dev/null
-- A retirada escondeu o endereço. A anonimização dos 5 anos deixa a vaga assim:
delete from privado.endereco_da_vaga_ocultado where vaga_id = pg_temp.id(61);
delete from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(61);
update public.vaga set local = 'Expurgado (LGPD)', responsavel_local = 'Expurgado (LGPD)', observacoes = null, traje = null,
                       ponto = privado.ponto_expurgado() where id = pg_temp.id(61);
select pg_temp.registro(29, 'manter', '2030-06-01 12:00+00') \g /dev/null
update privado.conteudo_escondido set reanalises_desfeitas = '[{"regra": "ofensa", "decidido_em": "2027-01-10T12:00:00+00:00", "desfeita_em": "2030-06-01T12:00:00+00:00"}]'
 where id = pg_temp.id(229);
-- O que vai ser segurado por prova e pelo sistema leva uma decisão desfeita e quem classificou.
update privado.conteudo_escondido set reanalises_desfeitas = '[{"regra": "ofensa", "motivo": "Motivo sintético desfeito", "desfeita_em": "2027-01-10"}]',
       classificada_por = pg_temp.id(3)
 where id in (pg_temp.id(216), pg_temp.id(222), pg_temp.id(224), pg_temp.id(225), pg_temp.id(226));
create temp table antes_do_corte as
  select id, conteudo, referencia, decisao, regra_aplicada, decidido_em, escondido_em from privado.conteudo_escondido where id::text like '10590000-%';
create function pg_temp.cortado(k int) returns text language sql as $$
  select concat_ws('|', decisao_motivo, coalesce(decidido_por::text, 'ninguém'), coalesce(classificada_por::text, 'ninguém'), reanalises_desfeitas::text)
    from privado.conteudo_escondido where id = pg_temp.id(200 + k) $$;

select set_config('frila.agora', '2032-02-01 12:00:00+00', true);

select is(pg_temp.segura(16), 'contestacao', 'B1 contestação aberta segura');
select is(pg_temp.segura(17) || ' ' || pg_temp.segura(18), 'denuncia denuncia_aberta', 'B2 denúncia ligada ao registro, e denúncia aberta sobre o conteúdo');
select is(pg_temp.segura(19) || ' ' || pg_temp.segura(20), 'caso_separado apuracao_de_menor', 'B3 caso separado e apuração de menor');
select is(pg_temp.segura(21) || ' ' || pg_temp.segura(22), 'ordem_de_autoridade decisao_da_foto', 'B4 ordem de autoridade e decisão de foto ligada');
select is(pg_temp.segura(23) || ' ' || pg_temp.segura(27), 'original_guardado original_guardado', 'B5 original que a rotina ainda não apagou');
select is(pg_temp.segura(24), 'nome_provisorio', 'B6 nome ainda provisório na conta');
select is(pg_temp.segura(25), 'codigo_so_do_autor', 'B7 código que só vale para quem publicou');
select is(pg_temp.segura(26), 'vaga_no_banco', 'B8 vaga ainda não limpa');
select is(pg_temp.segura(28), null, 'B9 limpa e antiga, a vaga não segura mais');

-- A resposta recente a uma contestação (20261225423000) não toma o lugar dos motivos de prova: vem depois de todos eles e antes
-- só dos que o sistema tem. O 30 é outro registro do conteúdo do 16, cuja contestação está aberta.
savepoint resposta_recente;
select pg_temp.registro(30, 'manter', '2027-01-10 12:00+00', '{}', true, null, 'texto_perfil', pg_temp.id(116)) \g /dev/null
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo, respondida_em, respondida_por)
select pg_temp.id(200 + k), '2027-02-09 12:00+00', '2027-01-10 12:00+00', pg_temp.id(3), 'Contestação sintética', '2031-01-10 12:00+00', pg_temp.id(3)
  from unnest(array[17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 30]) k;
select is((select string_agg(pg_temp.segura(k), ' ' order by k) from unnest(array[30, 17, 18, 19, 20, 21, 23, 27]) k),
  'denuncia denuncia_aberta caso_separado apuracao_de_menor ordem_de_autoridade original_guardado original_guardado contestacao',
  'B10 com resposta recente, cada motivo de prova continua sendo o dito');
select is((select string_agg(pg_temp.segura(k), ' ' order by k) from unnest(array[22, 24, 25, 26, 28]) k),
  'resposta_recente resposta_recente resposta_recente resposta_recente resposta_recente',
  'B11 e ela vem antes do que só o sistema segura');
rollback to savepoint resposta_recente;

select is(privado.apagar_decisoes_vencidas(), 4, 'A1 saem só os quatro vencidos que nada segura, e a resposta é o número');
select is(pg_temp.restam(), '14,15,16,17,18,19,20,21,22,23,24,25,26,27,29',
  'A2 ficam o que não venceu, o sem decisão e os segurados');
select is((select concat_ws(' ', coalesce(escondido_id::text, 'sem caso'), so_do_autor::text, to_char(criado_em at time zone 'America/Sao_Paulo', 'YYYY-MM-DD HH24:MI'))
             from privado.codigo_de_texto where codigo = repeat('a', 64)), 'sem caso false 2027-01-01 00:00',
  'A3 o código que barra escrever de novo continua, só com o mês');
select is((select count(*)::int from privado.codigo_de_texto where codigo = repeat('b', 64) and so_do_autor), 1,
  'A4 e o que vale só para quem publicou segue ligado ao caso');
select is(privado.apagar_decisoes_vencidas(), 0, 'A5 rodar de novo não apaga mais nada');

-- ── Segurado só pelo sistema: saem o motivo, quem decidiu e as desfeitas ────
select is(array[pg_temp.cortado(22), pg_temp.cortado(24), pg_temp.cortado(25), pg_temp.cortado(26)],
  array_fill('Expurgado (LGPD)|ninguém|ninguém|[]'::text, array[4]), 'E1 decisão de foto, nome, código do autor e vaga perdem o motivo, quem e as desfeitas');
select is((select count(*)::int from antes_do_corte a join privado.conteudo_escondido e using (id, conteudo, referencia, escondido_em)
            where e.decisao = a.decisao and e.decidido_em = a.decidido_em and e.regra_aplicada is not distinct from a.regra_aplicada
              and e.id in (pg_temp.id(222), pg_temp.id(224), pg_temp.id(225), pg_temp.id(226))), 4,
  'E2 e ficam o conteúdo a que se referem, o resultado, a regra e as datas');
select ok(pg_temp.cortado(16) like 'Motivo sintético da decisão|' || pg_temp.id(3) || '|' || pg_temp.id(3) || '|[{%'
          and (select bool_and(decisao_motivo = 'Motivo sintético da decisão' and decidido_por is not null) from privado.conteudo_escondido
                where id in (pg_temp.id(217), pg_temp.id(218), pg_temp.id(219), pg_temp.id(220), pg_temp.id(221), pg_temp.id(223), pg_temp.id(227))),
  'E3 o que é prova fica inteiro');
select ok(pg_temp.cortado(29) like 'Motivo sintético da decisão|' || pg_temp.id(3) || '|ninguém|[{%',
  'E4 decisão antiga desfeita há pouco fica: os 5 anos contam da nova decisão');

-- Respondida há mais de 5 anos: a resposta recente também seguraria (20261225423000).
update privado.contestacao_da_retirada set respondida_em = '2027-01-20 12:00+00', respondida_por = pg_temp.id(3) where escondido_id = pg_temp.id(216);

-- ── A vaga limpa não serve de origem a uma cópia ligada ─────────────────────
-- Os dois caminhos que ligam uma vaga a outra recusam a que já passou. Cada um recebe uma origem que serviria, se não
-- tivesse passado: uma vaga de seleção e uma vaga direta, limpas.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em, origem)
select pg_temp.id(v), pg_temp.id(50), (select id from public.funcao where nome = 'garçom'), '2026-12-12 21:00+00', '2026-12-13 02:00+00',
       'Expurgado (LGPD)', privado.ponto_expurgado(), 'Plano Piloto', 15000, 1, true, false, false, 'Expurgado (LGPD)', null,
       m::public.modo_preenchimento, 'encerrada', gen_random_uuid(), pg_temp.id(1), '2026-12-10 12:00+00', o
  from (values (62, 'selecao', 'publicacao'), (63, 'urgencia', 'chamada_direta')) x (v, m, o);
insert into privado.recurso (chave, ligado) values ('chamada_direta', true) on conflict (chave) do update set ligado = true;
create function pg_temp.recusa(chamada text) returns text language plpgsql as $$
begin
  execute chamada;
  return 'feito';
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(1), 'role', 'authenticated')::text, true);
select is(pg_temp.recusa('select public.republicar_posicoes_restantes(pg_temp.id(62), gen_random_uuid())'),
  'republicacao_indisponivel ja_comecou', 'F1 as posições restantes da vaga antiga não se republicam, porque ela já passou');
select is(pg_temp.recusa($$ select public.publicar_a_partir_da_chamada(pg_temp.id(63), gen_random_uuid(), 'urgencia') $$),
  'vaga_encerrada', 'F2 nem a vaga direta antiga se abre ao público');
select set_config('request.jwt.claims', '{}', true);
select is((select count(*)::int from public.vaga where republicada_de in (pg_temp.id(62), pg_temp.id(63)) or vaga_origem_id in (pg_temp.id(62), pg_temp.id(63))), 0,
  'F3 e nenhuma vaga ligada nasce dela');

-- A rotina solta antes o que tem prazo próprio (denúncias e decisões de foto vencidas), e conta o que ela apagou.
create temp table antes as select count(*)::int as n from privado.conteudo_escondido where id::text like '10590000-%';
create temp table rotina as select privado.executar_retencao_diaria() as r;
select is((select (r ->> 'decisoes_escondidas_vencidas')::int from rotina),
          (select n from antes) - (select count(*)::int from privado.conteudo_escondido where id::text like '10590000-%'),
  'C1 a rotina diária devolve só o número do que saiu');
select ok(not exists (select 1 from privado.conteudo_escondido where id = pg_temp.id(216)), 'C2 solta a guarda, o registro sai');
select ok((select r -> 'falhas' from rotina) = '[]'::jsonb
          and (select count(*) from privado.conteudo_escondido where id in (pg_temp.id(214), pg_temp.id(215))) = 2,
  'C3 sem falha em passo nenhum, e o que não venceu e o sem decisão continuam');
select is((select count(*)::int from unnest(array['privado.o_que_segura_a_decisao(uuid)', 'privado.apagar_decisoes_vencidas(integer)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'D1 o app não chama nenhuma delas');

-- Por último, porque adianta o relógio e vence o resto.
select set_config('frila.agora', '2035-06-02 12:00:00+00', true);
select privado.apagar_decisoes_vencidas() \g /dev/null
select ok(not exists (select 1 from privado.conteudo_escondido where id = pg_temp.id(229)), 'E5 e sai 5 anos depois da nova decisão');

select * from finish();
rollback;
