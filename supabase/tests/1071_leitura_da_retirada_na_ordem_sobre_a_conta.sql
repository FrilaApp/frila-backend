-- Na ordem sobre a conta, a equipe lê o texto retirado que ela segura (20261225421000). Ids `10710000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1071';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = false where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(20);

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
create function pg_temp.marca(k text, conta int, pecas text[] default null) returns void language sql as $$
  insert into o select k, case when pecas is null
    then privado.operacao_marcar_ordem('conta', pg_temp.id(conta), 'oficio sintetico 1071', null, pg_temp.id(3))
    else privado.operacao_marcar_ordem('conta', pg_temp.id(conta), 'oficio sintetico 1071', null, pg_temp.id(3), pecas) end $$;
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
select ok((select t like '%Protocolo ' || pg_temp.id(301) || ', retirado em 11/01/2027.%' from tela), 'A1: protocolo e data da retirada');
select ok((select t like '%Pode ser apagado a partir de 11/07/2027, quando nenhuma ordem o pedir.%' from tela), 'A2: quando pode ser apagado');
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
select is(pg_temp.recusa(pg_temp.sql_ler('mantido')), 'nada_a_ler', 'B1: decisão de manter não entra');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values (pg_temp.id(304), 'nome', pg_temp.id(15), '{"nome": "Nome retirado sintético"}', privado.agora(), 'retirar', 'Motivo sintético', privado.agora(), pg_temp.id(3), 'ofensa');
select pg_temp.marca('nome', 15);
select ok(pg_temp.ler('nome') like '%Nome: Nome retirado sintético%', 'B2: o nome retirado aparece');
savepoint apagado;
update privado.conteudo_escondido set original = '{}' where id = pg_temp.id(301);
select is(pg_temp.recusa(pg_temp.sql_ler('a')), 'nada_a_ler', 'B3: sem texto, nada a ler');
rollback to savepoint apagado;

-- ── C. Quem não pode ─────────────────────────────────────────────────────────
select is(pg_temp.recusa(pg_temp.sql_ler('a', 6)), 'sem_permissao operador_id', 'C1: fora da equipe não lê');
select pg_temp.denuncia('d', 31, 16);
select pg_temp.retirada(305, 16, 'Texto retirado com denúncia');
update privado.denuncia_detalhe set escondido_id = pg_temp.id(305) where ocorrencia_id = pg_temp.oc('d');
select pg_temp.marca('d', 16);
insert into privado.equipe_caso (ocorrencia_id) values (pg_temp.oc('d'));
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('d'), pg_temp.id(4), 'conheco');
select is(pg_temp.recusa(pg_temp.sql_ler('d', 4)), 'nada_a_ler', 'C2: quem tem relação com a denúncia do texto não o vê');
select ok(pg_temp.ler('d') like '%Protocolo ' || pg_temp.oc('d') || '%', 'C3: quem não tem vê, com o protocolo da denúncia');
savepoint separado;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.oc('d');
select is(pg_temp.recusa(pg_temp.sql_ler('d')), 'nada_a_ler', 'C4: caso separado não aparece');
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

select is((select count(*)::int from unnest(array['privado.operacao_ler_retiradas_da_ordem(uuid,text,uuid)', 'privado.linhas_da_retirada(uuid)',
             'privado.ordem_segura_a_retirada(uuid,uuid)']) f, unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')),
          0, 'E1: nada disso se alcança pelo app');

select * from finish();
rollback;
