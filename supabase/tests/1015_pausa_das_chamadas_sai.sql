-- 1015_pausa_das_chamadas_sai.sql
--
-- `pausado_ate: null` tira a pausa, e o campo omitido a mantém (20261225330000). Cada chamada usa os argumentos que o corpo
-- de cada app vira. Ids próprios (`e1015000`); só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
insert into privado.recurso (chave, ligado) values ('chamada_direta', true) on conflict (chave) do update set ligado = true;

set local timezone = 'UTC';
select plan(20);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('e1015000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.hoje() returns date language sql stable as
  $$ select (privado.agora() at time zone 'America/Sao_Paulo')::date $$;
-- Chama com os argumentos dados, como a conta `n`. Devolve a pausa que ficou, ou o código e o detalhe da recusa.
create function pg_temp.pedir(n int, argumentos text) returns text language plpgsql as $$
declare r jsonb; msg text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute 'select public.definir_preferencia_chamadas(' || argumentos || ')' into r;
    execute 'reset role';
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text;
    execute 'reset role';
    return (msg::jsonb ->> 'code') || coalesce(':' || (msg::jsonb ->> 'details'), '');
  end;
  return coalesce(r ->> 'pausado_ate', 'sem pausa');
end $$;
-- Põe a pausa direto na linha, inclusive uma data que já passou.
create function pg_temp.pausar(dias int) returns void language sql as
  $$ update public.profissional_preferencia_chamada set pausado_ate = pg_temp.hoje() + dias where profissional_id = pg_temp.id(11) $$;
create function pg_temp.guardada() returns text language sql as
  $$ select coalesce(pausado_ate::text, 'sem pausa') from public.profissional_preferencia_chamada where profissional_id = pg_temp.id(11) $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(1), 'authenticated', 'authenticated', 'p1@t1015.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(1), 'profissional', 'Pessoa Pausa', 'p1@t1015.invalid', '+5561999001501', '1990-02-03', '2026-09-22', now());
insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.id(11), pg_temp.id(1), 'POINT(-47.88 -15.78)'::extensions.geography);

select is(pg_temp.pedir(1, 'pausado_ate => null'), 'sem pausa', 'A1: tirar a pausa sem ter linha ainda não é erro');
select is(pg_temp.pedir(1, format('pausado_ate => %L::date', pg_temp.hoje() + 10)), (pg_temp.hoje() + 10)::text, 'A2: pausa');
-- Os três corpos, com a pausa em vigor.
select is(pg_temp.pedir(1, 'aceita_de_quem_ja_trabalhou => true, antecedencia_minima_h => 6'), (pg_temp.hoje() + 10)::text,
  'B1: campo omitido mantém a pausa');
select is(pg_temp.pedir(1, 'aceita_de_quem_ja_trabalhou => true, antecedencia_minima_h => 6, pausado_ate => null'), 'sem pausa',
  'B2: o corpo da web e o do iPhone tiram a pausa');
select pg_temp.pausar(10);
select is(pg_temp.pedir(1, 'pausado_ate => null'), 'sem pausa', 'B3: o do Android, só com o null, também');
select pg_temp.pausar(10);
select is(pg_temp.pedir(1, 'remover_pausa => true'), 'sem pausa', 'B4: remover_pausa segue valendo');
select pg_temp.pausar(10);
select is(pg_temp.pedir(1, 'remover_pausa => true, pausado_ate => ''2099-01-01''::date'), 'sem pausa', 'B5: e vence a data mandada junto');
-- Pausa vencida.
select pg_temp.pausar(-3);
select is(pg_temp.pedir(1, 'antecedencia_minima_h => 24'), 'sem pausa', 'C1: salvar outra preferência com a pausa vencida');
select pg_temp.pausar(-3);
select is(pg_temp.pedir(1, 'antecedencia_minima_h => 24, pausado_ate => null'), 'sem pausa', 'C2: e tirar a pausa vencida');
select is(pg_temp.guardada(), 'sem pausa', 'C3: a linha não guarda a data vencida');
-- As recusas continuam.
select is(pg_temp.pedir(1, ''), 'campo_obrigatorio:nenhum_campo', 'D1: sem campo nenhum');
select is(pg_temp.pedir(1, 'aceita_de => null, antecedencia_minima_h => null'), 'campo_obrigatorio:nenhum_campo',
  'D2: só nulos de outros campos continuam não valendo');
select is(pg_temp.pedir(1, format('pausado_ate => %L::date', pg_temp.hoje() - 1)), 'campo_invalido:pausado_ate', 'D3: data no passado');
select is(pg_temp.pedir(1, 'pausado_ate => null, antecedencia_minima_h => 3'), 'campo_invalido:antecedencia_minima_h',
  'D4: tirar a pausa não passa por cima de outra recusa');
select is(pg_temp.pedir(1, format('pausado_ate => %L::date', pg_temp.hoje())), pg_temp.hoje()::text, 'D5: pausar até hoje');
select ok(has_function_privilege('authenticated', 'public.definir_preferencia_chamadas(boolean,date,integer,text,boolean,boolean,text)', 'execute')
          and not has_function_privilege('anon', 'public.definir_preferencia_chamadas(boolean,date,integer,text,boolean,boolean,text)', 'execute'),
  'D6: as permissões são as de antes');

-- A tabela não confere o dia: a linha vencida entra de novo numa cópia e aceita outra gravação.
select pg_temp.pausar(-3);
create temp table copia as select * from public.profissional_preferencia_chamada where profissional_id = pg_temp.id(11);
delete from public.profissional_preferencia_chamada where profissional_id = pg_temp.id(11);
select lives_ok($$ insert into public.profissional_preferencia_chamada select * from copia $$, 'E1: a linha com pausa vencida é recarregada');
select lives_ok($$ update public.profissional_preferencia_chamada set aceita_chamadas = false where profissional_id = pg_temp.id(11) $$,
  'E2: e outra gravação nela passa, como a da limpeza de conta excluída');
-- 22 h em Brasília: o dia daqui é um a menos que o do banco (UTC).
select set_config('frila.agora', current_date::text || ' 01:00:00+00', true);
select is(pg_temp.pedir(1, format('pausado_ate => %L::date', pg_temp.hoje())), (current_date - 1)::text,
  'E3: às 22 h de Brasília, pausar até hoje passa');
select is(pg_temp.pedir(1, format('pausado_ate => %L::date', pg_temp.hoje() - 1)), 'campo_invalido:pausado_ate',
  'E4: e ontem continua recusado, pela função');

select * from finish();
rollback;
