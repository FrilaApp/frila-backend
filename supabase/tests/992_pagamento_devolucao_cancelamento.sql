-- PR-08c: o cancelamento de turno pago registra a devolução; pagamento sem turno é só listado.

begin;
select plan(74);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('96000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Contas reais: Casa (1), Profissional A (2/3), Profissional B (5/6), Casa Demo (7)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa Real',   '+5561996000001', 'c1_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A',      '+5561996000002', 'p2_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B',      '+5561996000005', 'p5_960@example.test', '1990-01-01', '2026-09-22', now());

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, demonstracao)
values
  (pg_temp.chave(7), 'contratante',  'Casa Demo',   '+5561996000007', 'cd_960@example.test', '1990-01-01', '2026-09-22', now(), true);

insert into public.profissional (id, usuario_id, ponto_base)
values
  (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)'),
  (pg_temp.chave(6), pg_temp.chave(5), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 960', 'TESTE960000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 8) i;

-- A vaga 16 tem o mesmo horário da 11: serve para provar a agenda.
update public.vaga set (inicio_em, fim_em) = (select inicio_em, fim_em from public.vaga where id = pg_temp.chave(11))
 where id = pg_temp.chave(16);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 8) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa)
values (true, true, true, 375, 'casa')
on conflict (id) do update set ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa';

-- Cobrança `n` (posição 20+n, profissional A). Total 13488, repasse 13000.
create function pg_temp.cobrar(n int) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
end $$;
-- `recebida` só existe com turno e recebimento gravado; `revisao_manual` leva só o recebimento.
-- Cancelamento com a ocorrência datada de propósito (`criada_em` usa now()).
create function pg_temp.cancelar(n_pos int, motivo text default 'vaga_cancelada', antes interval default '1 hour')
returns void language sql as $$
  update public.posicao set estado = 'cancelada' where id = pg_temp.chave(n_pos);
  insert into public.ocorrencia (tipo, posicao_id, autor_id, motivo, criada_em)
  select 'cancelamento', p.id, pg_temp.chave(1), motivo, p.inicio_em - antes
    from public.posicao p where p.id = pg_temp.chave(n_pos);
$$;
-- Recebida, o turno é cancelado antes do início, salvo pedido.
create function pg_temp.receber(n int, estado text default 'recebida', valor bigint default 13488, de_pe boolean default false)
returns void language sql as $$
  insert into public.turno (id, posicao_id, valor_acordado_centavos)
  select pg_temp.chave(80 + n), pg_temp.chave(20 + n), 13000 where estado = 'recebida';
  update privado.pagamento_cobranca
     set cobranca_estado = estado, conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_' || n,
         turno_id = case when estado = 'recebida' then pg_temp.chave(80 + n) end,
         recebimento_gravado = true, recebimento_valor_centavos = valor,
         recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
   where id = pg_temp.chave(40 + n);
  select pg_temp.cancelar(20 + n) where estado = 'recebida' and not de_pe;
$$;
create function pg_temp.pedir(n int, valor bigint, repasse bigint, chave int) returns uuid language sql as $$
  select (privado.registrar_pedido_estorno(pg_temp.chave(40 + n), valor, repasse, pg_temp.chave(chave))).id
$$;
create function pg_temp.pedido(chave_n int) returns privado.pagamento_pedido_estorno language sql as $$
  select p from privado.pagamento_pedido_estorno p where p.chave = pg_temp.chave(chave_n)
$$;
create function pg_temp.intencao(chave_n int) returns text language sql as $$
  select estado from privado.pagamento_intencao_estorno where id = (pg_temp.pedido(chave_n)).intencao_id
$$;
create function pg_temp.concluir(chave_n int, resultado text) returns text language sql as $$
  select (privado.concluir_pedido_estorno((pg_temp.pedido(chave_n)).id, resultado)).estado
$$;
create function pg_temp.passar(quanto interval) returns void language sql as $$
  select set_config('frila.agora', (privado.agora() + quanto)::text, true)
$$;
create function pg_temp.confirmar(posicao int, prof int) returns text language sql as $$
  select format('update public.posicao set estado = ''confirmada'', profissional_id = %L, confirmado_em = privado.agora() where id = %L',
    pg_temp.chave(prof), pg_temp.chave(posicao))
$$;

update privado.pagamento_configuracao set estorno_margem_centavos = 0, estorno_reserva_minima_centavos = 0;
-- Reivindica o envio com o saldo lido; null quando nada é reivindicado.
create function pg_temp.enviar(saldo bigint default 1000000) returns text language sql as $$
  select acao from privado.reivindicar_envio_estorno('emissora', saldo)
$$;
create function pg_temp.alertas(c text) returns int language sql as $$
  select count(*)::int from privado.falha_execucao where origem = 'pedido_estorno' and codigo = c
$$;

-- ── 1. Acesso ────────────────────────────────────────────────────────────────
select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.processar_devolucao_pendente()', 'privado.listar_devolucoes_pendentes()']) f;
select ok(not has_table_privilege(r, 'privado.pagamento_devolucao_pendente', 'select'), r || ' não lê a fila')
  from unnest(array['anon', 'authenticated']) r;

create function pg_temp.linha(n int) returns privado.pagamento_devolucao_pendente language sql as $$
  select d from privado.pagamento_devolucao_pendente d where d.cobranca_id = pg_temp.chave(40 + n)
$$;
create function pg_temp.fila() returns int language sql as $$
  select count(*)::int from privado.pagamento_devolucao_pendente
$$;

-- ── 1b. Divergência pelo caminho real ────────────────────────────────────────
create function pg_temp.recebido(n int, valor bigint, divisao bigint) returns text language sql as $$
  select privado.aplicar_consulta_cobranca_pagamento(
    p_cobranca_id => pg_temp.chave(40 + n), p_status_provedor => 'RECEIVED',
    p_recurso_id => 'pay_div_' || n, p_referencia_externa => pg_temp.chave(40 + n)::text,
    p_conta_emissora_id => 'emissora', p_valor_centavos => valor,
    p_split_carteira_id => 'wal_prof_a', p_split_valor_centavos => divisao)
$$;
create function pg_temp.como_ficou(n int) returns text language sql as $$
  select cobranca_estado || '/' || recebimento_divergente || '/' || recebimento_gravado || '/'
         || coalesce(recebimento_valor_centavos::text, '-')
    from privado.pagamento_cobranca where id = pg_temp.chave(40 + n)
$$;
select pg_temp.cobrar(5);
select pg_temp.cobrar(7);
select pg_temp.cobrar(8);

select lives_ok('select pg_temp.recebido(5, 13487, 13000)', 'valor diferente é aplicado');
select is(pg_temp.como_ficou(5), 'revisao_manual/true/true/13487', 'marcado, gravado e em revisão');
select lives_ok('select pg_temp.recebido(7, 13488, 12999)', 'divisão diferente é aplicada');
select is(pg_temp.como_ficou(7), 'revisao_manual/true/true/13488', 'marcado, gravado e em revisão');
select is((select count(*)::int from privado.falha_execucao
            where origem = 'aplicar_avisos' and codigo = 'cobranca_recebida_divergente'), 2, 'um alerta cada');
select lives_ok($$ select privado.aplicar_consulta_cobranca_pagamento(
    p_cobranca_id => pg_temp.chave(48), p_status_provedor => 'DIVERGENTE') $$, 'DIVERGENTE é aplicado');
-- Esta situação não traz valor: não há recebimento a gravar.
select is(pg_temp.como_ficou(8), 'revisao_manual/true/false/-', 'marcado e em revisão');
select is((select count(*)::int from privado.falha_execucao
            where origem = 'aplicar_avisos' and codigo = 'cobranca_revisao_manual'), 1, 'com alerta');
select is((select count(*)::int from privado.pagamento_devolucao_pendente), 0,
  'nenhuma divergente entra na lista como sem turno');
select throws_ok(
  $$ update privado.pagamento_cobranca set recebimento_divergente = false where id = pg_temp.chave(45) $$,
  '23514', 'mudança de cobrança inválida', 'a marca não volta');
select throws_ok(
  $$ update privado.pagamento_cobranca set recebimento_divergente = true, recebimento_valor_centavos = 1
      where id = pg_temp.chave(45) $$,
  '23514', 'mudança de cobrança inválida', 'nem acompanha mudança proibida');

-- ── 2. Cancelar um turno pago registra a devolução ───────────────────────────
select pg_temp.cobrar(1);
select pg_temp.receber(1, 'recebida', 13488, true);
select is(pg_temp.fila(), 0, 'turno pago e de pé: nada');
select pg_temp.cancelar(27);
select is(pg_temp.fila(), 0, 'cancelamento sem pagamento não grava nada');
select pg_temp.cancelar(21);
select is((pg_temp.linha(1)).origem || '/' || (pg_temp.linha(1)).situacao, 'cancelamento/a_processar',
  'cancelamento de turno pago grava a linha');
select pg_temp.cancelar(21, 'desisti', '30 minutes');
select is(pg_temp.fila(), 1, 'repetir o cancelamento não duplica');

update privado.pagamento_configuracao set processamento_ativo = false;
select is(privado.processar_devolucao_pendente(), false, 'sem processamento a fila espera');
update privado.pagamento_configuracao set processamento_ativo = true, estorno_ativo = false;
select is(privado.processar_devolucao_pendente(), true, 'com o envio desligado o pedido nasce mesmo assim');
select is((select p.estado || '/' || p.valor_centavos || '/' || p.repasse_centavos
             from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(1)).pedido_id),
  'pendente/13488/13000', 'integral, com o repasse');
select is((select p.chave from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(1)).pedido_id),
  (pg_temp.linha(1)).ocorrencia_id, 'a chave é a ocorrência');
select is((pg_temp.linha(1)).situacao, 'processada', 'sai da fila');
select is(privado.processar_devolucao_pendente(), false, 'e não é pedida de novo');
select is((select situacao from privado.listar_devolucoes_pendentes() where cobranca_id = pg_temp.chave(41)),
  'pendente', 'a operação vê a devolução até concluir');
update privado.pagamento_configuracao set estorno_ativo = true;
select pg_temp.enviar();
select (privado.concluir_pedido_estorno((pg_temp.linha(1)).pedido_id, 'concluido')).estado;
select is((select count(*)::int from privado.listar_devolucoes_pendentes()), 0, 'concluída sai da lista');

-- ── 3. Falta de check-in: a linha nasce, o pedido sai recusado, um alerta ────
select pg_temp.cobrar(2);
select pg_temp.receber(2, 'recebida', 13488, true);
select pg_temp.cancelar(22, 'no_show_sem_checkin', '-5 hours');
select is(privado.processar_devolucao_pendente(), true, 'processa');
select is((select motivo from privado.listar_devolucoes_pendentes() where cobranca_id = pg_temp.chave(42)),
  'sem_checkin', 'recusada e visível com o motivo');
select is(privado.processar_devolucao_pendente(), false, 'não insiste');
select is(pg_temp.alertas('devolucao_recusada'), 1, 'um alerta');

-- ── 4. Estorno aberto na cobrança: espera sem alertar ────────────────────────
select pg_temp.cobrar(3);
select pg_temp.receber(3, 'recebida', 13488, true);
select pg_temp.cancelar(23);
select pg_temp.pedir(3, 100, 0, 103);
select is(privado.processar_devolucao_pendente(), true, 'tenta');
select is((pg_temp.linha(3)).motivo, 'estorno_em_andamento', 'fica na fila');
select is((pg_temp.linha(3)).proxima_em, privado.agora() + interval '5 minutes', 'volta em 5 minutos');
select is(pg_temp.alertas('devolucao_nao_registrada'), 0, 'sem alerta');
select (privado.concluir_pedido_estorno((pg_temp.pedido(103)).id, 'concluido')).estado;
select pg_temp.passar('5 minutes');
select is(privado.processar_devolucao_pendente(), true, 'volta a tentar');
select is((select p.valor_centavos from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(3)).pedido_id),
  13388::bigint, 'pede o que falta');

-- ── 5. Pagamento sem turno é só listado ──────────────────────────────────────
select pg_temp.cobrar(4);
select pg_temp.receber(4, 'revisao_manual', 13488);
select is((pg_temp.linha(4)).origem || '/' || (pg_temp.linha(4)).situacao, 'pagamento_sem_turno/aguarda_operacao',
  'sem turno: listado para a operação');
select is(privado.processar_devolucao_pendente(), false, 'e nunca vira pedido sozinho');

-- ── 6. Erro passageiro volta em 1 minuto e só alerta se repetir ──────────────
select pg_temp.cobrar(6);
select pg_temp.receber(6, 'recebida', 13488, true);
select pg_temp.cancelar(26);
create function pg_temp.disputa() returns trigger language plpgsql as $$
begin
  raise exception 'deadlock detected' using errcode = '40P01';
end $$;
create trigger teste_disputa before insert on privado.pagamento_pedido_estorno
  for each row execute function pg_temp.disputa();
select is(privado.processar_devolucao_pendente(), true, 'tenta e esbarra na disputa');
select is((pg_temp.linha(6)).motivo, 'erro_40p01', 'guarda só o código');
select is((pg_temp.linha(6)).proxima_em, privado.agora() + interval '1 minute', 'volta em 1 minuto');
select is(pg_temp.alertas('devolucao_nao_registrada'), 0, 'uma vez não alerta');
select pg_temp.passar('1 minute');
select privado.processar_devolucao_pendente();
select is(pg_temp.alertas('devolucao_nao_registrada'), 1, 'repetiu: alerta');
select pg_temp.passar('1 minute');
select privado.processar_devolucao_pendente();
select is(pg_temp.alertas('devolucao_nao_registrada'), 1, 'e não repete o alerta');
drop trigger teste_disputa on privado.pagamento_pedido_estorno;
select pg_temp.passar('1 minute');
select privado.processar_devolucao_pendente();
select is((pg_temp.linha(6)).situacao, 'processada', 'passada a disputa, registra');

-- ── 7. O código do erro nunca levanta outro erro ─────────────────────────────
select is(privado.codigo_do_erro('{"code":"estorno_em_andamento"}', 'PGRST'), 'estorno_em_andamento', 'JSON válido');
select is(privado.codigo_do_erro('{"message":"x"}', 'PGRST'), 'erro_pgrst', 'JSON sem code');
select is(privado.codigo_do_erro('{"code":" "}', 'PGRST'), 'erro_pgrst', 'code vazio');
select is(privado.codigo_do_erro('texto solto', 'PGRST'), 'erro_pgrst', 'texto solto');
select is(privado.codigo_do_erro(null, 'PGRST'), 'erro_pgrst', 'nulo');
select is(privado.codigo_do_erro('{"code":"Nome Sobrenome nao pagou"}', 'PGRST'), 'erro_pgrst', 'code com texto livre');
select is(privado.codigo_do_erro('{"code":"' || repeat('a', 61) || '"}', 'PGRST'), 'erro_pgrst', 'code longo demais');
select is(privado.codigo_do_erro('deadlock detected', '40P01'), 'erro_40p01', 'outro erro leva o SQLSTATE');

-- ── 8. Origem, situação e ocorrência andam juntas ────────────────────────────
-- Vaga e posição `n` em dia próprio, além das oito do preparo.
create function pg_temp.nova(n int) returns void language sql as $$
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
    valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
    responsavel_local, modo, chave_cliente, publicado_por)
  values (pg_temp.chave(10 + n), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
    now() + (n || ' days')::interval, now() + ((n + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
    13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + n), pg_temp.chave(1));
  insert into public.posicao (id, vaga_id, inicio_em, fim_em)
  select pg_temp.chave(20 + n), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(10 + n);
$$;

select throws_ok(format(
    'insert into privado.pagamento_devolucao_pendente (cobranca_id, posicao_id, origem, situacao)
     values (%L, %L, %L, %L)', pg_temp.chave(48), pg_temp.chave(28), c.origem, c.situacao),
  '23514', 'new row for relation "pagamento_devolucao_pendente" violates check constraint "pagamento_devolucao_pendente_origem_valida"',
  c.caso)
  from (values ('cancelamento', 'a_processar', 'cancelamento sem ocorrência'),
               ('pagamento_sem_turno', 'a_processar', 'sem turno nunca entra para processar')) c(origem, situacao, caso);

select pg_temp.nova(n) from generate_series(11, 13) n;
update privado.pagamento_devolucao_pendente set situacao = 'processada' where situacao = 'a_processar';

-- ── 9. Cancelar uma vaga com duas posições pagas (DEV-C02) ───────────────────
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (pg_temp.chave(19), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + interval '9 days', now() + interval '10 days', 'Teste', 'POINT(-47 -15)',
  13000, 2, false, false, false, 'Teste', 'urgencia', pg_temp.chave(19), pg_temp.chave(1));
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(n), id, inicio_em, fim_em from public.vaga, unnest(array[29, 30]) n
 where id = pg_temp.chave(19);
select pg_temp.cobrar(9);
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(40), pg_temp.chave(30), pg_temp.chave(1), pg_temp.chave(6));
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
values (pg_temp.chave(50), pg_temp.chave(40), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
select pg_temp.receber(n, 'recebida', 13488, true) from unnest(array[9, 10]) n;
update public.posicao set estado = 'confirmada', confirmado_em = privado.agora(),
  profissional_id = case when id = pg_temp.chave(29) then pg_temp.chave(3) else pg_temp.chave(6) end
 where id in (pg_temp.chave(29), pg_temp.chave(30));
select set_config('request.jwt.claims',
  json_build_object('sub', pg_temp.chave(1), 'role', 'authenticated')::text, true);
select lives_ok($$ select public.cancelar_vaga(pg_temp.chave(19), 'Cancelamento de teste') $$, 'cancela a vaga');
select is((select count(*)::int from privado.pagamento_devolucao_pendente
            where posicao_id in (pg_temp.chave(29), pg_temp.chave(30)) and situacao = 'a_processar'), 2,
  'uma linha por turno pago');
select is(privado.processar_devolucao_pendente(), true, 'processa a primeira');
select is((select count(*)::int from privado.pagamento_devolucao_pendente
            where posicao_id in (pg_temp.chave(29), pg_temp.chave(30)) and situacao = 'processada'), 1,
  'uma linha por transação');
select is(privado.processar_devolucao_pendente(), true, 'processa a segunda');
select is(privado.processar_devolucao_pendente(), false, 'e acabou');
select is((select string_agg(p.estado || '/' || p.valor_centavos, ',') from privado.pagamento_pedido_estorno p
            where p.cobranca_id in (pg_temp.chave(49), pg_temp.chave(50))), 'pendente/13488,pendente/13488',
  'dois pedidos integrais');

-- ── 10. O que falta devolver, e o que já foi (DEV-C03) ───────────────────────
select pg_temp.cobrar(11);
select pg_temp.receber(11);
select pg_temp.pedir(11, 3000, 3000, 211);
select pg_temp.concluir(211, 'concluido');
select privado.processar_devolucao_pendente();
select is((select p.valor_centavos || '/' || p.repasse_centavos from privado.pagamento_pedido_estorno p
            where p.id = (pg_temp.linha(11)).pedido_id), '10488/10000', 'o saldo, com o repasse que resta');
select pg_temp.cobrar(12);
select pg_temp.receber(12);
select pg_temp.pedir(12, 13488, 13000, 212);
select pg_temp.concluir(212, 'concluido');
select privado.processar_devolucao_pendente();
select is((pg_temp.linha(12)).situacao || '/' || (pg_temp.linha(12)).motivo, 'processada/ja_devolvida',
  'já devolvida sai da fila');
select is((select count(*)::int from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(52)), 1,
  'sem pedido novo');
select is((select count(*)::int from privado.listar_devolucoes_pendentes() where cobranca_id = pg_temp.chave(52)), 0,
  'e fora da lista da operação');

-- ── 11. Fechamento sem check-in passa pela fila e sai recusado (DEV-C04) ─────
select pg_temp.cobrar(13);
select pg_temp.receber(13, 'recebida', 13488, true);
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(3),
  confirmado_em = privado.agora() where id = pg_temp.chave(33);
select set_config('teste.recusadas', pg_temp.alertas('devolucao_recusada')::text, true);
select set_config('frila.agora', (select (fim_em + interval '1 minute')::text from public.posicao
  where id = pg_temp.chave(33)), true);
select privado.fechar_turnos_passados();
select is((pg_temp.linha(13)).origem || '/' || (pg_temp.linha(13)).situacao, 'cancelamento/a_processar',
  'o fechamento real grava a linha');
select privado.processar_devolucao_pendente() from generate_series(1, 5);
select is((select p.estado || '/' || p.ultimo_motivo from privado.pagamento_pedido_estorno p
            where p.id = (pg_temp.linha(13)).pedido_id), 'recusado/sem_checkin', 'o pedido sai recusado');
select is((select p.chave from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(13)).pedido_id),
  (pg_temp.linha(13)).ocorrencia_id, 'com a ocorrência como chave');
select is(pg_temp.alertas('devolucao_recusada'), current_setting('teste.recusadas')::int + 1, 'um alerta');
select is((select motivo from privado.listar_devolucoes_pendentes() where cobranca_id = pg_temp.chave(53)),
  'sem_checkin', 'e aparece para a operação');

select * from finish();
rollback;
