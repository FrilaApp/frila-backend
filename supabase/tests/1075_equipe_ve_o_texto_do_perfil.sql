-- A equipe vê o texto de perfil a julgar, no ar ou tirado dele (20261225426000). Ids `10750000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1075';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
select plan(9);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10750000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;

-- 10 a 14 são denunciados (perfil 1NN); 31 a 36 denunciam.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1075.invalid', now(), now(), false, false
  from generate_series(10, 39) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional'::public.perfil_conta, 'Conta Sintética ' || n, 'p' || n || '@t1075.invalid',
       '+5561999075' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from generate_series(10, 39) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Apresentação sintética ' || n, 'Casa sintética ' || n, array['Curso sintético ' || n]
  from generate_series(10, 13) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(114), pg_temp.id(14), 'POINT(-47.8822 -15.7852)');
insert into public.profissional_funcao (profissional_id, funcao_id)
select p.id, (select id from public.funcao order by nome limit 1) from public.profissional p where p.id in (pg_temp.id(110), pg_temp.id(111));
insert into public.profissional_servico (profissional_id, funcao_id, unidade, descricao_pacote, inclui)
select p.profissional_id, p.funcao_id, 'pacote', 'Pacote sintético ' || right(p.profissional_id::text, 2), 'Inclui sintético ' || right(p.profissional_id::text, 2)
  from public.profissional_funcao p where p.profissional_id in (pg_temp.id(110), pg_temp.id(111));

create temp table caso (k text primary key, oc uuid);
create function pg_temp.denuncia(k text, quem int, alvo int, motivo text default 'assedio', conteudo text default 'texto_perfil') returns void language plpgsql as $$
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
create function pg_temp.ve(k text) returns jsonb language sql as $$ select privado.equipe_conteudo((select oc from caso c where c.k = ve.k)) $$;
create function pg_temp.campos(k text) returns text language sql as
  $$ select string_agg(x ->> 'rotulo' || ': ' || (x ->> 'texto'), ' | ' order by n) from jsonb_array_elements(pg_temp.ve(k) -> 'campos') with ordinality t (x, n) $$;

-- ── No ar ────────────────────────────────────────────────────────────────────
select pg_temp.denuncia('no_ar', 31, 10);
select is(pg_temp.campos('no_ar'),
          'Apresentação: Apresentação sintética 10 | Onde trabalhei: Casa sintética 10 | Cursos: Curso sintético 10 | Descrição do pacote: Pacote sintético 10 | O que inclui: Inclui sintético 10',
          'A1: o texto a julgar, com os rótulos, só do perfil denunciado');
select is(pg_temp.ve('no_ar') ->> 'de_que_se_trata', 'texto_perfil', 'A2: do que se trata');
select is(pg_temp.ve('no_ar') -> 'no_ar', 'true'::jsonb, 'A3: e que está no ar');
select pg_temp.denuncia('vazio', 32, 14);
select is(pg_temp.ve('vazio') -> 'campos', '[]'::jsonb, 'A4: perfil sem texto não traz campo');

-- ── Fora do ar ───────────────────────────────────────────────────────────────
select pg_temp.denuncia('escondido', 33, 11, 'conteudo_intimo');
update public.profissional set apresentacao = 'Apresentação posterior' where id = pg_temp.id(111);
select is((select apresentacao from public.profissional where id = pg_temp.id(111)), 'Apresentação posterior', 'B1: a pessoa escreveu outra coisa');
select matches(pg_temp.campos('escondido'), '^Apresentação: Apresentação sintética 11 ', 'B2: a equipe segue lendo o original do que saiu');
select is(pg_temp.ve('escondido') ->> 'de_que_se_trata', 'texto_perfil', 'B3: do que se trata');

-- ── Sem o conteúdo dito ──────────────────────────────────────────────────────
select pg_temp.denuncia('sem_conteudo', 34, 12, 'assedio', null);
select is(pg_temp.ve('sem_conteudo') -> 'campos', '[]'::jsonb, 'C1: sem o conteúdo dito, nada muda');
select pg_temp.denuncia('outro_alvo', 35, 13);
select is((select count(*)::int from jsonb_array_elements(pg_temp.ve('outro_alvo') -> 'campos') x where x ->> 'texto' like '%sintétic% 10' or x ->> 'texto' like '%sintétic% 11'),
          0, 'C2: nada de outro perfil');

select * from finish();
rollback;
