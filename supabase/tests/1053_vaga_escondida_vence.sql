-- 1053_vaga_escondida_vence.sql
--
-- A vaga inteira escondida pela equipe (20261225404000): prazo pela decisão que confirmou, aviso confirmado, contestação por
-- protocolo, expurgo de 5 anos, exclusão de conta e endereço. Ids `10530000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1053';
set local frila.problema_no_endereco = 'nao';
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(69);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10530000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- 1 publica pela casa 21; 3, 4 e 8 são da equipe (4 também é da casa; 8 avisa); 5 também publica; 6 publica pela casa 22;
-- 7 é a única pessoa da casa 23; 11 a 14 trabalham; 22 denuncia.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1053.invalid', now(), now(), false, false
  from unnest(array[1, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 22]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta Sintética',
       'p' || n || '@t1053.invalid', '+55619990053' || lpad(n::text, 2, '0'), '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 4, 5, 6, 7, 8, 11, 12, 13, 14, 22]) n;
insert into privado.conta_equipe (usuario_id) select pg_temp.id(n) from unnest(array[3, 4, 8]) n;
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14, 22]) n;
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '999999999999' || n, 'food_service', 'Rua Sintética 1053', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22, 23]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(u), pg_temp.id(c), 'administrador' from (values (1, 21), (4, 21), (5, 21), (6, 22), (7, 23)) v (u, c);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(v.casa), (select id from public.funcao where nome = 'garçom'), v.fim - interval '4 hours', v.fim,
       'Rua Sintética 1053, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
       'Traje ' || v.id, 'Observação ' || v.id, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(v.quem), '2020-01-10 12:00+00'
  from (select id, case when id = 41 then 22 when id = 46 then 23 else 21 end as casa,
               case when id in (39, 40) then 5 when id = 41 then 6 when id = 46 then 7 else 1 end as quem,
               (case when id in (33, 34, 43, 44) then '2027-08-01 02:00+00' when id in (47, 48) then '2022-01-13 02:00+00'
                     else '2027-01-13 02:00+00' end)::timestamptz as fim
          from generate_series(31, 48) id) v;
delete from public.posicao where vaga_id in (select pg_temp.id(n) from unnest(array[32, 33, 34, 43, 44]) n);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + v), x.id, x.inicio_em, x.fim_em, 'confirmada', pg_temp.id(100 + p), '2027-01-10 13:00+00'
  from (values (32, 11), (33, 12), (34, 13), (43, 14), (44, 22)) t (v, p) join public.vaga x on x.id = pg_temp.id(t.v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(400 + v), pg_temp.id(300 + v), 15000, 'pendente' from unnest(array[32, 33, 34, 43, 44]) v;

-- Uma denúncia sobre a vaga v: o número dela é 600 + v. Com `decisao`, há o registro do texto decidido.
create function pg_temp.denuncia(v int, autor int default 22, decisao text default null) returns void language plpgsql as $$
declare v_registro uuid;
begin
  insert into public.ocorrencia (id, tipo, autor_id, estabelecimento_id, motivo, relato)
  values (pg_temp.id(600 + v), 'denuncia', pg_temp.id(autor), pg_temp.id(21), 'outro', 'Relato sintético do caso de teste');
  if decisao is not null then
    insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
    values ('texto_vaga', pg_temp.id(v), '{}', privado.agora(), decisao, 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3),
            case when decisao = 'retirar' then 'ofensa' end) returning id into v_registro;
    update public.ocorrencia o set resolvido_em = privado.agora() where o.id = pg_temp.id(600 + v);
  end if;
  insert into privado.denuncia_detalhe (ocorrencia_id, vaga_id, conteudo, escondido_id)
  values (pg_temp.id(600 + v), pg_temp.id(v), case when decisao is not null then 'texto_vaga' end, v_registro);
end $$;
create function pg_temp.encerra(v int) returns jsonb language sql as
  $$ select privado.operacao_encerrar_denuncia(pg_temp.id(600 + v), 'Justificativa sintética do teste', pg_temp.id(3)) $$;
create function pg_temp.esconde(v int) returns jsonb language sql as
  $$ select privado.operacao_moderar_conteudo(pg_temp.id(v), 'ocultar', 'Motivo sintético do teste', pg_temp.id(3)) $$;
create function pg_temp.reexibe(v int) returns jsonb language sql as
  $$ select privado.operacao_moderar_conteudo(pg_temp.id(v), 'reexibir', 'Motivo sintético do teste', pg_temp.id(3)) $$;
select pg_temp.denuncia(34, decisao => 'retirar'), pg_temp.denuncia(43, decisao => 'manter');
select pg_temp.denuncia(v) from unnest(array[35, 37, 44, 45]) v;
select pg_temp.denuncia(32, autor => 8);
select pg_temp.esconde(v) from generate_series(31, 48) v;
select pg_temp.encerra(v) from unnest(array[32, 35, 44]) v;
select privado.operacao_marcar_ordem('vaga', pg_temp.id(v), 'oficio sintetico ' || v, null, pg_temp.id(3), array['vaga']) from unnest(array[36, 39, 41]) v;

create function pg_temp.oc(v int) returns uuid language sql as
  $$ select ocorrencia_id from privado.vaga_ocultada where vaga_id = pg_temp.id(v) $$;
create function pg_temp.marca(oc uuid, acao text, op int default 3) returns jsonb language sql as
  $$ select privado.operacao_marcar_contestacao(oc, acao, 'Contestação recebida por e-mail', pg_temp.id(op)) $$;
create function pg_temp.endereco_marca(v int, op int, sim boolean default true) returns jsonb language sql as
  $$ select privado.operacao_marcar_endereco_da_vaga(pg_temp.id(v), 'O endereço foi conferido', pg_temp.id(op), sim) $$;
create function pg_temp.vence(v int) returns text language sql as
  $$ select to_char(privado.vaga_escondida_vence_em(pg_temp.id(v)) at time zone 'UTC', 'YYYY-MM-DD HH24:MI') $$;
create function pg_temp.apagada(v int) returns boolean language sql as
  $$ select apagado_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(v) $$;
create function pg_temp.texto(v int) returns text language sql as
  $$ select concat_ws('|', responsavel_local, coalesce(traje, '-'), coalesce(observacoes, '-')) from public.vaga where id = pg_temp.id(v) $$;
create function pg_temp.endereco(v int) returns text language sql as
  $$ select local || case when ponto::text = privado.ponto_expurgado()::text then '|sem ponto' else '|com ponto' end from public.vaga where id = pg_temp.id(v) $$;
-- O código do alerta da vaga v, e quantas vezes ele foi pedido.
create function pg_temp.codigo(v int, turno boolean default false) returns text language sql as
  $$ select 'apagamento_em_7_dias_' || case when turno then 'turno_' else '' end || replace(pg_temp.oc(v)::text, '-', '') $$;
create function pg_temp.pedidos(codigo text) returns int language sql as
  $$ select count(*)::int from pgmq.q_email m where m.message ->> 'codigo' = pedidos.codigo $$;
create function pg_temp.confirma(v int, turno boolean default false) returns void language sql as
  $$ select privado.confirmar_aviso_de_apagamento(pg_temp.codigo(v, turno)) $$;
create function pg_temp.vigia(em text) returns void language plpgsql as $$
begin
  perform pg_temp.agora(em);
  perform privado.vigiar_contestacoes();
end $$;
create function pg_temp.rotina(em text) returns int language plpgsql as $$
begin
  perform pg_temp.agora(em);
  return privado.apagar_vaga_escondida_vencida();
end $$;

-- ── Quem marca a contestação e o endereço ────────────────────────────────────
select pg_temp.agora('2027-01-12 12:00:00');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise', 1) $$, '%operador_id%', 'A1: quem publicou não marca');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise', 4) $$, '%sem_permissao%', 'A2: quem é da casa também não');
select lives_ok($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, 'A3: quem escondeu registra a contestação pela ocorrência da retirada');
select lives_ok($$ select pg_temp.marca(pg_temp.id(635), 'em_analise') $$, 'A4: outra contestação, pelo protocolo da denúncia sobre a vaga');
select throws_like($$ select pg_temp.marca(pg_temp.oc(31), 'respondida') $$, '%sem_contestacao_aberta%', 'A5: sem marca, não há o que responder');
select throws_like($$ select pg_temp.endereco_marca(32, 8) $$, '%sem_permissao%', 'A6: quem é parte na denúncia não marca o endereço');
select lives_ok($$ select pg_temp.marca(pg_temp.oc(46), 'em_analise') $$, 'A7: contestação da vaga da casa de uma pessoa só');
select pg_temp.marca(pg_temp.oc(48), 'em_analise');

-- ── Reexibir antes de apagar ─────────────────────────────────────────────────
select lives_ok($$ select pg_temp.reexibe(38) $$, 'B1: antes de apagar, a equipe reexibe');
select throws_like($$ select pg_temp.endereco_marca(38, 3) $$, '%vaga_nao_ocultada%', 'B2: vaga que não está escondida não recebe a marca de endereço');

-- ── Exclusão de conta com contestação em análise ─────────────────────────────
select privado.excluir_conta(pg_temp.id(7));
select is(pg_temp.texto(46), '[removido por exclusão de conta]|-|-', 'C1: a exclusão tira o texto na hora');
select ok(exists (select 1 from privado.guarda_da_apuracao g where g.origem = 'vaga' and g.origem_id = pg_temp.id(46)
                   and pg_temp.oc(46) = any (g.casos) and g.dados ->> 'responsavel_local' = 'Recebe 46'),
  'C2: com contestação em análise, o texto vai para a guarda, ligado ao protocolo');
savepoint guarda;
select pg_temp.agora('2027-02-15 12:00:00');
select privado.limpar_guarda_da_apuracao();
select ok(exists (select 1 from privado.guarda_da_apuracao g where g.origem_id = pg_temp.id(46)), 'C3: passados os 15 dias, fica enquanto a contestação está aberta');
select pg_temp.marca(pg_temp.oc(46), 'respondida');
select privado.limpar_guarda_da_apuracao();
select ok(not exists (select 1 from privado.guarda_da_apuracao g where g.origem_id = pg_temp.id(46)), 'C4: respondida, a cópia sai');
rollback to savepoint guarda;

-- ── Expurgo de 5 anos ────────────────────────────────────────────────────────
-- As vagas 47 e 48 são antigas e foram escondidas em 11/01/2027: o expurgo também espera os 6 meses.
savepoint expurgo;
-- Manda o alerta que houver para a vaga v, como a função de e-mail.
create function pg_temp.envia(v int) returns void language sql as $$
  select privado.confirmar_aviso_de_apagamento(m.message ->> 'codigo') from pgmq.q_email m
   where m.message ->> 'codigo' like 'apagamento_em_7_dias_' || left(replace(pg_temp.oc(v)::text, '-', ''), 8) || '%'
$$;
-- Denúncia aberta até a decisão de retirar, já no quinto ano: os 6 meses passam a contar dela.
savepoint decidida;
select pg_temp.denuncia(47);
select pg_temp.agora('2027-02-01 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(47), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.ocorrencia_id = pg_temp.id(647);
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(647);
select pg_temp.vigia('2027-02-02 12:00:00');
select pg_temp.envia(47);
select pg_temp.agora('2027-02-10 12:00:00');
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.texto(47), 'Recebe 47|Traje 47|Observação 47', 'D3: decidida agora, o expurgo espera os 6 meses dela');
rollback to savepoint decidida;
select pg_temp.vigia('2027-01-14 12:00:00');
select pg_temp.envia(47), pg_temp.envia(48);
select pg_temp.agora('2027-01-28 12:00:00');
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.texto(47), 'Recebe 47|Traje 47|Observação 47', 'D1: antes dos 6 meses o expurgo não a alcança');
select is(pg_temp.pedidos(pg_temp.codigo(47)), 0, 'D2: nem há alerta tão cedo');
savepoint antecipado;
update privado.vaga_ocultada set aviso_de_apagamento_em = privado.agora() - interval '14 days' where vaga_id = pg_temp.id(47);
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.texto(47), 'Recebe 47|Traje 47|Observação 47', 'D2b: com o aviso já dado, o expurgo ainda espera o vencimento');
rollback to savepoint antecipado;
select pg_temp.vigia('2027-07-04 12:00:00');
select pg_temp.envia(47), pg_temp.envia(48);
select pg_temp.agora('2027-07-11 11:00:00');
select privado.expurgar_vagas_antigas(5, 500);
select is(pg_temp.texto(47), 'Recebe 47|Traje 47|Observação 47', 'D4: avisada, ainda espera o vencimento');
select pg_temp.marca(pg_temp.oc(48), 'em_analise');
select pg_temp.agora('2027-07-11 12:00:00');
select privado.expurgar_vagas_antigas(5, 500);
select ok((select local = 'Expurgado (LGPD)' from public.vaga where id = pg_temp.id(47)), 'D5: vencida e avisada há 7 dias, o expurgo segue');
select is(pg_temp.texto(48), 'Recebe 48|Traje 48|Observação 48', 'D6: com contestação em análise, o expurgo espera');
rollback to savepoint expurgo;

-- ── Conta excluída e casa sem ninguém ────────────────────────────────────────
update public.usuario set estado = 'anonimizada', email = null, telefone = null, anonimizado_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(5);
delete from public.membro_estabelecimento where estabelecimento_id = pg_temp.id(22);
update public.estabelecimento set sem_membros_em = '2027-01-12 12:00:00+00' where id = pg_temp.id(22);
select pg_temp.agora('2027-01-30 12:00:00');
select privado.limpar_contas_anonimizadas(15);
select privado.limpar_vagas_de_casa_sem_ninguem(15);
select ok(pg_temp.texto(40) like '[removido por exclusão de conta]%', 'E1: conta excluída: o texto da vaga escondida sai aos 15 dias');
select is(pg_temp.texto(39), 'Recebe 39|Traje 39|Observação 39', 'E2: com pedido de autoridade, fica');
select is(pg_temp.texto(41), 'Recebe 41|Traje 41|Observação 41', 'E3: casa sem ninguém: com pedido de autoridade, fica');

-- ── De quando conta o prazo ──────────────────────────────────────────────────
-- A decisão sobre a denúncia da vaga 45 sai cinco meses depois de escondida.
select pg_temp.agora('2027-06-11 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(45), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.ocorrencia_id = pg_temp.id(645);
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(645);
select is(pg_temp.vence(34), '2027-07-11 12:00', 'F1: confirmada a violação, 6 meses, sem esperar o turno');
select is(pg_temp.vence(45), '2027-12-11 12:00', 'F2: decisão depois de escondida: os 6 meses contam dela');
select is(pg_temp.vence(43), '2027-08-01 02:00', 'F3: denúncia recusada não dispensa a espera pelo turno');
select is(pg_temp.vence(44), '2027-08-01 02:00', 'F4: denúncia encerrada sem decisão também não');
select is(pg_temp.vence(33), '2027-08-01 02:00', 'F5: sem denúncia, o fim do turno');

insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
values ('texto_vaga', pg_temp.id(42), '{}', privado.agora(), 'retirar', 'Motivo sintético da retirada', '2027-06-01 12:00+00', pg_temp.id(3), 'ofensa');

-- ── O alerta, e o envio confirmado ───────────────────────────────────────────
select pg_temp.vigia('2027-07-04 12:00:00');
select is(pg_temp.pedidos(pg_temp.codigo(31)), 1, 'G1: a equipe é avisada 7 dias antes');
select is(pg_temp.pedidos(pg_temp.codigo(34, true)), 1, 'G2: com a violação confirmada e turno por terminar, o alerta diz que há turno');
select is(pg_temp.pedidos(pg_temp.codigo(33)) + pg_temp.pedidos(pg_temp.codigo(43)), 0, 'G3: quem espera o turno ainda não é avisado');
select pg_temp.confirma(v) from unnest(array[32, 35, 36, 37, 39, 40, 42]) v;
select pg_temp.confirma(34, true);
-- A retirada do texto também segura: o envio do alerta dela se confirma à parte.
select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace(pg_temp.id(634)::text, '-', ''));
select is(pg_temp.rotina('2027-07-04 12:00:00'), 0, 'G4: no dia do aviso nada se apaga');
select pg_temp.vigia('2027-07-05 13:00:00');
select is(pg_temp.pedidos(pg_temp.codigo(31)), 2, 'G5: aviso sem confirmação é pedido de novo no dia seguinte');

-- ── Seis meses ───────────────────────────────────────────────────────────────
select pg_temp.rotina('2027-07-11 12:00:00');
select ok(pg_temp.apagada(32) and pg_temp.apagada(34), 'H1: vencidas e avisadas há 7 dias, saem');
select is(pg_temp.texto(32), 'Texto não disponível|-|-', 'H2: quem recebe, traje e observações');
select is(pg_temp.endereco(32), 'Rua Sintética 1053, sala 32|com ponto', 'H3: com turno, o endereço fica');
select ok(not pg_temp.apagada(35) and not pg_temp.apagada(36) and not pg_temp.apagada(37) and not pg_temp.apagada(42),
  'H4: contestação, pedido de autoridade, denúncia aberta e outra retirada no prazo seguram');
select pg_temp.rotina('2027-07-20 12:00:00');
select ok(not pg_temp.apagada(31), 'H5: sem a confirmação do envio, não sai, passe o tempo que passar');
select pg_temp.confirma(31);
select pg_temp.rotina('2027-07-27 11:59:00');
select ok(not pg_temp.apagada(31), 'H6: os 7 dias contam da confirmação');
select pg_temp.rotina('2027-07-27 12:00:00');
select ok(pg_temp.apagada(31) and pg_temp.endereco(31) = 'Texto não disponível|sem ponto', 'H7: sem turno, saem os textos, o endereço e o ponto');

-- ── Endereço: marcar e desfazer ──────────────────────────────────────────────
select lives_ok($$ select pg_temp.endereco_marca(32, 3) $$, 'I1: a equipe marca o endereço');
select lives_ok($$ select pg_temp.endereco_marca(32, 3, false) $$, 'I2: e desfaz a marca');
select pg_temp.rotina('2027-07-28 12:00:00');
select is(pg_temp.endereco(32), 'Rua Sintética 1053, sala 32|com ponto', 'I3: desfeita, o endereço fica');
select pg_temp.endereco_marca(32, 3);
select pg_temp.rotina('2027-07-29 12:00:00');
select is(pg_temp.endereco(32), 'Texto não disponível|sem ponto', 'I4: marcada, ele sai com o ponto');
select throws_like($$ select pg_temp.endereco_marca(32, 3, false) $$, '%conteudo_apagado%', 'I5: depois de apagado, não se desfaz');

-- ── Cada protocolo é uma contestação ─────────────────────────────────────────
select ok(not pg_temp.marca(pg_temp.oc(35), 'respondida') ? 'apaga_a_partir_de', 'J1: com outra aberta, a resposta não anuncia apagamento');
select pg_temp.rotina('2027-07-30 12:00:00');
select ok(not pg_temp.apagada(35), 'J2: responder uma não solta a outra');
select ok(pg_temp.marca(pg_temp.id(635), 'respondida') ? 'apaga_a_partir_de', 'J3: respondidas todas');
select pg_temp.rotina('2027-07-30 13:00:00');
select ok(pg_temp.apagada(35), 'J4: aí sai');
select privado.operacao_encerrar_ordem((select id from privado.ordem_de_autoridade where alvo_id = pg_temp.id(36)), pg_temp.id(3));
select pg_temp.marca(pg_temp.id(637), 'em_analise');
select pg_temp.encerra(37);
select pg_temp.rotina('2027-07-30 14:00:00');
select ok(pg_temp.apagada(36) and not pg_temp.apagada(37), 'J5: encerrada a ordem, sai; a contestação pela denúncia segura');
select pg_temp.marca(pg_temp.id(637), 'respondida');
select pg_temp.rotina('2027-07-30 15:00:00');
select ok(pg_temp.apagada(37), 'J6: respondida, sai');
select throws_like($$ select pg_temp.marca(pg_temp.oc(35), 'em_analise') $$, '%conteudo_apagado%', 'J7: depois de apagado, não há o que contestar');
select throws_like($$ select pg_temp.reexibe(35) $$, '%conteudo_apagado%', 'J8: nem se reexibe');

-- ── A vaga reexibida e escondida de novo no meio da rotina ───────────────────
savepoint meio;
select pg_temp.vigia('2027-07-31 12:00:00');
select pg_temp.confirma(33), pg_temp.confirma(43);
create function pg_temp.esconde_de_novo() returns trigger language plpgsql as $$
begin
  perform pg_temp.reexibe(43);
  perform pg_temp.esconde(43);
  return null;
end $$;
create trigger meio_da_rotina after update on public.vaga for each row when (old.id = '10530000-0000-4000-8000-000000000033')
  execute function pg_temp.esconde_de_novo();
select pg_temp.rotina('2027-08-07 12:00:00');
select ok(pg_temp.apagada(33) and not pg_temp.apagada(43), 'K1: a retirada nova não herda o aviso nem o prazo da que estava na fila');
rollback to savepoint meio;

-- ── Sem denúncia, depois do turno ────────────────────────────────────────────
select pg_temp.vigia('2027-07-31 12:00:00');
select pg_temp.confirma(33);
select pg_temp.rotina('2027-08-07 12:00:00');
select ok(pg_temp.apagada(33) and pg_temp.endereco(33) like 'Rua Sintética 1053, sala 33|%', 'L1: acabado o turno, os textos saem e o endereço fica');

-- ── A decisão que confirma chega depois do aviso ─────────────────────────────
savepoint novas;
select pg_temp.agora('2027-01-11 12:00:00');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(21), (select id from public.funcao where nome = 'garçom'), v.fim::timestamptz - interval '4 hours', v.fim::timestamptz,
       'Rua Sintética 1053, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
       'Traje ' || v.id, 'Observação ' || v.id, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00'
  from (values (49, '2027-01-13 02:00+00'), (50, '2029-01-13 02:00+00'), (51, '2027-08-01 02:00+00')) v (id, fim);
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
select pg_temp.id(300 + v), x.id, x.inicio_em, x.fim_em, 'confirmada', pg_temp.id(100 + p), '2027-01-10 13:00+00'
  from (values (50, 12), (51, 11)) t (v, p) join public.vaga x on x.id = pg_temp.id(t.v);
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao)
select pg_temp.id(400 + v), pg_temp.id(300 + v), 15000, 'pendente' from unnest(array[50, 51]) v;
select pg_temp.denuncia(49), pg_temp.denuncia(50), pg_temp.denuncia(51);
select pg_temp.esconde(v) from unnest(array[49, 50, 51]) v;
select pg_temp.vigia('2027-07-05 12:00:00');
select pg_temp.confirma(49);
select pg_temp.agora('2027-07-12 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, regra_aplicada)
  values ('texto_vaga', pg_temp.id(49), '{}', privado.agora(), 'retirar', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), 'ofensa') returning id)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.ocorrencia_id = pg_temp.id(649);
update public.ocorrencia set resolvido_em = privado.agora() where id = pg_temp.id(649);
-- A retirada do texto também segura até o aviso dela, dado aqui. A conferência é do aviso da vaga.
update privado.conteudo_escondido set aviso_de_apagamento_em = '2028-01-05 13:00+00' where referencia = pg_temp.id(49);
select pg_temp.vigia('2028-01-05 13:00:00');
select pg_temp.rotina('2028-01-12 13:00:00');
select ok(not pg_temp.apagada(49), 'N1: o aviso anterior à decisão que confirma não vale para o prazo novo');
select is(pg_temp.pedidos(pg_temp.codigo(49)), 2, 'N2: o aviso é pedido outra vez');
select pg_temp.confirma(49);
select pg_temp.rotina('2028-01-19 12:00:00');
select ok(not pg_temp.apagada(49), 'N3: e os 7 dias contam do novo envio');
select pg_temp.rotina('2028-01-19 13:00:00');
select ok(pg_temp.apagada(49), 'N4: passados os 7 dias, sai');

-- ── Contestação aceita, e a guarda de 15 dias ────────────────────────────────
-- Vagas 50 e 51: a equipe manteve o texto denunciado, e ele não voltou como era.
select pg_temp.agora('2027-01-20 12:00:00');
with r as (
  insert into privado.conteudo_escondido (conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em, nao_voltou)
  select 'texto_vaga', pg_temp.id(v), '{}', privado.agora(), 'manter', 'Motivo sintético da decisão', privado.agora(), pg_temp.id(3), privado.agora(),
         jsonb_build_object('vagas', jsonb_build_array(jsonb_build_object('id', pg_temp.id(v), 'observacoes', 'Observação anterior sintética')))
    from unnest(array[50, 51]) v returning id, referencia)
update privado.denuncia_detalhe d set conteudo = 'texto_vaga', escondido_id = r.id from r where d.vaga_id = r.referencia;
update public.ocorrencia set resolvido_em = privado.agora() where id in (pg_temp.id(650), pg_temp.id(651));
select is(pg_temp.vence(50), '2029-01-13 02:00', 'O1: mantida a denúncia, a vaga espera o turno');
select pg_temp.marca(pg_temp.id(650), 'em_analise');
select pg_temp.agora('2027-02-15 12:00:00');
select privado.apagar_conteudo_retirado_vencido();
select ok((select nao_voltou is null from privado.conteudo_escondido where referencia = pg_temp.id(51))
          and pg_temp.texto(51) = 'Recebe 51|Traje 51|Observação 51' and pg_temp.vence(51) = '2027-08-01 02:00',
  'P1: aos 15 dias sai a cópia guardada; a vaga escondida segue inteira, no prazo do turno');
select ok((select nao_voltou is not null from privado.conteudo_escondido where referencia = pg_temp.id(50)), 'P2: com contestação em análise, a cópia fica');
select privado.operacao_aceitar_contestacao(pg_temp.id(650), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3),
  privado.operacao_aceitar_contestacao(pg_temp.id(650), 'ofensa', 'O texto ofende, na reanálise', pg_temp.id(3)) ->> 'confirmacao');
select is(pg_temp.vence(50), '2027-08-15 12:00', 'O2: aceita a contestação, a violação está confirmada: 6 meses dela, sem esperar o turno');
select pg_temp.vigia('2027-08-08 12:00:00');
select pg_temp.confirma(50, true);
select pg_temp.rotina('2027-08-15 12:00:00');
select ok(pg_temp.apagada(50) and pg_temp.texto(50) = 'Texto não disponível|-|-', 'O3: avisada, sai no prazo');
rollback to savepoint novas;

-- ── Dois protocolos com o mesmo começo ───────────────────────────────────────
savepoint gemeos;
select pg_temp.agora('2027-07-05 12:00:00');
insert into public.ocorrencia (id, tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
select ('aaaaaaaa-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'suporte', pg_temp.id(1), pg_temp.id(21), pg_temp.id(3),
       'Moderação Vaga ocultada: sintética', privado.agora(), privado.agora(), 'Sintético' from unnest(array[1, 2]) n;
update privado.vaga_ocultada set ocorrencia_id = 'aaaaaaaa-0000-4000-8000-000000000001', oculta_em = '2027-01-11 12:00+00',
       aviso_de_apagamento_em = null, apagado_em = null where vaga_id = pg_temp.id(31);
update privado.vaga_ocultada set ocorrencia_id = 'aaaaaaaa-0000-4000-8000-000000000002', oculta_em = '2027-06-01 12:00+00',
       aviso_de_apagamento_em = null, apagado_em = null where vaga_id = pg_temp.id(32);
select privado.vigiar_contestacoes();
select privado.confirmar_aviso_de_apagamento(m.message ->> 'codigo') from pgmq.q_email m
 where m.message ->> 'codigo' like 'apagamento_em_7_dias_%aaaaaaaa%';
select ok((select aviso_de_apagamento_em is not null from privado.vaga_ocultada where vaga_id = pg_temp.id(31)), 'Q1: o envio confirma o próprio protocolo');
select is((select aviso_de_apagamento_em from privado.vaga_ocultada where vaga_id = pg_temp.id(32)), null, 'Q2: e não outro que começa igual');
rollback to savepoint gemeos;

-- ── Rotina diária e quem chama ───────────────────────────────────────────────
savepoint diaria;
create temp table diaria as select privado.executar_retencao_diaria() as r;
select ok((select r ? 'vaga_escondida_vencida' and not r -> 'falhas' @> '[{"passo": "vaga_escondida_vencida"}]' from diaria),
  'M1: a rotina diária passa pela vaga escondida');
rollback to savepoint diaria;
select is((select count(*)::int from unnest(array['privado.apagar_vaga_escondida_vencida()', 'privado.avisar_vaga_escondida()',
                                                  'privado.confirmar_aviso_de_apagamento(text)', 'privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
                                                  'privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid,boolean)']) f,
                                      unnest(array['anon', 'authenticated']) papel where has_function_privilege(papel, f, 'execute')), 0,
  'M2: o app não chama nenhuma delas');
select ok((select relrowsecurity from pg_class where oid = 'privado.contestacao_da_vaga_escondida'::regclass)
          and not has_table_privilege('authenticated', 'privado.contestacao_da_vaga_escondida', 'select'), 'M3: a tabela nova é fechada ao app');

select * from finish();
rollback;
