-- Guarda do conteúdo classificado (20261225422000). A regra está no roteiro interno da equipe.
-- Ids `1072nnnn`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1072';
update privado.denuncia_urgente_chave set ligada = true where unica;
select plan(160);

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
select is((select count(*)::int from pgmq.q_email where message ->> 'codigo' like 'apagamento_em_7_dias_guarda_%'
             and message -> 'detalhes' ->> 'protocolo' = '10720301'), 1, 'B7');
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

-- A revisão da equipe sobre as cópias.
create function pg_temp.recusa_na_revisao(n int, dono int) returns text language plpgsql as $$
begin
  update privado.midia set estado = 'em_analise' where id = pg_temp.id(n);
  insert into privado.revisao_de_foto (midia_id, usuario_id, origem, pedida_em, analise_por, analise_ate)
  values (pg_temp.id(n), pg_temp.id(dono), 'nova_analise', privado.agora(), pg_temp.id(3), privado.agora() + interval '1 hour');
  perform privado.operacao_decidir_foto(pg_temp.id(n), 'recusar', 'foto_inadequada', null, pg_temp.id(3));
  return (select estado from privado.midia where id = pg_temp.id(n));
end $$;
select is(pg_temp.recusa_na_revisao(84, 14), 'recusada', 'J3');
select is(pg_temp.recusa_na_revisao(86, 19), 'recusada', 'J4');
select is((select count(*)::int from privado.foto_barrada where midia_id = pg_temp.id(84)), 0, 'J5');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(84), 'midia-perfil'), false, 'J6');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(86), 'midia-perfil'), true, 'J7');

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
select is(privado.guarda_do_registro_vale('foto_perfil', pg_temp.id(85)), true, 'L4');
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7002), repeat('c', 64));
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.id(221), pg_temp.id(7002))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
select pg_temp.foto(88, 12, 'recusada');
select pg_temp.foto(89, 13, 'recusada');
insert into privado.foto_conferida (midia_id, exatos, marca) values
  (pg_temp.id(88), array[repeat('c', 64)], null), (pg_temp.id(89), array[repeat('d', 64)], null);
insert into privado.foto_barrada (midia_id, codigo_id, barrada_em) values
  (pg_temp.id(88), pg_temp.id(7002), privado.agora()), (pg_temp.id(89), pg_temp.id(7002), privado.agora());
update privado.foto_barrada set comparada = 'do_caso', comparada_em = privado.agora(), comparada_por = pg_temp.id(3) where midia_id = pg_temp.id(89);
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(88)), false, 'L5');
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(89)), true, 'L6');
-- A decisão da foto.
select pg_temp.foto(90, 14);
update privado.midia set estado = 'ocultada' where id = pg_temp.id(90);
update privado.midia set estado = 'recusada' where id = pg_temp.id(90);
update privado.decisao_da_foto set classificacao = 'crianca', classificada_por = pg_temp.id(3), em = privado.agora() - interval '6 years'
 where midia_id = pg_temp.id(90) and situacao = 'retirado';
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato, resolvido_em, resultado, criada_em)
values (pg_temp.id(360), 'denuncia', pg_temp.id(21), pg_temp.id(14), pg_temp.id(90), 'outro', 'Relato sintético', privado.agora(),
        'Encerrada no teste', privado.agora() - interval '1 day');
insert into privado.denuncia_detalhe (ocorrencia_id, email_decisao_em) values (pg_temp.id(360), privado.agora());
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal, validado_em)
values (pg_temp.id(360), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', privado.agora(), 'canal sintético', privado.agora());
select is(pg_temp.presa(90), false, 'L7');
select privado.apagar_decisoes_da_foto_vencidas(1000) \g /dev/null
select is((select count(*)::int from privado.decisao_da_foto where midia_id = pg_temp.id(90) and situacao = 'retirado'), 1, 'L8');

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

select pg_temp.foto(87, 12);
select pg_temp.retirada_de_foto(229, 87);
update privado.conteudo_escondido set escondido_em = privado.agora() - interval '7 months', decidido_em = privado.agora() - interval '7 months'
 where id = pg_temp.id(229);
select pg_temp.caso(309, 229, 12, 'foto_perfil');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, aviso_decisao, aviso_decidido_em, aviso_decidido_por)
values (pg_temp.id(309), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', 'nao_comunicar', privado.agora(), pg_temp.id(3));
select pg_temp.avisa_e_confirma() \g /dev/null
update privado.denuncia_detalhe set separada_em = null where ocorrencia_id = pg_temp.id(309);
select pg_temp.agora('2027-03-28 13:00:00');
select is(pg_temp.presa(87), false, 'O5');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato)
values (pg_temp.id(310), 'denuncia', pg_temp.id(21), pg_temp.id(12), pg_temp.id(87), 'outro', 'Relato sintético');
select is(pg_temp.presa(87), true, 'O6');
insert into privado.denuncia_detalhe (ocorrencia_id, email_decisao_em) values (pg_temp.id(310), privado.agora());
select is((select desde is not null and solta_em is null from privado.guarda_do_classificado where alvo = pg_temp.id(87)), true, 'O7');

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

-- ── P. A retirada feita pela equipe na vaga ──────────────────────────────────
select pg_temp.agora('2027-08-01 12:00:00');
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(31), 'authenticated', 'authenticated', 'casa@t1072.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(31), 'contratante', 'Conta Sintética', 'casa@t1072.invalid', '+5561999072090', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(41), 'Casa Sintética', '99999999999900', 'food_service', 'Rua Sintética 1072', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(31), pg_temp.id(41), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(41), (select id from public.funcao where nome = 'garçom'), privado.agora() + interval '2 days',
       privado.agora() + interval '2 days 4 hours', 'Rua Sintética 1072, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1,
       true, false, false, 'Recebe ' || v, 'Traje ' || v, 'Observação ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(31), privado.agora()
  from unnest(array[401, 402, 403, 404, 405, 406]) v;
select privado.operacao_moderar_texto(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) from unnest(array[401, 402, 405, 406]) v \g /dev/null
select privado.operacao_moderar_conteudo(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) from unnest(array[403, 404]) v \g /dev/null
create temp table da_equipe as
  select n as v, coalesce((select t.ocorrencia_id from privado.texto_da_vaga_ocultado t where t.vaga_id = pg_temp.id(n)),
                          (select x.ocorrencia_id from privado.vaga_ocultada x where x.vaga_id = pg_temp.id(n))) as oc
    from unnest(array[401, 402, 403, 404, 405, 406]) n;
create function pg_temp.eq(n int) returns uuid language sql as $$ select oc from da_equipe where v = n $$;
create function pg_temp.linha_eq(n int) returns text language sql as $$
  select coalesce((select case when g.desde is null then 'nunca' when g.solta_em is null then 'presa' else 'solta' end
                     from privado.guarda_do_classificado g where g.alvo = pg_temp.eq(n)), 'sem linha') $$;
create function pg_temp.texto_fica(n int) returns boolean language sql as
  $$ select apagado_em is null from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(n) $$;
create function pg_temp.vaga_fica(n int) returns boolean language sql as
  $$ select apagado_em is null from privado.vaga_ocultada where vaga_id = pg_temp.id(n) $$;
-- A denúncia liberada sobre uma retirada da equipe.
create function pg_temp.liberada(k int, n int) returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, resolvido_em, resultado)
  values (pg_temp.id(k), 'denuncia', pg_temp.id(21), pg_temp.id(41), 'outro', 'Relato sintético', privado.agora(), 'Encerrada no teste');
  insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, vista_em, email_decisao_em)
  values (pg_temp.id(k), pg_temp.id(n), privado.agora(), privado.agora());
  insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values (pg_temp.id(k), pg_temp.eq(n)) on conflict do nothing $$;
select pg_temp.liberada(501, 401);
select privado.operacao_classificar_retirada(retirada => pg_temp.eq(401), regra => 'crianca', operador_id => pg_temp.id(6)) \g /dev/null
update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id in (pg_temp.eq(403), pg_temp.eq(405), pg_temp.eq(406));
select is(pg_temp.linha_eq(401), 'presa', 'P1');
select is(pg_temp.linha_eq(403), 'presa', 'P2');
select is(pg_temp.linha_eq(402), 'sem linha', 'P3');
create function pg_temp.reexibe(funcao text, n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.%I(%L, %L, %L, %L)', funcao, pg_temp.id(n), 'reexibir', 'Motivo sintético do teste', pg_temp.id(3))) $$;
select is(pg_temp.reexibe('operacao_moderar_texto', 405), 'caso_separado', 'P4');
select is(pg_temp.reexibe('operacao_moderar_conteudo', 403), 'caso_separado', 'P14');
select is(pg_temp.tenta(format('select privado.devolver_texto_das_vagas(%L, %L, %L)', gen_random_uuid(), pg_temp.id(401), '{"texto": "x"}')),
          'caso_separado', 'P15');
select is(privado.texto_escondido_preso(pg_temp.id(401)), true, 'P16');
select is(privado.vaga_escondida_presa(pg_temp.id(403)), true, 'P17');
select is(privado.texto_escondido_preso(pg_temp.id(402)), false, 'P18');
select pg_temp.liberada(506, 406);
select pg_temp.marca(506, 'sem_indicio');
select is(pg_temp.linha_eq(406), 'solta', 'P5');
delete from privado.guarda_do_classificado where alvo = pg_temp.eq(401);
select privado.semear_guarda_do_classificado() \g /dev/null
select is(pg_temp.linha_eq(401), 'presa', 'P6');
select pg_temp.agora('2028-04-01 12:00:00');
update privado.texto_da_vaga_ocultado set aviso_de_apagamento_em = privado.agora() - interval '8 days'
 where vaga_id in (pg_temp.id(401), pg_temp.id(402));
update privado.vaga_ocultada set aviso_de_apagamento_em = privado.agora() - interval '8 days'
 where vaga_id in (pg_temp.id(403), pg_temp.id(404));
select privado.apagar_texto_escondido_vencido() \g /dev/null
select privado.apagar_vaga_escondida_vencida() \g /dev/null
select is(pg_temp.texto_fica(401), true, 'P7');
select is(pg_temp.texto_fica(402), false, 'P8');
select is(pg_temp.vaga_fica(403), true, 'P9');
select is(pg_temp.vaga_fica(404), false, 'P10');
select is(privado.por_que_fica(pg_temp.eq(401)), 'guarda_do_classificado', 'P11');
select privado.operacao_corrigir_classificacao(retirada => pg_temp.eq(401), regra => 'contato', motivo => 'Correção sintética do teste',
  operador_id => pg_temp.id(6)) \g /dev/null
select privado.operacao_corrigir_classificacao(retirada => pg_temp.eq(401), regra => 'contato', motivo => 'Correção sintética do teste',
  operador_id => pg_temp.id(3)) \g /dev/null
select privado.apagar_texto_escondido_vencido() \g /dev/null
select is(pg_temp.texto_fica(401), true, 'P12');
select is(pg_temp.reexibe('operacao_moderar_texto', 401), 'caso_separado', 'P19');
select privado.operacao_corrigir_classificacao(retirada => pg_temp.eq(405), regra => 'contato', motivo => 'Correção sintética do teste',
  operador_id => pg_temp.id(6)) \g /dev/null
select privado.operacao_corrigir_classificacao(retirada => pg_temp.eq(405), regra => 'contato', motivo => 'Correção sintética do teste',
  operador_id => pg_temp.id(3)) \g /dev/null
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2028-04-10 12:00:00');
select privado.apagar_texto_escondido_vencido() \g /dev/null
select is(pg_temp.texto_fica(401), false, 'P13');
select is(pg_temp.reexibe('operacao_moderar_texto', 405), 'ok', 'P20');

-- ── Q. Liberar ───────────────────────────────────────────────────────────────
select pg_temp.agora('2028-05-02 12:00:00');
create function pg_temp.comando(sql text) returns text language sql as $$ select pg_temp.tenta(sql) $$;
select pg_temp.retirada(240, 12, 'crianca');
select pg_temp.caso(340, 240, 12);
select pg_temp.caso(341, 240, 12);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, aviso_decisao, aviso_decidido_em, aviso_decidido_por)
values (pg_temp.id(340), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', 'nao_comunicar', privado.agora(), pg_temp.id(3));
select is(pg_temp.linha(240), '02 12 presa', 'Q1');
select is(pg_temp.comando(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(341), 'Liberado no teste',
                                 pg_temp.id(3), 'crianca')), 'ok', 'Q2');
select is((select separada_em from privado.denuncia_detalhe where ocorrencia_id = pg_temp.id(341)), null, 'Q3');
select is(pg_temp.linha(240), '02 12 presa', 'Q4');
select set_config('privado.retencao', 'on', true) \g /dev/null
delete from public.ocorrencia where id = pg_temp.id(341);
select set_config('privado.retencao', 'off', true) \g /dev/null
select is(pg_temp.vale(240), true, 'Q5');

-- ── S. A confirmação ─────────────────────────────────────────────────────────
select pg_temp.retirada(241, 13, 'crianca');
select pg_temp.caso(342, 241, 13);
update privado.denuncia_detalhe set vista_em = privado.agora(), separada_em = null where ocorrencia_id = pg_temp.id(342);
-- Quem sai de uma classificação pede duas pessoas.
create function pg_temp.corrige(regra text) returns void language sql as $$
  select privado.operacao_corrigir_classificacao(retirada => pg_temp.id(241), regra => corrige.regra,
    motivo => 'Correção sintética do teste', operador_id => pg_temp.id(6));
  select privado.operacao_corrigir_classificacao(retirada => pg_temp.id(241), regra => corrige.regra,
    motivo => 'Correção sintética do teste', operador_id => pg_temp.id(3)) $$;
create temp table avisos (vez int, codigo text);
create function pg_temp.avisa(vez int) returns void language sql as $$
  select privado.vigiar_guarda_do_classificado();
  insert into avisos select avisa.vez, message ->> 'codigo' from pgmq.q_email
   where message -> 'detalhes' ->> 'protocolo' = '10720342';
  select pgmq.delete('email', msg_id) from pgmq.q_email where message -> 'detalhes' ->> 'protocolo' = '10720342' $$;
select pg_temp.corrige('contato') \g /dev/null
select pg_temp.avisa(1) \g /dev/null
select pg_temp.agora('2028-05-02 15:00:00');
select pg_temp.corrige('crianca') \g /dev/null
select pg_temp.corrige('contato') \g /dev/null
select pg_temp.avisa(2) \g /dev/null
select is((select count(distinct codigo)::int from avisos), 2, 'S1');
select privado.confirmar_aviso_de_apagamento((select codigo from avisos where vez = 1)) \g /dev/null
select is((select aviso_confirmado_em from privado.guarda_do_classificado where alvo = pg_temp.id(241)), null, 'S2');
select pg_temp.agora('2028-07-01 12:00:00');
select is(pg_temp.vale(241), true, 'S3');
select privado.confirmar_aviso_de_apagamento((select codigo from avisos where vez = 2)) \g /dev/null
select pg_temp.agora('2028-07-09 12:00:00');
select is(pg_temp.vale(241), false, 'S4');

-- ── T. O repetido ────────────────────────────────────────────────────────────
-- Um caso separado com indício já comunicado.
create function pg_temp.decidido(n int, retirada int, alvo int) returns void language sql as $$
  select pg_temp.caso(n, retirada, alvo);
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, comunicado_em, canal)
  values (pg_temp.id(n), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', privado.agora(), 'canal sintético') $$;
create function pg_temp.repete(n int, de int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_encerrar_repetido(%L, %L, %L, %L)', pg_temp.id(n), pg_temp.id(de),
                              'Repetido no teste', pg_temp.id(3))) $$;
create function pg_temp.liga(n int, retirada int) returns void language sql as $$
  insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values (pg_temp.id(n), pg_temp.id(retirada)) on conflict do nothing $$;
select pg_temp.retirada(242, 14, 'crianca');
select pg_temp.decidido(350, 242, 14);
select pg_temp.caso(351, 242, 14);
select is(pg_temp.vale(242), true, 'T1');
select is(pg_temp.repete(351, 350), 'ok', 'T2');
select is(pg_temp.linha(242), '09 12 solta', 'T3');
select pg_temp.marca(350, 'nao_menor');
select is(pg_temp.linha(242), '09 12 presa', 'T4');
select pg_temp.retirada(243, 15, 'crianca');
select pg_temp.retirada(244, 15, 'crianca');
select pg_temp.decidido(352, 243, 15);
select pg_temp.caso(353, 243, 15);
select pg_temp.decidido(354, 244, 15);
select pg_temp.liga(353, 244);
select is(pg_temp.repete(353, 352), 'ok', 'T5');
select is(pg_temp.vale(243), true, 'T6');
select is((select solta_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(243)), true, 'T7');
select is(pg_temp.linha(244), '09 12 presa', 'T8');
select pg_temp.retirada(245, 16, 'crianca');
select pg_temp.retirada(246, 16, 'crianca');
select pg_temp.decidido(355, 245, 16);
select pg_temp.caso(356, 245, 16);
select pg_temp.decidido(357, 245, 16);
select pg_temp.liga(356, 246);
select pg_temp.liga(357, 246);
select is(pg_temp.repete(356, 355), 'ok', 'T9');
select is(pg_temp.linha(246), '09 12 presa', 'T10');
select pg_temp.agora('2028-07-10 12:00:00');
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.id(355);
select is(pg_temp.repete(355, 357), 'ok', 'T11');
select is(pg_temp.linha(246), '09 12 solta', 'T12');

-- ── U. A conta excluída ──────────────────────────────────────────────────────
select pg_temp.agora('2028-08-01 12:00:00');
create function pg_temp.casa(n int, dono int, vagas int[]) returns void language sql as $$
  insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
  values ('00000000-0000-0000-0000-000000000000', pg_temp.id(dono), 'authenticated', 'authenticated', 'c' || dono || '@t1072.invalid', now(), now(), false, false);
  insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
  values (pg_temp.id(dono), 'contratante', 'Conta Sintética', 'c' || dono || '@t1072.invalid', '+5561999072' || lpad(dono::text, 3, '0'), '1990-01-01', '2026-11-13', now());
  insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
  values (pg_temp.id(n), 'Casa Sintética', '999999999999' || (n % 100), 'food_service', 'Rua Sintética 1072', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
  insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(dono), pg_temp.id(n), 'administrador');
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
    inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
  select pg_temp.id(v), pg_temp.id(n), (select id from public.funcao where nome = 'garçom'), privado.agora() + interval '2 days',
         privado.agora() + interval '2 days 4 hours', 'Rua Sintética 1072, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1,
         true, false, false, 'Recebe ' || v, 'Traje ' || v, 'Observação ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(dono), privado.agora()
    from unnest(vagas) v $$;
create function pg_temp.texto(n int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) from public.vaga where id = pg_temp.id(n) $$;
create function pg_temp.oculta(funcao text, n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.%I(%L, %L, %L, %L)', funcao, pg_temp.id(n), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3))) $$;
create function pg_temp.retirada_da_vaga(n int) returns uuid language sql as
  $$ select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(n) $$;
create function pg_temp.retirada_do_texto(n int) returns uuid language sql as
  $$ select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(n) $$;
select pg_temp.casa(42, 32, array[411, 412]);
select pg_temp.oculta('operacao_moderar_conteudo', 411) \g /dev/null
update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id = pg_temp.retirada_da_vaga(411);
select privado.excluir_conta(pg_temp.id(32)) \g /dev/null
select is(pg_temp.texto(411), 'Recebe 411|Traje 411|Observação 411', 'U1');
select is(pg_temp.texto(412), '[removido por exclusão de conta]|-|-', 'U2');
select privado.operacao_corrigir_classificacao(retirada => pg_temp.retirada_da_vaga(411), regra => 'contato',
  motivo => 'Correção sintética do teste', operador_id => pg_temp.id(6)) \g /dev/null
select privado.operacao_corrigir_classificacao(retirada => pg_temp.retirada_da_vaga(411), regra => 'contato',
  motivo => 'Correção sintética do teste', operador_id => pg_temp.id(3)) \g /dev/null
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2029-04-01 12:00:00');
update privado.vaga_ocultada set aviso_de_apagamento_em = privado.agora() - interval '8 days' where vaga_id = pg_temp.id(411);
select privado.apagar_vaga_escondida_vencida() \g /dev/null
select isnt(pg_temp.texto(411), 'Recebe 411|Traje 411|Observação 411', 'U3');

-- ── V. A pendência ───────────────────────────────────────────────────────────
select pg_temp.agora('2029-05-01 12:00:00');
select pg_temp.retirada(260, 12, 'crianca');
select pg_temp.caso(370, 260, 12);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo, aviso_decisao, aviso_decidido_em, aviso_decidido_por)
values (pg_temp.id(370), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste', 'nao_comunicar', privado.agora(), pg_temp.id(3));
select pg_temp.agora('2029-05-02 12:00:00');
select pg_temp.caso(371, 260, 12);
select is(pg_temp.comando(format('select privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(371), 'Liberado no teste',
                                 pg_temp.id(3), 'crianca')), 'ok', 'V1');
select is(privado.protocolo_do_classificado('texto_perfil', pg_temp.id(260)), pg_temp.id(371), 'V2');
select pg_temp.agora('2036-05-03 12:00:00');
select privado.apagar_ocorrencias_vencidas(5000) \g /dev/null
select is((select count(*)::int from public.ocorrencia where id = pg_temp.id(371)), 1, 'V3');
select is(privado.por_que_fica(pg_temp.id(371)), 'guarda_do_classificado', 'V4');
select is(pg_temp.comando(format('select privado.operacao_separar_denuncia(%L, %L, %L, true)', pg_temp.id(371), 'Separado de novo no teste',
                                 pg_temp.id(3))), 'ok', 'V5');
select is(pg_temp.comando(format('select privado.operacao_marcar_menor(%L, %L, %L, %L)', pg_temp.id(371), 'indicio',
                                 'Marca sintética do teste', pg_temp.id(3))), 'ok', 'V6');
select is((select solta_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(260)), true, 'V7');
select is(privado.por_que_fica(pg_temp.id(371)) is distinct from 'guarda_do_classificado', true, 'V8');

-- ── W. Duas retiradas ────────────────────────────────────────────────────────
select pg_temp.agora('2036-06-01 12:00:00');
select pg_temp.casa(43, 33, array[421, 422]);
create function pg_temp.volta(funcao text, n int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.%I(%L, %L, %L, %L)', funcao, pg_temp.id(n), 'reexibir', 'Motivo sintético do teste', pg_temp.id(3))) $$;
select pg_temp.oculta('operacao_moderar_texto', 421) \g /dev/null
select pg_temp.oculta('operacao_moderar_conteudo', 421) \g /dev/null
update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id = pg_temp.retirada_da_vaga(421);
select is(pg_temp.volta('operacao_moderar_conteudo', 421), 'caso_separado', 'W1');
select is(pg_temp.volta('operacao_moderar_texto', 421), 'ok', 'W2');
select pg_temp.oculta('operacao_moderar_conteudo', 422) \g /dev/null
select pg_temp.oculta('operacao_moderar_texto', 422) \g /dev/null
update privado.regra_da_decisao set regra = 'crianca' where ocorrencia_id = pg_temp.retirada_do_texto(422);
select is(pg_temp.volta('operacao_moderar_texto', 422), 'caso_separado', 'W3');
select is(pg_temp.volta('operacao_moderar_conteudo', 422), 'ok', 'W4');

-- ── X. A limpeza ─────────────────────────────────────────────────────────────
select pg_temp.retirada(261, 13, 'termos');
select pg_temp.caso(372, 261, 13);
select is((select count(*)::int from privado.pendencia_do_classificado where ocorrencia_id = pg_temp.id(372))
          + (select count(*)::int from privado.guarda_do_classificado where alvo = pg_temp.id(261)), 0, 'X1');
set local frila.troca_de_classificacao = 'correcao';
update privado.conteudo_escondido set classificacao = 'crianca' where id = pg_temp.id(261);
select is((select count(*)::int from privado.pendencia_do_classificado where ocorrencia_id = pg_temp.id(372) and alvo = pg_temp.id(261)), 1, 'X2');
select is(pg_temp.vale(261), true, 'X3');
update privado.conteudo_escondido set classificacao = 'termos' where id = pg_temp.id(261);
select privado.limpar_guarda_do_classificado(5000) \g /dev/null
select is((select count(*)::int from privado.guarda_do_classificado where alvo = pg_temp.id(261)), 1, 'X4');
select pg_temp.avisa_e_confirma() \g /dev/null
select pg_temp.agora('2036-06-10 12:00:00');
select privado.executar_retencao_diaria() \g /dev/null
select is((select count(*)::int from privado.guarda_do_classificado where alvo = pg_temp.id(261))
          + (select count(*)::int from privado.pendencia_do_classificado where alvo = pg_temp.id(261)), 0, 'X5');
-- O limite da rodada vale em cada uma das quatro limpezas.
select privado.limpar_guarda_do_classificado(5000) \g /dev/null
insert into privado.guarda_do_classificado (conteudo, alvo) select 'texto_perfil', pg_temp.id(n) from unnest(array[9001, 9002]) n;
insert into privado.pendencia_do_classificado (conteudo, alvo, ocorrencia_id)
select 'texto_perfil', pg_temp.id(n + 10), pg_temp.id(n) from unnest(array[9001, 9002]) n;
insert into privado.repeticao_do_caso (ocorrencia_id, caso_id) select pg_temp.id(n + 20), pg_temp.id(n) from unnest(array[9001, 9002]) n;
insert into privado.copia_do_classificado (copia, origem, identica) select pg_temp.id(n + 30), pg_temp.id(n + 40), false from unnest(array[9001, 9002]) n;
select privado.limpar_guarda_do_classificado(1) \g /dev/null
select is((select count(*)::int from privado.guarda_do_classificado where alvo in (pg_temp.id(9001), pg_temp.id(9002))), 1, 'X6');
select is((select count(*)::int from privado.pendencia_do_classificado where ocorrencia_id in (pg_temp.id(9001), pg_temp.id(9002))), 1, 'X7');
select is((select count(*)::int from privado.repeticao_do_caso where caso_id in (pg_temp.id(9001), pg_temp.id(9002))), 1, 'X8');
select is((select count(*)::int from privado.copia_do_classificado where origem in (pg_temp.id(9041), pg_temp.id(9042))), 1, 'X9');
-- O limite vale também quando o banco refaz a busca a cada linha.
select privado.limpar_guarda_do_classificado(5000) \g /dev/null
select pg_temp.retirada(9101, 12, 'crianca') \g /dev/null
select pg_temp.retirada_de_foto(9151, 9141) \g /dev/null
insert into privado.guarda_do_classificado (conteudo, alvo) values ('texto_perfil', pg_temp.id(9101)) on conflict do nothing;
insert into privado.pendencia_do_classificado (conteudo, alvo, ocorrencia_id) values ('texto_perfil', pg_temp.id(9101), pg_temp.id(9121));
insert into privado.repeticao_do_caso (ocorrencia_id, caso_id) values (pg_temp.id(9121), pg_temp.id(9121));
insert into privado.copia_do_classificado (copia, origem, identica) values (pg_temp.id(9131), pg_temp.id(9141), false);
insert into privado.guarda_do_classificado (conteudo, alvo) select 'texto_perfil', pg_temp.id(n) from unnest(array[9201, 9202]) n;
insert into privado.pendencia_do_classificado (conteudo, alvo, ocorrencia_id)
select 'texto_perfil', pg_temp.id(n + 10), pg_temp.id(n) from unnest(array[9201, 9202]) n;
insert into privado.repeticao_do_caso (ocorrencia_id, caso_id) select pg_temp.id(n + 20), pg_temp.id(n) from unnest(array[9201, 9202]) n;
insert into privado.copia_do_classificado (copia, origem, identica) select pg_temp.id(n + 30), pg_temp.id(n + 40), false from unnest(array[9203, 9204]) n;
create function pg_temp.restam() returns text language sql volatile as $$
  select concat_ws(' ',
    (select count(*) from privado.guarda_do_classificado where alvo in (pg_temp.id(9201), pg_temp.id(9202))),
    (select count(*) from privado.pendencia_do_classificado where ocorrencia_id in (pg_temp.id(9201), pg_temp.id(9202))),
    (select count(*) from privado.repeticao_do_caso where caso_id in (pg_temp.id(9201), pg_temp.id(9202))),
    (select count(*) from privado.copia_do_classificado where origem in (pg_temp.id(9243), pg_temp.id(9244)))) $$;
create function pg_temp.ficam() returns text language sql volatile as $$
  select concat_ws(' ',
    (select count(*) from privado.guarda_do_classificado where alvo = pg_temp.id(9101)),
    (select count(*) from privado.pendencia_do_classificado where ocorrencia_id = pg_temp.id(9121)),
    (select count(*) from privado.repeticao_do_caso where ocorrencia_id = pg_temp.id(9121)),
    (select count(*) from privado.copia_do_classificado where origem = pg_temp.id(9141))) $$;
set local enable_hashjoin = off;
set local enable_mergejoin = off;
set local enable_hashagg = off;
set local enable_sort = off;
set local enable_material = off;
discard plans;
select is(privado.limpar_guarda_do_classificado(1), 4, 'X10');
select is(pg_temp.restam(), '1 1 1 1', 'X11');
select is(pg_temp.ficam(), '1 1 1 1', 'X12');
select is(privado.limpar_guarda_do_classificado(1), 4, 'X13');
select is(pg_temp.restam(), '0 0 0 0', 'X14');
select is(pg_temp.ficam(), '1 1 1 1', 'X15');
select is(privado.limpar_guarda_do_classificado(1), 0, 'X16');
select is(pg_temp.ficam(), '1 1 1 1', 'X17');
reset enable_hashjoin;
reset enable_mergejoin;
reset enable_hashagg;
reset enable_sort;
reset enable_material;
discard plans;

-- ── Y. O histórico e o código ────────────────────────────────────────────────
select pg_temp.agora('2036-07-01 12:00:00');
select pg_temp.retirada(262, 14, 'crianca');
select pg_temp.retirada(263, 14, 'crianca');
select pg_temp.decidido(373, 262, 14);
select pg_temp.decidido(375, 263, 14);
select pg_temp.liga(373, 263);
select pg_temp.caso(374, 262, 14);
select pg_temp.liga(374, 263);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(374), 'repetido', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(pg_temp.vale(263), true, 'Y1');
insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
values ('suporte', pg_temp.id(3), 'Denúncia ' || pg_temp.id(374) || '. Caso repetido, ligado ao caso ' || pg_temp.id(373) || ': motivo sintético',
        privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
select privado.semear_guarda_do_classificado() \g /dev/null
select is((select caso_id from privado.repeticao_do_caso where ocorrencia_id = pg_temp.id(374)), pg_temp.id(373), 'Y2');
select is((select solta_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(263)), true, 'Y3');
select pg_temp.foto(91, 15);
select pg_temp.retirada_de_foto(264, 91);
insert into privado.codigo_de_reenvio (id, exato) values (pg_temp.id(7003), repeat('e', 64));
select pg_temp.foto(92, 16, 'recusada');
insert into privado.foto_conferida (midia_id, exatos, marca) values (pg_temp.id(92), array[repeat('e', 64)], null);
insert into privado.foto_barrada (midia_id, codigo_id, barrada_em) values (pg_temp.id(92), pg_temp.id(7003), privado.agora());
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(92)), false, 'Y4');
insert into privado.codigo_do_caso (escondido_id, codigo_id) values (pg_temp.id(264), pg_temp.id(7003))
  on conflict (escondido_id) do update set codigo_id = excluded.codigo_id;
select is(privado.guarda_do_classificado_vale('foto_perfil', pg_temp.id(92)), true, 'Y5');

-- Fica fora de `savepoint`: o `finish()` conta a partir da última conferência que não foi desfeita.
select is((select count(*)::int from privado.guarda_do_classificado where solta_em is null and alvo = pg_temp.id(209)), 1, 'H1');

select * from finish();
rollback;
