-- 984_prazos_dos_avisos_e_pedidos_de_email.sql
--
-- Os prazos que a Política diz para os avisos, a marca do aviso e os pedidos de e-mail (Jurídico, 24/12/2026, G3). As rotinas já
-- existiam (limpar_notificacoes_antigas, limpar_marcas_notificacao e higienizar_tabelas); este teste prende o prazo no limite: o que
-- passou dele sai, e o que está nele fica até a rotina seguinte.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2032-01-11 12:00:00+00', true);
select plan(9);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('98400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(11), 'contratante', 'Pessoa Sintética 11', 'c984-11@frila.test', '1990-01-01', '2026-11-13', now());

-- ── A. Avisos: 60 dias depois do envio ─────────────────────────────────────────
insert into public.notificacao (id, usuario_id, tipo, referencia_id, enviada_em, estado_entrega) values
  (pg_temp.id(1), pg_temp.id(11), 'cancelamento', pg_temp.id(91), '2031-11-12 11:59:59+00', 'entregue'),
  (pg_temp.id(2), pg_temp.id(11), 'cancelamento', pg_temp.id(92), '2031-11-12 11:59:59+00', 'falhou'),
  (pg_temp.id(3), pg_temp.id(11), 'cancelamento', pg_temp.id(93), '2031-11-12 12:00:00+00', 'entregue'),
  (pg_temp.id(4), pg_temp.id(11), 'cancelamento', pg_temp.id(94), '2032-01-10 12:00:00+00', 'falhou');
select ok(privado.limpar_notificacoes_antigas() >= 2, 'A1 a rotina dos avisos roda');
select is((select string_agg(right(id::text, 1), ',' order by id) from public.notificacao where usuario_id = pg_temp.id(11)), '3,4', 'A2 sai o que passou de 60 dias, entregue ou não, e fica o resto');

-- ── B. A marca do aviso: 5 anos, ou com a vaga ou o turno ──────────────────────
insert into privado.marca_notificacao (tipo, referencia_id, usuario_id, rodada, criada_em)
select 'vaga', v.id, pg_temp.id(11), m.rodada, m.criada
  from (select id from public.vaga order by id limit 1) v, (values (1, '2027-01-11 12:00:00+00'::timestamptz), (2, '2027-01-11 12:00:01+00')) m (rodada, criada);
insert into privado.marca_notificacao (tipo, referencia_id, usuario_id, rodada, criada_em) values ('vaga', pg_temp.id(95), pg_temp.id(11), 3, '2032-01-10 12:00:00+00');
select ok(privado.limpar_marcas_notificacao() >= 2, 'B1 a rotina das marcas roda');
select is((select string_agg(rodada::text, ',' order by rodada) from privado.marca_notificacao where usuario_id = pg_temp.id(11) and tipo = 'vaga'), '2', 'B2 sai a de 5 anos e a da vaga que não existe mais, e fica a de 5 anos menos 1 s');
select is((select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'privado' and table_name = 'marca_notificacao'),
  'tipo,referencia_id,usuario_id,rodada,criada_em', 'B3 a marca não guarda o texto do aviso');

-- ── C. Pedidos de e-mail: 30 dias depois do envio ou da última tentativa ───────
insert into pgmq.a_email (msg_id, read_ct, enqueued_at, archived_at, vt, message) values
  (984000001, 1, '2031-12-12', '2031-12-12 11:59:59+00', '2031-12-12', '{"tipo": "denuncia"}'),
  (984000002, 1, '2031-12-12', '2031-12-12 12:00:00+00', '2031-12-12', '{"tipo": "denuncia"}');
select ok((privado.higienizar_tabelas()) is not null, 'C1 a rotina dos pedidos roda');
select is((select string_agg(msg_id::text, ',' order by msg_id) from pgmq.a_email where msg_id between 984000000 and 984000009), '984000002', 'C2 sai o que passou de 30 dias, e fica o que está no limite');
-- A Política diz "o tipo, a conta ou o registro a que se refere e as datas": nenhum pedido leva endereço nem código.
select is((select count(*)::int from pg_proc p, regexp_matches(replace(p.prosrc, chr(10), ' '), 'pgmq\.send\(\s*''email''(.{0,200})', 'g') m
            where p.pronamespace in ('privado'::regnamespace, 'public'::regnamespace) and m[1] ~* '''(email|para|destino|endereco|codigo_otp|otp|token|nome|relato)'''), 0, 'C3 nenhuma função põe endereço, código de entrada, nome ou relato na fila de e-mail');
select ok((select count(*) from pg_proc p where p.pronamespace in ('privado'::regnamespace, 'public'::regnamespace) and p.prosrc ~ 'pgmq\.send\(\s*''email''') >= 5, 'C4 e a busca enxerga as funções que usam a fila');

select * from finish();
rollback;
