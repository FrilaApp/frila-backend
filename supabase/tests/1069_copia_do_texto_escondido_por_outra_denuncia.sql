-- A cópia à mão do texto escondido por outra denúncia e os prazos dos registros (20261225419000). Ids `10690000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1069';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = false where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(78);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10690000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 3 é da equipe; 10 a 30 são denunciados (perfil 1NN); 31 a 49 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1069.invalid', now(), now(), false, false
  from generate_series(3, 49) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'p' || n || '@t1069.invalid', '+5561999069' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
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
  $$ update caso c set ordem = privado.operacao_marcar_ordem('ocorrencia', c.oc, 'oficio sintetico 1069', null, pg_temp.id(3)) where c.k = marca_ordem.k $$;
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

insert into privado.conta_equipe (usuario_id) values (pg_temp.id(4)), (pg_temp.id(5));
create function pg_temp.recusa(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
create function pg_temp.fecha(k text) returns void language sql as
  $$ update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc(k) $$;
create function pg_temp.esc(k text) returns uuid language sql as
  $$ select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.chave(a text, b text) returns uuid language sql as $$ select md5(a || '/' || b)::uuid $$;
create function pg_temp.sql_ver(a text, b text, op int default 3) returns text language sql as $$
  select format('select count(*)::text from privado.operacao_ver_escondido(%L, %L, %L, %L, %L)', pg_temp.ordem(a), pg_temp.oc(b), 'O oficio cita este trecho', pg_temp.id(op), pg_temp.chave(a, b)) $$;
create function pg_temp.ver(a text, b text, op int default 3) returns text language sql as
  $$ select string_agg(l, E'\n') from privado.operacao_ver_escondido(pg_temp.ordem(a), pg_temp.oc(b), 'O oficio cita este trecho', pg_temp.id(op), pg_temp.chave(a, b)) l $$;
create function pg_temp.sql_copia(a text, b text, trechos text, hipotese text default 'prova_do_denunciado', motivo text default 'O oficio cita este trecho') returns text language sql as $$
  select format('select privado.operacao_copiar_escondido_na_ordem(%L, %L, %L, %L, %L, %L, %L)', pg_temp.ordem(a), pg_temp.oc(b), trechos, motivo, pg_temp.id(3), hipotese, pg_temp.chave(a, b)) $$;
create function pg_temp.lidas(a text) returns int language sql as
  $$ select count(*)::int from privado.leitura_do_escondido where ordem_id = pg_temp.ordem(a) $$;
create function pg_temp.a_mao(a text) returns jsonb language sql as
  $$ select g.dados - 'profissional_id' from privado.guarda_da_apuracao g where g.origem = 'perfil' and g.origem_id <> pg_temp.ordem(a) and pg_temp.ordem(a) = any (g.ordens) $$;
create function pg_temp.outra(a text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_resumo_da_ordem(pg_temp.ordem(a), pg_temp.id(op)) -> 'outra_denuncia' $$;

-- ── Duas denúncias do mesmo perfil ───────────────────────────────────────────
-- "a" é decidida sem esconder; um campo é preenchido; "b" esconde o conjunto.
select pg_temp.denuncia('a', 31, 12);
select pg_temp.fecha('a');
update public.profissional set onde_trabalhei = 'Outro campo sintético' where id = pg_temp.id(112);
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('b', 32, 12, 'violencia_mulher');
select pg_temp.marca_ordem('a');

select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}')), 'leia_antes', 'A1: sem leitura, não há cópia');
create temp table tela as select pg_temp.ver('a', 'b') as t;
select ok((select t ~ '\[1\] Apresentação \(confere com o código\): Apresentação sintética 12' from tela), 'A2: a tela mostra o trecho que confere');
select ok((select t ~ '\[2\] Onde trabalhei \(não confere: não pode ser copiado\)' from tela), 'A3: e marca o que não confere');
select is(pg_temp.lidas('a'), 1, 'A4: a leitura fica anotada mesmo sem cópia');
select is((select chave_resumo from privado.leitura_do_escondido where ordem_id = pg_temp.ordem('a')),
          encode(sha256(convert_to(pg_temp.chave('a', 'b')::text, 'UTF8')), 'hex'), 'A18: da chave da leitura só se guarda o resumo');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{2}')), 'trecho_nao_confere', 'A5: o trecho que não confere é recusado');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{9}')), 'campo_invalido trechos', 'A6: número que não está na tela também');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}', 'outra_coisa')), 'campo_invalido hipotese', 'A7: a hipótese é uma das três');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}', 'prova_do_denunciado', 'curto')), 'justificativa_insuficiente', 'A8: pede justificativa');
select is(pg_temp.recusa(format('select privado.operacao_copiar_escondido_na_ordem(%L, %L, %L, %L, %L, %L, %L)', pg_temp.ordem('a'), pg_temp.oc('b'),
            '{1}', 'O oficio cita este trecho', pg_temp.id(3), 'prova_do_denunciado', pg_temp.id(999))), 'leia_antes', 'A17: a confirmação vale só para a leitura que a pessoa fez');
savepoint mudou;
update privado.conteudo_escondido set original = original where id = pg_temp.esc('b');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}')), 'leia_antes', 'A9: gravado o registro depois da leitura, lê-se de novo');
rollback to savepoint mudou;
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}')), 'ok', 'A10: lido, o trecho que confere é copiado');
select is(pg_temp.a_mao('a'), '{"apresentacao": "Apresentação sintética 12"}'::jsonb, 'A11: a cópia traz só o escolhido');
select is((select concat_ws(' ', denuncia_de_origem = pg_temp.oc('b'), hipotese, quem, trechos) from privado.copia_manual_do_perfil where ordem_id = pg_temp.ordem('a')),
          't prova_do_denunciado Conta Sintética 3 1', 'A12: o registro diz de qual denúncia veio, a hipótese e quem');
select is((select quem from privado.leitura_do_escondido where ordem_id = pg_temp.ordem('a') limit 1), 'Conta Sintética 3', 'A15: e a leitura guarda o nome de quem leu');
select is(pg_temp.recusa(pg_temp.sql_copia('a', 'b', '{1}', 'perfil_de_hoje')), 'campo_invalido hipotese', 'A16: este comando não aceita o perfil de hoje');
select ok(not privado.ordem_sobre_o_registro(pg_temp.esc('b')), 'A13: o registro da outra denúncia segue as regras dele');
select is(pg_temp.outra('a'), '[]'::jsonb, 'A14: com a cópia completa na marcação, o resumo não aponta outra denúncia');

savepoint antes;
update privado.conteudo_escondido set escondido_em = privado.agora() - interval '1 day' where id = pg_temp.esc('b');
select ok(pg_temp.ver('a', 'b') ~ 'foi escondido antes de a denúncia da ordem existir', 'B1: a tela avisa quando o texto saiu antes da denúncia da ordem');
rollback to savepoint antes;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('b');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'b')), 'nao_encontrado ordem_id', 'B2: com a outra denúncia separada, a resposta é de ordem inexistente');
rollback to savepoint antes;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('a');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'b')), 'nao_encontrado ordem_id', 'B3: com a da ordem separada, também');
rollback to savepoint antes;
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('b'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('b'), pg_temp.id(4), 'conheco');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'b', 4)), 'nao_encontrado ordem_id', 'B4: quem tem relação com a outra denúncia recebe a resposta de ordem inexistente');
select is(pg_temp.recusa(format('select count(*)::text from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.ordem('a'), 'Oficio sintetico', pg_temp.id(4))),
          'sem_permissao operador_id', 'B5: nem lê a cópia que veio dela');
select is(pg_temp.recusa(format('select count(*)::text from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.ordem('a'), 'Oficio sintetico', pg_temp.id(5))),
          'ok', 'B6: quem não tem relação lê');
rollback to savepoint antes;
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('a'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('a'), pg_temp.id(4), 'conheco');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'b', 4)), 'nao_encontrado ordem_id', 'B7: com a denúncia da ordem, a mesma resposta');
select is(pg_temp.recusa(format('select count(*)::text from privado.operacao_ler_guarda(%L, %L, %L)', pg_temp.ordem('a'), 'Oficio sintetico', pg_temp.id(4))),
          'sem_permissao operador_id', 'B8: quem disse que conhece uma das partes não lê a cópia da ordem');
create temp table conta as select privado.operacao_marcar_ordem('conta', pg_temp.id(12), 'oficio sintetico 1069 conta', null, pg_temp.id(3), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
select is(pg_temp.recusa(format('select count(*)::text from privado.operacao_ler_guarda(%L, %L, %L)', (select id from conta), 'Oficio sintetico', pg_temp.id(4))),
          'sem_permissao operador_id', 'B9: nem a da ordem sobre a conta');
rollback to savepoint antes;
select pg_temp.denuncia('de_outro', 33, 13, 'violencia_mulher');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'de_outro')), 'nao_encontrado ordem_id', 'B10: denúncia de outro perfil não serve');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'a')), 'nao_encontrado ordem_id', 'B11: nem a própria denúncia da ordem');
rollback to savepoint antes;
select pg_temp.encerra_ordem('a');
select is(pg_temp.recusa(pg_temp.sql_ver('a', 'b')), 'nao_encontrado ordem_id', 'B12: nem ordem encerrada');
rollback to savepoint antes;

-- ── Sem código, e o aviso no resumo ──────────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('c', 34, 14);
select pg_temp.fecha('c');
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('c');
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('d', 35, 14, 'violencia_mulher');
select pg_temp.marca_ordem('c');
select is(pg_temp.outra('c'), jsonb_build_array(jsonb_build_object('protocolo', pg_temp.oc('d'), 'vence_em', null, 'so_com_ordem', false)),
          'C1: o resumo aponta a outra denúncia, sem data enquanto não há decisão');
select ok(pg_temp.ver('c', 'd') ~ 'a denúncia da ordem não tem código', 'C2: sem código, a tela diz');
savepoint visivel;
create temp table cru as select 'antes' || chr(8238) || 'depois' || chr(10) || chr(27) || '[2J' || chr(8203) as t;
update privado.conteudo_escondido set original = jsonb_set(original, '{apresentacao}', to_jsonb((select t from cru))) where id = pg_temp.esc('d');
create temp table tela_crua as select pg_temp.ver('c', 'd') as t;
select ok((select t like '%antes⟨U+202E⟩depois⟨U+000A⟩⟨U+001B⟩[2J⟨U+200B⟩%' from tela_crua), 'C6: controle e direção do texto aparecem escritos');
select is((select count(*)::int from tela_crua, unnest(array[8238, 27, 8203]) n where position(chr(n) in t) > 0), 0, 'C7: e nenhum chega cru à tela');
select pg_temp.recusa(pg_temp.sql_copia('c', 'd', '{1}')) \g /dev/null
select is(pg_temp.a_mao('c') ->> 'apresentacao', (select t from cru), 'C8: a cópia leva o texto como está no registro');
rollback to savepoint visivel;
select is(pg_temp.recusa(pg_temp.sql_copia('c', 'd', '{1}')), 'ok', 'C3: e a pessoa confere e copia');
set local frila.problema_no_endereco = 'nao';
select privado.aplicar_decisao(pg_temp.oc('d'), 'retirar', 'O texto não segue as regras', pg_temp.id(3), '{}', false, 'ofensa') \g /dev/null
select is((pg_temp.outra('c') -> 0 ->> 'vence_em')::timestamptz, privado.agora() + interval '6 months', 'C4: decidida, o resumo diz quando vence');
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('d'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('d'), pg_temp.id(4), 'conheco');
select is(pg_temp.outra('c', 4), '[]'::jsonb, 'C5: quem tem relação com ela não a vê no resumo');

-- ── O que o registro mantém fora da tela ─────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('e', 36, 15);
select pg_temp.fecha('e');
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('e');
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('f', 37, 15, 'violencia_mulher');
select pg_temp.apresenta(15, 'Segundo texto sintético');
select privado.aplicar_decisao(pg_temp.oc('f'), 'manter', 'O texto segue as regras', pg_temp.id(3), '{}', false, null) \g /dev/null
select pg_temp.marca_ordem('e');
select ok(pg_temp.ver('e', 'f') ~ 'Apresentação sintética 15', 'D1: a tela traz também o que não voltou');
select is(pg_temp.recusa(pg_temp.sql_copia('e', 'f', '{1}', 'texto_escondido')), 'ok', 'D2: e a cópia o alcança');

-- ── Retirada comum, e a data no resumo ───────────────────────────────────────
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('g', 38, 16);
select pg_temp.fecha('g');
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('g');
select pg_temp.denuncia('h', 39, 16);
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(302), 'texto_perfil', pg_temp.id(116), '{"apresentacao": "Apresentação sintética 16"}', privado.agora(), 'retirar', 'Motivo sintético',
        privado.agora(), pg_temp.id(3), 'ofensa');
update privado.denuncia_detalhe set escondido_id = pg_temp.id(302) where ocorrencia_id = pg_temp.oc('h');
select pg_temp.marca_ordem('g');
select ok(not privado.retirada_urgente(pg_temp.esc('h')), 'G1: é uma retirada comum');
select is((pg_temp.outra('g') -> 0 ->> 'vence_em')::timestamptz, privado.agora() + interval '6 months', 'G2: a retirada comum também tem data');
select is((pg_temp.outra('e') -> 0 ->> 'vence_em')::timestamptz, privado.agora() + interval '15 days', 'G3: o que não voltou à tela tem o prazo dele');

-- A decisão volta a ser retirar: vale o prazo dela, mesmo com o que não voltou à tela.
savepoint reanalise;
update privado.conteudo_escondido set decisao = 'retirar', regra_aplicada = 'ofensa', decidido_em = privado.agora() where id = pg_temp.esc('f');
select is((pg_temp.outra('e') -> 0 ->> 'vence_em')::timestamptz, privado.agora() + interval '6 months', 'G4: depois da reanálise, 6 meses da decisão vigente');
rollback to savepoint reanalise;

-- ── A hipótese de cada ordem ─────────────────────────────────────────────────
create temp table h as select privado.operacao_marcar_ordem('conta', pg_temp.id(17), 'oficio sintetico 1069 hipotese', null, pg_temp.id(3), array['vaga', 'chamada', 'ocorrencia', 'estabelecimento']) as id;
create function pg_temp.perfil(ordem uuid, hipotese text) returns text language sql as $$
  select format('select privado.operacao_copiar_perfil_na_ordem(%L, %L, %L, null, %L)', ordem, 'O oficio cita este trecho', pg_temp.id(3), hipotese) $$;
select is(pg_temp.recusa(pg_temp.perfil((select id from h), 'perfil_de_hoje')), 'ok', 'H1: a ordem sobre a conta aceita o perfil de hoje');
select is(pg_temp.recusa(pg_temp.perfil((select id from h), 'prova_do_denunciado')), 'campo_invalido hipotese', 'H2: e não aceita prova do denunciado');
select is(pg_temp.recusa(pg_temp.perfil(pg_temp.ordem('g'), 'prova_do_denunciado')), 'ok', 'H3: a ordem sobre a denúncia aceita a prova');
select is(pg_temp.recusa(pg_temp.perfil(pg_temp.ordem('g'), 'texto_escondido')), 'campo_invalido hipotese', 'H4: e não o texto escondido');

-- ── A cópia feita na devolução ───────────────────────────────────────────────
-- O registro da denúncia "j" fica só com a cópia da devolução, pedida por uma ordem sobre ela.
savepoint devolucao;
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('i', 40, 18);
select pg_temp.fecha('i');
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('i');
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('j', 41, 18, 'violencia_mulher');
update privado.conteudo_escondido set copia_sob_ordem = jsonb_build_object('original', original, 'copiada_em', privado.agora()), original = '{}'
 where id = pg_temp.esc('j');
select pg_temp.marca_ordem('j');
select pg_temp.marca_ordem('i');
select is(pg_temp.outra('i') -> 0 ->> 'so_com_ordem', 'true', 'I1: o resumo aponta a cópia que uma ordem guarda');
select ok(pg_temp.ver('i', 'j') ~ 'Apresentação sintética 18', 'I2: a tela lê também a cópia da devolução');
select is(pg_temp.recusa(pg_temp.sql_copia('i', 'j', '{1}', 'texto_escondido')), 'ok', 'I3: e a cópia a alcança');
select pg_temp.encerra_ordem('j');
select is(pg_temp.recusa(pg_temp.sql_ver('i', 'j')), 'nada_a_copiar', 'I4: sem ordem que a peça, ela deixa de ser fonte');
select ok(not privado.ordem_sobre_a_copia(pg_temp.esc('j')), 'I5: a ordem sobre a outra denúncia não a segura');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is((select copia_sob_ordem from privado.conteudo_escondido where id = pg_temp.esc('j')), null, 'I6: e a cópia da devolução sai na limpeza');
select is(pg_temp.a_mao('i') ->> 'apresentacao', 'Apresentação sintética 18', 'I7: o trecho já copiado segue a ordem em que entrou');
select pg_temp.encerra_ordem('i');
select privado.limpar_guarda_da_apuracao() \g /dev/null
select is(pg_temp.a_mao('i'), null, 'I8: e sai com ela');
rollback to savepoint devolucao;

select throws_ok(
  $$ update privado.copia_manual_do_perfil set hipotese = 'outra' where ordem_id = pg_temp.ordem('a') $$,
  '23514', 'new row for relation "copia_manual_do_perfil" violates check constraint "copia_manual_do_perfil_hipotese"',
  'H5: a hipótese anotada é uma da lista');

-- ── A lista que a pessoa leu ─────────────────────────────────────────────────
-- O registro tem um campo fora da tela e, na cópia da devolução, pedida por uma ordem sobre a denúncia "m", dois.
savepoint lista;
update privado.denuncia_urgente_chave set ligada = false where unica;
select pg_temp.denuncia('l', 42, 19);
select pg_temp.fecha('l');
delete from privado.impressao_do_perfil where ocorrencia_id = pg_temp.oc('l');
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('m', 43, 19, 'violencia_mulher');
update privado.conteudo_escondido set original = '{}', nao_voltou = '{"onde_trabalhei": "Campo sintético"}',
  copia_sob_ordem = jsonb_build_object('original', '{"apresentacao": "Apresentação sintética 19", "onde_trabalhei": "Campo sintético"}'::jsonb)
 where id = pg_temp.esc('m');
select pg_temp.marca_ordem('m');
select pg_temp.marca_ordem('l');
select ok(pg_temp.ver('l', 'm') ~ '\[1\] Apresentação[^\n]*: Apresentação sintética 19', 'J5: com a ordem, a lista começa pela apresentação');
savepoint lida;
select pg_temp.encerra_ordem('m');
select is(pg_temp.recusa(pg_temp.sql_copia('l', 'm', '{1}', 'texto_escondido')), 'leia_antes', 'J6: encerrada a ordem da cópia, lê-se de novo');
rollback to savepoint lida;
update privado.ordem_de_autoridade set vale_ate = '2027-01-01' where id = pg_temp.ordem('m');
select is(pg_temp.recusa(pg_temp.sql_copia('l', 'm', '{1}', 'texto_escondido')), 'leia_antes', 'J7: vencida, também');
rollback to savepoint lida;
select pg_temp.encerra_ordem('m');
-- No comando, cada leitura tem a sua chave: aqui a chave se repete, e a leitura de antes sai.
delete from privado.leitura_do_escondido where ordem_id = pg_temp.ordem('l');
select pg_temp.ver('l', 'm') \g /dev/null
insert into caso (k, oc) select 'm2', oc from caso where k = 'm';
select pg_temp.marca_ordem('m2');
select is(pg_temp.recusa(pg_temp.sql_copia('l', 'm', '{1}', 'texto_escondido')), 'leia_antes', 'J8: marcada uma ordem nova, também');
select pg_temp.ver('l', 'm') \g /dev/null
select is(pg_temp.recusa(pg_temp.sql_copia('l', 'm', '{1}', 'texto_escondido')), 'ok', 'J9: lida a lista atual, copia o que o número diz');
select is(pg_temp.a_mao('l') ->> 'apresentacao', 'Apresentação sintética 19', 'J10: o trecho copiado é o mostrado');
select is((select count(*)::int from privado.leitura_do_escondido where ordem_id = pg_temp.ordem('l') and versao !~ '^[0-9a-f]{64}$'), 0, 'J11: da lista só se guarda o resumo');
rollback to savepoint lista;

-- ── Os prazos dos registros ──────────────────────────────────────────────────
create function pg_temp.motivo(a text) returns text language sql as
  $$ select coalesce(max(motivo), 'saiu') || ' ' || max(hipotese) from privado.copia_manual_do_perfil where ordem_id = pg_temp.ordem(a) $$;
create function pg_temp.copias(a text) returns int language sql as
  $$ select count(*)::int from privado.copia_manual_do_perfil where ordem_id = pg_temp.ordem(a) $$;
-- "a" encerrada em 01/03 à 01h UTC (28/02 em São Paulo); "c" com data final; "e" segue em curso.
select pg_temp.agora('2027-03-01 01:00:00');
select pg_temp.encerra_ordem('a');
update privado.ordem_de_autoridade set vale_ate = '2027-03-31' where id = pg_temp.ordem('c');
select pg_temp.agora('2027-08-29 00:59:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(pg_temp.motivo('a'), 'O oficio cita este trecho prova_do_denunciado', 'E1: antes dos 6 meses do fim, o motivo fica');
select pg_temp.agora('2027-08-29 01:00:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(pg_temp.motivo('a'), 'saiu prova_do_denunciado', 'E2: depois deles sai o motivo, e a hipótese fica');
select is((select count(*)::int from privado.leitura_do_escondido where ordem_id = pg_temp.ordem('a') and (motivo is not null or versao is not null)), 0, 'E3: o motivo das leituras dela também, e o resumo da lista');
select is(pg_temp.motivo('c'), 'O oficio cita este trecho prova_do_denunciado', 'E4: a data final ainda não completou 6 meses');
select pg_temp.agora('2027-10-02 12:00:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(pg_temp.motivo('c'), 'saiu prova_do_denunciado', 'E5: a data final conta como fim, sem encerramento');
select is(pg_temp.motivo('e'), 'O oficio cita este trecho texto_escondido', 'E6: com a ordem em curso, o motivo fica');
select pg_temp.agora('2032-01-01 12:00:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(array[pg_temp.copias('a'), pg_temp.copias('e')], array[1, 1], 'E7: antes dos 5 anos, o registro fica');
select pg_temp.agora('2032-02-01 12:00:00');
select ok((select (privado.executar_retencao_diaria() ->> 'registros_da_copia_vencidos')::int >= 1), 'E8: a rotina diária apaga o vencido');
select is(array[pg_temp.copias('a'), pg_temp.copias('c'), pg_temp.copias('e')], array[0, 0, 1], 'E9: 5 anos depois, e com a ordem em curso fica');
select is(pg_temp.lidas('a') + pg_temp.lidas('c'), 0, 'E10: os registros de leitura do texto saem 5 anos depois');
select pg_temp.agora('2032-02-01 12:00:00');
select pg_temp.encerra_ordem('e');
select pg_temp.agora('2032-07-01 12:00:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(pg_temp.copias('e'), 1, 'E11: ordem longa: o registro espera 6 meses do fim');
select pg_temp.agora('2032-08-02 12:00:00');
select privado.limpar_registros_das_copias() \g /dev/null
select is(pg_temp.copias('e'), 0, 'E12: e então sai');
insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas, lida_em)
values (pg_temp.id(3), pg_temp.id(900), 'Oficio sintetico', 0, '2027-08-02 11:00:00+00'), (pg_temp.id(3), pg_temp.id(901), 'Oficio sintetico', 0, '2027-08-02 13:00:00+00');
select privado.limpar_registros_das_copias() \g /dev/null
select is((select array_agg(caso_id) from privado.guarda_da_apuracao_leitura where caso_id in (pg_temp.id(900), pg_temp.id(901))),
          array[pg_temp.id(901)], 'E13: a leitura da guarda sai 5 anos depois de cada uma');

-- ── Pelo app ─────────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['privado.operacao_ver_escondido(uuid,uuid,text,uuid,uuid)',
             'privado.operacao_copiar_escondido_na_ordem(uuid,uuid,integer[],text,uuid,text,uuid)', 'privado.trechos_do_escondido(uuid,uuid)',
             'privado.operacao_copiar_perfil_na_ordem(uuid,text,uuid,text,text)', 'privado.copiar_perfil_na_ordem(uuid,text,uuid,text)', 'privado.lista_do_escondido(uuid,uuid)',
             'privado.limpar_registros_das_copias()']) f, unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute'))
          + (select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) r
              where has_table_privilege(r, 'privado.leitura_do_escondido', 'select, insert, update, delete')), 0, 'F1: nada disso se alcança pelo app');

select * from finish();
rollback;
