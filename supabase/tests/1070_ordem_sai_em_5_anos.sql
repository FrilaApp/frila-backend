-- 1070_ordem_sai_em_5_anos.sql
--
-- O registro de cada ordem de autoridade sai 5 anos depois do fim dela, e só quando nada mais o cita (20261225420000).
-- Ids `10700000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1070';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(19);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1070.invalid', now(), now(), false, false
  from unnest(array[3, 11]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 3 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1070.invalid', '+55619990070' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 11]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));

-- Uma ordem sobre a conta 11. `k` é o número do caso.
create function pg_temp.ordem(k int, encerrada timestamptz, vale date default null, criada timestamptz default '2027-01-10 12:00+00')
returns void language sql as $$
  insert into privado.ordem_de_autoridade (id, alvo, alvo_id, referencia, pecas, vale_ate, criada_por, criada_em, encerrada_por, encerrada_em)
  values (pg_temp.id(100 + k), 'conta', pg_temp.id(11), 'oficio sintetico 1070', array['vaga'], vale, pg_temp.id(3), criada,
          case when encerrada is not null then pg_temp.id(3) end, encerrada)
$$;
create function pg_temp.restam() returns text language sql as $$
  select coalesce(string_agg((right(m.id::text, 4)::int - 100)::text, ',' order by m.id), '')
    from privado.ordem_de_autoridade m where m.id::text like '10700000-%' $$;
create function pg_temp.peca(k int, ordens int[]) returns void language sql as $$
  insert into privado.guarda_da_apuracao (origem, origem_id, dados, ordens, nunca_antes_de)
  select 'vaga', pg_temp.id(500 + k), '{"local": "Endereço sintético"}', array(select pg_temp.id(100 + o) from unnest(ordens) o), '2029-01-01 12:00+00' $$;
create function pg_temp.copia(k int, quando timestamptz) returns void language sql as $$
  insert into privado.copia_manual_do_perfil (ordem_id, operador_id, motivo, trechos, caracteres, copiada_em, hipotese)
  values (pg_temp.id(100 + k), pg_temp.id(3), 'Motivo sintético', 1, 10, quando, 'perfil_de_hoje') $$;
create function pg_temp.lida(k int, quando timestamptz) returns void language sql as $$
  insert into privado.leitura_do_escondido (ordem_id, operador_id, quem, motivo, lida_em)
  values (pg_temp.id(100 + k), pg_temp.id(3), 'Conta Sintética', 'Motivo sintético', quando) $$;
create function pg_temp.lida_na_guarda(k int, quando timestamptz) returns void language sql as $$
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas, lida_em)
  values (pg_temp.id(3), pg_temp.id(100 + k), 'Motivo sintético', 0, quando) $$;

-- Agora: 10/06/2035, 09:00 em Brasília.
select set_config('frila.agora', '2035-06-10 12:00:00+00', true);

-- ── O fim e o prazo ──────────────────────────────────────────────────────────
select pg_temp.ordem(1, '2030-06-10 11:59:59+00');              -- encerrada há 5 anos e um segundo
select pg_temp.ordem(2, '2030-06-10 12:00:01+00');              -- falta um segundo
select pg_temp.ordem(3, '2030-06-10 12:00:00+00');              -- 5 anos exatos
select pg_temp.ordem(4, null, '2030-06-09');                    -- a data passou há 5 anos, sem ninguém encerrar
select pg_temp.ordem(5, null, '2030-06-10');                    -- vale o dia 10 inteiro: o fim é a meia-noite
select pg_temp.ordem(6, null, null);                            -- em vigor, sem data
select pg_temp.ordem(7, null, '2040-01-01');                    -- em vigor, data por vir
select pg_temp.ordem(8, '2030-01-01 12:00+00', '2040-01-01');   -- encerrada antes da data: o fim é o encerramento
select pg_temp.ordem(9, '2035-01-01 12:00+00', '2030-01-01');   -- encerrada depois da data: o fim é a data

-- ── O que a cita ─────────────────────────────────────────────────────────────
select pg_temp.ordem(k, '2029-01-01 12:00+00') from unnest(array[20, 21, 22, 23, 24]) k;
select pg_temp.peca(20, array[20]), pg_temp.copia(21, '2028-01-01 12:00+00'), pg_temp.lida(22, '2028-01-01 12:00+00'),
       pg_temp.lida_na_guarda(23, '2028-01-01 12:00+00');
insert into privado.copia_do_perfil_incompleta (ordem_id, situacao) values (pg_temp.id(124), 'parte');

select is((select string_agg((right(x::text, 4)::int - 100)::text, ',' order by x) from privado.ordens_que_podem_sair() x
            where x::text like '10700000-%'), '1,3,4,8,9,24', 'A1: saem as que terminaram há 5 anos e que nada cita');
select is(privado.apagar_ordens_vencidas(), 6, 'A2: e a resposta é o número');
select is(pg_temp.restam(), '2,5,6,7,20,21,22,23', 'A3: ficam a que não venceu, a em vigor e a citada');
select is((select count(*)::int from privado.copia_do_perfil_incompleta where ordem_id = pg_temp.id(124)), 0,
  'A4: o aviso de cópia incompleta sai junto com a ordem');
select is(privado.apagar_ordens_vencidas(), 0, 'A5: a segunda passagem não tira nada');
select is((select count(*) from privado.guarda_da_apuracao where ordens && array[pg_temp.id(120)])::text || ' '
       || (select count(*) from privado.copia_manual_do_perfil where ordem_id = pg_temp.id(121))::text || ' '
       || (select count(*) from privado.leitura_do_escondido where ordem_id = pg_temp.id(122))::text || ' '
       || (select count(*) from privado.guarda_da_apuracao_leitura where caso_id = pg_temp.id(123))::text,
  '1 1 1 1', 'A6: o que cita a ordem não é tocado por este passo');

-- Saindo o que a cita, a ordem sai.
delete from privado.guarda_da_apuracao where ordens && array[pg_temp.id(120)];
select is(privado.apagar_ordens_vencidas(), 1, 'B1: sem a peça, sai');
select is(pg_temp.restam(), '2,5,6,7,21,22,23', 'B2: a da peça');
delete from privado.copia_manual_do_perfil where ordem_id = pg_temp.id(121);
select is(privado.apagar_ordens_vencidas() || ' ' || pg_temp.restam(), '1 2,5,6,7,22,23', 'B3: sem o registro da cópia, sai');
delete from privado.leitura_do_escondido where ordem_id = pg_temp.id(122);
select is(privado.apagar_ordens_vencidas() || ' ' || pg_temp.restam(), '1 2,5,6,7,23', 'B4: sem a leitura do texto escondido, sai');
delete from privado.guarda_da_apuracao_leitura where caso_id = pg_temp.id(123);
select is(privado.apagar_ordens_vencidas() || ' ' || pg_temp.restam(), '1 2,5,6,7', 'B5: sem a leitura da guarda, sai');

-- ── O limite ─────────────────────────────────────────────────────────────────
-- A 30 é a mais antiga e está citada: não ocupa o lugar de quem pode sair.
select pg_temp.ordem(30, '2029-01-01 12:00+00', null, '2026-12-01 12:00+00'), pg_temp.lida_na_guarda(30, '2034-01-01 12:00+00'),
       pg_temp.ordem(31, '2029-01-01 12:00+00'), pg_temp.ordem(32, '2029-01-01 12:00+00');
select is(privado.apagar_ordens_vencidas(1), 1, 'C1: o limite vale');
select is(privado.apagar_ordens_vencidas(1) || ' ' || pg_temp.restam(), '1 2,5,6,7,30', 'C2: a citada não ocupa o lote');

-- ── Na rotina diária ─────────────────────────────────────────────────────────
-- 40: a peça dela já não é presa por nada. 41: o registro de leitura dela vence hoje. As duas saem na mesma noite.
select pg_temp.ordem(40, '2029-01-01 12:00+00'), pg_temp.ordem(41, '2029-01-01 12:00+00');
select pg_temp.peca(40, array[40]), pg_temp.lida_na_guarda(41, '2030-06-01 12:00+00');
delete from privado.falha_execucao where origem = 'executar_retencao_diaria';
create temp table rotina as select privado.executar_retencao_diaria() as r;
select is((select r -> 'falhas' from rotina), '[]'::jsonb, 'D1: nenhum passo falha');
select is((select (r ->> 'registros_de_ordem_vencidos')::int from rotina), 2,
  'D2: o passo vem depois dos que tiram o que cita a ordem');
select is(pg_temp.restam(), '2,5,6,7,30', 'D3: e as duas já não estão');

-- Um passo que falha não derruba os outros.
select pg_temp.ordem(50, '2029-01-01 12:00+00'), pg_temp.lida_na_guarda(50, '2030-06-01 12:00+00');
create or replace function privado.apagar_ordens_vencidas(p_limite integer default 500)
returns integer language plpgsql as $$ begin raise exception 'falha forçada no 1070' using errcode = 'U1070'; end $$;
create temp table com_falha as select privado.executar_retencao_diaria() as r;
select is((select r -> 'falhas' from com_falha), '[{"passo": "registros_de_ordem_vencidos", "sqlstate": "U1070"}]'::jsonb,
  'E1: a falha deste passo fica dita, e só a dele');
select ok(not exists (select 1 from privado.guarda_da_apuracao_leitura where caso_id = pg_temp.id(150)),
  'E2: os outros passos rodam');

-- ── Quem chama ───────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['anon', 'authenticated', 'service_role']) papel,
                  unnest(array['privado.ordens_que_podem_sair()', 'privado.apagar_ordens_vencidas(integer)']) f
            where has_function_privilege(papel, f, 'execute')), 0, 'F1: nem o app nem o serviço chamam');

select * from finish();
rollback;
