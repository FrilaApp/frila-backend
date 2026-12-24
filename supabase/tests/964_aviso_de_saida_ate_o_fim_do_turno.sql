-- 964_aviso_de_saida_ate_o_fim_do_turno.sql
--
-- A pessoa sai com o turno em andamento: o aviso à casa vale até o fim do turno (20261224232000).
--   Turno das 21:00 às 02:00.  11 sai antes do início   12 sai na hora do início   13 sai no meio   14 é tirada pela casa no meio
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-964';
select plan(14);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c964-' || n || '@frila.test', '1990-01-01', '2026-11-13', now() from unnest(array[1, 11, 12, 13, 14]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 964', '96400000000121', 'food_service', 'Rua Sintética 964', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 14) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, estado)
values (pg_temp.id(31), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00:00+00', '2027-01-12 02:00:00+00', 'Rua Sintética 964',
        'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 4, true, false, false, 'Pessoa Sintética', 'urgencia', gen_random_uuid(), pg_temp.id(1), 'preenchida');
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + n), v.id, v.inicio_em, v.fim_em, 'confirmada', pg_temp.id(100 + n), v.inicio_em - interval '2 days' from public.vaga v cross join generate_series(11, 14) n where v.id = pg_temp.id(31);
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(400 + n), pg_temp.id(300 + n), 15000 from generate_series(11, 14) n;

create function pg_temp.cancelar(conta int, n int) returns boolean language plpgsql as $$
declare r jsonb; v_posicao uuid := pg_temp.id(300 + n);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := public.cancelar_posicao(v_posicao, 'Motivo sintético');
  reset role;
  return r ? 'posicao_id';
end $$;
-- O aviso do cancelamento da posição da pessoa n, a quem ele foi, já perdeu a validade?
create function pg_temp.expirou(n int, para int) returns boolean language sql as $$
  select privado.notificacao_expirada(x.id) from public.notificacao x where x.tipo = 'cancelamento' and x.referencia_id = pg_temp.id(300 + n) and x.usuario_id = pg_temp.id(para) $$;

select ok(pg_temp.cancelar(11, 11), 'A1 a pessoa sai antes do início');
select is(pg_temp.expirou(11, 1), false, 'A2 a casa tem o aviso, e ele vale');
select pg_temp.agora('2027-01-11 21:00:00');
select is(pg_temp.expirou(11, 1), true, 'A3 no início da vaga ele perde a validade, como antes');
select ok(pg_temp.cancelar(12, 12), 'B1 a pessoa sai na hora do início');
select is(pg_temp.expirou(12, 1), false, 'B2 o aviso à casa vale');
select pg_temp.agora('2027-01-11 23:30:00');
select ok(pg_temp.cancelar(13, 13), 'B3 a pessoa sai no meio do turno');
select is(pg_temp.expirou(13, 1), false, 'B4 o aviso à casa vale');
select ok(pg_temp.cancelar(1, 14), 'C1 a casa tira a pessoa no meio do turno');
select is(pg_temp.expirou(14, 14), true, 'C2 o aviso à pessoa segue o prazo de sempre');
select pg_temp.agora('2027-01-12 01:59:59');
select is(array[pg_temp.expirou(12, 1), pg_temp.expirou(13, 1)], array[false, false], 'D1 um segundo antes do fim, os dois ainda valem');
select pg_temp.agora('2027-01-12 02:00:00');
select is(array[pg_temp.expirou(12, 1), pg_temp.expirou(13, 1)], array[true, true], 'D2 no fim do turno, perdem a validade');
select is((select count(*)::int from public.notificacao where tipo = 'cancelamento' and referencia_id in (pg_temp.id(312), pg_temp.id(313)) and usuario_id = pg_temp.id(1)), 2, 'D3 é um aviso por saída');
select ok(not has_function_privilege('authenticated', 'privado.notificacao_expirada_pelo_relogio(uuid)', 'execute'), 'E1 a função continua fora do alcance do app');
select is((select privado.notificacao_expirada_pelo_relogio(gen_random_uuid())), true, 'E2 aviso que não existe conta como vencido');
select * from finish();
rollback;
