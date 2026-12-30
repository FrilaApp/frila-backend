-- Atualizar as funções do perfil mantém serviços, preços e especialidades das funções que ficam (20261225430000). Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 15:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-1079';
select plan(13);

create function pg_temp.u(n int) returns uuid language sql immutable as $$
  select ('10790000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.f(nome text) returns uuid language sql stable as $$ select id from public.funcao f where f.nome = $1 $$;
create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L', json_build_object('sub', conta, 'role', 'authenticated')::text);
  execute sql into r;
  reset role; execute 'reset request.jwt.claims';
  return r;
end $$;

-- 1 é a casa; 11 é o profissional.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.u(n), 'authenticated', 'authenticated', 'p' || n || '@t1079.invalid',
       privado.agora(), privado.agora(), false, false from unnest(array[1, 11]) n;
select pg_temp.como(pg_temp.u(n), format($$ select public.criar_conta(%L, %L, %L, '1990-01-01', '2026-11-13') $$,
  case when n = 1 then 'contratante' else 'profissional' end, 'Pessoa ' || n || ' Sintética', '+55619990790' || lpad(n::text, 2, '0')))
  from unnest(array[1, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.u(50), 'Casa 1079', '10790000000179', 'food_service', 'CLN 201', 'POINT(-47.8822 -15.7942)'::extensions.geography, 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.u(1), pg_temp.u(50), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.u(111), pg_temp.u(11), 'POINT(-47.8822 -15.7852)'::extensions.geography);
insert into public.profissional_funcao (profissional_id, funcao_id) values (pg_temp.u(111), pg_temp.f('garçom')), (pg_temp.u(111), pg_temp.f('auxiliar de bar'));
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos, inclui)
values (pg_temp.u(111), pg_temp.f('garçom'), 'hora', 5000, 'Inclui sintético'), (pg_temp.u(111), pg_temp.f('auxiliar de bar'), 'hora', 4000, null);
insert into public.especialidade (funcao_id, nome) values (pg_temp.f('garçom'), 'Especialidade sintética 1079');
insert into public.profissional_servico_especialidade (profissional_id, funcao_id, especialidade_id)
select pg_temp.u(111), e.funcao_id, e.id from public.especialidade e where e.funcao_id = pg_temp.f('garçom') and e.nome = 'Especialidade sintética 1079';
insert into public.profissional_regiao (profissional_id, regiao_id) values (pg_temp.u(111), 1);
insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app) values (pg_temp.u(11), 'tok-1079-000000000000000000', 'ios', '1.2.0');
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais', 'perfil_rico');
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', '1.2.0')
on conflict (recurso, plataforma) do update set versao_minima = excluded.versao_minima;
select pg_temp.como(pg_temp.u(11), $$ select public.definir_preferencia_chamadas(aceita_chamadas => true, versao_texto_busca => 'busca-v1') $$);

create function pg_temp.servicos() returns text language sql as $$
  select coalesce(string_agg(f.nome || ' ' || s.valor_centavos || ' ' || coalesce(s.inclui, '-') || ' esp:' ||
           (select count(*) from public.profissional_servico_especialidade e where e.profissional_id = s.profissional_id and e.funcao_id = s.funcao_id),
           '; ' order by f.nome), '')
    from public.profissional_servico s join public.funcao f on f.id = s.funcao_id where s.profissional_id = pg_temp.u(111) $$;
create function pg_temp.funcoes() returns text language sql as $$
  select string_agg(f.nome, ', ' order by f.nome) from public.profissional_funcao p join public.funcao f on f.id = p.funcao_id
   where p.profissional_id = pg_temp.u(111) $$;
create function pg_temp.na_busca() returns boolean language plpgsql as $$
declare r jsonb;
begin
  delete from privado.contador_busca;
  r := pg_temp.como(pg_temp.u(1), format('select public.buscar_profissionais(estabelecimento_id => %L, funcao_id => %L)', pg_temp.u(50), pg_temp.f('garçom')));
  return jsonb_array_length(r -> 'itens') = 1;
end $$;
-- O corpo que o app manda na edição do perfil: funções, ponto base e a grade inteira.
create function pg_temp.salva(variadic nomes text[]) returns jsonb language sql as $$
  select pg_temp.como(pg_temp.u(11), format(
    'select public.atualizar_perfil_profissional(funcoes => %L::uuid[], ponto_base => %L::jsonb, disponibilidades => %L::jsonb)',
    (select array_agg(pg_temp.f(x) order by o) from unnest(nomes) with ordinality t (x, o)),
    '{"latitude": -15.7852, "longitude": -47.8822}', '[{"dia_semana": 1, "hora_inicio": "18:00", "hora_fim": "23:00"}]')) $$;

select is(pg_temp.servicos(), 'auxiliar de bar 4000 - esp:0; garçom 5000 Inclui sintético esp:1', 'antes: dois serviços, com preço e especialidade');
select ok(pg_temp.na_busca(), 'antes: aparece na busca');

-- Só o horário muda.
select pg_temp.salva('garçom', 'auxiliar de bar');
select is(pg_temp.servicos(), 'auxiliar de bar 4000 - esp:0; garçom 5000 Inclui sintético esp:1', 'mudar só o horário mantém serviços, preços e especialidades');
select ok(pg_temp.na_busca(), 'e a pessoa continua na busca');
-- A mesma lista, em outra ordem e com repetição.
select pg_temp.salva('auxiliar de bar', 'garçom');
select is(pg_temp.servicos(), 'auxiliar de bar 4000 - esp:0; garçom 5000 Inclui sintético esp:1', 'a mesma lista em outra ordem não mexe');
select pg_temp.salva('garçom', 'auxiliar de bar', 'garçom');
select is(pg_temp.servicos(), 'auxiliar de bar 4000 - esp:0; garçom 5000 Inclui sintético esp:1', 'lista repetida não mexe');
select is(pg_temp.funcoes(), 'auxiliar de bar, garçom', 'e não duplica função');
-- Põe uma, tira uma, troca uma.
select pg_temp.salva('garçom', 'auxiliar de bar', 'garçonete');
select is(pg_temp.servicos(), 'auxiliar de bar 4000 - esp:0; garçom 5000 Inclui sintético esp:1', 'pôr uma função mantém os serviços das outras');
select pg_temp.salva('garçom', 'garçonete');
select is(pg_temp.servicos(), 'garçom 5000 Inclui sintético esp:1', 'tirar uma leva só o serviço dela');
select pg_temp.salva('garçom', 'auxiliar de bar');
select is(pg_temp.funcoes() || ' | ' || pg_temp.servicos(), 'auxiliar de bar, garçom | garçom 5000 Inclui sintético esp:1',
  'trocar uma por outra: a que entra vem sem serviço, a que fica segue igual');
select ok(pg_temp.na_busca(), 'e a busca pela função mantida continua achando');
-- Os erros são os mesmos.
select throws_like($$ select pg_temp.como(pg_temp.u(11), 'select public.atualizar_perfil_profissional(funcoes => ''{}''::uuid[])') $$,
  '%campo_obrigatorio%', 'lista vazia continua recusada');
select throws_like($$ select pg_temp.como(pg_temp.u(11), format('select public.atualizar_perfil_profissional(funcoes => array[%L]::uuid[])', pg_temp.u(99))) $$,
  '%campo_invalido%', 'função fora do catálogo continua recusada');

select * from finish();
rollback;
