-- O prazo da resposta sobre a vaga (20261225436000). Um caso por trava. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(23);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('1082' || lpad(n::text, 4, '0') || '-0000-4000-8000-000000000000')::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1082.invalid', now(), now(), false, false
  from unnest(array[3, 6, 21, 34, 35]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 30 then 'profissional' else 'contratante' end::perfil_conta, 'Conta Sintética', 'p' || n || '@t1082.invalid',
       '+5561999082' || lpad(n::text, 3, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[3, 6, 21, 34, 35]) n;
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(121), pg_temp.id(21), 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(6));
update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = pg_temp.id(3) where encerrada_em is null;

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(44), 'Casa Sintética', '99999999999943', 'food_service', 'Rua Sintética 1082', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.id(34), pg_temp.id(44), 'administrador'), (pg_temp.id(35), pg_temp.id(44), 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(511), pg_temp.id(44), (select id from public.funcao where nome = 'garçom'), privado.agora() + interval '2 days',
       privado.agora() + interval '2 days 4 hours', 'Rua Sintética 1082, sala 1', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1,
       true, false, false, 'Recebe Sintético', 'Traje', 'Observação', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(34), privado.agora();
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select pg_temp.id(621), id, 'cumprida', pg_temp.id(121), privado.agora(), inicio_em, fim_em from public.vaga where id = pg_temp.id(511);
insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, verificacao, valor_acordado_centavos)
values (pg_temp.id(921), pg_temp.id(621), privado.agora(), 'geolocalizado', 50, 'verificado', 15000);
-- A rotina prende os pedidos de autoridade mesmo quando só há resposta vencida. Antes de qualquer comando da equipe.
create function pg_temp.presa_a_tabela() returns boolean language sql as $$
  select exists (select 1 from pg_locks l where l.pid = pg_backend_pid() and l.granted and l.mode = 'ShareLock'
                    and l.relation = 'privado.ordem_de_autoridade'::regclass) $$;
savepoint trava_das_ordens;
insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em)
values (pg_temp.id(511), 'sim', 'nao', pg_temp.id(3), privado.agora() - interval '6 years');
create temp table antes as select pg_temp.presa_a_tabela() as presa;
select privado.apagar_respostas_sobre_a_vaga_vencidas() \g /dev/null
select is((select presa from antes)::text || ' ' || pg_temp.presa_a_tabela()::text, 'false true', 'F1');
rollback to savepoint trava_das_ordens;
select privado.operacao_moderar_conteudo(pg_temp.id(511), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) \g /dev/null
update privado.regra_da_decisao set regra = 'crianca'
 where ocorrencia_id in (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(511));
select privado.excluir_conta(pg_temp.id(34)) \g /dev/null
select pg_temp.agora('2027-01-12 12:00:00');
select privado.operacao_marcar_endereco_da_vaga(pg_temp.id(511), 'Motivo sintético do teste', pg_temp.id(3), true) \g /dev/null
select privado.operacao_responder_sobre_a_vaga(pg_temp.id(511), 'sim', 'nao', pg_temp.id(3)) \g /dev/null

-- As duas anotações, a da resposta e a da marcação, e o que cada uma espera.
create temp table anotacoes as
  select o.id from public.ocorrencia o join privado.ocorrencia_de_resposta x on x.ocorrencia_id = o.id where x.vaga_id = pg_temp.id(511);
create function pg_temp.prazos() returns text language sql as $$
  select coalesce(string_agg(distinct concat_ws(' ', p.classe, coalesce(p.espera, 'vence ' || to_char(p.vence_em at time zone 'UTC', 'YYYY-MM-DD'))), ';'), 'nenhuma')
    from anotacoes a cross join lateral privado.prazo_da_ocorrencia(a.id) p $$;
-- O que a rotina apaga agora, e o que sobra.
create function pg_temp.roda() returns text language plpgsql as $$
declare n integer;
begin
  n := privado.apagar_respostas_sobre_a_vaga_vencidas();
  return n || ' ' || (select count(*) from privado.resposta_sobre_a_vaga where vaga_id = pg_temp.id(511));
end $$;

select is((select count(*)::int from anotacoes), 2, 'L1');
-- O endereço e o nome saem da vaga e de onde estavam guardados.
create function pg_temp.tira_o_texto() returns void language plpgsql as $$
begin
  perform set_config('privado.retencao', 'on', true);
  update public.vaga set local = 'Texto não disponível', responsavel_local = 'Texto não disponível' where id = pg_temp.id(511);
  delete from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(511);
  delete from privado.endereco_da_vaga_ocultado where vaga_id = pg_temp.id(511);
  update privado.conteudo_escondido set apagado_em = privado.agora(), original = '{}' where referencia = pg_temp.id(511);
  update privado.vaga_ocultada set apagado_em = privado.agora(), endereco_apagado_em = privado.agora() where vaga_id = pg_temp.id(511);
  perform set_config('privado.retencao', 'off', true);
end $$;

savepoint apuracao;
select pg_temp.tira_o_texto() \g /dev/null
select pg_temp.agora('2033-01-12 12:00:00');
select is(pg_temp.roda() || ' ' || pg_temp.prazos(), '0 1 resposta_sobre_a_vaga vaga_presa', 'C4');
rollback to savepoint apuracao;

-- Corrigida a classificação por duas pessoas, sobra o prazo.
select privado.operacao_corrigir_classificacao(x.ocorrencia_id, 'contato', 'Correção sintética do teste', quem)
  from privado.vaga_ocultada x, unnest(array[pg_temp.id(6), pg_temp.id(3)]) with ordinality q (quem, n)
 where x.vaga_id = pg_temp.id(511) order by q.n \g /dev/null
-- A apuração se encerra: sai a guarda do material.
set local privado.retencao = 'on';
delete from privado.guarda_do_classificado g
 where g.alvo in (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(511));
set local privado.retencao = 'off';
-- O endereço e o nome ainda estão lá: passados os 5 anos, nada sai.
savepoint ainda_na_vaga;
select pg_temp.agora('2033-01-12 12:00:00');
select is(pg_temp.prazos(), 'resposta_sobre_a_vaga dado_na_vaga', 'A1');
select is(pg_temp.roda(), '0 1', 'A2');
select is((select endereco_no_problema from privado.vaga_ocultada where vaga_id = pg_temp.id(511)), true, 'A3');
rollback to savepoint ainda_na_vaga;
select pg_temp.tira_o_texto() \g /dev/null

select pg_temp.agora('2032-01-12 11:00:00');
select is(pg_temp.roda(), '0 1', 'B1');
select is(pg_temp.prazos(), 'resposta_sobre_a_vaga vence 2032-01-12', 'B2');
-- Antes de o prazo vencer não se pergunta o que prende.
savepoint cedo;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('vaga', pg_temp.id(511), 'Ofício sintético', array['vaga'], pg_temp.id(3));
select is(pg_temp.prazos(), 'resposta_sobre_a_vaga vence 2032-01-12', 'B7');
rollback to savepoint cedo;
select pg_temp.agora('2033-01-12 12:00:00');
savepoint livre;
select is(pg_temp.roda(), '1 0', 'B3');
select is((select endereco_no_problema from privado.vaga_ocultada where vaga_id = pg_temp.id(511)), true, 'B4');
select is((select count(*)::int from privado.vagas_sem_resposta() x where x::text like '%' || pg_temp.id(511) || '%'), 0, 'B5');
rollback to savepoint livre;

-- Cada trava, sozinha.
savepoint nao_voltou;
insert into privado.conteudo_escondido (conteudo, referencia, original, nao_voltou)
values ('texto_vaga', pg_temp.id(511), '{}',
        jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('id', pg_temp.id(511), 'local', 'Rua Sintética'))));
update privado.conteudo_escondido set devolvido_em = privado.agora() where referencia = pg_temp.id(511);
select is(pg_temp.roda() || ' ' || pg_temp.prazos(), '0 1 resposta_sobre_a_vaga dado_na_vaga', 'B6');
rollback to savepoint nao_voltou;
savepoint trava;
insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, criada_por)
values ('vaga', pg_temp.id(511), 'Ofício sintético', array['vaga'], pg_temp.id(3));
select is(pg_temp.roda() || ' ' || pg_temp.prazos(), '0 1 resposta_sobre_a_vaga vaga_presa', 'C1');
rollback to savepoint trava;
insert into public.ocorrencia (tipo, autor_id, turno_id, motivo, relato, origem)
values ('denuncia', pg_temp.id(21), pg_temp.id(921), 'outro', 'Relato sintético', 'app');
select is(pg_temp.roda() || ' ' || pg_temp.prazos(), '0 1 resposta_sobre_a_vaga vaga_presa', 'C2');
rollback to savepoint trava;
insert into privado.contestacao_da_vaga_escondida (vaga_id, protocolo, ate, chegou_em)
values (pg_temp.id(511), (select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(511)), privado.agora() + interval '30 days', privado.agora());
select is(pg_temp.roda() || ' ' || pg_temp.prazos(), '0 1 resposta_sobre_a_vaga vaga_presa', 'C3');
rollback to savepoint trava;
-- A anotação antiga segue o mesmo prazo, também sem a ligação à vaga e sem o motivo.
savepoint antiga;
delete from privado.ocorrencia_de_resposta where ocorrencia_id in (select id from anotacoes);
select is((select string_agg(p.classe, ';') from anotacoes a join public.ocorrencia o on o.id = a.id
             cross join lateral privado.prazo_da_ocorrencia(a.id) p where o.resultado = 'Endereço conferido pela Equipe Frila na vaga escondida.'),
          'resposta_sobre_a_vaga', 'D1');
rollback to savepoint antiga;

-- A rotina diária chama o passo, e as anotações saem com a ligação.
select is((select count(*)::int from privado.ocorrencias_vencidas() v join anotacoes a on a.id = v.ocorrencia_id where v.presa_por is null), 2, 'E1');
select privado.executar_retencao_diaria() \g /dev/null
select is((select count(*)::int from privado.resposta_sobre_a_vaga where vaga_id = pg_temp.id(511)), 0, 'E2');
select is((select count(*)::int from public.ocorrencia o join anotacoes a on a.id = o.id), 0, 'E3');
select is((select count(*)::int from privado.ocorrencia_de_resposta where vaga_id = pg_temp.id(511)), 0, 'E4');
select is(has_table_privilege('authenticated', 'privado.ocorrencia_de_resposta', 'select'), false, 'P1');
select is(has_function_privilege('authenticated', 'privado.apagar_respostas_sobre_a_vaga_vencidas()', 'execute'), false, 'P2');

select * from finish();
rollback;
