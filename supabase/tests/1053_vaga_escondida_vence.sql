-- 1053_vaga_escondida_vence.sql
--
-- A vaga inteira escondida vence em 6 meses (20261225399000). Sem denúncia, espera o fim do turno; o endereço fica com o
-- turno; o que segura, segura. Ids `10530000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1053';
set local frila.problema_no_endereco = 'nao';
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(33);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10530000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 publica pela casa 21; 3 é da equipe; 4 é da equipe e da casa; 5 também publica; 6 publica pela casa 22; 11 a 14
-- trabalham; 22 denuncia.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1053.invalid', now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 6, 11, 12, 13, 22]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1053.invalid', '+55619990053' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 4, 5, 6, 11, 12, 13, 22]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 22]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '999999999999' || n, 'food_service', 'Rua Sintética 1053', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(u), pg_temp.id(c), 'administrador' from (values (1, 21), (4, 21), (5, 21), (6, 22)) v (u, c);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(v.casa), (select id from public.funcao where nome = 'garçom'), v.fim - interval '4 hours', v.fim,
       'Rua Sintética 1053, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
       'Traje ' || v.id, 'Observação ' || v.id, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(v.quem), '2027-01-10 12:00+00'
  from (select id, case when id = 41 then 22 else 21 end as casa,
               case when id in (39, 40) then 5 when id = 41 then 6 else 1 end as quem,
               (case when id in (33, 34) then '2027-08-01 02:00+00' else '2027-01-13 02:00+00' end)::timestamptz as fim
          from generate_series(31, 42) id) v;
-- Turno confirmado nas vagas 32, 33 e 34.
delete from public.posicao where vaga_id in (select pg_temp.id(n) from unnest(array[32, 33, 34]) n);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + v), x.id, x.inicio_em, x.fim_em, 'confirmada', pg_temp.id(100 + p), '2027-01-10 13:00+00'
  from (values (32, 11), (33, 12), (34, 13)) t (v, p) join public.vaga x on x.id = pg_temp.id(t.v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(400 + v), pg_temp.id(300 + v), 15000, 'pendente' from unnest(array[32, 33, 34]) v;
-- Denúncia sobre a vaga 34 (encerrada depois de escondida) e sobre a 37 (fica aberta).
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
select pg_temp.id(600 + v), 'denuncia', pg_temp.id(22), pg_temp.id(21), 'outro', 'Relato sintético do caso de teste' from unnest(array[34, 37]) v;
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) select pg_temp.id(600 + v), pg_temp.id(v) from unnest(array[34, 37]) v;

create function pg_temp.esconde(v int) returns jsonb language sql as
  $$ select privado.operacao_moderar_conteudo(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) $$;
create function pg_temp.reexibe(v int) returns jsonb language sql as
  $$ select privado.operacao_moderar_conteudo(pg_temp.id(v), 'reexibir', 'Motivo sintético do teste', pg_temp.id(3)) $$;
select pg_temp.esconde(v) from generate_series(31, 42) v;
select privado.operacao_encerrar_denuncia(pg_temp.id(634), 'Justificativa sintética do teste', pg_temp.id(3));
select privado.operacao_marcar_ordem('vaga', pg_temp.id(v), 'oficio sintetico ' || v, null, pg_temp.id(3), array['vaga']) from unnest(array[36, 39, 41]) v;

create function pg_temp.oc(v int) returns uuid language sql as
  $$ select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(v) $$;
create function pg_temp.marca(oc uuid, acao text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(oc, acao, 'Contestação recebida por e-mail', pg_temp.id(op)) $$;
create function pg_temp.texto(v int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) from public.vaga where id = pg_temp.id(v) $$;
create function pg_temp.endereco(v int) returns text language sql as
  $$ select local || case when ponto::text = privado.ponto_expurgado()::text then '|sem ponto' else '|com ponto' end from public.vaga where id = pg_temp.id(v) $$;
create function pg_temp.apagada(v int) returns boolean language sql as
  $$ select pg_temp.texto(v) = 'Texto não disponível|-|-' $$;
create function pg_temp.alerta(codigo text) returns int language sql as
  $$ select count(*)::int from privado.alerta_emitido a where a.codigo = alerta.codigo $$;
create function pg_temp.prefixo(v int) returns text language sql as $$ select left(replace(pg_temp.oc(v)::text, '-', ''), 8) $$;
create function pg_temp.rotina(em text) returns int language plpgsql as $$
begin
  perform pg_temp.agora(em);
  return privado.apagar_vaga_escondida_vencida();
end $$;

-- ── Contestação: quem pode marcar ────────────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise', 1) $$, '%operador_id%', 'A1: quem publicou não marca');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise', 4) $$, '%sem_permissao%', 'A2: quem é da casa também não');
select lives_ok($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, 'A3: quem escondeu registra a contestação pela ocorrência da retirada');
select throws_like($$ select pg_temp.marca(pg_temp.oc(31), 'respondida') $$, '%sem_contestacao_aberta%', 'A4: sem marca, não há o que responder');

-- ── Reexibir antes de apagar ─────────────────────────────────────────────────
select lives_ok($$ select pg_temp.reexibe(38) $$, 'B1: antes de apagar, a equipe reexibe');
select throws_like($$ select privado.operacao_marcar_endereco_da_vaga(pg_temp.id(38), 'Endereço é o problema', pg_temp.id(3)) $$,
  '%vaga_nao_ocultada%', 'B2: vaga que não está escondida não recebe a marca de endereço');

-- ── Conta excluída e casa sem ninguém: os 15 dias valem, com as mesmas guardas ─
update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(5);
delete from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(22);
update public.estabelecimento set sem_membros_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(22);
select pg_temp.agora('2027-01-30 12:00:00');
select privado.limpar_contas_anonimizadas(15);
select privado.limpar_vagas_de_casa_sem_ninguem(15);
select ok(pg_temp.texto(40) like '[removido por exclusão de conta]%', 'C1: conta excluída: o texto da vaga escondida sai aos 15 dias');
select is(pg_temp.texto(39), 'Recebe 39|Traje 39|Observação 39', 'C2: com pedido de autoridade, fica');
select is(pg_temp.texto(41), 'Recebe 41|Traje 41|Observação 41', 'C3: casa sem ninguém: com pedido de autoridade, fica');

-- Outra retirada do mesmo texto, ainda no prazo dela.
insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values ('texto_vaga', pg_temp.id(42), '{}', privado.agora(), 'retirar', 'Motivo sintético da retirada', '2027-06-01 12:00+00', pg_temp.id(3), 'ofensa');

-- ── O alerta de 7 dias ───────────────────────────────────────────────────────
select is(pg_temp.rotina('2027-07-11 12:00:00'), 0, 'D1: sem o alerta, nada se apaga');
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select is(pg_temp.alerta('apagamento_em_7_dias_' || pg_temp.prefixo(31)), 1, 'D2: a equipe é avisada 7 dias antes');
select is(pg_temp.alerta('apagamento_em_7_dias_turno_' || pg_temp.prefixo(34)), 1, 'D3: com denúncia e turno por terminar, o alerta diz que há turno');
select is(pg_temp.alerta('apagamento_em_7_dias_' || pg_temp.prefixo(33)), 0, 'D4: sem denúncia, com turno por terminar, ainda não há alerta');
select is(pg_temp.alerta('contestacao_vencida_' || pg_temp.prefixo(35)), 1, 'D5: a contestação vencida sem resposta é lembrada');
select pg_temp.rotina('2027-07-11 11:00:00');
select is(pg_temp.texto(31), 'Recebe 31|Traje 31|Observação 31', 'D6: antes dos 6 meses fica');

-- ── Seis meses ───────────────────────────────────────────────────────────────
select pg_temp.rotina('2027-07-11 12:00:00');
select ok(pg_temp.apagada(31) and pg_temp.endereco(31) = 'Texto não disponível|sem ponto', 'E1: sem turno, saem os textos, o endereço e o ponto');
select ok(pg_temp.apagada(32) and pg_temp.endereco(32) = 'Rua Sintética 1053, sala 32|com ponto', 'E2: com turno, saem os textos e o endereço fica');
select is(pg_temp.texto(33), 'Recebe 33|Traje 33|Observação 33', 'E3: sem denúncia, espera o fim do turno');
select ok(pg_temp.apagada(34) and pg_temp.endereco(34) like 'Rua Sintética 1053, sala 34|%', 'E4: com denúncia, o prazo é o da decisão, mesmo com turno');
select ok(not pg_temp.apagada(35) and not pg_temp.apagada(36) and not pg_temp.apagada(37) and not pg_temp.apagada(42),
  'E5: contestação, pedido de autoridade, denúncia aberta e outra retirada no prazo seguram');

-- O problema está no endereço: sai mesmo com turno.
select lives_ok($$ select privado.operacao_marcar_endereco_da_vaga(pg_temp.id(32), 'O endereço é o que viola a regra', pg_temp.id(3)) $$,
  'F1: a equipe marca o endereço');
select pg_temp.rotina('2027-07-12 12:00:00');
select is(pg_temp.endereco(32), 'Texto não disponível|sem ponto', 'F2: e ele sai com o ponto');

-- ── Solto o que segurava ─────────────────────────────────────────────────────
select is(pg_temp.marca(pg_temp.oc(35), 'respondida') ->> 'acao', 'respondida', 'G1: contestação respondida');
select privado.operacao_encerrar_ordem((select id from privado.ordem_de_autoridade where alvo_id = pg_temp.id(36)), pg_temp.id(3));
select lives_ok($$ select pg_temp.marca(pg_temp.id(637), 'em_analise') $$, 'G2: a contestação também se marca pela denúncia sobre a vaga');
select privado.operacao_encerrar_denuncia(pg_temp.id(637), 'Justificativa sintética do teste', pg_temp.id(3));
select pg_temp.rotina('2027-07-13 12:00:00');
select ok(pg_temp.apagada(35) and pg_temp.apagada(36), 'G3: respondida a contestação e encerrada a ordem, saem');
select ok(not pg_temp.apagada(37), 'G4: a contestação marcada pela denúncia segura');
select pg_temp.marca(pg_temp.id(637), 'respondida');
select pg_temp.rotina('2027-07-14 12:00:00');
select ok(pg_temp.apagada(37), 'G5: respondida, sai');

-- ── Depois de apagado ────────────────────────────────────────────────────────
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, '%conteudo_apagado%', 'H1: não há mais o que contestar');
select throws_like($$ select pg_temp.reexibe(35) $$, '%conteudo_apagado%', 'H2: nem se reexibe');

-- ── Sem denúncia, depois do turno ────────────────────────────────────────────
select pg_temp.agora('2027-07-25 12:00:00');
select privado.vigiar_contestacoes();
select is(pg_temp.alerta('apagamento_em_7_dias_' || pg_temp.prefixo(33)), 1, 'I1: perto do fim do turno, o alerta');
select pg_temp.rotina('2027-08-01 13:00:00');
select ok(pg_temp.apagada(33) and pg_temp.endereco(33) like 'Rua Sintética 1053, sala 33|%', 'I2: acabado o turno, os textos saem e o endereço fica');

-- ── Rotina diária e quem chama ───────────────────────────────────────────────
savepoint diaria;
create temp table diaria as select privado.executar_retencao_diaria() as r;
select ok((select r ? 'vaga_escondida_vencida' and not r -> 'falhas' @> '[{"passo": "vaga_escondida_vencida"}]' from diaria),
  'J1: a rotina diária passa pela vaga escondida');
rollback to savepoint diaria;
select is((select count(*)::int from unnest(array['privado.apagar_vaga_escondida_vencida()', 'privado.avisar_vaga_escondida()',
                                                  'privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
                                                  'privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'J2: o app não chama nenhuma delas');

select * from finish();
rollback;
