-- 999_reenvio_de_foto.sql
--
-- A foto retirada não entra de novo (20261225190000): o código, a espera, a barrada, a revisão por uma pessoa, os prazos e a chave.
-- Só dados sintéticos. As duas conexões estão em scripts/corrida-reenvio-de-foto.sh.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-999';
select plan(77);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-05-01 10:00:00');
-- Contas 1 a 15 são de profissionais; 16 denuncia; 20 é da equipe.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c999-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array(select generate_series(1, 16)) || 20) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(1, 16) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(20));
update privado.configuracao_app set foto_de_perfil = true;

create function pg_temp.poe(m int, n int, estado text default 'em_analise') returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
  values (pg_temp.id(m), pg_temp.id(n), 'profissional', 'foto_perfil', 'perfil/' || pg_temp.id(m) || '.jpg', 'image/jpeg', 1000, estado, privado.agora(), privado.agora())
$$;
create function pg_temp.foto(m int) returns text language sql as
  $$ select estado || coalesce(' ' || motivo_codigo, '') from privado.midia where id = pg_temp.id(m) $$;
create function pg_temp.fila(qual text, m int) returns int language plpgsql as $$
declare r int;
begin
  execute format('select count(*)::int from pgmq.q_%s where message ->> ''midia_id'' = %L', qual, pg_temp.id(m)) into r;
  return r;
end $$;
create function pg_temp.msg(qual text, m int) returns bigint language plpgsql as $$
declare r bigint;
begin
  execute format('select msg_id from pgmq.q_%s where message ->> ''midia_id'' = %L order by msg_id desc limit 1', qual, pg_temp.id(m)) into r;
  return r;
end $$;
create function pg_temp.entra(m int) returns bigint language sql as
  $$ select * from pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.id(m))) $$;
-- A denúncia que esconde a foto, como o `denunciar` faz. Devolve o registro do que saiu do ar.
create function pg_temp.esconder(m int) returns uuid language plpgsql as $$
declare v_o uuid; v_e uuid;
begin
  insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo)
  select 'denuncia', pg_temp.id(16), x.dono_usuario_id, x.id, 'conteudo_intimo' from privado.midia x where x.id = pg_temp.id(m)
  returning id into v_o;
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) values (v_o, 'foto_perfil');
  v_e := privado.esconder_conteudo(v_o);
  update privado.denuncia_detalhe set escondido_id = v_e where ocorrencia_id = v_o;
  return v_e;
end $$;
create function pg_temp.registro(m int) returns uuid language sql as
  $$ select id from privado.conteudo_escondido where referencia = pg_temp.id(m) order by escondido_em desc limit 1 $$;
create function pg_temp.retirar(m int) returns void language sql as $$
  update privado.conteudo_escondido set decisao = 'retirar', decisao_motivo = 'Caso sintético', decidido_em = privado.agora(), regra_aplicada = 'ofensa' where id = pg_temp.registro(m);
  update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético' where midia_id = pg_temp.id(m) and resolvido_em is null;
$$;
create function pg_temp.separar(m int) returns void language sql as
  $$ update privado.denuncia_detalhe set separada_em = privado.agora() where escondido_id = pg_temp.registro(m) $$;
create function pg_temp.sha(c text) returns text language sql immutable as $$ select repeat(c, 64) $$;
create function pg_temp.codigo(m int, c text, marca text) returns void language sql as
  $$ select privado.guardar_codigo_da_foto(pg_temp.id(m), pg_temp.sha(c), marca) $$;
create function pg_temp.codigos(m int) returns int language sql as
  $$ select count(*)::int from privado.codigo_do_caso k where k.escondido_id = pg_temp.registro(m) $$;
create function pg_temp.conferir(m int, c text, marca text) returns text language sql as
  $$ select privado.conferir_foto(pg_temp.id(m), array[pg_temp.sha(c)], marca) $$;
create function pg_temp.concluir(m int, msg bigint) returns text language sql as $$ select privado.concluir_foto(msg, pg_temp.id(m), true) $$;
create function pg_temp.adiada(msg bigint) returns boolean language sql as
  $$ select vt > clock_timestamp() + interval '1 minute' from pgmq.q_moderacao_midia where msg_id = msg $$;
create function pg_temp.pedir_nova(m int, n int) returns text language plpgsql as $$
declare r text; alvo uuid := pg_temp.id(m);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.pedir_nova_analise_midia(alvo) ->> 'estado';
  reset role;
  return r;
end $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.decidir(m int, decisao text, motivo text default null) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_foto(%L, %L, %L, null, %L) ->> ''decisao''', pg_temp.id(m), decisao, motivo, pg_temp.id(20)))
$$;
create function pg_temp.abrir(m int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_abrir_foto(%L, %L)::text', pg_temp.id(m), pg_temp.id(20))) $$;
create function pg_temp.alerta(c text) returns boolean language sql as $$ select exists (select 1 from privado.alerta_emitido where codigo = c) $$;

-- ── A. Desligada: nada muda ──────────────────────────────────────────────────
select pg_temp.poe(601, 1, 'aprovada');
select pg_temp.esconder(601) \g /dev/null
select is(pg_temp.fila('codigo_de_foto', 601), 0, 'A1 com a chave desligada, esconder não pede código');
select pg_temp.poe(602, 2);
select is(pg_temp.concluir(602, pg_temp.entra(602)), 'publicada', 'A2 a foto aprovada é publicada');
select is(array[pg_temp.foto(602), pg_temp.fila('moderacao_midia', 602)::text], array['aprovada', '0'], 'A3 e a mensagem some com ela decidida');
select is(privado.ha_caso_separado_sem_codigo(), false, 'A4 sem caso separado, ninguém espera');

-- ── B. A condição só se cumpre com as duas partes e com o limite ─────────────
select is(privado.chave_do_reenvio(), false, 'B1 a função lê a chave desligada');
select is((select cumprida_em is null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'B2 só a foto confirmada: a condição não se cumpre');
select throws_ok($$select privado.mudar_denuncia_urgente(true, 'teste sintetico')$$, '55000', 'condicoes_em_falta', 'B3 e a chave não liga');
select privado.confirmar_reenvio('texto') \g /dev/null
select is((select cumprida_em is null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'B3b com as duas e sem o limite, não cumpre');
select ok(not bool_or(has_table_privilege(r, 'privado.reenvio_limite', 'select')), 'B3c nenhum papel lê o limite')
  from unnest(array['anon', 'authenticated', 'service_role']) r;
-- Valor de teste. O do servidor é outro, preenchido à mão, e fica fora do repositório.
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select privado.chave_do_reenvio() \g /dev/null
select is((select cumprida_em is not null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'B4 com as duas e o limite, cumpre');
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select lives_ok($$select privado.mudar_denuncia_urgente(true, 'teste sintetico')$$, 'B5 e a chave liga');
select is(pg_temp.fila('codigo_de_foto', 601), 1, 'B6 ligar pede o código do que já estava escondido');

-- ── C. O código nasce, vale e sai ────────────────────────────────────────────
select pg_temp.codigo(601, 'a', 'f0f0f0f0f0f0f0f0');
select is(array[pg_temp.codigos(601), (select count(*)::int from privado.conteudo_escondido where id = pg_temp.registro(601) and codigo_em is not null)], array[1, 1], 'C1 o código fica ligado só ao caso');
select pg_temp.poe(603, 3);
select is(pg_temp.conferir(603, 'a', '0123456789abcdef'), 'segue', 'C2 antes de a equipe retirar, o código não vale');
select pg_temp.retirar(601);
select is(pg_temp.conferir(603, 'a', '0123456789abcdef'), 'barrada', 'C3 retirada: o mesmo arquivo é barrado, por qualquer conta');
select is(pg_temp.foto(603), 'recusada conteudo_retirado', 'C4 como recusada');
select is((select expurgo_ate - privado.agora() from privado.midia where id = pg_temp.id(603)), interval '70 hours', 'C5 e fica guardado, com o apagamento marcado para antes das 72 horas');
-- A marca de 601 é f0f0…f0f0: 11 marcas de diferença ficam dentro do valor de teste, 12 ficam fora.
select pg_temp.poe(617, 1);
select is(pg_temp.conferir(617, 'b', 'f0f0f0f0f0f0ff0f'), 'segue', 'C5b além do limite, segue');
delete from privado.reenvio_limite;
select pg_temp.poe(618, 2);
select is(array[pg_temp.conferir(618, 'b', 'f0f0f0f0f0f0f0f0'), (select (cumprida_em is null)::text from privado.denuncia_urgente_condicao where codigo = 'reenvio')],
  array['segue', 'true'], 'C5c sem o limite, só o arquivo idêntico, e a condição deixa de estar cumprida');
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select pg_temp.poe(604, 4);
select is(pg_temp.conferir(604, 'b', 'f0f0f0f0f0f0f70f'), 'barrada', 'C6 a cópia com a marca dentro do limite também');
select pg_temp.poe(605, 5);
select is(pg_temp.conferir(605, 'b', '0f0f0f0f0f0f0f0f'), 'segue', 'C7 outra foto segue');

-- ── D. O pedido de revisão da barrada vai a uma pessoa ───────────────────────
select is(pg_temp.pedir_nova(603, 3), 'em_analise', 'D1 o dono pede nova análise pelo app');
select is(array[pg_temp.fila('moderacao_midia', 603), pg_temp.fila('foto_pessoa', 603)], array[0, 1], 'D2 vai à pessoa, e não de novo à comparação');
select is((select origem from privado.fotos_para_pessoa() where midia_id = pg_temp.id(603)), 'barrada', 'D3 e está na fila da equipe na hora');
select is(pg_temp.conferir(603, 'a', '0123456789abcdef'), 'segue', 'D4 na revisão, a comparação não a barra de novo');
select pg_temp.abrir(603) \g /dev/null
select is(pg_temp.decidir(603, 'aprovar'), 'aprovada', 'D5 a pessoa libera');
select is((select array[liberada::text, coalesce(codigo_id::text, '-')] from privado.foto_barrada where midia_id = pg_temp.id(603)), array['true', '-'], 'D6 sai a ligação com o código, e fica a marca');
select is(privado.publicar_foto_decidida(pg_temp.id(603)), 'publicada', 'D7 e a foto é publicada, mesmo casando com o código');
select is(pg_temp.pedir_nova(604, 4), 'em_analise', 'D8 outra barrada pede revisão');
select pg_temp.abrir(604) \g /dev/null
select is(pg_temp.decidir(604, 'recusar', 'foto_inadequada'), 'recusada', 'D9 a recusa é mantida');
select is((select count(*)::int from privado.foto_barrada where midia_id = pg_temp.id(604)), 0, 'D10 e a ligação sai na decisão');
select pg_temp.poe(606, 6);
select pg_temp.conferir(606, 'a', '0123456789abcdef') \g /dev/null
update privado.midia set estado = 'expurgada' where id = pg_temp.id(606);
select is((select count(*)::int from privado.foto_barrada where midia_id = pg_temp.id(606)), 0, 'D11 sem pedido, a ligação sai com o arquivo');
select is(privado.operacao_registrar_pedido_de_foto(pg_temp.id(6), privado.agora(), pg_temp.id(20)) ->> 'resultado', 'barrada_sem_arquivo',
  'D12 pedido ao suporte sobre a barrada já apagada não ganha a marca de reenvio');
select ok(privado.operacao_registrar_pedido_de_foto(pg_temp.id(6), privado.agora(), pg_temp.id(20)) ->> 'responda_assim'
            like 'Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo%quando quiser.', 'D12b e a resposta vem pronta, sem convite para reenviar');

-- A que chegou com nova análise já marcada (o reenvio pelo suporte, ou a própria nova análise) e é barrada também pede revisão.
select pg_temp.poe(616, 8);
update privado.midia set nova_analise_pedida_em = privado.agora() where id = pg_temp.id(616);
select pg_temp.conferir(616, 'a', '0123456789abcdef') \g /dev/null
select pg_temp.pedir_nova(616, 8) \g /dev/null
select is(array[pg_temp.foto(616), pg_temp.fila('foto_pessoa', 616)::text, (select origem from privado.fotos_para_pessoa() where midia_id = pg_temp.id(616))],
  array['em_analise', '1', 'barrada'], 'D13 o pedido de revisão dela chega à pessoa');

-- ── E. A foto nova espera a decisão sobre a anterior ─────────────────────────
select pg_temp.poe(607, 7, 'aprovada');
select pg_temp.esconder(607) \g /dev/null
select pg_temp.poe(608, 7);
create temp table m608 as select pg_temp.entra(608) as msg;
select pg_temp.conferir(608, 'c', '00ff00ff00ff00ff') \g /dev/null
select is(pg_temp.concluir(608, (select msg from m608)), 'espera', 'E1 com a anterior sem decisão, a nova espera');
select is(array[pg_temp.foto(608), pg_temp.adiada((select msg from m608))::text], array['em_analise', 'true'], 'E2 e a mensagem fica, adiada');
update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Caso sintético', decidido_em = privado.agora() where id = pg_temp.registro(607);
select privado.devolver_conteudo(pg_temp.registro(607)) \g /dev/null
select is(array[(select (vt <= clock_timestamp())::text from pgmq.q_moderacao_midia where msg_id = (select msg from m608)), pg_temp.fila('moderacao_midia', 608)::text],
  array['true', '1'], 'E3 decidido, a mesma mensagem é antecipada');
select is(pg_temp.concluir(608, (select msg from m608)), 'publicada', 'E4 e a foto segue');

-- ── F. Caso separado sem código: nada vai a terceiro, até o teto ─────────────
select pg_temp.poe(609, 9, 'aprovada');
select pg_temp.esconder(609) \g /dev/null
select pg_temp.separar(609);
select pg_temp.poe(610, 10);
select is(pg_temp.conferir(610, 'd', '1234123412341234'), 'espera', 'F1 nenhuma foto, de ninguém, vai a terceiro');
select pg_temp.agora('2027-05-01 10:31:00');
select is(pg_temp.conferir(610, 'd', '1234123412341234'), 'segue', 'F2 passados 30 minutos, o caso sem código não segura mais');
select privado.vigiar_reenvio() \g /dev/null
select ok(pg_temp.alerta('reenvio_sem_codigo'), 'F3 e a equipe é avisada');
select pg_temp.codigo(609, 'e', 'aaaa5555aaaa5555');
select is(privado.foto_presa_a_caso(pg_temp.id(610)), false, 'F4 foto comum não fica presa');
select pg_temp.poe(611, 11);
select is(pg_temp.conferir(611, 'e', '0123456789abcdef'), 'barrada', 'F5 a igual à do caso separado é barrada');
select is(array[privado.foto_presa_a_caso(pg_temp.id(611)), privado.validar_expurgo_midia_perfil(pg_temp.id(611), 'midia-perfil')], array[true, false],
  'F6 e o arquivo dela segue o caso, sem o prazo de 24 horas');

-- ── G. A decisão muda, o código muda; o caso sai, sobra o mês ────────────────
select pg_temp.poe(612, 12, 'aprovada');
select pg_temp.esconder(612) \g /dev/null
select pg_temp.codigo(612, '1', null);
select pg_temp.retirar(612);
update privado.conteudo_escondido set devolvido_em = privado.agora() where id = pg_temp.registro(612);
select is((select count(*)::int from privado.codigo_de_reenvio where exato = pg_temp.sha('1')), 0, 'G1 devolvido o conteúdo, o código sai');
set local privado.retencao = 'on';
delete from privado.conteudo_escondido where id = pg_temp.registro(601);
set local privado.retencao = 'off';
select is((select array[to_char(criado_em at time zone 'America/Sao_Paulo', 'DD HH24:MI'), (select count(*)::text from privado.codigo_do_caso k where k.codigo_id = c.id)]
             from privado.codigo_de_reenvio c where exato = pg_temp.sha('a')), array['01 00:00', '0'], 'G2 apagado o caso, sobra o código, só com o mês');
select pg_temp.poe(613, 13);
select is(pg_temp.conferir(613, 'a', '0123456789abcdef'), 'barrada', 'G3 e ele continua valendo');

-- ── H. A pessoa não aprova o que não foi conferido nem o que foi retirado depois ──
select pg_temp.poe(614, 14);
update privado.midia set nova_analise_pedida_em = privado.agora() where id = pg_temp.id(614);
select pg_temp.abrir(614) \g /dev/null
select is(pg_temp.decidir(614, 'aprovar'), 'foto_nao_conferida midia_id', 'H1 sem a conferência, a aprovação é recusada');
select is(pg_temp.conferir(614, 'f', 'cccc3333cccc3333'), 'segue', 'H2 conferida, ela segue');
select pg_temp.poe(615, 15, 'aprovada');
select pg_temp.esconder(615) \g /dev/null
select pg_temp.codigo(615, 'f', null);
select pg_temp.retirar(615);
select is(pg_temp.decidir(614, 'aprovar'), 'barrada', 'H3 retirada uma igual no meio, a aprovação vira barrada');

-- ── J. A conta excluída não tem foto publicada ───────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(21), 'profissional', 'Conta sintética zq', 'c999-21@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'),
       (pg_temp.id(22), 'contratante', 'Conta sintética zq', 'c999-22@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(121), pg_temp.id(21), 'POINT(-47.8822 -15.7852)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 999', '99999999999900', 'food_service', 'Rua Sintética 999', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(22), pg_temp.id(30), 'administrador');
select pg_temp.poe(621, 21);
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
values (pg_temp.id(622), pg_temp.id(22), pg_temp.id(30), 'estabelecimento', 'foto_perfil', 'perfil/' || pg_temp.id(622) || '.jpg', 'image/jpeg', 1000, 'em_analise', privado.agora(), privado.agora());
create temp table m621 as select pg_temp.entra(621) as msg;
create temp table m622 as select pg_temp.entra(622) as msg;
select privado.excluir_conta(pg_temp.id(21)) \g /dev/null
select privado.excluir_conta(pg_temp.id(22)) \g /dev/null
select is(array[pg_temp.concluir(621, (select msg from m621)), pg_temp.foto(621), pg_temp.fila('moderacao_midia', 621)::text],
  array['mudou', 'em_analise', '0'], 'J1 a foto de quem excluiu a conta não é publicada');
select is(array[pg_temp.concluir(622, (select msg from m622)), pg_temp.foto(622)], array['mudou', 'em_analise'], 'J2 nem a da casa que ficou sem ninguém');

-- ── K. Nenhuma saída diz que a foto foi barrada ─────────────────────────────
-- 31 pede a revisão pelo app, 32 pelo suporte; as duas recusas são mantidas.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c999-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01' from unnest(array[31, 32]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[31, 32]) n;
select pg_temp.agora('2027-06-01 10:00:00');
select pg_temp.poe(631, 31); select pg_temp.conferir(631, 'a', '0123456789abcdef') \g /dev/null
select pg_temp.poe(632, 32); select pg_temp.conferir(632, 'a', '0123456789abcdef') \g /dev/null
select pg_temp.agora('2027-06-01 11:00:00');
create temp table app_pede as select pg_temp.pedir_nova(631, 31) as estado;
select privado.operacao_registrar_pedido_de_foto(pg_temp.id(32), privado.agora(), pg_temp.id(20)) \g /dev/null
select pg_temp.abrir(631) \g /dev/null
select pg_temp.abrir(632) \g /dev/null
select is(array[pg_temp.decidir(631, 'recusar', 'texto_ou_dado_pessoal'), pg_temp.decidir(631, 'recusar', 'foto_inadequada'), pg_temp.decidir(632, 'recusar', 'foto_inadequada')],
          array['campo_invalido motivo', 'recusada', 'recusada'], 'K1 na barrada, a recusa é sempre com o mesmo motivo');
-- As quatro saídas: a lista do app, a resposta do app, a exportação e a consulta do suporte (equipe-frila.md, 3.5).
create function pg_temp.lista_do_app(n int) returns text language plpgsql as $$
declare r text; alvo uuid := pg_temp.id(n);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', alvo, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := public.minhas_midias()::text;
  reset role;
  return r;
end $$;
create function pg_temp.suporte(n int) returns text language sql as $$
  select string_agg(concat_ws(' | ', case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end, r.decisao,
                              case r.motivo when 'foto_inadequada' then 'foto inadequada para o perfil' else r.motivo end), ';')
    from privado.revisao_de_foto r
   where r.usuario_id = pg_temp.id(n) and r.decisao is not null and (r.decisao = 'recusada' or r.publicada_em is not null)
$$;
create temp table saidas as
  select n, pg_temp.lista_do_app(n) as app, privado.meus_dados(pg_temp.id(n))::text as arquivo, pg_temp.suporte(n) as suporte from unnest(array[31, 32]) n;
select is(pg_temp.suporte(31), 'nova análise no app | recusada | foto inadequada para o perfil', 'K2 quem pediu no app lê que foi no app');
select is(pg_temp.suporte(32), 'pedido ao suporte | recusada | foto inadequada para o perfil', 'K3 quem pediu ao suporte, que foi ao suporte');
select ok(not exists (select 1 from saidas where concat(app, arquivo, suporte) ~* 'barrad|retirad|conteudo_retirado'), 'K4 nem a lista do app, nem o arquivo, nem o suporte dizem');
select ok((select estado from app_pede) = 'em_analise' and (select bool_and(app ~ 'foto_inadequada') from saidas), 'K5 o app mostra o motivo de sempre, e o pedido responde como o de sempre');
select is((select count(*)::int from privado.revisao_de_foto where usuario_id in (pg_temp.id(31), pg_temp.id(32)) and barrada), 2, 'K6 a marca fica só no registro interno');

-- O arquivo de uma barrada não passa de 72 horas sem a equipe saber.
select pg_temp.poe(633, 31);
select pg_temp.conferir(633, 'a', '0123456789abcdef') \g /dev/null
-- As barradas dos casos de cima já saíram (sem arquivo no Storage, não contam).
update privado.midia set estado = 'expurgada' where motivo_codigo = 'conteudo_retirado' and id <> pg_temp.id(633);
delete from privado.alerta_emitido where codigo = 'foto_barrada_sem_apagar';
select pg_temp.agora('2027-06-04 10:00:00');
select privado.vigiar_reenvio() \g /dev/null
select is(pg_temp.alerta('foto_barrada_sem_apagar'), false, 'K7 antes das 72 horas, nada');
select pg_temp.agora('2027-06-04 12:00:00');
select privado.vigiar_reenvio() \g /dev/null
select ok(pg_temp.alerta('foto_barrada_sem_apagar'), 'K8 passadas as 72 horas com a foto ainda ali, a equipe é avisada');
-- A foto com o apagamento marcado não volta à fila.
select pg_temp.poe(634, 32);
update privado.midia set expurgo_ate = privado.agora() where id = pg_temp.id(634);
select privado.soltar_fotos_que_esperam() \g /dev/null
select is(pg_temp.fila('moderacao_midia', 634), 0, 'K9 quem espera ser apagada não volta ao provedor');

-- ── L. O pedido do código, e o que as tabelas recusam sozinhas ───────────────
select pg_temp.poe(640, 10, 'aprovada');
select pg_temp.esconder(640) \g /dev/null
select is(pg_temp.fila('codigo_de_foto', 640), 1, 'L1 com a chave ligada, esconder pede o código');
select throws_ok($$insert into privado.codigo_de_reenvio (exato) values ('curto')$$, '23514', null, 'L2 o código exato tem 64 caracteres hexadecimais');
create temp table l3 as select gen_random_uuid() as id;
insert into privado.codigo_de_reenvio (id, exato) select id, pg_temp.sha('9') from l3;
insert into privado.codigo_do_caso (escondido_id, codigo_id) select pg_temp.registro(640), id from l3;
select throws_ok(format('insert into privado.codigo_do_caso (escondido_id, codigo_id) values (%L, %L)', pg_temp.registro(607), (select id from l3)),
  '23505', null, 'L3 um código é de um caso só');
select throws_ok(format('insert into privado.foto_barrada (midia_id, codigo_id, liberada) values (%L, %L, true)', pg_temp.id(640), (select id from l3)),
  '23514', null, 'L4 a liberada não guarda a ligação com o código');
select throws_ok('insert into privado.reenvio_limite (unico, distancia) values (false, 5)', '23514', null, 'L5 um limite só');
select throws_ok('update privado.reenvio_limite set distancia = 64', '23514', null, 'L6 o limite cabe na marca');
select throws_ok($$insert into privado.reenvio_confirmacao (parte) values ('outra')$$, '23514', null, 'L7 só a foto e o texto confirmam');

-- ── M. A comparação e a foto que passou para uma pessoa ───────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c999-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01' from unnest(array[41, 42, 43, 44, 45]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[41, 42, 43, 44, 45]) n;
-- A foto m da conta n, com nova análise pedida e já aberta pela equipe.
create function pg_temp.assumida(m int, n int) returns void language plpgsql as $$
begin
  perform pg_temp.poe(m, n);
  update privado.midia set nova_analise_pedida_em = privado.agora() where id = pg_temp.id(m);
  perform pg_temp.abrir(m);
end $$;
create function pg_temp.pedido_aberto(m int) returns int language sql as
  $$ select count(*)::int from privado.revisao_de_foto r where r.midia_id = pg_temp.id(m) and r.encerrada_em is null and r.decisao is null $$;

select pg_temp.poe(741, 41, 'aprovada');
select pg_temp.assumida(742, 41);
create temp table m742 as select pg_temp.entra(742) as msg;
select is(privado.conferir_foto(pg_temp.id(742), array[pg_temp.sha('a')], '0123456789abcdef', (select msg from m742)), 'segue',
          'M1 a conferência automática não barra a foto que é da pessoa');
select is(array[pg_temp.concluir(742, (select msg from m742)), pg_temp.foto(742), pg_temp.foto(741), pg_temp.pedido_aberto(742)::text],
          array['mudou', 'em_analise', 'aprovada', '1'], 'M2 nem a conclui: a anterior segue no ar e o pedido, aberto');

-- Aprovada, e uma igual é retirada antes da publicação: quem barra é a publicação.
select pg_temp.assumida(743, 42);
select pg_temp.conferir(743, '7', '1111222233334444') \g /dev/null
select pg_temp.decidir(743, 'aprovar') \g /dev/null
select pg_temp.poe(744, 43, 'aprovada');
select pg_temp.esconder(744) \g /dev/null
select pg_temp.codigo(744, '7', null);
select pg_temp.retirar(744);
select is(pg_temp.conferir(743, '7', '1111222233334444'), 'segue', 'M3 o preparo atrasado não desfaz a decisão da pessoa');
-- A leitura da tabela vai em outra instrução: na mesma, ela veria o retrato de antes da chamada.
create temp table m743 as select privado.publicar_foto_decidida(pg_temp.id(743)) as r;
select is(array[(select r from m743), pg_temp.foto(743),
                (select (publicada_em is null and encerrada_em is not null)::text from privado.revisao_de_foto where midia_id = pg_temp.id(743))],
          array['barrada', 'recusada conteudo_retirado', 'true'], 'M4 a publicação relê o código, barra e não marca publicação');

-- No preparo, a que é igual a uma retirada é barrada: o pedido se encerra sem decisão.
select pg_temp.assumida(745, 44);
select is(array[pg_temp.conferir(745, 'a', '0123456789abcdef'), pg_temp.foto(745), pg_temp.pedido_aberto(745)::text],
          array['barrada', 'recusada conteudo_retirado', '0'], 'M5 barrada no preparo, o pedido não fica preso');

-- A publicação que espera outra decisão não vira publicada, e a foto continua da pessoa.
select pg_temp.poe(746, 45, 'aprovada');
select pg_temp.assumida(747, 45);
select pg_temp.conferir(747, '8', '5555666677778888') \g /dev/null
select pg_temp.decidir(747, 'aprovar') \g /dev/null
select pg_temp.esconder(746) \g /dev/null
create temp table m747 as select privado.publicar_foto_decidida(pg_temp.id(747)) as r;
select is(array[(select r from m747),
                (select (publicada_em is null)::text from privado.revisao_de_foto where midia_id = pg_temp.id(747)),
                privado.foto_e_da_pessoa(pg_temp.id(747))::text],
          array['espera', 'true', 'true'], 'M6 em espera, não consta publicada e segue da pessoa');

-- ── I. Desligar ──────────────────────────────────────────────────────────────
select privado.mudar_denuncia_urgente(false, 'teste sintetico') \g /dev/null
select privado.limpar_depois_de_desligar() \g /dev/null
select is((select array[(select cumprida_em is null from privado.denuncia_urgente_condicao where codigo = 'reenvio')::text, string_agg(parte, ',')] from privado.reenvio_confirmacao),
  array['true', 'texto'], 'I1 desligar esquece a confirmação da função, e a condição deixa de estar cumprida');
select privado.chave_do_reenvio() \g /dev/null
select is((select cumprida_em is not null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true, 'I2 a função roda de novo, e a chave pode voltar a ligar');

select * from finish();
rollback;
