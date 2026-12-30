-- 1032_agendamento_do_codigo_da_foto.sql
--
-- O agendamento que tira só o código da foto escondida (20261225388500), com o da moderação automática pausado e a moderação parada.
-- Nenhum pedido sai daqui: ficam na fila do pg_net, e a transação é desfeita. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
delete from vault.secrets where name in ('agendador_secret', 'moderar_midia_function_url', 'edge_function_url');
set local frila.agendador_secret = 'segredo-de-teste-1032';
set local frila.moderar_midia_function_url = 'http://funcoes.invalid/moderar-1032';
select plan(47);
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-02-01 12:00:00');

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10320000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética 1032', 'c1032-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01' from generate_series(1, 5) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(1, 5) n;
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(50 + n), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/1032-' || n || '.jpg', 'image/jpeg', 1000, case when n = 4 then 'em_analise' else 'aprovada' end
  from generate_series(1, 4) n;
-- A denúncia que esconde a foto, como o `denunciar` faz.
create function pg_temp.esconder(n int) returns uuid language plpgsql as $$
declare v_o uuid; v_e uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo) values ('denuncia', pg_temp.id(5), pg_temp.id(n), pg_temp.id(50 + n), 'conteudo_intimo') returning id into v_o;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values (v_o, 'foto_perfil');
  v_e := privado.esconder_conteudo(v_o);
  update privado.denuncia_detalhe set escondido_id = v_e where ocorrencia_id = v_o;
  return v_e;
end $$;
create function pg_temp.pedidos() returns text language sql as $$
  select coalesce(string_agg(convert_from(body, 'UTF8')::jsonb::text, ' '), 'nenhum') from net.http_request_queue where url = 'http://funcoes.invalid/moderar-1032' $$;
create function pg_temp.na_fila(n int) returns int language sql as $$ select count(*)::int from pgmq.q_codigo_de_foto where message ->> 'midia_id' = pg_temp.id(50 + n)::text $$;
create function pg_temp.alertas(c text) returns numeric language sql as $$ select (message ->> 'valor')::numeric from pgmq.q_email where message ->> 'codigo' = c $$;

-- O que não pode mudar: o agendamento da moderação, aqui pausado, a chave dela e a fila dela.
delete from pgmq.q_codigo_de_foto;
delete from pgmq.q_foto_pessoa;
delete from pgmq.q_moderacao_midia;
delete from pgmq.q_email;
delete from privado.alerta_emitido;
select cron.alter_job((select jobid from cron.job where jobname = 'processar_fila_moderacao_midia'), active := false);
insert into privado.moderacao_controle default values on conflict (unica) do nothing;
update privado.moderacao_controle set parada = true;
create function pg_temp.moderacao() returns text language sql as $$
  select concat_ws(' ', (select row(j.jobid, j.schedule, j.command, j.active) from cron.job j where j.jobname = 'processar_fila_moderacao_midia'),
                   (select c from privado.moderacao_controle c), (select string_agg(q::text, ' ' order by q.msg_id) from pgmq.q_moderacao_midia q)) $$;
select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.id(54))) \g /dev/null
delete from net.http_request_queue;
create temp table antes as select pg_temp.moderacao() as t;

-- ── A. O agendamento ──────────────────────────────────────────────────────────
select is((select row(schedule, command, active)::text from cron.job where jobname = 'calcular_codigo_da_foto'),
  '("* * * * *","select privado.disparar_codigo_da_foto()",t)', 'A1 a cada minuto, com nome próprio');
select is((select row(schedule, command, active)::text from cron.job where jobname = 'vigiar_denuncia_urgente'),
  '("2-57/5 * * * *","select privado.vigiar_denuncia_urgente()",t)', 'A2 e a conferência a cada 5 minutos, noutro agendamento');

-- ── B. Quando chama ───────────────────────────────────────────────────────────
select pgmq.send('codigo_de_foto', jsonb_build_object('midia_id', pg_temp.id(51))) \g /dev/null
select is(privado.disparar_codigo_da_foto(), null, 'B1 com a chave desligada, não chama, mesmo com pedido na fila');
delete from pgmq.q_codigo_de_foto;
update privado.denuncia_urgente_chave set ligada = true, mudada_em = privado.agora();
select is(privado.disparar_codigo_da_foto(), null, 'B2 com a fila vazia, não chama');
select pgmq.send('foto_pessoa', jsonb_build_object('midia_id', pg_temp.id(54), 'acao', 'preparar')) \g /dev/null
select is(privado.disparar_codigo_da_foto(), null, 'B3 foto na fila da moderação ou da pessoa não é motivo para chamar');
select is(pg_temp.pedidos(), 'nenhum', 'B4 nenhum pedido saiu');
create temp table caso as select pg_temp.esconder(1) as id;
select is(pg_temp.na_fila(1), 1, 'B5 esconder a foto pede o código');
select isnt(privado.disparar_codigo_da_foto(), null, 'B6 e o agendamento chama, com a moderação parada e o agendamento dela pausado');
select is(pg_temp.pedidos(), '{"acao": "codigo"}', 'B7 pedindo só o código');
delete from net.http_request_queue;
update privado.moderacao_controle set parada = false;
select isnt(privado.disparar_codigo_da_foto(), null, 'B8 com a moderação ligada, também');
select is(pg_temp.pedidos(), '{"acao": "codigo"}', 'B9 e continua pedindo só o código');
update privado.moderacao_controle set parada = true;
delete from net.http_request_queue;

-- ── C. A conta falha e tenta de novo ──────────────────────────────────────────
select is((select count(*)::int from pgmq.read('codigo_de_foto', 120, 20)), 1, 'C1 a função leu o pedido e não terminou');
select is(privado.disparar_codigo_da_foto(), null, 'C2 enquanto o pedido está com ela, não chama outra');
select pgmq.set_vt('codigo_de_foto', msg_id, 0) from pgmq.q_codigo_de_foto \g /dev/null
select isnt(privado.disparar_codigo_da_foto(), null, 'C3 passado o prazo, tenta de novo');
delete from net.http_request_queue;

-- ── D. O vigia ────────────────────────────────────────────────────────────────
select pg_temp.agora('2027-02-01 12:14:59');
select is(privado.vigiar_codigo_da_foto(), 0, 'D1 antes de 15 minutos, nada');
select pg_temp.agora('2027-02-01 12:15:00');
select is(array[privado.vigiar_codigo_da_foto(), pg_temp.alertas('codigo_da_foto_atrasado')], array[1, 1]::numeric[], 'D2 aos 15 minutos avisa, com o caso ainda sem decisão');
select is(privado.vigiar_codigo_da_foto(), 0, 'D3 e não repete na mesma hora');
delete from privado.alerta_emitido;
delete from pgmq.q_email;
select privado.verificar_saude() \g /dev/null
select is(pg_temp.alertas('codigo_da_foto_atrasado'), null, 'D4 o vigia de saúde não faz esta conferência');
select privado.vigiar_denuncia_urgente() \g /dev/null
select is(pg_temp.alertas('codigo_da_foto_atrasado'), 1::numeric, 'D4b quem faz é o agendamento próprio');
delete from privado.alerta_emitido;
update privado.denuncia_urgente_chave set mudada_em = privado.agora();
select is(privado.vigiar_codigo_da_foto(), 0, 'D5 ligada agora, o que já estava escondido tem os seus 15 minutos');
select pg_temp.agora('2027-02-01 12:30:00');
select is(privado.vigiar_codigo_da_foto(), 1, 'D6 e depois deles, avisa');
delete from privado.alerta_emitido;

-- ── E. O código chega ─────────────────────────────────────────────────────────
update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = 'codigo_da_foto';
delete from privado.reenvio_confirmacao where parte = 'foto';
select is(privado.chave_do_codigo(), true, 'E1 a função pergunta e lê a chave ligada');
select is((select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'codigo_da_foto'), privado.agora(), 'E2 e fica registrado que respondeu');
select ok(exists (select 1 from privado.reenvio_confirmacao where parte = 'foto'), 'E3 e que sabe comparar fotos');
select pg_temp.agora('2027-02-01 12:39:00');
select privado.chave_do_codigo() \g /dev/null
select is((select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'codigo_da_foto'), '2027-02-01 12:30:00+00'::timestamptz, 'E4 de minuto em minuto, não grava à toa');
select pg_temp.agora('2027-02-01 12:41:00');
select privado.chave_do_codigo() \g /dev/null
select is((select cumprida_em from privado.denuncia_urgente_condicao where codigo = 'codigo_da_foto'), privado.agora(), 'E5 passados 10 minutos, renova');
select privado.guardar_codigo_da_foto(pg_temp.id(51), repeat('a', 64), 'f0f0f0f0f0f0f0f0');
select is((select count(*)::int from privado.codigo_do_caso where escondido_id = (select id from caso)), 1, 'E6 a foto escondida ganha o código');
select is(privado.vigiar_codigo_da_foto(), 0, 'E7 e o vigia se cala');

-- ── F. Desligar ───────────────────────────────────────────────────────────────
select pg_temp.agora('2027-02-01 12:42:00');
select privado.mudar_denuncia_urgente(false, 'Teste sintético') \g /dev/null
select ok(exists (select 1 from privado.reenvio_confirmacao where parte = 'foto'), 'F1 desligar não limpa na hora');
select is(privado.disparar_codigo_da_foto(), null, 'F2 desligada, o agendamento não chama a função');
select ok(not exists (select 1 from privado.reenvio_confirmacao where parte = 'foto') and (select limpeza_pedida_em is null from privado.denuncia_urgente_chave), 'F3 e faz a limpeza que ficou pedida');
select is(privado.vigiar_codigo_da_foto(), 0, 'F4 com a chave desligada, foto sem código não é problema');
select is((select bool_and(cumprida) from privado.condicoes_da_denuncia_urgente() where codigo = 'codigo_da_foto'), false, 'F5 a resposta de antes de desligar não serve para religar');

-- ── G. A primeira chamada, antes de ligar ─────────────────────────────────────
select isnt(privado.conferir_codigo_da_foto(), null, 'G1 com a chave desligada, o comando chama a função');
select is(pg_temp.pedidos(), '{"acao": "codigo"}', 'G2 com o mesmo pedido');
select is(privado.chave_do_codigo(), false, 'G3 e ela lê a chave desligada');
select is((select bool_and(cumprida) from privado.condicoes_da_denuncia_urgente() where codigo = 'codigo_da_foto'), true, 'G4 a resposta nova vale na hora, mesmo com a anterior recente');
set local frila.agendador_secret = '';
select is(privado.conferir_codigo_da_foto(), null, 'G5 sem o segredo do agendador, nulo');

-- ── H. O que falha numa conferência não alcança o resto ───────────────────────
update privado.denuncia_urgente_chave set ligada = true;
delete from privado.falha_execucao;
delete from privado.alerta_emitido;
delete from pgmq.q_email;
create or replace function privado.vigiar_condicoes_da_denuncia() returns integer language plpgsql security definer set search_path to '' as $$ begin raise exception 'quebrada'; end $$;
update privado.conteudo_escondido set codigo_em = null, escondido_em = privado.agora() - interval '1 day';
update privado.denuncia_urgente_chave set mudada_em = privado.agora() - interval '1 day';
select is(privado.vigiar_denuncia_urgente(), 1, 'H1 com a primeira conferência quebrada, a do código da foto ainda avisa');
create or replace function privado.vigiar_codigo_da_foto() returns integer language plpgsql security definer set search_path to '' as $$ begin raise exception 'quebrada'; end $$;
select is(privado.vigiar_denuncia_urgente(), 0, 'H2 com as duas quebradas, o agendamento termina');
select is((select string_agg(distinct origem, ',' order by origem) from privado.falha_execucao), 'codigo_da_foto,condicoes_da_denuncia', 'H3 e as duas falhas ficam registradas');
create or replace function privado.conferir_vigia_da_denuncia() returns integer language plpgsql security definer set search_path to '' as $$ begin raise exception 'quebrada'; end $$;
select lives_ok('select privado.verificar_saude()', 'H4 e nem a do vigia de saúde o derruba');
-- A disputa de verdade está em scripts/corrida-desligar-denuncia-urgente.sh.
select ok('lock_timeout=500ms' = any (proconfig), 'H5 a conferência não espera sem fim por uma trava') from pg_proc where oid = 'privado.vigiar_denuncia_urgente()'::regprocedure;

-- ── I. A moderação automática não foi tocada ──────────────────────────────────
select is(pg_temp.moderacao(), (select t from antes), 'I1 o agendamento dela, a chave e a fila estão como estavam');
select is((select estado from privado.midia where id = pg_temp.id(54)), 'em_analise', 'I2 e a foto que esperava continua esperando');

-- ── J. Quem pode ──────────────────────────────────────────────────────────────
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'J1 o app não executa nada disto')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.chave_do_codigo()', 'privado.disparar_codigo_da_foto()', 'privado.conferir_codigo_da_foto()', 'privado.vigiar_codigo_da_foto()', 'privado.vigiar_denuncia_urgente()', 'privado.conferir_vigia_da_denuncia()']) f;
select ok(has_function_privilege('service_role', 'privado.chave_do_codigo()', 'execute') and has_function_privilege('service_role', 'privado.conferir_codigo_da_foto()', 'execute'), 'J2 o servidor executa o que precisa');

select * from finish();
rollback;
