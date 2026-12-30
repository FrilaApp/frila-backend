-- A chave `recursos.cancelar_convite`: nasce desligada e o campo não vem; ligar e desligar é por comando, com registro.

begin;
select plan(13);

create function pg_temp.recursos(p text) returns jsonb language sql as $$
  select public.configuracao_do_app(p) -> 'recursos'
$$;
create function pg_temp.nas_tres() returns text language sql as $$
  select string_agg(coalesce(pg_temp.recursos(p) ->> 'cancelar_convite', 'ausente'), ',' order by p)
    from unnest(array['android', 'ios', 'web']) p
$$;
create temp table antes as select public.configuracao_do_app('ios') as resposta;

select is(pg_temp.nas_tres(), 'ausente,ausente,ausente', 'desligada, o campo não vem');
select ok(not has_function_privilege('anon', 'privado.mudar_cancelar_convite(boolean, text)', 'execute')
      and not has_function_privilege('authenticated', 'privado.mudar_cancelar_convite(boolean, text)', 'execute'),
  'o app não liga a chave');
select ok(has_function_privilege('service_role', 'privado.mudar_cancelar_convite(boolean, text)', 'execute'), 'a equipe liga');
select ok(not has_table_privilege('authenticated', 'privado.cancelar_convite_registro', 'select, insert, update, delete')
      and not has_table_privilege('anon', 'privado.cancelar_convite_registro', 'select, insert, update, delete'),
  'o app não lê nem grava o registro');

select throws_ok($$ select privado.mudar_cancelar_convite(true, null) $$, '22023', 'motivo_obrigatorio', 'ligar pede motivo');
select throws_ok($$ select privado.mudar_cancelar_convite(true, ' oi ') $$, '22023', 'motivo_obrigatorio', 'motivo curto não serve');
select throws_ok($$ select privado.mudar_cancelar_convite(null, 'motivo de teste') $$, '22023', 'motivo_obrigatorio', 'tem de dizer se liga');

select is(privado.mudar_cancelar_convite(true, ' ligar no teste '), true, 'liga');
select is(pg_temp.nas_tres(), 'true,true,true', 'ligada, vem nas três plataformas e sem versão do app');
select is(public.configuracao_do_app('ios') #- '{recursos,cancelar_convite}', resposta, 'o resto da resposta não muda') from antes;

select is(privado.mudar_cancelar_convite(false, null), false, 'desligar não pede motivo');
select is(pg_temp.nas_tres(), 'ausente,ausente,ausente', 'desligada de novo, o campo some');
select results_eq(
  $$ select ligado, motivo, mudada_em is not null from privado.cancelar_convite_registro order by ordem $$,
  $$ values (true, 'ligar no teste'::text, true), (false, null::text, true) $$,
  'cada mudança fica registrada, na ordem, com o motivo');

select * from finish();
rollback;
