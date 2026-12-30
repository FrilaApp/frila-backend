-- 1044_suspensao_desfeita_no_arquivo.sql
--
-- "Exportar meus dados" diz quando a suspensão foi desfeita (20261225391000, contrato 0.2.158). Ids `10440000`, só dados
-- sintéticos. Contas: 1 e 2 suspensas; 8 é a operação da equipe.
--   A  suspensão que vale: sem `desfecho`
--   B  reativada: a frase com o dia no fuso de Brasília, e nada de quem desfez nem do motivo da equipe
--   C  cada suspensão com o seu fim; o registro de outra conta e o que o titular escreveu não contam
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(8);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10440000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-10 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1044.invalid',
       now(), now(), false, false
  from unnest(array[1, 2, 8]) n;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', (array['Titular Sintética', 'Outra Sintética', 'Operadora Sintética'])[case n when 8 then 3 else n end],
       'p' || n || '@t1044.invalid', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 2, 8]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8));

-- As suspensões do arquivo da conta, da mais antiga para a mais nova, com o desfecho ('-' é sem).
create function pg_temp.desfechos(conta int) returns text[] language sql as $$
  select coalesce(array_agg(coalesce(o ->> 'desfecho', '-') order by o ->> 'criada_em'), '{}')
    from jsonb_array_elements(privado.meus_dados(pg_temp.id(conta)) -> 'ocorrencias') o
   where o ->> 'tipo' = 'suspensao'
$$;
create function pg_temp.suspender(conta int) returns jsonb language sql as
  $$ select privado.suspender(pg_temp.id(conta), 'Descumpriu os Termos de Uso', pg_temp.id(8)) $$;
create function pg_temp.reativar(conta int) returns jsonb language sql as
  $$ select privado.reativar(pg_temp.id(conta), 'Justificativa interna da equipe 1044', pg_temp.id(8)) $$;

create temp table g as select pg_temp.suspender(1) as um, pg_temp.suspender(2) as dois;
select is(pg_temp.desfechos(1), array['-'], 'A1: a suspensão que vale não diz que foi desfeita');

-- 02:30 UTC ainda é o dia anterior em Brasília.
select pg_temp.agora('2027-01-16 02:30:00');
create temp table r1 as select pg_temp.reativar(1) as r;
select is(pg_temp.desfechos(1), array['Suspensão desfeita em 15/01/2027.'], 'B1: a frase traz o dia, no fuso de Brasília');
select ok(position('Justificativa interna' in privado.meus_dados(pg_temp.id(1))::text) = 0
          and position(pg_temp.id(8)::text in privado.meus_dados(pg_temp.id(1))::text) = 0
          and position('Operadora' in privado.meus_dados(pg_temp.id(1))::text) = 0,
          'B2: nem o motivo de quem desfez nem quem foi aparecem no arquivo');
select is(pg_temp.desfechos(2), array['-'], 'C1: a reativação de uma conta não desfaz a suspensão de outra');

-- Um registro que o próprio titular abriu, com o mesmo começo de texto, não é a equipe desfazendo.
insert into public.ocorrencia (tipo, usuario_id, autor_id, motivo, origem, criada_em)
values ('suporte', pg_temp.id(2), pg_temp.id(2), 'Reativação de conta: pedido meu', 'app', privado.agora());
select is(pg_temp.desfechos(2), array['-'], 'C2: o que o titular escreveu não desfaz a suspensão');

select pg_temp.agora('2027-02-01 12:00:00');
create temp table s2 as select pg_temp.suspender(1) as r;
select is(pg_temp.desfechos(1), array['Suspensão desfeita em 15/01/2027.', '-'], 'C3: a suspensão nova vale, e a antiga segue desfeita');

select pg_temp.agora('2027-02-03 15:00:00');
create temp table r2 as select pg_temp.reativar(1) as r;
select is(pg_temp.desfechos(1), array['Suspensão desfeita em 15/01/2027.', 'Suspensão desfeita em 03/02/2027.'],
          'C4: cada suspensão com o dia do seu fim');
select is((select count(*)::int from jsonb_array_elements(privado.meus_dados(pg_temp.id(1)) -> 'ocorrencias') o
            where o ->> 'tipo' <> 'suspensao' and o ? 'desfecho'), 0, 'C5: só a suspensão leva desfecho');

select * from finish();
rollback;
