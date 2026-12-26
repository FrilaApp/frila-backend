-- 1017_area_da_equipe_ocultar_reexibir_separar.sql
--
-- Área da equipe, parte 2 (contrato 0.2.155): os dois passos de ocultar, reexibir e separar, e as vagas do estabelecimento.
--   A  só quem está com o caso age; `conferir` não grava
--   B  as recusas do pedido e do estado, e a prévia que mudou
--   C  ocultar a vaga e o texto: a regra e a conduta, a ligação com a denúncia, `ocultado` e a chave repetida
--   D  reexibir
--   E  o caso que não diz a vaga
--   F  separar: o caso sai da área, a repetição devolve o resultado, e quem é parte de outro caso do grupo não separa
--   G  nenhum e-mail entra na fila, e nada disso se chama pela API
-- Ids próprios (`e1017000`). Só dados sintéticos.

begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-12-28 12:00:00+00', true);
-- Reexibir volta a oferecer a vaga, e o disparo do despacho pede o segredo.
set local frila.agendador_secret = 'segredo-de-teste-1017';

select plan(48);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1017000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.sessao(n int) returns uuid language sql immutable as
  $$ select ('e1017000-0000-4000-9000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.eq(funcao text, n int, corpo jsonb default '{}') returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('select privado.%I($1, $2, $3)', funcao) into r using pg_temp.id(n), pg_temp.sessao(n), corpo;
  return r;
end $$;
create function pg_temp.s(r jsonb) returns text language sql immutable as
  $$ select (r ->> 'status') || coalesce(' ' || (r ->> 'code'), '') || coalesce(':' || (r ->> 'details'), '')
          || case when (r ->> 'fora')::boolean then ' fora' else '' end $$;
-- A versão do caso como a pessoa o lê agora.
create function pg_temp.versao(n int, caso int) returns text language sql as
  $$ select pg_temp.eq('equipe_caso_abrir', n, jsonb_build_object('id', pg_temp.id(caso))) #>> '{corpo,versao}' $$;
create function pg_temp.pedido(n int, caso int, resto jsonb) returns jsonb language sql as
  $$ select jsonb_build_object('id', pg_temp.id(caso), 'versao', pg_temp.versao(n, caso)) || resto $$;
-- O pedido de agir: confere e devolve o corpo com a confirmação e uma chave.
create function pg_temp.conferido(funcao text, n int, caso int, resto jsonb, chave int) returns jsonb language plpgsql as $$
declare c jsonb; r jsonb;
begin
  c := pg_temp.pedido(n, caso, resto);
  r := pg_temp.eq(funcao || '_conferir', n, c);
  return c || jsonb_build_object('chave', pg_temp.id(chave), 'confirmacao', r #>> '{corpo,confirmacao}');
end $$;
create temp table guarda (nome text primary key, valor jsonb);

-- ── Cenário ───────────────────────────────────────────────────────────────────
-- 1 Ana e 2 Bruno: equipe. 4 denunciante. 5 dono da casa. 6 profissional confirmado. 9 quem executa o roteiro.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1017.invalid',
       privado.agora(), privado.agora(), false, false
  from unnest(array[1, 2, 4, 5, 6, 9]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 5 then 'contratante' else 'profissional' end::public.perfil_conta, nome,
       'p' || n || '@t1017.invalid', '+55619990017' || lpad(n::text, 2, '0'), '1990-02-03', '2026-09-22', privado.agora()
  from (values (1, 'Ana Teste'), (2, 'Bruno Teste'), (4, 'Davi Denuncia'), (5, 'Edu Casa'), (6, 'Fabio Fixo'), (9, 'Iara Roteiro')) p (n, nome);
insert into auth.sessions (id, user_id, created_at, updated_at)
select pg_temp.sessao(n), pg_temp.id(n), now(), now() from unnest(array[1, 2, 4]) n;
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em)
select s.id, s.user_id, privado.agora() from auth.sessions s where s.user_id in (select pg_temp.id(n) from unnest(array[1, 2, 4]) n);

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(101), 'Bar de Faz de Conta', '99999999999900', 'food_service', 'Quadra Inventada 13',
        'POINT(-47.8822 -15.7942)'::extensions.geography, 'Plano Piloto'),
       (pg_temp.id(102), 'Outra Casa de Exemplo', '99999999999901', 'food_service', 'Quadra Inventada 14',
        'POINT(-47.8822 -15.7942)'::extensions.geography, 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(5), pg_temp.id(101), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.id(206), pg_temp.id(6), 'POINT(-47.88 -15.78)'::extensions.geography);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, estado, modo, publicado_em,
                         chave_cliente, publicado_por)
select pg_temp.id(n), pg_temp.id(casa), (select id from public.funcao where nome = 'garçom'), inicio, inicio + interval '5 hours',
       'Quadra Inventada 13', 'POINT(-47.8822 -15.7942)'::extensions.geography, 15000, 1, true, false, false, 'Carlos', 'social',
       'Texto de exemplo da vaga.', estado::public.estado_vaga, 'urgencia', '2026-12-28 10:00+00', gen_random_uuid(), pg_temp.id(5)
  from (values (301, 101, timestamptz '2026-12-30 18:00+00', 'publicada'), (303, 101, '2026-12-31 18:00+00', 'publicada'),
               (304, 101, '2026-12-20 18:00+00', 'encerrada'), (305, 102, '2026-12-30 18:00+00', 'publicada')) v (n, casa, inicio, estado);
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
values (pg_temp.id(302), pg_temp.id(301), 'confirmada', pg_temp.id(206), '2026-12-28 11:00+00', '2026-12-30 18:00+00', '2026-12-30 23:00+00');

-- 401: texto da vaga 301. 402: contra a casa, sem vaga. 403: contra um profissional. 405 e 406: texto da vaga 303; o 406 é do Bruno.
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(401), 'denuncia', pg_temp.id(101), pg_temp.id(4), 'discriminacao', 'Relato de exemplo sobre o texto publicado.', '2026-12-28 11:00+00'),
       (pg_temp.id(402), 'denuncia', pg_temp.id(101), pg_temp.id(4), 'golpe', 'Outro relato de exemplo, sem vaga.', '2026-12-28 11:10+00'),
       (pg_temp.id(405), 'denuncia', pg_temp.id(101), pg_temp.id(4), 'outro', 'Relato que pede a separação.', '2026-12-28 11:20+00'),
       (pg_temp.id(406), 'denuncia', pg_temp.id(101), pg_temp.id(2), 'outro', 'Segundo relato do mesmo texto.', '2026-12-28 11:30+00');
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(403), 'denuncia', pg_temp.id(6), pg_temp.id(4), 'outro', 'Relato contra uma pessoa.', '2026-12-28 11:15+00');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id)
values (pg_temp.id(401), 'texto_vaga', pg_temp.id(301)), (pg_temp.id(405), 'texto_vaga', pg_temp.id(303)),
       (pg_temp.id(406), 'texto_vaga', pg_temp.id(303));

select privado.equipe_por(pg_temp.id(1), pg_temp.id(9), 'primeira pessoa');
select privado.equipe_por(pg_temp.id(2), pg_temp.id(1), 'segunda pessoa');
select is(string_agg(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', n,
            jsonb_build_object('codigo', pg_temp.eq('equipe_pedir_codigo', n) ->> 'codigo'))) || ' '
          || pg_temp.s(pg_temp.eq('equipe_aceitar_termo', n, '{"termo_versao":"2026-12-26"}')), '; ' order by n),
          '200 200; 200 200', 'preparo: Ana e Bruno dentro da área') from unnest(array[1, 2]) n;
-- O alerta interno à equipe tem tipo próprio; o resto da fila é e-mail a alguém.
insert into guarda values ('emails', to_jsonb((select count(*) from pgmq.q_email where message ->> 'tipo' <> 'alerta')));

-- ── A. Só quem está com o caso; conferir não grava ────────────────────────────
select is(pg_temp.s(pg_temp.eq('equipe_ocultar_conferir', 4, '{}')), '404 fora', 'A1: fora da lista é rota inexistente');
select is(pg_temp.s(pg_temp.eq('equipe_ocultar_conferir', 1,
    pg_temp.pedido(1, 401, '{"o_que":"vaga","regra":"discriminacao","frase":"o texto só aceita homens de até 30 anos"}'))),
  '409 caso_nao_esta_com_voce', 'A2: sem assumir, não confere');
select is(string_agg(pg_temp.s(pg_temp.eq('equipe_assumir', 1, pg_temp.pedido(1, c, jsonb_build_object('chave', gen_random_uuid())))), '; '),
  '200; 200; 200; 200', 'A3: Ana assume os quatro casos') from unnest(array[401, 402, 403, 405]) c;
insert into guarda values ('antes', jsonb_build_array((select count(*) from public.ocorrencia), (select count(*) from privado.equipe_acao)));
insert into guarda values ('previa', pg_temp.eq('equipe_ocultar_conferir', 1,
    pg_temp.pedido(1, 401, '{"o_que":"vaga","regra":"discriminacao","frase":"o texto só aceita homens de até 30 anos"}')));
select is((select (valor #>> '{corpo,envio}') || ' ' || (valor #> '{corpo,emails}')::text || ' '
              || (valor #>> '{corpo,vaga,confirmados}') || ' ' || (valor #>> '{corpo,vaga,candidaturas_pendentes}') from guarda where nome = 'previa'),
  'a_mao [] 1 0', 'A4: a prévia diz o que sai, quem está confirmado e que o e-mail é à mão');
select is(jsonb_build_array((select count(*) from public.ocorrencia), (select count(*) from privado.equipe_acao)),
  (select valor from guarda where nome = 'antes'), 'A5: conferir não grava nada');

-- ── B. Recusas ────────────────────────────────────────────────────────────────
create function pg_temp.recusa(caso int, resto jsonb) returns text language sql as $$
  select pg_temp.s(pg_temp.eq('equipe_ocultar_conferir', 1, pg_temp.pedido(1, caso,
    '{"o_que":"vaga","regra":"discriminacao","frase":"o texto só aceita homens de até 30 anos"}'::jsonb || resto))) $$;
select is(pg_temp.recusa(401, '{"frase":"curta"}'), '422 justificativa_insuficiente', 'B1: frase curta');
select is(pg_temp.recusa(401, '{"frase":"uma denúncia contou que o texto discrimina"}'), '422 motivo_revela:denuncia', 'B2: não se fala em denúncia');
select is(pg_temp.recusa(401, '{"frase":"o texto pede para chamar no 61 99999-0000"}'), '422 motivo_revela:contato', 'B3: nem contato');
select is(pg_temp.recusa(401, '{"regra":"crianca"}'), '422 campo_invalido:regra', 'B4: a regra do roteiro próprio não se escolhe');
select is(pg_temp.recusa(401, jsonb_build_object('vaga', pg_temp.id(303))), '422 campo_invalido:vaga', 'B5: vaga que não é a do caso');
select is(pg_temp.recusa(403, '{}'), '409 acao_nao_cabe', 'B6: caso contra uma pessoa não tem vaga a ocultar');
select is(pg_temp.recusa(402, '{}'), '422 campo_obrigatorio:vaga', 'B7: caso sem vaga pede a vaga');
select is(pg_temp.recusa(402, jsonb_build_object('vaga', pg_temp.id(305))), '422 campo_invalido:vaga', 'B8: vaga de outra casa');
select is(pg_temp.recusa(402, jsonb_build_object('vaga', pg_temp.id(304))), '409 vaga_nao_se_oculta', 'B9: vaga que já acabou');
select is(pg_temp.s(pg_temp.eq('equipe_ocultar', 1,
    pg_temp.conferido('equipe_ocultar', 1, 401, '{"o_que":"vaga","regra":"discriminacao","frase":"o texto só aceita homens de até 30 anos"}', 901)
    || '{"frase":"o texto só aceita mulheres de até 30 anos"}')),
  '409 previa_mudou', 'B10: agir com outra frase que a conferida');

-- ── C. Ocultar ────────────────────────────────────────────────────────────────
insert into guarda values ('pedido', pg_temp.conferido('equipe_ocultar', 1, 401,
  '{"o_que":"vaga","regra":"discriminacao","frase":"o texto só aceita homens de até 30 anos"}', 902));
insert into guarda values ('feito', pg_temp.eq('equipe_ocultar', 1, (select valor from guarda where nome = 'pedido')));
select is((select pg_temp.s(valor) || ' ' || (valor #>> '{corpo,envio}') || ' ' || (valor #> '{corpo,emails}')::text from guarda where nome = 'feito'),
  '200 a_mao []', 'C1: oculta, sem e-mail');
select ok(privado.vaga_oculta(pg_temp.id(301)), 'C2: a vaga saiu do ar');
select is((select r.regra || ' ' || coalesce(r.conduta, '-') from privado.regra_da_decisao r join privado.vaga_ocultada v on v.ocorrencia_id = r.ocorrencia_id
            where v.vaga_id = pg_temp.id(301)), 'discriminacao -', 'C3: a regra escolhida ficou gravada');
select is((select count(*)::int from privado.retirada_ligada_a_denuncia l join privado.vaga_ocultada v on v.ocorrencia_id = l.retirada
            where l.ocorrencia_id = pg_temp.id(401)), 1, 'C4: a retirada fica ligada à denúncia');
select is((select jsonb_path_query_array(valor, '$.corpo.caso.ocultado[*].o_que')::text || ' ' || (valor #>> '{corpo,caso,houve_medida}') from guarda where nome = 'feito'),
  '["vaga"] true', 'C5: o caso mostra o que está oculto');
select is(pg_temp.eq('equipe_ocultar', 1, (select valor from guarda where nome = 'pedido')) #>> '{corpo,feito_em}',
  (select valor #>> '{corpo,feito_em}' from guarda where nome = 'feito'), 'C6: a chave repetida devolve o mesmo');
select is((select count(*)::int from public.ocorrencia o where o.motivo like 'Moderação Diretriz 1.2%' and o.estabelecimento_id = pg_temp.id(101)), 1,
  'C7: sem segunda retirada');
select is(pg_temp.s(pg_temp.eq('equipe_ocultar', 1, (select valor from guarda where nome = 'pedido') || jsonb_build_object('id', pg_temp.id(402)))),
  '422 campo_invalido:chave', 'C8: a mesma chave em outro caso');
select is(pg_temp.s(pg_temp.eq('equipe_ocultar', 1, (select valor from guarda where nome = 'pedido') || jsonb_build_object('chave', pg_temp.id(903)))),
  '409 caso_mudou', 'C9: versão velha');
select is(pg_temp.recusa(401, '{}'), '409 ja_oculto', 'C10: já está fora do ar');
select is(pg_temp.s(pg_temp.eq('equipe_ocultar', 1, pg_temp.conferido('equipe_ocultar', 1, 401,
    '{"o_que":"texto","regra":"termos_exigir","frase":"as observações exigem um serviço perigoso"}', 904))), '200', 'C11: oculta também o texto');
select is((select r.regra || ' ' || r.conduta from privado.regra_da_decisao r join privado.texto_da_vaga_ocultado t on t.ocorrencia_id = r.ocorrencia_id
            where t.vaga_id = pg_temp.id(301)), 'termos termos_exigir', 'C12: a conduta da seção 8 fica guardada');

-- ── D. Reexibir ───────────────────────────────────────────────────────────────
create function pg_temp.volta(o_que text, por_que text default 'conferido de novo, está certo') returns jsonb language sql as
  $$ select jsonb_build_object('vaga', pg_temp.id(301), 'o_que', o_que, 'por_que', por_que) $$;
select is(pg_temp.s(pg_temp.eq('equipe_reexibir_conferir', 1, pg_temp.pedido(1, 401, pg_temp.volta('vaga', 'curto')))),
  '422 justificativa_insuficiente', 'D1: o porquê é obrigatório');
select is((select (r #>> '{corpo,oferece_de_novo}') || ' ' || (r #>> '{corpo,cancela_primeiro}') || ' ' || (r #>> '{corpo,envio}')
             from (select pg_temp.eq('equipe_reexibir_conferir', 1, pg_temp.pedido(1, 401, pg_temp.volta('vaga'))) as r) x),
  'true false a_mao', 'D2: a prévia diz que a vaga volta a ser oferecida');
select is(pg_temp.s(pg_temp.eq('equipe_reexibir', 1, pg_temp.conferido('equipe_reexibir', 1, 401, pg_temp.volta('vaga'), 905))), '200', 'D3: reexibe');
select ok(not privado.vaga_oculta(pg_temp.id(301)) and privado.texto_da_vaga_oculto(pg_temp.id(301)), 'D4: volta a vaga; o texto segue oculto');
select is(pg_temp.s(pg_temp.eq('equipe_reexibir_conferir', 1, pg_temp.pedido(1, 401, pg_temp.volta('vaga')))), '409 nao_oculto', 'D5: não há o que reexibir');

-- ── E. O caso que não diz a vaga ──────────────────────────────────────────────
select is((select array_agg(x ->> 'id' order by o) from jsonb_array_elements(
             pg_temp.eq('equipe_vagas', 1, jsonb_build_object('id', pg_temp.id(402))) #> '{corpo,vagas}') with ordinality a (x, o)),
  array[pg_temp.id(304), pg_temp.id(301), pg_temp.id(303)]::text[], 'E1: as vagas da casa, da que começa primeiro para a última');
select is((select count(*)::int from privado.equipe_registro r where r.ocorrencia_id = pg_temp.id(402) and r.acao = 'ver_vagas'), 1,
  'E2: a lista fica no registro de abertura');
select is(pg_temp.s(pg_temp.eq('equipe_vagas', 1, jsonb_build_object('id', pg_temp.id(401)))), '409 acao_nao_cabe', 'E3: caso que já diz a vaga');
select is((select jsonb_path_query_array(r, '$.corpo.caso.ocultado[*].o_que')::text from (select pg_temp.eq('equipe_ocultar', 1,
    pg_temp.conferido('equipe_ocultar', 1, 402, jsonb_build_object('vaga', pg_temp.id(303), 'o_que', 'vaga', 'regra', 'golpe',
      'frase', 'a vaga pede pagamento adiantado'), 906)) as r) x), '["vaga"]', 'E4: a vaga escolhida aparece no que está oculto');

-- ── F. Separar ────────────────────────────────────────────────────────────────
select is(pg_temp.s(pg_temp.eq('equipe_separar_conferir', 1, pg_temp.pedido(1, 405, '{"o_que_viu":"curto"}'))),
  '422 justificativa_insuficiente', 'F1: o que viu é obrigatório');
select is((select (r #>> '{corpo,sai_do_ar}') || ' ' || (r #>> '{corpo,envio}') || ' ' || (r #> '{corpo,emails}')::text
             from (select pg_temp.eq('equipe_separar_conferir', 1, pg_temp.pedido(1, 405, '{"o_que_viu":"há uma criança no conteúdo descrito"}')) as r) x),
  'texto_vaga a_mao []', 'F2: a prévia diz o que sai do ar');
-- Bruno é parte do 406, do mesmo texto: não separa o 405, e a recusa não conta por quê.
update privado.equipe_caso set com = pg_temp.id(2), assumido_em = privado.agora(), parado_desde = privado.agora() where ocorrencia_id = pg_temp.id(405);
select is(pg_temp.s(pg_temp.eq('equipe_separar_conferir', 2, pg_temp.pedido(2, 405, '{"o_que_viu":"há uma criança no conteúdo descrito"}'))),
  '409 acao_nao_cabe', 'F3: parte de outro caso do grupo não separa');
update privado.equipe_caso set com = pg_temp.id(1), assumido_em = privado.agora(), parado_desde = privado.agora() where ocorrencia_id = pg_temp.id(405);
insert into guarda values ('sep', pg_temp.conferido('equipe_separar', 1, 405, '{"o_que_viu":"há uma criança no conteúdo descrito"}', 907));
insert into guarda values ('separado', pg_temp.eq('equipe_separar', 1, (select valor from guarda where nome = 'sep')));
select is((select pg_temp.s(valor) || ' ' || (valor #>> '{corpo,conteudo_oculto}') from guarda where nome = 'separado'), '200 true', 'F4: separa e esconde');
select is(pg_temp.s(pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(405)))), '404 nao_encontrado', 'F5: o caso deixa a área');
select is(pg_temp.eq('equipe_separar', 1, (select valor from guarda where nome = 'sep')) -> 'corpo',
  (select valor -> 'corpo' from guarda where nome = 'separado'), 'F6: a chave repetida devolve o mesmo resultado');

-- O conteúdo já escondido antes, com o aviso a quem publicou esperando na fila: separar pela tela o tira de lá.
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(407), 'denuncia', pg_temp.id(102), pg_temp.id(4), 'outro', 'Relato sobre o texto de outra casa.', '2026-12-28 11:50+00');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (pg_temp.id(407), 'texto_vaga', pg_temp.id(305));
select isnt(privado.esconder_conteudo(pg_temp.id(407)), null, 'F7: o conteúdo já estava escondido, com o aviso na fila');
select is(pg_temp.s(pg_temp.eq('equipe_assumir', 1, pg_temp.pedido(1, 407, jsonb_build_object('chave', pg_temp.id(908))))) || ' '
       || pg_temp.s(pg_temp.eq('equipe_separar', 1, pg_temp.conferido('equipe_separar', 1, 407, '{"o_que_viu":"há uma criança no conteúdo descrito"}', 909)))
       || ' ' || (select count(*) from pgmq.q_email q join privado.denuncia_detalhe d on q.message ->> 'escondido_id' = d.escondido_id::text
                   where d.ocorrencia_id = pg_temp.id(407)),
  '200 200 0', 'F8: separado depois de enfileirado, o aviso sai da fila');

-- ── G. Sem e-mail e fechado para a API ────────────────────────────────────────
select is(to_jsonb((select count(*) from pgmq.q_email where message ->> 'tipo' <> 'alerta')), (select valor from guarda where nome = 'emails'),
  'G1: nenhum e-mail a alguém ficou na fila');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'alerta'
            and message ->> 'codigo' = 'caso_separado_' || left(replace(pg_temp.id(405)::text, '-', ''), 8)), 1,
  'G2: a separação avisa a equipe, como já fazia');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname like 'equipe\_%'
              and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))), 0,
  'G3: nenhuma função da área se chama pela API');

select * from finish();
rollback;
