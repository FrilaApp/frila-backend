-- 1050_chamada_so_para_aparelho_com_sessao_aberta.sql
--
-- Quem a busca mostra e a chamada direta aceita tem aparelho que recebe o aviso (20261225402000): na versão mínima e com a sessão
-- aberta, pela mesma regra do envio (20261225390000). Registro sem sessão anotada conta. 1 é a casa; 11 a 17, profissionais:
-- 11 sessão aberta, 12 saiu, 13 sessão vencida, 14 registro sem sessão, 15 um aparelho fechado e um aberto, 16 navegador de quem
-- saiu, 17 versão antiga aberta e versão nova fechada. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2032-03-10 15:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-1050';
select plan(12);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.garcom() returns uuid language sql stable as $$ select id from public.funcao where nome = 'garçom' $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1050.invalid', now(), now(), false, false
  from unnest(array[1] || array(select generate_series(11, 17))) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'p' || n || '@t1050.invalid', '1990-01-01', '2026-11-13', now()
  from unnest(array[1] || array(select generate_series(11, 17))) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 1050', '10500000000001', 'food_service', 'Rua Sintética 1050', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base, atende_todo_df)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', true from generate_series(11, 17) n;
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + n), pg_temp.garcom() from generate_series(11, 17) n;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos)
select pg_temp.id(100 + n), pg_temp.garcom(), 'hora', 5000 from generate_series(11, 17) n;
insert into public.profissional_preferencia_chamada (profissional_id, aceita_chamadas, aceita_chamadas_em, versao_texto_busca)
select pg_temp.id(100 + n), true, privado.agora(), 'busca-v1' from generate_series(11, 17) n;

-- Todos na equipe de confiança da casa: na chamada, só o aparelho decide.
insert into public.equipe_confianca (estabelecimento_id, profissional_id) select pg_temp.id(21), pg_temp.id(100 + n) from generate_series(11, 17) n;

-- Sessões: 71 a 77 são de quem tem o mesmo número menos 60; 73 venceu; as de 82, 86 e 87 não existem (saiu).
insert into auth.sessions (id, user_id, created_at, updated_at, not_after)
select pg_temp.id(s), pg_temp.id(s - 60), now(), now(), case when s = 73 then '2032-03-10 14:00+00'::timestamptz end
  from unnest(array[71, 73, 75, 77]) s;
create function pg_temp.aparelho(n int, sessao int, plataforma text default 'ios', versao text default '1.2.0', qual text default 'a') returns void
language sql as $$
  insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app, sessao_id)
  values (pg_temp.id(n), 'token-sintetico-1050-' || n || qual, plataforma::public.plataforma, versao, case when sessao is not null then pg_temp.id(sessao) end)
$$;
select pg_temp.aparelho(11, 71);
select pg_temp.aparelho(12, 82);
select pg_temp.aparelho(13, 73);
select pg_temp.aparelho(14, null);
select pg_temp.aparelho(15, 85), pg_temp.aparelho(15, 75, qual => 'b');
select pg_temp.aparelho(16, 86, 'web', '1.0.0');
select pg_temp.aparelho(17, 77, versao => '1.1.0'), pg_temp.aparelho(17, 87, qual => 'b');

create function pg_temp.na_busca() returns text language sql as $$
  select string_agg(right(b.profissional_id::text, 2), ',' order by right(b.profissional_id::text, 2))
    from privado.profissionais_na_busca(pg_temp.id(21), pg_temp.garcom(), 1::smallint) b
   where b.profissional_id::text like '10500000-%'
$$;
create function pg_temp.pendencia(n int) returns boolean language sql as
  $$ select privado.pendencias_para_busca(pg_temp.id(100 + n)) ? 'sem_aparelho_atualizado' $$;
-- A casa chama o profissional n: 'ok', ou "status código detalhe".
create function pg_temp.chamar(n int) returns text language plpgsql as $$
declare
  m text; d text;
  v_estab uuid := pg_temp.id(21);
  v_prof uuid := pg_temp.id(100 + n);
  v_funcao uuid := pg_temp.garcom();
  v_inicio timestamptz := '2032-03-12 18:00+00'::timestamptz + n * interval '1 minute';
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(1), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.chamar_profissional(chave => gen_random_uuid(), profissional_id => v_prof, estabelecimento_id => v_estab,
    funcao_id => v_funcao, inicio_em => v_inicio, fim_em => v_inicio + interval '5 hours', local => 'CLN 201',
    regiao_administrativa => 'Plano Piloto', ponto => '{"latitude":-15.7942,"longitude":-47.8822}', valor_centavos => 15000,
    inclui_refeicao => true, inclui_transporte => false, exige_material_proprio => false, responsavel_local => 'Maitre');
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return 'ok';
exception when others then
  get stacked diagnostics m = message_text, d = pg_exception_detail;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return case when m ~ '^\s*\{' then concat_ws(' ', d::jsonb ->> 'status', m::jsonb ->> 'code', m::jsonb ->> 'details') else m end;
end $$;

-- ── Quem aparece ──────────────────────────────────────────────────────────────
select is(pg_temp.na_busca(), '11,14,15', 'A1 a busca mostra quem tem um aparelho aberto, e quem só tem registro sem sessão');
select is(array[pg_temp.pendencia(11), pg_temp.pendencia(14), pg_temp.pendencia(15)], array[false, false, false],
  'A2 e para eles não falta aparelho');
select is(array[pg_temp.pendencia(12), pg_temp.pendencia(13), pg_temp.pendencia(16), pg_temp.pendencia(17)], array[true, true, true, true],
  'A3 para quem saiu, ou tem a sessão vencida, ou a versão nova num aparelho fechado, falta');

-- ── Quem a chamada aceita: os mesmos ──────────────────────────────────────────
select is(pg_temp.chamar(11), 'ok', 'B1 sessão aberta: a chamada sai');
select is(pg_temp.chamar(14), 'ok', 'B2 registro sem sessão: sai');
select is(pg_temp.chamar(15), 'ok', 'B3 um aparelho fechado e um aberto: sai');
select is(pg_temp.chamar(12), '422 profissional_indisponivel nao_aceita_chamadas', 'B4 quem saiu em todos: a recusa genérica de sempre');
select is(pg_temp.chamar(13), '422 profissional_indisponivel nao_aceita_chamadas', 'B5 sessão vencida: a mesma');
select is(pg_temp.chamar(16), '422 profissional_indisponivel nao_aceita_chamadas', 'B6 navegador de quem saiu: a mesma');

-- ── Quem volta a entrar volta a contar ────────────────────────────────────────
-- Ele entra de novo, com a sessão dele.
insert into auth.sessions (id, user_id, created_at, updated_at) values (pg_temp.id(72), pg_temp.id(12), now(), now());
update public.dispositivo set sessao_id = pg_temp.id(72) where token_fcm = 'token-sintetico-1050-12a';
-- 11, 14 e 15 já têm chamada aberta desta casa, das verificações B, e saem pela regra de sempre.
select is(pg_temp.na_busca(), '12', 'C1 o aparelho registrado de novo volta à busca');
select is(array(select privado.recebe_chamada(pg_temp.id(n)) from generate_series(11, 17) n order by n),
  array[true, true, false, true, true, false, false], 'C2 a regra mora numa função só');
select is((select coalesce(string_agg(r, ','), '') from unnest(array['anon', 'authenticated', 'service_role']) r
            where has_function_privilege(r, 'privado.recebe_chamada(uuid)', 'execute')), '', 'C3 que nenhum papel de fora chama');

select * from finish();
rollback;
