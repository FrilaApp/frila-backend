-- A equipe tira do ar, pedaço por pedaço, o texto do perfil denunciado (20261225431000). Ids `10680000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1068';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = false where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(147);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10680000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1068.invalid', now(), now(), false, false
  from generate_series(3, 99) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'p' || n || '@t1068.invalid', '+5561999068' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(3, 99) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4));

create temp table funcoes as select row_number() over (order by nome) as n, id, nome from public.funcao;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, 'Casa sintética ' || n,
       array['Curso um sintético', 'Curso dois sintético']
  from generate_series(10, 25) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, 'Casa sintética ' || n,
       array['Curso um sintético', 'Curso dois sintético']
  from generate_series(26, 29) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, 'Casa sintética ' || n,
       array['Curso um sintético', 'Curso dois sintético']
  from (select generate_series(60, 69) as n union all select generate_series(80, 98) union all select generate_series(70, 79)) x;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + g), f.id from (select generate_series(10, 29) as g union all select generate_series(60, 69) union all select generate_series(80, 98) union all select generate_series(70, 79)) x cross join funcoes f where f.n <= 2;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, descricao_pacote, inclui)
select pg_temp.id(100 + g), f.id, 'pacote', 'Pacote sintético ' || f.n, 'Inclui sintético ' || f.n
  from (select generate_series(10, 29) as g union all select generate_series(60, 69) union all select generate_series(80, 98) union all select generate_series(70, 79)) x cross join funcoes f where f.n <= 2;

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
insert into antes select n, pg_temp.perfil(n) from (select generate_series(10, 29) as n union all select generate_series(60, 69) union all select generate_series(80, 98) union all select generate_series(70, 79)) x;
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

-- ── A ──
select pg_temp.denuncia('chave', 31, 10);
select is(pg_temp.recusa(pg_temp.sql_dizer('chave')), 'denuncia_urgente_desligada', 'A1');
select is((select count(*)::int from privado.denuncia_detalhe d where d.ocorrencia_id = pg_temp.oc('chave') and d.conteudo is not null), 0, 'A2');
select pg_temp.denuncia('chegou', 32, 11, 'assedio', 'texto_perfil');
select is(privado.denuncia_se_decide(pg_temp.oc('chegou')), false, 'A3');
update privado.denuncia_urgente_chave set ligada = true where unica;
select is(privado.denuncia_se_decide(pg_temp.oc('chegou')), true, 'A4');

-- ── B ──
select pg_temp.denuncia('a', 33, 12);
select is(pg_temp.recusa(pg_temp.sql_decide('a', 'retirar')), 'campo_invalido ocorrencia_id', 'B1');
select pg_temp.denuncia('propria', 4, 13);
select is(pg_temp.recusa(pg_temp.sql_dizer('propria', 4)), 'sem_permissao operador_id', 'B2');
select is(pg_temp.recusa(pg_temp.sql_dizer('a', 40)), 'sem_permissao operador_id', 'B3');
select pg_temp.denuncia('fechada', 34, 14);
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('fechada');
select is(pg_temp.recusa(pg_temp.sql_dizer('fechada')), 'denuncia_ja_decidida', 'B4');
select pg_temp.denuncia('separada', 35, 14);
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) values (pg_temp.oc('separada'), privado.agora())
  on conflict (ocorrencia_id) do update set separada_em = excluded.separada_em;
select is(pg_temp.recusa(pg_temp.sql_dizer('separada')), 'caso_separado', 'B5');
select pg_temp.denuncia('menor', 36, 14);
insert into privado.denuncia_detalhe (ocorrencia_id, parece_menor) values (pg_temp.oc('menor'), 'sim')
  on conflict (ocorrencia_id) do update set parece_menor = excluded.parece_menor;
select is(pg_temp.recusa(pg_temp.sql_dizer('menor')), 'caso_separado', 'B6');
select pg_temp.dizer('a');
select is(pg_temp.recusa(pg_temp.sql_dizer('a')), 'campo_invalido ocorrencia_id', 'B7');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(701), pg_temp.id(14), 'profissional', 'foto_perfil', 'sintetico/1068.jpg', 'image/jpeg', 1000, 'aprovada');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(702), 'denuncia', pg_temp.id(37), pg_temp.id(14), pg_temp.id(701), 'outro');
insert into caso values ('foto', pg_temp.id(702));
select is(pg_temp.recusa(pg_temp.sql_dizer('foto')), 'campo_invalido ocorrencia_id', 'B8');

-- ── C ──
select is((select concat_ws(' ', d.conteudo, d.texto_dito_por = pg_temp.id(3), d.texto_dito_em = privado.agora()) from privado.denuncia_detalhe d
            where d.ocorrencia_id = pg_temp.oc('a')), 'texto_perfil t t', 'C1');
select is((select count(*)::int from privado.impressao_do_perfil i where i.ocorrencia_id = pg_temp.oc('a')), 0,
          'C2');
select is(pg_temp.perfil(12), (select texto from antes where n = 12), 'C3');
select is(pg_temp.lista('a'),
          (select format(E'1. Apresentação: Apresentação sintética 12 | não dá para saber se mudou\n2. Onde já trabalhei: Casa sintética 12 | não dá para saber se mudou\n3. Curso: Curso dois sintético | não dá para saber se mudou\n4. Curso: Curso um sintético | não dá para saber se mudou\n'
                         '5. Serviço %s: descrição: Pacote sintético 1 | o que inclui: Inclui sintético 1 | não dá para saber se mudou\n6. Serviço %s: descrição: Pacote sintético 2 | o que inclui: Inclui sintético 2 | não dá para saber se mudou',
                         (select nome from funcoes where n = 1), (select nome from funcoes where n = 2))),
          'C4');
select is(pg_temp.lista('chave'), null, 'C5');

select pg_temp.denuncia('jovem', 42, 18, 'assedio', 'texto_perfil');
update privado.denuncia_detalhe set parece_menor = 'sim' where ocorrencia_id = pg_temp.oc('jovem');
select is(pg_temp.recusa(pg_temp.sql_decide('jovem', 'retirar', pg_temp.escolhe('jovem', 'Curso um'))), 'caso_separado',
          'C6');

-- ── D ──
select is(pg_temp.recusa(pg_temp.sql_decide('a', 'retirar')), 'campo_obrigatorio pedacos', 'D2');
create temp table velha as select pg_temp.escolhe('a', 'Apresentação sintética') as chave;
update public.profissional set apresentacao = 'Apresentação sintética trocada' where id = pg_temp.id(112);
select is(pg_temp.recusa(pg_temp.sql_decide('a', 'retirar', (select chave from velha))), 'campo_invalido pedacos', 'D3');
select is((select count(*)::int from privado.conteudo_escondido e where e.referencia = pg_temp.id(112)), 0, 'D4');

-- ── E ──
update public.profissional set apresentacao = 'Apresentação sintética 12' where id = pg_temp.id(112);
create temp table r as select pg_temp.decide('a', 'retirar',
  pg_temp.escolhe('a', 'Apresentação sintética', 'Curso um', 'Pacote sintético 1'), campos => array['apresentacao', 'cursos', 'descricao_pacote']) as r;
select is((select concat_ws(' | ', p.apresentacao is null, p.onde_trabalhei, p.cursos::text) from public.profissional p where p.id = pg_temp.id(112)),
          't | Casa sintética 12 | {"Curso dois sintético"}', 'E1');
select is((select string_agg(concat_ws(' ', f.n, coalesce(s.descricao_pacote, '-'), coalesce(s.inclui, '-')), ' | ' order by f.n)
             from public.profissional_servico s join funcoes f on f.id = s.funcao_id where s.profissional_id = pg_temp.id(112)),
          '1 - - | 2 Pacote sintético 2 Inclui sintético 2', 'E2');
select is(pg_temp.original('a') - 'servicos', '{"apresentacao": "Apresentação sintética 12", "cursos": ["Curso um sintético"], "por_pedaco": true, "parte": true}'::jsonb,
          'E3');
select is((select count(*)::int from jsonb_object_keys(pg_temp.original('a') -> 'servicos')), 1, 'E4');
select is((select string_agg(t, ' | ') from privado.textos_retirados(pg_temp.esc('a'), 'cursos') t), 'Curso um sintético',
          'E5');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc('a')) -> 'pedacos',
          jsonb_build_object('apresentacao', true, 'onde_trabalhei', false, 'cursos', 1, 'voltou_o_resto', false, 'servicos', jsonb_build_array((select nome from funcoes where n = 1))),
          'E6');
select is(privado.dados_do_email_da_decisao('conteudo_escondido', pg_temp.esc('a')), null, 'E7');
select is(pg_temp.lista('a'), null, 'E8');

-- ── F ──
update public.profissional set cursos = array['Curso dois sintético', 'Curso três sintético'] where id = pg_temp.id(112);
select lives_ok($$ select pg_temp.devolve('a') $$, 'F1');
select is((select concat_ws(' | ', p.apresentacao, p.onde_trabalhei, p.cursos::text) from public.profissional p where p.id = pg_temp.id(112)),
          'Apresentação sintética 12 | Casa sintética 12 | {"Curso dois sintético","Curso três sintético","Curso um sintético"}',
          'F2');
select is((select count(*)::int from public.profissional_servico s where s.profissional_id = pg_temp.id(112) and s.descricao_pacote is not null and s.inclui is not null), 2,
          'F3');
select pg_temp.denuncia('curso', 38, 15);
select pg_temp.dizer('curso');
select pg_temp.decide('curso', 'retirar', pg_temp.escolhe('curso', 'Curso um'));
select pg_temp.devolve('curso');
select is((select p.cursos::text from public.profissional p where p.id = pg_temp.id(115)), '{"Curso dois sintético","Curso um sintético"}',
          'F4');

-- ── G ──
select pg_temp.denuncia('urgente', 39, 16, 'conteudo_intimo', 'texto_perfil');
select is(pg_temp.perfil(16), '{}'::jsonb, 'G1');
select is(pg_temp.lista('urgente'), null, 'G2');
select pg_temp.decide('urgente', 'retirar', 'apresentacao:nada', 'conteudo_intimo');
select is(pg_temp.original('urgente') ? 'por_pedaco', false, 'G3');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc('urgente')) -> 'pedacos', null, 'G4');
select pg_temp.devolve('urgente');
select is(pg_temp.perfil(16), (select texto from antes where n = 16), 'G5');
select pg_temp.denuncia('separa', 41, 17, 'assedio', 'texto_perfil');
select lives_ok($$ select privado.operacao_separar_denuncia(pg_temp.oc('separa'), 'Separação sintética do teste', pg_temp.id(3), true) $$,
                'G6');
select is(pg_temp.perfil(17), '{}'::jsonb, 'G7');
-- ── I ──
select pg_temp.denuncia('solta', 43, 19, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('solta'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('solta'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select is(pg_temp.perfil(19), '{}'::jsonb, 'I1');
select matches(pg_temp.lista('solta'), '^1\. Apresentação: Apresentação sintética 19', 'I2');
select is(pg_temp.recusa(pg_temp.sql_decide('solta', 'retirar')), 'campo_obrigatorio pedacos', 'I3');
select pg_temp.decide('solta', 'retirar', pg_temp.escolhe('solta', 'Curso um'));
select is(pg_temp.perfil(19), (select jsonb_set(texto, '{cursos}', '["Curso dois sintético"]') from antes where n = 19),
          'I4');
select is(pg_temp.original('solta'), '{"cursos": ["Curso um sintético"], "por_pedaco": true, "parte": true, "voltou_o_resto": true}'::jsonb, 'I5');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc('solta')) #> '{pedacos,voltou_o_resto}', 'true'::jsonb, 'I10');
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc('solta')) -> 'parte', 'true'::jsonb, 'I11');
select lives_ok($$ select pg_temp.devolve('solta') $$, 'I6');
select is((select p.cursos::text from public.profissional p where p.id = pg_temp.id(119)), '{"Curso dois sintético","Curso um sintético"}',
          'I7');

select pg_temp.denuncia('prazo', 44, 20, 'conteudo_intimo', 'texto_perfil');
select pg_temp.denuncia('junto', 45, 20, 'assedio', 'texto_perfil');
select is(pg_temp.lista('junto'), null, 'I8');
update privado.denuncia_detalhe set escondido_id = pg_temp.esc('prazo') where ocorrencia_id = pg_temp.oc('junto');
select is((select string_agg(v.chave, '') || E'\n' || string_agg(v.linha, E'\n' order by v.n) from privado.operacao_ver_texto_do_perfil(pg_temp.oc('junto'), pg_temp.id(3)) v),
          E'\n1. Apresentação: Apresentação sintética 20 | não dá para saber se mudou\n2. Onde já trabalhei: Casa sintética 20 | não dá para saber se mudou\n3. Curso: Curso dois sintético | não dá para saber se mudou\n4. Curso: Curso um sintético | não dá para saber se mudou\n5. Serviço auxiliar de bar: descrição: Pacote sintético 1 | o que inclui: Inclui sintético 1 | não dá para saber se mudou\n6. Serviço auxiliar de cozinha: descrição: Pacote sintético 2 | o que inclui: Inclui sintético 2 | não dá para saber se mudou\nNesta denúncia não se escolhe pedaço.', 'I9');
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.oc('prazo'), pg_temp.id(3), 'conheco');
select is(pg_temp.recusa(format('select count(*)::text from privado.operacao_ver_texto_do_perfil(%L, %L)', pg_temp.oc('junto'), pg_temp.id(3))), 'sem_permissao operador_id', 'I12');
delete from privado.equipe_passagem where ocorrencia_id = pg_temp.oc('prazo') and usuario_id = pg_temp.id(3);

select pg_temp.denuncia('tudo', 46, 21, 'assedio', 'texto_perfil');
select pg_temp.decide('tudo', 'retirar', pg_temp.escolhe('tudo', ': '));
select is(privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.oc('tudo')) -> 'parte', null, 'J1');
select is(privado.dados_do_email_da_decisao('decisao_conteudo', pg_temp.esc('tudo')) #> '{pedacos,voltou_o_resto}', 'false'::jsonb, 'J2');

insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo) values (pg_temp.id(703), 'denuncia', pg_temp.id(47), pg_temp.id(22), 'conteudo_intimo');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, papel) values (pg_temp.id(703), 'texto_perfil', 'outra_pessoa');
insert into caso values ('sem_automatico', pg_temp.id(703));
select is(pg_temp.lista('sem_automatico'), null, 'J3');
select pg_temp.decide('sem_automatico', 'retirar', '', 'conteudo_intimo');
select is(pg_temp.perfil(22), '{}'::jsonb, 'J4');

-- ── K ──
create function pg_temp.solta(k text, quem int, alvo int) returns void language plpgsql as $$
begin
  perform pg_temp.denuncia(k, quem, alvo, 'assedio', 'texto_perfil');
  perform privado.operacao_separar_denuncia(pg_temp.oc(k), 'Separação sintética do teste', pg_temp.id(3), true);
  perform privado.operacao_marcar_menor(pg_temp.oc(k), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3));
end $$;
create function pg_temp.apagou(alvo int) returns void language sql as
  $$ select privado.marcar_texto_apagado(pg_temp.id(100 + alvo), array['apresentacao']) $$;

select pg_temp.solta('apagou', 50, 23);
select pg_temp.apagou(23);
select pg_temp.decide('apagou', 'retirar', pg_temp.escolhe('apagou', 'Curso um'));
select is((select apresentacao from public.profissional where id = pg_temp.id(123)), null, 'K1');

select pg_temp.solta('trocou', 51, 24);
update public.profissional set apresentacao = 'Apresentação nova', cursos = array['Curso novo'] where id = pg_temp.id(124);
update public.profissional_servico s set descricao_pacote = 'Pacote novo' from funcoes f where f.id = s.funcao_id and f.n = 1 and s.profissional_id = pg_temp.id(124);
select pg_temp.decide('trocou', 'retirar', pg_temp.escolhe('trocou', 'Onde já'));
select is((select concat_ws(' | ', apresentacao, cursos::text) from public.profissional where id = pg_temp.id(124)),
          'Apresentação nova | {"Curso novo","Curso um sintético","Curso dois sintético"}', 'K2');
select is((select concat_ws(' ', coalesce(s.descricao_pacote, '-'), coalesce(s.inclui, '-')) from public.profissional_servico s join funcoes f on f.id = s.funcao_id
            where s.profissional_id = pg_temp.id(124) and f.n = 1), 'Pacote novo -', 'K3');

select pg_temp.solta('nada', 52, 25);
update public.profissional set apresentacao = 'Apresentação nova' where id = pg_temp.id(125);
select pg_temp.decide('nada', 'retirar', (select string_agg(v.chave, ',') from privado.operacao_ver_texto_do_perfil(pg_temp.oc('nada'), pg_temp.id(3)) v
                                           where v.linha not like '%Apresentação%'));
select is(pg_temp.original('nada') ? 'voltou_o_resto', false, 'K4');

select pg_temp.solta('ordem_depois', 53, 26);
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('ordem_depois'), 'oficio sintetico 1068', null, pg_temp.id(3)) \g /dev/null
update public.profissional set apresentacao = 'Apresentação nova' where id = pg_temp.id(126);
select pg_temp.decide('ordem_depois', 'retirar', pg_temp.escolhe('ordem_depois', 'Curso um'));
select is((select e.copia_sob_ordem #>> '{original,apresentacao}' from privado.conteudo_escondido e where e.id = pg_temp.esc('ordem_depois')),
          'Apresentação sintética 26', 'K5');

select pg_temp.denuncia('ordem_antes', 54, 27, 'assedio', 'texto_perfil');
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('ordem_antes'), 'oficio sintetico 1068 b', null, pg_temp.id(3)) \g /dev/null
select privado.operacao_separar_denuncia(pg_temp.oc('ordem_antes'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('ordem_antes'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select pg_temp.decide('ordem_antes', 'retirar', pg_temp.escolhe('ordem_antes', 'Curso um'));
select is((select e.copia_sob_ordem #>> '{original,onde_trabalhei}' from privado.conteudo_escondido e where e.id = pg_temp.esc('ordem_antes')),
          'Casa sintética 27', 'K6');

select pg_temp.solta('idade', 55, 28);
select pg_temp.denuncia('idade_outra', 56, 28, 'outro', 'texto_perfil');
update privado.denuncia_detalhe set parece_menor = 'nao_sei' where ocorrencia_id = pg_temp.oc('idade_outra');
select is(pg_temp.recusa(pg_temp.sql_decide('idade', 'retirar', pg_temp.escolhe('idade', 'Curso um'))), 'marque_antes pedacos',
          'K7');
select is(pg_temp.perfil(28), '{}'::jsonb, 'K8');
select lives_ok($$ select pg_temp.decide('idade', 'retirar', pg_temp.escolhe('idade', ': ')) $$, 'K9');
select pg_temp.solta('analisada', 57, 29);
select pg_temp.denuncia('analisada_outra', 58, 29, 'outro', 'texto_perfil');
update privado.denuncia_detalhe set parece_menor = 'nao_sei' where ocorrencia_id = pg_temp.oc('analisada_outra');
select is(pg_temp.lista('analisada_outra'), null, 'K10');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo) values (pg_temp.oc('analisada_outra'), 'nao_menor', pg_temp.id(3), privado.agora(), 'Olhado, caso sintético');
select lives_ok($$ select pg_temp.decide('analisada', 'retirar', pg_temp.escolhe('analisada', 'Curso um')) $$, 'K11');

create function pg_temp.duas(a text, b text, quem int, alvo int) returns void language plpgsql as $$
begin
  perform pg_temp.denuncia(a, quem, alvo, 'assedio', 'texto_perfil');
  perform pg_temp.decide(a, 'retirar', pg_temp.escolhe(a, 'Apresentação'));
  perform pg_temp.denuncia(b, quem + 1, alvo, 'assedio', 'texto_perfil');
  perform pg_temp.decide(b, 'retirar', pg_temp.escolhe(b, 'Curso um'));
end $$;
select pg_temp.duas('um_a', 'um_b', 66, 60);
select lives_ok($$ select pg_temp.devolve('um_a'); select pg_temp.devolve('um_b') $$, 'K12');
select ok((select pg_temp.perfil(60) - 'cursos' = a.texto - 'cursos' and pg_temp.perfil(60) -> 'cursos' @> (a.texto -> 'cursos')
             and jsonb_array_length(pg_temp.perfil(60) -> 'cursos') = 2 from antes a where a.n = 60), 'K13');
select pg_temp.duas('dois_a', 'dois_b', 63, 61);
select lives_ok($$ select pg_temp.devolve('dois_b'); select pg_temp.devolve('dois_a') $$, 'K14');
select is((select p.apresentacao from public.profissional p where p.id = pg_temp.id(161)), 'Apresentação sintética 61', 'K15');

update public.profissional set cursos = array['C1', 'C2', 'C3', 'C4', 'C5'] where id = pg_temp.id(162);
select pg_temp.denuncia('cheio', 65, 62, 'assedio', 'texto_perfil');
select pg_temp.decide('cheio', 'retirar', pg_temp.escolhe('cheio', 'C1', 'C2'));
update public.profissional set cursos = array['C3', 'C4', 'C5', 'C6'] where id = pg_temp.id(162);
select pg_temp.devolve('cheio');
select is((select e.nao_voltou -> 'cursos' from privado.conteudo_escondido e where e.id = pg_temp.esc('cheio')), '["C2"]'::jsonb,
          'K16');

-- ── L ──
update privado.recurso set ligado = true where chave = 'perfil_rico';
create function pg_temp.a_pessoa(n int, sql text) returns void language plpgsql as $$
begin
  perform pg_temp.como(n);
  set local role authenticated;
  execute sql;
  reset role;
  perform pg_temp.como(null);
end $$;

select pg_temp.denuncia('servico', 80, 70, 'assedio', 'texto_perfil');
select pg_temp.decide('servico', 'retirar', pg_temp.escolhe('servico', 'Pacote sintético 1'));
update public.profissional_servico s set descricao_pacote = 'Pacote novo' from funcoes f where f.id = s.funcao_id and f.n = 1 and s.profissional_id = pg_temp.id(170);
select pg_temp.devolve('servico');
select is((select concat_ws(' ', s.descricao_pacote, coalesce(s.inclui, '-')) from public.profissional_servico s join funcoes f on f.id = s.funcao_id
            where s.profissional_id = pg_temp.id(170) and f.n = 1), 'Pacote novo -', 'L1');

select pg_temp.denuncia('removido', 81, 71, 'assedio', 'texto_perfil');
select pg_temp.decide('removido', 'retirar', pg_temp.escolhe('removido', 'Pacote sintético 1'));
select pg_temp.a_pessoa(71, $$ select public.definir_servicos('[]'::jsonb) $$);
insert into public.profissional_servico (profissional_id, funcao_id, unidade) select pg_temp.id(171), f.id, 'pacote' from funcoes f where f.n = 1;
select pg_temp.devolve('removido');
select is((select count(*)::int from public.profissional_servico s where s.profissional_id = pg_temp.id(171) and (s.descricao_pacote is not null or s.inclui is not null)), 0,
          'L2');

select pg_temp.denuncia('limpo', 82, 72, 'assedio', 'texto_perfil');
select pg_temp.decide('limpo', 'retirar', pg_temp.escolhe('limpo', 'Apresentação'));
select pg_temp.a_pessoa(72, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": "Escrita na análise"}'::jsonb) $$);
select pg_temp.a_pessoa(72, $$ select public.atualizar_apresentacao_profissional('{"apresentacao": null, "onde_trabalhei": "Casa nova"}'::jsonb) $$);
select pg_temp.devolve('limpo');
select is((select concat_ws(' | ', coalesce(nullif(apresentacao, ''), '-'), onde_trabalhei) from public.profissional where id = pg_temp.id(172)), '- | Casa nova',
          'L3');

select pg_temp.denuncia('lista', 83, 73, 'assedio', 'texto_perfil');
select pg_temp.decide('lista', 'retirar', pg_temp.escolhe('lista', 'Curso um'));
select pg_temp.a_pessoa(73, $$ select public.atualizar_apresentacao_profissional('{"cursos": ["Curso novo"]}'::jsonb) $$);
select pg_temp.devolve('lista');
select is((select p.cursos::text from public.profissional p where p.id = pg_temp.id(173)), '{"Curso novo","Curso um sintético"}', 'L4');
select is((select e.nao_voltou from privado.conteudo_escondido e where e.id = pg_temp.esc('lista')), null, 'L5');

select pg_temp.solta('copia', 84, 74);
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('copia'), 'oficio sintetico 1068 l', null, pg_temp.id(3)) \g /dev/null
update public.profissional set apresentacao = 'Apresentação nova' where id = pg_temp.id(174);
select pg_temp.decide('copia', 'retirar', pg_temp.escolhe('copia', 'Curso um'));
select pg_temp.devolve('copia');
select is((select e.copia_sob_ordem #>> '{original,apresentacao}' from privado.conteudo_escondido e where e.id = pg_temp.esc('copia')),
          'Apresentação sintética 74', 'L6');

select pg_temp.denuncia('volta_idade', 85, 75, 'assedio', 'texto_perfil');
select pg_temp.decide('volta_idade', 'retirar', pg_temp.escolhe('volta_idade', 'Apresentação'));
select pg_temp.denuncia('volta_idade_outra', 86, 75, 'outro', 'texto_perfil');
update privado.denuncia_detalhe set parece_menor = 'nao_sei', escondido_id = pg_temp.esc('volta_idade') where ocorrencia_id = pg_temp.oc('volta_idade_outra');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id = pg_temp.oc('volta_idade_outra');
select throws_like($$ select pg_temp.devolve('volta_idade') $$, '%marque_antes%', 'L7');
update privado.denuncia_detalhe set parece_menor = 'nao' where ocorrencia_id = pg_temp.oc('volta_idade_outra');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo) values (pg_temp.oc('volta_idade_outra'), 'indicio', pg_temp.id(3), privado.agora(), 'Olhado, caso sintético');
select ok(privado.suspeita_de_menor_no_texto(pg_temp.esc('volta_idade')), 'L8');
update privado.guarda_menor set marca = 'nao_menor' where ocorrencia_id = pg_temp.oc('volta_idade_outra');
select lives_ok($$ select pg_temp.devolve('volta_idade') $$, 'L9');

select pg_temp.solta('sobra', 87, 76);
update public.profissional set cursos = array['Novo 1', 'Novo 2', 'Novo 3', 'Novo 4', 'Novo 5'] where id = pg_temp.id(176);
select pg_temp.decide('sobra', 'retirar', pg_temp.escolhe('sobra', 'Curso um'));
create function pg_temp.antes_de(k text) returns jsonb language sql as
  $$ select e.nao_voltou -> 'antes' from privado.conteudo_escondido e where e.id = pg_temp.esc(k) $$;
select is(pg_temp.antes_de('sobra') #> '{texto,cursos}', '["Curso dois sintético"]'::jsonb, 'L10');
select set_config('frila.agora', '2027-01-12 12:00:00+00', true);
select pg_temp.devolve('sobra');
select is(pg_temp.antes_de('sobra') #> '{texto,cursos}', '["Curso dois sintético"]'::jsonb, 'N1');
select is((pg_temp.antes_de('sobra') ->> 'ate')::timestamptz, timestamptz '2027-01-26 12:00:00+00', 'N2');
select ok(not (select cursos from public.profissional where id = pg_temp.id(176)) && array['Curso dois sintético'], 'N3');
select set_config('frila.agora', '2027-01-27 12:00:00+00', true);
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.antes_de('sobra'), null, 'L11');
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

select pg_temp.denuncia('versao_a', 88, 77, 'assedio', 'texto_perfil');
select pg_temp.decide('versao_a', 'retirar', pg_temp.escolhe('versao_a', 'Apresentação'));
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo) values (pg_temp.oc('versao_a'), 'indicio', pg_temp.id(3), privado.agora(), 'Olhado, caso sintético');
update public.profissional set apresentacao = 'Versão nova sintética' where id = pg_temp.id(177);
select pg_temp.denuncia('versao_b', 89, 77, 'assedio', 'texto_perfil');
select pg_temp.decide('versao_b', 'retirar', pg_temp.escolhe('versao_b', 'Versão nova'));
select ok(not privado.suspeita_de_menor_no_texto(pg_temp.esc('versao_b')), 'L12');
update privado.conteudo_escondido set original = original || jsonb_build_object('apresentacao', 'Apresentação sintética 77') where id = pg_temp.esc('versao_b');
select ok(privado.suspeita_de_menor_no_texto(pg_temp.esc('versao_b')), 'L13');

-- ── M ──
create function pg_temp.iphone_muda_idioma(n int) returns void language plpgsql as $$
declare v jsonb;
begin
  select jsonb_build_object('apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'experiencia_faixa', p.experiencia_faixa,
    'cursos', coalesce(to_jsonb(p.cursos), '[]'), 'idiomas', jsonb_build_array('ingles')) into v from public.profissional p where p.id = pg_temp.id(100 + n);
  perform pg_temp.a_pessoa(n, format('select public.atualizar_apresentacao_profissional(%L::jsonb)', v));
end $$;
create function pg_temp.web_preenche_um(n int) returns void language plpgsql as $$
declare v jsonb;
begin
  select jsonb_build_object('apresentacao', p.apresentacao, 'onde_trabalhei', 'Casa nova sintética') into v from public.profissional p where p.id = pg_temp.id(100 + n);
  perform pg_temp.a_pessoa(n, format('select public.atualizar_apresentacao_profissional(%L::jsonb)', v));
end $$;
create function pg_temp.muda_preco(n int) returns void language plpgsql as $$
declare v jsonb;
begin
  select jsonb_agg(case when s.descricao_pacote is null
           then jsonb_build_object('funcao_id', s.funcao_id, 'unidade', 'hora', 'valor_centavos', 9000, 'inclui', coalesce(s.inclui, ''))
           else jsonb_build_object('funcao_id', s.funcao_id, 'unidade', 'pacote', 'valor_centavos', 9000, 'descricao_pacote', s.descricao_pacote, 'inclui', s.inclui) end)
    into v from public.profissional_servico s where s.profissional_id = pg_temp.id(100 + n);
  perform pg_temp.a_pessoa(n, format('select public.definir_servicos(%L::jsonb)', v));
end $$;
create function pg_temp.esperado(n int, troca jsonb default '{}') returns jsonb language sql as $$ select texto || troca from antes where antes.n = esperado.n $$;

select pg_temp.denuncia('m1', 91, 63, 'violencia_mulher', 'texto_perfil');
select pg_temp.iphone_muda_idioma(63);
select pg_temp.decide('m1', 'manter');
select is(pg_temp.perfil(63), pg_temp.esperado(63), 'M1');
select pg_temp.denuncia('m2', 92, 64, 'violencia_mulher', 'texto_perfil');
select pg_temp.web_preenche_um(64);
select pg_temp.decide('m2', 'manter');
select is(pg_temp.perfil(64), pg_temp.esperado(64, '{"onde_trabalhei": "Casa nova sintética"}'), 'M2');
select pg_temp.denuncia('m3', 93, 65, 'violencia_mulher', 'texto_perfil');
select pg_temp.muda_preco(65);
select pg_temp.decide('m3', 'manter');
select is(pg_temp.perfil(65), pg_temp.esperado(65), 'M3');

select pg_temp.solta('m4', 94, 66);
select pg_temp.iphone_muda_idioma(66);
select pg_temp.decide('m4', 'retirar', pg_temp.escolhe('m4', 'Curso um'));
select is(pg_temp.perfil(66), pg_temp.esperado(66, '{"cursos": ["Curso dois sintético"]}'), 'M4');
select pg_temp.solta('m5', 95, 67);
select pg_temp.web_preenche_um(67);
select pg_temp.decide('m5', 'retirar', pg_temp.escolhe('m5', 'Curso um'));
select is(pg_temp.perfil(67), pg_temp.esperado(67, '{"cursos": ["Curso dois sintético"], "onde_trabalhei": "Casa nova sintética"}'), 'M5');
select pg_temp.solta('m6', 96, 68);
select pg_temp.muda_preco(68);
select pg_temp.decide('m6', 'retirar', pg_temp.escolhe('m6', 'Curso um'));
select is(pg_temp.perfil(68), pg_temp.esperado(68, '{"cursos": ["Curso dois sintético"]}'), 'M6');

select pg_temp.denuncia('m7', 97, 69, 'assedio', 'texto_perfil');
select pg_temp.decide('m7', 'retirar', pg_temp.escolhe('m7', 'Apresentação'));
select pg_temp.iphone_muda_idioma(69);
select pg_temp.devolve('m7');
select is(pg_temp.perfil(69), pg_temp.esperado(69), 'M7');
select pg_temp.denuncia('m8', 98, 78, 'assedio', 'texto_perfil');
select pg_temp.decide('m8', 'retirar', pg_temp.escolhe('m8', 'Apresentação'));
select pg_temp.web_preenche_um(78);
select pg_temp.devolve('m8');
select is(pg_temp.perfil(78), pg_temp.esperado(78, '{"onde_trabalhei": "Casa nova sintética"}'), 'M8');
select pg_temp.denuncia('m9', 99, 79, 'assedio', 'texto_perfil');
select pg_temp.decide('m9', 'retirar', pg_temp.escolhe('m9', 'Pacote sintético 1'));
select pg_temp.muda_preco(79);
select pg_temp.devolve('m9');
select is(pg_temp.perfil(79), pg_temp.esperado(79), 'M9');

-- ── N ──
select pg_temp.denuncia('funcao', 40, 80, 'assedio', 'texto_perfil');
select pg_temp.decide('funcao', 'retirar', pg_temp.escolhe('funcao', 'Pacote sintético 1'));
create function pg_temp.troca_funcoes(p int) returns void language plpgsql as $$
begin
  perform pg_temp.a_pessoa(p, format('select public.atualizar_perfil_profissional(funcoes => array[%L]::uuid[])', (select id from funcoes where funcoes.n = 2)));
  perform pg_temp.a_pessoa(p, format('select public.atualizar_perfil_profissional(funcoes => array[%L,%L]::uuid[])',
    (select id from funcoes where funcoes.n = 1), (select id from funcoes where funcoes.n = 2)));
  insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos)
  select pg_temp.id(100 + p), id, 'hora', 5000 from funcoes where funcoes.n = 1;
end $$;
create function pg_temp.textos_do_servico(p int, f int) returns text language sql as $$
  select concat_ws(' / ', coalesce(s.descricao_pacote, '-'), coalesce(s.inclui, '-')) from public.profissional_servico s join funcoes x on x.id = s.funcao_id
   where s.profissional_id = pg_temp.id(100 + p) and x.n = f $$;
select pg_temp.troca_funcoes(80);
select pg_temp.devolve('funcao');
select is(pg_temp.textos_do_servico(80, 1), '- / -', 'N4');
select pg_temp.denuncia('funcao_m', 41, 81, 'violencia_mulher', 'texto_perfil');
select pg_temp.troca_funcoes(81);
select pg_temp.decide('funcao_m', 'manter');
select is(pg_temp.textos_do_servico(81, 1) || ' | ' || pg_temp.textos_do_servico(81, 2), '- / - | Pacote sintético 2 / Inclui sintético 2',
  'N5');

select pg_temp.denuncia('maiuscula', 42, 82, 'violencia_mulher', 'texto_perfil');
select pg_temp.a_pessoa(82, format('select public.definir_servicos(%L::jsonb)', (select jsonb_agg(jsonb_build_object('funcao_id', upper(s.funcao_id::text),
  'unidade', 'hora', 'valor_centavos', 9000)) from public.profissional_servico s where s.profissional_id = pg_temp.id(182))));
select pg_temp.decide('maiuscula', 'manter');
select is(pg_temp.textos_do_servico(82, 1), 'Pacote sintético 1 / Inclui sintético 1', 'N6');

insert into privado.conteudo_escondido (conteudo, referencia, original)
values ('texto_perfil', pg_temp.id(183), '{"apresentacao": "Apresentação sintética 83"}');
update public.profissional set apresentacao = null, onde_trabalhei = null, cursos = null where id = pg_temp.id(183);
update public.profissional_servico set descricao_pacote = null, inclui = null where profissional_id = pg_temp.id(183);
update privado.conteudo_escondido set classificacao = 'crianca' where referencia = pg_temp.id(183);
select pg_temp.denuncia('velho_b', 44, 83, 'violencia_mulher', 'texto_perfil');
update privado.denuncia_detalhe set escondido_id = null where ocorrencia_id = pg_temp.oc('velho_b');
select throws_like($$ select pg_temp.decide('velho_b', 'manter') $$, '%marque_antes%', 'N7');

create function pg_temp.dois_casos(a text, c text, quem int, alvo int) returns void language plpgsql as $$
begin
  perform set_config('frila.agora', '2027-01-11 12:00:00+00', true);
  perform pg_temp.denuncia(a, quem, alvo, 'assedio', 'texto_perfil');
  perform privado.operacao_separar_denuncia(pg_temp.oc(a), 'Separação sintética do teste', pg_temp.id(3), true);
  update public.profissional set apresentacao = 'Texto escrito depois' where id = pg_temp.id(100 + alvo);
  perform set_config('frila.agora', '2027-01-11 13:00:00+00', true);
  perform pg_temp.denuncia(c, quem + 1, alvo, 'assedio', 'texto_perfil');
  perform privado.operacao_separar_denuncia(pg_temp.oc(c), 'Separação sintética do teste', pg_temp.id(3), true);
  perform set_config('frila.agora', '2027-01-11 14:00:00+00', true);
end $$;
create function pg_temp.sql_marca(k text) returns text language sql as
  $$ select format('select privado.operacao_marcar_menor(%L, ''nao_menor'', ''Não é criança nem adolescente'', %L)', pg_temp.oc(k), pg_temp.id(3)) $$;
create function pg_temp.voltou(k text) returns boolean language sql as
  $$ select devolvido_em is not null from privado.conteudo_escondido where id = pg_temp.esc(k) $$;
select pg_temp.dois_casos('um', 'dois', 45, 84);
select lives_ok(pg_temp.sql_marca('um'), 'N8');
select ok(not pg_temp.voltou('um'), 'N9');
select lives_ok(pg_temp.sql_marca('dois'), 'N10');
select ok(not pg_temp.voltou('um') and not pg_temp.voltou('dois'), 'N11');
select pg_temp.dois_casos('tres', 'quatro', 47, 85);
update privado.denuncia_urgente_chave set ligada = false where unica;
select lives_ok(pg_temp.sql_marca('quatro'), 'N12');
select ok(not pg_temp.voltou('quatro'), 'N13');
select lives_ok(pg_temp.sql_marca('tres'), 'N14');
select ok(pg_temp.voltou('tres') and pg_temp.voltou('quatro'), 'N15');
select is((select apresentacao from public.profissional where id = pg_temp.id(185)), 'Texto escrito depois', 'N16');
update privado.denuncia_urgente_chave set ligada = true where unica;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

select pg_temp.denuncia('classificado', 49, 86, 'assedio', 'texto_perfil');
select pg_temp.decide('classificado', 'retirar', pg_temp.escolhe('classificado', 'Apresentação'));
select ok(not privado.suspeita_de_menor_no_texto(pg_temp.esc('classificado')), 'O1');
select set_config('frila.troca_de_classificacao', 'liberacao', true);
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.esc('classificado');
select set_config('frila.troca_de_classificacao', '', true);
select ok(privado.suspeita_de_menor_no_texto(pg_temp.esc('classificado')), 'O2');
select throws_like($$ select pg_temp.devolve('classificado') $$, '%', 'O3');
select is((select apresentacao from public.profissional where id = pg_temp.id(186)), null, 'O4');

-- ── P ──
create function pg_temp.guardado_antes(k text) returns jsonb language sql as
  $$ select e.nao_voltou -> 'antes' from privado.conteudo_escondido e where e.id = pg_temp.esc(k) $$;
create function pg_temp.tem_trecho(k text, trecho text) returns boolean language sql as
  $$ select exists (select 1 from privado.trechos_do_escondido(
       (select m.id from privado.ordem_de_autoridade m where m.alvo_id = pg_temp.oc(k) limit 1), pg_temp.esc(k)) t where t.texto = trecho) $$;
create function pg_temp.roda_rotina(em text) returns void language sql as $$
  select set_config('frila.agora', em, true); select privado.apagar_conteudo_retirado_vencido(); select set_config('frila.agora', '2027-01-11 12:00:00+00', true) $$;

select pg_temp.solta('depois', 48, 87);
update public.profissional set cursos = array['Novo 1', 'Novo 2', 'Novo 3', 'Novo 4', 'Novo 5'] where id = pg_temp.id(187);
select pg_temp.decide('depois', 'retirar', pg_temp.escolhe('depois', 'Curso um'));
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('depois'), 'oficio sintetico 1068 p', null, pg_temp.id(3)) \g /dev/null
select ok(pg_temp.tem_trecho('depois', 'Curso dois sintético'), 'P1');
select is(privado.guardar_perfil_na_ordem((select id from privado.ordem_de_autoridade where alvo_id = pg_temp.oc('depois') limit 1)), 'completa', 'P2');
create temp table copia as select g.dados from privado.guarda_da_apuracao g
 where g.origem = 'perfil' and g.origem_id = (select id from privado.ordem_de_autoridade where alvo_id = pg_temp.oc('depois') limit 1);
select is((select dados -> 'cursos' from copia) ? 'Curso um sintético', true, 'P18');
select is((select dados -> 'cursos' from copia) ? 'Curso dois sintético', true, 'P19');
select is(privado.escondido_vence_em(pg_temp.esc('depois')), (pg_temp.guardado_antes('depois') ->> 'ate')::timestamptz, 'P20');
savepoint duas_fontes;
update privado.conteudo_escondido set nao_voltou = nao_voltou || jsonb_build_object('cursos', nao_voltou -> 'antes' -> 'texto' -> 'cursos')
 where id = pg_temp.esc('depois');
select is((select count(*)::int from privado.trechos_do_escondido((select id from privado.ordem_de_autoridade where alvo_id = pg_temp.oc('depois') limit 1),
  pg_temp.esc('depois')) t where t.texto = 'Curso dois sintético'), 1, 'P21');
rollback to savepoint duas_fontes;
select pg_temp.roda_rotina('2027-01-27 12:00:00+00');
select ok(pg_temp.guardado_antes('depois') is not null, 'P3');

update privado.denuncia_urgente_chave set ligada = false where unica;
update privado.denuncia_urgente_chave set ligada = true where unica;
select pg_temp.denuncia('sem', 33, 88, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('sem'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
update public.profissional set apresentacao = 'Reescrita' where id = pg_temp.id(188);
select pg_temp.denuncia('com', 34, 89, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('com'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
update public.profissional set apresentacao = 'Reescrita' where id = pg_temp.id(189);
update privado.denuncia_urgente_chave set ligada = false where unica;
select set_config('frila.agora', '2027-01-11 13:00:00+00', true);
select privado.operacao_marcar_menor(pg_temp.oc('sem'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select privado.operacao_marcar_menor(pg_temp.oc('com'), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3)) \g /dev/null
select privado.operacao_marcar_ordem('ocorrencia', pg_temp.oc('com'), 'oficio sintetico 1068 q', null, pg_temp.id(3)) \g /dev/null
select is((pg_temp.guardado_antes('sem') ->> 'ate')::timestamptz, timestamptz '2027-01-26 13:00:00+00', 'P4');
select is(pg_temp.guardado_antes('sem') #>> '{texto,apresentacao}', 'Apresentação sintética 88', 'P5');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Encerrada no teste' where id in (pg_temp.oc('sem'), pg_temp.oc('com'));
select pg_temp.roda_rotina('2027-01-27 12:00:00+00');
select is((select nao_voltou from privado.conteudo_escondido where id = pg_temp.esc('sem')), null, 'P6');
select ok(pg_temp.guardado_antes('com') is not null and pg_temp.tem_trecho('com', 'Apresentação sintética 89'), 'P7');
update privado.denuncia_urgente_chave set ligada = true where unica;

create function pg_temp.tres(n int, ordem int[]) returns boolean language plpgsql as $$
declare
  i int;
  k text := 't' || n;
begin
  update privado.denuncia_urgente_chave set ligada = true where unica;
  for i in 1..3 loop
    perform set_config('frila.agora', '2027-01-11 1' || i || ':00:00+00', true);
    perform pg_temp.denuncia(k || '_' || i, 49 + 3 * (n - 90) + i - 1, n, 'assedio', 'texto_perfil');
    perform privado.operacao_separar_denuncia(pg_temp.oc(k || '_' || i), 'Separação sintética do teste', pg_temp.id(3), true);
    update public.profissional set apresentacao = 'Versão ' || i where id = pg_temp.id(100 + n) and i < 3;
  end loop;
  update privado.denuncia_urgente_chave set ligada = false where unica;
  perform set_config('frila.agora', '2027-01-11 15:00:00+00', true);
  foreach i in array ordem loop
    perform privado.operacao_marcar_menor(pg_temp.oc(k || '_' || i), 'nao_menor', 'Não é criança nem adolescente', pg_temp.id(3));
  end loop;
  perform set_config('frila.agora', '2027-01-11 12:00:00+00', true);
  update privado.denuncia_urgente_chave set ligada = true where unica;
  return (select count(*) = 3 and bool_and(e.devolvido_em is not null) from privado.conteudo_escondido e where e.referencia = pg_temp.id(100 + n))
     and (select apresentacao from public.profissional where id = pg_temp.id(100 + n)) = 'Versão 2';
end $$;
select ok(pg_temp.tres(90, array[1,2,3]), 'P8');
select ok(pg_temp.tres(91, array[1,3,2]), 'P9');
select ok(pg_temp.tres(92, array[2,1,3]), 'P10');
select ok(pg_temp.tres(93, array[2,3,1]), 'P11');
select ok(pg_temp.tres(94, array[3,1,2]), 'P12');
select ok(pg_temp.tres(95, array[3,2,1]), 'P13');

select pg_temp.solta('vigor', 35, 96);
update public.profissional set cursos = array['Novo 1', 'Novo 2', 'Novo 3', 'Novo 4', 'Novo 5'] where id = pg_temp.id(196);
select pg_temp.decide('vigor', 'retirar', pg_temp.escolhe('vigor', 'Curso um'));
select pg_temp.roda_rotina('2027-01-27 12:00:00+00');
select ok(pg_temp.guardado_antes('vigor') is null, 'P14');
savepoint cinco;
select set_config('frila.agora', '2033-02-01 12:00:00+00', true);
select set_config('privado.retencao', 'on', true);
delete from public.ocorrencia where id = pg_temp.oc('vigor');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select privado.apagar_decisoes_vencidas() \g /dev/null
select is((select count(*)::int from privado.conteudo_escondido where id = pg_temp.esc('vigor')), 0, 'P22');
rollback to savepoint cinco;
select pg_temp.denuncia('tirado', 36, 97, 'violencia_mulher', 'texto_perfil');
select pg_temp.a_pessoa(97, $$ select public.atualizar_apresentacao_profissional('{"cursos": ["Curso um sintético", "Curso dois sintético"]}'::jsonb) $$);
select pg_temp.a_pessoa(97, $$ select public.atualizar_apresentacao_profissional('{"cursos": ["Curso dois sintético"]}'::jsonb) $$);
select pg_temp.decide('tirado', 'manter');
select is((select cursos::text from public.profissional where id = pg_temp.id(197)), '{"Curso dois sintético"}', 'P15');
select pg_temp.denuncia('pendente', 37, 98, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('pendente'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select pg_temp.denuncia('duvida', 38, 98, 'outro', 'texto_perfil');
insert into privado.denuncia_detalhe (ocorrencia_id, parece_menor) values (pg_temp.oc('duvida'), 'nao_sei')
  on conflict (ocorrencia_id) do update set parece_menor = excluded.parece_menor;
update privado.denuncia_urgente_chave set ligada = false where unica;
select lives_ok(pg_temp.sql_marca('pendente'), 'P16');
select ok(not pg_temp.voltou('pendente'), 'P17');
update privado.denuncia_urgente_chave set ligada = true where unica;

-- ── Q ──
create function pg_temp.marcar_por(k text, qual text, quem int) returns text language plpgsql as $$
declare r jsonb;
begin
  r := privado.operacao_marcar_menor(pg_temp.oc(k), qual, 'Marca sintética do teste', pg_temp.id(quem));
  return case when r ? 'falta_outra_pessoa' then 'falta' else 'feito' end;
end $$;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n from unnest(array[30, 31]) n;
select pg_temp.denuncia('q1', 39, 30, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('q1'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
select pg_temp.denuncia('q1b', 41, 30, 'assedio', 'texto_perfil');
select privado.operacao_separar_denuncia(pg_temp.oc('q1b'), 'Separação sintética do teste', pg_temp.id(3), true) \g /dev/null
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
select pg_temp.oc(k), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste' from unnest(array['q1', 'q1b']) k;
update privado.denuncia_urgente_chave set ligada = false where unica;
select is(pg_temp.marcar_por('q1', 'nao_menor', 3), 'falta', 'Q1');
select is(pg_temp.marcar_por('q1', 'nao_menor', 4), 'feito', 'Q2');
select ok(not pg_temp.voltou('q1'), 'Q3');
select is(pg_temp.marcar_por('q1b', 'nao_menor', 3), 'feito', 'Q4');
select ok(pg_temp.voltou('q1'), 'Q4b');
select is((select apresentacao from public.profissional where id = pg_temp.id(130)), 'Apresentação sintética 30', 'Q5');
update privado.denuncia_urgente_chave set ligada = true where unica;

select pg_temp.denuncia('q2', 40, 31, 'assedio', 'texto_perfil');
select pg_temp.decide('q2', 'retirar', pg_temp.escolhe('q2', 'Apresentação'));
select set_config('frila.troca_de_classificacao', 'liberacao', true);
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.esc('q2');
select set_config('frila.troca_de_classificacao', '', true);
select throws_like($$ select pg_temp.devolve('q2') $$, '%', 'Q6');
select privado.operacao_corrigir_classificacao(pg_temp.esc('q2'), 'contato', 'Correção sintética do teste', pg_temp.id(3)) \g /dev/null
select privado.operacao_corrigir_classificacao(pg_temp.esc('q2'), 'contato', 'Correção sintética do teste', pg_temp.id(4)) \g /dev/null
select ok(not privado.classificado_como_crianca('texto_perfil', pg_temp.esc('q2')), 'Q7');
select lives_ok($$ select pg_temp.devolve('q2') $$, 'Q8');
select is((select apresentacao from public.profissional where id = pg_temp.id(131)), 'Apresentação sintética 31', 'Q9');

select is(has_function_privilege('authenticated', 'privado.operacao_dizer_que_e_o_texto(uuid, uuid)', 'execute')
          or has_function_privilege('service_role', 'privado.operacao_ver_texto_do_perfil(uuid, uuid)', 'execute'), false, 'H1');

select * from finish();
rollback;
