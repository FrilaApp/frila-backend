-- Salvar o perfil mantém o que estava guardado (20261225434000). Ids `10800000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1080';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(14);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute sql into r;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética ' || n,
       'c1080-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[8, 11, 12, 13, 14, 15, 21, 22, 23, 24, 25]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8));
update privado.recurso set ligado = true where chave = 'perfil_rico';
insert into public.profissional (id, usuario_id, ponto_base, apresentacao, onde_trabalhei, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', 'Sobre mim sintético', 'Lugares sintéticos', array['Curso um', 'Curso dois']
  from generate_series(11, 15) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + n), f.id from generate_series(11, 15) n cross join public.funcao f where f.nome = 'garçom';
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui)
select pg_temp.id(100 + n), f.id, 'hora', 5000, 'Inclui sintético' from generate_series(11, 15) n cross join public.funcao f where f.nome = 'garçom';

create temp table g (n int primary key, oc uuid);
create function pg_temp.denunciar(n int) returns void language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.como(n + 10, format('select public.denunciar(alvo_tipo => ''profissional'', alvo_id => %L, motivo => ''violencia_mulher'', relato => ''Relato sintético do caso'', chave => %L, conteudo => ''texto_perfil'', parece_menor => ''nao'', papel => ''outra_pessoa'')',
         pg_temp.id(100 + n), gen_random_uuid()));
  insert into g values (n, (r ->> 'ocorrencia_id')::uuid);
end $$;
create function pg_temp.salva(n int, pedido jsonb) returns void language plpgsql as $$
begin
  perform pg_temp.como(n, format('select public.atualizar_apresentacao_profissional(%L)', pedido));
end $$;
create function pg_temp.marcas(n int) returns text[] language sql as
  $$ select e.apagado from g join privado.denuncia_detalhe d on d.ocorrencia_id = g.oc join privado.conteudo_escondido e on e.id = d.escondido_id where g.n = marcas.n $$;
create function pg_temp.perfil(n int) returns text language sql as
  $$ select concat_ws('|', coalesce(p.apresentacao, '-'), coalesce(p.onde_trabalhei, '-'), coalesce(p.cursos::text, '-'), coalesce(s.inclui, '-'))
       from public.profissional p join public.profissional_servico s on s.profissional_id = p.id where p.id = pg_temp.id(100 + n) $$;
-- A equipe mantém: pede, e confirma com o código da prévia. Onde a lista tem versão, ela vai junto.
create function pg_temp.manter(n int) returns jsonb language plpgsql as $$
declare
  v_oc uuid := (select oc from g where g.n = manter.n);
  r jsonb;
begin
  if to_regprocedure('privado.versao_do_texto_do_perfil(uuid)') is not null then
    execute 'select set_config(''frila.versao_do_texto'', coalesce(privado.versao_do_texto_do_perfil($1), ''''), true)' using v_oc;
  end if;
  r := privado.operacao_decidir_denuncia(ocorrencia_id => v_oc, decisao => 'manter', motivo => 'O texto está dentro das regras', operador_id => pg_temp.id(8));
  if r ->> 'confirmada' = 'false' then
    r := privado.operacao_decidir_denuncia(ocorrencia_id => v_oc, decisao => 'manter', motivo => 'O texto está dentro das regras', operador_id => pg_temp.id(8), confirmacao => r ->> 'confirmacao');
  end if;
  return r;
end $$;
create temp table inteiro as select pg_temp.perfil(11) as t;

select pg_temp.denunciar(n) from generate_series(11, 15) n \g /dev/null

select pg_temp.salva(11, '{"apresentacao": null, "onde_trabalhei": null, "experiencia_faixa": null, "cursos": [], "idiomas": []}');
select is(pg_temp.marcas(11), '{}'::text[], 'P1');
select pg_temp.manter(11) \g /dev/null
select is(pg_temp.perfil(11), (select t from inteiro), 'P2');

select pg_temp.salva(12, '{"apresentacao": null, "onde_trabalhei": null}');
select is(pg_temp.marcas(12), '{}'::text[], 'P3');
select pg_temp.manter(12) \g /dev/null
select is(pg_temp.perfil(12), (select t from inteiro), 'P4');

select pg_temp.salva(13, '{"apresentacao": "Texto escrito agora"}');
select pg_temp.salva(13, '{"apresentacao": null, "idiomas": []}');
select is(pg_temp.marcas(13), array['apresentacao'], 'P5');
select pg_temp.manter(13) \g /dev/null
select is(pg_temp.perfil(13), '-|Lugares sintéticos|{"Curso um","Curso dois"}|Inclui sintético', 'P6');

select pg_temp.salva(14, '{"onde_trabalhei": "Lugar novo", "cursos": []}');
select is(pg_temp.marcas(14), array['onde_trabalhei'], 'P7');
select pg_temp.manter(14) \g /dev/null
select is(pg_temp.perfil(14), 'Sobre mim sintético|Lugar novo|{"Curso um","Curso dois"}|Inclui sintético', 'P8');

select pg_temp.salva(15, '{"cursos": ["Curso novo"]}');
select pg_temp.salva(15, '{"cursos": []}');
select is(pg_temp.marcas(15), array['curso:Curso novo'], 'P9');
select pg_temp.manter(15) \g /dev/null
select is(pg_temp.perfil(15), (select t from inteiro), 'P10');

select ok(to_regprocedure('privado.marcar_texto_refeito(uuid,jsonb)') is not null, 'G1');
select is(has_function_privilege('authenticated', 'privado.marcar_texto_refeito(uuid, jsonb)', 'execute'), false, 'G2');
select is(has_function_privilege('anon', 'privado.marcar_texto_refeito(uuid, jsonb)', 'execute'), false, 'G3');
select is(has_function_privilege('service_role', 'privado.marcar_texto_refeito(uuid, jsonb)', 'execute'), false, 'G4');

select * from finish();
rollback;
