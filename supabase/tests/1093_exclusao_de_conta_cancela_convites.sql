-- 1093_exclusao_de_conta_cancela_convites.sql
--
-- Excluir a conta também cancela os convites pendentes ligados à pessoa nas casas dela que continuam com gente
-- (20261225442000). Ids `10930000`, só dados sintéticos; os documentos são fictícios que o projeto já usa.
-- A conta 1 sai: administra as casas 1 e 2 (com outras pessoas), a 3 (sozinha) e a 4, de pessoa física (com outra pessoa),
-- que tem uma denúncia em apuração. A conta 8 sai sem convite nenhum ligado a ela, e a 9 sai com a guarda fora.
--   A  a resposta da exclusão
--   B  o que cai nas casas que continuam, o que fica, e a casa que fica vazia
--   C  o convite preso pela guarda não se perde
--   D  quem não tem convite
--   E  com a guarda fora, a exclusão segue e o código não abre
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agora = '2027-01-10 12:00:00+00';
select plan(21);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10930000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare
  r jsonb;
  quem text := json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text;
begin
  execute 'set local role authenticated';
  execute format('set local request.jwt.claims = %L', quem);
  execute sql into r;
  reset role; execute 'reset request.jwt.claims';
  return r;
exception when sqlstate 'PGRST' then
  reset role; execute 'reset request.jwt.claims';
  return to_jsonb((sqlerrm::jsonb ->> 'code') || coalesce(' ' || (sqlerrm::jsonb ->> 'details'), ''));
end $$;
create function pg_temp.aceitar(conta int, convite int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.aceitar_convite_membro(%L)', 'tok-1093-' || convite)) $$;
create function pg_temp.existe(convite int) returns boolean language sql as
  $$ select exists (select 1 from privado.convite_membro where id = pg_temp.id(200 + convite)) $$;
create function pg_temp.retrato(variadic convites int[]) returns text language sql as
  $$ select string_agg(id || ' ' || expira_em || ' ' || coalesce(usado_em::text, '-'), ', ' order by id)
       from privado.convite_membro where id in (select pg_temp.id(200 + n) from unnest(convites) n) $$;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1093.invalid',
       now(), now(), now(), false, false
  from generate_series(1, 12) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 11 then 'profissional' else 'contratante' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'p' || n || '@t1093.invalid', '1990-01-01', '2026-11-13', now()
  from generate_series(1, 12) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(100 + c.n), 'Casa Sintética 1093-' || c.n, c.documento, 'evento', 'Rua Sintética ' || c.n,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (1, '99999999999900'), (2, '99999999999901'), (3, '99999999999902'), (4, '99300000121'), (5, '99999999999907')) c(n, documento);
insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel)
select pg_temp.id(100 + c.casa), pg_temp.id(c.conta), 'administrador'
  from (values (1, 1), (1, 2), (2, 1), (2, 5), (3, 1), (4, 1), (4, 10), (5, 8), (5, 9), (5, 12)) c(casa, conta);
insert into public.ocorrencia (id, tipo, turno_id, estabelecimento_id, autor_id, motivo, relato, criada_em)
values (pg_temp.id(61), 'denuncia', null, pg_temp.id(104), pg_temp.id(11), 'outro', 'Relato sintético', '2027-01-09 12:00+00');

-- n, casa, convidada, quem enviou, usado em
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em, usado_em)
select pg_temp.id(200 + c.n), pg_temp.id(100 + c.casa), 'p' || c.conta || '@t1093.invalid', 'operador', pg_temp.id(c.de),
       encode(sha256(convert_to('tok-1093-' || c.n, 'UTF8')), 'hex'), '2027-01-09 10:00+00', '2027-01-16 10:00+00', c.usado::timestamptz
  from (values (1, 1, 6, 1, null), (2, 1, 1, 2, null), (3, 1, 7, 2, null), (4, 2, 6, 1, null), (5, 2, 7, 5, null),
               (6, 3, 6, 1, null), (7, 5, 7, 9, null), (8, 4, 6, 1, null), (9, 1, 6, 1, '2027-01-09 11:00+00'), (10, 4, 7, 10, null),
               (11, 5, 6, 9, null)) c(n, casa, conta, de, usado);

create temp table antes (retrato text);
insert into antes select pg_temp.retrato(3, 5, 7, 9, 10, 11);
create temp table feito (resposta jsonb);

-- ── A. A resposta ─────────────────────────────────────────────────────────────
select lives_ok($$ insert into feito select privado.excluir_conta(pg_temp.id(1)) $$, 'A1: a exclusão segue');
select is((select array_agg(k order by k) from feito, jsonb_object_keys(feito.resposta) k),
          array['dados_apagados_ate', 'perfil_removido_em', 'turnos_cancelados'], 'A2: responde os mesmos campos');
select ok((select estado = 'anonimizada' and email is null from public.usuario where id = pg_temp.id(1))
          and not exists (select 1 from public.membro_estabelecimento where usuario_id = pg_temp.id(1)), 'A3: a conta sai e deixa as equipes');

-- ── B. Os convites ────────────────────────────────────────────────────────────
select ok(not pg_temp.existe(1), 'B1: cai o que ela enviou na casa que continua');
select ok(not pg_temp.existe(2), 'B2: cai o enviado para o e-mail dela');
select ok(not pg_temp.existe(4), 'B3: na segunda casa também');
select is(pg_temp.retrato(3, 5, 7, 9, 10, 11), (select retrato from antes), 'B4: ficam os de outras pessoas e o já usado');
select ok((select usado_em is null and expira_em <= privado.agora() from privado.convite_membro where id = pg_temp.id(206))
          and (select sem_membros_em is not null from public.estabelecimento where id = pg_temp.id(103)),
          'B5: na casa que fica vazia o convite vence e a linha fica');
select is(pg_temp.aceitar(6, 1) #>> '{}', 'convite_invalido', 'B6: o código cancelado não vale');
select is(pg_temp.aceitar(6, 6) #>> '{}', 'convite_invalido', 'B7: nem o da casa vazia');
select is(pg_temp.aceitar(7, 5) ->> 'papel', 'operador', 'B8: o de outra pessoa ainda vale');

-- ── C. A guarda ───────────────────────────────────────────────────────────────
select ok(not pg_temp.existe(8), 'C1: o convite da casa em apuração sai do app');
select is((select dados ->> 'email' from privado.guarda_da_apuracao where origem = 'convite' and origem_id = pg_temp.id(208)),
          'p6@t1093.invalid', 'C2: e a cópia dele fica na guarda');

-- ── D. Quem não tem convite ───────────────────────────────────────────────────
delete from antes;
insert into antes select pg_temp.retrato(7, 10, 11);
select lives_ok($$ select privado.excluir_conta(pg_temp.id(8)) $$, 'D1: a exclusão segue');
select is(pg_temp.retrato(7, 10, 11), (select retrato from antes), 'D2: nenhum convite muda');
select ok(not exists (select 1 from public.membro_estabelecimento where usuario_id = pg_temp.id(8)), 'D3: e a pessoa sai da equipe');

-- ── E. A guarda fora ──────────────────────────────────────────────────────────
-- A cópia da guarda falha de propósito: a linha fica para a rotina do dia seguinte, e o código já não vale.
create or replace function privado.guardar_peca(p_origem text, p_id uuid, p_vaga uuid, p_dados jsonb, p_nunca_antes_de timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $$ begin raise exception 'guarda_fora'; end $$;
select lives_ok($$ select privado.excluir_conta(pg_temp.id(9)) $$, 'E1: a exclusão não falha por causa do convite');
select ok(pg_temp.existe(11), 'E2: a linha fica');
select is(pg_temp.aceitar(6, 11) #>> '{}', 'convite_invalido', 'E3: e o código não abre');
select ok((select estado = 'anonimizada' from public.usuario where id = pg_temp.id(9)), 'E4: a conta saiu');
select ok(not exists (select 1 from privado.convite_membro where estabelecimento_id = pg_temp.id(105) and usado_em is null
                       and expira_em > privado.agora() and convidado_por = pg_temp.id(9)), 'E5: sem convite pendente dela');

select * from finish();
rollback;
