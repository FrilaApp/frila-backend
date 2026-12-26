-- 978_demonstracao_com_turno_terminado.sql
--
-- A renovação das contas de revisão cria um turno já terminado, que os dois lados podem avaliar (20261224251000).
--   de…01 e de…02: as contas de revisão.   Casa 21, conta 1, e profissional 11: contas comuns, com um turno terminado e já avaliado.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-978';
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
select plan(27);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.de(n int) returns uuid language sql immutable as
  $$ select ('de000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c978-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 11]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 978', '97800000000121', 'food_service', 'Rua Sintética 978', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
-- turno_de(n, casa, profissional, publicador, início): vaga n, posição 400 + n e turno verificado.
create function pg_temp.turno_de(n int, casa uuid, prof uuid, dono uuid, ini timestamptz) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                           inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
  values (pg_temp.id(n), casa, (select id from public.funcao where nome = 'garçom'), ini, ini + interval '5 hours', 'Rua Sintética 978', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
          15000, 1, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), dono, ini - interval '2 days', 'encerrada');
  insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
  values (pg_temp.id(400 + n), pg_temp.id(n), ini, ini + interval '5 hours', 'cumprida', prof, ini - interval '1 day');
  insert into public.turno (posicao_id, valor_acordado_centavos, verificacao, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em)
  values (pg_temp.id(400 + n), 15000, 'verificado', ini, 'geolocalizado', 20, ini + interval '5 hours') returning id into v;
  return v;
end $$;
create temp table comum as select pg_temp.turno_de(31, pg_temp.id(21), pg_temp.id(111), pg_temp.id(1), '2027-01-10 12:00+00') as turno;
insert into public.avaliacao (turno_id, autor_id, alvo_tipo, alvo_id, resposta) select turno, pg_temp.id(1), 'profissional', pg_temp.id(111), true from comum;
create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', conta, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := sqlerrm::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
-- Tudo o que não é das contas de revisão, num resumo só.
create function pg_temp.dos_outros() returns text language sql as $$
  select md5(concat_ws('|',
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.usuario x where not x.demonstracao),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.estabelecimento x where x.id <> pg_temp.de(10)),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.profissional x join public.usuario u on u.id = x.usuario_id where not u.demonstracao),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.vaga x where x.estabelecimento_id <> pg_temp.de(10)),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.posicao x join public.vaga g on g.id = x.vaga_id where g.estabelecimento_id <> pg_temp.de(10)),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.turno x join public.posicao p on p.id = x.posicao_id join public.vaga g on g.id = p.vaga_id where g.estabelecimento_id <> pg_temp.de(10)),
    (select string_agg(to_jsonb(x)::text, '' order by x.id) from public.avaliacao x where x.autor_id not in (pg_temp.de(1), pg_temp.de(2))))) $$;
-- Os números de uso: todas as visões do esquema metrica.
create function pg_temp.uso() returns jsonb language plpgsql as $$
declare v record; r jsonb := '{}'; x jsonb;
begin
  for v in select c.relname from pg_class c where c.relnamespace = 'metrica'::regnamespace and c.relkind in ('v', 'm') loop
    execute format('select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text), ''[]'') from metrica.%I t', v.relname) into x;
    r := r || jsonb_build_object(v.relname, x);
  end loop;
  return r;
end $$;
-- Os avisos gravados e o que há em cada fila (e-mail, push, despacho e as outras).
create function pg_temp.filas() returns jsonb language plpgsql as $$
declare v record; r jsonb := jsonb_build_object('notificacao', (select count(*) from public.notificacao)); n bigint;
begin
  for v in select c.relname from pg_class c where c.relnamespace = 'pgmq'::regnamespace and c.relkind = 'r' and c.relname like 'q\_%' loop
    execute format('select count(*) from pgmq.%I', v.relname) into n;
    r := r || jsonb_build_object(v.relname, n);
  end loop;
  return r;
end $$;
-- As vagas comuns da semente já passaram: as tarefas rodam uma vez antes, para a medida só pegar o que vier da renovação.
select set_config('frila.agora', '2027-01-21 12:00:00+00', true);
select privado.alertar_atrasos(), privado.alertar_fim_sem_checkout(), privado.alertar_vagas_vazias(), privado.enviar_lembretes_turno(), privado.fechar_turnos_e_vagas(), privado.fechar_selecoes(), privado.liberar_teto();
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
-- Os avisos que as contas de revisão já têm (de um turno que alguém fez nelas) não são da renovação: ela não cria nem apaga nenhum.
create function pg_temp.avisos_da_revisao() returns text language sql as $$
  select coalesce(string_agg(n.id || ' ' || n.tipo, ', ' order by n.id), 'nenhum') from public.notificacao n join public.usuario u on u.id = n.usuario_id where u.demonstracao $$;
create temp table antes as select pg_temp.avisos_da_revisao() as revisao, pg_temp.dos_outros() as outros, pg_temp.uso() as uso, pg_temp.filas() as filas;

-- ── A. O turno terminado ───────────────────────────────────────────────────────
select lives_ok('select privado.renovar_dados_demonstracao()', 'A1 a renovação roda');
select is((select g.estado || ' ' || p.estado || ' ' || t.verificacao || ' ' || (p.fim_em < privado.agora())::text || ' ' || (t.checkin_em < p.inicio_em and t.checkout_em = p.fim_em)::text
             from public.vaga g join public.posicao p on p.vaga_id = g.id join public.turno t on t.posicao_id = p.id where g.id = pg_temp.de(22)),
  'encerrada cumprida verificado true true', 'A2 há um turno já terminado, com a presença e a saída registradas');
select is((select u.id from public.posicao p join public.profissional r on r.id = p.profissional_id join public.usuario u on u.id = r.usuario_id where p.id = pg_temp.de(32) and u.demonstracao), pg_temp.de(2), 'A3 do profissional de revisão');
create temp table t as select id from public.turno where posicao_id = pg_temp.de(32);
select is((select x ->> 'pode_avaliar' from jsonb_array_elements(pg_temp.como(pg_temp.de(2), 'select to_jsonb(public.meus_turnos())')) x where x ->> 'id' = (select id::text from t)), 'true', 'A4 ele aparece em Meus turnos, pronto para avaliar');
select is((select p ->> 'estado' from jsonb_array_elements(pg_temp.como(pg_temp.de(1), format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.de(10), '2026-12-01', '2027-02-01')) -> 'vagas') v, jsonb_array_elements(v -> 'posicoes') p where p ->> 'turno_id' = (select id::text from t)), 'cumprida', 'A5 e no painel da casa de revisão');
create temp table rep0 as select r.aval_total as p, e.aval_total as c, r.aval_positivas as pp, e.aval_positivas as cp from public.profissional r, public.estabelecimento e where r.usuario_id = pg_temp.de(2) and e.id = pg_temp.de(10);
select is(pg_temp.como(pg_temp.de(2), format('select to_jsonb(public.avaliar(%L, true))', (select id from t))) ->> 'code', null, 'A6 o profissional avalia a casa');
select is(pg_temp.como(pg_temp.de(1), format('select to_jsonb(public.avaliar(%L, false))', (select id from t))) ->> 'code', null, 'A7 e a casa avalia o profissional');
select is((select count(*)::int from public.avaliacao where turno_id = (select id from t)), 2, 'A8 as duas ficam gravadas');

-- ── B. Renovar de novo ─────────────────────────────────────────────────────────
-- Um turno a mais da conta de revisão, 8 dias atrás na mesma hora, já avaliado: a renovação não pode bater nele nem apagar a avaliação dele.
select set_config('frila.agora', '2027-01-20 12:00:00+00', true);
create temp table outro as select pg_temp.turno_de(41, pg_temp.de(10), (select id from public.profissional where usuario_id = pg_temp.de(2)), pg_temp.de(1), '2027-01-12 13:00+00') as turno;
insert into public.avaliacao (turno_id, autor_id, alvo_tipo, alvo_id, resposta) select turno, pg_temp.de(2), 'estabelecimento', pg_temp.de(10), true from outro;
select lives_ok('select privado.renovar_dados_demonstracao()', 'B1 a segunda renovação roda, mesmo com a hora ocupada');
select is((select inicio_em from public.posicao where id = pg_temp.de(32)), '2027-01-11 12:00+00'::timestamptz, 'B2 e o turno terminado vai para o dia livre mais perto');
select lives_ok('select privado.renovar_dados_demonstracao()', 'B3 a terceira também');
select is((select count(*)::int from public.posicao p join public.profissional r on r.id = p.profissional_id where r.usuario_id = pg_temp.de(2) and p.estado = 'cumprida' and p.id <> pg_temp.id(441)), 1, 'B4 os turnos terminados não se empilham');
select is((select id from public.turno where posicao_id = pg_temp.de(32)), (select id from t), 'B5 é sempre o mesmo turno');
select is((select concat_ws(' ', t.verificacao, t.checkin_em = p.inicio_em - interval '10 minutes', t.checkout_em = p.fim_em, g.inicio_em = p.inicio_em) from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga g on g.id = p.vaga_id where p.id = pg_temp.de(32)), 'verificado t t t', 'B5b com a presença e a saída nas horas novas');
select is((select count(*)::int from public.avaliacao where turno_id = (select id from t)), 0, 'B6 as duas avaliações dadas nele saem, para a próxima revisão poder avaliar');
select is((select count(*)::int from public.avaliacao where turno_id = (select turno from outro)), 1, 'B7 a de outro turno da mesma conta fica');
select is((select concat_ws(' ', r.aval_total - x.p, r.aval_positivas - x.pp, e.aval_total - x.c, e.aval_positivas - x.cp) from rep0 x, public.profissional r, public.estabelecimento e where r.usuario_id = pg_temp.de(2) and e.id = pg_temp.de(10)),
  '0 0 1 1', 'B8 e a soma na reputação acompanha: só conta a que ficou');
select is(pg_temp.como(pg_temp.de(2), format('select to_jsonb(public.avaliar(%L, false))', (select id from t))) ->> 'code', null, 'B9 o profissional avalia de novo');
select is(pg_temp.como(pg_temp.de(1), format('select to_jsonb(public.avaliar(%L, true))', (select id from t))) ->> 'code', null, 'B10 e a casa também');

-- ── C. Nada sai para ninguém, e as contas comuns não mudam ─────────────────────
select privado.alertar_atrasos(), privado.alertar_fim_sem_checkout(), privado.alertar_vagas_vazias(), privado.enviar_lembretes_turno(), privado.fechar_turnos_e_vagas(), privado.fechar_selecoes(), privado.liberar_teto();
select is(pg_temp.avisos_da_revisao(), (select revisao from antes), 'C0 nenhum aviso novo para as contas de revisão');
select is(pg_temp.filas(), (select filas from antes), 'C1 nenhum aviso, e-mail, push ou despacho, nem depois das tarefas de cada minuto');
select ok((select count(*) from pg_class c where c.relnamespace = 'metrica'::regnamespace and c.relkind in ('v', 'm')) >= 8, 'C2 (as visões de uso foram lidas)');
-- Na mesma hora do "antes": há visão de uso com janela que anda (os últimos 28 dias), e medir em outra hora move as linhas da semente.
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
select is(pg_temp.uso(), (select uso from antes), 'C3 os números de uso não mudam');
select set_config('frila.agora', '2027-01-20 12:00:00+00', true);
select is(pg_temp.dos_outros(), (select outros from antes), 'C4 nenhuma linha das outras contas muda');
-- Sem a marca de revisão, a função não faz nada.
select privado.renovar_turno_terminado_da_demonstracao(privado.agora(), pg_temp.id(1), pg_temp.id(111), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'));
select is(pg_temp.dos_outros(), (select outros from antes), 'C5 chamada com contas comuns, não mexe nelas');
select is((select profissional_id from public.posicao where id = pg_temp.de(32)), (select id from public.profissional where usuario_id = pg_temp.de(2)), 'C6 e o turno terminado segue da conta de revisão');
select ok(not has_function_privilege('authenticated', 'privado.renovar_turno_terminado_da_demonstracao(timestamptz, uuid, uuid, uuid, uuid)', 'execute')
      and not has_function_privilege('service_role', 'privado.renovar_turno_terminado_da_demonstracao(timestamptz, uuid, uuid, uuid, uuid)', 'execute'), 'C7 só a renovação a chama');
select * from finish();
rollback;
