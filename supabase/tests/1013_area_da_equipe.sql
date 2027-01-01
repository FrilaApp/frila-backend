-- 1013_area_da_equipe.sql
--
-- Área da equipe, parte 1 (contrato 0.2.152): quem entra, o código, o termo, a fila, assumir, passar, o caso só para leitura e o
-- registro de abertura.
--   A  a lista nasce vazia, e quem está fora recebe a marca de fora (a função responde o 404 de rota inexistente)
--   B  entrar e sair da lista: a primeira entrada marcada; conta suspensa, de demonstração ou repetida não entra
--   C  o código: por conta, com limite de pedidos e de erros, e 12 h / 30 min
--   D  o termo por versão
--   E  quem é parte não vê o caso, nem nos totais; quem passa por conhecer deixa de ver
--   F  relato e nomes só para quem está com o caso; assumir, versão velha, chave repetida e posse que vence
--   G  o registro de abertura não muda nem se apaga por 5 anos, e diz quem foi depois da exclusão
--   H  nenhuma resposta leva e-mail, telefone, documento, nascimento ou endereço
--   P  quem saiu da conta, deve a senha ou não confirmou o aparelho está fora
-- Ids próprios (`e1013000`). Só dados sintéticos.

begin;
insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-12-28 12:00:00+00', true);

select plan(127);
-- O registro da equipe não se apaga: o banco local pode trazer linhas de outras execuções. Contam só as daqui em diante.
create temp table registro_antes as select coalesce(max(id), 0) as id from privado.equipe_registro;

-- ── Ajudantes ─────────────────────────────────────────────────────────────────
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1013000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.sessao(n int) returns uuid language sql immutable as
  $$ select ('e1013000-0000-4000-9000-' || lpad(n::text, 12, '0'))::uuid $$;

create temp table respostas (id bigint generated always as identity, r text);

-- Chama a rota como a pessoa `n` (sessão `n`, ou outra), e guarda o que seria entregue ao cliente.
create function pg_temp.eq(funcao text, n int, corpo jsonb default '{}', sessao int default null) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute format('select privado.%I($1, $2, $3)', funcao) into r using pg_temp.id(n), pg_temp.sessao(coalesce(sessao, n)), corpo;
  insert into respostas (r) values ((r - 'codigo' - 'para')::text);
  return r;
end $$;
-- Só o status e o motivo, para as recusas.
create function pg_temp.s(r jsonb) returns text language sql immutable as
  $$ select (r ->> 'status') || coalesce(' ' || (r ->> 'code'), '') || coalesce(':' || (r ->> 'details'), '')
          || case when (r ->> 'fora')::boolean then ' fora' else '' end $$;
create function pg_temp.agora(t text) returns void language sql as $$ select set_config('frila.agora', t, true) $$;
-- Pede o código e confirma, deixando a pessoa dentro.
create function pg_temp.entrar(n int, sessao int default null) returns text language plpgsql as $$
declare v_codigo text;
begin
  delete from privado.equipe_codigo where usuario_id = pg_temp.id(n);
  v_codigo := pg_temp.eq('equipe_pedir_codigo', n, '{}', sessao) ->> 'codigo';
  return pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', n, jsonb_build_object('codigo', v_codigo), sessao));
end $$;

-- ── Contas ────────────────────────────────────────────────────────────────────
-- 1 Ana e 2 Bruno: equipe. 3 Clara: equipe (entra depois na casa). 4 denunciante (profissional). 5 dono da casa. 6 sem lista.
-- 7 suspensa. 8 de demonstração. 9 quem executa o roteiro, fora da lista.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1013.invalid',
       privado.agora(), privado.agora(), false, false
  from generate_series(1, 9) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em, estado)
select pg_temp.id(n), case when n in (3, 5) then 'contratante' else 'profissional' end::public.perfil_conta,
       (array['Ana Teste', 'Bruno Teste', 'Clara Teste', 'Davi Denuncia', 'Edu Casa', 'Fabio Fora', 'Gil Suspensa', 'Hugo Demo',
              'Iara Roteiro'])[n],
       'p' || n || '@t1013.invalid', '+55619990001' || lpad(n::text, 2, '0'), '1990-02-03', '2026-09-22', privado.agora(),
       case when n = 7 then 'suspensa' else 'ativa' end::public.estado_conta
  from generate_series(1, 9) n;
insert into public.entrada_demonstracao (email, aceita) values ('p8@t1013.invalid', true);

insert into auth.sessions (id, user_id, created_at, updated_at)
select pg_temp.sessao(n), pg_temp.id(n), now(), now() from generate_series(1, 9) n
union all select pg_temp.sessao(99), pg_temp.id(1), now(), now();
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em)
select s.id, s.user_id, privado.agora() from auth.sessions s where s.user_id in (select pg_temp.id(n) from generate_series(1, 9) n);

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(101), 'Bar de Faz de Conta', '99999999999900', 'food_service', 'Quadra Inventada 13',
        'POINT(-47.8822 -15.7942)'::extensions.geography, 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(5), pg_temp.id(101), 'administrador');

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.id(204), pg_temp.id(4), 'POINT(-47.88 -15.78)'::extensions.geography);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, estado, modo, publicado_em,
                         chave_cliente, publicado_por)
values (pg_temp.id(301), pg_temp.id(101), (select id from public.funcao where nome = 'garçom'), '2026-12-27 18:00+00', '2026-12-27 23:00+00',
        'Quadra Inventada 13', 'POINT(-47.8822 -15.7942)'::extensions.geography, 15000, 1, true, false, false, 'Carlos', 'social',
        'Texto de exemplo da vaga.', 'encerrada', 'urgencia', '2026-12-26 10:00+00', gen_random_uuid(), pg_temp.id(5));
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
values (pg_temp.id(302), pg_temp.id(301), 'cumprida', pg_temp.id(204), '2026-12-27 17:00+00', '2026-12-27 18:00+00', '2026-12-27 23:00+00');
insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em, verificacao, valor_acordado_centavos)
values (pg_temp.id(303), pg_temp.id(302), '2026-12-27 18:00+00', 'geolocalizado', 50, '2026-12-27 23:00+00', 'verificado', 15000);

-- Caso 401: denúncia do turno contra a casa. Caso 402: texto de vaga. Caso 403: denúncia que será separada.
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(401), 'denuncia', pg_temp.id(303), pg_temp.id(101), pg_temp.id(4), 'risco_seguranca',
        'Relato secreto de exemplo: a escada está quebrada.', '2026-12-28 11:00+00');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(402), 'denuncia', pg_temp.id(101), pg_temp.id(4), 'discriminacao', 'Outro relato de exemplo.', '2026-12-28 11:30+00');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (pg_temp.id(402), 'texto_vaga', pg_temp.id(301));
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(403), 'denuncia', pg_temp.id(101), pg_temp.id(4), 'outro', 'Relato do caso separado.', '2026-12-28 11:40+00');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, separada_em) values (pg_temp.id(403), 'nenhum', '2026-12-28 11:45+00');

-- ── A. A lista nasce vazia ────────────────────────────────────────────────────
select is((select count(*)::int from privado.equipe_area), 0, 'A1: a lista nasce vazia');
select is(
  (select string_agg(distinct pg_temp.s(pg_temp.eq(f, 1, c)), '; ')
     from (values ('equipe_entrada', '{}'::jsonb), ('equipe_pedir_codigo', '{}'), ('equipe_confirmar_codigo', '{"codigo":"000000"}'),
                  ('equipe_aceitar_termo', '{"termo_versao":"2026-12-26"}'), ('equipe_sair', '{}'), ('equipe_fila', '{}'),
                  ('equipe_caso_abrir', '{"id":"e1013000-0000-4000-8000-000000000401"}'), ('equipe_assumir', '{}'), ('equipe_passar', '{}'),
                  ('equipe_mostrar_quem_denunciou', '{}'), ('equipe_fila', '{"lixo":1}')) t (f, c)),
  '404 fora', 'A2: com a lista vazia, toda rota responde como a quem está fora, qualquer que seja o corpo');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
select is(pg_temp.s(pg_temp.eq('equipe_entrada', 1)), '404 fora', 'A3: estar na conta_equipe não dá acesso à área');

-- ── B. Entrar e sair da lista ─────────────────────────────────────────────────
select is((privado.equipe_por(pg_temp.id(1), pg_temp.id(9), 'primeira pessoa') ->> 'total')::int, 1, 'B1: a primeira entrada, assinada por quem executa');
select lives_ok($$ select privado.equipe_por(pg_temp.id(2), pg_temp.id(1), 'segunda pessoa') $$, 'B2: a segunda entra');
select lives_ok($$ select privado.equipe_por(pg_temp.id(3), pg_temp.id(1), 'terceira pessoa') $$, 'B3: a terceira entra');
select is((select array_agg(primeira order by id) from privado.equipe_area), array[true, false, false], 'B4: só a primeira é marcada como primeira');
select throws_like($$ select privado.equipe_por(pg_temp.id(7), pg_temp.id(1), 'suspensa') $$, '%campo_invalido%', 'B5: conta suspensa não entra');
select throws_like($$ select privado.equipe_por(pg_temp.id(8), pg_temp.id(1), 'demonstracao') $$, '%campo_invalido%', 'B6: conta de demonstração não entra');
select throws_like($$ select privado.equipe_por(pg_temp.id(1), pg_temp.id(1), 'de novo') $$, '%ja_na_lista%', 'B7: quem já está não entra de novo');
select is((privado.equipe_conferir('P6@T1013.invalid') - 'conta')::text,
  '{"estado": "ativa", "na_lista": false, "demonstracao": false}', 'B8: conferir acha a conta pelo e-mail, sem devolvê-lo');
select is(pg_temp.s(pg_temp.eq('equipe_entrada', 6)), '404 fora', 'B9: quem não foi posto continua fora');

-- ── C. O código ───────────────────────────────────────────────────────────────
select is(pg_temp.s(pg_temp.eq('equipe_fila', 1)), '403 sem_permissao:precisa_codigo', 'C1: na lista, mas sem código');
create temp table cod as select pg_temp.eq('equipe_pedir_codigo', 1) as r;
select ok((select (r ->> 'codigo') ~ '^[0-9]{6}$' and r ->> 'para' = 'p1@t1013.invalid' and r -> 'corpo' = '{"reenviar_em_segundos":60}' from cod),
  'C2: o código de 6 dígitos vai para o e-mail da conta');
select is((select count(*)::int from privado.equipe_codigo where resumo = (select r ->> 'codigo' from cod)), 0, 'C3: o banco guarda só o resumo');
select ok(pg_temp.eq('equipe_pedir_codigo', 1) ->> 'codigo' is null, 'C4: antes de 60 s não sai outro');
select is(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', 1, '{"codigo":"12a456"}')), '422 campo_invalido:codigo', 'C5: fora do formato');
select is((select string_agg(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', 1,
             jsonb_build_object('codigo', case when r ->> 'codigo' = '000000' then '000001' else '000000' end))), '; ')
             from cod, generate_series(1, 5)),
  '422 codigo_invalido; 422 codigo_invalido; 422 codigo_invalido; 422 codigo_invalido; 422 codigo_invalido', 'C6: cinco erros');
select is(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', 1, jsonb_build_object('codigo', (select r ->> 'codigo' from cod)))),
  '429 limite_excedido', 'C7: ao quinto erro espera 1 minuto, mesmo com o código certo');
select pg_temp.agora('2026-12-28 12:01:01+00');
select is(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', 1, jsonb_build_object('codigo', (select r ->> 'codigo' from cod)))),
  '422 codigo_invalido', 'C8: e o código que errou cinco vezes não vale mais');
select is((select count(*) filter (where x ->> 'codigo' is not null)::int
             from (select pg_temp.agora(to_char(timestamptz '2026-12-28 12:02+00' + make_interval(secs => 61 * n), 'YYYY-MM-DD HH24:MI:SS+00')),
                          pg_temp.eq('equipe_pedir_codigo', 1) as x from generate_series(0, 5) n) t),
  4, 'C9: no máximo cinco códigos por hora, por conta');
select is(pg_temp.s(pg_temp.eq('equipe_pedir_codigo', 1)), '429 limite_excedido', 'C10: depois disso, 429');
select pg_temp.agora('2026-12-28 13:30:00+00');
delete from cod;
insert into cod select pg_temp.eq('equipe_pedir_codigo', 1);
select pg_temp.agora('2026-12-28 13:40:01+00');
select is(pg_temp.s(pg_temp.eq('equipe_confirmar_codigo', 1, jsonb_build_object('codigo', (select r ->> 'codigo' from cod)))),
  '422 codigo_invalido', 'C11: o código vence em 10 minutos');
select is(pg_temp.entrar(1), '200', 'C12: com o código certo, entra');
select is(pg_temp.s(pg_temp.eq('equipe_aceitar_termo', 1, '{"termo_versao":"2026-12-26"}', 99)), '403 sem_permissao:precisa_codigo',
  'C13: outra sessão da mesma conta não herda a entrada');

-- ── D. O termo ────────────────────────────────────────────────────────────────
select is(pg_temp.s(pg_temp.eq('equipe_fila', 1)), '403 sem_permissao:termo_pendente', 'D1: sem o termo não há fila');
select is(pg_temp.s(pg_temp.eq('equipe_aceitar_termo', 1, '{"termo_versao":"2026-01-01"}')), '422 campo_invalido:termo_versao',
  'D2: só a versão que vale');
select is(pg_temp.eq('equipe_aceitar_termo', 1, '{"termo_versao":"2026-12-26"}') -> 'corpo',
  '{"precisa_codigo":false,"reenviar_em_segundos":0,"termo_aceito":true,"termo_versao":"2026-12-26"}'::jsonb, 'D3: aceito');
select is((select pg_temp.entrar(n) from generate_series(2, 3) n group by 1), '200', 'D4: as outras duas entram');
select is((select count(*)::int from generate_series(2, 3) n
            where pg_temp.s(pg_temp.eq('equipe_aceitar_termo', n, '{"termo_versao":"2026-12-26"}')) = '200'), 2, 'D5: e aceitam');

-- ── E. A fila e quem é parte ──────────────────────────────────────────────────
create function pg_temp.fila(n int) returns text language sql as
  $$ select coalesce(string_agg(right(c ->> 'id', 3), ',' order by ord), '')
       from jsonb_array_elements(pg_temp.eq('equipe_fila', n) #> '{corpo,casos}') with ordinality x (c, ord) $$;
select is(pg_temp.fila(1), '401,402', 'E1: a fila pelo prazo, sem o caso separado');
select is(pg_temp.eq('equipe_fila', 1) #> '{corpo,existe_caso_com_roteiro_proprio}', 'true'::jsonb, 'E2: mas diz que há caso com roteiro próprio');
select is(pg_temp.s(pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(403)))), '404 nao_encontrado',
  'E3: o caso separado não abre para ninguém');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(101), 'operador');
select is(pg_temp.fila(3), '', 'E4: quem entra na casa depois vira parte e não vê os casos dela');
select is(pg_temp.s(pg_temp.eq('equipe_caso_abrir', 3, jsonb_build_object('id', pg_temp.id(401)))), '404 nao_encontrado',
  'E5: nem abrindo pelo número');
select is(pg_temp.eq('equipe_fila', 3) #> '{corpo,existe_caso_com_roteiro_proprio}', 'false'::jsonb, 'E6: nem no sinal do roteiro próprio');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(3);

-- ── F. Assumir ────────────────────────────────────────────────────────────────
create temp table v as select pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(401))) -> 'corpo' as antes;
select ok((select antes ->> 'situacao' = 'antes_de_assumir' and not antes ?| array['relato', 'conteudo', 'denunciado'] from v),
  'F1: antes de assumir, sem relato, conteúdo nem nomes');
select is((select (antes ->> 'volta_para_a_fila_em')::timestamptz from v),
  '2026-12-28 17:40:01+00'::timestamptz, 'F2: a volta de quem assumisse agora (4 h, com o prazo longe)');
create function pg_temp.assumir(n int, caso int, versao text, chave int) returns jsonb language sql as
  $$ select pg_temp.eq('equipe_assumir', n, jsonb_build_object('id', pg_temp.id(caso), 'versao', versao, 'chave', pg_temp.id(chave))) $$;
select is(pg_temp.s(pg_temp.assumir(1, 401, 'velha', 501)), '409 caso_mudou', 'F3: versão velha, nada é feito');
select is(pg_temp.s(pg_temp.assumir(1, 401, (select antes ->> 'versao' from v), 501)), '409 caso_mudou',
  'F4: a chave repetida devolve o resultado da primeira vez');
create temp table c as select pg_temp.assumir(1, 401, (select antes ->> 'versao' from v), 502) -> 'corpo' as meu;
select ok((select meu ->> 'situacao' = 'comigo' and meu ->> 'relato' like 'Relato secreto%' and meu #>> '{denunciado,nome}' = 'Bar de Faz de Conta'
                  and meu #>> '{conteudo,turno,funcao}' = 'garçom' and meu ->> 'assumido_por' = 'Ana' from c),
  'F5: quem assume recebe o relato, o turno e o denunciado');
select is((select meu -> 'feito_por_mim' #>> '{0,chave}' from c), pg_temp.id(502)::text, 'F6: o que a pessoa fez, pela chave');
select is(pg_temp.assumir(1, 401, 'qualquer', 502) #>> '{corpo,situacao}', 'comigo', 'F7: a chave que deu certo repete o sucesso');
select is(pg_temp.s(pg_temp.assumir(1, 402, 'qualquer', 502)), '422 campo_invalido:chave', 'F8: a mesma chave não serve a outro caso');
select is(pg_temp.s(pg_temp.assumir(2, 401, (select meu ->> 'versao' from c), 503)), '409 caso_ja_assumido', 'F9: a segunda pessoa não toma o caso');
select ok((pg_temp.assumir(2, 401, (select meu ->> 'versao' from c), 503) -> 'caso') ? 'assumido_por'
          and not (pg_temp.assumir(2, 401, (select meu ->> 'versao' from c), 503) -> 'caso') ? 'relato',
  'F10: e a recusa vai sem o relato');
select is(pg_temp.eq('equipe_caso_abrir', 2, jsonb_build_object('id', pg_temp.id(401))) #>> '{corpo,situacao}', 'antes_de_assumir',
  'F11: quem não está com o caso só lê o de antes');
select is(pg_temp.s(pg_temp.eq('equipe_mostrar_quem_denunciou', 2,
  jsonb_build_object('id', pg_temp.id(401), 'motivo', 'entender_relato'))), '409 caso_nao_esta_com_voce', 'F12: nem o nome de quem denunciou');
select is(pg_temp.eq('equipe_mostrar_quem_denunciou', 1, jsonb_build_object('id', pg_temp.id(401), 'motivo', 'entender_relato')) -> 'corpo',
  '{"nome":"Davi Denuncia"}'::jsonb, 'F13: quem está com o caso vê o nome, e só o nome');

-- Parado há 4 h (o prazo, 29/12 11:00, está longe): volta para a fila.
select pg_temp.agora('2026-12-28 17:40:00+00');
select is(pg_temp.entrar(1), '200', 'F14: entra de novo');
select pg_temp.agora('2026-12-28 17:40:02+00');
select is(pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(401))) #>> '{corpo,situacao}', 'antes_de_assumir',
  'F15: parado há 4 h, o caso volta para a fila e quem o tinha deixa de receber o relato');

-- ── G. Passar ─────────────────────────────────────────────────────────────────
select is(pg_temp.entrar(2), '200', 'G0: o segundo entra');
create temp table p as
  select pg_temp.assumir(2, 402, pg_temp.eq('equipe_caso_abrir', 2, jsonb_build_object('id', pg_temp.id(402))) #>> '{corpo,versao}', 601) -> 'corpo' as meu;
select ok((select meu #>> '{conteudo,de_que_se_trata}' = 'texto_vaga' and meu ->> 'caminho' = 'conteudo'
                  and meu #>> '{conteudo,vaga,casa}' = 'Bar de Faz de Conta'
                  and meu #> '{conteudo,campos}' @> '[{"rotulo":"Observações","texto":"Texto de exemplo da vaga."}]' from p),
  'G1: o texto da vaga denunciado, com a vaga');
create function pg_temp.passar(n int, chave int, porque text, texto text default null) returns jsonb language sql as
  $$ select pg_temp.eq('equipe_passar', n, jsonb_build_object('id', pg_temp.id(402), 'versao', (select meu ->> 'versao' from p),
                       'chave', pg_temp.id(chave), 'por_que', porque, 'texto', texto)) $$;
select is(pg_temp.s(pg_temp.passar(2, 602, 'outro')), '422 campo_obrigatorio:texto', 'G2: "outro" pede o texto');
select is(pg_temp.passar(2, 603, 'conheco') -> 'corpo', '{"passado":true}'::jsonb, 'G3: passado');
select is(pg_temp.passar(2, 603, 'conheco') -> 'corpo', '{"passado":true}'::jsonb, 'G4: o mesmo envio, o mesmo resultado, mesmo sem ver mais o caso');
select is(pg_temp.fila(2), '401', 'G5: quem passou por conhecer deixa de ver o caso');

-- ── H. Sair e voltar ──────────────────────────────────────────────────────────
select is(pg_temp.eq('equipe_sair', 2) #>> '{corpo,precisa_codigo}', 'true', 'H1: sair encerra a entrada da sessão');
select pg_temp.agora('2026-12-28 18:11:00+00');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 1)), '403 sem_permissao:precisa_codigo', 'H2: 30 minutos sem chamada, a área fecha');

-- ── M. Prazos, última hora, contestação e o que muda no caso ─────────────────
select is(pg_temp.entrar(2), '200', 'M0: o segundo entra de novo');
-- Chamando a cada 25 minutos a área não fecha por parada, mas fecha 12 horas depois do código.
create function pg_temp.manter(vezes int) returns text language plpgsql as $$
declare r text;
begin
  for k in 1..vezes loop
    perform pg_temp.agora(to_char(timestamptz '2026-12-28 18:11+00' + make_interval(mins => 25 * k), 'YYYY-MM-DD HH24:MI:SS+00'));
    r := pg_temp.s(pg_temp.eq('equipe_fila', 2));
    exit when r <> '200';
  end loop;
  return r;
end $$;
select is(pg_temp.manter(28), '200', 'M1: chamando sempre, continua dentro');
select pg_temp.agora('2026-12-29 06:10:00+00');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '200', 'M2: um minuto antes das 12 h');
select pg_temp.agora('2026-12-29 06:11:01+00');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '403 sem_permissao:precisa_codigo', 'M3: 12 horas depois do código, pede outro');

-- Última hora (o caso 401 vence às 11:00): outra pessoa toma o caso.
select pg_temp.agora('2026-12-29 10:10:00+00');
select is((select string_agg(pg_temp.entrar(n), ',' order by n) from generate_series(1, 2) n), '200,200', 'M4: os dois entram');
create function pg_temp.versao(n int, caso int) returns text language sql as
  $$ select pg_temp.eq('equipe_caso_abrir', n, jsonb_build_object('id', pg_temp.id(caso))) #>> '{corpo,versao}' $$;
select is(pg_temp.s(pg_temp.assumir(1, 401, pg_temp.versao(1, 401), 801)), '200', 'M5: a primeira assume na última hora');
select pg_temp.agora('2026-12-29 10:11:00+00');
select is((select c ->> 'posso_assumir' from jsonb_array_elements(pg_temp.eq('equipe_fila', 2) #> '{corpo,casos}') c
            where c ->> 'id' = pg_temp.id(401)::text), 'true', 'M6: com 1 h ou menos, a outra pode assumir no lugar');
select is(pg_temp.s(pg_temp.assumir(2, 401, pg_temp.versao(2, 401), 802)), '200', 'M7: e assume');
select is(pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(401))) #>> '{corpo,situacao}', 'antes_de_assumir',
  'M8: quem estava perde o acesso na hora');
select is(pg_temp.s(pg_temp.assumir(1, 401, 'qualquer', 801)), '409 caso_nao_esta_com_voce',
  'M9: repetir o envio que deu certo não devolve o conteúdo a quem perdeu o caso');
select is(pg_temp.s(pg_temp.eq('equipe_passar', 1, jsonb_build_object('id', pg_temp.id(401), 'versao', pg_temp.versao(1, 401),
  'chave', pg_temp.id(803), 'por_que', 'sem_tempo'))), '409 caso_nao_esta_com_voce', 'M10: só quem está com o caso passa');
select is(pg_temp.s(pg_temp.eq('equipe_passar', 2, jsonb_build_object('id', pg_temp.id(401), 'versao', 'velha',
  'chave', pg_temp.id(804), 'por_que', 'sem_tempo'))), '409 caso_mudou', 'M11: e com a versão que viu');

-- Texto tirado do ar: a equipe lê o original.
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
values (pg_temp.id(301), pg_temp.id(402), privado.agora(), 'Carlos', 'social', 'Original escondido.');
update public.vaga set observacoes = 'Texto em análise' where id = pg_temp.id(301);
select ok(pg_temp.assumir(1, 402, pg_temp.versao(1, 402), 805) #> '{corpo,conteudo,campos}'
            @> '[{"rotulo":"Observações","texto":"Original escondido."}]', 'M12: o original do texto tirado do ar');

-- Denunciado com a conta excluída, e parte só pela vaga.
update public.usuario set nome = 'Conta excluída', email = null, telefone = null, estado = 'anonimizada', anonimizado_em = privado.agora()
 where id = pg_temp.id(7);
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(405), 'denuncia', pg_temp.id(7), pg_temp.id(4), 'outro', 'Relato de exemplo sobre conta excluída.', privado.agora());
select is(pg_temp.assumir(2, 405, pg_temp.versao(2, 405), 806) #> '{corpo,denunciado}',
  '{"nome":null,"papel":"profissional","conta_estado":"anonimizada","publicada_por":null}'::jsonb, 'M13: conta excluída, sem nome');
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(404), 'denuncia', pg_temp.id(6), pg_temp.id(4), 'outro', 'Relato de exemplo ligado à vaga.', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (pg_temp.id(404), 'nenhum', pg_temp.id(301));
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(101), 'operador');
select ok(privado.equipe_e_parte(pg_temp.id(404), pg_temp.id(3)) and not privado.equipe_e_parte(pg_temp.id(404), pg_temp.id(2)),
  'M14: quem é da casa da vaga é parte, mesmo sem a casa no registro');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(3);

-- Quem publicou a vaga é parte, mesmo fora da casa: pela vaga da denúncia (404), do turno (401) e da chamada (407).
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, expira_em, chave)
values (pg_temp.id(304), pg_temp.id(301), pg_temp.id(204), pg_temp.id(101), pg_temp.id(5), privado.agora() + interval '1 day', gen_random_uuid());
insert into public.ocorrencia (id, tipo, chamada_id, usuario_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(407), 'denuncia', pg_temp.id(304), pg_temp.id(6), pg_temp.id(4), 'outro', 'Relato de exemplo ligado à chamada.', privado.agora());
select ok(not privado.equipe_e_parte(pg_temp.id(401), pg_temp.id(3)) and not privado.equipe_e_parte(pg_temp.id(407), pg_temp.id(3)),
  'M14a: sem ser da casa nem ter publicado, não é parte');
update public.vaga set publicado_por = pg_temp.id(3) where id = pg_temp.id(301);
select ok(privado.equipe_e_parte(pg_temp.id(404), pg_temp.id(3)), 'M14b: quem publicou a vaga da denúncia é parte');
select ok(privado.equipe_e_parte(pg_temp.id(401), pg_temp.id(3)), 'M14c: quem publicou a vaga do turno é parte');
select ok(privado.equipe_e_parte(pg_temp.id(407), pg_temp.id(3)), 'M14d: quem publicou a vaga da chamada é parte');
select is(pg_temp.entrar(3), '200', 'M14e: entra');
select is(pg_temp.s(pg_temp.eq('equipe_caso_abrir', 3, jsonb_build_object('id', pg_temp.id(401)))), '404 nao_encontrado',
  'M14f: e o caso não existe para ela');
update public.vaga set publicado_por = pg_temp.id(5) where id = pg_temp.id(301);
update public.chamada set criada_por = pg_temp.id(3) where id = pg_temp.id(304);
select ok(privado.equipe_e_parte(pg_temp.id(407), pg_temp.id(3)) and not privado.equipe_e_parte(pg_temp.id(401), pg_temp.id(3)),
  'M14g: quem enviou a chamada é parte, mesmo fora da casa');
update public.chamada set criada_por = pg_temp.id(5) where id = pg_temp.id(304);
select ok(not privado.equipe_e_parte(pg_temp.id(407), pg_temp.id(3)), 'M14h: sem ter enviado nem publicado, não é');

-- Contestação: quem suspendeu não decide.
select privado.operacao_suspender_conta(pg_temp.id(6), 'Motivo de prova da suspensão', pg_temp.id(1));
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(406), 'contestacao', pg_temp.id(6), pg_temp.id(6), 'Contestação de suspensão', 'Texto de contestação de exemplo.',
        privado.agora() + interval '1 second');
select is((select (c ->> 'decidido_por_mim') || ' ' || (c ->> 'posso_assumir') || ' ' || (c ->> 'tipo')
             from jsonb_array_elements(pg_temp.eq('equipe_fila', 1) #> '{corpo,casos}') c where c ->> 'id' = pg_temp.id(406)::text),
  'true false contestacao', 'M15: quem suspendeu vê a contestação, sem poder assumir');
select is(pg_temp.s(pg_temp.assumir(1, 406, pg_temp.versao(1, 406), 807)), '409 suspensao_decidida_por_voce', 'M16: e é recusado');
select is(pg_temp.assumir(2, 406, pg_temp.versao(2, 406), 808)
            #>> '{corpo,contestacao,texto}', 'Texto de contestação de exemplo.', 'M17: outra pessoa assume e lê');
select is((pg_temp.eq('equipe_caso_abrir', 2, jsonb_build_object('id', pg_temp.id(406))) -> 'corpo')
            - '{criada_em,versao,volta_para_a_fila_em,assumido_em,feito_por_mim,decidir_ate,id,protocolo_curto,contestacao}'::text[],
  '{"situacao":"comigo","motivo":null,"tipo":"contestacao","vencido":false,"prazo_por_lei_horas":null,"com_voce":true,"assumido_por":"Bruno","posso_assumir":false,"ultima_hora":false,"decidido_por_mim":false,"caminho":"contestacao","relato":null,"conteudo":null,"denunciado":null,"tem_foto":false,"falta_parada":false,"houve_medida":false}'::jsonb,
  'M18: o caso de contestação não leva relato, conteúdo nem denunciado');
select is(pg_temp.s(pg_temp.eq('equipe_mostrar_quem_denunciou', 2, jsonb_build_object('id', pg_temp.id(406), 'motivo', 'outro'))),
  '422 campo_invalido:id', 'M19: contestação não tem quem denunciou');

-- Contestação fechada pela reativação: quem reativou aparece, e sabe que foi ela.
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(2)) on conflict do nothing;
select privado.operacao_reativar_conta(pg_temp.id(6), 'Motivo de prova da reativação', pg_temp.id(2));
select is((pg_temp.eq('equipe_caso_abrir', 2, jsonb_build_object('id', pg_temp.id(406))) -> 'corpo') - '{id,protocolo_curto,encerrado_em}'::text[],
  '{"situacao":"encerrado","encerrado_por":"Bruno","encerrado_por_mim":true}'::jsonb, 'M19a: quem reativou vê que encerrou');
select is((pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(406))) -> 'corpo') - '{id,protocolo_curto,encerrado_em}'::text[],
  '{"situacao":"encerrado","encerrado_por":"Bruno","encerrado_por_mim":false}'::jsonb, 'M19b: os outros veem o nome de quem reativou');

-- Caso encerrado.
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(402);
insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
values ('suporte', pg_temp.id(2), 'Encerramento da denúncia ' || pg_temp.id(402) || ': prova', privado.agora(), privado.agora(), 'ok');
select is((pg_temp.eq('equipe_caso_abrir', 1, jsonb_build_object('id', pg_temp.id(402))) -> 'corpo') - '{id,protocolo_curto,encerrado_em}'::text[],
  '{"situacao":"encerrado","encerrado_por":"Bruno","encerrado_por_mim":false}'::jsonb, 'M20: caso encerrado diz só quem e quando');
select is(pg_temp.s(pg_temp.assumir(1, 402, 'qualquer', 809)), '409 caso_encerrado', 'M21: e não se assume');

-- Quem deixa de poder ficar na lista perde o acesso na chamada seguinte.
insert into public.entrada_demonstracao (email, aceita) values ('p2@t1013.invalid', true);
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'M22: conta que vira de demonstração sai');
delete from public.entrada_demonstracao where email = 'p2@t1013.invalid';
update public.usuario set estado = 'suspensa' where id = pg_temp.id(2);
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'M23: conta suspensa sai');
update public.usuario set estado = 'ativa' where id = pg_temp.id(2);
select throws_like($$ truncate privado.equipe_registro $$, '%não muda nem se apaga%', 'M24: o registro não se esvazia');
select pg_temp.agora('2026-12-29 12:00:00+00');

-- ── I. O registro de abertura ─────────────────────────────────────────────────
select is((select string_agg(distinct acao, ',' order by acao) from privado.equipe_registro where id > (select id from registro_antes)),
          'abrir,assumir,mostrar_quem_denunciou',
  'I1: cada entrega fica registrada');
select throws_like($$ delete from privado.equipe_registro $$, '%não muda nem se apaga%', 'I2: não se apaga');
select throws_like($$ update privado.equipe_registro set quem = 'outro' $$, '%não muda nem se apaga%', 'I3: nem se muda');
update public.usuario set nome = 'Conta excluída', email = null, telefone = null, estado = 'anonimizada', anonimizado_em = privado.agora()
 where id = pg_temp.id(1);
select is((select distinct quem from privado.equipe_registro where usuario_id = pg_temp.id(1)), 'Ana Teste', 'I4: continua dizendo quem foi');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 1)), '404 fora', 'I5: conta excluída deixa de valer na chamada seguinte');
select ok(not exists (select 1 from privado.equipe_registro r where to_jsonb(r)::text like '%Relato%'), 'I6: o registro não leva relato');

-- ── J. Nada de dado de contato nas respostas ──────────────────────────────────
select ok(not exists (select 1 from respostas where r ~ '@t1013|\+5561999|99999999999900|1990-02-03|Quadra Inventada'),
  'J1: nenhuma resposta leva e-mail, telefone, documento, nascimento ou endereço');

-- ── K. Tirar da lista ─────────────────────────────────────────────────────────
select is(pg_temp.entrar(3), '200', 'K0: a terceira entra de novo');
select pg_temp.assumir(3, 401, pg_temp.eq('equipe_caso_abrir', 3, jsonb_build_object('id', pg_temp.id(401))) #>> '{corpo,versao}', 701);
select is(privado.equipe_tirar(pg_temp.id(3), pg_temp.id(9), 'saiu do time') ->> 'casos_devolvidos', '1', 'K1: o caso volta para a fila');
select ok((select com is null from privado.equipe_caso where ocorrencia_id = pg_temp.id(401)), 'K2: ninguém com o caso');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 3)), '404 fora', 'K3: a chamada seguinte é a de quem está fora');
select ok((select saiu_em is not null from privado.equipe_area where usuario_id = pg_temp.id(3)), 'K4: a linha fica, com a saída');

-- ── P. A porta confere o que o PostgREST conferiria ───────────────────────────
select is(pg_temp.entrar(2), '200', 'P0: entra');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '200', 'P1: dentro');
delete from auth.sessions where id = pg_temp.sessao(2);
select is((select string_agg(distinct pg_temp.s(pg_temp.eq(f, 2, c)), '; ')
             from (values ('equipe_entrada', '{}'::jsonb), ('equipe_pedir_codigo', '{}'), ('equipe_confirmar_codigo', '{"codigo":"000000"}'),
                          ('equipe_aceitar_termo', '{"termo_versao":"2026-12-26"}'), ('equipe_sair', '{}'), ('equipe_fila', '{}'),
                          ('equipe_caso_abrir', '{"id":"e1013000-0000-4000-8000-000000000401"}'), ('equipe_assumir', '{}'),
                          ('equipe_passar', '{}'), ('equipe_mostrar_quem_denunciou', '{}')) t (f, c)),
  '404 fora', 'P2: quem saiu da conta, ou trocou a senha noutro aparelho, está fora na chamada seguinte, em toda rota');
insert into auth.sessions (id, user_id, created_at, updated_at, not_after)
values (pg_temp.sessao(2), pg_temp.id(2), now(), now(), privado.agora() - interval '1 minute');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'P3: sessão vencida no Auth');
update auth.sessions set not_after = null where id = pg_temp.sessao(2);
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '200', 'P4: com a sessão aberta, a entrada continua valendo');
update auth.sessions set user_id = pg_temp.id(1) where id = pg_temp.sessao(2);
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'P5: a sessão é de outra conta');
update auth.sessions set user_id = pg_temp.id(2) where id = pg_temp.sessao(2);
insert into privado.contas_senha_pendente (usuario_id, motivo) values (pg_temp.id(2), 'recuperacao');
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'P6: quem deve a senha está fora');
delete from privado.contas_senha_pendente where usuario_id = pg_temp.id(2);
delete from privado.sessoes_verificadas where session_id = pg_temp.sessao(2);
select is(pg_temp.s(pg_temp.eq('equipe_fila', 2)), '404 fora', 'P7: aparelho não confirmado');

-- ── N. As restrições valem também para quem escreve direto na tabela ──────────
select throws_ok($$ insert into privado.equipe_area (usuario_id, quem, posto_por, motivo_entrada) values (pg_temp.id(6), 'x', pg_temp.id(9), 'a') $$,
  '23514', null, 'N1: entrada sem motivo de verdade');
select throws_ok($$ update privado.equipe_area set saiu_em = privado.agora(), tirado_por = pg_temp.id(9), motivo_saida = 'a' where saiu_em is null $$,
  '23514', null, 'N2: saída sem motivo de verdade');
select throws_ok($$ update privado.equipe_area set saiu_em = privado.agora() where saiu_em is null $$,
  '23514', null, 'N3: saída sem quem tirou');
select throws_ok($$ insert into privado.equipe_area (usuario_id, quem, posto_por, motivo_entrada)
  select usuario_id, quem, posto_por, 'de novo' from privado.equipe_area where saiu_em is null limit 1 $$,
  '23505', null, 'N4: uma conta não fica duas vezes na lista');
select throws_ok($$ insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.id(401), pg_temp.id(1), 'preguica') $$,
  '23514', null, 'N5: passagem só pelos motivos da tela');
select throws_ok($$ insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que, texto) values (pg_temp.id(401), pg_temp.id(1), 'outro', repeat('a', 501)) $$,
  '23514', null, 'N6: texto da passagem até 500');
select throws_ok($$ insert into privado.equipe_registro (usuario_id, quem, ocorrencia_id, acao) values (pg_temp.id(1), 'x', pg_temp.id(401), 'apagar') $$,
  '23514', null, 'N7: registro só das ações que existem');
select throws_ok($$ update privado.equipe_caso set assumido_em = null, parado_desde = null where com is not null $$,
  '23514', null, 'N8: com quem está, desde quando');

-- ── L. Rotina e permissões ────────────────────────────────────────────────────
select ok(pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure) like '%equipe_apagar_vencidos%',
  'L1: a rotina diária apaga o que venceu');
select pg_temp.agora('2031-12-29 11:00:00+00');
select privado.equipe_apagar_vencidos(500);
select ok(exists (select 1 from privado.equipe_area where usuario_id = pg_temp.id(3)), 'L1a: antes de 5 anos da saída, a linha fica');
select pg_temp.agora('2032-01-01 00:00:00+00');
create temp table apagados as select privado.equipe_apagar_vencidos(
  500 + greatest(
    (select count(*)::int from privado.equipe_registro where id <= (select id from registro_antes)),
    (select count(*)::int from privado.equipe_area where usuario_id not in (pg_temp.id(1), pg_temp.id(2), pg_temp.id(3)))
  )
) as n;
select ok((select n from apagados) > 0
          and not exists (select 1 from privado.equipe_registro where id > (select id from registro_antes)),
  'L2: passados 5 anos, o registro sai');
select ok(not exists (select 1 from privado.equipe_area where usuario_id = pg_temp.id(3))
          and (select count(*) from privado.equipe_area
                where usuario_id in (pg_temp.id(1), pg_temp.id(2), pg_temp.id(3)) and saiu_em is null) = 2,
  'L2a: passados 5 anos da saída, a linha sai com o nome; quem está na lista fica');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'privado' and p.proname like 'equipe\_%'
              and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute')
                   or has_function_privilege('service_role', p.oid, 'execute'))), 0, 'L3: nenhum cliente executa as funções da área');

select * from finish();
rollback;
