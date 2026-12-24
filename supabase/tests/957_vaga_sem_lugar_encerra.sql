-- 957_vaga_sem_lugar_encerra.sql
--
-- A vaga começada que ficou sem lugar aberto nem confirmado se encerra na execução seguinte do agendador, que roda de
-- minuto em minuto (20261224170000). Turno das 18h às 23h (UTC).
--   31  um lugar, reaberto por atraso            32  dois lugares: um reaberto, outro com alguém trabalhando
--   33  já estava sem lugar antes da migração    34  lugar vazio desde a publicação, nunca reaberto
--   35  a casa tira a única pessoa depois do início     36  atraso marcado a menos de uma hora do fim
--   37  sem lugar, mas só começa amanhã
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-957';
select plan(27);
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('95700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', '2027-01-11 ' || em || '+00', true) $$;
select pg_temp.agora('12:00:00');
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
       'c957-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 15, 16]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 957', '95700000000121', 'food_service', 'Rua Sintética 957', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 15, 16]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'),
       '2027-01-11 18:00:00+00'::timestamptz + case when n = 37 then interval '1 day' else interval '0' end,
       '2027-01-11 23:00:00+00'::timestamptz + case when n = 37 then interval '1 day' else interval '0' end,
       'Rua Sintética 957', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, case n when 32 then 2 else 1 end, true, false, false, 'Pessoa Sintética',
       'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00:00+00', case when n in (31, 32, 35, 36) then 'preenchida' else 'publicada' end::public.estado_vaga
  from generate_series(31, 37) n;
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(p.id), pg_temp.id(p.vaga), g.inicio_em, g.fim_em, p.estado::public.estado_posicao,
       case when p.prof is not null then pg_temp.id(100 + p.prof) end, case when p.prof is not null then '2027-01-10 13:00:00+00'::timestamptz end
  from (values (311, 31, 'confirmada', 11), (321, 32, 'confirmada', 12), (322, 32, 'confirmada', 13), (331, 33, 'cancelada', null), (341, 34, 'aberta', null),
               (351, 35, 'confirmada', 15), (361, 36, 'confirmada', 16), (371, 37, 'cancelada', null)) p (id, vaga, estado, prof)
  join public.vaga g on g.id = pg_temp.id(p.vaga);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, reaberta_por_atraso_de)
values (pg_temp.id(332), pg_temp.id(33), '2027-01-11 18:00:00+00', '2027-01-11 23:00:00+00', 'cancelada', pg_temp.id(331));
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(1000 + n), pg_temp.id(n), 15000 from unnest(array[311, 321, 322, 351, 361]) n;

create function pg_temp.vaga(n int) returns text language sql as $$ select estado::text from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.painel(n int) returns text language sql as $$
  select i->>'estado' from jsonb_array_elements(pg_temp.como(1, format('select public.painel_estabelecimento(%L, %L, %L)', pg_temp.id(21), '2027-01-11', '2027-01-12'))->'vagas') i
   where i->'vaga'->>'id' = pg_temp.id(n)::text $$;

-- Quem está na 322 chega; a casa reabre os lugares de quem não veio, pela RPC.
select pg_temp.agora('18:05:00');
update public.turno set checkin_em = '2027-01-11 18:05:00+00', checkin_recebido_em = '2027-01-11 18:05:00+00', checkin_tipo = 'geolocalizado', checkin_distancia_m = 20, verificacao = 'verificado' where id = pg_temp.id(1322);
select pg_temp.agora('18:30:00');
select ok(not (pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(311))) ? 'code'), 'a casa reabre por atraso o lugar da 31');
select ok(not (pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(321))) ? 'code'), 'e o da 32');
select is(pg_temp.vaga(31) || ' ' || pg_temp.vaga(32), 'publicada publicada', 'as duas voltam a publicada');

-- ── A. A única pessoa sai com o turno em andamento ─────────────────────────────
select is(pg_temp.como(1, format($$ select public.cancelar_posicao(%L, 'Motivo sintético') $$, pg_temp.id(351)))->>'reaberta', 'false', 'A1 a casa tira a única pessoa da 35 depois do início, e o lugar não reabre');
select is(pg_temp.vaga(35), 'preenchida', 'A2 até o agendador rodar, a vaga segue como completa');
select lives_ok('select privado.alertar_atrasos()', 'A3 o agendador roda');
select is(pg_temp.vaga(35), 'encerrada', 'A4 e a vaga sem ninguém se encerra');
select is(pg_temp.painel(35), 'encerrada', 'A5 a casa lê isso no painel');
select is(pg_temp.vaga(33), 'encerrada', 'A6 a que já estava presa sem lugar se encerra na primeira execução');
select is(pg_temp.vaga(37), 'publicada', 'A7 a que ainda não começou não é tocada');
select pg_temp.agora('21:59:59');
select lives_ok('select privado.alertar_atrasos()', 'A8 um segundo antes da última hora');
select is(pg_temp.vaga(31) || ' ' || (select count(*) from public.posicao where vaga_id = pg_temp.id(31) and estado = 'aberta'), 'publicada 1', 'A9 com o lugar reaberto ainda à espera, a 31 segue publicada');

-- ── B. Uma hora antes do fim ───────────────────────────────────────────────────
select pg_temp.agora('22:00:00');
select lives_ok('select privado.alertar_atrasos()', 'B1 o agendador roda');
select is((select count(*)::int from public.posicao where vaga_id in (pg_temp.id(31), pg_temp.id(32)) and estado = 'aberta'), 0, 'B2 os lugares reabertos fecham');
select is(pg_temp.vaga(31), 'encerrada', 'B3 sem lugar nenhum, a vaga se encerra na hora');
select is(pg_temp.painel(31), 'encerrada', 'B4 e a casa lê isso no painel');
select is(pg_temp.vaga(32), 'publicada', 'B5 com alguém trabalhando, a vaga não se encerra');
select is(pg_temp.vaga(34), 'publicada', 'B7 a vaga com lugar aberto que nunca foi reaberto não é tocada');

select pg_temp.agora('22:10:00');
select is(pg_temp.vaga(36), 'preenchida', 'B8 com a pessoa atrasada ainda confirmada, a 36 não se encerra');
select ok(not (pg_temp.como(1, format('select public.reabrir_por_atraso(%L)', pg_temp.id(361))) ? 'code'), 'B9 a casa marca o atraso a 50 minutos do fim, e o lugar não reabre');
select privado.alertar_atrasos();
select is(pg_temp.vaga(36), 'encerrada', 'B10 a vaga sem ninguém se encerra');

-- ── C. O resto do turno não depende da vaga publicada ──────────────────────────
select ok(not (pg_temp.como(13, format($$ select public.fazer_checkout(%L, 20, '2027-01-11 22:00:00+00') $$, pg_temp.id(1322))) ? 'code'), 'C1 quem trabalhou registra a saída');
select pg_temp.agora('23:00:00');
select lives_ok('select privado.fechar_turnos_e_vagas()', 'C2 o fechamento do fim do turno roda');
select is(pg_temp.vaga(31) || ' ' || pg_temp.vaga(32) || ' ' || pg_temp.vaga(34), 'encerrada encerrada encerrada', 'C3 no fim, todas terminam encerradas, como antes');
select is((select count(*)::int from public.notificacao where tipo = 'avaliacao_disponivel' and referencia_id = pg_temp.id(1322)), 2, 'C4 a avaliação abre para os dois lados');
select is((select falta from public.posicao where id = pg_temp.id(311)), true, 'C5 a falta de quem não veio continua');
select is((select count(*)::int from privado.auditoria_ciclo where entidade = 'vaga' and entidade_id = pg_temp.id(31) and estado_novo = 'encerrada'), 1, 'C6 a vaga se encerra uma vez só');

select * from finish();
rollback;
