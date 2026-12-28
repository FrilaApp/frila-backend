-- 1056_emails_a_equipe_juntos_por_conta.sql
--
-- E-mails à equipe juntados por conta (20261225403000): as primeiras do dia e as urgentes saem na hora; as demais vão num e-mail só.
-- Nada se perde: a denúncia segue pendente até o envio ser aceito. Os valores são de mentira.
-- Contas: 3 é da operação, 11 a 13 denunciam. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(45);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10560000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2032-03-10 12:00:00') \g /dev/null

insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Pessoa Sintética ' || n, 'c1056-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 11, 12, 13]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa 1056', '10560000000021', 'food_service', 'Rua Sintética 1056', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');

create function pg_temp.tenta(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return 'passou';
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
when others then
  return sqlstate;
end $$;
create function pg_temp.valor(na_hora int, minutos int, quem int default 3) returns void language sql as
  $$ select privado.mudar_email_junto_da_equipe(na_hora, minutos, pg_temp.id(quem), 'valores de teste') $$;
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
create function pg_temp.espera(k int) returns boolean language sql as $$ select privado.deixar_para_o_junto(id) from den where n = k $$;
create function pg_temp.pendentes(conta int) returns text language sql as $$
  select coalesce(string_agg(d.n::text, ',' order by d.n), '') from privado.denuncia_no_junto j join den d on d.id = j.ocorrencia_id
   where j.conta_id = pg_temp.id(conta) and j.enviado_em is null
$$;
create function pg_temp.pedidos() returns int language sql as
  $$ select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'denuncias_juntas' and message ->> 'conta_id' like '10560000-%' $$;
create function pg_temp.arquivar_pedidos() returns void language sql as
  $$ select pgmq.archive('email', msg_id) from pgmq.q_email where message ->> 'tipo' = 'denuncias_juntas' $$;
create function pg_temp.enviar(conta int) returns void language sql as $$
  select privado.junto_enviado(array(select (x ->> 'ocorrencia_id')::uuid from jsonb_array_elements(privado.lista_do_junto(pg_temp.id(conta))) x))
$$;

-- ── A. Sem valor gravado, tudo como antes ─────────────────────────────────────
select pg_temp.denuncia(n, 13) from generate_series(1, 4) n \g /dev/null
select is(pg_temp.espera(4), false, 'A1 sem valor gravado, o e-mail sai na hora, seja qual for');

-- ── B. A operação grava o valor ───────────────────────────────────────────────
select is(pg_temp.tenta('select pg_temp.valor(2, 60, 11)'), 'sem_permissao operador_id', 'B1 só quem é da operação grava');
select is(pg_temp.tenta(format('select privado.mudar_email_junto_da_equipe(2, 60, %L, %L)', pg_temp.id(3), ' ')),
  'campo_obrigatorio motivo', 'B2 o motivo é obrigatório');
select is(pg_temp.tenta('select pg_temp.valor(2, null)'), 'campo_obrigatorio limite', 'B3 e os dois valores');
select is(pg_temp.tenta('select pg_temp.valor(-1, 60)') || ' ' || pg_temp.tenta('select pg_temp.valor(2, 4)') || ' '
  || pg_temp.tenta('select pg_temp.valor(2, 241)'), '23514 23514 23514', 'B4 nem número negativo, nem intervalo fora de 5 a 240 minutos');
select pg_temp.valor(9, 30) \g /dev/null
select pg_temp.valor(2, 60) \g /dev/null
select is((select na_hora || ' ' || a_cada_minutos from privado.equipe_junto), '2 60', 'B5 vale o último valor, numa linha só');
select is((select count(*)::int from privado.equipe_junto_historico), 2, 'B6 cada gravação fica no histórico');
select is(pg_temp.tenta(format($q$insert into privado.equipe_junto (unica, na_hora, a_cada_minutos, operador_id, motivo)
  values (false, 2, 60, %L, 'x')$q$, pg_temp.id(3))), '23514', 'B7 não há segunda linha de valores');

-- ── C. Quem espera e quem sai na hora ─────────────────────────────────────────
select pg_temp.agora('2032-03-20 12:00:00') \g /dev/null
delete from den;
select pg_temp.denuncia(n, 11) from generate_series(1, 4) n \g /dev/null
select is(array[pg_temp.espera(1), pg_temp.espera(2)], array[false, false], 'C1 as primeiras do dia saem na hora');
select is(array[pg_temp.espera(3), pg_temp.espera(4)], array[true, true], 'C2 as seguintes da mesma conta esperam o junto');
select pg_temp.denuncia(5, 11, 'conteudo_intimo'), pg_temp.denuncia(6, 11, 'violencia_mulher'), pg_temp.denuncia(7, 11),
       pg_temp.denuncia(8, 11) \g /dev/null
select is(array[pg_temp.espera(5), pg_temp.espera(6)], array[false, false], 'C3 caso urgente no meio delas sai na hora');
select pg_temp.denuncia(16, 11, 'risco_seguranca') \g /dev/null
select is(pg_temp.espera(16), false, 'C11 risco à segurança no meio delas sai na hora');
insert into privado.denuncia_detalhe (ocorrencia_id, automatico) select id, 'escondeu' from den where n = 7
  on conflict (ocorrencia_id) do update set automatico = excluded.automatico;
select is(pg_temp.espera(7), false, 'C4 o que o servidor já tratou sozinho sai na hora');
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) select id, privado.agora() from den where n = 8
  on conflict (ocorrencia_id) do update set separada_em = excluded.separada_em;
select is(pg_temp.espera(8), false, 'C5 o caso separado sai na hora');
select pg_temp.denuncia(11, 12), pg_temp.denuncia(12, 12), pg_temp.denuncia(13, 12) \g /dev/null
select is(array[pg_temp.espera(11), pg_temp.espera(12), pg_temp.espera(13)], array[false, false, true],
  'C6 outra conta tem as primeiras dela');
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato, criada_em)
values (pg_temp.id(900), 'denuncia', null, 'outro', 'Relato sintético', privado.agora());
select pg_temp.valor(0, 60) \g /dev/null
select is(pg_temp.tenta(format('select privado.deixar_para_o_junto(%L)', pg_temp.id(900))) || ' '
  || (select count(*) from privado.denuncia_no_junto where ocorrencia_id = pg_temp.id(900)), 'passou 0',
  'C7 o aviso de quem não tem conta não entra, mesmo com nenhuma saindo na hora');
select pg_temp.valor(2, 60) \g /dev/null
select pg_temp.denuncia(21, 11) \g /dev/null
insert into privado.denuncia_detalhe (ocorrencia_id, parece_menor) select id, 'nao_sei' from den where n = 21
  on conflict (ocorrencia_id) do update set parece_menor = excluded.parece_menor;
select is(pg_temp.espera(21), false, 'C13 quem não sabe se há menor de idade é atendido na hora');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values (pg_temp.id(700), pg_temp.id(13), 'profissional', 'foto_perfil', 'perfil/1056.jpg', 'image/jpeg', 1000, 'aprovada');
-- Já nasce com a foto: o registro não deixa trocar depois.
with nova as (
  insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', pg_temp.id(11), pg_temp.id(13), pg_temp.id(700), 'outro', 'Relato sintético', gen_random_uuid(), privado.agora() + interval '22 seconds')
  returning id)
insert into den select 22, id from nova;
update privado.midia set denuncias_distintas = 2 where id = pg_temp.id(700);
select is(pg_temp.espera(22), false, 'C14 a foto denunciada por mais de uma conta sai na hora');
select pg_temp.denuncia(23, 11) \g /dev/null
select set_config('privado.retencao', 'on', true) \g /dev/null
update public.ocorrencia set motivo = '[removido por exclusão de conta]' where id = (select id from den where n = 23);
select set_config('privado.retencao', 'off', true) \g /dev/null
select is(pg_temp.espera(23), false, 'C15 com o motivo trocado pela exclusão da conta, sai na hora');
select pg_temp.denuncia(9, 11, 'revisao_despacho', 'revisao_despacho') \g /dev/null
select is(pg_temp.espera(9) or privado.deixar_para_o_junto(gen_random_uuid()), false, 'C8 o que não é denúncia, ou não se acha, não entra');
select pg_temp.valor(50, 60) \g /dev/null
select is(pg_temp.espera(3), true, 'C9 a já anotada continua no junto, mesmo que o valor mude');
select pg_temp.valor(2, 60) \g /dev/null
select is(pg_temp.pendentes(11) || ' | ' || pg_temp.pendentes(12), '3,4 | 13', 'C10 cada conta com as suas, uma linha por denúncia');
select pg_temp.denuncia(17, 12, 'assedio'), pg_temp.denuncia(18, 12, 'discriminacao') \g /dev/null
select is(array[pg_temp.espera(17), pg_temp.espera(18)], array[true, true], 'C12 assédio e discriminação esperam o junto');

-- ── D. A rotina pede o e-mail junto ───────────────────────────────────────────
select is(privado.pedir_emails_juntos(), 0, 'D1 antes do intervalo, nada');
select pg_temp.agora('2032-03-20 13:00:30') \g /dev/null
select is(privado.pedir_emails_juntos() || ' ' || pg_temp.pedidos(), '2 2', 'D2 passado o intervalo, um pedido por conta');
select is(privado.pedir_emails_juntos() || ' ' || pg_temp.pedidos(), '0 2', 'D3 com o pedido na fila, não há outro');
create function pg_temp.alertas() returns int language sql as
  $$ select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'alerta' and message ->> 'codigo' = 'email_junto_parado' $$;
select is(pg_temp.alertas(), 0, 'D9 pendente no prazo não dispara alerta');
select is((select string_agg(distinct k, ',' order by k) from pgmq.q_email q, jsonb_object_keys(q.message) k
            where q.message ->> 'tipo' = 'denuncias_juntas'), 'conta_id,tipo', 'D4 o pedido leva só o tipo e a conta');
select is((select string_agg(d.n::text || ' ' || (x.v ->> 'motivo') || ' ' ||
                             ((x.v ->> 'prazo_ate')::timestamptz = privado.denuncia_prazo_ate('outro', null, o.criada_em))::text, ',' order by d.n)
             from jsonb_array_elements(privado.lista_do_junto(pg_temp.id(11))) x(v)
             join den d on d.id = (x.v ->> 'ocorrencia_id')::uuid join public.ocorrencia o on o.id = d.id),
  '3 outro true,4 outro true', 'D5 a lista é só da conta, com o prazo da fila');
select is((select string_agg(distinct k, ',' order by k) from jsonb_array_elements(privado.lista_do_junto(pg_temp.id(11))) x,
             jsonb_object_keys(x) k), 'motivo,ocorrencia_id,prazo_ate', 'D6 e nada do relato nem de quem denunciou');
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em) select id, privado.agora() from den where n = 4
  on conflict (ocorrencia_id) do update set separada_em = excluded.separada_em;
select is((select string_agg(d.n::text || ' ' || coalesce(x.v ->> 'separada', '-'), ',' order by d.n)
             from jsonb_array_elements(privado.lista_do_junto(pg_temp.id(11))) x(v) join den d on d.id = (x.v ->> 'ocorrencia_id')::uuid),
  '3 -,4 true', 'D8 a que virou caso separado depois de anotada leva a marca');

-- ── E. Enviado, ou não ────────────────────────────────────────────────────────
select pg_temp.agora('2032-03-20 14:00:40') \g /dev/null
select is(privado.pedir_emails_juntos() || ' ' || pg_temp.pedidos(), '0 2', 'D7 passado outro intervalo, com o pedido ainda na fila, não há outro');
select pg_temp.arquivar_pedidos() \g /dev/null
select pg_temp.agora('2032-03-20 13:40:00') \g /dev/null
select is(privado.pedir_emails_juntos(), 0, 'E1 o que falhou não é pedido de novo antes do intervalo');
select pg_temp.agora('2032-03-20 14:00:40') \g /dev/null
select is(privado.pedir_emails_juntos() || ' ' || pg_temp.pendentes(11), '2 3,4', 'E2 e depois dele é: nada some');
select pg_temp.arquivar_pedidos() \g /dev/null
select privado.anotar_recibo_fora_do_limite(id) from den where n = 3 \g /dev/null
-- Lida a lista, chega mais uma antes de marcar: só o que foi na lista é marcado.
create temp table lida as
  select array(select (x ->> 'ocorrencia_id')::uuid from jsonb_array_elements(privado.lista_do_junto(pg_temp.id(11))) x) as ids;
select pg_temp.denuncia(19, 11) \g /dev/null
select pg_temp.espera(19) \g /dev/null
select privado.junto_enviado(ids) from lida \g /dev/null
select is((select count(*) filter (where o.email_equipe_em is not null) || ' ' || max(o.email_ultimo_erro)
             from public.ocorrencia o join den d on d.id = o.id where d.n in (3, 4)) || ' [' || pg_temp.pendentes(11) || ']',
  '2 recibo_fora_do_limite [19]', 'E3 enviado, a denúncia fica marcada, sem apagar a anotação do recibo');
select is((select count(*)::int from den d where d.n in (1, 2, 5, 13, 19) and (select email_equipe_em from public.ocorrencia where id = d.id) is not null),
  0, 'E4 só o que foi na lista é marcado: a que chegou depois segue pendente');
select pg_temp.enviar(11) \g /dev/null
select is(privado.lista_do_junto(pg_temp.id(11))::text, '[]', 'E5 o que já foi não vai de novo');

-- ── F. Se o e-mail junto não anda, as próximas saem uma a uma ─────────────────
select pg_temp.agora('2032-03-20 16:00:00') \g /dev/null
select pg_temp.denuncia(14, 12), pg_temp.denuncia(10, 11) \g /dev/null
select is(array[pg_temp.espera(14), pg_temp.espera(10)], array[false, false],
  'F1 com pendente há mais de três intervalos, o e-mail sai na hora');
select privado.pedir_emails_juntos() \g /dev/null
select is(pg_temp.alertas(), 1, 'F4 e a equipe recebe o alerta de que o junto está parado');
select pg_temp.enviar(12) \g /dev/null
select is(pg_temp.espera(10), true, 'F2 resolvido o atraso, volta a juntar');

-- ── G. A linha enviada tem prazo, e quem alcança ──────────────────────────────
select pg_temp.agora('2032-05-01 12:00:00') \g /dev/null
select privado.pedir_emails_juntos() \g /dev/null
select is((select count(*)::int from privado.denuncia_no_junto where enviado_em is not null), 0, 'G1 a enviada há mais de 35 dias sai');
select pg_temp.enviar(11) \g /dev/null
select pg_temp.denuncia(20, 11) \g /dev/null
select is(pg_temp.espera(20), false, 'G2 noutro dia, a conta recomeça pelas que saem na hora');
select is((select coalesce(string_agg(p.proname || ':' || r, ',' order by p.proname, r), '') from pg_proc p, unnest(array['anon', 'authenticated']) r
            where p.pronamespace = 'privado'::regnamespace and has_function_privilege(r, p.oid, 'execute')
              and p.proname in ('mudar_email_junto_da_equipe', 'deixar_para_o_junto', 'pedir_emails_juntos', 'lista_do_junto', 'junto_enviado')),
  '', 'G3 conta de app não chama nenhuma das funções');
select is((select coalesce(string_agg(t || ':' || r, ','), '') from unnest(array['equipe_junto', 'equipe_junto_historico', 'denuncia_no_junto']) t,
             unnest(array['anon', 'authenticated', 'service_role']) r where has_table_privilege(r, 'privado.' || t, 'select, insert, update, delete')),
  '', 'G4 as tabelas não se alcançam por fora');
select is((select schedule || ' ' || command from cron.job where jobname = 'pedir_emails_juntos'),
  '* * * * * select privado.pedir_emails_juntos()', 'G5 a rotina está agendada');

select * from finish();
rollback;
