-- 958_cartao_do_turno_sempre_basico.sql
--
-- Contrato 0.2.134: em meus_turnos e no painel, a casa lê sempre o mesmo cartão da pessoa, com ou sem bloqueio.
--   11  a casa bloqueia o profissional   12  o profissional bloqueia a casa   13  os dois   14  sem bloqueio
-- Cada um tem um turno passado, cumprido, e um futuro, confirmado. Todos têm o perfil completo preenchido.
-- A seção C registra o que muda, por regra anterior a esta, quando há candidatura pendente.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-958';
select plan(23);
alter table public.vaga alter column publicado_em set default privado.agora();
update privado.recurso set ligado = true where chave = 'perfil_rico';

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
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

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c958-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 14]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 958', '95800000000121', 'food_service', 'Rua Sintética 958', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base, atende_todo_df, apresentacao, cursos)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', true, 'Apresentação sintética', array['Curso sintético'] from generate_series(11, 14) n;
insert into public.profissional_funcao (profissional_id, funcao_id)
select pg_temp.id(100 + n), (select id from public.funcao where nome = 'garçom') from generate_series(11, 14) n;
insert into public.profissional_servico (profissional_id, funcao_id, unidade, valor_centavos)
select pg_temp.id(100 + n), (select id from public.funcao where nome = 'garçom'), 'hora', 5000 from generate_series(11, 14) n;
-- 31: a vaga passada. 32: a futura.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours',
       'Rua Sintética 958', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 4, true, false, false, 'Pessoa Sintética', 'urgencia',
       gen_random_uuid(), pg_temp.id(1), v.ini - interval '3 days', v.estado::public.estado_vaga
  from (values (31, '2027-01-04 21:00:00+00'::timestamptz, 'encerrada'), (32, '2027-01-13 21:00:00+00', 'preenchida')) v (n, ini, estado);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v * 100 + n), g.id, g.inicio_em, g.fim_em, case v when 31 then 'cumprida' else 'confirmada' end::public.estado_posicao,
       pg_temp.id(100 + n), g.inicio_em - interval '2 days'
  from unnest(array[31, 32]) v join public.vaga g on g.id = pg_temp.id(v) cross join generate_series(11, 14) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m)
select pg_temp.id(v * 1000 + n), pg_temp.id(v * 100 + n), 15000, case v when 31 then 'verificado' else 'pendente' end::public.verificacao_turno,
       case v when 31 then '2027-01-04 21:00:00+00'::timestamptz end, case v when 31 then 'geolocalizado' end::public.tipo_registro, case v when 31 then 30 end
  from unnest(array[31, 32]) v cross join generate_series(11, 14) n;

-- As respostas inteiras, como texto: a dos turnos da casa, a do painel e a dos turnos de cada pessoa.
-- meus_turnos não desempata dois turnos do mesmo horário: aqui a comparação é em ordem de id.
create function pg_temp.turnos_da_casa() returns jsonb language sql as $$
  select jsonb_agg(i order by i->>'id') from jsonb_array_elements(pg_temp.como(1, format('select public.meus_turnos(estabelecimento_id => %L)', pg_temp.id(21)))) i $$;
create function pg_temp.painel() returns jsonb language sql as $$ select pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-01-01', '2027-01-31')) $$;
create temp table antes as select pg_temp.turnos_da_casa() as casa, pg_temp.painel() as painel;
create temp table antes_pessoa as select n, pg_temp.como(n, 'select public.meus_turnos()') as turnos from generate_series(11, 14) n;

-- ── A. O cartão é o básico ─────────────────────────────────────────────────────
create function pg_temp.chaves(j jsonb) returns text language sql as $$ select string_agg(k, ' ' order by k) from jsonb_object_keys(j) k $$;
select is((select count(*)::int from antes, jsonb_array_elements(casa)), 8, 'A1 a casa lê os oito turnos');
select is((select array_agg(distinct pg_temp.chaves(i->'contraparte')) from antes, jsonb_array_elements(casa) i), array['funcoes id nome reputacao tipo'], 'A2 em meus_turnos, só o cartão básico');
select is((select array_agg(distinct pg_temp.chaves(p->'profissional')) from antes, jsonb_array_elements(painel->'vagas') v, jsonb_array_elements(v->'posicoes') p), array['funcoes id nome reputacao tipo'], 'A3 no painel, também');
select is((select count(*)::int from antes, jsonb_array_elements(painel->'vagas') v, jsonb_array_elements(v->'posicoes') p where p->'profissional'->>'nome' like 'Pessoa Sintética 1_'), 8, 'A4 com o nome inteiro nos oito lugares');
select ok(pg_temp.como(1, format('select public.perfil_publico(%L)', pg_temp.id(114))) ?& array['apresentacao', 'cursos', 'servicos'], 'A5 o perfil completo continua em perfil_publico');

-- ── B. O bloqueio não muda uma letra ───────────────────────────────────────────
create function pg_temp.bloquear(conta int, tipo text, alvo int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.bloquear(%L, %L)', tipo, pg_temp.id(alvo))) $$;
select ok(pg_temp.bloquear(1, 'profissional', 111) ? 'criado_em', 'B1 a casa bloqueia a 11');
select is(pg_temp.turnos_da_casa()::text, (select casa::text from antes), 'B2 meus_turnos da casa é o mesmo texto, turnos passados e futuros');
select is(pg_temp.painel()::text, (select painel::text from antes), 'B3 e o painel também');
select ok(pg_temp.bloquear(12, 'estabelecimento', 21) ? 'criado_em', 'B4 a 12 bloqueia a casa');
select is(pg_temp.turnos_da_casa()::text, (select casa::text from antes), 'B5 bloqueada, a casa lê o mesmo texto em meus_turnos');
select is(pg_temp.painel()::text, (select painel::text from antes), 'B6 e no painel');
select ok(pg_temp.bloquear(1, 'profissional', 113) ? 'criado_em' and pg_temp.bloquear(13, 'estabelecimento', 21) ? 'criado_em', 'B7 a casa e a 13 se bloqueiam');
select is(pg_temp.turnos_da_casa()::text, (select casa::text from antes), 'B8 com os três bloqueios, meus_turnos da casa não mudou');
select is(pg_temp.painel()::text, (select painel::text from antes), 'B9 nem o painel');
select is((select count(*)::int from antes_pessoa a where pg_temp.como(a.n, 'select public.meus_turnos()')::text = a.turnos::text), 4, 'B10 e cada pessoa lê os seus turnos com o mesmo texto de antes');
select ok(not has_function_privilege('authenticated', 'privado.cartao_basico_profissional(uuid)', 'execute'), 'B11 a função não é executável pelo app');

-- ── C. Candidatura pendente: a regra é a de antes ──────────────────────────────
-- O bloqueio tira a candidatura pendente da vista da casa (RF26, 0.2.42). O cartão básico não muda isso; aqui fica escrito
-- o que a casa lê. A 14 se candidata a uma vaga por seleção, e depois bloqueia a casa.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(33), pg_temp.id(21), g.funcao_id, '2027-01-20 21:00:00+00', '2027-01-21 02:00:00+00', g.local, g.ponto, g.regiao_administrativa, 15000,
       1, true, false, false, 'Pessoa Sintética', 'selecao', gen_random_uuid(), pg_temp.id(1), privado.agora(), 'publicada'
  from public.vaga g where g.id = pg_temp.id(32);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado) values (pg_temp.id(3301), pg_temp.id(33), '2027-01-20 21:00:00+00', '2027-01-21 02:00:00+00', 'aberta');
insert into public.candidatura (posicao_id, profissional_id) values (pg_temp.id(3301), pg_temp.id(114));
create function pg_temp.pendentes() returns text language sql as $$
  select i->>'candidatos_pendentes' from jsonb_array_elements(pg_temp.painel()->'vagas') i where i->'vaga'->>'id' = pg_temp.id(33)::text $$;
create function pg_temp.candidatos() returns int language sql as $$
  select count(*)::int from jsonb_path_query(pg_temp.como(1, format('select public.candidatos_da_vaga(%L)', pg_temp.id(33))), 'strict $.**.id') x where x #>> '{}' = pg_temp.id(114)::text $$;
create temp table antes_c as select pg_temp.turnos_da_casa() as casa;
select is(pg_temp.pendentes(), '1', 'C1 antes, o painel conta uma candidatura pendente');
select ok(pg_temp.candidatos() > 0, 'C2 e a pessoa está entre os candidatos da vaga');
select ok(pg_temp.bloquear(14, 'estabelecimento', 21) ? 'criado_em', 'C3 a 14 bloqueia a casa');
select is(pg_temp.pendentes(), '0', 'C4 o painel deixa de contar a candidatura dela');
select is(pg_temp.candidatos(), 0, 'C5 e ela sai da lista de candidatos');
select is(pg_temp.turnos_da_casa()::text, (select casa::text from antes_c), 'C6 os turnos dela com a casa continuam com o mesmo texto');
select is((select count(*)::int from jsonb_array_elements(pg_temp.painel()->'vagas') v, jsonb_array_elements(v->'posicoes') p where p->'profissional'->>'id' = pg_temp.id(114)::text and pg_temp.chaves(p->'profissional') = 'funcoes id nome reputacao tipo'), 2, 'C7 e o cartão dela no painel também');

select * from finish();
rollback;
