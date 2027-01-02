-- 1091_remover_da_equipe_cancela_convites.sql
--
-- Remover alguém da equipe também cancela os convites pendentes dela naquela casa (20261225440000). Ids `10910000`,
-- só dados sintéticos; os documentos das casas são fictícios que o projeto já usa.
-- Contas: 1 administra a casa 1; 2 administra as casas 1 e 2; 3 é operador da casa 1; 5 administra a casa 2; 10 e 11
-- administram a casa 3; 13 é a única administradora da casa 4; 15 e 16 também administram a casa 1; as demais são convidadas.
--   A  convidar responde como antes
--   B  quem é removido, e a resposta
--   C  o que cai e o que fica
--   D  o código cancelado não vale; o que ficou ainda vale
--   E  convite depois da remoção
--   F  operador removido
--   G  quem se remove
--   H  remoção recusada não mexe em convite
--   I  com a guarda fora, o código deixa de valer mesmo com a linha no lugar
--   J  sem o código morrer, não há "removido"
--   K  convidar confere quem administra com a casa travada
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agora = '2027-01-10 12:00:00+00';
select plan(35);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10910000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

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
create function pg_temp.convidar(conta int, casa int, convidada int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.convidar_membro(%L, %L, %L)', pg_temp.id(100 + casa), 'p' || convidada || '@t1091.invalid', 'operador')) $$;
create function pg_temp.remover(conta int, casa int, quem int) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.remover_membro(%L, %L)', pg_temp.id(100 + casa), pg_temp.id(quem))) $$;
create function pg_temp.aceitar_codigo(conta int, codigo text) returns jsonb language sql as
  $$ select pg_temp.como(conta, format('select public.aceitar_convite_membro(%L)', codigo)) $$;
create function pg_temp.aceitar(conta int, convite int) returns jsonb language sql as
  $$ select pg_temp.aceitar_codigo(conta, 'tok-1091-' || convite) $$;
create function pg_temp.existe(convite int) returns boolean language sql as
  $$ select exists (select 1 from privado.convite_membro where id = pg_temp.id(200 + convite)) $$;
create function pg_temp.membro(casa int, conta int) returns boolean language sql as
  $$ select exists (select 1 from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(100 + casa) and usuario_id = pg_temp.id(conta)) $$;
create function pg_temp.retrato(variadic convites int[]) returns text language sql as
  $$ select string_agg(id || ' ' || expira_em || ' ' || coalesce(usado_em::text, '-'), ', ' order by id)
       from privado.convite_membro where id in (select pg_temp.id(200 + n) from unnest(convites) n) $$;

-- A conta 2 entrou com o e-mail em maiúsculas: o convite guarda em minúsculas.
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated',
       case when n = 2 then 'P2@T1091.invalid' else 'p' || n || '@t1091.invalid' end, now(), now(), now(), false, false
  from generate_series(1, 16) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Pessoa Sintética ' || n, 'p' || n || '@t1091.invalid', '1990-01-01', '2026-11-13', now()
  from generate_series(1, 16) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(100 + c.n), 'Casa Sintética 1091-' || c.n, c.documento, 'food_service', 'Rua Sintética ' || c.n,
       'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from (values (1, '99999999999900'), (2, '99999999999901'), (3, '99999999999902'), (4, '99999999999907')) c(n, documento);
insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel)
select pg_temp.id(100 + c.casa), pg_temp.id(c.conta), c.papel::public.papel_membro
  from (values (1, 1, 'administrador'), (1, 2, 'administrador'), (1, 3, 'operador'), (1, 15, 'administrador'), (1, 16, 'administrador'),
               (2, 2, 'administrador'), (2, 5, 'administrador'), (3, 10, 'administrador'), (3, 11, 'administrador'),
               (4, 13, 'administrador')) c(casa, conta, papel);

-- n, casa, convidada, quem enviou, vence em, usado em
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em, usado_em)
select pg_temp.id(200 + c.n), pg_temp.id(100 + c.casa), 'p' || c.conta || '@t1091.invalid', 'operador', pg_temp.id(c.de),
       encode(sha256(convert_to('tok-1091-' || c.n, 'UTF8')), 'hex'), '2027-01-09 10:00+00', c.vence::timestamptz, c.usado::timestamptz
  from (values (1, 1, 6, 2, '2027-01-16 10:00+00', null),                    -- enviado por quem vai sair
               (2, 1, 2, 1, '2027-01-16 10:00+00', null),                    -- para quem vai sair
               (3, 1, 7, 1, '2027-01-16 10:00+00', null),                    -- de outra pessoa
               (4, 1, 4, 2, '2027-01-16 10:00+00', '2027-01-09 11:00+00'),   -- já usado
               (5, 1, 8, 2, '2027-01-10 11:00+00', null),                    -- já vencido
               (6, 2, 6, 2, '2027-01-16 10:00+00', null),                    -- outra casa
               (7, 2, 2, 5, '2027-01-16 10:00+00', null),                    -- outra casa
               (8, 1, 3, 1, '2027-01-16 10:00+00', null),                    -- para o operador
               (10, 3, 12, 10, '2027-01-16 10:00+00', null),
               (11, 4, 14, 13, '2027-01-16 10:00+00', null)) c(n, casa, conta, de, vence, usado);

create temp table antes (retrato text);
insert into antes select pg_temp.retrato(3, 4, 5, 6, 7, 8);
create temp table feito (resposta jsonb);

-- ── A. Convidar responde como antes ───────────────────────────────────────────
insert into feito select pg_temp.convidar(2, 1, 9);
select is((select array_agg(k order by k) from feito, jsonb_object_keys(feito.resposta) k),
          array['convite_id', 'email', 'estabelecimento_id', 'expira_em', 'papel', 'token'], 'A1: convidar responde os mesmos campos');
select is(pg_temp.convidar(3, 1, 9), '"sem_permissao"'::jsonb, 'A2: operador não convida');
select is(pg_temp.convidar(5, 1, 9), '"sem_permissao"'::jsonb, 'A3: quem é de outra casa não convida');

-- ── B. A remoção ──────────────────────────────────────────────────────────────
select is(pg_temp.remover(1, 1, 2) - 'membro_id',
          jsonb_build_object('estabelecimento_id', pg_temp.id(101), 'usuario_id', pg_temp.id(2), 'removido', true), 'B1: a resposta é a mesma');
select ok(not pg_temp.membro(1, 2), 'B2: a pessoa saiu da casa 1');
select ok(pg_temp.membro(2, 2), 'B3: e continua na casa 2');

-- ── C. O que cai e o que fica ─────────────────────────────────────────────────
select ok(not pg_temp.existe(1), 'C1: cai o convite que ela enviou');
select ok(not pg_temp.existe(2), 'C2: cai o convite para o e-mail dela, sem depender de maiúsculas');
select ok(not exists (select 1 from privado.convite_membro c, feito where c.id = (feito.resposta ->> 'convite_id')::uuid),
          'C3: cai o convite que ela tinha acabado de enviar');
select is(pg_temp.retrato(3, 4, 5, 6, 7, 8), (select retrato from antes),
          'C4: ficam como estavam o de outra pessoa, o usado, o vencido, os da outra casa e o do operador');

-- ── D. Os códigos ─────────────────────────────────────────────────────────────
select is(pg_temp.aceitar(6, 1) #>> '{}', 'convite_invalido', 'D1: o código do convite enviado não vale mais');
select is(pg_temp.aceitar(2, 2) #>> '{}', 'convite_invalido', 'D2: nem o do convite recebido');
select is((select pg_temp.aceitar_codigo(9, feito.resposta ->> 'token') #>> '{}' from feito), 'convite_invalido', 'D3: nem o do recém-enviado');
select ok(not pg_temp.membro(1, 2) and not pg_temp.membro(1, 6) and not pg_temp.membro(1, 9), 'D4: ninguém entrou por eles');
select is(pg_temp.aceitar(7, 3) ->> 'papel', 'operador', 'D5: o convite de outra pessoa ainda vale');
select is(pg_temp.aceitar(6, 6) ->> 'papel', 'operador', 'D6: o da outra casa também');

-- ── E. Depois da remoção ──────────────────────────────────────────────────────
select is(pg_temp.convidar(2, 1, 9), '"sem_permissao"'::jsonb, 'E1: quem saiu não convida');
select ok(not exists (select 1 from privado.convite_membro where estabelecimento_id = pg_temp.id(101) and convidado_por = pg_temp.id(2)
                       and usado_em is null and expira_em > privado.agora()), 'E2: e não fica convite pendente dela na casa');

-- ── F. Operador ───────────────────────────────────────────────────────────────
select is(pg_temp.remover(1, 1, 3) ->> 'removido', 'true', 'F1: o operador é removido');
select ok(not pg_temp.existe(8), 'F2: cai o convite para o e-mail dele');
select is(pg_temp.aceitar(3, 8) #>> '{}', 'convite_invalido', 'F3: e o código não vale');

-- ── G. Quem se remove ─────────────────────────────────────────────────────────
select is(pg_temp.remover(10, 3, 10) ->> 'removido', 'true', 'G1: a administradora sai da casa 3');
select ok(not pg_temp.existe(10), 'G2: cai o convite que ela enviou');

-- ── H. Recusa não mexe em convite ─────────────────────────────────────────────
delete from antes;
insert into antes select pg_temp.retrato(11);
select is(pg_temp.remover(13, 4, 13), '"ultimo_administrador"'::jsonb, 'H1: a única administradora não sai');
select is(pg_temp.remover(13, 4, 14), '"nao_encontrado"'::jsonb, 'H2: quem não é da casa não se remove');
select is(pg_temp.retrato(11), (select retrato from antes), 'H3: o convite dela segue igual');

-- ── I. A guarda de dados em apuração continua valendo ─────────────────────────
-- A cópia da guarda falha de propósito: a linha fica para a rotina do dia seguinte, e o código já não vale.
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, criado_em, expira_em)
select pg_temp.id(200 + c.n), pg_temp.id(101), 'p6@t1091.invalid', 'operador', pg_temp.id(c.de),
       encode(sha256(convert_to('tok-1091-' || c.n, 'UTF8')), 'hex'), '2027-01-10 09:00+00', '2027-01-17 09:00+00'
  from (values (12, 15), (13, 16)) c(n, de);
create or replace function privado.guardar_peca(p_origem text, p_id uuid, p_vaga uuid, p_dados jsonb, p_nunca_antes_de timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $$ begin raise exception 'guarda_fora'; end $$;

select is(pg_temp.remover(1, 1, 15) ->> 'removido', 'true', 'I1: a remoção segue');
select ok(pg_temp.existe(12), 'I2: a linha ficou');
select is(pg_temp.aceitar(6, 12) #>> '{}', 'convite_invalido', 'I3: e o código não abre');

-- ── J. Sem o código morrer, não há "removido" ─────────────────────────────────
create function pg_temp.segura() returns trigger language plpgsql as $$ begin return null; end $$;
create trigger t1091_segura before update on privado.convite_membro for each row execute function pg_temp.segura();
select throws_ok('select pg_temp.remover(1, 1, 16)', 'P0001', 'convite_nao_cancelado', 'J1: a remoção é recusada inteira');
select ok(pg_temp.membro(1, 16), 'J2: a pessoa continua na equipe');
select ok(pg_temp.existe(13), 'J3: e o convite dela, no lugar');
select ok(not has_function_privilege('anon', 'public.remover_membro(uuid, uuid)', 'execute')
          and not has_function_privilege('anon', 'public.convidar_membro(uuid, text, public.papel_membro)', 'execute'), 'J4: sem sessão não se executa nenhuma das duas');

-- ── K. Convidar confere quem administra com a casa travada ────────────────────
-- A conferência responde sim na primeira vez e não na segunda.
create or replace function privado.eh_administrador(estab uuid) returns boolean language plpgsql security definer set search_path = '' as $$
declare n int := coalesce(nullif(current_setting('t1091.chamadas', true), '')::int, 0) + 1;
begin
  perform set_config('t1091.chamadas', n::text, true);
  return n = 1;
end $$;
select set_config('t1091.chamadas', '0', true) \g /dev/null
select is(pg_temp.convidar(1, 1, 9), '"sem_permissao"'::jsonb, 'K1: vale a conferência feita com a casa travada');
select ok(not exists (select 1 from privado.convite_membro where email = 'p9@t1091.invalid' and convidado_por = pg_temp.id(1)), 'K2: e nenhum convite nasce');

select * from finish();
rollback;
