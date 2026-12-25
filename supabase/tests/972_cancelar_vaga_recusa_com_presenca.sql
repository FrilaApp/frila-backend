-- 972_cancelar_vaga_recusa_com_presenca.sql
--
-- A vaga com alguém de presença confirmada não se cancela, nem a que já começou (20261224245000). A exclusão e a suspensão da conta
-- não mudam. Turnos das 21:00 às 02:00; dois lugares por vaga, um deles sem ninguém.
--   31  presença confirmada às 20:30      32  chegada por confirmar      33  ninguém chegou      34  saída registrada antes do início
--   35  a casa exclui a conta, com alguém presente      36  a casa é suspensa, com alguém presente      37  quem está presente exclui a conta
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-972';
select plan(23);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('97200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');
-- A casa 1 cuida das vagas 31 a 34 e 37; a 5, da 35; a 6, da 36. A 2 é da Equipe Frila.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c972-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 5, 6, 11, 12, 13, 14, 15, 16, 17]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(20 + n), 'Casa 972 ' || n, '9720000000012' || n, 'food_service', 'Rua Sintética 972', 'POINT(-47.8822 -15.7942)', 'Plano Piloto' from unnest(array[1, 5, 6]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(n), pg_temp.id(20 + n), 'administrador' from unnest(array[1, 5, 6]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 17) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(30 + n), pg_temp.id(20 + casa), (select id from public.funcao where nome = 'garçom'), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'Rua Sintética 972', 'POINT(-47.8822 -15.7942)',
       'Plano Piloto', 15000, 2, true, false, false, 'Pessoa Sintética', 'Traje sintético', 'Observação sintética', 'urgencia', gen_random_uuid(), pg_temp.id(casa), '2027-01-07 21:00+00', 'publicada'
  from generate_series(1, 7) n, lateral (select case n when 5 then 5 when 6 then 6 else 1 end as casa) c;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(4010 + n), pg_temp.id(30 + n), '2027-01-11 21:00+00', '2027-01-12 02:00+00', 'confirmada', pg_temp.id(110 + n), '2027-01-08 21:00+00' from generate_series(1, 7) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em) select pg_temp.id(4090 + n), pg_temp.id(30 + n), '2027-01-11 21:00+00', '2027-01-12 02:00+00' from generate_series(1, 7) n;
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(5010 + n), pg_temp.id(4010 + n), 15000 from generate_series(1, 7) n;
create function pg_temp.como(conta int, sql text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    r := sqlerrm::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return coalesce((r ->> 'code') || ' ' || coalesce(r ->> 'details', '-'), 'ok ' || coalesce(r ->> 'estado', '-') || ' ' || coalesce(r ->> 'posicoes_canceladas', '-'));
end $$;
create function pg_temp.cancelar(conta int, v int) returns text language sql as
  $$ select pg_temp.como(conta, format($q$ select public.cancelar_vaga(%L, 'Motivo sintético') $q$, pg_temp.id(v))) $$;
create function pg_temp.estado(v int) returns text language sql as
  $$ select g.estado || ': ' || (select string_agg(p.estado::text, ' ' order by p.estado) from public.posicao p where p.vaga_id = g.id) from public.vaga g where g.id = pg_temp.id(v) $$;
create function pg_temp.avisos(n int) returns int language sql as
  $$ select count(*)::int from public.notificacao where usuario_id = pg_temp.id(n) and tipo = 'cancelamento' $$;

select pg_temp.agora('2027-01-11 20:30:00');
create temp table chegadas as select n, pg_temp.como(10 + n, format('select public.fazer_checkin(%L, 300, %L)', pg_temp.id(5010 + n), privado.agora())) as r from unnest(array[1, 2, 4, 5, 6, 7]) n;
select is((select count(*)::int from chegadas where r like 'ok%'), 6, 'partida: seis chegam meia hora antes');
select is((select count(*)::int from unnest(array[1, 5, 6, 7]) n where pg_temp.como(case n when 5 then 5 when 6 then 6 else 1 end, format('select public.confirmar_checkin_manual(%L)', pg_temp.id(5010 + n))) like 'ok%'), 4, 'e as casas confirmam quatro');
-- Saída antes do início: a develop não aceita mais, mas o servidor pode ter turnos assim.
update public.turno set checkout_em = privado.agora(), checkout_recebido_em = privado.agora() where id = pg_temp.id(5014);

-- ── A. Alguém com a presença confirmada ou a saída registrada ──────────────────
select is(pg_temp.cancelar(1, 31), 'posicao_nao_cancelavel presenca_confirmada', 'A1 com a presença confirmada, a vaga não se cancela');
select is(pg_temp.estado(31) || pg_temp.avisos(11), 'publicada: aberta confirmada0', 'A2 nada muda e ninguém é avisado');
select is(pg_temp.cancelar(1, 34), 'posicao_nao_cancelavel presenca_confirmada', 'A3 nem com a saída registrada, mesmo sem a casa confirmar a chegada');

-- ── B. Ninguém confirmado: como antes ──────────────────────────────────────────
select is(pg_temp.cancelar(1, 32), 'ok cancelada 2', 'B1 a chegada por confirmar não impede');
select is(pg_temp.estado(32) || ' ' || pg_temp.avisos(12) || ' ' || (select falta from public.posicao where id = pg_temp.id(4012)), 'cancelada: cancelada cancelada 1 false', 'B2 a vaga sai, com um aviso e sem falta');

-- ── C. A exclusão e a suspensão da conta não mudam ─────────────────────────────
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(5)), 'C1 a casa com alguém presente exclui a conta');
select is(pg_temp.estado(35) || ' ' || pg_temp.avisos(15), 'cancelada: cancelada cancelada 1', 'C2 a vaga e o turno saem, com o aviso');
select is((select concat_ws('|', local, responsavel_local, traje, observacoes) from public.vaga where id = pg_temp.id(35)), '[removido por exclusão de conta]|[removido por exclusão de conta]',
          'C3 o endereço, quem recebe, o traje e as observações saem na hora');
-- O operador das ações abaixo é da lista da equipe (20261225230000).
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(2)) on conflict do nothing;
select lives_ok(format('select privado.operacao_suspender_conta(%L, %L, %L)', pg_temp.id(6), 'Motivo sintético', pg_temp.id(2)), 'C4 outra casa com alguém presente é suspensa');
select is(pg_temp.estado(36) || ' ' || pg_temp.avisos(16), 'cancelada: cancelada cancelada 1', 'C5 a vaga e o turno saem, com o aviso');
select lives_ok(format('select privado.excluir_conta(%L)', pg_temp.id(17)), 'C6 quem está presente exclui a conta');
select is(pg_temp.estado(37), 'publicada: aberta aberta cancelada', 'C7 o turno sai e o lugar reabre, como antes');
select is(pg_temp.cancelar(1, 37), 'ok cancelada 2', 'C8 e a casa pode cancelar a vaga, agora sem ninguém presente');

-- ── D. Depois do início ────────────────────────────────────────────────────────
select pg_temp.agora('2027-01-11 21:00:00');
select is(pg_temp.cancelar(1, 33), 'vaga_encerrada -', 'D1 na hora do início, a vaga não se cancela');
select is(pg_temp.estado(33), 'publicada: aberta confirmada', 'D2 e nada muda');
select is(pg_temp.cancelar(1, 31), 'vaga_encerrada -', 'D3 com ou sem alguém presente, a resposta é a mesma');
select is(pg_temp.cancelar(1, 32), 'ok cancelada 2', 'D4 o reenvio do cancelamento feito antes continua respondendo 200');
select pg_temp.agora('2027-01-11 21:15:00');
select is(pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(4013))), 'ok - -', 'D5 quem não veio segue pelo caminho do atraso');
select is((select estado || ' ' || falta from public.posicao where id = pg_temp.id(4013)), 'cancelada true', 'D6 com a falta');

-- ── E. Quem não é da casa ──────────────────────────────────────────────────────
select is(pg_temp.cancelar(6, 31), 'sem_permissao conta_suspensa', 'E1 a conta suspensa não cancela');
select is(pg_temp.cancelar(2, 31), 'nao_encontrado -', 'E2 e quem é de fora não fica sabendo se há alguém presente');
select * from finish();
rollback;
