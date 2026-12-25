-- 998_pessoa_decide_a_foto.sql
--
-- Uma pessoa da equipe decide a foto (20261225180000): o que entra na fila, o pedido pelo suporte, quem abre, a decisão, a próxima
-- foto da conta marcada e o registro. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-998';
select plan(110);
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('99800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-03-01 10:00:00');
-- Contas 1 a 19 são de profissionais; 20 e 21 são da equipe (a 21 também administra a casa 30); 22 não é da equipe.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n = 21 then 'contratante' else 'profissional' end)::public.perfil_conta,
       case n when 4 then 'Fulana Sintética' else 'Conta sintética zq' end, 'c998-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array(select generate_series(1, 22))) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(1, 19) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(20)), (pg_temp.id(21));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(30), 'Casa Sintética 998', '99999999999900', 'food_service', 'Rua Sintética 998', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(21), pg_temp.id(30), 'administrador');
update privado.configuracao_app set foto_de_perfil = true;

-- A foto m da conta n, no estado pedido.
create function pg_temp.poe(m int, n int, estado text default 'em_analise', casa uuid default null) returns void language sql as $$
  insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado, criado_em, atualizado_em)
  values (pg_temp.id(m), pg_temp.id(n), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/998-' || m || '.jpg',
          'image/jpeg', 1000, estado, privado.agora(), privado.agora())
$$;
-- Recusada pela conferência (o gatilho anota a hora).
create function pg_temp.recusar(m int) returns void language sql as $$
  update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = privado.agora() where id = pg_temp.id(m)
$$;
create function pg_temp.pedir_nova(m int) returns void language sql as $$
  update privado.midia set estado = 'em_analise', motivo_recusa = null, nova_analise_pedida_em = privado.agora(), expurgo_ate = null,
         recusa_expurgo_ate = atualizado_em + interval '24 hours', atualizado_em = privado.agora() where id = pg_temp.id(m)
$$;
create function pg_temp.foto(m int) returns text language sql as
  $$ select estado || coalesce(' ' || motivo_recusa, '') from privado.midia where id = pg_temp.id(m) $$;
create function pg_temp.fila(m int, qual text default 'pessoa') returns int language sql as $$
  select case qual when 'pessoa' then (select count(*)::int from pgmq.q_foto_pessoa q where q.message ->> 'midia_id' = pg_temp.id(m)::text)
                   else (select count(*)::int from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = pg_temp.id(m)::text) end
$$;
create function pg_temp.na_lista(m int) returns text language sql as
  $$ select coalesce((select f.origem from privado.fotos_para_pessoa() f where f.midia_id = pg_temp.id(m)), '-') $$;
-- Chama e devolve o resultado, ou "código detalhe" do erro.
create function pg_temp.tenta(sql text) returns text language plpgsql as $$
declare r text;
begin
  execute sql into r;
  return r;
exception when sqlstate 'PGRST' then
  return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
end $$;
create function pg_temp.pedido(n int, chegou text, op int default 20, casa uuid default null) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_registrar_pedido_de_foto(%L, %L, %L, %L)::text', pg_temp.id(n), chegou || '+00', pg_temp.id(op), casa))
$$;
create function pg_temp.abrir(m int, op int default 20) returns text language sql as
  $$ select pg_temp.tenta(format('select privado.operacao_abrir_foto(%L, %L)::text', pg_temp.id(m), pg_temp.id(op))) $$;
create function pg_temp.decidir(m int, decisao text, motivo text default null, nota text default null, op int default 20) returns text language sql as $$
  select pg_temp.tenta(format('select privado.operacao_decidir_foto(%L, %L, %L, %L, %L) ->> ''decisao''', pg_temp.id(m), decisao, motivo, nota, pg_temp.id(op)))
$$;
-- Envia outra foto como a conta n, pelo caminho do app, e devolve o estado dela.
create temp table nova (k text primary key, id uuid);
create function pg_temp.enviar(n int, k text) returns text language plpgsql as $$
declare r jsonb; alvo uuid;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  alvo := (public.solicitar_upload_midia('foto_perfil', 'image/jpeg', 1000) ->> 'midia_id')::uuid;
  reset role;
  insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/' || alvo || '.jpg');
  execute 'set local role authenticated';
  r := public.confirmar_upload_midia(alvo);
  reset role;
  insert into nova values (enviar.k, alvo);
  return r ->> 'estado';
end $$;
create function pg_temp.de(k text) returns uuid language sql as $$ select id from nova where nova.k = de.k $$;
create function pg_temp.filas_de(k text) returns int[] language sql as $$
  select array[(select count(*)::int from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = pg_temp.de(k)::text),
               (select count(*)::int from pgmq.q_foto_pessoa q where q.message ->> 'midia_id' = pg_temp.de(k)::text)]
$$;

-- ── A. O que entra na fila da pessoa ─────────────────────────────────────────
select pg_temp.poe(501, 1); select pg_temp.recusar(501); select pg_temp.pedir_nova(501);
select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.id(501), 'reanalise', true)) \g /dev/null
select is(pg_temp.na_lista(501), '-', 'A1 a nova análise que ainda está na fila automática não é da pessoa');
select pgmq.delete('moderacao_midia', q.msg_id) from pgmq.q_moderacao_midia q where q.message ->> 'midia_id' = pg_temp.id(501)::text \g /dev/null
select is(pg_temp.na_lista(501), 'nova_analise', 'A2 a que falhou e saiu da fila é');
select pg_temp.poe(502, 2); select pg_temp.recusar(502); select pg_temp.pedir_nova(502);
select pgmq.send('moderacao_midia', jsonb_build_object('midia_id', pg_temp.id(502), 'reanalise', true)) \g /dev/null
select pg_temp.agora('2027-03-08 10:00:00');
select is(pg_temp.na_lista(502), 'nova_analise', 'A3 passado o teto de 7 dias, também, mesmo com a mensagem na fila');

-- ── B. O pedido que chega ao suporte, com o arquivo guardado ─────────────────
select pg_temp.agora('2027-04-01 10:00:00');
select pg_temp.poe(504, 4); select pg_temp.recusar(504);
select is((select to_char(recusada_em at time zone 'UTC', 'DD HH24:MI') from privado.midia where id = pg_temp.id(504)), '01 10:00', 'B0 a hora da recusa fica anotada');
select pg_temp.agora('2027-04-02 09:30:00');
select is(pg_temp.pedido(4, '2027-04-03 09:00:00'), 'campo_invalido chegou_em', 'B1 e-mail no futuro é recusado');
select is(pg_temp.pedido(4, '2027-04-02 09:00:00', 22), 'sem_permissao operador_id', 'B2 quem não é da equipe não registra');
select is(pg_temp.pedido(4, '2027-04-01 09:00:00'), 'sem_recusa_no_prazo chegou_em', 'B3 e-mail anterior à recusa não conta');
select is((pg_temp.pedido(4, '2027-04-02 09:00:00')::jsonb) ->> 'resultado', 'na_fila_da_equipe', 'B4 vale a hora em que o e-mail chegou');
select is(array[pg_temp.foto(504), pg_temp.fila(504)::text, pg_temp.na_lista(504)], array['em_analise', '1', 'suporte'], 'B5 o arquivo fica guardado e a foto vai à pessoa');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(504), 'midia-perfil'), false, 'B6 nenhum pedido de apagar a alcança');
select is((pg_temp.pedido(4, '2027-04-02 09:00:00')::jsonb) ->> 'pedido_id',
          (select id::text from privado.revisao_de_foto where midia_id = pg_temp.id(504)), 'B7 repetir devolve o mesmo pedido');
select pg_temp.agora('2027-04-03 12:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.foto(504), 'em_analise', 'B8 passadas as 24 horas, continua');
select pg_temp.poe(505, 5); select pg_temp.recusar(505);
select pg_temp.agora('2027-04-04 13:00:00');
select is(pg_temp.pedido(5, '2027-04-04 12:30:00'), 'sem_recusa_no_prazo chegou_em', 'B9 e-mail que chegou depois de 24 horas não conta');
-- A recusa que veio de denúncia se contesta pelo app.
select pg_temp.poe(506, 6); select pg_temp.recusar(506);
insert into privado.conteudo_escondido (id, conteudo, referencia, original, decisao, decisao_motivo, decidido_em, regra_aplicada)
values (pg_temp.id(806), 'foto_perfil', pg_temp.id(506), '{}', 'retirar', 'Caso sintético', privado.agora(), 'ofensa');
select is(pg_temp.pedido(6, '2027-04-04 13:00:00'), 'decisao_de_denuncia midia_id', 'B10 recusa por denúncia não entra aqui');
-- Quem já mandou outra foto trocou a anterior.
select pg_temp.poe(507, 7); select pg_temp.recusar(507);
select pg_temp.agora('2027-04-04 14:00:00');
select pg_temp.poe(607, 7, 'aprovada');
select is(pg_temp.pedido(7, '2027-04-04 14:00:00'), 'foto_trocada midia_id', 'B11 com outra foto depois, a antiga não volta');

-- ── C. Abrir: quem vai decidir, e mais ninguém ───────────────────────────────
select pg_temp.agora('2027-04-04 15:00:00');
select is(pg_temp.abrir(501, 22), 'sem_permissao operador_id', 'C1 só a equipe abre');
select is(pg_temp.abrir(605), 'nao_encontrado midia_id', 'C2 foto que não existe');
select is(pg_temp.abrir(607), 'nao_espera_pessoa midia_id', 'C3 nem a que não espera uma pessoa');
create temp table aberta as select pg_temp.abrir(504)::jsonb as j;
select is((select j ->> 'origem' from aberta), 'suporte', 'C4 abre a do pedido');
select is(privado.resolver_link_leitura_midia(pg_temp.id(504), (select substring(j ->> 'url' from 'token=([0-9a-f]{64})') from aberta)),
          'equipe:perfil/998-504.jpg', 'C5 o link de quem decide serve o arquivo enviado');
select is(pg_temp.abrir(504, 21), 'em_analise_por_outra_pessoa midia_id', 'C6 outra pessoa da equipe espera');
select is(pg_temp.decidir(504, 'aprovar', op => 21), 'em_analise_por_outra_pessoa midia_id', 'C7 e não decide por cima');
select pg_temp.agora('2027-04-04 15:11:00');
select is(privado.resolver_link_leitura_midia(pg_temp.id(504), (select substring(j ->> 'url' from 'token=([0-9a-f]{64})') from aberta)),
          null, 'C8 o link vale 10 minutos');
select pg_temp.agora('2027-04-04 15:31:00');
select is(pg_temp.decidir(504, 'aprovar'), 'abra_a_foto midia_id', 'C9 passados 30 minutos, a marca cai: abrir de novo');
select is((pg_temp.abrir(504, 21)::jsonb) ->> 'origem', 'suporte', 'C10 e outra pessoa pode assumir');
select is(array(select (a.operador_id = pg_temp.id(20))::text from privado.revisao_de_foto_abertura a join privado.revisao_de_foto r on r.id = a.revisao_id
                 where r.midia_id = pg_temp.id(504) order by a.aberta_em), array['true', 'false'], 'C11 quem abriu fica registrado');

-- ── D. A decisão ─────────────────────────────────────────────────────────────
select is(pg_temp.decidir(504, 'recusar', op => 21), 'campo_invalido motivo', 'D1 recusar pede motivo da lista');
select is(pg_temp.decidir(504, 'aprovar', nota => 'a Fulana mandou outra', op => 21), 'motivo_revela nome', 'D2 a nota não cita a pessoa');
select is(pg_temp.decidir(504, 'aprovar', nota => 'tem denúncia sobre ela', op => 21), 'motivo_revela caso', 'D3 nem caso');
select is(pg_temp.decidir(504, 'aprovar', nota => 'protocolo 6E5345F5', op => 21), 'motivo_revela caso', 'D4 nem protocolo');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(904), 'denuncia', pg_temp.id(12), pg_temp.id(4), pg_temp.id(504), 'outro');
select is(array[pg_temp.decidir(504, 'aprovar', op => 21), pg_temp.decidir(504, 'recusar', 'foto_inadequada', op => 21)],
          array['resolva_o_caso midia_id', 'resolva_o_caso midia_id'], 'D5 com caso aberto, o caso vem antes');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(904);
select is(pg_temp.decidir(504, 'aprovar', nota => 'Rosto nítido, sem texto.', op => 21), 'aprovada', 'D6 fechado o caso, aprova');
select is(array[pg_temp.foto(504), pg_temp.fila(504)::text, pg_temp.na_lista(504)], array['em_analise', '2', '-'], 'D7 a publicação é da função, e a foto sai da lista');
select is(pg_temp.decidir(504, 'recusar', 'foto_inadequada', op => 20), 'aprovada', 'D8 decidir de novo devolve a decisão que valeu');
select pg_temp.poe(604, 4, 'aprovada');
select is(privado.publicar_foto_decidida(pg_temp.id(504)), 'publicada', 'D9 publica');
select is(array[pg_temp.foto(504), pg_temp.foto(604)], array['aprovada', 'removida'], 'D10 e a anterior dá lugar a ela');
select is((select array[origem, decisao, motivo, nota] from privado.revisao_de_foto where midia_id = pg_temp.id(504)),
          array['suporte', 'aprovada', 'sem_problema', 'Rosto nítido, sem texto.'], 'D11 fica o registro, sem a foto');
select ok((select publicada_em is not null from privado.revisao_de_foto where midia_id = pg_temp.id(504)), 'D11b e a hora em que a foto foi publicada');
-- Recusar é final: sem nova análise, e o arquivo sai 24 horas depois.
select pg_temp.agora('2027-04-04 16:00:00');
select pg_temp.abrir(501) \g /dev/null
select is(pg_temp.decidir(501, 'recusar', 'nao_e_pessoa_ou_servico'), 'recusada', 'D12 recusa');
select is(array[pg_temp.foto(501), privado.midia_pode_pedir_nova_analise(m)::text, to_char(m.expurgo_ate at time zone 'UTC', 'DD HH24:MI')],
          array['recusada nao_e_pessoa_ou_servico', 'false', '05 16:00'], 'D13 sem nova análise, com 24 horas de prazo')
  from privado.midia m where m.id = pg_temp.id(501);
select is(pg_temp.pedido(1, '2027-04-04 16:00:00'), 'ja_decidida_por_pessoa midia_id', 'D14 o suporte não reabre o que uma pessoa decidiu');
-- Caso aberto entre a decisão e a publicação: a decisão se desfaz.
select pg_temp.abrir(502) \g /dev/null
select pg_temp.decidir(502, 'aprovar') \g /dev/null
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(902), 'denuncia', pg_temp.id(12), pg_temp.id(2), pg_temp.id(502), 'outro');
select is(array[privado.publicar_foto_decidida(pg_temp.id(502)), pg_temp.foto(502), pg_temp.na_lista(502)],
          array['caso', 'em_analise', 'nova_analise'], 'D15 não publica, e a foto volta a esperar');
select ok((select publicada_em is null from privado.revisao_de_foto where midia_id = pg_temp.id(502)), 'D16 a que não saiu não tem hora de publicação');

-- ── E. O arquivo já apagado: a próxima foto vai direto à pessoa ──────────────
select pg_temp.agora('2027-05-01 10:00:00');
select pg_temp.poe(511, 11); select pg_temp.recusar(511);
select pg_temp.agora('2027-05-02 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
create temp table tarde as select pg_temp.pedido(11, '2027-05-02 09:00:00')::jsonb as j;
select is((select array[j ->> 'resultado', left(j ->> 'responda_assim', 40)] from tarde),
          array['arquivo_ja_apagado', 'Recebemos o seu pedido de revisão, mas o'], 'E1 o arquivo já saiu: a resposta vem pronta');
select is(pg_temp.pedido(11, '2027-05-02 09:00:00')::jsonb ->> 'pedido_id', (select j ->> 'pedido_id' from tarde), 'E2 uma marca por conta');
select pg_temp.agora('2027-05-03 12:00:00');
select privado.operacao_registrar_resposta_de_foto((select (j ->> 'pedido_id')::uuid from tarde), '2027-05-03 11:00:00+00', pg_temp.id(20)) \g /dev/null
select is((select to_char(vale_ate at time zone 'UTC', 'DD HH24:MI') from privado.revisao_de_foto where id = (select (j ->> 'pedido_id')::uuid from tarde)),
          '10 11:00', 'E3 os 7 dias contam da resposta');
select pg_temp.agora('2027-05-08 12:00:00');
select is(array[pg_temp.enviar(11, 'reenvio'), pg_temp.filas_de('reenvio')::text], array['em_analise', '{0,1}'],
          'E4 a próxima foto vai à pessoa, sem a conferência automática');
select is((select f.origem from privado.fotos_para_pessoa() f where f.midia_id = pg_temp.de('reenvio')), 'suporte_sem_arquivo', 'E5 e aparece na lista');
-- A marca some ao usar: a foto seguinte troca a que esperava e vai à conferência de sempre.
select is(array[pg_temp.enviar(11, 'depois'), pg_temp.filas_de('depois')::text], array['em_analise', '{1,0}'], 'E6 a marca vale uma vez');
select is(array[(select estado from privado.midia where id = pg_temp.de('reenvio')),
                (select (encerrada_em is not null)::text from privado.revisao_de_foto where midia_id = pg_temp.de('reenvio'))],
          array['removida', 'true'], 'E7 e o pedido da foto trocada se encerra');
-- Passados os 7 dias, não há marca.
select pg_temp.agora('2027-06-01 10:00:00');
select pg_temp.poe(512, 12); select pg_temp.recusar(512);
select pg_temp.agora('2027-06-02 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select pg_temp.pedido(12, '2027-06-02 09:00:00') \g /dev/null
select pg_temp.agora('2027-06-10 11:00:00');
select is(array[pg_temp.enviar(12, 'tarde_demais'), pg_temp.filas_de('tarde_demais')::text], array['em_analise', '{1,0}'], 'E8 depois de 7 dias, a conferência de sempre');

-- ── F. Moderação parada, caso com arquivo apagado, registro e permissões ─────
update privado.moderacao_controle set parada = true, parada_motivo = 'manual';
delete from pgmq.q_foto_pessoa;
delete from pgmq.q_moderacao_midia;
select is(privado.disparar_moderar_midia(), null, 'F1 parada e sem nada da pessoa, a função não é chamada');
select pgmq.send('foto_pessoa', jsonb_build_object('midia_id', pg_temp.id(504), 'acao', 'publicar')) \g /dev/null
select isnt(privado.disparar_moderar_midia(), null, 'F2 com a fila da pessoa, é chamada mesmo parada');
-- A denúncia que chega sobre foto já apagada: a equipe lê isso, com a data.
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(911), 'denuncia', pg_temp.id(12), pg_temp.id(12), pg_temp.id(512), 'outro');
select is((select array[j ->> 'resultado', j ->> 'aviso', j ->> 'apagado_em'] from (select pg_temp.abrir(512)::jsonb as j) x),
          array['arquivo_ja_apagado', 'O arquivo já tinha sido apagado quando a denúncia chegou.', '02/06/2027'], 'F3 o aviso, e não um erro');
-- ── G. Excluir a conta não apaga o registro: ele é a prova da decisão por 5 anos ──
select pg_temp.agora('2027-07-01 10:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(23), 'contratante', 'Conta sintética zq', 'c998-23@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'),
       (pg_temp.id(24), 'profissional', 'Conta sintética zq', 'c998-24@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(124), pg_temp.id(24), 'POINT(-47.8822 -15.7852)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(31), 'Casa Sintética 998 B', '99999999999901', 'food_service', 'Rua Sintética 998', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(23), pg_temp.id(31), 'administrador');
select pg_temp.poe(520, 23, 'em_analise', pg_temp.id(31)); select pg_temp.recusar(520);
select pg_temp.poe(521, 24); select pg_temp.recusar(521);
select pg_temp.agora('2027-07-01 11:00:00');
select pg_temp.pedido(23, '2027-07-01 10:30:00', 20, pg_temp.id(31)) \g /dev/null
select pg_temp.pedido(24, '2027-07-01 10:30:00') \g /dev/null
select pg_temp.abrir(520) \g /dev/null
select pg_temp.abrir(521) \g /dev/null
select pg_temp.decidir(520, 'recusar', 'foto_inadequada') \g /dev/null
select pg_temp.decidir(521, 'recusar', 'foto_inadequada') \g /dev/null
create function pg_temp.registro_dos_excluidos() returns text language sql as $$
  select string_agg(concat_ws(' ', right(r.usuario_id::text, 2), coalesce(right(r.estabelecimento_id::text, 2), '-'), r.decisao, r.motivo,
                              (select count(*) from privado.revisao_de_foto_abertura a where a.revisao_id = r.id)), ' | ' order by r.usuario_id)
    from privado.revisao_de_foto r where r.usuario_id in (pg_temp.id(23), pg_temp.id(24))
$$;
select privado.excluir_conta(pg_temp.id(23)) \g /dev/null
select privado.excluir_conta(pg_temp.id(24)) \g /dev/null
select is((select array_agg(estado::text order by id) from public.usuario where id in (pg_temp.id(23), pg_temp.id(24))), array['anonimizada', 'anonimizada'],
          'G1 as duas contas foram excluídas, a da casa e a do profissional');
select is(pg_temp.registro_dos_excluidos(), '23 31 recusada foto_inadequada 1 | 24 - recusada foto_inadequada 1', 'G2 o registro e quem abriu ficam');
select pg_temp.agora('2027-08-15 03:00:00');
select privado.executar_retencao_diaria() \g /dev/null
select is(pg_temp.registro_dos_excluidos(), '23 31 recusada foto_inadequada 1 | 24 - recusada foto_inadequada 1', 'G3 e continuam depois da rotina diária');

-- ── H. Excluir a conta encerra o pedido que esperava, e a foto sai ───────────
select pg_temp.agora('2027-09-01 10:00:00');
-- 40 profissional com pedido; 41 aprovada e ainda não publicada; 42 com denúncia aberta; 43 com a marca; 44 e 45 administram a casa 32.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), (case when n >= 44 then 'contratante' else 'profissional' end)::public.perfil_conta,
       'Conta sintética zq', 'c998-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array[40, 41, 42, 43, 44, 45]) n;
insert into public.profissional (id, usuario_id, ponto_base) select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[40, 41, 42, 43]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(32), 'Casa Sintética 998 C', '99999999999902', 'food_service', 'Rua Sintética 998', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) select pg_temp.id(n), pg_temp.id(32), 'administrador' from unnest(array[44, 45]) n;
select pg_temp.poe(540, 40); select pg_temp.recusar(540);
select pg_temp.poe(541, 41); select pg_temp.recusar(541);
select pg_temp.poe(542, 42); select pg_temp.recusar(542);
select pg_temp.poe(543, 43); select pg_temp.recusar(543);
select pg_temp.poe(544, 44, 'em_analise', pg_temp.id(32)); select pg_temp.recusar(544);
update privado.midia set estado = 'expurgada' where id = pg_temp.id(543);
select pg_temp.agora('2027-09-01 11:00:00');
select pg_temp.pedido(n, '2027-09-01 10:30:00') from unnest(array[40, 41, 42, 43]) n \g /dev/null
select pg_temp.pedido(44, '2027-09-01 10:30:00', 20, pg_temp.id(32)) \g /dev/null
select pg_temp.abrir(541) \g /dev/null
select pg_temp.decidir(541, 'aprovar') \g /dev/null
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, midia_id, motivo) values (pg_temp.id(942), 'denuncia', pg_temp.id(12), pg_temp.id(42), pg_temp.id(542), 'outro');
create function pg_temp.pedido_de(n int) returns text language sql as $$
  select string_agg(case when r.encerrada_em is null then 'aberto' else 'encerrado' end || ' ' || coalesce(r.decisao, '-'), ',')
    from privado.revisao_de_foto r where r.usuario_id = pg_temp.id(n)
$$;
create function pg_temp.vencida(m int) returns text language sql as
  $$ select estado || ' ' || coalesce((expurgo_ate <= privado.agora())::text, '') from privado.midia where id = pg_temp.id(m) $$;

select privado.excluir_conta(pg_temp.id(n)) from unnest(array[40, 41, 42, 43]) n \g /dev/null
select is(array[pg_temp.pedido_de(40), pg_temp.vencida(540), pg_temp.na_lista(540)], array['encerrado -', 'em_analise true', '-'],
          'H1 o pedido se encerra sem decisão, sai da lista da equipe, e o prazo da foto vence na hora');
select is(array[pg_temp.abrir(540), pg_temp.decidir(540, 'aprovar'), pg_temp.decidir(540, 'recusar', 'foto_inadequada')],
          array['conta_excluida midia_id', 'conta_excluida midia_id', 'conta_excluida midia_id'], 'H2 a equipe não abre, não aprova e não recusa');
select is(pg_temp.pedido(40, '2027-09-01 10:30:00'), 'conta_excluida usuario_id', 'H3 nem registra pedido novo');
select is(array[pg_temp.pedido_de(41), privado.publicar_foto_decidida(pg_temp.id(541)), pg_temp.foto(541)],
          array['encerrado aprovada', 'mudou', 'em_analise'], 'H4 aprovada e não publicada: não é publicada');
select is(pg_temp.pedido_de(43), 'encerrado -', 'H5 a marca da próxima foto se encerra junto');
select pg_temp.agora('2027-09-01 12:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(array[pg_temp.foto(540), pg_temp.foto(541), pg_temp.na_lista(540)], array['expurgada', 'expurgada', '-'], 'H6 a rotina de hora em hora apaga');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(542), 'midia-perfil'), false, 'H7 a de caso aberto continua guardada');
update public.ocorrencia set resolvido_em = privado.agora(), resultado = 'Caso sintético encerrado' where id = pg_temp.id(942);
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(542), 'midia-perfil'), true, 'H8 fechado o caso, sai');
select is((select count(*)::int from privado.revisao_de_foto r
            where r.usuario_id in (pg_temp.id(40), pg_temp.id(43)) and r.decisao is not null and (r.decisao = 'recusada' or r.publicada_em is not null)), 0,
          'H9 o pedido encerrado pela exclusão não aparece na consulta do suporte, e o registro fica');
-- A casa: sai quem pediu, e ela ainda tem membro.
select privado.excluir_conta(pg_temp.id(44)) \g /dev/null
select is(array[pg_temp.pedido_de(44), pg_temp.vencida(544), pg_temp.na_lista(544)], array['aberto -', 'em_analise ', 'suporte']::text[],
          'H10 com outro membro, o pedido da casa e a foto dela ficam');
select is((pg_temp.abrir(544)::jsonb) ->> 'origem', 'suporte', 'H11 e a equipe decide');
select privado.excluir_conta(pg_temp.id(45)) \g /dev/null
select is(array[pg_temp.pedido_de(44), pg_temp.vencida(544), pg_temp.abrir(544)], array['encerrado -', 'em_analise true', 'conta_excluida midia_id'],
          'H12 sem membro nenhum, o pedido se encerra e a foto sai');

select pg_temp.agora('2033-01-01 10:00:00');
select privado.apagar_revisoes_de_foto_vencidas() \g /dev/null
select is((select count(*)::int from privado.revisao_de_foto), 0, 'F4 o registro sai 5 anos depois');
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'F5 o app não executa nada disto')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.fotos_para_pessoa()', 'privado.operacao_registrar_pedido_de_foto(uuid,timestamptz,uuid,uuid)', 'privado.operacao_abrir_foto(uuid,uuid)',
                    'privado.operacao_decidir_foto(uuid,text,text,text,uuid)', 'privado.publicar_foto_decidida(uuid)', 'privado.levar_foto_para_pessoa(uuid)',
                    'privado.caminho_para_a_equipe(uuid,uuid)']) f;
select ok(not bool_or(has_table_privilege(r, t, 'select')), 'F6 nem lê o registro')
  from unnest(array['anon', 'authenticated', 'service_role']) r, unnest(array['privado.revisao_de_foto', 'privado.revisao_de_foto_abertura']) t;
-- ── I. O que a tabela recusa sozinha, mesmo para quem escreve por fora das funções ──
select pg_temp.agora('2027-10-01 10:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(46), 'profissional', 'Conta sintética zq', 'c998-46@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
select pg_temp.poe(560, 46, 'aprovada');
-- Uma linha válida com as colunas do caso trocadas; devolve o código do erro, ou "entrou".
create function pg_temp.grava(troca jsonb) returns text language plpgsql as $$
begin
  insert into privado.revisao_de_foto (midia_id, usuario_id, origem, pedida_em, decisao, motivo, nota, decidida_em, recusa_de)
  select c.midia_id, pg_temp.id(46), coalesce(c.origem, 'suporte'), privado.agora(), c.decisao, c.motivo, c.nota, c.decidida_em, c.recusa_de
    from jsonb_to_record(troca) as c (midia_id uuid, origem text, decisao text, motivo text, nota text, decidida_em timestamptz, recusa_de uuid);
  return 'entrou';
exception when others then
  return sqlstate;
end $$;
select is(pg_temp.grava('{"origem": "outra"}'), '23514', 'I1 origem fora da lista');
select is(pg_temp.grava(jsonb_build_object('decisao', 'talvez', 'decidida_em', privado.agora())), '23514', 'I2 decisão fora da lista');
select is(pg_temp.grava(jsonb_build_object('motivo', 'porque_sim')), '23514', 'I3 motivo fora da lista');
select is(pg_temp.grava(jsonb_build_object('nota', repeat('a', 201))), '23514', 'I4 nota com mais de 200 caracteres');
select is(array[pg_temp.grava('{"decisao": "aprovada"}'), pg_temp.grava(jsonb_build_object('decidida_em', privado.agora()))],
          array['23514', '23514'], 'I5 decisão e hora da decisão andam juntas');
select is(array[pg_temp.grava(jsonb_build_object('midia_id', pg_temp.id(560))), pg_temp.grava(jsonb_build_object('midia_id', pg_temp.id(560)))],
          array['entrou', '23505'], 'I6 um pedido aberto por foto');
select is(array[pg_temp.grava('{"origem": "suporte_sem_arquivo"}'), pg_temp.grava('{"origem": "suporte_sem_arquivo"}')],
          array['entrou', '23505'], 'I7 uma marca da próxima foto por conta');

-- ── J. A foto que passou para a pessoa só o caminho da pessoa muda ────────────
select pg_temp.agora('2027-11-01 10:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'profissional', 'Conta sintética zq', 'c998-' || n || '@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'
  from unnest(array[47, 48, 49, 50, 51, 52, 53, 54]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[47, 48, 49, 50, 51, 52, 53, 54]) n;
-- Quantas linhas a conferência automática conseguiu mudar.
create function pg_temp.automatica(m int, para text) returns int language plpgsql as $$
declare n int;
begin
  update privado.midia set estado = para, atualizado_em = privado.agora() where id = pg_temp.id(m) and estado = 'em_analise';
  get diagnostics n = row_count;
  return n;
end $$;
select pg_temp.poe(647, 47, 'aprovada');
select pg_temp.poe(547, 47); select pg_temp.recusar(547); select pg_temp.pedir_nova(547);
select pg_temp.abrir(547) \g /dev/null
select is(array[pg_temp.automatica(547, 'aprovada'), pg_temp.automatica(547, 'recusada'), pg_temp.automatica(547, 'nao_publicada')], array[0, 0, 0],
          'J1 aberta pela equipe: a conferência automática não aprova, não recusa e não encerra');
select is(array[pg_temp.foto(547), pg_temp.foto(647)], array['em_analise', 'aprovada'], 'J2 a foto segue esperando, e a anterior segue no ar');
select pg_temp.decidir(547, 'aprovar') \g /dev/null
select is(array[pg_temp.automatica(547, 'recusada'), (pg_temp.foto(547) = 'em_analise')::int], array[0, 1],
          'J3 aprovada e ainda não publicada: a automática também não a recusa');
select is(privado.publicar_foto_decidida(pg_temp.id(547)), 'publicada', 'J4 e o caminho da pessoa publica');
select is(array[pg_temp.foto(547), pg_temp.foto(647)], array['aprovada', 'removida'], 'J5 só então a anterior sai');
-- Quem é dono apagar continua valendo.
select pg_temp.poe(548, 48); select pg_temp.recusar(548); select pg_temp.pedir_nova(548);
select pg_temp.abrir(548) \g /dev/null
select is(pg_temp.automatica(548, 'removida'), 1, 'J6 apagar a foto continua valendo');
-- Encerrar em lote com a moderação parada deixa a da pessoa como está.
select pg_temp.poe(549, 49); select pg_temp.recusar(549); select pg_temp.pedir_nova(549);
select pg_temp.abrir(549) \g /dev/null
update privado.moderacao_controle set parada = true, parada_motivo = 'manual';
select is(array[privado.encerrar_fotos_presas(array[pg_temp.id(549)]), (pg_temp.foto(549) = 'em_analise')::int], array[0, 1],
          'J7 o encerramento em lote pula a da pessoa, sem erro');
update privado.moderacao_controle set parada = false;
-- O link de quem abriu deixa de servir se a pessoa virou membro da casa da foto.
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(33), 'Casa Sintética 998 D', '99999999999', 'food_service', 'Rua Sintética 998', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(55), 'contratante', 'Conta sintética zq', 'c998-55@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'),
       (pg_temp.id(56), 'contratante', 'Equipe sintética zq', 'c998-56@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(56));
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(55), pg_temp.id(33), 'administrador');
select pg_temp.poe(555, 55, 'em_analise', pg_temp.id(33)); select pg_temp.recusar(555); select pg_temp.pedir_nova(555);
select pg_temp.abrir(555, 56) \g /dev/null
select is(privado.caminho_para_a_equipe(pg_temp.id(555), pg_temp.id(56)), 'equipe:perfil/998-555.jpg', 'J8 quem abriu vê');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(56), pg_temp.id(33), 'administrador');
select is(privado.caminho_para_a_equipe(pg_temp.id(555), pg_temp.id(56)), null, 'J9 virou membro da casa: o link não serve');

-- ── K. O reenvio se concede uma vez, e o arquivo que não serve não gasta a decisão ──
select pg_temp.agora('2027-12-01 10:00:00');
select pg_temp.poe(550, 50); select pg_temp.recusar(550);
select pg_temp.agora('2027-12-02 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
create temp table k1 as select pg_temp.pedido(50, '2027-12-02 09:00:00')::jsonb as j;
select pg_temp.agora('2027-12-03 12:00:00');
select is(privado.operacao_registrar_resposta_de_foto((select (j ->> 'pedido_id')::uuid from k1), '2027-12-03 11:00:00+00', pg_temp.id(20)), true,
          'K1 a primeira resposta vale');
select pg_temp.agora('2027-12-05 12:00:00');
create temp table k2 as select privado.operacao_registrar_resposta_de_foto((select (j ->> 'pedido_id')::uuid from k1), '2027-12-05 11:00:00+00', pg_temp.id(20))::text as r;
select is(array[(select r from k2),
                (select to_char(vale_ate at time zone 'UTC', 'DD HH24:MI') from privado.revisao_de_foto where id = (select (j ->> 'pedido_id')::uuid from k1))],
          array['false', '10 11:00'], 'K2 registrar outra vez não estende o prazo');
select is(pg_temp.enviar(50, 'marcada'), 'em_analise', 'K3 a foto enviada pela marca vai à pessoa');
-- O arquivo dela não serve.
select is(privado.recusar_foto_da_pessoa((select id from nova where k = 'marcada'), 'formato_invalido', 'formato_invalido'), 'recusada', 'K4 sai como formato inválido');
select is((select array[m.estado, m.motivo_codigo, to_char(m.expurgo_ate at time zone 'UTC', 'DD HH24:MI')] from privado.midia m where m.id = (select id from nova where k = 'marcada')),
          array['recusada', 'formato_invalido', '06 12:00'], 'K5 com 24 horas de prazo do arquivo');
select is((select count(*)::int from privado.revisao_de_foto where midia_id = (select id from nova where k = 'marcada') and (decisao is not null or encerrada_em is null)), 0,
          'K6 sem decisão registrada, e o pedido dela encerrado');
select is((select array_agg(concat_ws(' ', to_char(vale_ate at time zone 'UTC', 'DD HH24:MI'), (recusa_de is null)::text)) from privado.revisao_de_foto
            where usuario_id = pg_temp.id(50) and midia_id is null and encerrada_em is null), array['10 11:00 true'], 'K7 a marca volta, com o mesmo prazo');
select is(pg_temp.enviar(50, 'valida'), 'em_analise', 'K8 e a próxima foto vai à pessoa');
select is(pg_temp.filas_de('valida'), array[0, 1], 'K9 pela fila da pessoa');
-- Usada, a marca não se repete: a pessoa apaga a foto nova e escreve de novo sobre a mesma recusa.
update privado.midia set estado = 'removida' where id = (select id from nova where k = 'valida');
select is(pg_temp.pedido(50, '2027-12-02 09:00:00')::jsonb ->> 'resultado', 'reenvio_ja_concedido', 'K10 a mesma recusa não dá outra marca');
-- Vencida sem uso, também não.
select pg_temp.poe(551, 51); select pg_temp.recusar(551);
select pg_temp.agora('2027-12-06 13:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select pg_temp.pedido(51, '2027-12-05 13:00:00') \g /dev/null
select pg_temp.agora('2027-12-20 10:00:00');
create temp table k11 as select pg_temp.pedido(51, '2027-12-05 13:00:00')::jsonb ->> 'resultado' as r;
select is(array[(select r from k11),
                (select count(*)::text from privado.revisao_de_foto where usuario_id = pg_temp.id(51))], array['reenvio_ja_concedido', '1'],
          'K11 vencida a marca, o mesmo e-mail não cria outra');
-- A foto que entrou por uma marca e saiu sem decisão não gera outra marca.
select pg_temp.poe(552, 52); select pg_temp.recusar(552);
select pg_temp.agora('2027-12-21 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select pg_temp.pedido(52, '2027-12-21 09:00:00') \g /dev/null
select pg_temp.agora('2027-12-27 10:00:00');
select pg_temp.enviar(52, 'da_marca') \g /dev/null
select privado.recusar_foto_da_pessoa((select id from nova where k = 'da_marca'), 'formato_invalido', 'formato_invalido') \g /dev/null
select pg_temp.agora('2027-12-28 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.pedido(52, '2027-12-28 09:00:00')::jsonb ->> 'resultado', 'reenvio_ja_concedido', 'K12 a foto enviada por uma marca não gera outra');
select is(array[pg_temp.grava(jsonb_build_object('recusa_de', pg_temp.id(999))), pg_temp.grava(jsonb_build_object('recusa_de', pg_temp.id(999), 'origem', 'nova_analise'))],
          array['entrou', '23505'], 'K13 uma recusa, uma marca');

-- ── L. Todo apagamento passa duas vezes, e a marca não leva à fila automática ──
-- Os pedidos de apagamento da foto: quantos já venceram e quantos esperam os dez minutos.
create function pg_temp.apagamentos(alvo uuid) returns int[] language sql as $$
  select array[(count(*) filter (where q.vt <= clock_timestamp()))::int,
               (count(*) filter (where q.vt > clock_timestamp() + interval '9 minutes'))::int]
    from pgmq.q_expurgo_midia q where q.message ->> 'verificacao_id' = alvo::text
$$;
select pg_temp.agora('2028-01-10 10:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(57), 'profissional', 'Conta sintética zq', 'c998-57@frila.test', '1990-01-01', '2026-11-13', '2027-01-01'),
       (pg_temp.id(58), 'profissional', 'Conta sintética zq', 'c998-58@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
select pg_temp.poe(557, 57);
update privado.midia set estado = 'removida' where id = pg_temp.id(557);
select is(pg_temp.apagamentos(pg_temp.id(557)), array[0, 1], 'L1 apagada em análise: um segundo pedido, para dez minutos depois');
update privado.midia set estado = 'expurgada' where id = pg_temp.id(557);
select is(pg_temp.apagamentos(pg_temp.id(557)), array[0, 1], 'L2 confirmar o apagamento não cria outro');
-- Conta excluída com a foto esperando a pessoa: a rotina manda o pedido dela, e o segundo vem junto.
select pg_temp.poe(558, 58); select pg_temp.recusar(558); select pg_temp.pedir_nova(558);
select pg_temp.abrir(558) \g /dev/null
select privado.excluir_conta(pg_temp.id(58)) \g /dev/null
select pg_temp.agora('2028-01-10 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
select is(pg_temp.apagamentos(pg_temp.id(558)), array[1, 1], 'L3 excluída a conta, os dois pedidos: o de hoje e o atrasado');
select is(privado.validar_expurgo_midia_perfil(pg_temp.id(558), 'midia-perfil'), true, 'L4 a segunda passada é aceita pelo mesmo validador');
-- A foto que entrou pela marca, mesmo saindo como inválida, não tem caminho para a conferência automática.
select is(array[privado.midia_pode_pedir_nova_analise(m)::text, (pg_temp.filas_de('marcada'))[1]::text], array['false', '0'],
          'L5 a enviada pela marca nunca entra na fila automática')
  from privado.midia m where m.id = (select id from nova where k = 'marcada');

-- ── M. Os textos que a equipe envia, byte a byte como o Jurídico os escreveu ──
select pg_temp.agora('2028-03-01 10:00:00');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(59), 'profissional', 'Conta sintética zq', 'c998-59@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
select pg_temp.poe(559, 59); select pg_temp.recusar(559);
select pg_temp.agora('2028-03-02 11:00:00');
select privado.expurgar_midias_recusadas() \g /dev/null
create temp table m1 as select pg_temp.pedido(59, '2028-03-02 09:00:00')::jsonb as j;
select is((select j ->> 'responda_assim' from m1), 'Recebemos o seu pedido de revisão, mas o arquivo da foto já tinha sido apagado. Se quiser continuar, mande a foto de novo pelo app em até 7 dias. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.', 'M1 o convite, com o reenvio de uma vez só');
select privado.operacao_registrar_resposta_de_foto((select (j ->> 'pedido_id')::uuid from m1), '2028-03-02 10:00:00+00', pg_temp.id(20)) \g /dev/null
select pg_temp.agora('2028-03-04 12:00:00');
create temp table m2 as select pg_temp.pedido(59, '2028-03-02 09:00:00')::jsonb as j;
-- O prazo é de 7 dias da resposta, no horário de Brasília (10:00 UTC é 07:00).
select is((select j ->> 'responda_assim' from m2),
          replace('Você ainda pode mandar a foto de novo pelo app até [data e hora]. Esse reenvio vale uma vez. Uma pessoa da equipe vai olhar e decidir, sem a conferência automática. Não mande foto com nudez ou violência: nesse caso, a recusa fica mantida.', '[data e hora]', '09/03/2028 às 07:00'),
          'M2 já respondido e ainda aberto: a data e a hora do prazo, e não "em até 7 dias"');
select is(array[(select j ->> 'resultado' from m2), (select (j ? 'prazo_ate')::text from m2), (select (j ->> 'pedido_id' = (select j ->> 'pedido_id' from m1))::text from m2)],
          array['arquivo_ja_apagado', 'true', 'true'], 'M3 é o mesmo pedido');
select pg_temp.agora('2028-03-20 10:00:00');
select is(pg_temp.pedido(59, '2028-03-02 09:00:00')::jsonb ->> 'responda_assim', 'Recebemos a sua mensagem. Quando o arquivo da foto já foi apagado, o reenvio para uma pessoa da equipe vale uma vez para cada recusa, por até 7 dias. Para esta recusa, ele já foi usado ou o prazo acabou. Você pode mandar outra foto pelo app quando quiser. Se a conferência automática recusar, você pode pedir a revisão por uma pessoa em até 24 horas.', 'M4 usada ou vencida: o texto único');

select * from finish();
rollback;
