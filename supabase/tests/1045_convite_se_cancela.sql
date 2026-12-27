-- 1045_convite_se_cancela.sql
--
-- O convite pendente da casa se lista e se cancela (20261225392000, contrato 0.2.158). Ids `10450000`, só dados sintéticos.
-- Contas: 1 administra a casa 1; 2 é operador dela; 3 administra a casa 2; 4 é profissional; 5 administra a casa 3, que
-- fica sem ninguém; 6 e 7 são convidados.
--   A  quem pode listar e cancelar, e a ordem das recusas
--   B  aceito e vencido têm recusa própria; o cancelado some, com o e-mail, e o código dele não vale mais
--   C  casa que ficou sem ninguém, com convite pendente
--   D  cancelado, o código deixa de valer sempre
-- A corrida com o aceite, em duas conexões, está em scripts/corrida-cancelar-convite.sh.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agora = '2027-01-10 12:00:00+00';
select plan(32);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10450000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare
  r jsonb;
  -- Antes de trocar de papel: `authenticated` não executa os ajudantes do teste.
  quem text := case when conta is null then '{"role":"authenticated"}'
                    else json_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text end;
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
create function pg_temp.listar(conta int, casa int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.convites_do_estabelecimento(%L)', pg_temp.id(100 + casa))) $$;
create function pg_temp.cancelar(conta int, convite int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.cancelar_convite_membro(%L)', pg_temp.id(200 + convite))) $$;
create function pg_temp.aceitar(conta int, convite int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.aceitar_convite_membro(%L)', 'tok-1045-' || convite)) $$;
create function pg_temp.existe(convite int) returns boolean language sql as
  $$ select exists (select 1 from privado.convite_membro where id = pg_temp.id(200 + convite)) $$;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1045.invalid',
       now(), now(), now(), false, false
  from generate_series(1, 7) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 4 then 'profissional' else 'contratante' end::public.perfil_conta, 'Pessoa Sintética ' || n,
       'p' || n || '@t1045.invalid', '1990-01-01', '2026-11-13', now()
  from generate_series(1, 7) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(304), pg_temp.id(4), 'POINT(-47.8822 -15.7942)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(100 + n), 'Casa Sintética 1045-' || n, '1045000000010' || n, 'food_service', 'Rua Sintética ' || n,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from generate_series(1, 3) n;
insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel) values
  (pg_temp.id(101), pg_temp.id(1), 'administrador'), (pg_temp.id(101), pg_temp.id(2), 'operador'),
  (pg_temp.id(102), pg_temp.id(3), 'administrador'), (pg_temp.id(103), pg_temp.id(5), 'administrador');

-- n, casa, e-mail de quem foi convidado, criado em, vence em
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em)
select pg_temp.id(200 + c.n), pg_temp.id(100 + c.casa), 'p' || c.conta || '@t1045.invalid', 'operador', pg_temp.id(c.de),
       encode(sha256(convert_to('tok-1045-' || c.n, 'UTF8')), 'hex'), c.criado::timestamptz, c.vence::timestamptz
  from (values (1, 1, 6, 1, '2027-01-08 10:00+00', '2027-01-15 10:00+00'),
               (2, 1, 7, 1, '2027-01-09 10:00+00', '2027-01-16 10:00+00'),
               (3, 1, 6, 1, '2027-01-03 12:00+00', '2027-01-10 12:00+00'),   -- vence exatamente agora
               (4, 1, 7, 1, '2027-01-09 11:00+00', '2027-01-16 11:00+00'),
               (5, 3, 6, 5, '2027-01-09 12:00+00', '2027-01-16 12:00+00')) c(n, casa, conta, de, criado, vence);

-- ── A. Quem pode ──────────────────────────────────────────────────────────────
select ok(not has_function_privilege('anon', 'public.cancelar_convite_membro(uuid)', 'execute')
          and not has_function_privilege('anon', 'public.convites_do_estabelecimento(uuid)', 'execute'), 'A1: sem sessão não executa');
select is((select array_agg(x ->> 'convite_id' order by ord) from jsonb_array_elements(pg_temp.listar(1, 1)) with ordinality t(x, ord)),
          array[pg_temp.id(204)::text, pg_temp.id(202)::text, pg_temp.id(201)::text], 'A2: os pendentes, do mais novo para o mais antigo, sem o vencido');
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.listar(1, 1) -> 0) k),
          array['convite_id', 'criado_em', 'email', 'expira_em', 'papel'], 'A3: a lista não leva o token nem o resumo dele');
select is(pg_temp.listar(2, 1), '"sem_permissao"'::jsonb, 'A4: operador não lista');
select is(pg_temp.listar(3, 1), '"sem_permissao"'::jsonb, 'A5: administrador de outra casa não lista');
select is(pg_temp.listar(4, 1) #>> '{}', 'perfil_incompativel', 'A6: profissional não lista');
select is(pg_temp.listar(null, 1), '"nao_autenticado"'::jsonb, 'A7: sem conta não lista');
select is(pg_temp.cancelar(null, 1), '"nao_autenticado"'::jsonb, 'A8: sem conta não cancela');
select is(pg_temp.cancelar(4, 1) #>> '{}', 'perfil_incompativel', 'A9: profissional não cancela');
select is(pg_temp.cancelar(1, 99), '"nao_encontrado"'::jsonb, 'A10: convite que não existe');
select is(pg_temp.cancelar(3, 1), '"nao_encontrado"'::jsonb, 'A11: quem é de outra casa não descobre que o convite existe');
select is(pg_temp.cancelar(2, 1), '"sem_permissao"'::jsonb, 'A12: operador da casa não cancela');
select ok(pg_temp.existe(1), 'A13: nenhuma recusa apagou o convite');

-- ── B. O que se cancela ───────────────────────────────────────────────────────
select is(pg_temp.cancelar(1, 3), '"convite_expirado"'::jsonb, 'B1: o vencido tem recusa própria, já no instante do prazo');
select is(pg_temp.aceitar(7, 4) ->> 'papel', 'operador', 'B2: o quarto convite é aceito');
select is(pg_temp.cancelar(1, 4), '"convite_ja_aceito"'::jsonb, 'B3: o aceito não se cancela');
select ok(exists (select 1 from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(101) and usuario_id = pg_temp.id(7)),
          'B4: e quem entrou continua na equipe');
select is(pg_temp.cancelar(1, 1), jsonb_build_object('convite_id', pg_temp.id(201), 'cancelado', true), 'B5: o pendente se cancela');
select ok(not pg_temp.existe(1), 'B6: o convite sai, com o e-mail do convidado');
select is(pg_temp.aceitar(6, 1) #>> '{}', 'convite_invalido', 'B7: o código cancelado não vale mais');
select is(pg_temp.cancelar(1, 1), '"nao_encontrado"'::jsonb, 'B8: repetir o cancelamento responde que não há convite');
select is((select array_agg(x ->> 'convite_id') from jsonb_array_elements(pg_temp.listar(1, 1)) x), array[pg_temp.id(202)::text],
          'B9: a lista fica só com o que ainda se pode aceitar');

-- ── C. Casa que ficou sem ninguém ─────────────────────────────────────────────
select lives_ok($$ select privado.excluir_conta(pg_temp.id(5)) $$, 'C1: quem administra a casa 3 exclui a conta');
select is(pg_temp.cancelar(5, 5) #>> '{}', 'nao_autenticado', 'C2: a conta excluída não cancela');
select is(pg_temp.cancelar(1, 5), '"nao_encontrado"'::jsonb, 'C3: e ninguém de fora alcança o convite dela');
select is(pg_temp.aceitar(6, 5) #>> '{}', 'convite_invalido', 'C4: o convite pendente da casa sem ninguém não se aceita');

-- ── D. Cancelado, o código deixa de valer sempre ─────────────────────────────
-- Vale também quando a linha não sai na hora, o que aqui se força.
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em)
select pg_temp.id(200 + n), pg_temp.id(101), 'p6@t1045.invalid', 'operador', pg_temp.id(1),
       encode(sha256(convert_to('tok-1045-' || n, 'UTF8')), 'hex'), '2027-01-10 09:00+00', '2027-01-17 09:00+00'
  from unnest(array[8, 9]) n;
create or replace function privado.guardar_peca(p_origem text, p_id uuid, p_vaga uuid, p_dados jsonb, p_nunca_antes_de timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $$ begin raise exception 'guarda_fora'; end $$;

select is(pg_temp.cancelar(1, 8), jsonb_build_object('convite_id', pg_temp.id(208), 'cancelado', true), 'D1: responde cancelado');
select ok(pg_temp.existe(8), 'D2: a linha ficou');
select is(pg_temp.aceitar(6, 8) #>> '{}', 'convite_invalido', 'D3: e o código não abre');
select ok(not exists (select 1 from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(101) and usuario_id = pg_temp.id(6)),
          'D4: ninguém entrou');
select ok(not exists (select 1 from jsonb_array_elements(pg_temp.listar(1, 1)) x where x ->> 'convite_id' = pg_temp.id(208)::text),
          'D5: nem aparece entre os pendentes');

-- Se o código não puder deixar de valer, a resposta não diz que cancelou.
create function pg_temp.segura() returns trigger language plpgsql as $$ begin return null; end $$;
create trigger t1045_segura before update on privado.convite_membro for each row execute function pg_temp.segura();
select throws_ok('select pg_temp.cancelar(1, 9)', 'P0001', 'convite_nao_cancelado', 'D6: sem o código morrer, não há "cancelado"');

select * from finish();
rollback;
