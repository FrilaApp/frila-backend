-- 1049_limite_diario_dos_emails.sql
--
-- O limite diário do recibo (20261225395000): só o segundo em diante, no mesmo dia, de quem denuncia com a conta. A primeira
-- confirmação do dia de cada conta e o recibo urgente saem como antes; o de quem não tem conta não passa por aqui. Valores de mentira.
-- Contas: 3 é da operação, 11 a 13 denunciam. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(26);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10490000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2032-03-10 12:00:00') \g /dev/null

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Pessoa Sintética ' || n, 'c1049-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 1049', '10490000000021', 'food_service', 'Rua Sintética 1049', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');

create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
when others then
  return sqlstate;
end $$;
create function pg_temp.limite(n int, quem int default 3) returns void language sql as
  $$ select privado.mudar_limite_de_recibo_com_conta(n, pg_temp.id(quem), 'valores de teste') $$;
create temp table den (n int primary key, id uuid);
-- Cada denúncia no seu segundo: a ordem entre elas não depende do sorteio do id.
create function pg_temp.denuncia(n int, autor int, motivo text default 'outro', tipo text default 'denuncia') returns void language plpgsql as $$
declare v_id uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values (tipo::public.tipo_ocorrencia, pg_temp.id(autor), pg_temp.id(21), motivo, 'Relato sintético', gen_random_uuid(),
          privado.agora() + make_interval(secs => n))
  returning id into v_id;
  insert into den values (n, v_id);
end $$;
create function pg_temp.pode(k int) returns boolean language sql stable as
  $$ select privado.recibo_pode_sair(id) from den where n = k $$;
create function pg_temp.saiu(variadic ks int[]) returns void language sql as
  $$ update public.ocorrencia set email_autor_em = privado.agora() where id in (select id from den where n = any (ks)) $$;

-- ── A. Sem valor gravado, tudo como antes ─────────────────────────────────────
select pg_temp.denuncia(n, 11) from generate_series(1, 6) n \g /dev/null
select pg_temp.saiu(1, 2, 3, 4) \g /dev/null
select is(pg_temp.pode(6), true, 'A1 sem valor gravado, o recibo sai, seja qual for');

-- ── B. A operação grava o valor ───────────────────────────────────────────────
select is(pg_temp.tenta('select pg_temp.limite(2, 11)'), 'sem_permissao operador_id', 'B1 só quem é da operação grava');
select is(pg_temp.tenta(format('select privado.mudar_limite_de_recibo_com_conta(2, %L, %L)', pg_temp.id(3), ' ')),
  'campo_obrigatorio motivo', 'B2 o motivo é obrigatório');
select is(pg_temp.tenta('select pg_temp.limite(null)'), 'campo_obrigatorio limite', 'B3 e o valor');
select is(pg_temp.tenta('select pg_temp.limite(-1)'), '23514', 'B4 não há limite negativo');
select pg_temp.limite(9) \g /dev/null
select pg_temp.limite(2) \g /dev/null
select is((select por_dia from privado.recibo_limite), 2, 'B5 vale o último valor, numa linha só');
select is((select count(*)::int from privado.recibo_limite_historico), 2, 'B6 cada gravação fica no histórico');
select is(pg_temp.tenta(format($q$insert into privado.recibo_limite (unica, por_dia, operador_id, motivo) values (false, 2, %L, 'x')$q$,
  pg_temp.id(3))), '23514', 'B7 não há segunda linha de valores');

-- ── C. Quem tem limite ────────────────────────────────────────────────────────
select pg_temp.agora('2032-03-20 12:00:00') \g /dev/null
delete from den;
select pg_temp.denuncia(n, 11) from generate_series(1, 5) n \g /dev/null
select is(pg_temp.pode(1), true, 'C1 a primeira confirmação do dia da conta sai');
select pg_temp.saiu(1) \g /dev/null
select is(pg_temp.pode(2), true, 'C2 a segunda sai enquanto houver lugar no dia: a primeira não ocupa lugar');
select pg_temp.saiu(2) \g /dev/null
select is(pg_temp.pode(3), true, 'C3 e a terceira');
select pg_temp.saiu(3) \g /dev/null
select is(pg_temp.pode(4), false, 'C4 passou do limite do dia: não sai');
select pg_temp.denuncia(6, 12), pg_temp.denuncia(7, 12) \g /dev/null
select is(pg_temp.pode(6), true, 'C5 a primeira de outra conta sai, com o limite cheio');
select is(pg_temp.pode(7), false, 'C6 a segunda dela, não: o limite é do dia');
select pg_temp.denuncia(8, 11, 'conteudo_intimo'), pg_temp.denuncia(9, 11, 'violencia_mulher') \g /dev/null
select is(pg_temp.pode(8) and pg_temp.pode(9), true, 'C7 o recibo de caso urgente sai sempre');
select pg_temp.saiu(8) \g /dev/null
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, criada_em)
values (pg_temp.id(900), 'denuncia', null, 'outro', 'Relato sintético', privado.agora());
select is(privado.recibo_pode_sair(pg_temp.id(900)), true, 'C8 o de quem não tem conta não passa por aqui');
select pg_temp.denuncia(10, 11, 'revisao_despacho', 'revisao_despacho') \g /dev/null
select is(pg_temp.pode(10) and privado.recibo_pode_sair(gen_random_uuid()), true, 'C9 o que não é denúncia, ou não se acha, sai');
select pg_temp.limite(3) \g /dev/null
select is(pg_temp.pode(4), true, 'C10 o urgente e a primeira confirmação não contam: com um lugar a mais, a quarta sai');
select pg_temp.limite(1) \g /dev/null
select pg_temp.agora('2032-03-21 12:00:00') \g /dev/null
delete from den;
select pg_temp.denuncia(1, 11), pg_temp.denuncia(2, 11), pg_temp.denuncia(3, 11) \g /dev/null
select pg_temp.saiu(1) \g /dev/null
select is(pg_temp.pode(2), true, 'C11 no dia seguinte recomeça: os de ontem não contam');
select pg_temp.saiu(2) \g /dev/null
select is(pg_temp.pode(3), false, 'C12 e o lugar do dia acaba de novo');
select pg_temp.limite(0) \g /dev/null
delete from den;
select pg_temp.agora('2032-03-22 12:00:00') \g /dev/null
select pg_temp.denuncia(1, 11), pg_temp.denuncia(2, 11) \g /dev/null
select is(pg_temp.pode(1)::text || ' ' || pg_temp.pode(2)::text, 'true false', 'C13 com zero, só a primeira sai');
delete from den;
select pg_temp.agora('2032-03-23 12:00:00') \g /dev/null
select pg_temp.denuncia(1, 11, 'revisao_despacho', 'revisao_despacho'), pg_temp.denuncia(2, 11) \g /dev/null
select is(pg_temp.pode(2), true, 'C14 um pedido de revisão antes não tira da primeira denúncia do dia o recibo');
select privado.anotar_recibo_fora_do_limite(id) from den where n = 2 \g /dev/null
select is((select email_ultimo_erro || ' ' || email_tentativas from public.ocorrencia where id = (select id from den where n = 2)),
  'recibo_fora_do_limite 0', 'C15 o recibo que não saiu fica anotado, sem contar como recusa');

-- ── D. A conta à parte do aviso sem conta tem prazo ───────────────────────────
insert into privado.aviso_sem_conta_gasto_a_parte (dia, emails) values ((privado.agora() at time zone 'UTC')::date - 36, 1);
select privado.gastar_email_do_aviso(1, null) \g /dev/null
select is((select count(*)::int from privado.aviso_sem_conta_gasto_a_parte), 0, 'D1 a linha de mais de 35 dias sai');

-- ── E. Quem alcança ───────────────────────────────────────────────────────────
select is((select coalesce(string_agg(p.proname || ':' || r, ',' order by p.proname, r), '') from pg_proc p, unnest(array['anon', 'authenticated']) r
            where p.pronamespace = 'privado'::regnamespace and has_function_privilege(r, p.oid, 'execute')
              and p.proname in ('mudar_limite_de_recibo_com_conta', 'recibo_pode_sair', 'anotar_recibo_fora_do_limite')), '', 'E1 conta de app não chama nenhuma das funções');
select is((select coalesce(string_agg(t || ':' || r, ','), '') from unnest(array['recibo_limite', 'recibo_limite_historico', 'aviso_sem_conta_gasto_a_parte']) t,
             unnest(array['anon', 'authenticated', 'service_role']) r where has_table_privilege(r, 'privado.' || t, 'select, insert, update, delete')),
  '', 'E2 as tabelas não se alcançam por fora');

select * from finish();
rollback;
