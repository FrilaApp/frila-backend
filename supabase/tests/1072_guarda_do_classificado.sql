-- Guarda do conteúdo classificado (20261225422000). A regra está no roteiro interno da equipe.
-- Ids `1072nnnn`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1072';
update privado.denuncia_urgente_chave set ligada = true where unica;
select plan(70);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1072' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims',
       case when n is null then '' else json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare v_msg text; v_det text;
begin
  execute sql;
  return 'ok';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  v_det := v_msg::json ->> 'details';
  return concat_ws(' ', v_msg::json ->> 'code', v_det);
end $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1072.invalid', now(), now(), false, false
  from unnest(array[3, 6, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta Sintética ' || chr(64 + n), 'p' || n || '@t1072.invalid',
       '+5561999072' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 6, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 6]) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', null from unnest(array[12, 13, 14, 15, 16, 17, 18, 19, 24]) n;
-- A base é a do teste, dentro desta transação.
update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = pg_temp.id(3) where encerrada_em is null;

-- Um texto de perfil retirado há `ha`.
create function pg_temp.retirada(n int, alvo int, classe text, ha interval default '7 months') returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, classificacao, classificada_por, aviso_de_apagamento_em)
  values (pg_temp.id(n), 'texto_perfil', pg_temp.id(100 + alvo), '{"apresentacao": "Texto sintético retirado"}', privado.agora() - ha,
    'retirar', 'ofensa', 'Motivo sintético da decisão', privado.agora() - ha, pg_temp.id(3), classe, pg_temp.id(3), privado.agora() - interval '8 days') $$;
create function pg_temp.inteiro(n int) returns boolean language sql as
  $$ select coalesce((select e.original ? 'apresentacao' from privado.conteudo_escondido e where e.id = pg_temp.id(n)), false) $$;
-- Pelo id da retirada.
create function pg_temp.vale(n int) returns boolean language sql as
  $$ select privado.guarda_do_classificado_vale('texto_perfil', pg_temp.id(n)) $$;
create function pg_temp.linha(n int) returns text language sql as $$
  select coalesce((select coalesce(to_char(g.desde at time zone 'UTC', 'DD HH24'), 'nunca')
                          || case when g.desde is null then '' when g.solta_em is null then ' presa' else ' solta' end
                     from privado.guarda_do_classificado g where g.alvo = pg_temp.id(n)), 'sem linha') $$;
-- Um caso separado sobre a retirada.
create function pg_temp.caso(n int, retirada int, alvo int, tipo text default 'texto_perfil', aberto boolean default false)
returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado, criada_em)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(21), pg_temp.id(alvo), 'assedio', 'app',
          case when not aberto then privado.agora() end, case when not aberto then 'Encerrada no teste' end,
          privado.agora() - interval '7 months');
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
  values (pg_temp.id(n), tipo, pg_temp.id(retirada), privado.agora(), case when not aberto then privado.agora() end) $$;
create function pg_temp.foto(n int, dono int, estado text default 'aprovada') returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, motivo_codigo, criado_em)
  values (pg_temp.id(n), pg_temp.id(dono), 'profissional', 'foto_perfil', 'perfil/1072-' || n || '.jpg', 'image/jpeg', 1000, estado,
          case when estado = 'recusada' then 'conteudo_retirado' end, privado.agora()) $$;
create function pg_temp.retirada_de_foto(n int, midia int) returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, classificacao, classificada_por)
  values (pg_temp.id(n), 'foto_perfil', pg_temp.id(midia), '{}', privado.agora(), 'retirar', 'ofensa', 'Motivo sintético da decisão',
    privado.agora(), pg_temp.id(3), 'crianca', pg_temp.id(3)) $$;
create function pg_temp.presa(midia int) returns boolean language sql as $$ select privado.foto_presa_a_caso(pg_temp.id(midia)) $$;
-- Roda a vigia e confirma o envio dos avisos.
create function pg_temp.avisa_e_confirma() returns int language plpgsql as $$
declare
  r   record;
  v_n int := 0;
begin
  perform privado.vigiar_guarda_do_classificado();
  for r in select msg_id, message ->> 'codigo' as codigo from pgmq.q_email where message ->> 'codigo' like 'apagamento_em_7_dias_guarda_%' loop
    perform privado.confirmar_aviso_de_apagamento(r.codigo);
    perform pgmq.delete('email', r.msg_id);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
create function pg_temp.marca(n int, qual text) returns void language sql as $$
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (pg_temp.id(n), qual, pg_temp.id(3), privado.agora(), 'Marca sintética do teste')
  on conflict on constraint guarda_menor_pkey do update set marca = excluded.marca, marcado_em = excluded.marcado_em $$;

-- ── A. Quem apaga ────────────────────────────────────────────────────────────
select pg_temp.retirada(201, 12, 'crianca');
select pg_temp.retirada(202, 13, 'termos');
select is(pg_temp.linha(201), '11 12 presa', 'A1');
select is(pg_temp.linha(202), 'sem linha', 'A2');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.inteiro(202), false, 'A3');
select is(pg_temp.inteiro(201), true, 'A4');
select pg_temp.retirada(203, 14, 'crianca', '6 years');
select is(privado.o_que_segura_a_decisao(pg_temp.id(203)), 'guarda_do_classificado', 'A5');
select privado.apagar_decisoes_vencidas() \g /dev/null
select is((select decisao_motivo from privado.conteudo_escondido where id = pg_temp.id(203)), 'Motivo sintético da decisão', 'A6');

select pg_temp.foto(81, 15);
update privado.midia set estado = 'ocultada' where id = pg_temp.id(81);
update privado.midia set estado = 'recusada' where id = pg_temp.id(81);
update privado.decisao_da_foto set classificacao = 'crianca', classificada_por = pg_temp.id(3), em = privado.agora() - interval '6 years'
 where midia_id = pg_temp.id(81) and situacao = 'retirado';
select is((select count(*)::int from privado.guarda_do_classificado where conteudo = 'foto_perfil' and alvo = pg_temp.id(81)), 1, 'A7');
select is(pg_temp.presa(81), true, 'A8');
select privado.apagar_decisoes_da_foto_vencidas(1000) \g /dev/null
select is((select count(*)::int from privado.decisao_da_foto where midia_id = pg_temp.id(81) and classificacao = 'crianca'), 1, 'A9');

-- ── B. A análise ────────────────────────────────────────────────────────────
select pg_temp.retirada(204, 16, 'crianca');
select pg_temp.caso(301, 204, 16);
select pg_temp.caso(302, 204, 16);
select privado.operacao_marcar_menor(pg_temp.id(301), 'indicio', 'Marca sintética do teste', pg_temp.id(3)) \g /dev/null
select is(pg_temp.vale(204), true, 'B1');
select is(pg_temp.linha(204), '11 12 presa', 'B2');
select pg_temp.agora('2027-01-12 12:00:00');
select privado.operacao_marcar_menor(pg_temp.id(302), 'indicio', 'Marca sintética do teste', pg_temp.id(3)) \g /dev/null
select is(pg_temp.linha(204), '11 12 solta', 'B3');
select is((select aviso_de_apagamento_em from privado.conteudo_escondido where id = pg_temp.id(204)), null, 'B4');
select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_guarda_' || replace(pg_temp.id(301)::text, '-', '')) \g /dev/null
select is((select aviso_confirmado_em from privado.guarda_do_classificado where alvo = pg_temp.id(204)), null, 'B5');
select pg_temp.agora('2027-01-20 13:00:00');
select privado.vigiar_guarda_do_classificado() \g /dev/null
select pg_temp.agora('2027-02-20 13:00:00');
select is(pg_temp.vale(204), true, 'B6');
select is((select count(*)::int from pgmq.q_email where message ->> 'codigo' = 'apagamento_em_7_dias_guarda_' || replace(pg_temp.id(301)::text, '-', '')),
          1, 'B7');
select is(pg_temp.avisa_e_confirma() >= 1, true, 'B8');
select pg_temp.agora('2027-02-27 12:00:00');
select is(pg_temp.vale(204), true, 'B9');
select pg_temp.agora('2027-02-27 14:00:00');
select is(pg_temp.vale(204), false, 'B10');
select pg_temp.caso(303, 204, 16);
select is(pg_temp.linha(204), '27 14 presa', 'B11');
select is((select aviso_confirmado_em from privado.guarda_do_classificado where alvo = pg_temp.id(204)), null, 'B12');
select pg_temp.marca(303, 'nao_menor');
select is(pg_temp.vale(204), true, 'B13');
select pg_temp.marca(303, 'repetido');
select is(pg_temp.linha(204), '27 14 solta', 'B14');
select pg_temp.agora('2027-03-10 12:00:00');
select is(pg_temp.vale(204), true, 'B15');

-- ── I. Outra retirada do mesmo perfil ────────────────────────────────────────
select pg_temp.retirada(222, 16, 'crianca');
select is(pg_temp.linha(222), '10 12 presa', 'I1');
select is(pg_temp.vale(222), true, 'I2');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.inteiro(222), true, 'I3');

-- ── J. A cópia ───────────────────────────────────────────────────────────────
select pg_temp.foto(83, 13);
select pg_temp.retirada_de_foto(223, 83);
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7001), repeat('a', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.id(223), pg_temp.id(7001))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
select pg_temp.foto(84, 14, 'recusada');
select pg_temp.foto(86, 19, 'recusada');
insert into privado.foto_conferida (midia_id, exatos, marca) values
  (pg_temp.id(84), array[repeat('a', 64)], null), (pg_temp.id(86), array[repeat('b', 64)], null);
insert into privado.foto_barrada (midia_id, codigo_id, barrada_em) values
  (pg_temp.id(84), pg_temp.id(7001), privado.agora()), (pg_temp.id(86), pg_temp.id(7001), privado.agora());
select is(pg_temp.presa(84), true, 'J1');
select is(pg_temp.presa(86), false, 'J2');

-- ── L. A validação ───────────────────────────────────────────────────────────
select pg_temp.retirada(205, 17, 'crianca');
select pg_temp.caso(304, 205, 17);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.id(304), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', privado.agora(), 'canal sintético', privado.agora());
select is(pg_temp.vale(205), true, 'L1');
select pg_temp.foto(85, 18);
select pg_temp.retirada_de_foto(221, 85);
select pg_temp.caso(305, 221, 18, 'foto_perfil');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(305), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(85)), true, 'L2');
update privado.guarda_menor set comunicado_em = privado.agora(), canal = 'canal sintético', validado_em = privado.agora()
 where ocorrencia_id = pg_temp.id(305);
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(85)), false, 'L3');

-- ── N. A ligação ─────────────────────────────────────────────────────────────
select pg_temp.retirada(224, 17, 'crianca');
select pg_temp.caso(306, 224, 17);
select pg_temp.marca(306, 'sem_indicio');
select is(pg_temp.linha(224), '10 12 solta', 'N1');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado, criada_em)
values (pg_temp.id(330), 'denuncia', pg_temp.id(21), pg_temp.id(17), 'assedio', 'app', privado.agora(), 'Encerrada no teste', privado.agora());
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, email_decisao_em, separada_em)
values (pg_temp.id(330), 'texto_perfil', privado.agora(), privado.agora());
insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values (pg_temp.id(330), pg_temp.id(224));
select is(pg_temp.linha(224), '10 12 presa', 'N2');

-- ── O. A denúncia nova ───────────────────────────────────────────────────────
select pg_temp.retirada(225, 18, 'crianca');
select pg_temp.caso(307, 225, 18);
select pg_temp.marca(307, 'sem_indicio');
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2027-03-20 12:00:00');
select is(pg_temp.vale(225), false, 'O1');
update privado.conteudo_escondido set aviso_de_apagamento_em = privado.agora() - interval '8 days' where id = pg_temp.id(225);
select pg_temp.caso(308, 225, 18, 'texto_perfil', true);
select is(privado.retirada_ainda_presa(pg_temp.id(225)), true, 'O2');
select is(privado.o_que_segura_a_decisao(pg_temp.id(225)) is not null, true, 'O3');
insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values (pg_temp.id(308), pg_temp.id(225)) on conflict do nothing;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(308);
select is(pg_temp.linha(225), '20 12 presa', 'O4');

-- ── C. A classificação ───────────────────────────────────────────────────────
-- A classificação gravada só se troca como correção.
set local frila.troca_de_classificacao = 'correcao';
select pg_temp.agora('2027-04-01 12:00:00');
select pg_temp.retirada(206, 19, 'crianca');
update privado.conteudo_escondido set classificacao = 'termos' where id = pg_temp.id(206);
select is(pg_temp.linha(206), '01 12 solta', 'C1');
select is(pg_temp.vale(206), true, 'C2');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.inteiro(206), true, 'C3');
select pg_temp.agora('2027-04-02 12:00:00');
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.id(206);
select is(pg_temp.linha(206), '02 12 presa', 'C4');
update privado.conteudo_escondido set classificacao = 'termos' where id = pg_temp.id(206);
select pg_temp.agora('2027-04-11 12:00:00');
update privado.conteudo_escondido set aviso_de_apagamento_em = privado.agora() - interval '8 days' where id = pg_temp.id(206);
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.inteiro(206), true, 'C5');
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2027-04-18 13:00:00');
select privado.apagar_conteudo_retirado_vencido() \g /dev/null
select is(pg_temp.inteiro(206), false, 'C6');

-- ── K. A decisão da foto ─────────────────────────────────────────────────────
update privado.decisao_da_foto set classificacao = 'contato' where midia_id = pg_temp.id(81) and situacao = 'retirado';
select pg_temp.agora('2027-05-01 12:00:00');
select privado.apagar_decisoes_da_foto_vencidas(1000) \g /dev/null
select is((select count(*)::int from privado.decisao_da_foto where midia_id = pg_temp.id(81) and situacao = 'retirado'), 1, 'K1');
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2027-05-09 12:00:00');
select privado.apagar_decisoes_da_foto_vencidas(1000) \g /dev/null
select is((select count(*)::int from privado.decisao_da_foto where midia_id = pg_temp.id(81) and situacao = 'retirado'), 0, 'K2');

-- ── D. O teto ────────────────────────────────────────────────────────────────
savepoint teto;
select pg_temp.retirada(207, 19, 'crianca');
select pg_temp.agora('2027-05-12 12:00:00');
select is(pg_temp.vale(207), true, 'D1');
create or replace function privado.teto_da_guarda_do_classificado()
returns interval language sql immutable set search_path to '' as $$ select interval '1 day' $$;
select is(pg_temp.vale(207), false, 'D2');
rollback to savepoint teto;

-- ── M. A limpeza das denúncias ───────────────────────────────────────────────
savepoint limpeza;
select pg_temp.retirada(226, 19, 'crianca');
select pg_temp.caso(326, 226, 19);
select pg_temp.marca(326, 'sem_indicio');
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(326);
select pg_temp.agora('2034-01-01 12:00:00');
select privado.apagar_ocorrencias_vencidas(5000) \g /dev/null
select is((select count(*)::int from public.ocorrencia where id = pg_temp.id(326)), 0, 'M1');
select is(pg_temp.linha(226), '09 12 solta', 'M2');
select is(privado.analise_registrada('texto_perfil', pg_temp.id(226)), true, 'M3');
rollback to savepoint limpeza;

-- ── E. O aviso à equipe ──────────────────────────────────────────────────────
savepoint aviso;
delete from privado.guarda_do_classificado;
select pg_temp.agora('2027-06-01 00:00:00');
select pg_temp.retirada(208, 19, 'crianca');
create function pg_temp.avisos(codigo text default 'classificado_sem_analise_10720208') returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = avisos.codigo $$;
create function pg_temp.vigia(em text) returns void language sql as $$
  select pg_temp.agora(em);
  select privado.vigiar_guarda_menor() $$;
create function pg_temp.ultimo(codigo text default 'classificado_sem_analise_10720208') returns jsonb language sql as
  $$ select message -> 'detalhes' from pgmq.q_email m where m.message ->> 'codigo' = ultimo.codigo order by msg_id desc limit 1 $$;
select pgmq.delete('email', msg_id) from pgmq.q_email where message ->> 'codigo' like 'classificado_sem_analise_%';
select pg_temp.vigia('2027-06-01 11:00:00');
select is(pg_temp.avisos(), 0, 'E1');
select pg_temp.vigia('2027-06-01 13:00:00');
select is(pg_temp.avisos(), 1, 'E2');
select pg_temp.vigia('2027-06-01 20:00:00');
select is(pg_temp.avisos(), 1, 'E3');
select pg_temp.vigia('2027-06-02 01:00:00');
select is(pg_temp.avisos(), 2, 'E4');
select pg_temp.vigia('2027-06-03 02:00:00');
select is(pg_temp.avisos(), 3, 'E5');
select is(pg_temp.ultimo(), '{"prazo": "01/06 21:00", "chamar": false, "revisar": false}'::jsonb, 'E6');
select pg_temp.vigia('2027-06-08 03:00:00');
select is((pg_temp.ultimo() ->> 'chamar')::boolean, true, 'E7');
select pg_temp.retirada(227, 19, 'crianca');
select pg_temp.retirada(228, 19, 'crianca');
select pg_temp.caso(327, 228, 19);
select pg_temp.marca(327, 'nao_menor');
select pg_temp.vigia('2027-06-08 17:00:00');
select is(pg_temp.avisos('classificado_sem_analise_varios'), 1, 'E8');
select is(pg_temp.ultimo('classificado_sem_analise_varios'),
          '{"prazo": "01/06 21:00", "chamar": true, "revisar": ["10720327"], "quantidade": 3}'::jsonb, 'E9');
select is((select count(*)::int from pgmq.q_email where message ->> 'codigo' like 'classificado_sem_analise_%'), 5, 'E10');
select pg_temp.vigia('2027-06-09 02:00:00');
select is(pg_temp.avisos('classificado_sem_analise_varios'), 1, 'E11');
select pg_temp.vigia('2027-06-09 04:00:00');
select is(pg_temp.avisos('classificado_sem_analise_varios'), 2, 'E12');
select pg_temp.vigia('2027-06-10 05:00:00');
select is(pg_temp.avisos('classificado_sem_analise_varios'), 3, 'E13');
rollback to savepoint aviso;

-- ── F. O que já existia ──────────────────────────────────────────────────────
select pg_temp.agora('2027-07-01 00:00:00');
select pg_temp.retirada(209, 19, 'crianca');
delete from privado.guarda_do_classificado where alvo = pg_temp.id(209);
select pg_temp.agora('2027-07-04 09:00:00');
select privado.semear_guarda_do_classificado() \g /dev/null
select is(pg_temp.linha(209), '04 09 presa', 'F1');

-- ── G. A mesma resposta nos outros comandos ──────────────────────────────────
create function pg_temp.denuncia(conta int, alvo int, conteudo text) returns uuid language plpgsql as $$
declare
  r jsonb;
  v_alvo uuid := pg_temp.id(alvo);
begin
  perform pg_temp.como(conta);
  set local role authenticated;
  r := public.denunciar(alvo_tipo => 'profissional', alvo_id => v_alvo, motivo => 'violencia_mulher', relato => 'Relato sintético do caso de teste',
    chave => gen_random_uuid(), conteudo => conteudo, parece_menor => 'nao', papel => 'outra_pessoa');
  reset role;
  perform pg_temp.como(null);
  return (r ->> 'ocorrencia_id')::uuid;
end $$;
create temp table g (k text primary key, oc uuid, esc uuid);
create function pg_temp.oc(k text) returns uuid language sql as $$ select oc from g where g.k = oc.k $$;
create function pg_temp.troca(acao text) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_trocar_nome(%L, %L, %L, %L)', pg_temp.oc('nome'), pg_temp.id(3), acao, 'motivo sintético')) $$;

insert into g (k, oc) values ('nome', pg_temp.denuncia(22, 114, 'nome'));
select pg_temp.troca('trocar') \g /dev/null
savepoint nome;
select is(pg_temp.troca('devolver'), 'ok', 'G1');
rollback to savepoint nome;
update privado.conteudo_escondido e set classificacao = 'crianca', classificada_por = pg_temp.id(3)
 where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = pg_temp.oc('nome')::text;
select is(pg_temp.troca('devolver'), 'caso_separado', 'G2');

update public.profissional set apresentacao = 'Texto sintético denunciado' where id = pg_temp.id(124);
insert into g (k, oc) values ('texto', pg_temp.denuncia(23, 124, 'texto_perfil'));
update g set esc = (select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = g.oc) where k = 'texto';
update public.profissional set apresentacao = 'Texto trocado sintético' where id = pg_temp.id(124);
update privado.conteudo_escondido set email_escondido_em = privado.agora() where id = (select esc from g where k = 'texto');
select privado.aplicar_decisao(pg_temp.oc('texto'), 'manter', 'O conteúdo está dentro das regras', pg_temp.id(3), '{}', false, null) \g /dev/null
select privado.operacao_marcar_contestacao(pg_temp.oc('texto'), 'em_analise', 'contestação sintética recebida', pg_temp.id(3)) \g /dev/null
select privado.operacao_aceitar_contestacao(pg_temp.oc('texto'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3),
  privado.operacao_aceitar_contestacao(pg_temp.oc('texto'), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3), null) ->> 'confirmacao') \g /dev/null
select privado.operacao_marcar_contestacao(pg_temp.oc('texto'), 'em_analise', 'contestação sintética de quem publicou', pg_temp.id(3)) \g /dev/null
create function pg_temp.desfaz() returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_desfazer_reanalise(%L, %L, %L)', pg_temp.oc('texto'), 'O conteúdo está dentro das regras',
                              pg_temp.id(6))) $$;
savepoint texto;
select is(pg_temp.desfaz(), 'ok', 'G3');
rollback to savepoint texto;
select pg_temp.retirada(210, 24, 'crianca');
select is(pg_temp.desfaz(), 'caso_separado', 'G4');

-- Fica fora de `savepoint`: o `finish()` conta a partir da última conferência que não foi desfeita.
select is((select count(*)::int from privado.guarda_do_classificado where solta_em is null and alvo = pg_temp.id(209)), 1, 'H1');

select * from finish();
rollback;
