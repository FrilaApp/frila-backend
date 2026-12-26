-- 953_chamada_direta_no_navegador.sql
--
-- O navegador com os avisos ligados vale como aparelho para a chamada direta (20261224130000). O teste não liga a
-- linha da web: o estado de partida é o que a migração deixou.
--   11  navegador na versão mínima (1.0.0), registrado pela própria RPC
--   12  navegador numa versão anterior (0.9.0)
--   13  nenhum aparelho: usa a web com os avisos desligados
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-10 15:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-953';
select plan(22);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95300000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.garcom() returns uuid language sql stable as $$ select id from public.funcao where nome = 'garçom' $$;
-- A resposta, ou o envelope da recusa.
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text;
begin
  -- A sessão que o registro de aparelho confere. O id dela é o da conta.
  if sql like '%registrar_dispositivo%' then
    insert into auth.sessions (id, user_id, created_at, updated_at)
    select u.id, u.id, now(), now() from auth.users u where u.id = pg_temp.id(conta) on conflict (id) do nothing;
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated', 'session_id', pg_temp.id(conta))::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    r := msg::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c953-' || n || '@frila.test', now(), now(), false, false
  from unnest(array[1, 11, 12, 13]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c953-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 953', '95300000000121', 'food_service', 'Rua Sintética 953', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base, atende_todo_df)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', true from generate_series(11, 13) n;
insert into public.profissional_funcao (profissional_id, funcao_id) select pg_temp.id(100 + n), pg_temp.garcom() from generate_series(11, 13) n;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos)
select pg_temp.id(100 + n), pg_temp.garcom(), 'hora', 5000 from generate_series(11, 13) n;
insert into public.profissional_preferencia_chamada (profissional_id, aceita_chamadas, aceita_chamadas_em, versao_texto_busca)
select pg_temp.id(100 + n), true, now(), 'busca-1' from generate_series(11, 13) n;
update privado.recurso set ligado = true where chave in ('chamada_direta', 'busca_profissionais');
-- Quem busca e chama usa o app; o que este teste mede é o aparelho de quem é chamado.

create function pg_temp.na_busca() returns text language sql as $$
  select coalesce(string_agg(right(b.profissional_id::text, 2), ' ' order by b.profissional_id), 'ninguém')
    from privado.profissionais_na_busca(pg_temp.id(21), pg_temp.garcom(), 1::smallint) b
   where b.profissional_id between pg_temp.id(111) and pg_temp.id(113) $$;
create function pg_temp.pendencias(n int) returns jsonb language sql as $$ select privado.pendencias_para_busca(pg_temp.id(100 + n)) $$;
create function pg_temp.registrar(n int, versao text) returns jsonb language sql as $$
  select pg_temp.como(n, format('select public.registrar_dispositivo(%L, %L, %L)', 'token-sintetico-953-' || n || '-000000000000', 'web', versao)) $$;
create function pg_temp.chamar(n int) returns jsonb language sql as $$
  select pg_temp.como(1, format($a$ select public.chamar_profissional(chave => gen_random_uuid(), profissional_id => %L,
    estabelecimento_id => %L, funcao_id => %L, inicio_em => %L, fim_em => %L, local => 'Rua Sintética 953',
    regiao_administrativa => 'Plano Piloto', ponto => '{"latitude":-15.7942,"longitude":-47.8822}',
    valor_centavos => 15000, inclui_refeicao => true, inclui_transporte => false,
    exige_material_proprio => false, responsavel_local => 'Pessoa Sintética') $a$,
    pg_temp.id(100 + n), pg_temp.id(21), pg_temp.garcom(),
    '2027-01-12 18:00+00'::timestamptz + n * interval '1 minute', '2027-01-12 23:00+00'::timestamptz + n * interval '1 minute')) $$;
-- Os aparelhos que o envio do aviso aceita: a mesma pergunta da Edge Function enviar-push.
create function pg_temp.recebem(n int) returns int language sql as $$
  select count(*)::int from public.dispositivo d
   where d.usuario_id = pg_temp.id(n) and privado.recurso_na_versao('chamada_direta', d.plataforma::text, d.versao_app) $$;

-- ── A. A linha e a configuração ────────────────────────────────────────────────
select is((select versao_minima from privado.recurso_versao_minima where recurso = 'chamada_direta' and plataforma = 'web'), '1.0.0', 'A1 a chamada direta tem versão mínima na web: 1.0.0');
select is((select count(*)::int from privado.recurso_versao_minima where recurso = 'busca_profissionais' and plataforma = 'web'), 0, 'A2 a busca pela web segue sem versão mínima, ou seja, desligada');
select is(public.configuracao_do_app('web', '1.0.0') #>> '{recursos,chamada_direta}', 'true', 'A3 a web 1.0.0 recebe a chave ligada');
select is(public.configuracao_do_app('web', '0.9.0') #>> '{recursos,chamada_direta}', 'false', 'A4 a 0.9.0, não');
select is(public.configuracao_do_app('web', null) #>> '{recursos,chamada_direta}', 'false', 'A5 nem a web que não diz a versão');
select is(public.configuracao_do_app('web', '1.0.0') #>> '{recursos,busca_profissionais}', 'false', 'A6 e a busca pela web continua desligada');

-- ── B. Sem aviso ligado, fora ──────────────────────────────────────────────────
select is(pg_temp.na_busca(), 'ninguém', 'B1 sem navegador registrado, ninguém entra na busca');
select is(pg_temp.pendencias(11), '["sem_aparelho_atualizado"]'::jsonb, 'B2 e a pendência diz que falta o aparelho');
select is(pg_temp.chamar(13)->>'code', 'profissional_indisponivel', 'B3 chamar quem está sem aviso é recusado');

-- ── C. Com o aviso ligado no navegador ─────────────────────────────────────────
select ok(pg_temp.registrar(11, '1.0.0') ? 'vinculo_id', 'C1 a pessoa liga os avisos no navegador');
select ok(pg_temp.registrar(12, '0.9.0') ? 'vinculo_id', 'C2 outra liga numa versão anterior');
select is(pg_temp.na_busca(), '11', 'C3 só a da versão mínima entra na busca');
select is(pg_temp.pendencias(11), '[]'::jsonb, 'C4 sem pendência');
select is(pg_temp.pendencias(12), '["sem_aparelho_atualizado"]'::jsonb, 'C5 a da versão anterior continua com a pendência');
select ok(not (pg_temp.chamar(11) ? 'code'), 'C6 ela pode ser chamada, sem recusa');
select is((select count(*)::int from public.chamada where profissional_id = pg_temp.id(111) and estado = 'aberta'), 1, 'C7 a chamada nasceu');
select is(pg_temp.chamar(12)->>'code', 'profissional_indisponivel', 'C8 a da versão anterior, não');
select is((select count(*)::int from public.notificacao where usuario_id = pg_temp.id(11) and tipo::text like 'chamada%'), 1, 'C9 o aviso da chamada foi criado para ela');
select is(array[pg_temp.recebem(11), pg_temp.recebem(12)], array[1, 0], 'C10 e o envio aceita o navegador dela, e não o da versão anterior');

-- ── D. Desligou o aviso, saiu ──────────────────────────────────────────────────
select ok(pg_temp.como(11, $$ select public.remover_dispositivo('token-sintetico-953-11-000000000000') $$) is not null, 'D1 desliga os avisos');
delete from public.chamada where profissional_id = pg_temp.id(111);
select is(pg_temp.na_busca(), 'ninguém', 'D2 e sai da busca na hora');
select is(pg_temp.pendencias(11), '["sem_aparelho_atualizado"]'::jsonb, 'D3 com a pendência de volta');

select * from finish();
rollback;
