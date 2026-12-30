-- 980_exportacao_lista_do_que_entra.sql
--
-- O arquivo de "Exportar meus dados" lista só o que entra, e avisa que não é completo (20261224290000, contrato 0.2.140).
-- Duas contas iguais em tudo (11 e 12), uma casa (2), duas pessoas que denunciam (13 e 14) e a equipe (1). Só a 11 é denunciada.
--   A  com e sem denúncia, o arquivo é o mesmo      B  o aviso, igual para todos
--   C  a lista do que entra, tipo por tipo          D  as decisões sobre a vaga, o texto e a foto
--   E  o caso que não é listado                     F  o motivo da suspensão
--   I  a foto que volta ou é retirada               J  a mesma conta, com e sem denúncia aberta
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-980';
select plan(89);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.erro(conta int, sql text) returns text language plpgsql as $$
declare msg text;
begin
  if conta is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
  end if;
  begin
    execute sql;
    msg := 'sem erro';
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    msg := (msg::jsonb ->> 'code') || ' ' || coalesce(msg::jsonb ->> 'details', '-');
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return msg;
end $$;
create function pg_temp.denunciar(quem int, tipo text, alvo int, midia int default null) returns text language sql as $$
  select pg_temp.erro(quem, format($q$ select public.denunciar(alvo_tipo => %L, alvo_id => %L, motivo => 'outro', relato => 'Relato sintético 980', chave => gen_random_uuid(), midia_id => %L) $q$,
    tipo, pg_temp.id(alvo), case when midia is null then null else pg_temp.id(midia) end)) $$;
create function pg_temp.arquivo(n int) returns jsonb language sql as $$ select privado.meus_dados(pg_temp.id(n)) $$;
-- O arquivo de quem quer que seja, sem o que muda de uma conta para a outra.
create function pg_temp.sem_identidade(n int) returns text language sql as $$
  select replace(replace(replace((pg_temp.arquivo(n))::text, pg_temp.id(n)::text, 'CONTA'), pg_temp.id(100 + n)::text, 'PERFIL'), 'c980-' || n || '@', 'EMAIL@') $$;

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta,
       case when n in (11, 12) then 'Pessoa Sintética' else 'Pessoa Sintética ' || n end,
       'c980-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2026-12-01 12:00:00+00'
  from unnest(array[1, 2, 11, 12, 13, 14]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 980', '98000000000121', 'food_service', 'Rua Sintética 980', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(2), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-14 21:00:00+00', '2027-01-15 02:00:00+00',
       'Rua Sintética 980', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(2), '2027-01-10 12:00:00+00', 'publicada'
  from unnest(array[31, 32]) n;

-- ── A. Com e sem denúncia ──────────────────────────────────────────────────────
select is(pg_temp.sem_identidade(11), pg_temp.sem_identidade(12), 'A0 partida: as duas contas têm o mesmo arquivo');
create temp table casa_antes as select pg_temp.arquivo(2)::text as j;
select is(pg_temp.denunciar(2, 'profissional', 111), 'sem erro', 'A1 a casa denuncia a pessoa 11');
select is(pg_temp.denunciar(13, 'estabelecimento', 21), 'sem erro', 'A2 a pessoa 13 denuncia a casa');
select is((select count(*)::int from public.ocorrencia where tipo = 'denuncia' and (usuario_id = pg_temp.id(11) or estabelecimento_id = pg_temp.id(21))), 2, 'A3 as duas denúncias existem');
select is(pg_temp.sem_identidade(11), pg_temp.sem_identidade(12), 'A4 denúncia aberta: o arquivo da pessoa 11 continua igual ao da 12');
select is(jsonb_array_length(pg_temp.arquivo(2) -> 'ocorrencias'), 1, 'A5 a casa vê a denúncia que ela abriu, e só ela');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'analisada' where tipo = 'denuncia' and usuario_id = pg_temp.id(11);
select is(pg_temp.sem_identidade(11), pg_temp.sem_identidade(12), 'A6 denúncia encerrada: também');
insert into public.ocorrencia (tipo, usuario_id, autor_id, motivo) values
  ('suporte', pg_temp.id(11), pg_temp.id(2), 'Conduta da pessoa 11'), ('revisao_despacho', pg_temp.id(11), pg_temp.id(2), 'Texto de outra pessoa'),
  ('contestacao', pg_temp.id(11), pg_temp.id(2), 'Texto de outra pessoa'), ('suporte', pg_temp.id(11), pg_temp.id(1), 'Encerramento da denúncia sintética');
select is(pg_temp.sem_identidade(11), pg_temp.sem_identidade(12), 'A7 suporte, revisão e contestação de outra pessoa sobre a 11: também');

-- ── B. O aviso ─────────────────────────────────────────────────────────────────
select is(array(select distinct pg_temp.arquivo(n) ->> 'aviso' from unnest(array[1, 2, 11, 12, 13, 14]) n),
  array['Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.'],
  'B1 a frase é a do Jurídico, igual para quem denunciou, para quem foi denunciado e para os outros');
select is((select count(*)::int from public.usuario u where privado.meus_dados(u.id) ->> 'aviso' is null), 0, 'B2 nenhuma conta do banco fica sem ela');
select is((select count(*)::int from public.usuario u, jsonb_array_elements(privado.meus_dados(u.id) -> 'ocorrencias') o where o ->> 'papel' = 'alvo' and o ->> 'tipo' not in ('suspensao', 'cancelamento')), 0,
  'B3 em nenhuma conta do banco aparece outro tipo com papel alvo');
select is(privado.meus_dados(pg_temp.id(999)), null, 'B4 conta que não existe continua sem arquivo');

-- ── C. A lista do que entra ────────────────────────────────────────────────────
insert into public.ocorrencia (id, tipo, origem, usuario_id, autor_id, motivo, relato, criada_em)
select pg_temp.id(500 + n::int), t::public.tipo_ocorrencia, case t when 'suporte' then 'app' end, null, pg_temp.id(12), 'Motivo próprio ' || t, null, '2027-01-10 12:00:00+00'::timestamptz + n * interval '1 minute'
  from unnest(array['contestacao', 'suporte', 'denuncia', 'revisao_despacho', 'cancelamento']) with ordinality x (t, n);
insert into public.ocorrencia (id, tipo, usuario_id, autor_id, motivo) values
  (pg_temp.id(511), 'suspensao',    pg_temp.id(12), pg_temp.id(1), 'Uso de linguagem ofensiva no turno'),
  (pg_temp.id(512), 'cancelamento', pg_temp.id(12), pg_temp.id(2), 'Texto da casa');
create temp table c as select o.value as o from jsonb_array_elements(pg_temp.arquivo(12) -> 'ocorrencias') o;
select is((select string_agg(o ->> 'tipo', ',' order by o ->> 'tipo') from c where o ->> 'papel' = 'autor'), 'cancelamento,contestacao,denuncia,revisao_despacho,suporte', 'C1 os cinco tipos que a própria pessoa abriu entram');
select is((select count(*)::int from c where o ->> 'papel' = 'autor' and o ->> 'motivo' = 'Motivo próprio ' || (o ->> 'tipo')), 5, 'C2 com o texto que ela escreveu');
select is((select string_agg(o ->> 'tipo', ',' order by o ->> 'tipo') from c where o ->> 'papel' = 'alvo'), 'cancelamento,suspensao', 'C3 de quem é alvo, só cancelamento e suspensão');
select is((select o ->> 'motivo' from c where o ->> 'id' = pg_temp.id(511)::text), 'Uso de linguagem ofensiva no turno', 'C4 a suspensão vem com o motivo');
select is((select o -> 'motivo' from c where o ->> 'id' = pg_temp.id(512)::text), 'null'::jsonb, 'C5 o cancelamento de outra pessoa vem sem o texto dela');
select is((select string_agg(distinct k, ',' order by k) from c, jsonb_object_keys(o) k), 'criada_em,id,motivo,papel,resolvido_em,tipo', 'C6 a forma de cada item não mudou');

-- ── D. As decisões sobre o conteúdo ────────────────────────────────────────────
select is(pg_temp.arquivo(2) -> 'decisoes', '[]'::jsonb, 'D0 sem decisão, a lista vem vazia');
-- 02:30 em UTC é o dia anterior em Brasília.
select set_config('frila.agora', '2027-01-12 02:30:00+00', true);
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)) on conflict do nothing;
create temp table oculta as select (privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Denúncia de termo ofensivo', pg_temp.id(1)) ->> 'ocorrencia_id')::uuid as oc;
select is(pg_temp.arquivo(2) -> 'decisoes', '[]'::jsonb, 'D0b retirada sem classificação fica fora do arquivo');
select privado.operacao_gravar_regra((select oc from oculta), 'termos', pg_temp.id(1));
select is(pg_temp.arquivo(2) -> 'decisoes', '["Conteúdo retirado em 11/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar."]'::jsonb, 'D1 a vaga retirada, com o dia de Brasília');
select set_config('frila.agora', '2027-01-13 15:00:00+00', true);
select isnt(privado.operacao_moderar_conteudo(pg_temp.id(31), 'reexibir', 'Denúncia improcedente', pg_temp.id(1)), null, 'D2 a equipe devolve a vaga');
create temp table texto as select (privado.operacao_moderar_texto(pg_temp.id(32), 'ocultar', 'Texto ofensivo', pg_temp.id(1)) ->> 'ocorrencia_id')::uuid as oc;
select isnt((select oc from texto), null, 'D3 e tira o texto de outra');
select privado.operacao_gravar_regra((select oc from texto), 'termos', pg_temp.id(1));
select is(pg_temp.arquivo(2) -> 'decisoes', '["Conteúdo retirado em 11/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar.",
  "Conteúdo retirado em 13/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar.", "Conteúdo voltou a aparecer em 13/01/2027."]'::jsonb, 'D4 as três decisões, da mais antiga à mais nova');
select ok((pg_temp.arquivo(2) -> 'decisoes')::text !~* 'den[uú]ncia|improcedente|ofensivo' and (pg_temp.arquivo(2) -> 'decisoes')::text !~ '[0-9a-f]{8}-', 'D5 sem o texto da equipe e sem número nenhum');
-- Quem decidiu exclui a própria conta, e a rotina dos 15 dias apaga o texto que ele escreveu.
select set_config('privado.retencao', 'on', true);
update public.ocorrencia set motivo = '[removido por exclusão de conta]' where autor_id = pg_temp.id(1) and tipo = 'suporte';
select is(jsonb_array_length(pg_temp.arquivo(2) -> 'decisoes'), 3, 'D5b sem o texto de quem decidiu, as três decisões continuam no arquivo');
select set_config('privado.retencao', 'off', true);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
select pg_temp.id(600 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'sintetico/980-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada', privado.agora(), privado.agora() from unnest(array[11, 12]) n;
select is(pg_temp.denunciar(13, 'profissional', 111, 611), 'sem erro', 'D6 uma pessoa denuncia a foto');
select is(pg_temp.arquivo(11) -> 'decisoes', '[]'::jsonb, 'D7 a foto segue no ar, e o arquivo não diz nada');
select set_config('frila.agora', '2027-01-15 15:00:00+00', true);
select is(pg_temp.denunciar(14, 'profissional', 111, 611), 'sem erro', 'D8 a segunda pessoa denuncia, e a foto sai do ar');
select is((select estado from privado.midia where id = pg_temp.id(611)), 'ocultada', 'D9 partida: a foto está fora do ar');
select is(pg_temp.arquivo(11) -> 'decisoes', '[]'::jsonb, 'D9b e o arquivo não diz nada');
select set_config('frila.agora', '2027-01-20 15:00:00+00', true);
select is(pg_temp.denunciar(2, 'profissional', 111, 611), 'sem erro', 'D10 uma terceira denuncia depois');
select is(pg_temp.arquivo(11) -> 'decisoes', '[]'::jsonb, 'D11 nem assim');
select is(pg_temp.arquivo(2) -> 'decisoes', '["Conteúdo retirado em 11/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta).",
  "Conteúdo retirado em 13/01/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar.", "Conteúdo voltou a aparecer em 13/01/2027."]'::jsonb, 'D12 o prazo de contestar a primeira retirada acabou em 18/01, e a frase sai sem ele; o da segunda vai até hoje, 20/01');
select set_config('frila.agora', '2027-01-21 15:00:00+00', true);
select ok(not (pg_temp.arquivo(2) -> 'decisoes')::text ~ 'contestar', 'D13 no dia seguinte, a segunda também');

-- ── E. O caso que não é listado ────────────────────────────────────────────────
-- A retirada só entra no arquivo depois de classificada (20261224321000).
update privado.midia set estado = 'recusada' where id = pg_temp.id(611);
select privado.operacao_classificar_retirada((select retirada_id from privado.decisao_da_foto where midia_id = pg_temp.id(611) and situacao = 'retirado'), 'termos', pg_temp.id(1));
select is(jsonb_array_length(pg_temp.arquivo(11) -> 'decisoes'), 1, 'E0 partida: a foto foi retirada');
select is(privado.operacao_tirar_do_arquivo((select oc from oculta), pg_temp.id(1)) and privado.operacao_tirar_do_arquivo(pg_temp.id(511), pg_temp.id(1))
  and privado.operacao_tirar_do_arquivo((select id from public.ocorrencia where midia_id = pg_temp.id(611) and autor_id = pg_temp.id(13)), pg_temp.id(1)), true, 'E1 a equipe tira do arquivo uma vaga, uma suspensão e uma foto');
select ok(not (pg_temp.arquivo(2) -> 'decisoes')::text ~ '11/01/2027' and not (pg_temp.arquivo(2) -> 'decisoes')::text ~ 'voltou' and jsonb_array_length(pg_temp.arquivo(2) -> 'decisoes') = 1, 'E2 a retirada marcada some, com a volta dela, e a outra fica');
select ok(pg_temp.arquivo(11) -> 'decisoes' = '[]' and not exists (select 1 from jsonb_array_elements(pg_temp.arquivo(12) -> 'ocorrencias') o where o ->> 'tipo' = 'suspensao'), 'E3 a foto e a suspensão também');
select ok(not has_function_privilege('authenticated', 'privado.operacao_tirar_do_arquivo(uuid,uuid)', 'execute')
  and not has_table_privilege('service_role', 'privado.ocorrencia_fora_do_arquivo', 'select')
  and not has_function_privilege('service_role', 'privado.meus_dados_colecoes(uuid)', 'execute'), 'E4 ninguém do app marca, ninguém lê a lista, e as coleções não são exportação');

-- ── F. O motivo da suspensão ───────────────────────────────────────────────────
select is(pg_temp.erro(null, format('select privado.suspender(%L, %L, %L)', pg_temp.id(14), 'DENÚNCIA confirmada', pg_temp.id(1)))
  || ', ' || pg_temp.erro(null, format('select privado.suspender(%L, %L, %L)', pg_temp.id(14), 'foi denunciado pela casa', pg_temp.id(1))), 'campo_invalido motivo_cita_denuncia, campo_invalido motivo_cita_denuncia', 'F1 a suspensão que cita denúncia é recusada, e o erro diz por quê');
select is((select estado::text from public.usuario where id = pg_temp.id(14)), 'ativa', 'F2 e a conta não muda');
select is(pg_temp.erro(null, format('select privado.suspender(%L, %L, %L)', pg_temp.id(14), 'Agressão verbal no turno', pg_temp.id(1))), 'sem erro', 'F3 a que diz a regra descumprida passa');
alter table public.ocorrencia disable trigger ocorrencia_motivo_da_suspensao;
insert into public.ocorrencia (tipo, usuario_id, autor_id, motivo) values ('suspensao', pg_temp.id(13), pg_temp.id(1), 'Denúncia antiga');
alter table public.ocorrencia enable trigger ocorrencia_motivo_da_suspensao;
select is((select o -> 'motivo' from jsonb_array_elements(pg_temp.arquivo(13) -> 'ocorrencias') o where o ->> 'tipo' = 'suspensao'), to_jsonb('Suspensão de conta pela Equipe Frila'::text), 'F4 a que já estava gravada sai com a frase que o app já usa');
update public.usuario set estado = 'suspensa' where id = pg_temp.id(13);
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(13), 'role', 'authenticated')::text, true);
select is(public.situacao_da_conta() -> 'suspensao' ->> 'motivo', 'Suspensão de conta pela Equipe Frila', 'F5 e a pessoa lê a mesma frase no app');
select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(14), 'role', 'authenticated')::text, true);
select is(public.situacao_da_conta() -> 'suspensao' ->> 'motivo', 'Agressão verbal no turno', 'F6 o motivo que diz a regra continua inteiro');
select set_config('request.jwt.claims', '', true);
select ok(jsonb_array_length(pg_temp.arquivo(1) -> 'ocorrencias') = 0 and pg_temp.arquivo(1)::text !~* 'agressão verbal|ofensivo|encerramento', 'F7 quem opera pela equipe não recebe o que escreveu sobre outras pessoas');

-- ── G. A regra que a equipe aplicou ────────────────────────────────────────────
-- As decisões da casa que sobraram: o texto da vaga 32, retirado em 13/01, e a vaga 31, que voltou no mesmo dia.
create temp table texto32 as select id from public.ocorrencia where tipo = 'suporte' and resultado like 'Texto livre da vaga ocultado%' and usuario_id = pg_temp.id(2);
select is((select count(*)::int from texto32), 1, 'G0 partida: uma retirada de texto');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', (select id from texto32), 'contato', pg_temp.id(1))), 'so_por_correcao regra', 'G1 já classificada como seção 8: gravar não troca');
select privado.operacao_corrigir_classificacao((select id from texto32), 'contato', 'Engano na leitura, caso sintético', pg_temp.id(1));
select is(pg_temp.arquivo(2) -> 'decisoes' -> 0, to_jsonb('Conteúdo retirado em 13/01/2027, porque as Regras da Comunidade proíbem inserir dados de contato direto em textos livres.'::text), 'G2 e o arquivo diz essa regra');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', (select id from texto32), 'conteudo_intimo', pg_temp.id(1))), 'so_por_correcao regra', 'G3 gravar de novo não troca a classificação');
select privado.operacao_corrigir_classificacao((select id from texto32), 'conteudo_intimo', 'Engano na leitura, caso sintético', pg_temp.id(1));
select is(pg_temp.arquivo(2) -> 'decisoes' -> 0, to_jsonb('Conteúdo retirado em 13/01/2027, porque as Regras da Comunidade proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização.'::text), 'G4 com a frase do Jurídico');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', (select id from texto32), 'risco_seguranca', pg_temp.id(1))), 'campo_invalido regra', 'G5 motivo de denúncia não é regra');
-- A operação barra antes; a tabela também, para quem escrever nela sem passar pela operação.
select throws_ok(format('insert into privado.regra_da_decisao (ocorrencia_id, regra, gravada_por) values (%L, %L, %L)', pg_temp.id(511), 'risco_seguranca', pg_temp.id(1)), '23514',
  'new row for relation "regra_da_decisao" violates check constraint "regra_da_decisao_conhecida"', 'G5b regra_da_decisao_conhecida: a tabela só aceita as regras conhecidas');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', pg_temp.id(511), 'ofensa', pg_temp.id(1))), 'nao_encontrado ocorrencia_id', 'G6 suspensão não recebe regra de conteúdo');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', (select id from public.ocorrencia where resultado like 'Vaga reexibida%' and usuario_id = pg_temp.id(2)), 'ofensa', pg_temp.id(1))), 'nao_encontrado ocorrencia_id', 'G6b nem a decisão de devolver');
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', (select id from texto32), 'ofensa', pg_temp.id(2))), 'campo_invalido operador_id', 'G7 quem publicou não escolhe a regra');
select is((select count(*)::int from unnest(array['conteudo_intimo', 'ofensa', 'discriminacao', 'violencia', 'contato', 'golpe', 'dado_de_terceiro']) k where privado.regra_da_comunidade(k) like 'proíbem %' and privado.regra_da_comunidade(k) !~* 'den[uú]nci'), 7,
  'G8 as sete regras completam a frase, e nenhuma fala de denúncia');

-- ── I. A foto que volta ou é retirada ──────────────────────────────────────────
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(614), pg_temp.id(14), 'profissional', 'foto_perfil', 'sintetico/980-614.jpg', 'image/jpeg', 1000, 'em_analise');
create function pg_temp.foto(em text, novo text) returns jsonb language plpgsql as $$ begin
  perform set_config('frila.agora', em || ' 15:00:00+00', true);
  update privado.midia set estado = novo, atualizado_em = privado.agora() where id = pg_temp.id(614);
  return pg_temp.arquivo(14) -> 'decisoes';
end $$;
select is(pg_temp.foto('2027-02-01', 'aprovada'), '[]'::jsonb, 'I1 a foto aprovada na conferência não é decisão sobre o conteúdo');
select is(pg_temp.foto('2027-02-02', 'ocultada'), '[]'::jsonb, 'I2 escondida: o arquivo não diz');
select is(pg_temp.foto('2027-02-03', 'aprovada'), '[]'::jsonb, 'I3 devolvida sem ter sido retirada: também não');
select is(pg_temp.foto('2027-02-04', 'ocultada'), '[]'::jsonb, 'I4 escondida de novo');
select is(pg_temp.foto('2027-02-05', 'recusada'), '[]'::jsonb, 'I5 recusada: retirada, e fora do arquivo até alguém classificar');
select privado.operacao_classificar_retirada((select retirada_id from privado.decisao_da_foto where midia_id = pg_temp.id(614) and situacao = 'retirado'), 'termos', pg_temp.id(1));
select is(pg_temp.arquivo(14) -> 'decisoes', '["Conteúdo retirado em 05/02/2027, com base na seção 8 dos Termos de Uso (regras de conduta). Você pode contestar."]'::jsonb, 'I5b classificada como seção 8: sai no dia dela');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, midia_id) values (pg_temp.id(701), 'denuncia', pg_temp.id(2), pg_temp.id(14), 'assedio', pg_temp.id(614));
select is(pg_temp.erro(null, format('select privado.operacao_gravar_regra(%L, %L, %L)', pg_temp.id(701), 'conteudo_intimo', pg_temp.id(1))), 'so_por_correcao regra', 'I6 classificada como seção 8, a denúncia não troca');
select privado.operacao_corrigir_classificacao((select retirada_id from privado.decisao_da_foto where midia_id = pg_temp.id(614) and situacao = 'retirado'), 'conteudo_intimo', 'Engano na leitura, caso sintético', pg_temp.id(1));
select ok((pg_temp.arquivo(14) -> 'decisoes' ->> 0) like 'Conteúdo retirado em 05/02/2027, porque as Regras da Comunidade proíbem nudez%', 'I7 e a pessoa lê essa regra, e não o motivo da denúncia');
select is(jsonb_array_length(pg_temp.foto('2027-02-06', 'em_analise')), 1, 'I7b a pessoa pede nova análise: a retirada continua');
select is(pg_temp.foto('2027-02-07', 'aprovada') -> 1, to_jsonb('Conteúdo voltou a aparecer em 07/02/2027.'::text), 'I7c aprovada depois da retirada: voltou');
select is(jsonb_array_length(pg_temp.foto('2027-02-08', 'ocultada')), 2, 'I7d escondida outra vez: nada muda');
select is(jsonb_array_length(pg_temp.foto('2027-02-09', 'aprovada')), 2, 'I7e e devolvida: também não');
update privado.midia set estado = 'removida' where id = pg_temp.id(614);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado) values (pg_temp.id(615), pg_temp.id(14), 'profissional', 'foto_perfil', 'sintetico/980-615.jpg', 'image/jpeg', 1000, 'aprovada');
update privado.midia set estado = 'ocultada' where id = pg_temp.id(615);
update privado.midia set estado = 'removida' where id = pg_temp.id(615);
select is((select string_agg(situacao, ',' order by id) from privado.decisao_da_foto where midia_id in (pg_temp.id(614), pg_temp.id(615))), 'retirado,voltou', 'I8 só ficam os dias da retirada e da volta, e apagar a própria foto não é decisão');
select throws_ok(format('insert into privado.decisao_da_foto (midia_id, situacao) values (%L, ''escondido'')', pg_temp.id(615)), '23514', 'new row for relation "decisao_da_foto" violates check constraint "decisao_da_foto_situacao"', 'I9 decisao_da_foto_situacao: só há duas situações');

-- ── H. O encaixe da denúncia urgente ───────────────────────────────────────────
select is((select count(*)::int from public.usuario u, privado.decisoes_da_denuncia(u.id)), 0, 'H1 vazio até a decisão da denúncia chegar');
drop function privado.decisoes_da_denuncia(uuid);
create function privado.decisoes_da_denuncia(p_usuario uuid) returns table (referencia uuid, situacao text, em timestamptz, regra text, classificacao text)
language sql stable security definer set search_path to '' as $$
  select x.r, x.s, x.e, x.g, x.g from (values ('98000000-0000-4000-8000-000000000612'::uuid, 'escondido', '2027-01-16 12:00:00+00'::timestamptz, null),
                        ('98000000-0000-4000-8000-000000000613', 'voltou', '2027-01-16 13:00:00+00', null),
                        ('98000000-0000-4000-8000-000000000612', 'retirado', '2027-01-17 12:00:00+00', 'ofensa'),
                        ('98000000-0000-4000-8000-000000000613', 'tipo_novo', '2027-01-18 12:00:00+00', null),
                        ('98000000-0000-4000-8000-000000000617', 'retirado', '2027-01-18 13:00:00+00', 'golpe'),
                        ('98000000-0000-4000-8000-000000000617', 'escondido', '2027-01-19 13:00:00+00', null),
                        ('98000000-0000-4000-8000-000000000617', 'voltou', '2027-01-20 13:00:00+00', null)) x (r, s, e, g)
   where p_usuario = '98000000-0000-4000-8000-000000000012' $$;
revoke all on function privado.decisoes_da_denuncia(uuid) from public, anon, authenticated, service_role;
update privado.midia set estado = 'ocultada' where id = pg_temp.id(612);
-- A foto também tem uma retirada anotada pelo gatilho: a que sai é a do encaixe.
update privado.midia set estado = 'recusada' where id = pg_temp.id(612);
update privado.midia set estado = 'ocultada' where id = pg_temp.id(612);
select is(pg_temp.arquivo(12) -> 'decisoes', '["Conteúdo retirado em 17/01/2027, porque as Regras da Comunidade proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa.",
  "Conteúdo retirado em 18/01/2027, porque as Regras da Comunidade proíbem pedir adiantamentos financeiros, códigos de verificação, senhas de acesso, dados bancários ou divulgar vagas falsas.", "Conteúdo voltou a aparecer em 20/01/2027."]'::jsonb, 'H2 a retirada que o encaixe traz sai na mesma frase, a foto sai uma vez só, e o que foi escondido, voltou sem retirada ou não é conhecido não sai');
select is(pg_temp.arquivo(12) -> 'midias' -> 0 ->> 'estado', 'recusada', 'H2b a foto retirada pelo encaixe sai como recusada');
select ok(not has_function_privilege('service_role', 'privado.decisoes_da_denuncia(uuid)', 'execute') and not has_table_privilege('service_role', 'privado.regra_da_decisao', 'select')
  and not has_function_privilege('authenticated', 'privado.operacao_gravar_regra(uuid,text,uuid)', 'execute'), 'H3 ninguém do app grava nem lê a regra');

-- ── J. A mesma conta, com e sem denúncia aberta ────────────────────────────────
-- Duas pessoas (15 e 16) e quem administra duas casas (3), com foto no ar. O arquivo é tirado antes e depois, no mesmo instante.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética', 'c980-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2026-12-01 12:00:00+00'
  from unnest(array[3, 15, 16, 17, 18]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(22), 'Casa 980 B', '98000000000122', 'food_service', 'Rua Sintética 980', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'),
       (pg_temp.id(23), 'Casa 980 C', '98000000000123', 'food_service', 'Rua Sintética 980', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(3), pg_temp.id(22), 'administrador'), (pg_temp.id(3), pg_temp.id(23), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[15, 16, 17, 18]) n;
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
values (pg_temp.id(715), pg_temp.id(15), null, 'profissional', 'foto_perfil', 'sintetico/980-715.jpg', 'image/jpeg', 1000, 'aprovada', '2027-02-01 12:00:00+00'),
       (pg_temp.id(716), pg_temp.id(16), null, 'profissional', 'foto_perfil', 'sintetico/980-716.jpg', 'image/jpeg', 1000, 'aprovada', '2027-02-01 12:00:00+00'),
       (pg_temp.id(703), pg_temp.id(3), pg_temp.id(22), 'estabelecimento', 'foto_perfil', 'sintetico/980-703.jpg', 'image/jpeg', 1000, 'aprovada', '2027-02-01 12:00:00+00'),
       (pg_temp.id(704), pg_temp.id(3), pg_temp.id(23), 'estabelecimento', 'foto_perfil', 'sintetico/980-704.jpg', 'image/jpeg', 1000, 'aprovada', '2027-02-01 13:00:00+00');
create temp table j_antes as select n, pg_temp.arquivo(n) as j from unnest(array[3, 15]) n;
create function pg_temp.igual(conta int) returns boolean language sql as $$ select pg_temp.arquivo(conta) = (select j from j_antes where n = conta) $$;
select is(pg_temp.denunciar(17, 'profissional', 115, 715) || ', ' || pg_temp.denunciar(17, 'estabelecimento', 22, 703), 'sem erro, sem erro', 'J1 uma denúncia sobre a foto da pessoa e uma sobre a da casa');
select ok(pg_temp.igual(15) and pg_temp.igual(3), 'J2 com uma denúncia aberta, os dois arquivos são idênticos aos de antes');
select is(pg_temp.denunciar(18, 'profissional', 115, 715) || ', ' || pg_temp.denunciar(18, 'estabelecimento', 22, 703), 'sem erro, sem erro', 'J3 chega a segunda de cada');
select is((select string_agg(estado, ',') from privado.midia where id in (pg_temp.id(715), pg_temp.id(703))), 'ocultada,ocultada', 'J4 e as duas fotos saem do ar');
select is(pg_temp.arquivo(15), (select j from j_antes where n = 15), 'J5 o arquivo da pessoa é idêntico ao de antes');
select is(pg_temp.arquivo(3), (select j from j_antes where n = 3), 'J6 e o da casa também');
select ok(pg_temp.arquivo(15)::text !~* 'ocultad|escondid[oa] em|em análise|removido pela' and pg_temp.arquivo(15) -> 'midias' -> 0 ->> 'estado' = 'aprovada', 'J7 a foto sai com o estado da última análise');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'improcedente' where tipo = 'denuncia' and midia_id in (pg_temp.id(715), pg_temp.id(703));
update privado.midia set estado = 'aprovada' where id = pg_temp.id(703);
select ok(pg_temp.igual(3), 'J8 devolvida a foto e encerradas as denúncias, continua idêntico');
-- A pessoa troca a foto com a antiga escondida. A 16 faz a mesma troca sem denúncia nenhuma: a antiga dela sai como removida.
update privado.midia set estado = 'removida' where id = pg_temp.id(716);
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
select pg_temp.id(720 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'sintetico/980-nova-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada', '2027-02-08 12:00:00+00' from unnest(array[15, 16]) n;
select is((select string_agg(m ->> 'estado', ',') from jsonb_array_elements(pg_temp.arquivo(15) -> 'midias') m), 'aprovada', 'J9 a foto nova está no ar, e a antiga saiu da lista na troca');
select is((select jsonb_agg(m - 'id') from jsonb_array_elements(pg_temp.arquivo(15) -> 'midias') m), (select jsonb_agg(m - 'id') from jsonb_array_elements(pg_temp.arquivo(16) -> 'midias') m), 'J10 igual a quem trocou de foto sem denúncia nenhuma');
update privado.midia set estado = 'ocultada' where id = pg_temp.id(735);
select is((select string_agg(m ->> 'estado', ',') from jsonb_array_elements(pg_temp.arquivo(15) -> 'midias') m), 'aprovada', 'J11 com as duas escondidas, também');
insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado) values
  ('suporte', pg_temp.id(3), pg_temp.id(22), pg_temp.id(1), 'Moderação Diretriz 1.2: sintético', '2027-02-08 12:00:00+00', '2027-02-08 12:00:00+00', 'Vaga ocultada em até 24h pela Equipe Frila, sem cancelar os turnos confirmados.'),
  ('suporte', pg_temp.id(3), pg_temp.id(22), pg_temp.id(1), 'Moderação Reexibir (texto): sintético', '2027-02-08 13:00:00+00', '2027-02-08 13:00:00+00', 'Texto livre da vaga reexibido pela Equipe Frila após análise.');
update privado.regra_da_decisao r set regra = 'termos', gravada_por = pg_temp.id(1) from public.ocorrencia o where o.id = r.ocorrencia_id and o.usuario_id = pg_temp.id(3) and o.tipo = 'suporte';
select ok(jsonb_array_length(pg_temp.arquivo(3) -> 'decisoes') = 1 and (pg_temp.arquivo(3) -> 'decisoes')::text ~ 'retirado em 08/02/2027', 'J11b o texto que volta sem ter sido retirado não conta, mesmo com uma vaga retirada antes');
select is(privado.textos_do_arquivo(pg_temp.id(15), pg_temp.arquivo(15)), pg_temp.arquivo(15), 'J12 sem texto fora do ar, o encaixe dos textos não muda nada');

select * from finish();
rollback;
