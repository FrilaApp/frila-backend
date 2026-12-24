-- 981_exportacao_responde_como_o_app.sql
--
-- O arquivo traz do turno o mesmo que a pessoa lê no app, seja qual for a situação da falta (20261224290100).
--   11  desiste e denuncia: a casa (1) continua lendo a falta, no app e no arquivo      12  só desiste
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-981';
select plan(10);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98100000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute sql into r;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c981-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 11, 12]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 981', '98100000000121', 'food_service', 'Rua Sintética 981', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       'Rua Sintética 981', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 2, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(1), v.ini - interval '3 days', v.estado::public.estado_vaga
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz, 'encerrada'), (32, '2027-01-11 21:00:00+00', 'publicada')) v (n, ini, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + n), g.id, g.inicio_em, g.fim_em, case v when 31 then 'cumprida' else 'confirmada' end::public.estado_posicao,
       pg_temp.id(100 + n), g.inicio_em - interval '2 days'
  from unnest(array[31, 32]) v join public.vaga g on g.id = pg_temp.id(v) cross join unnest(array[11, 12]) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(v * 1000 + n), pg_temp.id(v * 100 + n), 15000, case v when 31 then 'verificado' else 'pendente' end::public.verificacao_turno,
       case v when 31 then '2027-01-04 21:00:00+00'::timestamptz end, case v when 31 then 'geolocalizado' end::public.tipo_registro,
       case v when 31 then 30 end from unnest(array[31, 32]) v cross join unnest(array[11, 12]) n;

-- A reputação de n no turno desta semana: no arquivo da casa, e na lista de turnos do app dela.
create function pg_temp.no_arquivo(n int) returns jsonb language sql as $$
  select t -> 'contraparte' -> 'reputacao' from jsonb_array_elements(privado.meus_dados(pg_temp.id(1)) -> 'turnos') t where t ->> 'id' = pg_temp.id(32000 + n)::text $$;
create function pg_temp.no_app(n int) returns jsonb language sql as $$
  select pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(100 + n))) -> 'reputacao' $$;

select is(pg_temp.no_arquivo(11) ->> 'turnos_considerados', '1', 'partida: um turno cumprido');
select is((select count(*)::int from unnest(array[11, 12]) n where pg_temp.como(n, format($q$ select public.cancelar_posicao(%L, 'Motivo sintético') $q$, pg_temp.id(3200 + n))) ->> 'falta' = 'true'), 2, '1 as duas pessoas desistem no dia');
create temp table antes as select pg_temp.no_arquivo(11) as j;
select is((select j ->> 'turnos_considerados' from antes), '2', '2 a casa lê a falta no arquivo');
select isnt(pg_temp.como(11, format($q$ select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => %L, motivo => 'assedio', relato => 'Relato sintético 981', chave => gen_random_uuid(), turno_id => %L) $q$,
  pg_temp.id(21), pg_temp.id(32011))), null, '3 a pessoa 11 denuncia');
select is((select taxa_comparecimento from public.profissional where id = pg_temp.id(111)), 1.000, '4 e a falta dela sai da conta');
select is(pg_temp.no_arquivo(11), (select j from antes), '5 o arquivo da casa continua igual');
select is(pg_temp.no_arquivo(11), pg_temp.no_app(11), '6 e igual ao que ela lê no app');
select is(pg_temp.no_arquivo(11), pg_temp.no_arquivo(12), '7 e igual ao de quem só desistiu');
select is((select t -> 'contraparte' -> 'reputacao' from jsonb_array_elements(pg_temp.como(1, format('select public.meus_turnos(estabelecimento_id => %L)', pg_temp.id(21)))) t where t ->> 'id' = pg_temp.id(32011)::text),
  pg_temp.no_app(11), '8 a lista de turnos do app também');
select is(privado.reputacao_profissional(pg_temp.id(111)) ->> 'turnos_considerados', '1', '9 quem não é da casa daquele turno lê sem a falta, como antes');

select * from finish();
rollback;
