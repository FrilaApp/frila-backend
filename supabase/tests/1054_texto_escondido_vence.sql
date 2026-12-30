-- 1054_texto_escondido_vence.sql
--
-- O texto escondido à mão vence em 6 meses (20261225405000), com as regras da vaga escondida e os 15 dias da conta
-- excluída. Ids `10540000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1054';
set local frila.problema_no_endereco = 'nao';
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(63);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10540000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 publica pela casa 21; 3 é da equipe; 4 é da equipe e da casa; 5 também publica; 6 publica pela casa 22; 11 a 14
-- trabalham; 22 denuncia.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1054.invalid', now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 6, 11, 12, 13, 22]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1054.invalid', '+55619990053' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 4, 5, 6, 11, 12, 13, 22]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3)), (pg_temp.id(4));
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 22]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '999999999999' || n, 'food_service', 'Rua Sintética 1054', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(u), pg_temp.id(c), 'administrador' from (values (1, 21), (4, 21), (5, 21), (6, 22)) v (u, c);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(v.casa), (select id from public.funcao where nome = 'garçom'), v.fim - interval '4 hours', v.fim,
       'Rua Sintética 1054, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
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
  $$ select privado.operacao_moderar_texto(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) $$;
create function pg_temp.reexibe(v int) returns jsonb language sql as
  $$ select privado.operacao_moderar_texto(pg_temp.id(v), 'reexibir', 'Motivo sintético do teste', pg_temp.id(3)) $$;
select pg_temp.esconde(v) from generate_series(31, 42) v;
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(34), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.ocorrencia_id = pg_temp.id(634);
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(634);
select privado.operacao_marcar_ordem('vaga', pg_temp.id(v), 'oficio sintetico ' || v, null, pg_temp.id(3), array['vaga']) from unnest(array[36, 39]) v;

create function pg_temp.oc(v int) returns uuid language sql as
  $$ select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(v) $$;
create function pg_temp.marca(oc uuid, acao text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(oc, acao, 'Contestação recebida por e-mail', pg_temp.id(op)) $$;
create function pg_temp.guardado(v int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(v) $$;
create function pg_temp.apagado(v int) returns boolean language sql as $$ select pg_temp.guardado(v) = 'Texto não disponível|-|-' $$;
create function pg_temp.alerta(codigo text) returns int language sql as
  $$ select count(*)::int from privado.alerta_emitido a where a.codigo = alerta.codigo $$;
create function pg_temp.prefixo(v int) returns text language sql as $$ select left(replace(pg_temp.oc(v)::text, '-', ''), 8) $$;
-- O alerta de apagamento leva o protocolo inteiro; o lembrete de contestação, o começo.
create function pg_temp.completo(v int) returns text language sql as $$ select replace(pg_temp.oc(v)::text, '-', '') $$;
create function pg_temp.confirma(v int, turno boolean default false) returns void language sql as
  $$ select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || case when turno then 'turno_' else '' end || pg_temp.completo(v)) $$;
create function pg_temp.rotina(em text) returns int language plpgsql as $$
begin
  perform pg_temp.agora(em);
  return privado.apagar_texto_escondido_vencido();
end $$;

-- ── Do alerta ao vencimento ──────────────────────────────────────────────────
-- O código sai da fila como a rotina o pôs, com o protocolo inteiro, e é ele que a função de e-mail confirma.
savepoint caminho;
select privado.operacao_moderar_conteudo(pg_temp.id(38), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
select pg_temp.agora('2027-07-05 12:00:00');
select privado.vigiar_contestacoes();
create temp table enfileirados as
  select m.message ->> 'codigo' as codigo from pgmq.q_email m
   where m.message ->> 'codigo' like 'apagamento\_em\_7\_dias\_%'
     and right(m.message ->> 'codigo', 32) in (
       select replace(o.ocorrencia_id::text, '-', '') from privado.vaga_ocultada o where o.vaga_id = pg_temp.id(38)
       union all
       select replace(x.ocorrencia_id::text, '-', '') from privado.texto_da_vaga_ocultado x where x.vaga_id = pg_temp.id(31));
select is((select count(*)::int from enfileirados where codigo ~ '^apagamento_em_7_dias_[0-9a-f]{32}$'), 2,
  'V1: a rotina enfileira o alerta da vaga e o do texto com o protocolo inteiro');
select privado.confirmar_aviso_de_apagamento(codigo) from enfileirados;
select ok((select aviso_de_apagamento_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(38))
          and (select aviso_de_apagamento_em is not null from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31)),
  'V2: a confirmação do código da fila grava o envio nos dois');
select pg_temp.agora('2027-07-12 13:00:00');
select privado.apagar_vaga_escondida_vencida();
select privado.apagar_texto_escondido_vencido();
select ok((select apagado_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(38)) and pg_temp.apagado(31),
  'V3: e, 7 dias depois do envio, os dois vencem');
drop table enfileirados;
rollback to savepoint caminho;

-- ── Contestação e reexibição ─────────────────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise', 4) $$, '%sem_permissao%', 'A1: quem é da casa não marca');
select lives_ok($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, 'A2: quem escondeu registra a contestação pela ocorrência da retirada');
select lives_ok($$ select pg_temp.reexibe(38) $$, 'A3: antes de apagar, a equipe reexibe');

-- ── Conta excluída e casa sem ninguém: 15 dias, com as mesmas guardas ────────
update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(5);
delete from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(22);
update public.estabelecimento set sem_membros_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(22);
-- A vaga 40 ainda tem um turno de poucos dias atrás, sem saída registrada: a vaga está em uso.
delete from public.posicao where vaga_id = pg_temp.id(40);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(340), pg_temp.id(40), '2027-01-28 10:00+00', '2027-01-28 14:00+00', 'confirmada', pg_temp.id(122), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(440), pg_temp.id(340), 15000, 'pendente');
select pg_temp.rotina('2027-01-26 12:00:00');
select ok(not pg_temp.apagado(40) and not pg_temp.apagado(41), 'B1: antes dos 15 dias, fica');
select pg_temp.rotina('2027-01-30 12:00:00');
select ok(pg_temp.apagado(41), 'B2: aos 15 dias, sai o da casa sem ninguém');
select ok(not pg_temp.apagado(40), 'B2b: com a vaga ainda em uso, o da conta excluída espera');
select pg_temp.rotina('2027-02-05 12:00:00');
select ok(pg_temp.apagado(40), 'B2c: passados os 7 dias do turno, sai');
select ok(not pg_temp.apagado(39), 'B3: com pedido de autoridade, fica');

insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values ('texto_vaga', pg_temp.id(42), '{}', privado.agora(), 'retirar', 'Motivo sintético da retirada', '2027-06-01 12:00+00', pg_temp.id(3), 'ofensa');

-- ── O alerta de 7 dias ───────────────────────────────────────────────────────
select is(pg_temp.rotina('2027-07-11 12:00:00'), 0, 'C1: sem o alerta, nada se apaga');
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select is(pg_temp.rotina('2027-07-12 12:00:00'), 0, 'C1b: com o alerta pedido e não confirmado, nada se apaga');
select pg_temp.agora('2027-07-04 12:00:00');
select pg_temp.confirma(v) from unnest(array[31, 32, 35, 36, 37, 42]) v;
select pg_temp.confirma(34, true);
-- A retirada do texto também segura: o envio do alerta dela se confirma à parte.
select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(pg_temp.id(634)::text, '-', ''));
select pg_temp.confirma(39), pg_temp.confirma(40), pg_temp.confirma(41);
select is(pg_temp.alerta('apagamento_em_7_dias_' || pg_temp.completo(31)), 1, 'C2: a equipe é avisada 7 dias antes');
select is(pg_temp.alerta('apagamento_em_7_dias_turno_' || pg_temp.completo(34)), 1, 'C3: com denúncia e turno por terminar, o alerta diz que há turno');
select is(pg_temp.alerta('apagamento_em_7_dias_' || pg_temp.completo(33)) + pg_temp.alerta('apagamento_em_7_dias_turno_' || pg_temp.completo(33)), 0,
  'C4: sem denúncia, com turno por terminar, ainda não há alerta');
select is(pg_temp.alerta('contestacao_vencida_' || pg_temp.prefixo(35)), 1, 'C5: a contestação vencida sem resposta é lembrada');
select pg_temp.rotina('2027-07-11 11:00:00');
select is(pg_temp.guardado(31), 'Recebe 31|Traje 31|Observação 31', 'C6: antes dos 6 meses fica');

-- ── Seis meses ───────────────────────────────────────────────────────────────
select pg_temp.rotina('2027-07-11 12:00:00');
select ok(pg_temp.apagado(31) and pg_temp.apagado(32), 'D1: o guardado sai');
select is(pg_temp.guardado(33), 'Recebe 33|Traje 33|Observação 33', 'D2: sem denúncia, espera o fim do turno');
select ok(pg_temp.apagado(34), 'D3: com denúncia, o prazo é o da decisão, mesmo com turno');
select ok(not pg_temp.apagado(35) and not pg_temp.apagado(36) and not pg_temp.apagado(37) and not pg_temp.apagado(42),
  'D4: contestação, pedido de autoridade, denúncia aberta e outra retirada no prazo seguram');
select is((select responsavel_local from public.vaga where id = pg_temp.id(31)), 'Texto não disponível', 'D5: a vaga segue com o texto escondido');

-- ── Solto o que segurava ─────────────────────────────────────────────────────
select pg_temp.marca(pg_temp.oc(35), 'respondida');
select privado.operacao_encerrar_ordem((select id from privado.ordem_de_autoridade where alvo_id = pg_temp.id(36)), pg_temp.id(3));
select lives_ok($$ select pg_temp.marca(pg_temp.id(637), 'em_analise') $$, 'E1: a contestação também se marca pela denúncia sobre a vaga');
select privado.operacao_encerrar_denuncia(pg_temp.id(637), 'Justificativa sintética do teste', pg_temp.id(3));
select pg_temp.rotina('2027-07-13 12:00:00');
select ok(pg_temp.apagado(35) and pg_temp.apagado(36) and not pg_temp.apagado(37), 'E2: saem os soltos; o da contestação marcada fica');
select pg_temp.marca(pg_temp.id(637), 'respondida');
select pg_temp.rotina('2027-07-14 12:00:00');
select ok(pg_temp.apagado(37), 'E3: respondida, sai');

-- ── Depois de apagado ────────────────────────────────────────────────────────
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, '%conteudo_apagado%', 'F1: não há mais o que contestar');
select throws_like($$ select pg_temp.reexibe(35) $$, '%conteudo_apagado%', 'F2: nem se reexibe');

-- ── Cada protocolo é uma contestação ─────────────────────────────────────────
select pg_temp.agora('2027-07-15 12:00:00');
savepoint protocolos;
update privado.texto_da_vaga_ocultado set apagado_em = null where vaga_id = pg_temp.id(37);
update privado.texto_da_vaga_ocultado set responsavel_local = 'Recebe 37' where vaga_id = pg_temp.id(37);
select pg_temp.marca(pg_temp.oc(37), 'em_analise');
select pg_temp.marca(pg_temp.id(637), 'em_analise');
select ok(not pg_temp.marca(pg_temp.oc(37), 'respondida') ? 'apaga_a_partir_de', 'F3: com outra aberta, a resposta não anuncia apagamento');
select pg_temp.rotina('2027-07-16 12:00:00');
select is(pg_temp.guardado(37), 'Recebe 37|-|-', 'F4: responder uma não solta a outra');
rollback to savepoint protocolos;

-- ── Sem denúncia, depois do turno ────────────────────────────────────────────
select pg_temp.agora('2027-07-25 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.confirma(33);
select pg_temp.rotina('2027-08-01 13:00:00');
select ok(pg_temp.apagado(33), 'G1: acabado o turno e passados os 7 dias do envio, sai');

-- ── De quando conta o prazo ──────────────────────────────────────────────────
savepoint prazo;
update privado.conteudo_escondido set decidido_em = '2027-06-11 12:00+00' where conteudo = 'texto_vaga' and referencia = pg_temp.id(34);
select is(to_char(privado.texto_escondido_vence_em(pg_temp.id(34)) at time zone 'UTC', 'YYYY-MM-DD'), '2027-12-11',
  'G2: decisão depois de escondido: os 6 meses contam dela');
rollback to savepoint prazo;

-- ── Expurgo de 5 anos ────────────────────────────────────────────────────────
savepoint antiga;
select pg_temp.agora('2027-01-14 12:00:00');
update public.vaga set inicio_em = '2022-01-13 00:00+00', fim_em = '2022-01-13 04:00+00' where id = pg_temp.id(31);
delete from public.posicao where vaga_id = pg_temp.id(31);
update privado.texto_da_vaga_ocultado set oculto_em = '2027-01-11 12:00+00', aviso_de_apagamento_em = null, apagado_em = null,
       responsavel_local = 'Recebe 31' where vaga_id = pg_temp.id(31);
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.guardado(31), 'Recebe 31|-|-', 'G3: antes dos 6 meses o expurgo de 5 anos não alcança o texto escondido');
update privado.texto_da_vaga_ocultado set aviso_de_apagamento_em = '2027-01-01 12:00+00' where vaga_id = pg_temp.id(31);
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.guardado(31), 'Recebe 31|-|-', 'G4: com o aviso já dado, ainda espera o vencimento');
update privado.texto_da_vaga_ocultado set aviso_de_apagamento_em = null where vaga_id = pg_temp.id(31);
select pg_temp.agora('2027-07-04 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.confirma(31);
select pg_temp.agora('2027-07-11 12:00:00');
select privado.expurgar_vagas_antigas(5, 500);
select ok(not exists (select 1 from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31)), 'G5: vencido e avisado há 7 dias, o expurgo segue');
rollback to savepoint antiga;

-- ── A decisão que confirma chega depois do aviso ─────────────────────────────
savepoint novas;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.fim::timestamptz - interval '4 hours', v.fim::timestamptz,
       'Rua Sintética 1054, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
       'Traje ' || v.id, 'Observação ' || v.id, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (43, '2027-01-13 02:00+00'), (44, '2029-01-13 02:00+00'), (45, '2027-08-01 02:00+00')) v (id, fim);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + v), x.id, x.inicio_em, x.fim_em, 'confirmada', pg_temp.id(100 + p), '2027-01-10 13:00+00'
  from (values (44, 12), (45, 11)) t (v, p) join public.vaga x on x.id = pg_temp.id(t.v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(400 + v), pg_temp.id(300 + v), 15000, 'pendente' from unnest(array[44, 45]) v;
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
select pg_temp.id(600 + v), 'denuncia', pg_temp.id(22), pg_temp.id(21), 'outro', 'Relato sintético do caso de teste' from unnest(array[43, 44, 45]) v;
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) select pg_temp.id(600 + v), pg_temp.id(v) from unnest(array[43, 44, 45]) v;
select pg_temp.esconde(v) from unnest(array[43, 44, 45]) v;
create function pg_temp.pedidos(v int) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = 'apagamento_em_7_dias_' || pg_temp.completo(v) $$;
create function pg_temp.vence(v int) returns text language sql as
  $$ select to_char(privado.texto_escondido_vence_em(pg_temp.id(v)) at time zone 'UTC', 'YYYY-MM-DD HH24:MI') $$;
select pg_temp.agora('2027-07-05 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.confirma(43);
select pg_temp.agora('2027-07-12 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(43), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.ocorrencia_id = pg_temp.id(643);
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(643);
-- A retirada do texto também segura até o aviso dela, dado aqui. A conferência é do aviso do texto escondido à mão.
update privado.conteudo_escondido set aviso_de_apagamento_em = '2028-01-05 13:00+00' where referencia = pg_temp.id(43);
select pg_temp.agora('2028-01-05 13:00:00');
select privado.vigiar_contestacoes();
select pg_temp.rotina('2028-01-12 13:00:00');
select ok(not pg_temp.apagado(43), 'N1: o aviso anterior à decisão que confirma não vale para o prazo novo');
select is(pg_temp.pedidos(43), 2, 'N2: o aviso é pedido outra vez');
select pg_temp.confirma(43);
select pg_temp.rotina('2028-01-19 12:00:00');
select ok(not pg_temp.apagado(43), 'N3: e os 7 dias contam do novo envio');
select pg_temp.rotina('2028-01-19 13:00:00');
select ok(pg_temp.apagado(43), 'N4: passados os 7 dias, sai');

-- ── Contestação aceita, e a guarda de 15 dias ────────────────────────────────
-- Vagas 44 e 45: a equipe manteve o texto denunciado, e ele não voltou como era.
select pg_temp.agora('2027-01-20 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em, nao_voltou)
  select 'texto_vaga', pg_temp.id(v), '{}', privado.agora(), 'manter', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), privado.agora(),
         jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('id', pg_temp.id(v), 'observacoes', 'Observação anterior sintética')))
    from unnest(array[44, 45]) v returning id, referencia)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.vaga_id = r.referencia;
update public.ocorrencia set resolvido_em = privado.agora() where id in (pg_temp.id(644), pg_temp.id(645));
select is(pg_temp.vence(44), '2029-01-13 02:00', 'O1: mantida a denúncia, o texto espera o turno');
select pg_temp.marca(pg_temp.id(644), 'em_analise');
select pg_temp.agora('2027-02-15 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select ok((select nao_voltou is null from privado.conteudo_escondido where referencia = pg_temp.id(45))
          and pg_temp.guardado(45) = 'Recebe 45|Traje 45|Observação 45' and pg_temp.vence(45) = '2027-08-01 02:00',
  'P1: aos 15 dias sai a cópia da denúncia; o texto escondido à mão segue, no prazo do turno');
select privado.operacao_aceitar_contestacao(pg_temp.id(644), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3),
  privado.operacao_aceitar_contestacao(pg_temp.id(644), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3)) ->> 'confirmacao');
select is(pg_temp.vence(44), '2027-08-15 12:00', 'O2: aceita a contestação, 6 meses dela, sem esperar o turno');
select pg_temp.agora('2027-08-08 12:00:00');
select privado.vigiar_contestacoes();
select pg_temp.confirma(44, true);
select pg_temp.rotina('2027-08-15 12:00:00');
select ok(pg_temp.apagado(44), 'O3: avisada, sai no prazo');
rollback to savepoint novas;

-- ── Os dois registros na mesma vaga ──────────────────────────────────────────
savepoint juntos;
select pg_temp.agora('2027-01-11 12:00:00');
-- 8 é da equipe e denunciou as vagas 46 e 47.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(8), 'authenticated', 'authenticated', 'p8@t1054.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(8), 'contratante', 'Conta Sintética', 'p8@t1054.invalid', '+5561999005308', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8));
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 22:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1054, sala ' || v, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v,
       'Traje ' || v, 'Observação ' || v, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from unnest(array[46, 47, 48, 49, 50, 51, 53, 54, 55, 56, 57]) v;
update public.vaga set republicada_de = pg_temp.id(55) where id = pg_temp.id(51);
insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
select pg_temp.id(600 + v), 'denuncia', pg_temp.id(case when v in (46, 47) then 8 else 22 end), pg_temp.id(21), 'outro', 'Relato sintético do caso de teste'
  from unnest(array[46, 47, 48, 49, 50, 53]) v;
insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id) select pg_temp.id(600 + v), pg_temp.id(v) from unnest(array[46, 47, 48, 49, 50, 53]) v;
select pg_temp.esconde(v) from unnest(array[46, 47, 48, 49, 51, 54, 56, 57]) v;
select privado.operacao_moderar_conteudo(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) from unnest(array[47, 50, 56, 57]) v;
create function pg_temp.oc_vaga(v int) returns uuid language sql as
  $$ select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(v) $$;
-- A retirada do texto, já com o aviso dado; a mantida guarda a cópia do que não voltou.
create function pg_temp.retirada(v int, decisao text, copia_de int default null) returns void language plpgsql as $$
declare v_registro uuid;
begin
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por,
                                          regra_aplicada, devolvido_em, nao_voltou, aviso_de_apagamento_em)
  values ('texto_vaga', pg_temp.id(v), '{}', privado.agora(), decisao, 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3),
          case when decisao = 'retirar' then 'ofensa' end, case when decisao = 'manter' then privado.agora() end,
          case when decisao = 'manter' then jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('id', pg_temp.id(coalesce(copia_de, v)), 'observacoes', 'Cópia sintética'))) end,
          case when decisao = 'retirar' then '2027-07-04 12:00+00'::timestamptz end) returning id into v_registro;
  update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = v_registro where d.ocorrencia_id = pg_temp.id(600 + v);
  update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(600 + v);
end $$;
select pg_temp.retirada(v, 'retirar') from unnest(array[46, 47, 48, 55]) v;
select pg_temp.retirada(v, 'manter') from unnest(array[49, 50]) v;
select pg_temp.retirada(53, 'manter', 54);
create function pg_temp.esc(v int) returns uuid language sql as
  $$ select id from privado.conteudo_escondido where referencia = pg_temp.id(v) and conteudo = 'texto_vaga' $$;
create function pg_temp.copia(v int) returns boolean language sql as
  $$ select nao_voltou is not null from privado.conteudo_escondido where id = pg_temp.esc(v) $$;

-- Quem é parte não responde, nem pela ocorrência de quem escondeu.
select pg_temp.agora('2027-01-12 12:00:00');
select throws_like($$ select pg_temp.marca(pg_temp.oc(46), 'em_analise', 8) $$, '%sem_permissao%', 'P1: quem denunciou a vaga não marca pelo protocolo do ocultar-texto');
select throws_like($$ select pg_temp.marca(pg_temp.oc_vaga(47), 'em_analise', 8) $$, '%sem_permissao%', 'P2: nem pelo do ocultar da vaga inteira');
select pg_temp.marca(pg_temp.oc(46), 'em_analise');
select throws_like($$ select pg_temp.marca(pg_temp.oc(46), 'respondida', 8) $$, '%sem_permissao%', 'P3: e não responde');
select pg_temp.marca(pg_temp.oc_vaga(47), 'em_analise'), pg_temp.marca(pg_temp.id(648), 'em_analise'), pg_temp.marca(pg_temp.oc(49), 'em_analise'),
       pg_temp.marca(pg_temp.oc_vaga(50), 'em_analise'), pg_temp.marca(pg_temp.oc(54), 'em_analise'), pg_temp.marca(pg_temp.oc(51), 'em_analise'),
       pg_temp.marca(pg_temp.oc_vaga(56), 'em_analise'), pg_temp.marca(pg_temp.oc(57), 'em_analise');

-- A rotina das retiradas, com cada contestação marcada.
select pg_temp.agora('2027-07-12 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select is(pg_temp.guardado(46), 'Recebe 46|Traje 46|Observação 46', 'R1: contestação pelo ocultar-texto segura a rotina das retiradas');
select is(pg_temp.guardado(47), 'Recebe 47|Traje 47|Observação 47', 'R2: a da vaga inteira também');
select ok(pg_temp.copia(49), 'R3: a cópia do que não voltou fica, com a contestação do texto');
select ok(pg_temp.copia(50), 'R4: e com a da vaga inteira');
select ok(pg_temp.copia(53), 'R5: vale a vaga que a cópia guarda, mesmo fora do registro');
select ok(privado.retirada_ainda_presa(pg_temp.esc(55)), 'R6: contestação na vaga republicada segura a retirada de origem');

-- As outras rotinas: a contestação de um lado segura o outro.
update privado.texto_da_vaga_ocultado set aviso_de_apagamento_em = '2027-07-04 12:00+00' where vaga_id in (select pg_temp.id(v) from unnest(array[48, 56]) v);
update privado.vaga_ocultada set aviso_de_apagamento_em = '2027-07-04 12:00+00' where vaga_id = pg_temp.id(57);
select privado.apagar_texto_escondido_vencido(), privado.apagar_vaga_escondida_vencida();
select is(pg_temp.guardado(48), 'Recebe 48|Traje 48|Observação 48', 'X1: a contestação da retirada segura o texto escondido à mão');
select is(pg_temp.guardado(56), 'Recebe 56|Traje 56|Observação 56', 'X2: a da vaga inteira segura o texto escondido à mão');
select is((select apagado_em from privado.vaga_ocultada where vaga_id = pg_temp.id(57)), null, 'X3: a do texto segura a vaga inteira');

-- Respondida, a retirada segue.
select pg_temp.marca(pg_temp.oc(46), 'respondida');
select privado.apagar_conteudo_retirado_vencido();
select ok(pg_temp.apagado(46), 'R7: respondida, sai');

-- ── Quem saiu há mais de 15 dias, e o texto escondido agora ──────────────────
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(52), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), '2027-01-12 22:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1054, sala 52', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe 52',
       'Traje 52', 'Observação 52', 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(5), '2027-01-10 12:00+00';
select pg_temp.esconde(52);
select pg_temp.rotina('2027-07-13 12:00:00');
select is(pg_temp.guardado(52), 'Recebe 52|Traje 52|Observação 52', 'T1: escondido ontem, não sai, mesmo que a conta tenha saído há meses');
select pg_temp.rotina('2027-07-27 11:00:00');
select ok(not pg_temp.apagado(52), 'T2: antes dos 15 dias do ocultar-texto, fica');
select pg_temp.rotina('2027-07-27 12:00:00');
select ok(pg_temp.apagado(52), 'T3: aos 15 dias, sai');
rollback to savepoint juntos;

-- ── Dois protocolos com o mesmo começo, um da vaga e um do texto ─────────────
savepoint gemeos;
select pg_temp.agora('2027-07-05 12:00:00');
insert into public.ocorrencia (id, tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
select ('bbbbbbbb-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'suporte', pg_temp.id(1), pg_temp.id(21), pg_temp.id(3),
       'Moderação Texto ocultado: sintética', privado.agora(), privado.agora(), 'Sintético' from unnest(array[1, 2]) n;
select privado.operacao_moderar_conteudo(pg_temp.id(35), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3));
update privado.vaga_ocultada set ocorrencia_id = 'bbbbbbbb-0000-4000-8000-000000000001', oculta_em = '2027-01-01 12:00+00' where vaga_id = pg_temp.id(35);
update privado.texto_da_vaga_ocultado set ocorrencia_id = 'bbbbbbbb-0000-4000-8000-000000000002', oculto_em = '2027-01-01 12:00+00',
       aviso_de_apagamento_em = null, apagado_em = null where vaga_id = pg_temp.id(31);
select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_bbbbbbbb000040008000000000000001');
select ok((select aviso_de_apagamento_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(35)), 'Q1: o envio confirma a vaga do protocolo');
select is((select aviso_de_apagamento_em from privado.texto_da_vaga_ocultado where vaga_id = pg_temp.id(31)), null, 'Q2: e não o texto cujo protocolo começa igual');
rollback to savepoint gemeos;

-- ── Rotina diária e quem chama ───────────────────────────────────────────────
savepoint diaria;
create temp table diaria as select privado.executar_retencao_diaria() as r;
select ok((select r ? 'texto_escondido_vencido' and not r -> 'falhas' @> '[{"passo": "texto_escondido_vencido"}]' from diaria),
  'H1: a rotina diária passa pelo texto escondido');
rollback to savepoint diaria;
select is((select count(*)::int from unnest(array['privado.apagar_texto_escondido_vencido()', 'privado.avisar_texto_escondido()',
                                                  'privado.marcar_contestacao_do_texto(uuid,text,text,uuid)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'H2: o app não chama nenhuma delas');

select * from finish();
rollback;
