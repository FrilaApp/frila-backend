-- 1000_reenvio_ligar_desligar.sql
--
-- Ligar, desligar e religar a comparação com foto no meio do caminho (20261225190000): em análise, com a pessoa, aprovada sem publicar,
-- barrada sem pedido, barrada com pedido e cópia de caso separado. Só dados sintéticos. A disputa entre ligar e publicar está em
-- scripts/corrida-reenvio-de-foto.sh.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1000';
select plan(59);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-05-01 10:00:00');
-- Contas 1 a 15 são de profissionais; 16 denuncia; 20 é da equipe.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c1000-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array(select generate_series(1, 60)) || 90) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(1, 60) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(90));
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
  select pg_temp.tenta(format('select privado.operacao_decidir_foto(%L, %L, %L, null, %L) ->> ''decisao''', pg_temp.id(m), decisao, motivo, pg_temp.id(90)))
$$;
create function pg_temp.abrir(m int) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_abrir_foto(%L, %L)::text', pg_temp.id(m), pg_temp.id(90))) $$;
create function pg_temp.alerta(c text) returns boolean language sql as $$ select exists (select 1 from privado.alerta_emitido where codigo = c) $$;


-- Antes de religar a função roda de novo, e é isso que volta a cumprir a condição.
create function pg_temp.ligar() returns void language sql as
  $$ select privado.chave_do_reenvio(); select privado.mudar_denuncia_urgente(true, 'teste sintetico'); $$;
create function pg_temp.desligar() returns void language sql as $$ select privado.mudar_denuncia_urgente(false, 'teste sintetico'); select privado.limpar_depois_de_desligar(); $$;
create function pg_temp.preparos(m int) returns int language sql as
  $$ select count(*)::int from pgmq.q_foto_pessoa q where q.message ->> 'midia_id' = pg_temp.id(m)::text and q.message ->> 'acao' = 'preparar' $$;
create function pg_temp.sem_preparo(m int) returns void language sql as
  $$ delete from pgmq.q_foto_pessoa where message ->> 'midia_id' = pg_temp.id(m)::text $$;
create function pg_temp.visivel(msg bigint) returns boolean language sql as
  $$ select vt <= clock_timestamp() + interval '1 second' from pgmq.q_moderacao_midia where msg_id = msg $$;
create function pg_temp.publicar(m int) returns text language sql as $$ select privado.publicar_foto_decidida(pg_temp.id(m)) $$;
create function pg_temp.marca(m int) returns text language sql as
  $$ select coalesce((select case when b.liberada then 'liberada' else 'barrada' end from privado.foto_barrada b where b.midia_id = pg_temp.id(m)), '-') $$;
create function pg_temp.origem(m int) returns text language sql as
  $$ select coalesce((select origem from privado.fotos_para_pessoa() where midia_id = pg_temp.id(m)), '-') $$;
-- A foto que espera a automática, sem mensagem lida ainda.
create function pg_temp.auto(m int, n int) returns bigint language sql as $$ select pg_temp.poe(m, n); select pg_temp.entra(m); $$;
-- A foto que já é de uma pessoa: nova análise pedida, fora da automática, aberta pela equipe.
create function pg_temp.pessoa(m int, n int) returns void language plpgsql as $$
begin
  perform pg_temp.poe(m, n);
  update privado.midia set nova_analise_pedida_em = privado.agora() - interval '8 days' where id = pg_temp.id(m);
  perform pg_temp.abrir(m);
end $$;
create function pg_temp.aprovada(m int, n int) returns void language plpgsql as $$
begin
  perform pg_temp.pessoa(m, n);
  if privado.reenvio_ligado() then perform pg_temp.conferir(m, 'c', null); end if;
  perform pg_temp.decidir(m, 'aprovar');
end $$;
-- A recusada por casar com um código: `a`, solto; `e`, o de um caso separado. Só com a chave ligada.
create function pg_temp.barrada(m int, n int, c text default 'a') returns void language plpgsql as $$
begin
  perform pg_temp.poe(m, n);
  perform pg_temp.conferir(m, c, null);
end $$;
create function pg_temp.barrada_com_pedido(m int, n int, c text default 'a') returns void language plpgsql as $$
begin
  perform pg_temp.barrada(m, n, c);
  perform pg_temp.pedir_nova(m, n);
end $$;

-- Pronto para ligar: as outras condições cumpridas, e um limite de teste.
-- As condições para ligar têm o teste 1031. Aqui interessa o que acontece com a chave ligada.
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select privado.chave_do_reenvio() \g /dev/null
select privado.confirmar_reenvio('texto') \g /dev/null
-- Valor de teste. O do servidor é outro, preenchido à mão, e fica fora do repositório.
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select is((select cumprida_em is not null from privado.denuncia_urgente_condicao where codigo = 'reenvio'), true,
  'A1 o limite gravado cumpre a condição, sem a função rodar de novo');
create temp table antes_da_chave as
  select (select xmin::text from privado.reenvio_confirmacao where parte = 'foto') as confirmacao,
         (select xmin::text from privado.denuncia_urgente_condicao where codigo = 'reenvio') as condicao;
select privado.chave_do_reenvio() \g /dev/null
select privado.chave_do_reenvio() \g /dev/null
select is(array[(select xmin::text from privado.reenvio_confirmacao where parte = 'foto'),
                (select xmin::text from privado.denuncia_urgente_condicao where codigo = 'reenvio')],
  (select array[confirmacao, condicao] from antes_da_chave), 'A2 a confirmação da função se escreve uma vez: depois, ler a chave não grava nada');

-- Um código solto e o de um caso separado, de um período ligado, com as barradas que ficaram dele.
select pg_temp.ligar();
insert into privado.codigo_de_reenvio (exato) values (pg_temp.sha('a'));
select pg_temp.poe(501, 1, 'aprovada');
select pg_temp.esconder(501) \g /dev/null
select pg_temp.separar(501);
select pg_temp.codigo(501, 'e', 'aaaa5555aaaa5555');
select pg_temp.barrada(104, 4);
select pg_temp.barrada_com_pedido(105, 5);
select pg_temp.barrada_com_pedido(106, 6, 'e');
select pg_temp.desligar();

-- ── L. LIGAR ──────────────────────────────────────────────────────────────────
-- O que entrou com a chave desligada: nada foi conferido.
create temp table m101 as select pg_temp.auto(101, 1 + 10) as msg;
select pg_temp.pessoa(102, 12);
select pg_temp.aprovada(103, 13);
select pg_temp.sem_preparo(105);
select pg_temp.sem_preparo(106);
select is(array[pg_temp.preparos(101), pg_temp.preparos(102), pg_temp.preparos(103)], array[0, 0, 0], 'L0 desligada, ninguém pede conferência');
select pg_temp.ligar();

-- L1 em análise, na automática
select is(pg_temp.preparos(101), 1, 'L1a ligar põe no preparo a que está na automática');
select is(pg_temp.concluir(101, (select msg from m101)), 'espera', 'L1b sem conferência, a conclusão não publica');
select is(pg_temp.foto(101), 'em_analise', 'L1c e a foto segue em análise');
select throws_ok(format('update privado.midia set estado = %L where id = %L', 'aprovada', pg_temp.id(101)), '55000', 'foto_sem_conferencia',
  'L1d nem pela aprovação direta, de quem leu a chave desligada');
select privado.conferir_foto(pg_temp.id(101), array[pg_temp.sha('c')], null, (select msg from m101)) \g /dev/null
select is(pg_temp.concluir(101, (select msg from m101)), 'publicada', 'L1e conferida, publica');
-- L2 com a pessoa
select is(pg_temp.preparos(102), 1, 'L2a a que está com a pessoa vai ao preparo');
select is(pg_temp.decidir(102, 'aprovar'), 'foto_nao_conferida midia_id', 'L2b antes dele, a aprovação não passa');
select pg_temp.sem_preparo(102);
select pg_temp.abrir(102) \g /dev/null
select is(pg_temp.preparos(102), 1, 'L2c se a conferência se perdeu, abrir a foto a pede de novo: a recusa não é para sempre');
select pg_temp.conferir(102, 'c', null) \g /dev/null
select is(pg_temp.decidir(102, 'aprovar'), 'aprovada', 'L2d conferida, a pessoa aprova');
select is(pg_temp.publicar(102), 'publicada', 'L2e e publica');
-- L3 aprovada sem publicar
select is(pg_temp.preparos(103), 1, 'L3a a aprovada que não foi publicada também vai ao preparo');
select pg_temp.sem_preparo(103);
select is(pg_temp.publicar(103), 'espera', 'L3b sem conferência, não publica');
select is(array[pg_temp.foto(103), pg_temp.preparos(103)::text], array['em_analise', '1'], 'L3c segue em análise, com a conferência pedida');
select pg_temp.conferir(103, 'c', null) \g /dev/null
select is(pg_temp.publicar(103), 'publicada', 'L3d conferida, publica');
-- L4 barrada sem pedido
select is(array[pg_temp.foto(104), pg_temp.marca(104), pg_temp.preparos(104)::text], array['recusada conteudo_retirado', 'barrada', '0'],
  'L4 a barrada sem pedido fica como estava');
-- L5 barrada com pedido
create temp table m105 as select pg_temp.entra(105) as msg;
select is(privado.conferir_foto(pg_temp.id(105), array[pg_temp.sha('a')], null, (select msg from m105)), 'barrada',
  'L5a a barrada com pedido não vai ao provedor');
select is(array[pg_temp.foto(105), pg_temp.fila('moderacao_midia', 105)::text, pg_temp.origem(105)], array['em_analise', '0', 'barrada'],
  'L5b a mensagem automática sai, e o pedido segue com a pessoa');
select pg_temp.abrir(105) \g /dev/null
select is(pg_temp.decidir(105, 'aprovar'), 'aprovada', 'L5c a liberação da pessoa dispensa a comparação');
select is(pg_temp.publicar(105), 'publicada', 'L5d e publica, casando com o código');
-- L6 cópia de caso separado
select is(array[pg_temp.foto(106), pg_temp.marca(106), privado.validar_expurgo_midia_perfil(pg_temp.id(106), 'midia-perfil')::text],
  array['em_analise', 'barrada', 'false'], 'L6 a cópia de caso separado segue com o pedido e o arquivo');

-- ── D. DESLIGAR ───────────────────────────────────────────────────────────────
-- 201 espera pela comparação (há outra foto da mesma pessoa sem decisão); 207 está em processamento, sem esperar nada.
select pg_temp.poe(601, 21, 'aprovada');
select pg_temp.esconder(601) \g /dev/null
create temp table m201 as select pg_temp.auto(201, 21) as msg;
select pg_temp.conferir(201, 'c', null) \g /dev/null
create temp table m207 as select pg_temp.auto(207, 27) as msg;
select pg_temp.conferir(207, 'c', null) \g /dev/null
update pgmq.q_moderacao_midia set vt = clock_timestamp() + interval '1 hour' where msg_id = (select msg from m207);
select pg_temp.pessoa(202, 22);
select pg_temp.aprovada(203, 23);
select pg_temp.barrada(204, 24);
select pg_temp.barrada_com_pedido(205, 25);
select pg_temp.barrada_com_pedido(206, 26, 'e');
select is(pg_temp.concluir(201, (select msg from m201)), 'espera', 'D0 ligada, a foto nova espera a decisão sobre a anterior');
select pg_temp.desligar();

select is(pg_temp.visivel((select msg from m201)), true, 'D1a desligar solta quem esperava');
select is(pg_temp.visivel((select msg from m207)), false, 'D1b e não reabre a mensagem de quem não esperava');
select is(pg_temp.concluir(201, (select msg from m201)), 'publicada', 'D1c a solta publica sem comparar');
select is(pg_temp.decidir(202, 'aprovar'), 'aprovada', 'D2a com a pessoa: aprova sem conferência');
select is(pg_temp.publicar(202), 'publicada', 'D2b e publica');
select is(pg_temp.publicar(203), 'publicada', 'D3 a aprovada sem publicar, publica');
select is(array[pg_temp.foto(204), pg_temp.marca(204)], array['recusada conteudo_retirado', 'barrada'], 'D4a a barrada sem pedido fica');
select is(pg_temp.pedir_nova(204, 24), 'em_analise', 'D4b o dono pede com a chave desligada');
select is(array[pg_temp.fila('moderacao_midia', 204)::text, pg_temp.fila('foto_pessoa', 204)::text, pg_temp.origem(204)], array['0', '1', 'barrada'],
  'D4c e o pedido vai à pessoa, nunca à automática');
create temp table m205 as select pg_temp.entra(205) as msg;
select is(pg_temp.concluir(205, (select msg from m205)), 'mudou', 'D5a a barrada com pedido não é concluída pela automática');
select lives_ok(format('update privado.midia set estado = %L where id = %L', 'aprovada', pg_temp.id(205)), 'D5b a aprovação direta não dá erro');
select is(array[pg_temp.foto(205), pg_temp.marca(205)], array['em_analise', 'barrada'], 'D5c e não publica: só a liberação');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(206), 'midia-perfil'), false, 'D6a a cópia de caso separado segue com o arquivo');
select pg_temp.abrir(206) \g /dev/null
select is(pg_temp.decidir(206, 'recusar', 'foto_inadequada'), 'recusada', 'D6b e a equipe decide o pedido dela');
select is(array[pg_temp.foto(206), pg_temp.marca(206), privado.validar_expurgo_midia_perfil(pg_temp.id(206), 'midia-perfil')::text],
  array['recusada conteudo_improprio', 'barrada', 'false'], 'D6c mantida a recusa, o arquivo fica pelo prazo do caso');
-- Devolver com a chave desligada não antecipa mensagem nenhuma, nem a de quem ficou marcado.
insert into privado.foto_em_espera (midia_id) values (pg_temp.id(207));
update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Caso sintético', decidido_em = privado.agora() where id = pg_temp.registro(601);
create temp table v207 as select vt from pgmq.q_moderacao_midia where msg_id = (select msg from m207);
select pg_temp.poe(602, 27, 'aprovada');
select pg_temp.esconder(602) \g /dev/null
update privado.conteudo_escondido set decisao = 'manter', decisao_motivo = 'Caso sintético', decidido_em = privado.agora() where id = pg_temp.registro(602);
select privado.devolver_conteudo(pg_temp.registro(602)) \g /dev/null
select is((select vt from pgmq.q_moderacao_midia where msg_id = (select msg from m207)), (select vt from v207), 'D7 desligada, devolver não toca a fila');
delete from privado.foto_em_espera;

-- ── R. RELIGAR ────────────────────────────────────────────────────────────────
select pg_temp.ligar();
select pg_temp.poe(308, 38);
select pg_temp.conferir(308, 'c', null) \g /dev/null
select pg_temp.barrada(304, 34);
select pg_temp.barrada_com_pedido(305, 35);
select pg_temp.barrada_com_pedido(306, 36, 'e');
select pg_temp.desligar();
create temp table m301 as select pg_temp.auto(301, 31) as msg;
select pg_temp.pessoa(302, 32);
select pg_temp.aprovada(303, 33);
select pg_temp.sem_preparo(305);
select pg_temp.sem_preparo(306);
select pg_temp.ligar();

select is(array[pg_temp.preparos(301), pg_temp.preparos(308)], array[1, 0], 'R1a religar pede conferência do que entrou desligada, e não do já conferido');
select is(pg_temp.concluir(301, (select msg from m301)), 'espera', 'R1b e a não conferida espera');
select is(pg_temp.concluir(308, pg_temp.entra(308)), 'publicada', 'R1c a conferida antes publica, comparada de novo');
select is(array[pg_temp.preparos(302)::text, pg_temp.decidir(302, 'aprovar')], array['1', 'foto_nao_conferida midia_id'], 'R2 com a pessoa: conferência pedida, e só depois a aprovação');
select pg_temp.sem_preparo(303);
select is(pg_temp.publicar(303), 'espera', 'R3a aprovada com a chave desligada e não publicada: espera a conferência');
select is(pg_temp.preparos(303), 1, 'R3b que fica pedida');
select is(array[pg_temp.foto(304), pg_temp.pedir_nova(304, 34), pg_temp.origem(304)], array['recusada conteudo_retirado', 'em_analise', 'barrada'],
  'R4 a barrada sem pedido segue barrada, e o pedido dela vai à pessoa');
select pg_temp.abrir(305) \g /dev/null
select is(pg_temp.decidir(305, 'aprovar'), 'aprovada', 'R5a barrada com pedido: a liberação vale');
select is(pg_temp.publicar(305), 'publicada', 'R5b e publica');
-- Cópia de caso separado: quem decide lê com o que ela se parece; liberada por engano da comparação, sai do caso.
update privado.midia set guardada_pelo_caso = true where id = pg_temp.id(306);
select is(pg_temp.abrir(306)::jsonb ->> 'aviso', 'parecida com conteúdo de um caso separado', 'R6a quem abre lê o aviso');
select is(pg_temp.abrir(304)::jsonb ->> 'aviso', null, 'R6b a barrada comum não tem aviso');
select is(pg_temp.decidir(306, 'aprovar'), 'aprovada', 'R6c a pessoa libera');
select is(array[pg_temp.marca(306), (select guardada_pelo_caso::text from privado.midia where id = pg_temp.id(306)), privado.foto_presa_a_caso(pg_temp.id(306))::text],
  array['liberada', 'false', 'false'], 'R6d a foto sai do caso');
select is(pg_temp.publicar(306), 'publicada', 'R6e e publica');

-- ── C. A cópia de caso separado, mantida ─────────────────────────────────────
select pg_temp.barrada_com_pedido(401, 41, 'e');
select pg_temp.abrir(401) \g /dev/null
select is(pg_temp.decidir(401, 'recusar', 'foto_inadequada'), 'recusada', 'C1 a equipe mantém a recusa');
select is((select motivo_recusa from privado.midia where id = pg_temp.id(401)), 'foto_inadequada', 'C2 a pessoa lê o motivo comum, sem o caso');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(401), 'midia-perfil'), false, 'C3 e o arquivo fica');
select is((select guardada_pelo_caso from privado.midia where id = pg_temp.id(401)), true, 'C4 marcado como guardado pelo caso');
-- O caso sai do banco: a ligação vai junto, e o arquivo é pedido para apagar.
delete from privado.conteudo_escondido where id = pg_temp.registro(501);
select privado.soltar_fotos_guardadas_pelo_caso() \g /dev/null
select is(array[privado.foto_presa_a_caso(pg_temp.id(401))::text, pg_temp.fila('expurgo_midia', 401)::text, privado.validar_expurgo_midia_perfil(pg_temp.id(401), 'midia-perfil')::text],
  array['false', '0', 'true'], 'C5 passado o caso, o arquivo pode sair');

select * from finish();
rollback;
