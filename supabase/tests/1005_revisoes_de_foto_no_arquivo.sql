-- 1005_revisoes_de_foto_no_arquivo.sql
--
-- "Exportar meus dados" traz as revisões de foto concluídas, no arquivo de quem pediu (20261225213000): pelo app e pelo suporte, na
-- casa, depois de sair dela, a coluna que sai com a foto e com a conta, e o arquivo igual com denúncia, caso aberto e foto barrada.
-- Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1004';
select plan(40);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10040000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em, true) $$;
select pg_temp.agora('2027-03-01 10:00:00+00');
-- Contas 1 a 11 são de profissionais (a 1 administra a casa 30); 2, 6 e 7 também são da casa; 20 é da equipe; 12 denuncia.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n in (1, 2, 6, 7) then 'contratante' else 'profissional' end)::public.perfil_conta,
       'Conta sintética zq', 'c1004-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array[1, 2, 3, 6, 7, 8, 9, 10, 11, 12, 20]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[3, 8, 9, 10, 11, 12]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(20));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 1004', '99999999999900', 'food_service', 'Rua Sintética 1004', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(1), pg_temp.id(30), 'administrador'), (pg_temp.id(2), pg_temp.id(30), 'operador'),
       (pg_temp.id(6), pg_temp.id(30), 'operador'), (pg_temp.id(7), pg_temp.id(30), 'operador');
update privado.configuracao_app set foto_de_perfil = true;

-- A foto m, enviada pela conta n e já recusada pela conferência.
create function pg_temp.recusada(m int, n int, casa int default null) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
  values (pg_temp.id(m), pg_temp.id(n), pg_temp.id(casa), case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil',
          'perfil/1004-' || m || '.jpg', 'image/jpeg', 1000, 'em_analise', privado.agora(), privado.agora());
  update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = privado.agora() where id = pg_temp.id(m);
$$;
-- A conta n pede a nova análise pelo app. A conferência automática desiste, e a foto fica para uma pessoa.
create function pg_temp.pede(n int, m int) returns text language plpgsql as $$
declare
  r text := 'pedido';
  v_foto uuid := pg_temp.id(m);
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.pedir_nova_analise_midia(v_foto);
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  perform pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = pg_temp.id(m)::text;
  return r;
end $$;
create function pg_temp.email(n int, casa int default null) returns text language sql as $$
  select privado.operacao_registrar_pedido_de_foto(pg_temp.id(n), privado.agora(), pg_temp.id(20), pg_temp.id(casa)) ->> 'resultado'
$$;
create function pg_temp.abre(m int) returns text language sql as
  $$ select privado.operacao_abrir_foto(pg_temp.id(m), pg_temp.id(20)) ->> 'origem' $$;
create function pg_temp.decide(m int, decisao text, motivo text default null) returns text language sql as $$
  select privado.operacao_abrir_foto(pg_temp.id(m), pg_temp.id(20));
  select privado.operacao_decidir_foto(pg_temp.id(m), decisao, motivo, 'nota interna zzz', pg_temp.id(20)) ->> 'decisao';
$$;
create function pg_temp.arquivo(n int) returns jsonb language sql as $$ select privado.meus_dados(pg_temp.id(n)) -> 'revisoes_de_foto' $$;
create function pg_temp.quem(m int) returns text language sql as
  $$ select coalesce(right(nova_analise_pedida_por::text, 2), '-') from privado.midia where id = pg_temp.id(m) $$;

-- ── A. Pelo app, na casa: a 1 enviou, a 2 pediu ──────────────────────────────
select pg_temp.recusada(601, 1, 30);
select pg_temp.agora('2027-03-02 02:00:00+00');   -- 23h de 01/03 em Brasília
select pg_temp.pede(2, 601);
select is(pg_temp.quem(601), '02', 'A1 a foto guarda quem tocou em pedir');
select is(pg_temp.arquivo(2), '[]'::jsonb, 'A2 pedido em aberto não está no arquivo');
select pg_temp.agora('2027-03-02 13:00:00+00');
select pg_temp.decide(601, 'recusar', 'texto_ou_dado_pessoal');
select is(pg_temp.arquivo(2), jsonb_build_array(jsonb_build_object('pedida_em', '2027-03-01', 'decidida_em', '2027-03-02', 'origem', 'nova análise no app',
  'foto', 'estabelecimento', 'decisao', 'recusada', 'motivo', 'texto ou dado pessoal na foto', 'publicada_em', null)),
  'A3 a recusa sai no arquivo de quem pediu, só com o dia de Brasília e sem quem decidiu nem a nota');
select is(pg_temp.arquivo(1), '[]'::jsonb, 'A4 quem enviou e não pediu não vê');
delete from public.membro_estabelecimento where usuario_id = pg_temp.id(2);
select is(jsonb_array_length(pg_temp.arquivo(2)), 1, 'A5 quem saiu da casa continua vendo o próprio pedido');

-- ── B. Pelo suporte: vale a pessoa do e-mail ─────────────────────────────────
select pg_temp.agora('2027-03-02 15:00:00+00');
select pg_temp.recusada(602, 1, 30);
select is(pg_temp.email(6, 30), 'na_fila_da_equipe', 'B1 o e-mail da 6 sobre a foto que a 1 enviou');
select is(pg_temp.quem(602), '06', 'B2 a foto guarda a pessoa do e-mail');
select pg_temp.decide(602, 'aprovar');
select is(pg_temp.arquivo(6), '[]'::jsonb, 'B3 aprovada e ainda não publicada não sai');
select privado.publicar_foto_decidida(pg_temp.id(602));
select is(pg_temp.arquivo(6), jsonb_build_array(jsonb_build_object('pedida_em', '2027-03-02', 'decidida_em', '2027-03-02', 'origem', 'pedido ao suporte',
  'foto', 'estabelecimento', 'decisao', 'aprovada', 'motivo', null, 'publicada_em', '2027-03-02')), 'B4 publicada, sai, com o dia da publicação');
select is(pg_temp.arquivo(1), '[]'::jsonb, 'B5 e não vai a quem enviou');

-- ── C. A coluna sai com a foto ───────────────────────────────────────────────
select pg_temp.recusada(603, 3);
select pg_temp.pede(3, 603);
update privado.midia set estado = 'removida' where id = pg_temp.id(603);
select is(array[pg_temp.quem(603), pg_temp.arquivo(3)::text], array['-', '[]'], 'C1 removida a foto, sai quem pediu, e o pedido sem decisão não aparece');
select pg_temp.agora('2027-03-02 17:00:00+00');
select pg_temp.recusada(604, 1, 30);
select pg_temp.pede(7, 604);
select pg_temp.decide(604, 'recusar', 'nao_e_pessoa_ou_servico');
update privado.midia set estado = 'expurgada' where id = pg_temp.id(604);
select is(pg_temp.quem(604), '-', 'C2 apagado o arquivo, também');
select is(pg_temp.arquivo(7) -> 0 ->> 'motivo', 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele',
  'C3 e o registro continua no arquivo de quem pediu, com a frase da foto de estabelecimento');
select pg_temp.recusada(606, 12);
select pg_temp.pede(12, 606);
select pg_temp.decide(606, 'recusar', 'nao_e_pessoa_ou_servico');
select is(pg_temp.arquivo(12) -> 0 ->> 'motivo', 'a foto não mostra uma pessoa nem um serviço', 'C4 na foto de perfil, a frase é a da pessoa');

-- ── D. A conta de quem pediu é excluída com o pedido aberto ──────────────────
select pg_temp.agora('2027-03-02 18:00:00+00');
select pg_temp.recusada(605, 1, 30);
select pg_temp.pede(7, 605);
create temp table antes_da_exclusao as select pg_temp.arquivo(1) as a1;
select privado.excluir_conta(pg_temp.id(7)) \g /dev/null
select is(pg_temp.quem(605), '-', 'D1 excluída a conta, a foto deixa de dizer quem pediu');
select is((select estado from privado.midia where id = pg_temp.id(605)), 'em_analise', 'D2 na casa que continua, o pedido segue');
select is(pg_temp.decide(605, 'recusar', 'foto_inadequada'), 'recusada', 'D3 até a decisão');
select is((select array[coalesce(usuario_id::text, '-'), estabelecimento_id::text, decisao] from privado.revisao_de_foto where midia_id = pg_temp.id(605)),
  array['-', pg_temp.id(30)::text, 'recusada'], 'D4 o registro fica, sem pessoa');
select ok(pg_temp.arquivo(1) = (select a1 from antes_da_exclusao) and jsonb_array_length(pg_temp.arquivo(2)) = 1 and jsonb_array_length(pg_temp.arquivo(6)) = 1,
  'D5 e não entra no arquivo de ninguém');
select throws_ok(format('insert into privado.revisao_de_foto (origem, pedida_em) values (''suporte'', now())'), '23514', null,
  'D6 sem pessoa e sem casa não se registra');

-- ── E. O mesmo arquivo com denúncia, com caso aberto e com foto barrada ──────
-- 8 é a comum, 9 tem a foto denunciada depois, 10 tem a foto barrada. As três pedem e são recusadas na mesma hora.
select pg_temp.agora('2027-04-01 10:00:00+00');
select pg_temp.recusada(708, 8), pg_temp.recusada(709, 9), pg_temp.recusada(710, 10);
insert into privado.foto_barrada (midia_id) values (pg_temp.id(710));
select pg_temp.pede(8, 708), pg_temp.pede(9, 709), pg_temp.pede(10, 710);
select pg_temp.decide(708, 'recusar', 'foto_inadequada'), pg_temp.decide(709, 'recusar', 'foto_inadequada'), pg_temp.decide(710, 'recusar', 'foto_inadequada');
create temp table comum as select pg_temp.arquivo(8) as a;
select is(pg_temp.arquivo(10), (select a from comum), 'E1 o da foto barrada é igual ao comum');
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, midia_id) values ('denuncia', pg_temp.id(12), pg_temp.id(9), 'violencia_mulher', pg_temp.id(709));
select is(pg_temp.arquivo(9), (select a from comum), 'E2 e o da foto denunciada depois também');
select ok((select jsonb_array_length(a) = 1 and a::text !~* 'barrad|den[uú]nci|retirad|caso|conteudo|nota interna|10040000' from comum),
  'E3 nada diz o resto, nem quem decidiu');
select set_eq($$select jsonb_object_keys((select a -> 0 from comum))$$,
  array['pedida_em', 'decidida_em', 'origem', 'foto', 'decisao', 'motivo', 'publicada_em'], 'E4 os campos do contrato, e nenhum outro');
-- Aprovada, com o caso aberto antes de publicar: a aprovação se desfaz, e o arquivo é o de quem ainda espera.
select pg_temp.recusada(711, 11);
select pg_temp.pede(11, 711);
select pg_temp.decide(711, 'aprovar');
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, midia_id) values ('denuncia', pg_temp.id(12), pg_temp.id(11), 'violencia_mulher', pg_temp.id(711));
select is(array[privado.publicar_foto_decidida(pg_temp.id(711)), pg_temp.arquivo(11)::text], array['caso', '[]'], 'E5 com caso aberto, nada sai');

-- ── G. O e-mail sobre um pedido já aberto ────────────────────────────────────
-- Na casa: a 6 pede pelo app, e o e-mail chega dela, de outra pessoa (a 1) ou quando já não há pessoa.
create function pg_temp.do_registro(m int) returns text language sql as $$
  select coalesce(right(usuario_id::text, 2), '-') || ' ' || origem from privado.revisao_de_foto where midia_id = pg_temp.id(m)
$$;
create function pg_temp.entao(r text, m int) returns text language sql as $$ select r || ' | ' || pg_temp.do_registro(m) || ' | ' || pg_temp.quem(m) $$;
create temp table g (k text primary key, r text);
create function pg_temp.prepara(m int, quando text, quem int, abrir boolean default true) returns void language plpgsql as $$
begin
  perform pg_temp.agora(quando);
  perform pg_temp.recusada(m, 1, 30);
  perform pg_temp.pede(quem, m);
  if abrir then perform pg_temp.abre(m); end if;
end $$;
select pg_temp.prepara(801, '2027-05-01 10:00:00+00', 6);
insert into g values ('mesma', pg_temp.email(6, 30));
select is(pg_temp.entao((select r from g where k = 'mesma'), 801), 'na_fila_da_equipe | 06 suporte | 06', 'G1 da mesma pessoa, vira pedido ao suporte');
select pg_temp.decide(801, 'recusar', 'foto_inadequada');
select pg_temp.prepara(802, '2027-05-02 10:00:00+00', 6);
insert into g values ('outra', pg_temp.email(1, 30));
select is(pg_temp.entao((select r from g where k = 'outra'), 802), 'pedido_ja_aberto | 06 nova_analise | 06', 'G2 de outra pessoa da casa, o pedido não muda de mão');
create temp table antes_g as select jsonb_array_length(pg_temp.arquivo(1)) as um, jsonb_array_length(pg_temp.arquivo(6)) as seis;
select pg_temp.decide(802, 'recusar', 'foto_inadequada');
select is(array[jsonb_array_length(pg_temp.arquivo(6)) - (select seis from antes_g), jsonb_array_length(pg_temp.arquivo(1)) - (select um from antes_g)],
  array[1, 0], 'G3 e a decisão sai no arquivo de quem pediu primeiro');
-- A conferência automática ainda não desistiu: não há registro, e o e-mail de outra pessoa não o cria no nome dela.
select pg_temp.agora('2027-05-03 10:00:00+00');
select pg_temp.recusada(803, 1, 30);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(6), 'role', 'authenticated')::text, true) \g /dev/null
select public.pedir_nova_analise_midia(pg_temp.id(803)) \g /dev/null
select set_config('request.jwt.claims', '{}', true) \g /dev/null
insert into g values ('outra_sem_registro', pg_temp.email(1, 30));
select is(pg_temp.entao((select r from g where k = 'outra_sem_registro'), 803), 'pedido_ja_aberto | 06 nova_analise | 06', 'G4 sem registro ainda, ele nasce no nome de quem pediu');
select is((select count(*)::int from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = pg_temp.id(803)::text), 0, 'G5 e a foto vai à pessoa');
select is(pg_temp.email(6, 30), 'na_fila_da_equipe', 'G6 depois, o e-mail de quem pediu é dele');
select is(pg_temp.do_registro(803), '06 suporte', 'G7 e o registro vira pedido ao suporte');
select pg_temp.decide(803, 'recusar', 'foto_inadequada');
-- Sem pessoa: quem pediu excluiu a conta, com o registro já criado.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(13), 'contratante', 'Conta sintética zq', 'c1004-13@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(13), pg_temp.id(30), 'operador');
select pg_temp.prepara(804, '2027-05-04 10:00:00+00', 13);
select privado.excluir_conta(pg_temp.id(13)) \g /dev/null
insert into g values ('sem_pessoa', pg_temp.email(1, 30));
select is(pg_temp.entao((select r from g where k = 'sem_pessoa'), 804), 'na_fila_da_equipe | 01 suporte | 01', 'G8 sem pessoa, o e-mail assume o pedido');
select pg_temp.decide(804, 'recusar', 'foto_inadequada');

-- ── H. O e-mail registrado depois da decisão ─────────────────────────────────
create function pg_temp.atrasado(m int, decisao text, motivo text) returns text language plpgsql as $$
declare chegou timestamptz := privado.agora() + interval '1 hour';
begin
  perform pg_temp.pede(6, m);
  perform pg_temp.agora((chegou + interval '1 hour')::text);
  perform pg_temp.decide(m, decisao, motivo);
  if decisao = 'aprovar' then perform privado.publicar_foto_decidida(pg_temp.id(m)); end if;
  perform pg_temp.agora((chegou + interval '2 hours')::text);
  return pg_temp.tenta(format('select privado.operacao_registrar_pedido_de_foto(%L, %L, %L, %L) ->> ''resultado''', pg_temp.id(6), chegou, pg_temp.id(20), pg_temp.id(30)));
end $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
select pg_temp.agora('2027-06-01 10:00:00+00');
select pg_temp.recusada(805, 1, 30);
select is(pg_temp.atrasado(805, 'recusar', 'foto_inadequada'), 'ja_decidida_por_pessoa midia_id', 'H1 chegou antes da decisão: recusada por uma pessoa');
select pg_temp.agora('2027-06-03 10:00:00+00');
select pg_temp.recusada(806, 1, 30);
select is(pg_temp.atrasado(806, 'aprovar', null), 'ja_decidida_por_pessoa midia_id', 'H2 e aprovada');
select pg_temp.agora('2027-06-10 10:00:00+00');
select is(pg_temp.tenta(format('select privado.operacao_registrar_pedido_de_foto(%L, privado.agora(), %L, %L) ->> ''resultado''', pg_temp.id(6), pg_temp.id(20), pg_temp.id(30))),
  'sem_recusa_no_prazo chegou_em', 'H3 sem recusa nas 24 horas, continua como antes');

-- ── I. Sem saber quem pediu ──────────────────────────────────────────────────
-- A foto marcada como em nova análise sem passar pelo pedido: é o estado de um pedido de antes de a foto guardar quem pede.
create function pg_temp.sem_autor(m int, n int, casa int default null) returns void language sql as $$
  select pg_temp.recusada(m, n, casa);
  update privado.midia set estado = 'em_analise', motivo_recusa = null, nova_analise_pedida_em = privado.agora() where id = pg_temp.id(m);
$$;
select pg_temp.agora('2027-07-01 10:00:00+00');
create temp table antes_i as select jsonb_array_length(pg_temp.arquivo(1)) as um;
select pg_temp.sem_autor(901, 1, 30);
select pg_temp.decide(901, 'recusar', 'foto_inadequada');
select is((select coalesce(usuario_id::text, '-') from privado.revisao_de_foto where midia_id = pg_temp.id(901)), '-', 'I1 na casa fica sem pessoa, e não com quem enviou');
select is(jsonb_array_length(pg_temp.arquivo(1)), (select um from antes_i), 'I2 e não sai no arquivo de ninguém');
select pg_temp.sem_autor(902, 3);
select pg_temp.decide(902, 'recusar', 'foto_inadequada');
select is(jsonb_array_length(pg_temp.arquivo(3)), 1, 'I3 no perfil é do dono, o único que podia pedir');

-- ── F. Permissões ────────────────────────────────────────────────────────────
select ok(not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['privado.revisoes_de_foto_do_arquivo(uuid)',
  'privado.soltar_quem_pediu()']) f where has_function_privilege(r, f, 'execute')), 'F1 só a exportação chama');

select * from finish();
rollback;
