-- Manter o texto de perfil denunciado, e o que mudou desde a denúncia (20261225432000). Ids `10740000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1074';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(60);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10740000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1074.invalid', now(), now(), false, false
  from generate_series(3, 62) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'p' || n || '@t1074.invalid', '+5561999074' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(3, 62) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4));

create temp table funcoes as select row_number() over (order by nome) as n, id, nome from public.funcao;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, 'Casa sintética ' || n,
       array['Curso um sintético', 'Curso dois sintético']
  from generate_series(10, 25) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + g), f.id from generate_series(10, 25) g cross join funcoes f where f.n <= 2;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, descricao_pacote, inclui)
select pg_temp.id(100 + g), f.id, 'pacote', 'Pacote sintético ' || f.n, 'Inclui sintético ' || f.n
  from generate_series(10, 25) g cross join funcoes f where f.n <= 2;

create temp table caso (k text primary key, oc uuid);
create function pg_temp.denuncia(k text, quem int, alvo int, motivo text default 'assedio', conteudo text default null) returns void language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(100 + alvo);
begin
  perform pg_temp.como(quem);
  set local role authenticated;
  if conteudo is null then
    r := public.denunciar(alvo_tipo => 'profissional', alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste', chave => gen_random_uuid());
  else
    r := public.denunciar(alvo_tipo => 'profissional', alvo_id => v_alvo, motivo => motivo, relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(),
      conteudo => conteudo, parece_menor => 'nao', papel => case when motivo in ('conteudo_intimo', 'violencia_mulher') then 'outra_pessoa' end);
  end if;
  reset role;
  perform pg_temp.como(null);
  insert into caso (k, oc) values (k, (r ->> 'ocorrencia_id')::uuid);
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from caso c where c.k = oc.k $$;
create function pg_temp.esc(k text) returns uuid language sql as $$ select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.recusa(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return 'ok';
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
create function pg_temp.sql_dizer(k text, op int default 3) returns text language sql as
  $$ select format('select privado.operacao_dizer_que_e_o_texto(%L, %L)', pg_temp.oc(k), pg_temp.id(op)) $$;
create function pg_temp.dizer(k text) returns void language sql as $$ select privado.operacao_dizer_que_e_o_texto(pg_temp.oc(k), pg_temp.id(3)) $$;
create function pg_temp.lista(k text) returns text language sql as
  $$ select string_agg(linha, E'\n' order by n) from privado.operacao_ver_texto_do_perfil(pg_temp.oc(k), pg_temp.id(3)) $$;
create function pg_temp.escolhe(k text, variadic trechos text[]) returns text language sql as $$
  select string_agg(v.chave, ',' order by v.n) from privado.operacao_ver_texto_do_perfil(pg_temp.oc(k), pg_temp.id(3)) v
   where exists (select 1 from unnest(trechos) t where v.linha like '%' || t || '%') $$;
create function pg_temp.decide(k text, decisao text, pedacos text default '', regra text default 'discriminacao', campos text[] default null) returns jsonb
language plpgsql as $$
declare r jsonb;
begin
  perform set_config('frila.pedacos_do_perfil', coalesce(pedacos, ''), true);
  perform set_config('frila.versao_do_texto', coalesce(privado.versao_do_texto_do_perfil(pg_temp.oc(k)), ''), true);
  r := privado.operacao_decidir_denuncia(ocorrencia_id => pg_temp.oc(k), decisao => decisao, motivo => 'As regras não permitem este conteúdo',
         operador_id => pg_temp.id(3), regra => case when decisao = 'retirar' then regra end, campos => campos);
  if r ->> 'confirmada' = 'false' then
    r := privado.operacao_decidir_denuncia(ocorrencia_id => pg_temp.oc(k), decisao => decisao, motivo => 'As regras não permitem este conteúdo',
           operador_id => pg_temp.id(3), confirmacao => r ->> 'confirmacao', regra => case when decisao = 'retirar' then regra end, campos => campos);
  end if;
  return r;
end $$;
create function pg_temp.sql_decide(k text, decisao text, pedacos text default '') returns text language sql as
  $$ select format('select pg_temp.decide(%L, %L, %L)', k, decisao, pedacos) $$;
create function pg_temp.perfil(n int) returns jsonb language sql as $$ select privado.texto_do_perfil(pg_temp.id(100 + n)) $$;
create temp table antes (n int primary key, texto jsonb);
insert into antes select n, pg_temp.perfil(n) from generate_series(10, 25) n;
create function pg_temp.original(k text) returns jsonb language sql as $$ select e.original from privado.conteudo_escondido e where e.id = pg_temp.esc(k) $$;
create function pg_temp.devolve(k text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform privado.operacao_marcar_contestacao(pg_temp.oc(k), 'em_analise', 'contestação sintética recebida', pg_temp.id(3));
  r := privado.operacao_devolver_conteudo(pg_temp.oc(k), 'As regras permitem este conteúdo', pg_temp.id(4));
  if r ->> 'confirmada' = 'false' then
    r := privado.operacao_devolver_conteudo(pg_temp.oc(k), 'As regras permitem este conteúdo', pg_temp.id(4), r ->> 'confirmacao');
  end if;
  return r;
end $$;

create function pg_temp.status(k text) returns text language sql as
  $$ select d.texto_na_decisao from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc(k) $$;
create function pg_temp.a_quem_denunciou(k text) returns text language sql as
  $$ select privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc(k)) ->> 'modelo' $$;
create function pg_temp.a_quem_publicou(k text) returns text language sql as
  $$ select privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc(k)) ->> 'modelo' $$;

-- ── A ──
select pg_temp.denuncia('igual', 31, 10, 'assedio', 'texto_perfil');
select is((select count(*)::int from privado.operacao_ver_texto_do_perfil(pg_temp.oc('igual'), pg_temp.id(3)) v where v.linha like '% | igual ao da denúncia'), 6,
          'A1');
select set_config('frila.versao_do_texto', privado.versao_do_texto_do_perfil(pg_temp.oc('igual')), true) \g /dev/null
select privado.operacao_decidir_denuncia(ocorrencia_id => pg_temp.oc('igual'), decisao => 'manter', motivo => 'As regras permitem este conteúdo', operador_id => pg_temp.id(3)) \g /dev/null
select is(pg_temp.status('igual'), null, 'A2');
select pg_temp.decide('igual', 'manter');
select is(pg_temp.perfil(10), (select texto from antes where n = 10), 'A3');
select is(pg_temp.status('igual'), 'mesmo', 'A4');
delete from pgmq.q_email where message ->> 'tipo' = 'conteudo_escondido' and message ->> 'escondido_id' = pg_temp.esc('igual')::text;
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc('igual')), null, 'A5');
select is(pg_temp.a_quem_denunciou('igual'), 'denuncia_mantido', 'A6');
select is((select concat_ws(' ', resolvido_em is not null) from public.ocorrencia where id = pg_temp.oc('igual')), 't', 'A7');

-- ── B ──
select pg_temp.denuncia('mudou', 32, 11, 'assedio', 'texto_perfil');
update public.profissional set cursos = array['Curso um sintético', 'Curso trocado sintético'] where id = pg_temp.id(111);
select is((select count(*)::int from privado.operacao_ver_texto_do_perfil(pg_temp.oc('mudou'), pg_temp.id(3)) v where v.linha like '% | mudou desde a denúncia'), 1,
          'B1');
select matches(pg_temp.lista('mudou'), 'Curso trocado sintético \| mudou desde a denúncia', 'B2');
select matches(pg_temp.lista('mudou'), 'Há trecho da denúncia que não está mais no perfil como estava\.$', 'B3');
select pg_temp.decide('mudou', 'manter');
select is(pg_temp.status('mudou'), 'mudou', 'B4');
select is(pg_temp.a_quem_denunciou('mudou'), 'denuncia_texto_mudou', 'B5');
select is(pg_temp.a_quem_publicou('mudou'), null, 'B6');

-- ── C ──
select pg_temp.denuncia('sem_codigo', 33, 12);
select privado.operacao_dizer_que_e_o_texto(pg_temp.oc('sem_codigo'), pg_temp.id(3));
select is((select count(*)::int from privado.operacao_ver_texto_do_perfil(pg_temp.oc('sem_codigo'), pg_temp.id(3)) v where v.linha like '% | não dá para saber se mudou'), 6,
          'C1');
select pg_temp.decide('sem_codigo', 'manter');
select is(pg_temp.status('sem_codigo') || ' ' || pg_temp.a_quem_denunciou('sem_codigo'), 'talvez denuncia_texto_talvez', 'C2');

-- ── D ──
select pg_temp.denuncia('vazio', 34, 13, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = null, onde_trabalhei = null, cursos = null where id = pg_temp.id(113);
update public.profissional_servico set descricao_pacote = null, inclui = null where profissional_id = pg_temp.id(113);
select pg_temp.decide('vazio', 'manter');
select is(pg_temp.status('vazio') || ' ' || pg_temp.a_quem_denunciou('vazio'), 'sem_texto denuncia_sem_texto', 'D1');
select is((select resolvido_em is not null from public.ocorrencia where id = pg_temp.oc('vazio')), true, 'D2');
select is((select count(*)::int from privado.conteudo_escondido e where e.referencia = pg_temp.id(113)), 0, 'D3');

-- ── E ──
select pg_temp.denuncia('solta', 35, 14, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('solta'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('solta'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select is(pg_temp.perfil(14), '{}'::jsonb, 'E1');
update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = pg_temp.esc('solta');
select pg_temp.decide('solta', 'manter');
select is(pg_temp.perfil(14), (select texto from antes where n = 14), 'E2');
select is(pg_temp.a_quem_publicou('solta') is not null, true, 'E3');
select is(pg_temp.status('solta'), 'mesmo', 'E4');

-- ── F ──
select pg_temp.denuncia('prazo', 36, 15, 'conteudo_intimo', 'texto_perfil');
update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = pg_temp.esc('prazo');
select pg_temp.decide('prazo', 'manter');
select is(pg_temp.status('prazo'), null, 'F1');
select is(pg_temp.a_quem_publicou('prazo') is not null, true, 'F2');
select is(pg_temp.a_quem_denunciou('prazo'), 'denuncia_mantido', 'F3');
select pg_temp.denuncia('duvida', 37, 16, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('duvida'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('duvida'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select pg_temp.denuncia('duvida_outra', 38, 16, 'outro', 'texto_perfil');
update privado.denuncia_detalhe set parece_menor = 'nao_sei' where ocorrencia_id = pg_temp.oc('duvida_outra');
select is(pg_temp.recusa(pg_temp.sql_decide('duvida', 'manter')), 'marque_antes pedacos', 'H1');
select is(pg_temp.perfil(16), '{}'::jsonb, 'H2');

create temp table texto_antes as select privado.texto_do_perfil(pg_temp.id(125)) as t;
select pg_temp.denuncia('nao_menor', 39, 25, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('nao_menor'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('nao_menor'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select is(privado.texto_do_perfil(pg_temp.id(125)), '{}'::jsonb, 'I1');
select is(pg_temp.recusa(pg_temp.sql_decide('nao_menor', 'manter')), 'ok', 'I2');
select is(privado.texto_do_perfil(pg_temp.id(125)), (select t from texto_antes), 'I3');

-- ── V ──
create function pg_temp.versao(k text) returns text language sql as $$ select privado.versao_do_texto_do_perfil(pg_temp.oc(k)) $$;
create function pg_temp.com_versao(k text, decisao text, versao text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform set_config('frila.pedacos_do_perfil', '', true);
  perform set_config('frila.versao_do_texto', coalesce(versao, ''), true);
  -- Prévia e confirmação: só a segunda grava.
  r := privado.operacao_decidir_denuncia(ocorrencia_id => pg_temp.oc(k), decisao => decisao, motivo => 'As regras permitem este conteúdo', operador_id => pg_temp.id(3));
  if r ->> 'confirmada' = 'false' then
    perform privado.operacao_decidir_denuncia(ocorrencia_id => pg_temp.oc(k), decisao => decisao, motivo => 'As regras permitem este conteúdo',
      operador_id => pg_temp.id(3), confirmacao => r ->> 'confirmacao');
  end if;
  return case when exists (select 1 from public.ocorrencia o where o.id = pg_temp.oc(k) and o.resolvido_em is not null) then 'ok' else 'nao_resolvida' end;
exception when sqlstate 'PGRST' then
  return concat_ws(' ', sqlerrm::jsonb ->> 'code', sqlerrm::jsonb ->> 'details');
end $$;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Texto A sintético' from generate_series(26, 31) n;

select pg_temp.denuncia('v', 41, 26, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = 'Texto B sintético' where id = pg_temp.id(126);
create temp table lida as select pg_temp.versao('v') as v;
update public.profissional set apresentacao = 'Texto C sintético' where id = pg_temp.id(126);
select is(pg_temp.com_versao('v', 'manter', (select v from lida)), 'texto_mudou versao', 'V1');
select is(pg_temp.com_versao('v', 'manter', null), 'texto_mudou versao', 'V2');
select ok((select resolvido_em is null from public.ocorrencia where id = pg_temp.oc('v')), 'V3');
select is(pg_temp.com_versao('v', 'manter', pg_temp.versao('v')), 'ok', 'V4');
-- Sem texto, e a pessoa escreve entre a lista e a gravação.
select pg_temp.denuncia('v2', 42, 27, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = null where id = pg_temp.id(127);
create temp table lida2 as select pg_temp.versao('v2') as v;
update public.profissional set apresentacao = 'Texto B sintético' where id = pg_temp.id(127);
select is(pg_temp.com_versao('v2', 'manter', (select v from lida2)), 'texto_mudou versao', 'V5');

-- ── O ──
create function pg_temp.le_na_ordem(k text, alvo text) returns boolean language sql as $$
  select exists (select 1 from privado.trechos_do_escondido(
    (select m.id from privado.ordem_de_autoridade m where m.referencia = 'oficio sintetico 1074 ' || alvo limit 1), pg_temp.esc(k)) t
    where t.texto = 'Texto A sintético') $$;
create function pg_temp.oculta(k text, quem int, alvo int) returns void language plpgsql as $$
begin
  perform pg_temp.denuncia(k, quem, alvo, 'assedio', 'texto_perfil');
  perform privado.operacao_separar_denuncia(pg_temp.oc(k), 'Separação sintética do teste', pg_temp.id(3), true);
  perform privado.operacao_marcar_menor(pg_temp.oc(k), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3));
end $$;
select pg_temp.oculta('conta', 43, 28);
select privado.operacao_marcar_ordem('conta', pg_temp.id(28), 'oficio sintetico 1074 conta', null, pg_temp.id(3), array['perfil']) \g /dev/null
select is(pg_temp.com_versao('conta', 'manter', pg_temp.versao('conta')), 'ok', 'O1');
update public.profissional set apresentacao = 'Outro texto' where id = pg_temp.id(128);
select ok(pg_temp.le_na_ordem('conta', 'conta'), 'O2');
select pg_temp.oculta('caso', 44, 29);
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('caso'), 'oficio sintetico 1074 caso', null, pg_temp.id(3)) \g /dev/null
select is(pg_temp.com_versao('caso', 'manter', pg_temp.versao('caso')), 'ok', 'O3');
update public.profissional set apresentacao = 'Outro texto' where id = pg_temp.id(129);
select ok(pg_temp.le_na_ordem('caso', 'caso'), 'O4');

-- ── S ──
select pg_temp.denuncia('s_a', 45, 30, 'assedio', 'texto_perfil');
select pg_temp.denuncia('s_b', 46, 30, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('s_a'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select is(pg_temp.com_versao('s_b', 'manter', pg_temp.versao('s_b')), 'decida_antes ' || pg_temp.oc('s_a'), 'S1');
select ok((select resolvido_em is null from public.ocorrencia where id = pg_temp.oc('s_b')), 'S2');
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('s_a'), pg_temp.id(3), 'conheco');
select is(pg_temp.com_versao('s_b', 'manter', pg_temp.versao('s_b')), 'sem_permissao operador_id', 'S3');

-- ── M ──
select pg_temp.denuncia('m', 47, 31, 'assedio', 'texto_perfil');
insert into privado.conteudo_escondido (conteudo, referencia, original, devolvido_em) values ('texto_perfil', pg_temp.id(131), '{}', privado.agora());
update privado.denuncia_detalhe set escondido_id = (select id from privado.conteudo_escondido where referencia = pg_temp.id(131))
 where ocorrencia_id = pg_temp.oc('m');
select is(pg_temp.com_versao('m', 'manter', pg_temp.versao('m')), 'ok', 'M1');
select is(pg_temp.status('m'), 'mesmo', 'M2');

-- ── R ──
create function pg_temp.lida(k text) returns text language plpgsql as $$
begin
  perform count(*) from privado.operacao_ver_texto_do_perfil(pg_temp.oc(k), pg_temp.id(3));
  return current_setting('frila.versao_lida', true);
end $$;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Texto A sintético' from unnest(array[32, 33]) n;
select pg_temp.denuncia('r', 48, 32, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = 'Texto B sintético' where id = pg_temp.id(132);
create temp table vista as select pg_temp.lida('r') as v;
update public.profissional set apresentacao = 'Texto A sintético' where id = pg_temp.id(132);
select is(pg_temp.com_versao('r', 'manter', (select v from vista)), 'texto_mudou versao', 'R1');
select is(pg_temp.lida('r'), pg_temp.versao('r'), 'R2');
select pg_temp.denuncia('r2', 49, 33, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = null where id = pg_temp.id(133);
create temp table vazia as select pg_temp.lida('r2') as v;
select ok(coalesce((select v from vazia) ~ '^[0-9a-f]{64}$', false), 'R3');
update public.profissional set apresentacao = 'Texto B sintético' where id = pg_temp.id(133);
select is(pg_temp.com_versao('r2', 'manter', (select v from vazia)), 'texto_mudou versao', 'R4');

-- ── P ──
create function pg_temp.pede(k text) returns text language sql as
  $$ select pg_temp.recusa(format('select count(*)::text from privado.operacao_ver_texto_do_perfil(%L, %L)', pg_temp.oc(k), pg_temp.id(3))) $$;
create function pg_temp.conhece(k text) returns void language sql as
  $$ delete from privado.equipe_passagem where usuario_id = pg_temp.id(3) and ocorrencia_id in (select oc from caso);
     insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) select pg_temp.oc(k), pg_temp.id(3), 'conheco' where k is not null $$;
create function pg_temp.guarda(n int, original jsonb) returns uuid language sql as
  $$ insert into privado.conteudo_escondido (conteudo, referencia, original) values ('texto_perfil', pg_temp.id(n), original) returning id $$;
create function pg_temp.liga(k text, registro uuid) returns void language sql as
  $$ update privado.denuncia_detalhe set escondido_id = registro where ocorrencia_id = pg_temp.oc(k) $$;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, '{}'
  from generate_series(50, 54) n;
select pg_temp.denuncia('pa', 57, 50, 'assedio', 'texto_perfil');
select pg_temp.denuncia('pb', 58, 50, 'assedio', 'texto_perfil');
create temp table par as select pg_temp.guarda(150, '{"apresentacao": "Texto compartilhado sintético"}') as id;
select pg_temp.liga('pa', (select id from par)), pg_temp.liga('pb', (select id from par)) \g /dev/null
select pg_temp.conhece('pa');
select is(pg_temp.pede('pb'), 'sem_permissao operador_id', 'P1');
select is(pg_temp.com_versao('pb', 'manter', pg_temp.versao('pb')), 'sem_permissao operador_id', 'P2');
select pg_temp.conhece('pb');
select is(pg_temp.pede('pa'), 'sem_permissao operador_id', 'P3');
select pg_temp.conhece(null);
select ok(pg_temp.lista('pb') like '%Texto compartilhado sintético%', 'P4');
select pg_temp.denuncia('pc', 57, 51, 'assedio', 'texto_perfil');
select pg_temp.denuncia('pd', 58, 51, 'assedio', 'texto_perfil');
create temp table so as select pg_temp.guarda(151, '{"apresentacao": "Texto ligado sintético"}') as id;
select pg_temp.liga('pc', (select id from so));
insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) select pg_temp.oc('pd'), id from so;
select pg_temp.conhece('pd');
select is(pg_temp.pede('pc'), 'sem_permissao operador_id', 'P5');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('pd');
select is(pg_temp.pede('pc'), 'sem_permissao operador_id', 'P6');
select pg_temp.conhece(null);

-- ── L ──
create function pg_temp.linhas(k text) returns text language sql as
  $$ select string_agg(concat_ws('#', v.n, v.chave, v.linha), ' / ' order by v.n) from privado.operacao_ver_texto_do_perfil(pg_temp.oc(k), pg_temp.id(3)) v $$;
select pg_temp.denuncia('la', 59, 52, 'assedio', 'texto_perfil');
update public.profissional set apresentacao = null where id = pg_temp.id(152);
select is(pg_temp.linhas('la'), E'1##(o perfil está sem texto) / 2##Há trecho da denúncia que não está mais no perfil como estava.', 'L1');
select is(pg_temp.lida('la'), pg_temp.versao('la'), 'L2');
select pg_temp.denuncia('lb', 60, 53, 'assedio', 'texto_perfil');
select pg_temp.liga('lb', pg_temp.guarda(153, '{"ja_escondido": true, "passou_em": "2027-01-11T12:00:00+00:00"}'));
select is(pg_temp.linhas('lb'), E'1##(o perfil está sem texto) / 2##Há trecho da denúncia que não está mais no perfil como estava. / 3##Nesta denúncia não se escolhe pedaço.', 'L3');
select pg_temp.denuncia('lc', 61, 54, 'assedio', 'texto_perfil');
select pg_temp.liga('lc', pg_temp.guarda(154, '{"cursos": "Curso solto sintético", "por_pedaco": true}'));
select is(pg_temp.linhas('lc'), '1##{"cursos": "Curso solto sintético"} / 2##Há trecho da denúncia que não está mais no perfil como estava. / 3##Nesta denúncia não se escolhe pedaço.', 'L4');

-- O nome da regra que recusa a gravação. O que passar é desfeito.
create function pg_temp.regra(comando text) returns text language plpgsql as $$
declare nome text;
begin
  execute comando;
  raise exception using errcode = 'P9999';
exception
  when sqlstate 'P9999' then return 'ok';
  when check_violation then
    get stacked diagnostics nome = constraint_name;
    return nome;
end $$;
select is(pg_temp.regra(format('update privado.denuncia_detalhe set texto_na_decisao = %L where ocorrencia_id = %L', 'outro', pg_temp.oc('v'))),
          'denuncia_detalhe_texto_na_decisao', 'K1');

select is(has_function_privilege('authenticated', 'privado.anotar_texto_na_decisao(uuid[], text)', 'execute')
          or has_function_privilege('service_role', 'privado.comparacao_com_a_denuncia(uuid, jsonb)', 'execute'), false, 'G1');

select * from finish();
rollback;
