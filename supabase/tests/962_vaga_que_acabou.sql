-- 962_vaga_que_acabou.sql
--
-- detalhe_vaga da vaga encerrada ou cancelada só responde a quem tem ligação com ela (20261224230000, contrato 0.2.135).
--   Vagas: 31 publicada   32 preenchida   33 encerrada   34 cancelada
--   Profissionais: 11 sem ligação   12 candidatura expirada na 33 e na 34   13 candidatura retirada na 33 e na 34
--                  14 turno cumprido na 33 e confirmado na 32               15 falta na 33
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
set local frila.agendador_secret = 'segredo-de-teste-962';
select plan(17);
alter table public.vaga alter column publicado_em set default privado.agora();

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('96200000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'c962-' || n || '@frila.test', now(), now(), false, false
  from unnest(array[1, 11, 12, 13, 14, 15]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'c962-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 11, 12, 13, 14, 15]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  (pg_temp.id(21), 'Casa 962', '96200000000121', 'food_service', 'Rua Sintética 21', 'POINT(-47.72 -15.52)', 'Planaltina');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.65 -15.62)' from generate_series(11, 15) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v.n), e.id, (select id from public.funcao where nome = 'garçom'), v.ini, v.ini + interval '5 hours', e.endereco, e.ponto,
       'Planaltina', 15000, 2, true, false, false, 'Pessoa Sintética', 'selecao', gen_random_uuid(), pg_temp.id(1), v.ini - interval '9 days', v.estado::public.estado_vaga
  from (values (31, '2027-01-14 21:00:00+00'::timestamptz, 'publicada'), (32, '2027-01-15 21:00:00+00', 'preenchida'),
               (33, '2027-01-05 21:00:00+00', 'encerrada'), (34, '2027-01-16 21:00:00+00', 'cancelada')) v (n, ini, estado)
  cross join public.estabelecimento e where e.id = pg_temp.id(21);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(g.n), v.id, v.inicio_em, v.fim_em, g.estado::public.estado_posicao, pg_temp.id(g.prof), case when g.prof is not null then v.publicado_em end
  from (values (311, 31, 'aberta', null::int), (321, 32, 'confirmada', 114), (331, 33, 'cumprida', 114), (332, 33, 'cumprida', 115), (341, 34, 'cancelada', null))
       g (n, vaga, estado, prof) join public.vaga v on v.id = pg_temp.id(g.vaga);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(3320), pg_temp.id(332), 15000, 'nao_verificado');
insert into public.candidatura (posicao_id, profissional_id, estado) values
  (pg_temp.id(331), pg_temp.id(112), 'expirada'), (pg_temp.id(341), pg_temp.id(112), 'expirada'),
  (pg_temp.id(331), pg_temp.id(113), 'retirada'), (pg_temp.id(341), pg_temp.id(113), 'retirada');

-- O que a pessoa n lê da vaga: o estado, ou o código do erro.
create function pg_temp.le(n int, vaga uuid) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    r := public.detalhe_vaga(vaga) ->> 'estado';
  exception when others then
    r := (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
  end;
  reset role;
  perform set_config('request.jwt.claims', '', true);
  return r;
end $$;

-- ── A. Quem não tem ligação ────────────────────────────────────────────────────
select is(pg_temp.le(11, pg_temp.id(33)), 'nao_encontrado -', 'A1 a vaga encerrada responde 404');
select is(pg_temp.le(11, pg_temp.id(34)), 'nao_encontrado -', 'A2 a cancelada também');
select is(pg_temp.le(11, pg_temp.id(33)), pg_temp.le(11, pg_temp.id(99)), 'A3 é a mesma resposta de vaga que não existe');
select is(pg_temp.le(11, pg_temp.id(31)), 'publicada', 'A4 a publicada abre como antes');
select is(pg_temp.le(11, pg_temp.id(32)), 'preenchida', 'A5 a preenchida também');

-- ── B. Quem se candidatou ──────────────────────────────────────────────────────
select is(pg_temp.le(12, pg_temp.id(33)), 'encerrada', 'B1 candidatura expirada: abre a encerrada');
select is(pg_temp.le(12, pg_temp.id(34)), 'cancelada', 'B2 e a cancelada, que a tela usa para dizer que a casa cancelou');
select is(pg_temp.le(13, pg_temp.id(33)), 'encerrada', 'B3 candidatura retirada: abre a encerrada');
select is(pg_temp.le(13, pg_temp.id(34)), 'cancelada', 'B4 e a cancelada');

-- ── C. Quem teve o turno ───────────────────────────────────────────────────────
select is(pg_temp.le(14, pg_temp.id(33)), 'encerrada', 'C1 turno cumprido: abre');
select is(pg_temp.le(15, pg_temp.id(33)), 'encerrada', 'C2 falta: abre');
select is(pg_temp.le(14, pg_temp.id(34)), 'nao_encontrado -', 'C3 o turno numa vaga não abre a outra da mesma casa');

-- ── D. A vaga acaba com o turno em andamento ───────────────────────────────────
update public.vaga set estado = 'encerrada' where id = pg_temp.id(32);
select is(pg_temp.le(14, pg_temp.id(32)), 'encerrada', 'D1 quem está no turno continua abrindo: o app mede a chegada pelo ponto da vaga');
select is(pg_temp.le(11, pg_temp.id(32)), 'nao_encontrado -', 'D2 e quem não tem ligação deixa de abrir');

-- ── E. O resto da função não mudou ─────────────────────────────────────────────
select is(pg_temp.le(1, pg_temp.id(33)), 'perfil_incompativel -', 'E1 a conta de contratante recebe o erro de sempre');
select ok(has_function_privilege('authenticated', 'public.detalhe_vaga(uuid)', 'execute') and not has_function_privilege('anon', 'public.detalhe_vaga(uuid)', 'execute'), 'E2 as permissões são as mesmas');
select ok((select prosecdef and proconfig::text like '%search_path=%' from pg_proc where oid = 'public.detalhe_vaga(uuid)'::regprocedure), 'E3 e a proteção da função também');

select * from finish();
rollback;
