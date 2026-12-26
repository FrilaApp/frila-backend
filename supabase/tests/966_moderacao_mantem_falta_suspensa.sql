-- 966_moderacao_mantem_falta_suspensa.sql
--
-- Ocultar a vaga ou o texto dela não encerra a denúncia, então a falta que ela suspende continua suspensa, e a resposta não
-- anuncia volta. Quem a faz voltar a contar é o encerramento (20261225280000).
--   Vagas amanhã: 31 e 32, cada uma com uma pessoa que desistiu e denunciou   33 com denúncia sem falta   34 sem denúncia
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-966';
select plan(13);
alter table public.ocorrencia alter column criada_em set default privado.agora();
alter table public.vaga alter column publicado_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n, 'c966-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(2));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 966', '96600000000121', 'food_service', 'Rua Sintética 966', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 13) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, chave_cliente, publicado_por, estado)
select pg_temp.id(n), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), ini, ini + interval '3 hours', 'Rua Sintética 966', 'POINT(-47.8822 -15.7942)', 'Plano Piloto',
       15000, 1, true, false, false, 'Pessoa Sintética', 'Texto sintético', 'urgencia', gen_random_uuid(), pg_temp.id(1), 'preenchida'
  from (values (31, '2027-01-12 08:00:00+00'::timestamptz), (32, '2027-01-12 08:00:00+00'), (33, '2027-01-20 08:00:00+00'), (34, '2027-01-21 08:00:00+00')) v(n, ini);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(v.n * 10), g.id, g.inicio_em, g.fim_em, 'confirmada', pg_temp.id(v.prof), g.inicio_em - interval '12 days'
  from (values (31, 111), (32, 112), (33, 113)) v(n, prof) join public.vaga g on g.id = pg_temp.id(v.n);
insert into public.turno (id, posicao_id, valor_acordado_centavos) select pg_temp.id(n * 100), pg_temp.id(n * 10), 15000 from generate_series(31, 33) n;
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
create temp table d as
  select n, (pg_temp.como(p, format($q$ select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => %L, motivo => 'assedio', relato => 'Relato sintético', chave => gen_random_uuid(), turno_id => %L) $q$,
    pg_temp.id(21), pg_temp.id(n * 100))) ->> 'ocorrencia_id')::uuid as oc from (values (31, 11), (32, 12), (33, 13)) v(n, p);
select is((select count(*)::int from (values (11, 310), (12, 320)) v(p, pos) where pg_temp.como(v.p, format($q$ select public.cancelar_posicao(%L, 'Motivo sintético') $q$, pg_temp.id(v.pos))) ->> 'falta' = 'true'), 2, 'partida: as duas desistem no dia, com falta');
select ok(privado.falta_suspensa(pg_temp.id(310)) and privado.falta_suspensa(pg_temp.id(320)), 'e as duas faltas ficam suspensas');

-- ── A. Ocultar a vaga ──────────────────────────────────────────────────────────
create temp table r as select 31 as n, privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Motivo sintético', pg_temp.id(2)) as r;
select ok((select not r.r ?| array['aviso', 'faltas_que_voltam_a_contar'] from r where n = 31), 'A1 a operação não anuncia falta que volta a contar');
select ok((select r.r ->> 'acao' = 'ocultar' and (r.r ->> 'oculta')::boolean from r where n = 31), 'A2 o resto da resposta é o de antes');
select ok(privado.falta_suspensa(pg_temp.id(310)) and privado.falta_suspensa(pg_temp.id(320)), 'A3 as duas faltas seguem suspensas');

-- ── B. Ocultar só o texto ──────────────────────────────────────────────────────
insert into r select 32, privado.operacao_moderar_texto(pg_temp.id(32), 'ocultar', 'Motivo sintético', pg_temp.id(2));
select ok((select not r.r ?| array['aviso', 'faltas_que_voltam_a_contar'] and (r.r ->> 'texto_oculto')::boolean from r where n = 32), 'B1 idem, com a resposta de antes');
select ok(privado.falta_suspensa(pg_temp.id(320)), 'B2 e a falta segue suspensa');

-- ── C. Encerrar e anular ───────────────────────────────────────────────────────
select ok((privado.operacao_encerrar_denuncia((select oc from d where n = 31), 'Analisada, caso sintético', pg_temp.id(2)) ->> 'ja_estava_encerrada') = 'false', 'C1 quem opera encerra a denúncia');
select ok(not privado.falta_suspensa(pg_temp.id(310)) and (select falta from public.posicao where id = pg_temp.id(310)), 'C2 e só então a falta volta a contar, sem nada anulado sozinho');
select ok((privado.anular_falta(pg_temp.id(310), 'Denúncia procedente, caso sintético', pg_temp.id(2), (select oc from d where n = 31)) ->> 'falta_anulada')::boolean, 'C3 e ainda se pode anular');
select ok((privado.anular_falta(pg_temp.id(320), 'Denúncia procedente, caso sintético', pg_temp.id(2), (select oc from d where n = 32)) ->> 'falta_anulada')::boolean, 'C4 a suspensa se anula sem encerrar antes');
select ok((privado.operacao_moderar_conteudo(pg_temp.id(31), 'ocultar', 'Motivo sintético', pg_temp.id(2)) ->> 'ja_estava_oculta')::boolean, 'C5 ocultar de novo responde como antes');
select ok(not exists (select 1 from pg_proc p cross join unnest(array['anon', 'authenticated']) x
                       where p.pronamespace = 'privado'::regnamespace and p.proname in ('operacao_moderar_conteudo', 'operacao_moderar_texto') and has_function_privilege(x, p.oid, 'execute')), 'C6 nenhuma é executável pelo app');
select * from finish();
rollback;
