-- 1016_pausa_vencida_sai_do_perfil.sql
--
-- A pausa das chamadas que já venceu volta como `null` na leitura do próprio perfil (20261225340000); o arquivo de
-- "Exportar meus dados" continua com a data gravada. Ids próprios (`e1016000`); só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;

set local timezone = 'UTC';
select plan(12);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1016000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
-- A pausa é gravada com o dia de verdade mais `dias`; quem a faz vencer é o relógio do produto, adiantado.
create function pg_temp.pausar(dias int) returns void language sql as $$
  insert into public.profissional_preferencia_chamada (profissional_id, pausado_ate)
  values (pg_temp.id(11), current_date + dias)
  on conflict (profissional_id) do update set pausado_ate = excluded.pausado_ate $$;
create function pg_temp.relogio(dias int, hora time default '12:00') returns text language sql as
  $$ select set_config('frila.agora', ((current_date + dias) + hora)::text || '+00', true) $$;
-- Chama a função como a conta e devolve a pausa que a resposta traz: a data, `nula`, ou `sem preferência`.
create function pg_temp.lida(chamada text) returns text language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(1), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute 'select ' || chamada into r;
  execute 'reset role';
  if not r ? 'preferencia_chamadas' then return 'sem preferência'; end if;
  if not (r -> 'preferencia_chamadas') ? 'pausado_ate' then return 'sem a chave'; end if;
  return coalesce(r -> 'preferencia_chamadas' ->> 'pausado_ate', 'nula');
end $$;
create function pg_temp.no_arquivo() returns text language sql as $$
  select coalesce(privado.meus_dados(pg_temp.id(1)) -> 'perfil_profissional' -> 'preferencia_chamadas' ->> 'pausado_ate', 'nula') $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(1), 'authenticated', 'authenticated', 'p1@t1016.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(1), 'profissional', 'Pessoa Leitura', 'p1@t1016.invalid', '+5561999001601', '1990-02-03', '2026-09-22', now());
insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.id(11), pg_temp.id(1), 'POINT(-47.88 -15.78)'::extensions.geography);

select is(pg_temp.lida('public.meu_perfil_detalhado()'), 'sem preferência', 'A: sem linha de preferência, o objeto continua ausente');

select pg_temp.pausar(1);
select pg_temp.relogio(3);
select is(pg_temp.lida('public.meu_perfil_detalhado()'), 'nula', 'B1: a pausa que já venceu volta como null');
select is(pg_temp.lida($$public.atualizar_apresentacao_profissional(jsonb_build_object('apresentacao', 'Texto de teste.'))$$), 'nula',
  'B2: também na resposta de quem salva a apresentação');
select is(pg_temp.lida('public.definir_regioes_atendidas(array[]::int[], true)'), 'nula', 'B3: e na das regiões');
select is((select pausado_ate from public.profissional_preferencia_chamada where profissional_id = pg_temp.id(11)), current_date + 1,
  'B4: a leitura não altera a linha');
select is(pg_temp.no_arquivo(), (current_date + 1)::text, 'B5: o arquivo dos dados traz a data gravada');

select pg_temp.relogio(1);
select is(pg_temp.lida('public.meu_perfil_detalhado()'), (current_date + 1)::text, 'C1: a pausa até hoje continua');
select pg_temp.pausar(10);
select is(pg_temp.lida('public.meu_perfil_detalhado()'), (current_date + 10)::text, 'C2: a pausa futura continua');
select is(pg_temp.no_arquivo(), (current_date + 10)::text, 'C3: e o arquivo traz a mesma');

-- 22h de Brasília é 01h do dia seguinte em UTC: a pausa até aquele dia ainda vale.
select pg_temp.pausar(5);
select pg_temp.relogio(6, '01:00');
select is(pg_temp.lida('public.meu_perfil_detalhado()'), (current_date + 5)::text, 'D1: vale o dia de Brasília, não o de UTC');
select pg_temp.relogio(6, '03:00');
select is(pg_temp.lida('public.meu_perfil_detalhado()'), 'nula', 'D2: à meia-noite de Brasília ela vence');

select ok(not has_function_privilege('authenticated', 'privado.perfil_do_arquivo(public.profissional)', 'execute')
          and not has_function_privilege('anon', 'privado.perfil_do_arquivo(public.profissional)', 'execute'),
  'E: a função do arquivo é fechada');

select * from finish();
rollback;
