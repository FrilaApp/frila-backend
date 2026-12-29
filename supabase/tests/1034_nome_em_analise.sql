-- 1034_nome_em_analise.sql
--
-- O nome em análise (20261225389000): a equipe troca, devolve e retira. Ids `10340000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1034';
update privado.denuncia_urgente_chave set ligada = true where unica;
alter table public.ocorrencia alter column criada_em set default privado.agora();
-- O envio do alerta sai na hora, e a função de e-mail o confirma (20261225410000).
create function pg_temp.envia() returns trigger language plpgsql as $$
begin
  perform privado.confirmar_aviso_de_apagamento(new.message ->> 'codigo');
  return null;
end $$;
create trigger envio_na_hora after insert on pgmq.q_email for each row
  when (new.message ->> 'codigo' like 'apagamento_em_7_dias_%') execute function pg_temp.envia();
select plan(86);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10340000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.como(n int) returns void language sql as
  $$ select set_config('request.jwt.claims', case when n is null then '{}' else jsonb_build_object('sub', pg_temp.id(n), 'role', 'authenticated')::text end, true) $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1034.invalid', now(), now(), false, false
  from unnest(array[1, 3, 11, 12]) n;
-- 1: dona da casa; 3: equipe; 11: a profissional denunciada; 12: quem denuncia a profissional.
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta,
       case n when 11 then 'Zuleica Quirino Sintetica' else 'Conta Sintética' end,
       'p' || n || '@t1034.invalid', '+55619990034' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 11, 12]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)'), (pg_temp.id(112), pg_temp.id(12), 'POINT(-47.8822 -15.7852)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Cantina Quirino', '99999999999900', 'food_service', 'Rua Sintética 1034', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
-- Um turno já confirmado entre as duas.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por, publicado_em)
values (pg_temp.id(31), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 21:00+00', '2027-01-13 02:00+00',
  'Rua Sintética 1034', 'POINT(-47.9000 -15.8000)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético',
  'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00');
delete from public.posicao where vaga_id = pg_temp.id(31);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(331), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(431), pg_temp.id(331), 15000, 'pendente');

-- Onde o texto aparece: toda coluna de texto ou JSON do banco, fora a guarda.
create function pg_temp.onde(p_texto text) returns text[] language plpgsql as $$
declare r record; v_achou boolean; v text[] := '{}';
begin
  for r in select c.table_schema s, c.table_name t, c.column_name k
             from information_schema.columns c join information_schema.tables x using (table_schema, table_name)
            where x.table_type = 'BASE TABLE' and c.table_schema in ('public', 'privado', 'auth', 'pgmq')
              and c.data_type in ('text', 'character varying', 'jsonb', 'json', 'ARRAY', 'USER-DEFINED')
              and (c.table_schema, c.table_name) <> ('privado', 'conteudo_escondido') loop
    execute format('select exists (select 1 from %I.%I where %I::text ilike %L)', r.s, r.t, r.k, '%' || p_texto || '%') into v_achou;
    if v_achou then v := v || (r.s || '.' || r.t || '.' || r.k); end if;
  end loop;
  return array(select distinct unnest(v) order by 1);
end $$;

-- O que cada lado lê do outro.
create function pg_temp.leituras() returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.como(1);
  v := public.meus_turnos(null, null, pg_temp.id(21))::text || public.perfil_publico(pg_temp.id(111))::text;
  perform pg_temp.como(11);
  v := v || public.meus_turnos()::text || public.detalhe_vaga(pg_temp.id(31))::text || public.perfil_publico(pg_temp.id(21))::text;
  perform pg_temp.como(null);
  return v;
end $$;
select ok(pg_temp.leituras() like '%Zuleica%' and pg_temp.leituras() like '%Cantina Quirino%', 'A0: partida: cada lado lê o nome do outro');

select pg_temp.como(12);
create temp table p as select public.denunciar(alvo_tipo => 'profissional', alvo_id => pg_temp.id(111), motivo => 'violencia_mulher',
  relato => 'Relato sintético do caso de teste', chave => gen_random_uuid(), conteudo => 'nome', parece_menor => 'nao', papel => 'outra_pessoa') as r;
select pg_temp.como(11);
create temp table c as select public.denunciar(alvo_tipo => 'estabelecimento', alvo_id => pg_temp.id(21), motivo => 'violencia_mulher',
  relato => 'Outro relato sintético do caso', chave => gen_random_uuid(), conteudo => 'nome', parece_menor => 'nao', papel => 'outra_pessoa') as r;
select pg_temp.como(null);
select ok(pg_temp.leituras() like '%Zuleica%', 'A1: a denúncia sozinha não troca nada');
create function pg_temp.p() returns uuid language sql as $$ select (r ->> 'ocorrencia_id')::uuid from p $$;
create function pg_temp.c() returns uuid language sql as $$ select (r ->> 'ocorrencia_id')::uuid from c $$;
create function pg_temp.troca(oc uuid, acao text, novo text default null, op int default 3, motivo text default 'motivo sintético') returns jsonb
  language sql as $$ select privado.operacao_trocar_nome(oc, pg_temp.id(op), acao, motivo, novo) $$;
create function pg_temp.nome() returns text language sql as $$ select nome from public.usuario where id = pg_temp.id(11) $$;
create function pg_temp.casa() returns text language sql as $$ select nome from public.estabelecimento where id = pg_temp.id(21) $$;

select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar', op => 1) $$, '%sem_permissao%', 'B1: quem não é da equipe não troca');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1)), (pg_temp.id(12));
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar', op => 12) $$, '%sem_permissao%', 'B2: da equipe mas parte no caso não troca');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar', motivo => '  ') $$, '%campo_obrigatorio%', 'B3: sem motivo não troca');
savepoint gate;
select set_config('privado.retencao', 'on', true);
update public.ocorrencia set motivo = 'assedio' where id = pg_temp.p();
select set_config('privado.retencao', 'off', true);
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar') $$, '%ocorrencia_id%', 'B4: motivo comum não troca');
rollback to savepoint gate;
update privado.denuncia_detalhe set conteudo = 'nenhum' where ocorrencia_id = pg_temp.p();
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar') $$, '%ocorrencia_id%', 'B5: denúncia que não é sobre o nome não troca');
rollback to savepoint gate;
select set_config('privado.retencao', 'on', true);
update public.ocorrencia set motivo = 'assedio' where id = pg_temp.p();
select set_config('privado.retencao', 'off', true);
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select lives_ok($$ select pg_temp.troca(pg_temp.p(), 'trocar') $$, 'B6: caso separado troca, mesmo de motivo comum');
rollback to savepoint gate;
-- Um caso separado não se encerra; separado depois de encerrado, fica as duas coisas.
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.p();
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar') $$, '%denuncia_encerrada%', 'B7: caso separado já encerrado não troca');
rollback to savepoint gate;

create temp table t as select pg_temp.troca(pg_temp.p(), 'trocar') as r;
select pg_temp.troca(pg_temp.c(), 'trocar');
select is(array[pg_temp.nome(), pg_temp.casa()], array['Nome em análise', 'Nome em análise'], 'C1: troca o nome da pessoa e o da casa');
select is((select (r ->> 'turnos_confirmados_48h')::int from t), 1, 'C1b: a resposta conta os turnos confirmados das próximas 48 horas');
select throws_like($$ select privado.operacao_encerrar_denuncia(pg_temp.p(), 'justificativa sintética', pg_temp.id(3)) $$, '%nome_em_analise%',
  'C1c: com o nome trocado sem devolver nem retirar, o caso não se encerra');
select is(privado.vigiar_nomes_em_analise(), 0, 'J0: troca de agora não avisa');
select is(pg_temp.onde('Zuleica'), '{}'::text[], 'C2: o nome da pessoa não está em nenhuma outra coluna do banco');
select is(pg_temp.onde('Cantina Quirino'), '{}'::text[], 'C3: nem o da casa');
select ok(pg_temp.leituras() not like '%Quirino%' and pg_temp.leituras() like '%Nome em análise%', 'C4: nas leituras, também do turno confirmado, só o nome em análise');
select ok(privado.dados_do_email(pg_temp.p())::text not like '%Quirino%', 'C5: o e-mail gerado depois não traz o nome');
select is(privado.nome_curto(pg_temp.nome()), 'Nome em análise', 'C6: o nome curto não abrevia a frase');
select ok((select r::text not like '%Zuleica%' from t), 'C7: a resposta do comando não repete o original');
-- Coluna nova de nome em qualquer tabela reprova aqui: pode ser uma cópia que a troca não alcança.
select is(array(select table_schema || '.' || table_name || '.' || column_name from information_schema.columns
                 where table_schema in ('public', 'privado') and column_name ~ 'nome'
                   and table_name in (select table_name from information_schema.tables where table_type = 'BASE TABLE') order by 1),
          array['privado.aviso_sem_conta.nome', 'privado.aviso_sem_conta.perfil_nome', 'privado.regiao_administrativa_apelido.nome', 'public.categoria.nome', 'public.especialidade.nome', 'public.estabelecimento.nome', 'public.evento.nome',
                'public.funcao.nome', 'public.regiao_administrativa.nome', 'public.usuario.nome'],
          'C8: não há coluna com cópia do nome de pessoa ou casa');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'trocar') $$, '%nome_ja_trocado%', 'C9: não troca duas vezes');
select is((select count(*)::int from privado.troca_de_nome where operador_id = pg_temp.id(3) and motivo = 'motivo sintético'), 2, 'C10: cada troca fica anotada');

-- Devolver sem repor na tela: o original fica enquanto algo o segura.
create function pg_temp.original() returns text language sql as $$
  select string_agg(coalesce(original ->> 'nome', '-'), ',' order by escondido_em) from privado.conteudo_escondido
   where conteudo = 'nome' and referencia = pg_temp.id(11) $$;
create function pg_temp.exclui() returns void language sql as $$
  update public.usuario set nome = 'Conta encerrada', estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(11) $$;
create function pg_temp.troca_o_nome() returns void language sql as $$
  update public.usuario set nome = 'Nome Novo Sintetico' where id = pg_temp.id(11) $$;
create function pg_temp.fecha() returns void language sql as $$
  update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.p() $$;

-- Por padrão a rotina passa 16 dias depois da decisão, já vencido o prazo de contestar.
create function pg_temp.limpa(quando text default '2027-01-27 12:00:00+00') returns text language plpgsql as $$
begin
  perform set_config('frila.agora', quando, true);
  perform privado.apagar_conteudo_retirado_vencido();
  return pg_temp.original();
end $$;
create function pg_temp.outro() returns uuid language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.como(1);
  v := public.denunciar(alvo_tipo => 'profissional', alvo_id => pg_temp.id(111), motivo => 'violencia_mulher',
    relato => 'Outro relato sintético sobre o nome', chave => gen_random_uuid(), conteudo => 'nome', parece_menor => 'nao', papel => 'outra_pessoa');
  perform pg_temp.como(null);
  return (v ->> 'ocorrencia_id')::uuid;
end $$;
create function pg_temp.devolve() returns text language sql as $$
  select concat_ws('/', r ->> 'nome_nao_voltou', r ->> 'original_guardado', r ->> 'segurado') from (select pg_temp.troca(pg_temp.p(), 'devolver') as r) x $$;

savepoint trocado;
select pg_temp.troca(pg_temp.p(), 'devolver');
select is(pg_temp.nome(), 'Zuleica Quirino Sintetica', 'D1: devolver volta ao original');
select ok((select not original ? 'nome' from privado.conteudo_escondido where conteudo = 'nome' and referencia = pg_temp.id(11)), 'D2: devolvido, o original sai da guarda');
rollback to savepoint trocado;
update public.usuario set nome = 'Nome Novo Sintetico' where id = pg_temp.id(11);
select pg_temp.troca(pg_temp.p(), 'devolver');
select is(pg_temp.nome(), 'Nome Novo Sintetico', 'D3: nome mudado no meio vale');
rollback to savepoint trocado;
update public.usuario set nome = 'Conta encerrada', estado = 'anonimizada', anonimizado_em = privado.agora() where id = pg_temp.id(11);
select pg_temp.troca(pg_temp.p(), 'devolver');
select is(pg_temp.nome(), 'Conta encerrada', 'D4: conta excluída: nada volta');
rollback to savepoint trocado;

select pg_temp.exclui();
select is(pg_temp.devolve(), 'true/true/false', 'L1: conta excluída: a resposta diz que não voltou, e o próprio caso, aberto, não segura');
select is(array[pg_temp.nome(), pg_temp.original()], array['Conta encerrada', 'Zuleica Quirino Sintetica'], 'L2: até o prazo, o original fica');
select is(pg_temp.limpa(), '-', 'L3: vencido o prazo de contestar, a rotina apaga, sem contar 6 meses');
rollback to savepoint trocado;
select pg_temp.troca_o_nome();
select pg_temp.fecha();
select pg_temp.devolve();
select is(pg_temp.limpa(), '-', 'L4: nome novo e caso encerrado: sai na rotina seguinte');
rollback to savepoint trocado;

-- Cada um dos que seguram, e o último que acaba.
select pg_temp.troca_o_nome();
create temp table o as select pg_temp.outro() as id;
select is(pg_temp.devolve(), 'true/true/true', 'L5: outro caso aberto sobre o nome segura');
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L6: e a rotina não apaga');
update public.ocorrencia set resolvido_em = privado.agora() where id = (select id from o);
select is(pg_temp.limpa(), '-', 'L7: acabado o outro caso, sai na rotina seguinte');
rollback to savepoint trocado;

select pg_temp.troca_o_nome();
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select pg_temp.devolve();
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L8: caso separado segura, também o próprio');
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.p(), 'indicio', pg_temp.id(3), privado.agora(), 'motivo sintético');
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L9: com indício, segue segurado');
rollback to savepoint trocado;
select pg_temp.troca_o_nome();
select pg_temp.fecha();
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.p(), 'indicio', pg_temp.id(3), privado.agora(), 'motivo sintético');
select pg_temp.devolve();
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L10: separado e encerrado, sem o fim da marca, segura');
update privado.guarda_menor set comunicado_em = '2027-01-11', canal = 'canal sintetico', validado_em = '2027-01-12' where ocorrencia_id = pg_temp.p();
select is(pg_temp.limpa(), '-', 'L11: com o fim da marca, sai');
rollback to savepoint trocado;

select pg_temp.troca_o_nome();
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(11), 'oficio sintetico 1034', array['vaga'], pg_temp.id(3));
select pg_temp.devolve();
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L12: ordem de autoridade segura');
update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = pg_temp.id(3) where alvo_id = pg_temp.id(11);
select is(pg_temp.limpa(), '-', 'L13: encerrada a ordem, sai na rotina seguinte');
rollback to savepoint trocado;

select pg_temp.troca_o_nome();
select pg_temp.devolve();
select lives_ok($$ select privado.operacao_marcar_contestacao(pg_temp.p(), 'em_analise', 'quem denunciou contestou', pg_temp.id(3)) $$,
  'L14: quem denunciou contesta o "não se confirmou"');
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L15: contestação em análise segura');
select ok(not privado.operacao_marcar_contestacao(pg_temp.p(), 'respondida', 'contestação respondida', pg_temp.id(3)) ? 'apaga_a_partir_de',
  'L16: respondida, não há prazo de retirada a anunciar');
select is(pg_temp.limpa(), '-', 'L17: respondida, sai na rotina seguinte');
rollback to savepoint trocado;

-- Contestação nova só antes de a rotina passar pela devolução.
create temp table q (sql text);
insert into q values ($q$select privado.operacao_marcar_contestacao(pg_temp.p(), 'em_analise', 'contestação sintética', pg_temp.id(3))$q$);
select pg_temp.troca_o_nome();
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(11), 'oficio sintetico 1034', array['vaga'], pg_temp.id(3));
select pg_temp.devolve();
savepoint devolvida;
select pg_temp.limpa();
select throws_like((select sql from q), '%prazo_de_contestar_encerrado%', 'M1: depois da passagem não se abre contestação, mesmo com o original guardado');
rollback to savepoint devolvida;
select privado.operacao_marcar_contestacao(pg_temp.p(), 'em_analise', 'contestação sintética', pg_temp.id(3));
select pg_temp.limpa();
select lives_ok((select sql from q), 'M2: a já aberta se renova depois da passagem');
select lives_ok($$ select privado.operacao_marcar_contestacao(pg_temp.p(), 'respondida', 'contestação respondida', pg_temp.id(3)) $$,
  'M3: e se responde');
select throws_like((select sql from q), '%prazo_de_contestar_encerrado%', 'M4: respondida, não se abre outra');
rollback to savepoint trocado;

-- Separado, encerrado e ainda sem marca.
select pg_temp.troca_o_nome();
select pg_temp.fecha();
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select is(pg_temp.devolve(), 'true/true/true', 'L20: separado, encerrado e sem marca: segura');
select is(pg_temp.limpa(), 'Zuleica Quirino Sintetica', 'L21: e a rotina não apaga');
rollback to savepoint trocado;

-- Outro caso confirma a violação: vale o prazo dele.
select pg_temp.troca_o_nome();
select pg_temp.devolve();
create temp table o as select pg_temp.outro() as id;
select set_config('frila.agora', '2027-01-13 12:00:00+00', true);
select pg_temp.troca((select id from o), 'trocar');
select pg_temp.troca((select id from o), 'retirar');
select pg_temp.fecha();
update public.ocorrencia set resolvido_em = privado.agora() where id = (select id from o);
select is(pg_temp.limpa('2027-01-29 12:00:00+00'), 'Zuleica Quirino Sintetica,Nome Novo Sintetico', 'L18: outro caso confirmou: o original fica pelo prazo dele');
select set_config('frila.agora', '2027-07-08 12:00:00+00', true);
select privado.vigiar_contestacoes();
select is(pg_temp.limpa('2027-07-16 12:00:00+00'), '-,-', 'L19: vencido o prazo dele, os dois saem');
rollback to savepoint trocado;

select throws_like($$ select pg_temp.troca(pg_temp.p(), 'novo', 'Outro Nome') $$, '%nome_nao_retirado%', 'E0: nome novo só depois da retirada');
select pg_temp.troca(pg_temp.p(), 'retirar');
select is(pg_temp.nome(), 'Nome retirado', 'E1: retirado aparece a frase');
select is((select original ->> 'nome' from privado.conteudo_escondido where conteudo = 'nome' and referencia = pg_temp.id(11)),
          'Zuleica Quirino Sintetica', 'E2: a retirada não apaga o original');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'novo', 'Zuleica Quirino Sintetica') $$, '%campo_invalido%', 'E3: o nome novo não é o retirado');
select pg_temp.troca(pg_temp.p(), 'novo', 'Zu Sintetica');
select is(pg_temp.nome(), 'Zu Sintetica', 'E4: grava o nome que a pessoa escolheu');
create function pg_temp.guardado() returns int language sql as $$
  select count(*)::int from privado.conteudo_escondido where conteudo = 'nome' and referencia = pg_temp.id(11) and original ? 'nome' $$;
create function pg_temp.passa_a_limpeza(quando text) returns int language plpgsql as $$
begin
  -- O apagamento só sai 7 dias depois do aviso.
  perform set_config('frila.agora', (quando::timestamptz - interval '8 days')::text, true);
  perform privado.vigiar_contestacoes();
  perform set_config('frila.agora', quando, true);
  perform privado.apagar_conteudo_retirado_vencido();
  return pg_temp.guardado();
end $$;
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'F1: com o caso aberto, os 6 meses não apagam');
select lives_ok($$ select privado.operacao_encerrar_denuncia(pg_temp.p(), 'justificativa sintética', pg_temp.id(3)) $$, 'F1b: retirado, o caso se encerra');
select is(pg_temp.passa_a_limpeza('2027-07-10 12:00:00+00'), 1, 'F2: antes dos 6 meses o original fica');
create function pg_temp.contesta() returns jsonb language sql as $$
  select privado.operacao_marcar_contestacao(pg_temp.p(), 'em_analise', 'motivo sintético longo', pg_temp.id(3)) $$;
savepoint encerrado;

insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('conta', pg_temp.id(11), 'oficio sintetico 1034', array['vaga'], pg_temp.id(3));
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'G1: ordem de autoridade sobre a conta segura o nome');
rollback to savepoint encerrado;

-- Outro caso sobre o mesmo nome, aberto depois: o nome novo também é denunciado.
select set_config('frila.agora', '2027-03-01 12:00:00+00', true);
select pg_temp.como(1);
create temp table s as select public.denunciar(alvo_tipo => 'profissional', alvo_id => pg_temp.id(111), motivo => 'violencia_mulher',
  relato => 'Terceiro relato sintético do caso', chave => gen_random_uuid(), conteudo => 'nome', parece_menor => 'nao', papel => 'outra_pessoa') as r;
select pg_temp.como(null);
create function pg_temp.s() returns uuid language sql as $$ select (r ->> 'ocorrencia_id')::uuid from s $$;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(12) on conflict do nothing;
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'G2: outro caso aberto depois sobre o mesmo nome segura o original');
select throws_like($$ select pg_temp.troca(pg_temp.s(), 'devolver') $$, '%nome_troca_antiga%', 'G3: o caso novo, sem trocar, não mexe na retirada do anterior');
select lives_ok($$ select pg_temp.troca(pg_temp.s(), 'trocar') $$, 'G4: o segundo nome, depois de nome-novo, pode ser trocado');
savepoint segundo;
-- O caso antigo (p) depois de o novo (s) trocar: nada dele muda a guarda nem a tela.
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'devolver') $$, '%nome_troca_antiga%', 'G5: devolver o caso antigo, com o novo em análise, é recusado');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'retirar') $$, '%nome_troca_antiga%', 'G6: retirar pelo caso antigo também');
select pg_temp.troca(pg_temp.s(), 'devolver');
select lives_ok($$ select pg_temp.troca(pg_temp.p(), 'devolver') $$, 'G7: na outra ordem, devolvido o novo, o antigo responde');
select is(pg_temp.nome(), 'Zu Sintetica', 'G8: e o nome da tela é o segundo, devolvido');
rollback to savepoint segundo;
-- Depois de o novo retirar.
select pg_temp.troca(pg_temp.s(), 'retirar');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'novo', 'Outro Sintetico') $$, '%nome_troca_antiga%', 'G9: o caso antigo não grava o nome novo sobre a retirada do novo');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'devolver') $$, '%nome_troca_antiga%', 'G10: nem devolve');
select is(array[pg_temp.nome(), (select string_agg(original ->> 'nome', ',' order by escondido_em) from privado.conteudo_escondido
                                  where conteudo = 'nome' and referencia = pg_temp.id(11))],
          array['Nome retirado', 'Zuleica Quirino Sintetica,Zu Sintetica'], 'G11: os dois originais seguem guardados');
rollback to savepoint encerrado;
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 0, 'H1: passados os 6 meses o original é apagado');
rollback to savepoint encerrado;
-- Sem nome-novo antes da limpeza: a tela segue em "Nome retirado".
update public.usuario set nome = 'Nome retirado' where id = pg_temp.id(11);
select pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00');
select throws_like($$ select pg_temp.troca(pg_temp.p(), 'devolver') $$, '%original_apagado%', 'H3: sem o original, devolver é recusado');
select is((select decisao from privado.conteudo_escondido where conteudo = 'nome' and referencia = pg_temp.id(11)), 'retirar', 'H4: e a retirada fica como estava');
select is((pg_temp.troca(pg_temp.p(), 'novo', 'Zuleica Quirino Sintetica') ->> 'sem_original_para_comparar'), 'true', 'H5: o nome novo segue possível, sem comparar');
rollback to savepoint encerrado;

-- Caso separado de motivo comum: retirado e solto, o original também tem fim.
select set_config('privado.retencao', 'on', true);
update public.ocorrencia set motivo = 'assedio' where id = pg_temp.p();
select set_config('privado.retencao', 'off', true);
update privado.conteudo_escondido set regra = 'assedio', regra_aplicada = 'ofensa' where conteudo = 'nome' and referencia = pg_temp.id(11);
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 0, 'H2: retirada de motivo comum também apaga aos 6 meses');
rollback to savepoint encerrado;

update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'H8: retirada em caso separado, encerrado e sem marca, segura aos 6 meses');
rollback to savepoint encerrado;
-- Caso separado com criança: o fim é o da marca.
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values (pg_temp.p(), 'indicio', pg_temp.id(3), privado.agora(), 'motivo sintético');
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'H6: caso separado sem o fim da marca segura');
update privado.guarda_menor set comunicado_em = '2027-02-01', canal = 'canal sintetico', validado_em = '2027-02-02' where ocorrencia_id = pg_temp.p();
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 0, 'H7: com o fim da marca, o original sai');
rollback to savepoint encerrado;

-- A contestação em análise vale para o nome.
select lives_ok($$ select pg_temp.contesta() $$, 'I0: a contestação acha a retirada do nome');
select is(pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00'), 1, 'I1: contestação em análise segura o nome');
rollback to savepoint encerrado;
update privado.denuncia_detalhe set separada_em = privado.agora() where ocorrencia_id = pg_temp.p();
select throws_like($$ select pg_temp.contesta() $$, '%caso_separado%', 'I2: caso separado não se contesta');
rollback to savepoint encerrado;
select pg_temp.passa_a_limpeza('2027-07-12 12:00:00+00');
select throws_like($$ select pg_temp.contesta() $$, '%conteudo_apagado%', 'I3: apagado o original, não se abre contestação');
rollback to savepoint encerrado;

-- Troca sem decisão há mais de 24 horas (a da casa, desde 11/01).
select privado.verificar_saude();
select is((select count(*)::int from privado.alerta_emitido where codigo like 'nome\_sem\_decisao\_%'), 1,
  'J1: o vigia da saúde avisa a troca sem decisão há mais de 24 h');
select is(privado.vigiar_nomes_em_analise(), 0, 'J2: e uma vez por dia');
select pg_temp.troca(pg_temp.c(), 'devolver');
select set_config('frila.agora', '2027-07-20 12:00:00+00', true);
select is(privado.vigiar_nomes_em_analise(), 0, 'J3: decidida, não avisa');

select throws_ok($$ insert into privado.troca_de_nome (escondido_id, ocorrencia_id, acao, operador_id, motivo)
  select id, pg_temp.p(), 'apagar', pg_temp.id(3), 'x' from privado.conteudo_escondido where conteudo = 'nome' limit 1 $$,
  '23514', null, 'K1: a anotação só aceita as quatro ações');

select * from finish();
rollback;
