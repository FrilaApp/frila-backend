-- Marca e correção do conteúdo classificado (20261225424000). A regra está no roteiro interno da equipe.
-- Ids `1073nnnn`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1073';
select plan(141);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1073' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare v_msg text; v_det text; v_r text;
begin
  execute sql into v_r;
  return coalesce(v_r, 'ok');
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  v_det := v_msg::json ->> 'details';
  return concat_ws(' ', v_msg::json ->> 'code', v_det);
end $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1073.invalid', now(), now(), false, false
  from unnest(array[3, 6, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta Sintética ' || chr(64 + n), 'p' || n || '@t1073.invalid',
       '+5561999073' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 6, 12, 13, 14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 6]) n;
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)', null from unnest(array[12, 13, 14, 15, 16, 17, 18, 19, 22, 23, 24, 25, 26, 27, 28, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62]) n;

create function pg_temp.retirada(n int, alvo int, classe text) returns void language sql as $$
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, classificacao, classificada_por, email_decisao_em)
  values (pg_temp.id(n), 'texto_perfil', pg_temp.id(100 + alvo), '{"apresentacao": "Texto sintético retirado"}', privado.agora(),
    'retirar', 'ofensa', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), classe, pg_temp.id(3), privado.agora()) $$;
create function pg_temp.caso(n int, retirada int, alvo int, separado boolean default true) returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(21), pg_temp.id(alvo), 'assedio', 'app', privado.agora(), 'Encerrada no teste');
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
  values (pg_temp.id(n), 'texto_perfil', pg_temp.id(retirada), privado.agora(), case when separado then privado.agora() end) $$;
-- Uma foto retirada pela decisão comum, com o caso separado.
create function pg_temp.foto(n int, caso int, alvo int) returns void language plpgsql as $$
begin
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
  values (pg_temp.id(n), pg_temp.id(alvo), 'profissional', 'foto_perfil', 'perfil/1073-' || n || '.jpg', 'image/jpeg', 1000, 'aprovada', privado.agora());
  update privado.midia set estado = 'ocultada' where id = pg_temp.id(n);
  update privado.midia set estado = 'recusada' where id = pg_temp.id(n);
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato, resolvido_em, resultado)
  values (pg_temp.id(caso), 'denuncia', pg_temp.id(21), pg_temp.id(alvo), pg_temp.id(n), 'outro', 'Relato sintético', privado.agora(), 'Encerrada no teste');
  insert into privado.denuncia_detalhe (ocorrencia_id, separada_em, email_decisao_em) values (pg_temp.id(caso), privado.agora(), privado.agora());
end $$;
create function pg_temp.retirada_de_foto(n int, midia int, dono int) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
  values (pg_temp.id(midia), pg_temp.id(dono), 'profissional', 'foto_perfil', 'perfil/1073-' || midia || '.jpg', 'image/jpeg', 1000, 'aprovada', privado.agora());
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, classificacao, classificada_por)
  values (pg_temp.id(n), 'foto_perfil', pg_temp.id(midia), '{}', privado.agora(), 'retirar', 'ofensa', 'Motivo sintético da decisão',
    privado.agora(), pg_temp.id(3), 'crianca', pg_temp.id(3)) $$;
create function pg_temp.marca(caso int, qual text, aviso text default null) returns text language sql as $$
  select pg_temp.tenta(format('select ''ok'' from privado.operacao_marcar_menor(%L, %L, %L, %L, %L)', pg_temp.id(caso), qual,
                              'Marca sintética do teste', pg_temp.id(3), aviso)) $$;
create function pg_temp.corrige(n int, regra text, quem int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_corrigir_classificacao(%L, %L, %L, %L)::text', pg_temp.id(n), regra,
                              'Correção sintética do teste', pg_temp.id(quem))) $$;
create function pg_temp.classe(n int) returns text language sql as
  $$ select classificacao from privado.conteudo_escondido where id = pg_temp.id(n) $$;
create function pg_temp.na_fila(n int) returns int language sql as
  $$ select count(*)::int from pgmq.q_email where message ->> 'escondido_id' = pg_temp.id(n)::text $$;

-- ── A. Conteúdo que já saiu ──────────────────────────────────────────────────
select pg_temp.retirada(201, 12, 'crianca');
select pg_temp.caso(301, 201, 12);
create temp table antes as select decidido_em, pg_temp.na_fila(201) as fila from privado.conteudo_escondido where id = pg_temp.id(201);
select is(pg_temp.marca(301, 'nao_menor'), 'conteudo_ja_decidido', 'A1');
select pg_temp.agora('2027-01-12 12:00:00');
select is(pg_temp.marca(301, 'sem_indicio', 'dados'), 'ok', 'A2');
select is((select decidido_em from privado.conteudo_escondido where id = pg_temp.id(201)), (select decidido_em from antes), 'A3');
select is(pg_temp.na_fila(201), (select fila from antes), 'A4');
select is((select solta_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(201)), true, 'A5');

-- ── B. A foto retirada pela decisão comum ────────────────────────────────────
select pg_temp.foto(81, 302, 13);
select is(pg_temp.marca(302, 'sem_indicio', 'foto'), 'ok', 'B1');
select is((select classificacao from privado.decisao_da_foto where midia_id = pg_temp.id(81) and situacao = 'retirado'), 'crianca', 'B2');

-- ── C. Liberar ───────────────────────────────────────────────────────────────
select pg_temp.foto(82, 303, 14);
select pg_temp.marca(303, 'nao_menor') \g /dev/null
select is(pg_temp.tenta(format('select ''ok'' from privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(303), 'Liberado no teste',
                               pg_temp.id(3), 'crianca')), 'marca_nao_menor regra', 'C1');
select is(pg_temp.tenta(format('select ''ok'' from privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(303), 'Liberado no teste',
                               pg_temp.id(3), 'contato')), 'ok', 'C2');

-- ── D. A correção pede outra pessoa ──────────────────────────────────────────
set local frila.troca_de_classificacao = '';
select pg_temp.retirada(204, 15, 'crianca');
select is(pg_temp.corrige(204, 'contato', 3), 'false', 'D1');
select is(pg_temp.classe(204), 'crianca', 'D2');
select is(pg_temp.corrige(204, 'contato', 3), 'false', 'D3');
select is(pg_temp.corrige(204, 'contato', 6), 'true', 'D4');
select is(pg_temp.classe(204), 'contato', 'D5');
select is((select solta_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(204)), true, 'D6');

select pg_temp.retirada(205, 16, 'crianca');
select pg_temp.caso(305, 205, 16, false);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(305), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(pg_temp.corrige(205, 'contato', 3), 'caso_com_indicio retirada', 'E1');

-- Quem propôs passa a ter relação: a confirmação não vale.
select pg_temp.retirada(206, 17, 'crianca');
select pg_temp.caso(306, 206, 17, false);
select pg_temp.corrige(206, 'contato', 3) \g /dev/null
savepoint relacao;
insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.id(306), pg_temp.id(3), 'conheco');
select is(pg_temp.corrige(206, 'contato', 6), 'sem_permissao operador_id', 'E2');
rollback to savepoint relacao;

-- ── F. Nenhuma regra violada ─────────────────────────────────────────────────
select pg_temp.retirada(207, 18, 'contato');
select is(pg_temp.corrige(207, 'nenhuma', 3), 'campo_invalido regra', 'F1');
select pg_temp.retirada(208, 19, 'crianca');
select pg_temp.caso(308, 208, 19, false);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(308), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select pg_temp.corrige(208, 'nenhuma', 3) \g /dev/null
select is(pg_temp.corrige(208, 'nenhuma', 6), 'true', 'F2');
select is(pg_temp.classe(208), 'pendente', 'F3');
select is((select marca from privado.guarda_menor where ocorrencia_id = pg_temp.id(308)), 'nao_menor', 'F4');
select privado.operacao_marcar_contestacao(pg_temp.id(308), 'em_analise', 'contestação sintética recebida', pg_temp.id(3)) \g /dev/null
select is((privado.operacao_devolver_conteudo(pg_temp.id(308), 'As regras permitem este conteúdo', pg_temp.id(6)) ->> 'voltou'), 'tudo', 'F5: o devolver segue daqui');

-- ── H. Sem conteúdo escondido ────────────────────────────────────────────────
create function pg_temp.solto(n int, alvo int) returns void language sql as $$
  insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, relato)
  values (pg_temp.id(n), 'denuncia', pg_temp.id(21), pg_temp.id(alvo), 'outro', 'app', 'Relato sintético');
  insert into privado.denuncia_detalhe (ocorrencia_id, separada_em, email_decisao_em) values (pg_temp.id(n), privado.agora(), privado.agora()) $$;
select pg_temp.solto(320, 19);
select is(pg_temp.marca(320, 'sem_indicio', 'foto'), 'campo_invalido aviso', 'H1');
select is(pg_temp.marca(320, 'sem_indicio', 'dados'), 'ok', 'H2');
select is(pg_temp.tenta(format('select ''ok'' from privado.operacao_decidir_aviso_menor(%L, %L, %L, %L)', pg_temp.id(320), 'nao_comunicar',
                               'Sem comunicar no teste', pg_temp.id(3))), 'ok', 'H3');
select is((select separada_em from privado.denuncia_detalhe where ocorrencia_id = pg_temp.id(320)), null, 'H4');
select is((select count(*)::int from pgmq.q_email where message ->> 'tipo' = 'decisao_conteudo' and message ->> 'escondido_id' is null), 0, 'H5');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(31), 'authenticated', 'authenticated', 'casa@t1073.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(31), 'contratante', 'Conta Sintética', 'casa@t1073.invalid', '+5561999073090', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(41), 'Casa Sintética', '99999999999900', 'food_service', 'Rua Sintética 1073', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(31), pg_temp.id(41), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
values (pg_temp.id(401), pg_temp.id(41), (select id from public.funcao where nome = 'garçom'), privado.agora() + interval '2 days',
  privado.agora() + interval '2 days 4 hours', 'Rua Sintética 1073', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
  'Recebe', 'Traje', 'Observação', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(31), privado.agora());
select privado.operacao_moderar_texto(pg_temp.id(401), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) \g /dev/null
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato, origem)
values (pg_temp.id(322), 'denuncia', pg_temp.id(21), pg_temp.id(41), 'outro', 'Relato sintético', 'app');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, separada_em, email_decisao_em) values (pg_temp.id(322), 'texto_vaga', pg_temp.id(401), privado.agora(), privado.agora());
select is(pg_temp.marca(322, 'sem_indicio', 'dados'), 'ok', 'H6');
select is((select r.regra from privado.regra_da_decisao r join privado.texto_da_vaga_ocultado x on x.ocorrencia_id = r.ocorrencia_id
            where x.vaga_id = pg_temp.id(401)), 'crianca', 'H7');

-- ── I. O caso da foto sem ligação ────────────────────────────────────────────
select pg_temp.retirada_de_foto(220, 83, 13);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato, resolvido_em, resultado, criada_em)
values (pg_temp.id(321), 'denuncia', pg_temp.id(21), pg_temp.id(13), pg_temp.id(83), 'outro', 'Relato sintético', privado.agora(),
        'Encerrada no teste', privado.agora() - interval '1 day');
insert into privado.denuncia_detalhe (ocorrencia_id, email_decisao_em) values (pg_temp.id(321), privado.agora());
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(321), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(pg_temp.corrige(220, 'contato', 3), 'caso_com_indicio retirada', 'I1');

-- ── J. O aviso depois da guarda, sem confirmação ─────────────────────────────
select pg_temp.retirada(209, 14, 'crianca');
select pg_temp.corrige(209, 'contato', 3) \g /dev/null
select is(pg_temp.corrige(209, 'contato', 6), 'true', 'J1');
select privado.vigiar_guarda_do_classificado() \g /dev/null
select is((select count(*)::int from privado.aviso_pedido k join privado.guarda_do_classificado g on k.pendencia = 'guarda:' || g.soltura
            where g.alvo = pg_temp.id(209)), 1, 'J2');
create function pg_temp.na_lista() returns int language sql as $$
  select count(*)::int from privado.operacao_listar_avisos_sem_confirmacao(pg_temp.id(6)) where protocolo = pg_temp.id(209) $$;
select pg_temp.agora('2027-01-14 13:00:00');
select is(pg_temp.na_lista(), 1, 'J3');
create function pg_temp.a_mao() returns text language sql as $$
  select pg_temp.tenta(format('select ''ok'' from privado.operacao_confirmar_aviso_a_mao(%L, %L, %L)', pg_temp.id(209),
                              'Conferido no teste', pg_temp.id(6))) $$;
select is(pg_temp.a_mao(), 'ainda_no_prazo', 'J4');
select pg_temp.agora('2027-01-21 13:00:00');
select is(pg_temp.a_mao(), 'ok', 'J5');
select is((select aviso_confirmado_em is not null from privado.guarda_do_classificado where alvo = pg_temp.id(209)), true, 'J6');
select is(pg_temp.na_lista(), 0, 'J7');
select is(pg_temp.a_mao(), 'ja_confirmado', 'J8');

-- ── K. Dois avisos do mesmo conteúdo ─────────────────────────────────────────
create function pg_temp.decide(caso int, qual text default 'nao_comunicar', quem int default 3) returns text language sql as $$
  select pg_temp.tenta(format(
    'select case when r ? ''esperando_outro_caso'' then ''esperando'' else coalesce(r ->> ''aviso'', r ->> ''marca'') end
       from privado.operacao_decidir_aviso_menor(%L, %L, %L, %L) r',
    pg_temp.id(caso), qual, 'Decisão sintética do teste', pg_temp.id(quem))) $$;
create function pg_temp.separados(casos int[]) returns int language sql as $$
  select count(*)::int from privado.denuncia_detalhe d join unnest(casos) n on d.ocorrencia_id = pg_temp.id(n)
   where d.separada_em is not null $$;
-- Quantos e-mails saíram: um por caso e um do conteúdo, nunca repetidos.
create function pg_temp.enviados(casos int[], conteudo int) returns text language sql as $$
  select (select string_agg(total::text, ',' order by n) from (
            select n, (select count(*) from pgmq.q_email where message ->> 'tipo' = 'decisao_denuncia'
                        and message ->> 'ocorrencia_id' = pg_temp.id(n)::text) as total from unnest(casos) n) x)
      || ' e ' || (select count(*) from pgmq.q_email where message ->> 'tipo' = 'decisao_conteudo'
                    and message ->> 'escondido_id' = pg_temp.id(conteudo)::text) $$;
create function pg_temp.par(retirada int, alvo int, um int, outro int) returns void language sql as $$
  select pg_temp.retirada(retirada, alvo, 'crianca');
  select pg_temp.caso(um, retirada, alvo);
  select pg_temp.caso(outro, retirada, alvo);
  select pg_temp.marca(um, 'sem_indicio', 'dados');
  select pg_temp.marca(outro, 'sem_indicio', 'dados') $$;

select pg_temp.par(230, 22, 330, 331) \g /dev/null
select is(pg_temp.decide(330), 'esperando', 'K1');
select is(pg_temp.separados(array[330, 331]) || ' ' || pg_temp.enviados(array[330, 331], 230), '2 0,0 e 0', 'K2: nada solto');
select is(pg_temp.decide(330), 'sem_aviso_esperando', 'K3');
select is(pg_temp.decide(331), 'solto', 'K4');
select is(pg_temp.separados(array[330, 331]) || ' ' || pg_temp.enviados(array[330, 331], 230), '0 1,1 e 1', 'K5');

select pg_temp.par(231, 23, 332, 333) \g /dev/null
select is(pg_temp.decide(333), 'esperando', 'K6: na outra ordem');
select is(pg_temp.decide(332), 'solto', 'K7');
select is(pg_temp.separados(array[332, 333]) || ' ' || pg_temp.enviados(array[332, 333], 231), '0 1,1 e 1', 'K8');

select pg_temp.par(232, 24, 334, 335) \g /dev/null
select pg_temp.decide(334) \g /dev/null
select is(pg_temp.decide(335, 'comunicar'), 'indicio', 'K9');
select is(pg_temp.separados(array[334, 335]) || ' ' || pg_temp.enviados(array[334, 335], 232), '2 0,0 e 0', 'K10');

-- ── L. Baixar "há indício" do que já foi decidido ────────────────────────────
create function pg_temp.baixa(caso int, qual text, quem int, aviso text default null) returns text language sql as $$
  select pg_temp.tenta(format(
    'select case when r ? ''falta_outra_pessoa'' then ''falta'' else ''feito'' end
       from privado.operacao_marcar_menor(%L, %L, %L, %L, %L) r',
    pg_temp.id(caso), qual, 'Marca sintética do teste', pg_temp.id(quem), aviso)) $$;
create function pg_temp.indicio(caso int) returns void language sql as $$
  insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (pg_temp.id(caso), 'indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste') $$;
create function pg_temp.marcado(caso int) returns text language sql as
  $$ select marca from privado.guarda_menor where ocorrencia_id = pg_temp.id(caso) $$;

select pg_temp.retirada(240, 25, 'contato');
select pg_temp.caso(340, 240, 25);
select pg_temp.indicio(340);
select is(pg_temp.baixa(340, 'nao_menor', 3), 'falta', 'L1');
select is(pg_temp.baixa(340, 'nao_menor', 3), 'falta', 'L2: a mesma pessoa de novo');
select is(pg_temp.marcado(340), 'indicio', 'L3');
select is(pg_temp.baixa(340, 'nao_menor', 6), 'feito', 'L4');
select is(pg_temp.marcado(340), 'nao_menor', 'L5');

select pg_temp.retirada(241, 26, 'crianca');
select pg_temp.caso(341, 241, 26);
select pg_temp.indicio(341);
select is(pg_temp.baixa(341, 'nao_menor', 3), 'conteudo_ja_decidido', 'L6');
select is(pg_temp.baixa(341, 'sem_indicio', 3, 'dados'), 'falta', 'L7');
select is(pg_temp.baixa(341, 'sem_indicio', 6, 'trabalho'), 'falta', 'L8: outro motivo é outra proposta');
select is(pg_temp.decide(341, 'nao_comunicar', 3), 'sem_aviso_esperando', 'L9');
select is(pg_temp.baixa(341, 'sem_indicio', 3, 'trabalho'), 'feito', 'L10');
select is(pg_temp.marcado(341), 'sem_indicio', 'L11');

-- ── M. Relação com qualquer caso do conteúdo ─────────────────────────────────
-- A denúncia da foto, sem ligação gravada com a retirada.
select pg_temp.retirada_de_foto(250, 85, 27);
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato, resolvido_em, resultado, criada_em)
values (pg_temp.id(350), 'denuncia', pg_temp.id(21), pg_temp.id(27), pg_temp.id(85), 'outro', 'Relato sintético', privado.agora(),
        'Encerrada no teste', privado.agora() - interval '1 day');
insert into privado.denuncia_detalhe (ocorrencia_id, email_decisao_em) values (pg_temp.id(350), privado.agora());
create function pg_temp.conhece(quem int, caso int) returns void language sql as $$
  insert into privado.equipe_passagem (ocorrencia_id, usuario_id, por_que) values (pg_temp.id(caso), pg_temp.id(quem), 'conheco') $$;
savepoint relacao_na_proposta;
select pg_temp.conhece(3, 350);
select is(pg_temp.corrige(250, 'contato', 3), 'sem_permissao operador_id', 'M1');
rollback to savepoint relacao_na_proposta;
select pg_temp.corrige(250, 'contato', 3) \g /dev/null
savepoint relacao_na_confirmacao;
select pg_temp.conhece(6, 350);
select is(pg_temp.corrige(250, 'contato', 6), 'sem_permissao operador_id', 'M2');
rollback to savepoint relacao_na_confirmacao;
select is(pg_temp.corrige(250, 'contato', 6), 'true', 'M3');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte'
            and motivo like '%item ' || pg_temp.id(250) || '. %Denúncias do conteúdo sem marca: 1.'), 1, 'M4');

-- ── N. A saída quando o conteúdo já saiu como de criança ou adolescente ──────
create function pg_temp.classifica(n uuid, regra text, quem int) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_corrigir_classificacao(%L, %L, %L, %L)::text', n, regra,
                              'Correção sintética do teste', pg_temp.id(quem))) $$;
create function pg_temp.libera(caso int, regra text) returns text language sql as $$
  select pg_temp.tenta(format('select ''ok'' from privado.operacao_liberar_com_regra(%L, %L, %L, %L)', pg_temp.id(caso),
                              'Liberado no teste', pg_temp.id(3), regra)) $$;
-- A foto que saiu pela decisão comum.
select pg_temp.foto(86, 370, 28);
create temp table da_foto as select retirada_id as id from privado.decisao_da_foto where midia_id = pg_temp.id(86) and situacao = 'retirado';
set local frila.troca_de_classificacao = 'correcao';
select privado.gravar_classificacao((select id from da_foto), 'crianca', pg_temp.id(3)) \g /dev/null
set local frila.troca_de_classificacao = '';
select is(pg_temp.marca(370, 'nao_menor'), 'conteudo_ja_decidido', 'N1');
select is(pg_temp.classifica((select id from da_foto), 'contato', 3), 'false', 'N2');
select is(pg_temp.classifica((select id from da_foto), 'contato', 6), 'true', 'N3');
select is(pg_temp.marca(370, 'nao_menor'), 'ok', 'N4');
select is(pg_temp.libera(370, 'contato'), 'ok', 'N5');
select is(pg_temp.separados(array[370]), 0, 'N6');
-- O texto da vaga que a equipe ocultou, sem nenhuma regra violada.
create temp table da_vaga as select ocorrencia_id as id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(401);
select is(pg_temp.marca(322, 'nao_menor'), 'conteudo_ja_decidido', 'N7');
select is(pg_temp.classifica((select id from da_vaga), 'nenhuma', 3), 'false', 'N8');
select is(pg_temp.classifica((select id from da_vaga), 'nenhuma', 6), 'true', 'N9');
select is(pg_temp.marcado(322), 'nao_menor', 'N10');
select is(pg_temp.marca(322, 'nao_menor'), 'ok', 'N11');
select is(pg_temp.libera(322, 'sem-retirada'), 'ok', 'N12');
select is(pg_temp.separados(array[322]), 0, 'N13');

-- ── P. A marca que não retira nada diz isso ──────────────────────────────────
select pg_temp.solto(380, 19);
select is((privado.operacao_marcar_menor(pg_temp.id(380), 'sem_indicio', 'Marca sintética do teste', pg_temp.id(3), 'dados')
             ->> 'nada_foi_retirado'), 'true', 'P1');
select pg_temp.retirada(242, 19, 'crianca');
select pg_temp.caso(342, 242, 19);
select is((privado.operacao_marcar_menor(pg_temp.id(342), 'sem_indicio', 'Marca sintética do teste', pg_temp.id(3), 'dados')
             ->> 'nada_foi_retirado'), null, 'P2');

-- ── Q. A proposta que deixa de valer ─────────────────────────────────────────
create function pg_temp.proposta(n int) returns int language sql as
  $$ select count(*)::int from privado.proposta_de_correcao where alvo = pg_temp.id(n) $$;
select pg_temp.retirada(260, 51, 'contato');
select pg_temp.caso(390, 260, 51);
select pg_temp.indicio(390);
select pg_temp.baixa(390, 'nao_menor', 3) \g /dev/null
select is(pg_temp.baixa(390, 'indicio', 6), 'feito', 'Q1');
select is(pg_temp.proposta(390), 0, 'Q2');
select is(pg_temp.baixa(390, 'nao_menor', 6), 'falta', 'Q3: depois disso, só proposta nova');
-- O indício que vem da decisão do aviso, em outro caso do mesmo conteúdo.
select pg_temp.retirada(261, 52, 'crianca');
select pg_temp.caso(391, 261, 52);
select pg_temp.caso(392, 261, 52);
select pg_temp.indicio(391);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(392), 'sem_indicio', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(pg_temp.baixa(391, 'sem_indicio', 3, 'dados'), 'falta', 'Q4');
select is(pg_temp.decide(392, 'comunicar'), 'indicio', 'Q5');
select is(pg_temp.proposta(391), 0, 'Q6');
-- A correção de classificação proposta antes de uma marca de indício.
select pg_temp.retirada(262, 53, 'crianca');
select pg_temp.caso(393, 262, 53);
select pg_temp.corrige(262, 'contato', 3) \g /dev/null
select is(pg_temp.baixa(393, 'indicio', 6), 'feito', 'Q7');
select is(pg_temp.proposta(262), 0, 'Q8');
select pg_temp.baixa(393, 'sem_indicio', 3, 'dados') \g /dev/null
select is(pg_temp.baixa(393, 'sem_indicio', 6, 'dados'), 'feito', 'Q9');
select is(pg_temp.corrige(262, 'contato', 6), 'false', 'Q10');
-- A proposta vence em 7 dias.
select pg_temp.retirada(263, 54, 'crianca');
select pg_temp.corrige(263, 'contato', 3) \g /dev/null
select pg_temp.agora('2027-02-01 12:00:00');
select is(pg_temp.corrige(263, 'contato', 6), 'false', 'Q11');
select pg_temp.agora('2027-02-08 11:00:00');
select is(pg_temp.corrige(263, 'contato', 3), 'true', 'Q12');
select is((select count(*)::int from public.ocorrencia where tipo = 'suporte'
            and motivo like '%item ' || pg_temp.id(263) || '. Proposta por ' || pg_temp.id(6)
                            || ' em 01/02/2027 09:00: Correção sintética do teste.%'), 1, 'Q13');

-- ── R. Duas marcas de indício no mesmo conteúdo, sem comunicação ─────────────
create function pg_temp.dois_indicios(retirada int, alvo int, um int, outro int) returns void language sql as $$
  select pg_temp.retirada(retirada, alvo, 'crianca');
  select pg_temp.caso(um, retirada, alvo);
  select pg_temp.caso(outro, retirada, alvo);
  select pg_temp.indicio(um);
  select pg_temp.indicio(outro) $$;
select pg_temp.dois_indicios(264, 55, 394, 395) \g /dev/null
select is(pg_temp.baixa(394, 'sem_indicio', 3, 'dados'), 'falta', 'R1');
select is(pg_temp.baixa(394, 'sem_indicio', 6, 'dados'), 'feito', 'R2');
select is(pg_temp.decide(394), 'outro_caso_no_conteudo', 'R3: a primeira não solta nada');
select is(pg_temp.separados(array[394, 395]) || ' ' || pg_temp.enviados(array[394, 395], 264), '2 0,0 e 0', 'R4');
select is(pg_temp.baixa(395, 'sem_indicio', 3, 'dados'), 'falta', 'R5');
select is(pg_temp.baixa(395, 'sem_indicio', 6, 'dados'), 'feito', 'R6');
select is(pg_temp.decide(395), 'esperando', 'R7');
select is(pg_temp.decide(394), 'solto', 'R8');
select is(pg_temp.separados(array[394, 395]) || ' ' || pg_temp.enviados(array[394, 395], 264), '0 1,1 e 1', 'R9');

select pg_temp.dois_indicios(265, 56, 396, 397) \g /dev/null
select pg_temp.baixa(397, 'sem_indicio', 3, 'dados') \g /dev/null
select is(pg_temp.baixa(397, 'sem_indicio', 6, 'dados'), 'feito', 'R10: na outra ordem');
select is(pg_temp.decide(397), 'outro_caso_no_conteudo', 'R11');
select pg_temp.baixa(396, 'sem_indicio', 3, 'dados') \g /dev/null
select pg_temp.baixa(396, 'sem_indicio', 6, 'dados') \g /dev/null
select is(pg_temp.decide(396), 'esperando', 'R12');
select is(pg_temp.decide(397), 'solto', 'R13');
select is(pg_temp.separados(array[396, 397]) || ' ' || pg_temp.enviados(array[396, 397], 265), '0 1,1 e 1', 'R14');

-- Um deles já comunicado: os dois continuam como estão.
select pg_temp.dois_indicios(266, 57, 398, 399) \g /dev/null
update privado.guarda_menor set comunicado_em = (privado.agora() at time zone 'America/Sao_Paulo')::date, canal = 'canal sintético'
 where ocorrencia_id = pg_temp.id(398);
select is(pg_temp.baixa(398, 'sem_indicio', 3, 'dados'), 'conteudo_ja_decidido', 'S1');
select is(pg_temp.baixa(399, 'sem_indicio', 3, 'dados'), 'use_indicio', 'S2');

-- A foto sem texto escondido: os dois casos se juntam pela mídia.
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em)
values (pg_temp.id(87), pg_temp.id(58), 'profissional', 'foto_perfil', 'perfil/1073-87.jpg', 'image/jpeg', 1000, 'aprovada', privado.agora());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo, relato, resolvido_em, resultado)
select pg_temp.id(n), 'denuncia', pg_temp.id(21), pg_temp.id(58), pg_temp.id(87), 'outro', 'Relato sintético', privado.agora(),
       'Encerrada no teste' from unnest(array[410, 411]) n;
insert into privado.denuncia_detalhe (ocorrencia_id, separada_em, email_decisao_em)
select pg_temp.id(n), privado.agora(), privado.agora() from unnest(array[410, 411]) n;
select pg_temp.indicio(410), pg_temp.indicio(411) \g /dev/null
select is(pg_temp.baixa(410, 'sem_indicio', 3, 'foto'), 'falta', 'T1');
select is(pg_temp.baixa(410, 'sem_indicio', 6, 'foto'), 'feito', 'T2');
select is(pg_temp.decide(410), 'outro_caso_no_conteudo', 'T3');
select is(pg_temp.baixa(411, 'sem_indicio', 3, 'foto'), 'feito', 'T4');
select is(pg_temp.decide(411), 'esperando', 'T5');
select is(pg_temp.decide(410), 'solto', 'T6');
select is(pg_temp.separados(array[410, 411]), 0, 'T7');

-- ── U. A proposta de outra versão do texto fica ──────────────────────────────
select pg_temp.retirada(270, 59, 'crianca');
select pg_temp.retirada(271, 59, 'contato');
select pg_temp.caso(420, 270, 59);
select pg_temp.caso(421, 271, 59);
select pg_temp.corrige(270, 'contato', 3) \g /dev/null
select is(pg_temp.baixa(421, 'indicio', 3), 'feito', 'U1');
select is(pg_temp.proposta(270), 1, 'U2');
select is(pg_temp.baixa(420, 'indicio', 3), 'feito', 'U3');
select is(pg_temp.proposta(270), 0, 'U4');

-- ── V. A prévia confere antes de mostrar, e a confirmação vale para o que foi lido ──
create function pg_temp.ver(item int, quem int) returns text language sql as $$
  select pg_temp.tenta(format('select coalesce(max(texto), ''nada'') from privado.ver_proposta_de_correcao(%L, %L)',
                              pg_temp.id(item), pg_temp.id(quem))) $$;
create function pg_temp.vista(item int, quem int) returns text language sql as
  $$ select set_config('frila.proposta_vista',
       coalesce((select v.vista from privado.ver_proposta_de_correcao(pg_temp.id(item), pg_temp.id(quem)) v), 'nenhuma'), true) $$;
select pg_temp.retirada(272, 60, 'crianca');
select pg_temp.caso(422, 272, 60, false);
select is(pg_temp.ver(272, 6), 'nada', 'V1');
select pg_temp.corrige(272, 'contato', 3) \g /dev/null
select ok(pg_temp.ver(272, 6) like 'Há uma proposta de %(' || pg_temp.id(3) || '), de %, para contato: Correção sintética do teste', 'V2');
select is(pg_temp.ver(272, 3), 'nada', 'V3');
select is(pg_temp.ver(272, 21), 'sem_permissao operador_id', 'V4: parte do caso');
select is(pg_temp.ver(272, 60), 'sem_permissao operador_id', 'V5: quem publicou');
savepoint relacao_na_previa;
select pg_temp.conhece(6, 422);
select is(pg_temp.ver(272, 6), 'sem_permissao operador_id', 'V6');
select is(pg_temp.ver(422, 6), 'sem_permissao operador_id', 'V7: pelo protocolo também');
rollback to savepoint relacao_na_previa;
set local frila.proposta_vista = 'nenhuma';
select is(pg_temp.corrige(272, 'contato', 6), 'proposta_mudou', 'V8');
select pg_temp.vista(272, 6) \g /dev/null
update privado.proposta_de_correcao set motivo = 'Outro motivo sintético do teste' where alvo = pg_temp.id(272);
select is(pg_temp.corrige(272, 'contato', 6), 'proposta_mudou', 'V9');
select is(pg_temp.classe(272), 'crianca', 'V10');
select pg_temp.vista(272, 6) \g /dev/null
select is(pg_temp.corrige(272, 'contato', 6), 'true', 'V11');
select pg_temp.retirada(273, 60, 'crianca');
set local frila.proposta_vista = 'proposta-que-sumiu';
select is(pg_temp.corrige(273, 'contato', 3), 'proposta_mudou', 'V12');
set local frila.proposta_vista = '';

-- ── W. A comunicação já feita não se perde ───────────────────────────────────
create function pg_temp.comunica(caso int) returns text language sql as $$
  select pg_temp.tenta(format('select ''ok'' from privado.operacao_registrar_comunicacao(%L, %L, %L, %L)', pg_temp.id(caso),
                              (privado.agora() at time zone 'America/Sao_Paulo')::date, 'canal sintético', pg_temp.id(3))) $$;
create function pg_temp.fim(caso int) returns text language sql as $$
  select g.marca || ' ' || (g.comunicado_em is not null) || ' ' || (d.separada_em is not null)
    from privado.guarda_menor g join privado.denuncia_detalhe d using (ocorrencia_id) where g.ocorrencia_id = pg_temp.id(caso) $$;
select pg_temp.retirada(274, 61, 'contato');
select pg_temp.caso(423, 274, 61);
select pg_temp.indicio(423);
select pg_temp.baixa(423, 'nao_menor', 3) \g /dev/null
select pg_temp.baixa(423, 'nao_menor', 6) \g /dev/null
select is(pg_temp.fim(423), 'nao_menor false false', 'W1');
select is(pg_temp.comunica(423), 'ok', 'W2');
select is(pg_temp.fim(423), 'indicio true true', 'W3');
select pg_temp.caso(424, 274, 61);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.id(424), 'nao_menor', pg_temp.id(3), privado.agora(), 'Marca sintética do teste');
select is(pg_temp.comunica(424), 'sem_indicio_a_comunicar', 'W4: nunca foi indício');

-- ── X. Dois indícios no conteúdo ainda sem decisão ───────────────────────────
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em)
values (pg_temp.id(275), 'texto_perfil', pg_temp.id(162), '{"apresentacao": "Texto sintético escondido"}', privado.agora());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem)
select pg_temp.id(n), 'denuncia', pg_temp.id(21), pg_temp.id(62), 'assedio', 'app' from unnest(array[425, 426]) n;
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, separada_em)
select pg_temp.id(n), 'texto_perfil', pg_temp.id(275), privado.agora() from unnest(array[425, 426]) n;
select pg_temp.indicio(425), pg_temp.indicio(426) \g /dev/null
select is(pg_temp.baixa(425, 'sem_indicio', 3, 'dados'), 'falta', 'X1');
select is(pg_temp.baixa(425, 'sem_indicio', 6, 'dados'), 'feito', 'X2');
select is((select decisao from privado.conteudo_escondido where id = pg_temp.id(275)), 'retirar', 'X3');
select is(pg_temp.marcado(426), 'indicio', 'X4');
select is(pg_temp.decide(425), 'outro_caso_no_conteudo', 'X5');
-- O que entrou na fila não vai a ninguém enquanto o caso está separado.
select is(pg_temp.separados(array[425, 426]) || ' '
          || (select count(*) from unnest(array[425, 426]) n where privado.dados_do_email_da_decisao('decisao_denuncia', pg_temp.id(n)) is not null),
          '2 0', 'X6');

-- Fica fora de `savepoint`, por causa da contagem do `finish()`.
select is((select count(*)::int from privado.proposta_de_correcao where alvo in (pg_temp.id(204), pg_temp.id(208))), 0, 'G1');

select * from finish();
rollback;
