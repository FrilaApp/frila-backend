-- 1092_rebaixamento_cancela_convites.sql
--
-- Quem deixa de administrar a casa não deixa convite pendente, e quem administra é conferido com a casa travada
-- (20261225441000). Ids `10920000`, só dados sintéticos; os documentos das casas são fictícios que o projeto já usa.
-- Contas: 1 e 2 administram a casa 1; 2 administra também a casa 2, com a 5; 3 é operador da casa 1; 4 é a única
-- administradora da casa 3; as demais são convidadas.
--   A  aceite que rebaixa: o que cai, o que fica, e os códigos
--   B  aceite que não rebaixa não mexe em convite
--   C  recusa por último administrador não mexe em convite
--   D  transferir a administração: mesmas respostas
--   E  quem administra é conferido depois da trava
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agora = '2027-01-10 12:00:00+00';
select plan(20);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10920000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare
  r jsonb;
  -- Antes de trocar de papel: `authenticated` não executa os ajudantes do teste.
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
  $$ select pg_temp.como(conta, format('select public.aceitar_convite_membro(%L)', 'tok-1092-' || convite)) $$;
create function pg_temp.remover(conta int, casa int, quem int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.remover_membro(%L, %L)', pg_temp.id(100 + casa), pg_temp.id(quem))) $$;
create function pg_temp.transferir(conta int, casa int, quem int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.transferir_administracao(%L, %L)', pg_temp.id(100 + casa), pg_temp.id(quem))) $$;
create function pg_temp.papel(casa int, conta int) returns text language sql as
  $$ select papel::text from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(100 + casa) and usuario_id = pg_temp.id(conta) $$;
create function pg_temp.existe(convite int) returns boolean language sql as
  $$ select exists (select 1 from privado.convite_membro where id = pg_temp.id(200 + convite)) $$;
create function pg_temp.retrato(variadic convites int[]) returns text language sql as
  $$ select string_agg(id || ' ' || expira_em, ', ' order by id) from privado.convite_membro where id in (select pg_temp.id(200 + n) from unnest(convites) n) $$;

insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1092.invalid',
       now(), now(), now(), false, false
  from generate_series(1, 9) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Pessoa Sintética ' || n, 'p' || n || '@t1092.invalid', '1990-01-01', '2026-11-13', now()
  from generate_series(1, 9) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(100 + c.n), 'Casa Sintética 1092-' || c.n, c.documento, 'food_service', 'Rua Sintética ' || c.n,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (1, '99999999999900'), (2, '99999999999901'), (3, '99999999999902')) c(n, documento);
insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel)
select pg_temp.id(100 + c.casa), pg_temp.id(c.conta), c.papel::public.papel_membro
  from (values (1, 1, 'administrador'), (1, 2, 'administrador'), (1, 3, 'operador'),
               (2, 2, 'administrador'), (2, 5, 'administrador'), (3, 4, 'administrador')) c(casa, conta, papel);

-- n, casa, convidada, papel, quem enviou
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em)
select pg_temp.id(200 + c.n), pg_temp.id(100 + c.casa), 'p' || c.conta || '@t1092.invalid', c.papel::public.papel_membro, pg_temp.id(c.de),
       encode(sha256(convert_to('tok-1092-' || c.n, 'UTF8')), 'hex'), '2027-01-09 10:00+00', '2027-01-16 10:00+00'
  from (values (1, 1, 6, 'operador', 2),          -- enviado por quem vai ser rebaixada
               (2, 1, 2, 'administrador', 1),     -- de administrador, para ela
               (3, 1, 2, 'operador', 1),          -- o que ela vai aceitar
               (4, 1, 2, 'operador', 1),          -- outro de operador, para ela
               (5, 1, 7, 'operador', 1),          -- de outra pessoa
               (6, 2, 6, 'operador', 2),          -- outra casa
               (7, 2, 2, 'administrador', 5),     -- outra casa
               (8, 1, 1, 'administrador', 2),     -- para quem já administra
               (9, 3, 4, 'operador', 4),          -- a única administradora, para ela mesma
               (10, 3, 8, 'operador', 4),         -- enviado por ela
               (11, 1, 3, 'administrador', 1)) c(n, casa, conta, papel, de);

create temp table antes (retrato text);
insert into antes select pg_temp.retrato(4, 5, 6, 7);

-- ── A. O aceite que rebaixa ───────────────────────────────────────────────────
select is(pg_temp.aceitar(2, 3) ->> 'papel', 'operador', 'A1: a pessoa aceita e passa a operadora');
select is(pg_temp.papel(1, 2), 'operador', 'A2: na casa 1');
select ok(not pg_temp.existe(1), 'A3: cai o convite que ela enviou');
select ok(not pg_temp.existe(2), 'A4: cai o convite de administrador para o e-mail dela');
select ok(not pg_temp.existe(8), 'A5: cai também o que ela enviou a quem já administra');
select is(pg_temp.retrato(4, 5, 6, 7), (select retrato from antes), 'A6: ficam o de operador para ela, o de outra pessoa e os da outra casa');
select is(pg_temp.aceitar(2, 2) #>> '{}', 'convite_invalido', 'A7: o código de administrador não vale mais');
select is(pg_temp.aceitar(6, 1) #>> '{}', 'convite_invalido', 'A8: nem o do convite que ela enviou');

-- ── B. O aceite que não rebaixa ───────────────────────────────────────────────
delete from antes;
insert into antes select pg_temp.retrato(5, 6);
select is(pg_temp.aceitar(3, 11) ->> 'papel', 'administrador', 'B1: operador que vira administrador');
select is(pg_temp.retrato(5, 6), (select retrato from antes), 'B2: não mexe em convite de ninguém');

-- ── C. Último administrador ───────────────────────────────────────────────────
delete from antes;
insert into antes select pg_temp.retrato(9, 10);
select is(pg_temp.aceitar(4, 9) #>> '{}', 'ultimo_administrador', 'C1: a única administradora não se rebaixa');
select is(pg_temp.retrato(9, 10), (select retrato from antes), 'C2: e os convites ficam como estavam');

-- ── D. Transferir a administração ─────────────────────────────────────────────
select is((select array_agg(k order by k) from jsonb_object_keys(pg_temp.transferir(1, 1, 2)) k),
          array['estabelecimento_id', 'novo_admin_id', 'novo_admin_usuario_id', 'papel'], 'D1: responde os mesmos campos');
select is(pg_temp.papel(1, 2), 'administrador', 'D2: e a pessoa volta a administrar');
select is(pg_temp.transferir(4, 1, 2), '"sem_permissao"'::jsonb, 'D3: quem é de outra casa não transfere');
select is(pg_temp.transferir(1, 1, 9), '"nao_encontrado"'::jsonb, 'D4: quem não é da equipe não recebe');
select ok(coalesce((select not has_function_privilege('authenticated', p, 'execute') and not has_function_privilege('anon', p, 'execute')
                     from to_regprocedure('privado.cancelar_convites_da_pessoa(uuid, uuid, public.papel_membro)') p), false),
          'D5: a função do cancelamento existe e não se chama de fora');

-- ── E. Quem administra é conferido depois da trava ────────────────────────────
-- A conferência responde sim na primeira vez e não na segunda.
create or replace function privado.eh_administrador(estab uuid) returns boolean language plpgsql security definer set search_path = '' as $$
declare n int := coalesce(nullif(current_setting('t1092.chamadas', true), '')::int, 0) + 1;
begin
  perform set_config('t1092.chamadas', n::text, true);
  return n = 1;
end $$;

select set_config('t1092.chamadas', '0', true) \g /dev/null
select is(pg_temp.remover(1, 1, 3), '"sem_permissao"'::jsonb, 'E1: a remoção é recusada');
select is(pg_temp.papel(1, 3), 'administrador', 'E2: e ninguém sai');
select set_config('t1092.chamadas', '0', true) \g /dev/null
select is(pg_temp.transferir(1, 2, 5), '"sem_permissao"'::jsonb, 'E3: a transferência é recusada');

select * from finish();
rollback;
