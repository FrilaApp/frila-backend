-- 1011_responder_a_quem_denunciou.sql
--
-- A quem falta responder, com os dois prazos, o registro da resposta e do pedido de informação, o e-mail automático que não saiu
-- e o que a exportação traz (20261225290000). Só dados sintéticos.
begin;
-- A resposta sobre o endereço, que a retirada de texto de vaga exige (20261225376000).
set local frila.problema_no_endereco = 'nao';
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-1011';
select plan(47);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10110000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;

-- 1 é da casa; 2 e 4 denunciam; 3 é da equipe; 5 é da equipe e da casa.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n in (2, 4) then 'profissional' else 'contratante' end)::public.perfil_conta, 'Conta sintética 1011', 'c1011-' || n || '@frila.test',
       '1990-01-01', '2026-11-13', now() from unnest(array[1, 2, 3, 4, 5]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[2, 4]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(5));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1011', '99999999999901', 'food_service', 'Rua Sintética 1011', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(30), 'administrador'), (pg_temp.id(5), pg_temp.id(30), 'operador');

-- A denúncia n contra a casa, aberta na hora dada.
create function pg_temp.denuncia(n int, em timestamptz, motivo text default 'outro', autor int default 2) returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, criada_em)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(autor), pg_temp.id(30), motivo, 'relato sintético', em)
$$;
create function pg_temp.encerra(n int) returns jsonb language sql as
  $$ select privado.operacao_encerrar_denuncia(pg_temp.id(n), 'Analisada, caso sintético', pg_temp.id(3)) $$;
create function pg_temp.lista() returns text language sql as
  $$ select coalesce(string_agg(right(ocorrencia_id::text, 3), ' ' order by ordinality), '') from privado.denuncias_a_responder() with ordinality where ocorrencia_id::text like '10110000-%' $$;
create function pg_temp.registra(n int, modelo text, op int default 3) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.operacao_registrar_resposta_de_denuncia(pg_temp.id(n), modelo, pg_temp.id(op));
  return case when (r ->> 'ja_estava_registrada')::boolean then 'ja ' else 'ok ' end || (r ->> 'modelo');
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.det(n int) returns privado.denuncia_detalhe language sql as $$ select d from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.id(n) $$;

select pg_temp.denuncia(101, '2027-01-05 12:00+00'), pg_temp.denuncia(102, '2027-01-07 12:00+00', 'assedio'), pg_temp.denuncia(103, '2027-01-08 12:00+00'),
       pg_temp.denuncia(104, '2027-01-05 12:00+00'), pg_temp.denuncia(105, '2027-01-05 12:00+00'), pg_temp.denuncia(106, '2027-01-05 12:00+00'),
       pg_temp.denuncia(107, '2027-01-05 12:00+00'), pg_temp.denuncia(108, '2027-01-05 12:00+00'), pg_temp.denuncia(109, '2027-01-05 12:00+00'),
       pg_temp.denuncia(110, '2027-01-09 12:00+00', 'outro', 4);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, criada_em, resolvido_em, resultado)
values (pg_temp.id(111), 'suporte', pg_temp.id(2), pg_temp.id(2), 'Chamado sintético', '2027-01-05 12:00+00', '2027-01-06 12:00+00', 'ok');
select pg_temp.encerra(n) from unnest(array[101, 102, 104, 105, 106, 107, 108, 109, 110]) n;
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values (pg_temp.id(104), privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, email_decisao_em) values (pg_temp.id(105), privado.agora());
select pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', pg_temp.id(106)));
insert into privado.denuncia_detalhe (ocorrencia_id, fora_do_frila_em) values (pg_temp.id(107), privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_em, ma_fe_motivo) values (pg_temp.id(108), privado.agora(), 'Motivo sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, ma_fe_avisada) values (pg_temp.id(109), 'desfeita');
update public.usuario set estado = 'anonimizada', anonimizado_em = privado.agora(), nome = 'Conta encerrada', email = null where id = pg_temp.id(4);

-- ── A. A lista ───────────────────────────────────────────────────────────────
select is(pg_temp.lista(), '102 101 107 108 109 110', 'A1 encerradas sem resposta nem envio: risco e assédio primeiro, depois a mais antiga');
select is((select row(motivo, para, conta_excluida, responder_ate, analise_ate)::text from privado.denuncias_a_responder() where ocorrencia_id = pg_temp.id(101)),
  row('outro', 'c1011-2@frila.test', false, privado.prazo_de_resposta('2027-01-05 12:00+00'), privado.denuncia_decidir_ate(pg_temp.id(101)))::text,
  'A2 com os dois prazos, contados do registro, e o e-mail de quem denunciou');
select is((select responder_ate from privado.denuncias_a_responder() where ocorrencia_id = pg_temp.id(101)), '2027-01-12'::date, 'A3 a resposta: 5 dias úteis do registro');
select ok((select para is null and conta_excluida from privado.denuncias_a_responder() where ocorrencia_id = pg_temp.id(110)), 'A4 conta excluída: sem e-mail, e marcada');
select is((select string_agg(right(ocorrencia_id::text, 3), ' ' order by ocorrencia_id) from privado.denuncias_a_responder() where automatico_nao_saiu and ocorrencia_id::text like '10110000-%'),
  '107 108', 'A5 fora do Frila e má-fé decididos, sem envio nem fila: o automático não saiu; a má-fé desfeita não tinha o que mandar');

-- ── B. O registro ────────────────────────────────────────────────────────────
select is(pg_temp.registra(101, 'F3'), 'denuncia_encerrada -', 'B1 pedir informação é com o caso aberto');
select is(pg_temp.registra(103, 'F1'), 'denuncia_aberta -', 'B2 responder é depois de encerrar');
select is(pg_temp.registra(103, 'F3'), 'ok F3', 'B3 registra o pedido de informação');
select is(row((pg_temp.det(103)).informacao_pedida_em, (pg_temp.det(103)).respondida_em, (pg_temp.det(103)).respondida_por)::text,
  row('2027-01-11 12:00+00'::timestamptz, null::timestamptz, pg_temp.id(3))::text, 'B4 em campo próprio: não conta como resposta');
select pg_temp.agora('2027-01-12 12:00:00');
select is(pg_temp.registra(103, 'F3'), 'ja F3', 'B5 o primeiro pedido vale');
select pg_temp.encerra(103);
select is(pg_temp.lista(), '102 101 107 108 109 103 110', 'B6 encerrada depois do pedido, ainda falta responder');
select is(pg_temp.registra(103, 'F1'), 'ok F1', 'B7 registra a resposta');
select is(row((pg_temp.det(103)).modelo_da_resposta, (pg_temp.det(103)).respondida_em, (pg_temp.det(103)).informacao_pedida_em)::text,
  row('F1', '2027-01-12 12:00+00'::timestamptz, '2027-01-11 12:00+00'::timestamptz)::text, 'B8 com a data, e o pedido de informação fica');
select is(pg_temp.registra(101, 'F2'), 'ok F2', 'B9 F2 numa encerrada sem detalhe nenhum');
select pg_temp.agora('2027-01-13 12:00:00');
select is(pg_temp.registra(101, 'F1'), 'ja F2', 'B10 a primeira resposta vale');
select is((pg_temp.det(101)).respondida_em, '2027-01-12 12:00+00'::timestamptz, 'B11 com a data dela');
select is(pg_temp.registra(102, 'sem_resposta_conta_excluida'), 'conta_ativa -', 'B12 sem resposta só para conta excluída');
select is(pg_temp.registra(110, 'sem_resposta_conta_excluida'), 'ok sem_resposta_conta_excluida', 'B13 a excluída recebe baixa');
select is(pg_temp.registra(110, 'F1'), 'ja sem_resposta_conta_excluida', 'B14 e não se registra outra por cima');
select is(pg_temp.lista(), '102 107 108 109', 'B15 as registradas saem da lista');
select is(array[pg_temp.registra(102, 'F9'), pg_temp.registra(104, 'F1'), pg_temp.registra(105, 'F1'), pg_temp.registra(106, 'F1'), pg_temp.registra(111, 'F1')],
  array['campo_invalido modelo', 'caso_separado -', 'ja_avisada_por_email -', 'ja_avisada_por_email -', 'nao_encontrado ocorrencia_id'],
  'B16 recusa modelo que não há, caso separado, quem já teve e-mail de decisão, e o que não é denúncia');
select is(array[pg_temp.registra(102, 'F1', 1), pg_temp.registra(102, 'F1', 5)], array['sem_permissao operador_id', 'sem_permissao operador_id'],
  'B17 só a equipe, e sem relação com o caso');

-- ── F. O e-mail automático: na fila, enviado, arquivado por falha ────────────
update privado.denuncia_urgente_chave set ligada = true where unica;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
  inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por)
select pg_temp.id(n), pg_temp.id(30), (select id from public.funcao order by nome limit 1), '2027-01-20 12:00+00', '2027-01-20 18:00+00', 'Local sintético',
       'POINT(-47.8822 -15.7942)', 15000, 1, false, false, false, 'Gerente sintético', 'Texto sintético', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1)
  from unnest(array[40, 41]) n;
create function pg_temp.denunciar(conta int, motivo text, conteudo text, vaga int default null) returns uuid language plpgsql as $$
declare r jsonb; v_casa uuid := pg_temp.id(30); v_vaga uuid := pg_temp.id(vaga);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => v_casa, motivo => motivo, relato => 'Relato sintético', chave => gen_random_uuid(),
                        conteudo => conteudo, vaga_id => v_vaga, papel => 'vitima');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.decidir(oc uuid, decisao text, regra text default null) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.operacao_decidir_denuncia(oc, decisao, 'O texto descreve o que se viu', pg_temp.id(3), '{}', null, false, regra);
  r := privado.operacao_decidir_denuncia(oc, decisao, 'O texto descreve o que se viu', pg_temp.id(3), '{}', r ->> 'confirmacao', false, regra);
  return r ->> 'confirmada';
end $$;
create function pg_temp.ma_fe(oc uuid) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.operacao_reconhecer_ma_fe(oc, 'O relato descreve um fato que não aconteceu', pg_temp.id(3), true, null);
  r := privado.operacao_reconhecer_ma_fe(oc, 'O relato descreve um fato que não aconteceu', pg_temp.id(3), true, r ->> 'confirmacao');
  return r ->> 'confirmada';
end $$;
-- O que o provedor faz depois do último erro: a mensagem vai para o arquivo, sem registro de envio.
create function pg_temp.arquiva(tipo text, oc uuid) returns int language sql as $$
  select count(*)::int from pgmq.q_email q where q.message ->> 'tipo' = tipo and q.message ->> 'ocorrencia_id' = oc::text and pgmq.archive('email', q.msg_id)
$$;
create function pg_temp.situacao(oc uuid) returns text language sql as $$
  select coalesce((select case when automatico_nao_saiu then 'não saiu' else 'falta' end from privado.denuncias_a_responder() where ocorrencia_id = oc), 'fora da lista')
$$;
create function pg_temp.registra_oc(oc uuid, modelo text) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.operacao_registrar_resposta_de_denuncia(oc, modelo, pg_temp.id(3));
  return case when (r ->> 'ja_estava_registrada')::boolean then 'ja ' else 'ok ' end || (r ->> 'modelo');
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;

create temp table c (k text primary key, oc uuid);
insert into c values ('fora', pg_temp.denunciar(2, 'violencia_mulher', 'nenhum')), ('enviado', pg_temp.denunciar(2, 'violencia_mulher', 'nenhum')),
  ('retirar', pg_temp.denunciar(2, 'violencia_mulher', 'texto_vaga', 40));
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from c where c.k = oc.k $$;
select is(array[pg_temp.decidir(pg_temp.oc('fora'), 'fora_do_frila'), pg_temp.decidir(pg_temp.oc('enviado'), 'fora_do_frila'), pg_temp.decidir(pg_temp.oc('retirar'), 'retirar', 'ofensa')],
  array['true', 'true', 'true'], 'F1 partida: três decisões com e-mail automático');
select ok(pg_temp.situacao(pg_temp.oc('fora')) = 'fora da lista' and pg_temp.situacao(pg_temp.oc('retirar')) = 'fora da lista'
      and privado.email_que_nao_saiu(pg_temp.oc('retirar')) is null, 'F2 com o pedido na fila, ninguém responde à mão, e não há texto a mandar');
select privado.registrar_email_da_decisao('decisao_denuncia', pg_temp.oc('enviado'));
select is(array[pg_temp.arquiva('decisao_denuncia', pg_temp.oc('enviado')), pg_temp.arquiva('decisao_denuncia', pg_temp.oc('fora')), pg_temp.arquiva('decisao_denuncia', pg_temp.oc('retirar'))],
  array[1, 1, 1], 'F3 partida: os três pedidos saem da fila, um depois do envio registrado e dois sem ele');
select is(array[pg_temp.situacao(pg_temp.oc('enviado')), pg_temp.situacao(pg_temp.oc('fora')), pg_temp.situacao(pg_temp.oc('retirar'))],
  array['fora da lista', 'não saiu', 'não saiu'], 'F4 enviado fica fora; arquivado por falha aparece');
select is(array[privado.email_que_nao_saiu(pg_temp.oc('fora')) #>> '{emails,0,modelo}', privado.email_que_nao_saiu(pg_temp.oc('retirar')) #>> '{emails,0,modelo}'],
  array['denuncia_fora', 'denuncia_retirado'], 'F5 a prévia é a do e-mail que não saiu');
select ok(privado.email_que_nao_saiu(pg_temp.oc('retirar')) #>> '{emails,0,lado}' = 'quem_denunciou' and privado.email_que_nao_saiu(pg_temp.oc('retirar'))::text !~ '@'
      and privado.email_que_nao_saiu(pg_temp.oc('enviado')) is null, 'F6 sem o endereço, e nada para o que já foi');
select is(array[pg_temp.registra_oc(pg_temp.oc('retirar'), 'F1'), pg_temp.registra_oc(pg_temp.oc('retirar'), 'F2')], array['automatico_nao_saiu -', 'automatico_nao_saiu -'],
  'F7 o texto não é F1 nem F2');
select is(pg_temp.registra_oc(pg_temp.oc('retirar'), 'automatico_a_mao'), 'ok automatico_a_mao', 'F8 registra o automático mandado à mão');
select ok((select d.respondida_em = privado.agora() and d.email_decisao_em is null from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc('retirar')),
  'F9 com respondida_em, como as outras');
select is(array[pg_temp.situacao(pg_temp.oc('retirar')), pg_temp.registra_oc(pg_temp.oc('retirar'), 'F1'), pg_temp.registra_oc(pg_temp.oc('enviado'), 'automatico_a_mao')],
  array['fora da lista', 'ja automatico_a_mao', 'ja_avisada_por_email -'], 'F10 sai da lista, não se registra por cima, e o já enviado não se registra');
select is(pg_temp.registra(102, 'automatico_a_mao'), 'sem_automatico -', 'F11 sem automático pendente, o modelo dele não vale');

-- A má-fé: antes dela, encerrada à mão e sem resposta; na fila, fora; arquivada por falha, volta como automático que não saiu.
insert into c values ('mafe', pg_temp.denunciar(2, 'outro', null)), ('mafe_enviada', pg_temp.denunciar(2, 'outro', null));
select privado.operacao_encerrar_denuncia(pg_temp.oc(k), 'Analisada, caso sintético', pg_temp.id(3)) from unnest(array['mafe', 'mafe_enviada']) k;
select is(pg_temp.situacao(pg_temp.oc('mafe')), 'falta', 'F12 encerrada sem decisão: F1 ou F2');
select is(array[pg_temp.ma_fe(pg_temp.oc('mafe')), pg_temp.ma_fe(pg_temp.oc('mafe_enviada')), pg_temp.situacao(pg_temp.oc('mafe'))], array['true', 'true', 'fora da lista'],
  'F13 com o e-mail de má-fé na fila, fora');
select privado.registrar_email_da_decisao('ma_fe', pg_temp.oc('mafe_enviada'));
select pg_temp.arquiva('ma_fe', pg_temp.oc(k)) from unnest(array['mafe', 'mafe_enviada']) k;
select is(array[pg_temp.situacao(pg_temp.oc('mafe_enviada')), pg_temp.situacao(pg_temp.oc('mafe'))], array['fora da lista', 'não saiu'], 'F14 enviado, fora; falhou, aparece');
select ok((select d.ma_fe_avisada_em = privado.agora() from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc('mafe_enviada'))
      and privado.email_que_nao_saiu(pg_temp.oc('mafe')) #>> '{emails,0,modelo}' like 'ma_fe%', 'F15 o envio guarda a data, e a prévia é a da má-fé');

-- Conteúdo decidido antes, e a denúncia só encerrada depois: não houve e-mail pedido.
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, devolvido_em, decisao, decisao_motivo, decidido_em, decidido_por, voltou)
values (pg_temp.id(70), 'texto_vaga', pg_temp.id(41), '{}', '2027-01-01 12:00+00', '2027-01-02 12:00+00', 'manter', 'Motivo sintético', '2027-01-02 12:00+00', pg_temp.id(3), true);
select pg_temp.denuncia(116, '2027-01-05 12:00+00');
insert into privado.denuncia_detalhe (ocorrencia_id, escondido_id, conteudo, vaga_id) values (pg_temp.id(116), pg_temp.id(70), 'texto_vaga', pg_temp.id(41));
select pg_temp.encerra(116);
select is(pg_temp.situacao(pg_temp.id(116)), 'falta', 'F16 conteúdo já decidido antes: resposta normal, e não automático que não saiu');

-- ── C. A exportação ──────────────────────────────────────────────────────────
create function pg_temp.no_arquivo(conta int, n int) returns jsonb language sql as
  $$ select x from jsonb_array_elements(privado.meus_dados(pg_temp.id(conta)) -> 'ocorrencias') x where x ->> 'id' = pg_temp.id(n)::text $$;
select is(array[(pg_temp.no_arquivo(2, 103) ->> 'respondida_em')::timestamptz, (pg_temp.no_arquivo(2, 103) ->> 'informacao_pedida_em')::timestamptz],
  array['2027-01-12 12:00+00', '2027-01-11 12:00+00']::timestamptz[], 'C1 quem denunciou vê as duas datas');
select ok(not pg_temp.no_arquivo(2, 102) ?| array['respondida_em', 'informacao_pedida_em'], 'C2 sem registro, os campos não vêm');
select ok(privado.meus_dados(pg_temp.id(2))::text !~ 'respondida_por|modelo_da_resposta', 'C3 nem quem respondeu, nem o modelo');
-- A casa denunciou um profissional e foi respondida: nada disso chega ao arquivo de quem foi denunciado.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, relato, criada_em, resolvido_em)
values (pg_temp.id(112), 'denuncia', pg_temp.id(1), pg_temp.id(2), 'outro', 'relato sintético', privado.agora(), privado.agora());
do $$ begin perform pg_temp.registra(112, 'F1'); end $$;
select ok(pg_temp.no_arquivo(2, 112) is null and pg_temp.no_arquivo(1, 112) ? 'respondida_em', 'C4 quem foi denunciado não vê nada; quem denunciou vê');

-- ── D. As restrições, uma por vez ────────────────────────────────────────────
create function pg_temp.insere(modelo text, por int, respondida timestamptz, pedida timestamptz) returns text language plpgsql as $$
declare r text;
begin
  insert into privado.denuncia_detalhe (ocorrencia_id, modelo_da_resposta, respondida_por, respondida_em, informacao_pedida_em)
  values (pg_temp.id(102), modelo, pg_temp.id(por), respondida, pedida);
  return 'gravou';
exception when check_violation then
  get stacked diagnostics r = constraint_name;
  return r;
end $$;
select is(pg_temp.insere('F9', 3, null, null), 'denuncia_detalhe_modelo_da_resposta', 'D1 modelo de fora da lista');
select is(pg_temp.insere('F1', 3, null, null), 'denuncia_detalhe_resposta_datada', 'D2 resposta sem data');
select is(pg_temp.insere('F2', null, now(), null), 'denuncia_detalhe_resposta_assinada', 'D3 resposta sem quem registrou');
select is(pg_temp.insere('F3', 3, null, null), 'denuncia_detalhe_informacao_datada', 'D4 pedido de informação sem data');

-- ── E. Ninguém de fora ───────────────────────────────────────────────────────
select ok(not exists (select 1 from unnest(array['anon', 'authenticated']) r,
    unnest(array['privado.denuncias_a_responder()', 'privado.denuncia_avisada_por_email(uuid)', 'privado.denuncia_automatico_nao_saiu(uuid)',
                 'privado.email_que_nao_saiu(uuid)', 'privado.operacao_registrar_resposta_de_denuncia(uuid,text,uuid)']) f
    where has_function_privilege(r, f, 'execute')), 'E1 o app não chama nenhuma das cinco');

select * from finish();
rollback;
