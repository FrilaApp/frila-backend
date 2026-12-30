-- Na ordem sobre a conta, a equipe lê o texto retirado que ela segura (20261225421000). Ids `10710000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1071';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = false where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(47);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10710000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 3 é da equipe; 10 a 30 são denunciados (perfil 1NN); 31 a 49 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1071.invalid', now(), now(), false, false
  from generate_series(3, 49) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'p' || n || '@t1071.invalid', '+5561999071' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(3, 49) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from generate_series(10, 30) n;

create temp table funcoes as select row_number() over (order by nome) as n, id from public.funcao;
create function pg_temp.servico(prof int, f int, descricao text, inclui text) returns void language sql as $$
  insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + prof), id from funcoes where n = f on conflict do nothing;
  insert into public.profissional_servico (profissional_id, funcao_id, unidade, descricao_pacote, inclui)
  select pg_temp.id(100 + prof), id, 'pacote', descricao, inclui from funcoes where n = f;
$$;

create temp table caso (k text primary key, oc uuid, ordem uuid);
create function pg_temp.denuncia(k text, quem int, alvo int, motivo text default 'outro') returns void language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(100 + alvo);
begin
  perform pg_temp.como(quem);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => 'profissional', alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => 'texto_perfil', parece_menor => 'nao',
    papel => case when motivo in ('conteudo_intimo', 'violencia_mulher') then 'outra_pessoa' end);
  reset role;
  perform pg_temp.como(null);
  insert into caso (k, oc) values (k, (r ->> 'ocorrencia_id')::uuid);
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.ordem(k text) returns uuid language sql as $$ select ordem from caso c where c.k = ordem.k $$;
create function pg_temp.marca_ordem(k text) returns void language sql as
  $$ update caso c set ordem = privado.operacao_marcar_ordem('ocorrencia', c.oc, 'oficio sintetico 1071', null, pg_temp.id(3)) where c.k = marca_ordem.k $$;
create function pg_temp.encerra_ordem(k text) returns void language sql as
  $$ select privado.operacao_encerrar_ordem(pg_temp.ordem(k), pg_temp.id(3)) $$;
create function pg_temp.fecha_denuncias() returns void language sql as
  $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where tipo = 'denuncia' and resolvido_em is null and id in (select oc from caso) $$;
create function pg_temp.copia(k text) returns jsonb language sql as
  $$ select g.dados - 'profissional_id' from privado.guarda_da_apuracao g where g.origem = 'perfil' and g.origem_id = pg_temp.ordem(k) $$;
create function pg_temp.confere(k text) returns text language sql as $$ select privado.guardar_perfil_na_ordem(pg_temp.ordem(k)) $$;
create function pg_temp.marcas(k text) returns jsonb language sql as
  $$ select i.marcas from privado.impressao_do_perfil i where i.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.diz(k text) returns text language sql as
  $$ select privado.operacao_resumo_da_ordem(pg_temp.ordem(k), pg_temp.id(3)) ->> 'copia_do_perfil' $$;
create function pg_temp.apresenta(n int, texto text) returns void language sql as
  $$ update public.profissional set apresentacao = texto where id = pg_temp.id(100 + n) $$;

insert into privado.conta_equipe (usuario_id) values (pg_temp.id(4));
create function pg_temp.recusa(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
create temp table o (k text primary key, id uuid);
create function pg_temp.o(k text) returns uuid language sql as $$ select id from o where o.k = $1 $$;
create function pg_temp.marca(k text, conta int, pecas text[] default array['perfil', 'nome']) returns void language sql as $$
  insert into o select k, privado.operacao_marcar_ordem('conta', pg_temp.id(conta), 'oficio sintetico 1071', null, pg_temp.id(3), pecas) $$;
create function pg_temp.sql_ler(k text, op int default 3, motivo text default 'O oficio pede o texto retirado') returns text language sql as
  $$ select format('select count(*)::text from privado.operacao_ler_retiradas_da_ordem(%L, %L, %L)', pg_temp.o(k), motivo, pg_temp.id(op)) $$;
create function pg_temp.ler(k text, op int default 3) returns text language sql as
  $$ select string_agg(l, E'\n') from privado.operacao_ler_retiradas_da_ordem(pg_temp.o(k), 'O oficio pede o texto retirado', pg_temp.id(op)) l $$;
create function pg_temp.lidas(k text) returns int language sql as $$ select count(*)::int from privado.leitura_do_escondido where ordem_id = pg_temp.o(k) $$;
-- Uma retirada do texto do perfil, gravada direto, ligada ou não a uma denúncia.
create function pg_temp.retirada(n int, perfil int, texto text, decisao text default 'retirar') returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values (pg_temp.id(n), 'texto_perfil', pg_temp.id(100 + perfil), jsonb_build_object('apresentacao', texto), privado.agora(), decisao, 'Motivo sintético',
          privado.agora(), pg_temp.id(3), case when decisao = 'retirar' then 'ofensa' end) $$;

select pg_temp.retirada(301, 12, 'Texto retirado sintético' || chr(8238) || 'fim');
select pg_temp.retirada(302, 13, 'Texto de outra conta');
select pg_temp.retirada(303, 14, 'Texto sem decisão de retirar', 'manter');
select pg_temp.marca('a', 12);

-- ── A. O que a ordem mostra ──────────────────────────────────────────────────
create temp table tela as select pg_temp.ler('a') as t;
select ok((select t like '%Retirada sem protocolo (registro interno ' || pg_temp.id(301) || '), retirado em 11/01/2027.%' from tela), 'A1: sem denúncia, a tela não inventa protocolo');
select is((select registro from privado.leitura_do_escondido where ordem_id = pg_temp.o('a') and denuncia_id is null order by id limit 1),
          pg_temp.id(301), 'A1b: e a anotação diz qual registro foi lido');
select ok((select t like '%Pode ser apagado a partir de 11/07/2027, quando nada mais o segurar (ordem de autoridade, contestação ou outro caso em análise).%' from tela), 'A2: quando pode ser apagado');
select ok((select t like '%Apresentação: Texto retirado sintético⟨U+202E⟩fim%' from tela), 'A3: o texto, com o caractere de direção escrito');
select ok((select position(chr(8238) in t) = 0 and t not like '%outra conta%' and t not like '%quem denunciou%' from tela), 'A4: sem caractere cru nem outra conta');
select is(pg_temp.lidas('a'), 1, 'A5: a leitura fica anotada');
select is((select concat_ws(' ', quem, motivo) from privado.leitura_do_escondido where ordem_id = pg_temp.o('a')),
          'Conta Sintética 3 O oficio pede o texto retirado', 'A6: com o nome e o motivo');
select is((select count(*)::int from privado.guarda_da_apuracao where pg_temp.o('a') = any (ordens) and origem = 'perfil'), 0, 'A7: nada é copiado');
select is((select devolvido_em from privado.conteudo_escondido where id = pg_temp.id(301)), null, 'A8: nem solto');
select is(pg_temp.recusa(pg_temp.sql_ler('a', 3, 'curto')), 'justificativa_insuficiente', 'A9: pede o motivo');

-- ── B. Só o que a ordem segura ───────────────────────────────────────────────
select pg_temp.marca('mantido', 14);
select ok(pg_temp.ler('mantido') like 'Nada a ler.%Esta lista pode não mostrar tudo%', 'B1: decisão de manter não entra, e a lista pede outra pessoa');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(304), 'nome', pg_temp.id(15), '{"nome": "Nome retirado sintético"}', privado.agora(), 'retirar', 'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
select pg_temp.marca('nome', 15);
select ok(pg_temp.ler('nome') like '%Nome: Nome retirado sintético%', 'B2: o nome retirado aparece');
savepoint apagado;
update privado.conteudo_escondido set original = '{}' where id = pg_temp.id(301);
select ok(pg_temp.ler('a') like 'Nada a ler.%', 'B3: sem texto, nada a ler');
rollback to savepoint apagado;

-- ── P. As peças ──────────────────────────────────────────────────────────────
select pg_temp.marca('sem_peca', 12, array['vaga']);
select ok(pg_temp.ler('sem_peca') like 'Nada a ler.%', 'P1: sem a peça perfil, o texto do perfil não é lido');
select pg_temp.marca('sem_nome', 15, array['perfil']);
select ok(pg_temp.ler('sem_nome') like 'Nada a ler.%', 'P2: sem a peça nome, o nome não é lido');
select is(pg_temp.recusa(format('select privado.operacao_marcar_ordem(''ocorrencia'', %L, ''oficio x'', null, %L, array[''perfil''])', pg_temp.id(999), pg_temp.id(3))),
          'campo_invalido pecas', 'P3: a peça perfil é só da ordem sobre a conta');
select throws_ok($$ insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
  values ('conta', gen_random_uuid(), 'x', array['outra'], pg_temp.id(3)) $$, '23514',
  'new row for relation "ordem_de_autoridade" violates check constraint "ordem_de_autoridade_pecas_check"', 'P4: só as peças conhecidas');
-- Contestação em análise: mostra, com o aviso.
savepoint contestada;
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values (pg_temp.id(301), privado.agora() + interval '30 days', privado.agora(), pg_temp.id(3), 'Contestação sintética');
select ok(pg_temp.ler('a') like '%Há contestação em análise: esta retirada ainda pode ser desfeita. Se o texto for entregue, diga isso na resposta.%', 'P5: com contestação, avisa');
rollback to savepoint contestada;

-- ── R. Recado e motivo só na ordem judicial ──────────────────────────────────
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(306), 'motivo_cancelamento', pg_temp.id(806), '{"motivo": "Motivo retirado sintético"}', privado.agora(), 'retirar', 'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo) values (pg_temp.id(806), 'cancelamento', pg_temp.id(17), pg_temp.id(17), 'Motivo');
select pg_temp.marca('motivo', 17, array['ocorrencia']);
select ok(pg_temp.ler('motivo') like 'Nada a ler.%', 'R1: ordem que não é judicial não lê o motivo');
select privado.operacao_marcar_ordem_judicial(pg_temp.o('motivo'), pg_temp.id(3)) \g /dev/null
select ok(pg_temp.ler('motivo') like '%Motivo do cancelamento: Motivo retirado sintético%', 'R2: na judicial, lê');

-- Recado: também só na judicial.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(510), 'Casa Sintética R', '11222333000262', 'food_service', 'Endereço sintético', 'POINT(-47.8822 -15.7852)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(7), pg_temp.id(510), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(511), pg_temp.id(510), (select id from public.funcao order by nome limit 1), '2027-06-01 21:00+00', '2027-06-02 02:00+00',
       'Rua Sintética 511', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'Texto', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(7), privado.agora();
insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, recado, expira_em, criada_em, chave)
values (pg_temp.id(512), pg_temp.id(511), pg_temp.id(119), pg_temp.id(510), pg_temp.id(7), 'expirada', 'Recado', privado.agora() + interval '1 hour', privado.agora(), gen_random_uuid());
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(308), 'recado_chamada', pg_temp.id(512), '{"recado": "Recado retirado sintético"}', privado.agora(), 'retirar', 'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
select pg_temp.marca('recado', 7, array['chamada']);
select ok(pg_temp.ler('recado') like 'Nada a ler.%', 'R3: ordem que não é judicial não lê o recado');
select privado.operacao_marcar_ordem_judicial(pg_temp.o('recado'), pg_temp.id(3)) \g /dev/null
select ok(pg_temp.ler('recado') like '%Recado da chamada: Recado retirado sintético%', 'R4: na judicial, lê');

-- O protocolo do nome retirado é o que o registro guarda.
select pg_temp.denuncia('do_nome', 33, 18);
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(309), 'nome', pg_temp.id(18), jsonb_build_object('nome', 'Nome de protocolo', 'ocorrencia_id', pg_temp.oc('do_nome')), privado.agora(),
        'retirar', 'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
select pg_temp.marca('nome_prot', 18, array['nome']);
select ok(pg_temp.ler('nome_prot') like '%Protocolo ' || pg_temp.oc('do_nome') || ', retirado em%', 'N1: a tela mostra o protocolo da denúncia');
select is((select denuncia_id from privado.leitura_do_escondido where ordem_id = pg_temp.o('nome_prot')), pg_temp.oc('do_nome'), 'N2: e é ele que fica anotado');

-- ── V. Vaga por vaga ─────────────────────────────────────────────────────────
-- Uma casa com duas pessoas: cada uma publicou uma vaga, e o registro lista as duas.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(500), 'Casa Sintética 1071', '11222333000181', 'food_service', 'Endereço sintético', 'POINT(-47.8822 -15.7852)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(5), pg_temp.id(500), 'administrador'), (pg_temp.id(6), pg_temp.id(500), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.n), pg_temp.id(500), (select id from public.funcao order by nome limit 1), '2027-06-01 21:00+00', '2027-06-02 02:00+00',
       'Rua Sintética ' || v.n, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'Texto sintético da vaga ' || v.n, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(v.quem), privado.agora()
  from (values (501, 5), (502, 6)) v (n, quem);
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(801), 'denuncia', pg_temp.id(31), pg_temp.id(500), 'outro', 'Relato sintético');
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, responsavel_local, traje, observacoes, local, oculto_em)
values (pg_temp.id(501), pg_temp.id(801), 'Responsável Sintético', 'Traje da conta', 'Observações da conta', null, privado.agora()),
       (pg_temp.id(502), pg_temp.id(801), 'Outro Responsável', 'Traje do outro membro', 'Observações do outro membro', null, privado.agora());
-- Uma terceira vaga, também da conta, listada como cópia: é a irmã.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(503), pg_temp.id(500), (select id from public.funcao order by nome limit 1), '2027-06-01 21:00+00', '2027-06-02 02:00+00',
       'Rua Sintética 503', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'Texto sintético da vaga 503', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(5), privado.agora();
insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, responsavel_local, traje, observacoes, local, oculto_em)
values (pg_temp.id(503), pg_temp.id(801), 'Responsável Sintético', 'Traje da irmã', 'Observações da irmã', null, privado.agora());
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(307), 'texto_vaga', pg_temp.id(501), jsonb_build_object('copias', jsonb_build_array(pg_temp.id(502), pg_temp.id(503))), privado.agora(), 'retirar',
        'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
select pg_temp.marca('vaga', 5, array['vaga']);
create temp table tv as select pg_temp.ler('vaga') as t;
select ok((select t like '%Traje: Traje da conta%' from tv), 'V1: o texto da vaga que a conta publicou');
select ok((select t not like '%outro membro%' from tv), 'V2: a vaga de outro membro não aparece');
select ok((select t not like '%Responsável Sintético%' and t like '%Esta retirada também guarda dado que não aparece aqui (responsável, endereço ou nome do evento). Se o ofício pedir, chame o Jurídico.%' from tv),
          'V3: o responsável não aparece, e a tela diz que há dado a mais');

insert into privado.conta_equipe (usuario_id) values (pg_temp.id(6));
select is(pg_temp.recusa(pg_temp.sql_ler('vaga', 6)), 'nao_encontrado ordem_id', 'V4: quem é da mesma casa tem a leitura recusada');
delete from privado.conta_equipe where usuario_id = pg_temp.id(6);

select ok((select t like '%Traje: Traje da irmã%' from tv), 'V5: a vaga irmã da mesma conta aparece');
select ok((select t like '%Protocolo ' || pg_temp.id(801) || ', retirado em%' from tv), 'V9: na vaga, o protocolo é o da ocorrência que escondeu o texto');
-- O texto da vaga vem de outra tabela: mudou ali, o resumo anotado é outro.
savepoint lista;
update privado.texto_da_vaga_ocultado set traje = 'Outro traje sintético' where vaga_id = pg_temp.id(501);
select pg_temp.ler('vaga') \g /dev/null
select is((select count(distinct versao)::int from privado.leitura_do_escondido where ordem_id = pg_temp.o('vaga')), 2,
          'V10: duas listas diferentes da mesma retirada têm resumos diferentes');
rollback to savepoint lista;
-- A irmã com relação de quem lê, e a irmã em caso separado.
savepoint irma;
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
values (pg_temp.id(802), 'denuncia', pg_temp.id(32), pg_temp.id(500), 'outro', 'Relato sintético');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values (pg_temp.id(802), 'texto_vaga', pg_temp.id(503));
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.id(802));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.id(802), pg_temp.id(4), 'conheco');
select ok(pg_temp.ler('vaga', 4) not like '%da irmã%' and pg_temp.ler('vaga', 4) like '%Traje da conta%', 'V6: quem tem relação com a vaga irmã não vê o texto dela');
select ok(pg_temp.ler('vaga') like '%da irmã%', 'V7: quem não tem relação vê');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(802);
select ok(pg_temp.ler('vaga') not like '%da irmã%', 'V8: a vaga irmã em caso separado não aparece');
rollback to savepoint irma;

-- ── S. O que fica anotado ────────────────────────────────────────────────────
select is((select count(*)::int from privado.leitura_do_escondido where ordem_id = pg_temp.o('sem_peca') and denuncia_id is null and versao is null
            and chave_resumo is null and motivo is not null and quem is not null), 1, 'S1: a rodada sem nada a mostrar fica anotada, sem protocolo');
select is((select versao from privado.leitura_do_escondido where ordem_id = pg_temp.o('a') order by id limit 1),
          privado.versao_da_lista(pg_temp.id(301), '["Apresentação: Texto retirado sintético⟨U+202E⟩fim"]'::jsonb, null), 'S2: o resumo é do que foi mostrado');
select is(pg_temp.recusa(format('select privado.operacao_marcar_ordem(''conta'', %L, ''oficio sem pecas'', null, %L)', pg_temp.id(12), pg_temp.id(3))),
          'campo_invalido pecas', 'S3: a ordem sobre a conta exige as peças');
select is(pg_temp.recusa(format('select privado.operacao_marcar_ordem(''estabelecimento'', %L, ''oficio sem pecas'', null, %L)', pg_temp.id(500), pg_temp.id(3))),
          'ok', 'S4: os outros alvos seguem com as quatro');
select is(array(select pg_temp.recusa(format('select privado.operacao_marcar_ordem(''estabelecimento'', %L, ''oficio vazio'', null, %L, %L::text[])', pg_temp.id(500), pg_temp.id(3), v))
                  from unnest(array[null, '{}']) with ordinality x (v, n) order by n),
          array['campo_invalido pecas', 'campo_invalido pecas'], 'S5: peças ditas em branco são recusadas em qualquer alvo');

-- ── C. Quem não pode ─────────────────────────────────────────────────────────
select is(pg_temp.recusa(pg_temp.sql_ler('a', 6)), 'sem_permissao operador_id', 'C1: fora da equipe não lê');
select pg_temp.denuncia('d', 31, 16);
select pg_temp.retirada(305, 16, 'Texto retirado com denúncia');
update privado.denuncia_detalhe set escondido_id = pg_temp.id(305) where ocorrencia_id = pg_temp.oc('d');
select pg_temp.marca('d', 16);
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('d'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('d'), pg_temp.id(4), 'conheco');
select ok(pg_temp.ler('d', 4) like 'Nada a ler.%Esta lista pode não mostrar tudo%', 'C2: quem tem relação com a denúncia do texto não o vê');
select ok(pg_temp.ler('d') like '%Protocolo ' || pg_temp.oc('d') || '%', 'C3: quem não tem vê, com o protocolo da denúncia');
savepoint separado;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('d');
select ok(pg_temp.ler('d') like 'Nada a ler.%Esta lista pode não mostrar tudo%', 'C4: caso separado não aparece');
rollback to savepoint separado;

-- ── D. A ordem ───────────────────────────────────────────────────────────────
select pg_temp.denuncia('e', 32, 12);
insert into o select 'denuncia', privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('e'), 'oficio sintetico 1071 d', null, pg_temp.id(3));
select is(pg_temp.recusa(pg_temp.sql_ler('denuncia')), 'nao_encontrado ordem_id', 'D1: ordem sobre denúncia não serve');
savepoint vencida;
update privado.ordem_de_autoridade set vale_ate = '2027-01-10' where id = pg_temp.o('a');
select is(pg_temp.recusa(pg_temp.sql_ler('a')), 'nao_encontrado ordem_id', 'D2: ordem vencida');
rollback to savepoint vencida;
select privado.operacao_encerrar_ordem(pg_temp.o('a'), pg_temp.id(3)) \g /dev/null
select is(pg_temp.recusa(pg_temp.sql_ler('a')), 'nao_encontrado ordem_id', 'D3: ordem encerrada');

select is((select count(*)::int from unnest(array['privado.operacao_ler_retiradas_da_ordem(uuid,text,uuid)', 'privado.linhas_da_retirada(uuid,uuid,uuid)',
             'privado.ordem_pede_a_retirada(uuid,uuid)']) f, unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')),
          0, 'E1: nada disso se alcança pelo app');

select * from finish();
rollback;
