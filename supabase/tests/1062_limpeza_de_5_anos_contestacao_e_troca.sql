-- 1062_limpeza_de_5_anos_contestacao_e_troca.sql
--
-- A limpeza de 5 anos conta também da última resposta a uma contestação, corta a contestação e a troca de nome do que só o
-- sistema segura, e a rotina guarda o resultado em números (20261225423000). Ids `10620000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1062';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(30);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10620000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-10 12:00:00+00', true);

-- A base é a do teste: o que o banco local já trouxe de fora sai do caminho, só dentro desta transação. Sem gatilho nem
-- cascata, para a saída de um registro não mexer em outro.
set local session_replication_role = 'replica';
delete from privado.conteudo_escondido;
delete from privado.contestacao_da_retirada;
delete from privado.troca_de_nome;
delete from privado.guarda_da_apuracao;
delete from privado.resultado_da_rotina;
set local session_replication_role = 'origin';

-- 1 é da casa, 3 é da equipe; 11 a 30 publicaram, um por caso. 14, 15 e 16 estão com o nome retirado.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1062.invalid', now(), now(), false, false
  from unnest(array[1, 3] || array(select generate_series(11, 30))) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n = 1 then 'contratante' else 'profissional' end::public.perfil_conta,
       case when n in (14, 15, 16) then 'Nome retirado' else 'Conta Sintética' end,
       'p' || n || '@t1062.invalid', '+55619990062' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3] || array(select generate_series(11, 30))) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from generate_series(11, 30) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(50), 'Casa Sintética 1062', '99999999999962', 'food_service', 'Rua Sintética 1062', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(50), 'administrador');

-- Um registro decidido no começo. `k` é o número do caso e de quem publicou.
create function pg_temp.registro(k int, decisao text, original jsonb default '{}', devolvido boolean default true,
                                 conteudo text default 'texto_perfil', referencia uuid default null)
returns uuid language plpgsql as $$
begin
  insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
    decidido_em, decidido_por, devolvido_em)
  values (pg_temp.id(200 + k), conteudo, coalesce(referencia, pg_temp.id(100 + k)), original, '2027-01-09 12:00+00', decisao,
          case when decisao = 'retirar' then 'ofensa' end, 'Motivo sintético da decisão', '2027-01-10 12:00+00', pg_temp.id(3),
          case when devolvido then '2027-01-10 12:00+00'::timestamptz end);
  return pg_temp.id(200 + k);
end $$;
create function pg_temp.contestacao(k int, respondida timestamptz) returns void language sql as $$
  insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo, respondida_em, respondida_por, historico)
  values (pg_temp.id(200 + k), '2027-02-09 12:00+00', '2027-01-10 12:00+00', pg_temp.id(3), 'Contestação sintética', respondida,
          case when respondida is not null then pg_temp.id(3) end, '[{"motivo": "Contestação anterior sintética"}]')
$$;
create function pg_temp.troca(k int) returns void language sql as $$
  insert into privado.troca_de_nome (escondido_id, ocorrencia_id, acao, operador_id, motivo, em)
  select pg_temp.id(200 + k), pg_temp.id(900 + k), a, pg_temp.id(3), 'Motivo sintético da troca', '2027-01-10 12:00+00'
    from unnest(array['trocar', 'retirar']) a
$$;
create function pg_temp.segura(k int) returns text language sql as $$ select privado.o_que_segura_a_decisao(pg_temp.id(200 + k)) $$;
create function pg_temp.existe(k int) returns boolean language sql as
  $$ select exists (select 1 from privado.conteudo_escondido where id = pg_temp.id(200 + k)) $$;
-- Contestações, trocas com motivo ou autor, e trocas ao todo.
create function pg_temp.guardado(k int) returns text language sql as $$
  select (select count(*) from privado.contestacao_da_retirada where escondido_id = pg_temp.id(200 + k)) || ' '
      || (select count(*) from privado.troca_de_nome
           where escondido_id = pg_temp.id(200 + k) and (motivo <> 'Expurgado (LGPD)' or operador_id is not null)) || ' '
      || (select count(*) from privado.troca_de_nome where escondido_id = pg_temp.id(200 + k))
$$;
-- O lugar de cada linha do caso: toda escrita cria outra versão dela, em outro lugar, também na mesma transação.
create function pg_temp.versao(k int) returns text language sql as $$
  select string_agg(v, ',' order by v) from (
    select ctid::text as v from privado.conteudo_escondido where id = pg_temp.id(200 + k)
    union all select 't' || ctid::text from privado.troca_de_nome where escondido_id = pg_temp.id(200 + k)) x
$$;

-- ── A resposta conta ─────────────────────────────────────────────────────────
-- 11: respondida há pouco. 12: respondida há mais de 5 anos. 13: respondida há 5 anos exatos. 17: a um segundo disso.
select pg_temp.registro(k, 'manter') from unnest(array[11, 12, 13, 17]) k;
select pg_temp.contestacao(11, '2031-01-10 12:00+00'), pg_temp.contestacao(12, '2027-01-20 12:00+00'),
       pg_temp.contestacao(13, '2027-02-01 12:00:00+00'), pg_temp.contestacao(17, '2027-02-01 12:00:01+00');

-- ── Segurado só pelo sistema ─────────────────────────────────────────────────
-- 14: nome ainda provisório, com contestação respondida e trocas. 15: o mesmo, com o motivo já cortado antes e as trocas
-- não. 18: código que só vale para quem publicou, com contestação respondida.
select pg_temp.registro(k, 'retirar', '{"casa": false}', false, 'nome', pg_temp.id(k)) from unnest(array[14, 15]) k;
select pg_temp.contestacao(14, '2027-01-15 12:00+00'), pg_temp.troca(14), pg_temp.troca(15);
update privado.conteudo_escondido set decisao_motivo = 'Expurgado (LGPD)', decidido_por = null where id = pg_temp.id(215);
select pg_temp.registro(18, 'retirar', '{}', false);
insert into privado.codigo_de_texto (codigo, escondido_id, so_do_autor) values (repeat('c', 64), pg_temp.id(218), true);
select pg_temp.contestacao(18, '2027-01-15 12:00+00');

-- ── Prova e sistema no mesmo registro ────────────────────────────────────────
-- 16: nome provisório e contestação ainda aberta. 19: código só de quem publicou e ordem sobre a conta.
select pg_temp.registro(16, 'retirar', '{"casa": false}', false, 'nome', pg_temp.id(16));
select pg_temp.contestacao(16, null), pg_temp.troca(16);
select pg_temp.registro(19, 'retirar', '{}', false);
insert into privado.codigo_de_texto (codigo, escondido_id, so_do_autor) values (repeat('d', 64), pg_temp.id(219), true);
select pg_temp.contestacao(19, '2027-01-15 12:00+00');
select privado.operacao_marcar_ordem('conta', pg_temp.id(19), 'oficio sintetico 1062', null, pg_temp.id(3), array['vaga']) \g /dev/null

-- ── A resposta recente junto de outro motivo ─────────────────────────────────
-- 23: código só de quem publicou. 24: ordem sobre a conta. Os dois com contestação respondida há pouco.
select pg_temp.registro(23, 'retirar', '{}', false);
insert into privado.codigo_de_texto (codigo, escondido_id, so_do_autor) values (repeat('e', 64), pg_temp.id(223), true);
select pg_temp.contestacao(23, '2031-01-10 12:00+00');
select pg_temp.registro(24, 'retirar', '{}', false);
select pg_temp.contestacao(24, '2031-01-10 12:00+00');
select privado.operacao_marcar_ordem('conta', pg_temp.id(24), 'oficio sintetico 1062 b', null, pg_temp.id(3), array['vaga']) \g /dev/null

-- ── Uma cópia ainda suja, sozinha, segura ────────────────────────────────────
-- A vaga 61 já está limpa; a 62, republicada dela, não.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(50), (select id from public.funcao where nome = 'garçom'), '2026-12-12 21:00+00', '2026-12-13 02:00+00',
       'Expurgado (LGPD)', privado.ponto_expurgado(), 'Plano Piloto', 15000, 1, true, false, false, 'Expurgado (LGPD)', null,
       'urgencia', 'encerrada', gen_random_uuid(), pg_temp.id(1), '2026-12-10 12:00+00'
  from unnest(array[61, 62]) v;
update public.vaga set republicada_de = pg_temp.id(61) where id = pg_temp.id(62);
select pg_temp.registro(20, 'retirar', '{}', false, 'texto_vaga', pg_temp.id(61));
-- A retirada mexe no que está na vaga. A anonimização dos 5 anos deixa a 61 limpa; a 62 segue com endereço e nome.
delete from privado.endereco_da_vaga_ocultado where vaga_id in (pg_temp.id(61), pg_temp.id(62));
delete from privado.texto_da_vaga_ocultado where vaga_id in (pg_temp.id(61), pg_temp.id(62));
update public.vaga set local = 'Expurgado (LGPD)', responsavel_local = 'Expurgado (LGPD)', observacoes = null, traje = null,
                       ponto = privado.ponto_expurgado() where id = pg_temp.id(61);
update public.vaga set local = 'Rua Sintética 1062', responsavel_local = 'Recebe Sintético', ponto = 'POINT(-47.8822 -15.7942)'
 where id = pg_temp.id(62);

select set_config('frila.agora', '2032-02-01 12:00:00+00', true);

select is(pg_temp.segura(11) || ' ' || pg_temp.segura(17), 'resposta_recente resposta_recente',
  'A1: a resposta a uma contestação há menos de 5 anos segura');
select is(coalesce(pg_temp.segura(12), '-') || ' ' || coalesce(pg_temp.segura(13), '-'), '- -',
  'A2: com 5 anos da resposta, já não segura');
select is(pg_temp.segura(14) || ' ' || pg_temp.segura(18), 'nome_provisorio codigo_so_do_autor', 'A3: o que só o sistema segura');
select is(pg_temp.segura(16) || ' ' || pg_temp.segura(19), 'contestacao ordem_de_autoridade', 'A4: a prova vem antes do sistema');
select is(pg_temp.segura(20), 'vaga_no_banco', 'A5: a cópia que ainda não está limpa segura sozinha');
select is(pg_temp.segura(23) || ' ' || pg_temp.segura(24), 'resposta_recente ordem_de_autoridade',
  'A6: a resposta recente vem antes do que só o sistema segura, e depois da ordem');

select privado.apagar_decisoes_vencidas() \g /dev/null

select is(array[pg_temp.existe(11), pg_temp.existe(17), pg_temp.existe(12), pg_temp.existe(13)],
  array[true, true, false, false], 'B1: fica o respondido há pouco, e sai o que tem 5 anos da resposta');
select is(pg_temp.guardado(11), '1 0 0', 'B2: o que a resposta segura fica inteiro');
select is((select decisao_motivo from privado.conteudo_escondido where id = pg_temp.id(223)) || ' ' || pg_temp.guardado(23),
  'Motivo sintético da decisão 1 0 0', 'B3: a resposta recente guarda o motivo e a contestação do que o sistema segura');
select is(pg_temp.guardado(14), '0 0 2', 'C1: a contestação sai, e a troca de nome perde o motivo e quem trocou');
select is((select string_agg(concat_ws(' ', acao, ocorrencia_id::text, to_char(em at time zone 'UTC', 'YYYY-MM-DD')), ', ' order by ordem)
             from privado.troca_de_nome where escondido_id = pg_temp.id(214)),
  'trocar ' || pg_temp.id(914) || ' 2027-01-10, retirar ' || pg_temp.id(914) || ' 2027-01-10',
  'C2: e ficam a ação, a data, a ordem e as ligações');
select is(pg_temp.guardado(15), '0 0 2', 'C3: o registro já cortado antes também perde o que ficou nas trocas');
select is(pg_temp.guardado(18), '0 0 0', 'C4: a contestação sai de qualquer registro que só o sistema segura');
select is(pg_temp.guardado(16) || ', ' || pg_temp.guardado(19), '1 2 2, 1 0 0', 'C5: o que é prova fica inteiro, também o que o sistema segura');

create temp table versoes as select pg_temp.versao(14) as a, pg_temp.versao(15) as b;
select privado.apagar_decisoes_vencidas() \g /dev/null
select is((select pg_temp.versao(14) || ' ' || pg_temp.versao(15)), (select a || ' ' || b from versoes),
  'C6: a segunda passagem não atualiza linha nenhuma');

-- A cópia limpa, nada mais segura por ela.
update public.vaga set local = 'Expurgado (LGPD)', responsavel_local = 'Expurgado (LGPD)', observacoes = null, traje = null,
                       ponto = privado.ponto_expurgado() where id = pg_temp.id(62);
select is(pg_temp.segura(20), null, 'D1: limpa a cópia, ela já não segura');

-- ── O resultado da rotina, em números ────────────────────────────────────────
insert into privado.resultado_da_rotina (executada_em, passos)
values (privado.agora() - interval '31 days', '{"velho": 1}'), (privado.agora() - interval '29 days', '{"recente": 1}');
create temp table rotina as select privado.executar_retencao_diaria() as r;
create temp table guardado as select passos from privado.resultado_da_rotina order by id desc limit 1;
select ok((select passos ? 'decisoes_escondidas_vencidas' from guardado)
          and (select passos -> 'decisoes_escondidas_vencidas' from guardado)
              = (select r -> 'decisoes_escondidas_vencidas' from rotina), 'E1: fica quantos cada passo tirou');
select is((select count(*)::int from guardado, jsonb_each(passos) e
            where jsonb_typeof(e.value) not in ('number', 'object')
               or exists (select 1 from jsonb_each(case when jsonb_typeof(e.value) = 'object' then e.value else '{}' end) f
                           where jsonb_typeof(f.value) <> 'number')), 0, 'E2: só números, também dentro dos passos');
select is((select passos ->> 'falhas' from guardado) || ' ' || ((select passos from guardado) ? 'executado_em')::text, '0 false',
  'E3: das falhas fica a quantidade, e a hora não entra entre os passos');
select is((select string_agg(k, ' ' order by k) from privado.resultado_da_rotina, jsonb_object_keys(passos) k where k in ('velho', 'recente')),
  'recente', 'E4: o que passou de 30 dias sai');

-- ── Quem chama ───────────────────────────────────────────────────────────────
select is((select count(*)::int from unnest(array['anon', 'authenticated']) papel
            where has_table_privilege(papel, 'privado.resultado_da_rotina', 'select')
               or has_function_privilege(papel, 'privado.guardar_resultado_da_rotina(jsonb)', 'execute')), 0,
  'F1: o app não lê nem grava o resultado');
select ok(has_table_privilege('service_role', 'privado.resultado_da_rotina', 'select')
          and not has_table_privilege('service_role', 'privado.resultado_da_rotina', 'insert, update, delete, truncate'),
  'F1b: o serviço só lê');
select ok((select relrowsecurity from pg_class where oid = 'privado.resultado_da_rotina'::regclass), 'F2: a tabela nasce com RLS');
select ok(position('privado.guardar_resultado_da_rotina(v_resultado)' in prosrc) > 0, 'F3: a rotina diária guarda o resultado')
  from pg_proc where oid = 'privado.executar_retencao_diaria()'::regprocedure;

-- ── Os totais não desfazem a noite ───────────────────────────────────────────
-- A gravação dos totais passa a falhar; há um registro vencido esperando a rotina e um total antigo para sair.
alter table privado.resultado_da_rotina add constraint falha_forcada_no_1062 check (false) not valid;
select pg_temp.registro(21, 'manter');
select set_config('frila.agora', '2032-03-10 12:00:00+00', true);
delete from privado.falha_execucao where origem = 'executar_retencao_diaria';
select lives_ok($$ select privado.executar_retencao_diaria() $$, 'G1: sem conseguir guardar, a rotina termina');
select ok(not pg_temp.existe(21), 'G2: e o que ela apagou continua apagado');
select is((select count(*)::int from privado.resultado_da_rotina where executada_em < privado.agora() - interval '30 days'), 0,
  'G3: os totais antigos saem mesmo sem a gravação nova');
select is((select string_agg(codigo, ' ') from privado.falha_execucao where origem = 'executar_retencao_diaria'),
  'resultado_nao_guardado', 'G4: a falha fica registrada');

-- Agora o registro da falha também falha.
create or replace function privado.registrar_falha_execucao(p_origem text, p_codigo text, p_detalhes jsonb default null)
returns uuid language plpgsql as $$ begin raise exception 'falha forçada no 1062'; end $$;
select pg_temp.registro(22, 'manter');
select lives_ok($$ select privado.executar_retencao_diaria() $$, 'G5: nem a falha do registro da falha derruba a rotina');
select ok(not pg_temp.existe(22), 'G6: e o que ela apagou continua apagado');

select * from finish();
rollback;
