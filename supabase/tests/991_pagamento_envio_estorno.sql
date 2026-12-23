-- 991_pagamento_envio_estorno.sql
-- PR-08b: fila do estorno. Só `concluido` devolve; só o total libera posição e agenda; nunca reenvia às cegas.

begin;
select plan(161);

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
       unnest(array['privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid)',
                    'privado.reivindicar_pedido_estorno(text)',
                    'privado.situacao_envio_estorno(text)',
                    'privado.reivindicar_envio_estorno(text, bigint)',
                    'privado.recusar_credencial_estorno(integer)',
                    'privado.liberar_lugar_estorno(uuid, text, text, text)',
                    'privado.anotar_carteira_estorno(text, text)',
                    'privado.concluir_pedido_estorno(uuid, text, integer, text)']) f;
select ok(not has_table_privilege('service_role', 'privado.pagamento_pedido_estorno', 'insert'),
  'ninguém grava na fila por fora das funções');

-- ── 2. Registro ──────────────────────────────────────────────────────────────
select pg_temp.cobrar(1);
select throws_ok('select pg_temp.pedir(1, 13488, 13000, 101)', 'PGRST', null, 'sem recebimento não há estorno');
-- Cada erro com o seu código: o contrato traduz 23505 como cobrança já aberta e 23P01 como horário ocupado.
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
values (pg_temp.chave(61), pg_temp.chave(21), pg_temp.chave(1), pg_temp.chave(3)),
       (pg_temp.chave(66), pg_temp.chave(26), pg_temp.chave(1), pg_temp.chave(3));
create function pg_temp.outra_cobranca(n int) returns text language sql as $$
  select format('insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
                 values (%L, %L, ''asaas'', ''wal_prof_a'', privado.agora() + interval ''10 minutes'')',
                pg_temp.chave(70 + n), pg_temp.chave(60 + n))
$$;
select throws_ok(pg_temp.outra_cobranca(1), '23505', null, 'mesma posição: cobrança já aberta');
select throws_ok(pg_temp.outra_cobranca(6), '23P01', null, 'outra posição no mesmo horário: horário ocupado');
-- Turno ainda de pé: cobrança nova não nasce em posição cancelada.
select pg_temp.receber(1, 'recebida', 13488, true);
select throws_ok('select pg_temp.pedir(1, 13489, 13000, 101)', 'PGRST', null, 'não devolve mais que o total');
select pg_temp.cancelar(21);
select throws_ok('select pg_temp.pedir(1, 100, 101, 101)', 'PGRST', null, 'repasse não passa do valor');
select lives_ok('select pg_temp.pedir(1, 13488, 13000, 101)', 'registra o estorno total');
select is(pg_temp.pedir(1, 13488, 13000, 101), (pg_temp.pedido(101)).id, 'mesma chave devolve o mesmo pedido');
select throws_ok('select pg_temp.pedir(1, 100, 0, 101)', 'PGRST', null, 'mesma chave com outro valor é recusada');
select throws_ok('select pg_temp.pedir(1, 100, 0, 102)', 'PGRST', null, 'um estorno aberto por cobrança');


-- ── 3. Envio com geração desligada e conta suspensa ──────────────────────────
update privado.pagamento_configuracao set ativo = false;
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(1);
select is(pg_temp.enviar(), 'enviar', 'devolve mesmo desligado e suspenso');
select is(pg_temp.enviar(), null, 'não reivindica duas vezes');
update public.usuario set estado = 'ativa' where id = pg_temp.chave(1);

-- ── 4. Aceito não é devolvido ────────────────────────────────────────────────
select is(pg_temp.concluir(101, 'aguardando_autorizacao'), 'aguardando', 'aguarda autorização');
select is(pg_temp.intencao(101), 'pendente_autorizacao', 'estado próprio na intenção');
select throws_ok(pg_temp.confirmar(21, 6), '23P01', null, 'enquanto não conclui, a posição segue presa');
select throws_ok(pg_temp.confirmar(26, 3), '23P01', null, 'e a agenda também');
select is(pg_temp.concluir(101, 'saldo_insuficiente'), 'aguardando', 'quem consulta não reabre envio');
select is((select count(*)::int from privado.reivindicar_pedido_estorno('emissora')), 0, 'respeita a espera');
select pg_temp.passar('1 minute');
select is((select acao from privado.reivindicar_pedido_estorno('emissora')), 'consultar', 'depois só consulta');
select is(pg_temp.concluir(101, 'estado_desconhecido'), 'aguardando', 'estado desconhecido nunca conclui');

-- ── 5. Total concluído libera uma vez ────────────────────────────────────────
select throws_ok(
  $$ update privado.pagamento_cobranca set devolvida_em = privado.agora() where id = pg_temp.chave(41) $$,
  '23514', 'devolução incompleta', 'não marca devolvida sem estorno concluído');
select is(pg_temp.concluir(101, 'concluido'), 'concluido', 'conclui');
select is(pg_temp.intencao(101), 'concluida', 'intenção concluída');
select ok((select devolvida_em is not null and cobranca_estado = 'recebida'
             from privado.pagamento_cobranca where id = pg_temp.chave(41)), 'marca a devolução, sem mudar o estado');
select throws_ok(
  $$ update privado.pagamento_cobranca set devolvida_em = null where id = pg_temp.chave(41) $$,
  '23514', 'mudança de cobrança inválida', 'a marca não volta');
select is(pg_temp.concluir(101, 'cancelado'), 'concluido', 'resultado atrasado não regride');
update privado.pagamento_configuracao set ativo = true;
select lives_ok(pg_temp.outra_cobranca(6), 'a agenda solta para uma cobrança nova no mesmo horário');
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(76);
select pg_temp.concluir(101, 'credencial_recusada');
select ok((select ativo from privado.pagamento_configuracao), 'pedido terminado não desliga a geração');
select lives_ok(pg_temp.confirmar(26, 3), 'agenda livre');
select lives_ok(pg_temp.confirmar(21, 6), 'posição livre para outra pessoa');

-- ── 6. Parcial não libera ────────────────────────────────────────────────────
update privado.pagamento_configuracao set ativo = true;
select pg_temp.cobrar(2);
select pg_temp.receber(2);
select pg_temp.pedir(2, 5000, 4000, 103);
select pg_temp.enviar();
select pg_temp.concluir(103, 'concluido');
select ok((select devolvida_em is null from privado.pagamento_cobranca where id = pg_temp.chave(42)),
  'parcial não libera');

-- ── 7. Sem saldo: espera com teto ────────────────────────────────────────────
select pg_temp.pedir(2, 8488, 8000, 104);
select pg_temp.enviar();
select is(pg_temp.concluir(104, 'saldo_insuficiente'), 'aguardando_saldo', 'fica na fila, visível');
select is(pg_temp.intencao(104), 'registrada', 'não vira devolvido nem some');
do $$
begin
  for i in 2..8 loop
    perform pg_temp.passar('25 hours');
    perform pg_temp.enviar();
    perform pg_temp.concluir(104, 'saldo_insuficiente');
  end loop;
end $$;
select is((pg_temp.pedido(104)).estado, 'revisao_manual', 'no teto vai para uma pessoa');

-- ── 8. Envio interrompido: nunca reenvia ─────────────────────────────────────
select pg_temp.cobrar(3);
select pg_temp.receber(3);
select pg_temp.pedir(3, 13488, 13000, 105);
select pg_temp.enviar();
select pg_temp.passar('61 seconds');
select is((select acao from privado.reivindicar_pedido_estorno('emissora')), 'consultar', 'enviando velho só consulta');
do $$
begin
  for i in 1..6 loop
    perform pg_temp.concluir(105, 'ausente');
  end loop;
end $$;
select is((pg_temp.pedido(105)).estado, 'revisao_manual', 'sem prova, vai para uma pessoa');
select is(pg_temp.intencao(105), 'desconhecida', 'e a intenção não é recusada');

-- ── 9. Credencial recusada e cancelamento ────────────────────────────────────
update privado.pagamento_configuracao set ativo = true;
select pg_temp.cobrar(4);
select pg_temp.receber(4);
select pg_temp.pedir(4, 13488, 13000, 106);
select is(privado.situacao_envio_estorno('emissora'), 'lugar_ocupado', 'o que ficou sem prova segura o lugar');
select is(pg_temp.enviar(), null, 'e nada é enviado');
select pg_temp.passar('2 hours');
select privado.reivindicar_pedido_estorno('emissora');
select is(pg_temp.alertas('estorno_segurando_fila'), 1, 'não para os outros em silêncio');
create function pg_temp.liberar(chave_n int, conferencia text default 'painel do provedor') returns text language sql as $$
  select format('select privado.liberar_lugar_estorno(%L, ''operacao'', %L, ''sem estorno no provedor'')',
    (pg_temp.pedido(chave_n)).id, conferencia)
$$;
select throws_ok(pg_temp.liberar(105, '  '), 'PGRST', null, 'sem o registro da conferência não libera');
select lives_ok(pg_temp.liberar(105), 'com quem, o que conferiu e o motivo, libera');
select ok((select (lugar_liberado_em, lugar_liberado_por, lugar_conferencia) is not null
             and lugar_motivo = 'sem estorno no provedor' from pg_temp.pedido(105)), 'e fica registrado');
select throws_ok(pg_temp.liberar(105), 'PGRST', null, 'só há o que liberar uma vez');
select pg_temp.enviar();
select is(pg_temp.concluir(106, 'credencial_recusada'), 'pendente', 'volta para a fila');
select ok(not (select ativo from privado.pagamento_configuracao), 'e a geração para');
update privado.pagamento_configuracao set estorno_ativo = true;
select pg_temp.passar('1 hour');
select pg_temp.enviar();
select pg_temp.concluir(106, 'cancelado');
select is(pg_temp.intencao(106), 'recusada', 'cancelado no provedor não vira devolvido');

-- ── 10. Saldo lido por nós e um por vez ─────────────────────────────────────
update privado.pagamento_configuracao
   set ativo = true, estorno_ativo = true, estorno_margem_centavos = null, estorno_reserva_minima_centavos = null;
select pg_temp.cobrar(5);
select pg_temp.receber(5);
select pg_temp.pedir(5, 13488, 13000, 107);
select pg_temp.passar('1 second');
select pg_temp.pedir(4, 1000, 0, 108);
select is(privado.situacao_envio_estorno('emissora'), 'sem_limite_configurado', 'sem limite não envia e diz por quê');
select is(pg_temp.enviar(), null, 'e o banco também não entrega o envio');
update privado.pagamento_configuracao set estorno_margem_centavos = 500, estorno_reserva_minima_centavos = 20000;
select is(privado.situacao_envio_estorno('outra'), 'outra_conta', 'saldo de outra conta não serve');
select is(privado.situacao_envio_estorno('emissora'), 'ler_saldo', 'há envio: ler o saldo');
select is((select valor_centavos from privado.reivindicar_envio_estorno('emissora', 10000)), 1000::bigint,
  'o grande sem saldo não impede o menor');
select ok((pg_temp.pedido(107)).estado = 'aguardando_saldo' and (pg_temp.pedido(107)).faltas_saldo = 1
  and (pg_temp.pedido(107)).recusas_saldo = 0, 'falta lida por nós não conta como recusa');
select is(pg_temp.intencao(107), 'registrada', 'nem vira devolvido');
select ok(pg_temp.alertas('reserva_emissora_baixa') = 1 and pg_temp.alertas('estorno_aguardando_saldo') = 1,
  'alerta a reserva baixa e o pedido sem saldo');
select is(pg_temp.enviar(), null, 'um por vez, mesmo com saldo de sobra');
select pg_temp.concluir(108, 'aguardando_autorizacao');
select is(pg_temp.enviar(13987), null, 'valor mais margem não cabe por um centavo');
select is(pg_temp.enviar(13988), 'enviar', 'cabe: vai antes da hora, por esperar só a nossa leitura');

-- Sexta consulta: os dois alertas ficam.
select set_config('teste.antes', pg_temp.alertas('estorno_estado_desconhecido')::text, true);
do $$
begin
  for i in 1..5 loop
    perform pg_temp.concluir(108, 'aguardando_autorizacao');
  end loop;
end $$;
update privado.pagamento_pedido_estorno set consultas = 5 where chave = pg_temp.chave(108);
select pg_temp.concluir(108, 'estado_desconhecido');
select ok(pg_temp.alertas('estorno_parado_no_provedor') >= 1
  and pg_temp.alertas('estorno_estado_desconhecido') = current_setting('teste.antes')::int + 1,
  'um alerta não apaga o outro');

select pg_temp.concluir(107, 'credencial_na_conferencia');
select ok((pg_temp.pedido(107)).estado = 'incerto' and (pg_temp.pedido(107)).ocupa_lugar
  and not (select ativo from privado.pagamento_configuracao), 'segue incerto, com o lugar, e a geração para');
select throws_ok(pg_temp.liberar(107), 'PGRST', null, 'incerto não se libera à mão');
select throws_ok(format('update privado.pagamento_pedido_estorno set ocupa_lugar = true, estado = ''aguardando'' where chave = %L',
    pg_temp.chave(108)),
  '23505', 'duplicate key value violates unique constraint "pagamento_estorno_um_por_emissora"', 'um por emissora no banco');

select throws_ok(format('update privado.pagamento_configuracao set %s = -1', c.coluna), '23514',
  'new row for relation "pagamento_configuracao" violates check constraint "' || c.regra || '"', c.regra)
  from (values
    ('estorno_margem_centavos', 'pagamento_estorno_margem_valida'),
    ('estorno_reserva_minima_centavos', 'pagamento_estorno_reserva_valida')
  ) c(coluna, regra);

-- ── 11. Regras da tabela ─────────────────────────────────────────────────────
select throws_ok(format('update privado.pagamento_pedido_estorno set %s where chave = %L', c.mudanca, pg_temp.chave(106)),
  '23514', 'new row for relation "pagamento_pedido_estorno" violates check constraint "' || c.regra || '"', c.regra)
  from (values
    ('repasse_centavos = valor_centavos + 1', 'pagamento_estorno_pedido_valores_validos'),
    ('estado = ''outro''', 'pagamento_estorno_pedido_estado_valido'),
    ('consultas = -1', 'pagamento_estorno_pedido_contadores_validos'),
    ('faltas_saldo = -1', 'pagamento_estorno_pedido_contadores_validos'),
    ('ocupa_lugar = true', 'pagamento_estorno_pedido_lugar_valido'),
    ('ultimo_motivo = ''Nome Sobrenome''', 'pagamento_estorno_pedido_motivo_sanitizado'),
    ('lugar_liberado_em = now()', 'pagamento_estorno_pedido_liberacao_registrada')
  ) c(mudanca, regra);
select throws_ok(format('update privado.pagamento_pedido_estorno set chave = %L where chave = %L', pg_temp.chave(101), pg_temp.chave(106)),
  '23505', 'duplicate key value violates unique constraint "pagamento_estorno_pedido_chave_unica"', 'chave única');
select throws_ok(format('update privado.pagamento_pedido_estorno set intencao_id = %L where chave = %L',
    (pg_temp.pedido(101)).intencao_id, pg_temp.chave(106)),
  '23505', 'duplicate key value violates unique constraint "pagamento_estorno_pedido_intencao_unica"', 'um pedido por intenção');

-- ── 12. União com o recebimento e o turno ────────────────────────────────────
select throws_ok(
  $$ update privado.pagamento_cobranca set recebimento_valor_centavos = 1 where id = pg_temp.chave(41) $$,
  '23514', 'mudança de cobrança inválida', 'o recebimento continua imutável depois da devolução');
select throws_ok(
  $$ update privado.pagamento_cobranca set turno_id = pg_temp.chave(82) where id = pg_temp.chave(41) $$,
  '23514', 'mudança de cobrança inválida', 'e o turno também');

-- Em revisão com recebimento gravado: devolve até o que entrou, e isso basta para soltar.
update privado.pagamento_configuracao set ativo = true, estorno_ativo = true;
select pg_temp.cobrar(7);
select throws_ok('select pg_temp.pedir(7, 100, 0, 109)', 'PGRST', null, 'sem recebimento, nem em revisão');
select pg_temp.receber(7, 'revisao_manual', 10000);
select throws_ok('select pg_temp.pedir(7, 10001, 9000, 109)', 'PGRST', null, 'não devolve mais do que entrou');
select lives_ok('select pg_temp.pedir(7, 10000, 9000, 109)', 'devolve o que entrou');

-- ── 13. Devolução que nós pedimos não alerta ─────────────────────────────────
create function pg_temp.provedor_diz(n int, motivo text) returns text language sql as $$
  select privado.aplicar_consulta_cobranca_pagamento(
    p_cobranca_id => pg_temp.chave(40 + n), p_status_provedor => 'ESTORNO_OU_DISPUTA', p_motivo => motivo)
$$;
create function pg_temp.revisoes() returns int language sql as $$
  select count(*)::int from privado.falha_execucao where origem = 'aplicar_avisos' and codigo = 'cobranca_revisao_manual'
$$;
select pg_temp.concluir(109, 'aguardando_autorizacao');
select is(pg_temp.provedor_diz(7, 'refund_in_progress'), 'estorno_nosso', 'devolução pedida por nós');
select ok((pg_temp.pedido(109)).proxima_em = privado.agora() and (pg_temp.pedido(109)).estado = 'aguardando',
  'adianta a consulta sem concluir');
select pg_temp.concluir(109, 'concluido');
select ok((select devolvida_em is not null from privado.pagamento_cobranca where id = pg_temp.chave(47)),
  'o total do que entrou solta a cobrança');
select set_config('teste.revisoes', pg_temp.revisoes()::text, true);
select is(pg_temp.provedor_diz(1, 'refunded'), 'estorno_nosso', 'total devolvido por nós não alerta');
select is(pg_temp.revisoes(), current_setting('teste.revisoes')::int, 'nenhum alerta');
select is(pg_temp.provedor_diz(1, 'chargeback_requested'), 'revisao_manual', 'disputa alerta sempre');
select is(pg_temp.provedor_diz(2, 'refunded'), 'revisao_manual', 'devolvido mais do que pedimos alerta');
-- Cobrança dedicada (n=500) para testar estorno externo sem poluir a cobrança 8 usada na seção 15.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
values (pg_temp.chave(510), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + interval '500 days', now() + interval '501 days', 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(510), pg_temp.chave(1));
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(520), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(510);
select pg_temp.cobrar(500);
select pg_temp.receber(500, 'recebida', 13488, true);
select is(pg_temp.provedor_diz(500, 'refunded'), 'revisao_manual', 'devolução sem pedido nosso alerta');
select is(pg_temp.revisoes(), current_setting('teste.revisoes')::int + 3, 'três alertas');

-- ── 14. Conta não conferida fica gravada, uma vez por episódio ───────────────
select privado.anotar_carteira_estorno('emissora', 'chave_de_outra_conta') from generate_series(1, 2);
select is(pg_temp.alertas('conta_do_estorno_nao_conferida'), 1, 'um alerta por episódio');
select privado.anotar_carteira_estorno('emissora', null);
select privado.anotar_carteira_estorno('emissora', 'carteira_nao_conferida');
select is(pg_temp.alertas('conta_do_estorno_nao_conferida'), 2, 'episódio novo alerta de novo');

-- ── 15. Devolver qualquer valor: só com cancelamento de pessoa antes do início ────────
select pg_temp.cobrar(8);
select pg_temp.receber(8, 'recebida', 13488, true);
-- Só no teste: a ocorrência é imutável.
alter table public.ocorrencia disable trigger ocorrencia_imutavel;
-- E o check-in gravado em posição cancelada é o da corrida antiga com o cancelamento.
alter table public.turno disable trigger turno_checkin_nunca_em_posicao_cancelada;
create temporary table recusada as select (privado.registrar_pedido_estorno(
  pg_temp.chave(48), 13488, 13000, pg_temp.chave(120))).*;
select is((select estado || '/' || ultimo_motivo from recusada), 'recusado/turno_de_pe',
  'total com o turno de pé é recusado, com motivo');
select is(pg_temp.alertas('devolucao_recusada'), 1, 'e alerta');
select is(pg_temp.intencao(120), 'recusada', 'a intenção não fica aberta');
-- 1 centavo e o total menos 1 centavo seguem a mesma regra.
create function pg_temp.pedir_quase(um int, quase int) returns text language sql as $$
  select pg_temp.pedir(8, 1, 0, um);
  select pg_temp.pedir(8, 13487, 13000, quase);
  select (pg_temp.pedido(um)).ultimo_motivo || '/' || (pg_temp.pedido(quase)).ultimo_motivo
$$;
select is(pg_temp.pedir_quase(121, 122), 'turno_de_pe/turno_de_pe', 'turno de pé: nem 1 centavo');

create function pg_temp.recusa() returns text language sql as $$
  select privado.motivo_recusa_devolucao(pg_temp.chave(48))
$$;
update public.posicao set estado = 'cumprida', confirmado_em = privado.agora(), profissional_id = (
   select q.favorecido_profissional_id from privado.pagamento_cobranca c
     join privado.pagamento_cotacao q on q.id = c.cotacao_id where c.id = pg_temp.chave(48))
 where id = pg_temp.chave(28);
select is(pg_temp.recusa(), 'turno_cumprido', 'turno cumprido');
select is(pg_temp.pedir_quase(125, 126), 'turno_cumprido/turno_cumprido', 'cumprido: nem 1 centavo');
update public.posicao set estado = 'cancelada' where id = pg_temp.chave(28);
select is(pg_temp.recusa(), 'sem_ocorrencia_de_cancelamento', 'cancelada sem ocorrência não prova nada');
select pg_temp.cancelar(28, 'vaga_cancelada', '2 hours');
select is(pg_temp.recusa(), null, 'cancelada por pessoa antes do início');
select pg_temp.cancelar(28, 'no_show_sem_checkin', '1 hour');
select is(pg_temp.recusa(), 'sem_checkin', 'o fechamento automático não serve, mesmo datado antes');
select is(pg_temp.pedir_quase(127, 128), 'sem_checkin/sem_checkin', 'sem check-in: nem 1 centavo');
select pg_temp.cancelar(28, 'reabertura_por_atraso', '50 minutes');
select is(pg_temp.recusa(), 'sem_checkin', 'nem a reabertura por atraso');
select pg_temp.cancelar(28, 'desisti', '0 seconds');
select is(pg_temp.recusa(), 'cancelado_apos_inicio', 'no instante do início já não serve');
select pg_temp.cancelar(28, 'desisti', '-1 hour');
select is(pg_temp.recusa(), 'cancelado_apos_inicio', 'a mais recente é a que vale');
delete from public.ocorrencia where posicao_id = pg_temp.chave(28) and criada_em >= (
  select inicio_em - interval '1 hour' from public.posicao where id = pg_temp.chave(28));
update public.turno set checkin_em = privado.agora(), checkin_tipo = 'manual' where id = pg_temp.chave(88);
select is(pg_temp.recusa(), 'com_checkin', 'com check-in não devolve sozinho');
update public.turno set checkin_em = null, checkin_tipo = null where id = pg_temp.chave(88);
select pg_temp.pedir(8, 100, 0, 130);
select is((pg_temp.pedido(130)).estado, 'pendente', 'cancelamento válido: parcial aceito');
select pg_temp.concluir(130, 'concluido');
select pg_temp.pedir(8, 13388, 13000, 123);
select is((pg_temp.pedido(123)).estado, 'pendente', 'tudo verdade: aceita');

-- Reconferido antes de enviar.
select pg_temp.cancelar(28, 'desisti', '-1 hour');
update privado.pagamento_pedido_estorno set ocupa_lugar = false where ocupa_lugar;
update privado.pagamento_pedido_estorno set estado = 'recusado', proxima_em = null
  where estado in ('pendente', 'aguardando_saldo') and chave <> pg_temp.chave(123);
select is(pg_temp.enviar(), null, 'na hora de enviar, a recusa vale de novo');
select is((pg_temp.pedido(123)).ultimo_motivo, 'cancelado_apos_inicio', 'e fica gravada');

-- ── 16. Chave própria do envio e ritmo de leitura do saldo ───────────────────
delete from public.ocorrencia where posicao_id = pg_temp.chave(28) and motivo = 'desisti';
select pg_temp.pedir(8, 13388, 13000, 124);
update privado.pagamento_configuracao set estorno_ativo = false, estorno_reserva_minima_centavos = 0;
select is(privado.situacao_envio_estorno('emissora'), 'estorno_desligado', 'envio desligado não lê saldo');
select is(pg_temp.enviar(), null, 'e o banco não entrega');
select is((pg_temp.pedido(124)).estado, 'pendente', 'a devolução pendente continua registrada');
update privado.pagamento_configuracao set estorno_ativo = true, ativo = false;
select is(pg_temp.enviar(1), null, 'sem saldo');
select is(privado.situacao_envio_estorno('emissora'), 'sem_envio', 'quem só espera saldo não é lido a cada rodada');
select is((pg_temp.pedido(124)).proxima_em, privado.agora() + interval '1 minute', '1 minuto');
select pg_temp.passar('1 minute');
select is(privado.situacao_envio_estorno('emissora'), 'ler_saldo', 'na hora do mais antigo, lê');
select pg_temp.enviar(1);
select is((pg_temp.pedido(124)).proxima_em, privado.agora() + interval '2 minutes', '2 minutos');
select pg_temp.passar('2 minutes');
select pg_temp.enviar(1);
select is((pg_temp.pedido(124)).proxima_em, privado.agora() + interval '5 minutes', '5 minutos');
select pg_temp.passar('5 minutes');
select pg_temp.enviar(1);
select is((pg_temp.pedido(124)).proxima_em, privado.agora() + interval '10 minutes', '10 minutos');
select pg_temp.passar('10 minutes');
select pg_temp.enviar(1);
select is((pg_temp.pedido(124)).proxima_em, privado.agora() + interval '10 minutes', 'e não passa de 10');
select is(pg_temp.enviar(), 'enviar', 'desligar a geração não impede devolver');
update privado.pagamento_configuracao set processamento_ativo = false;
select pg_temp.passar('2 minutes');
select is((select count(*)::int from privado.reivindicar_pedido_estorno('emissora')), 0, 'sem processamento não acompanha');
update privado.pagamento_configuracao set processamento_ativo = true;
select is((select acao from privado.reivindicar_pedido_estorno('emissora')), 'consultar', 'ligado, acompanha');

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

-- O código de recusa que o contrato traduz.
create function pg_temp.codigo(comando text) returns text language plpgsql as $$
declare v_msg text;
begin
  execute comando;
  return 'sem_erro';
exception when sqlstate 'PGRST' then
  get stacked diagnostics v_msg = message_text;
  return v_msg::jsonb ->> 'code';
end $$;
update privado.pagamento_configuracao set ativo = true, processamento_ativo = true, estorno_ativo = true,
  estorno_margem_centavos = 0, estorno_reserva_minima_centavos = 0;
update privado.pagamento_pedido_estorno set ocupa_lugar = false where ocupa_lugar;
update privado.pagamento_pedido_estorno set estado = 'recusado', proxima_em = null
 where estado not in ('concluido', 'recusado', 'revisao_manual');
select pg_temp.nova(n) from generate_series(9, 15) n;

-- ── 17. Em revisão: sem recebimento recusa; com recebimento e sem turno é enviado (DEV-B04) ──
select pg_temp.cobrar(9);
update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual', conta_emissora_id = 'emissora',
  provedor_cobranca_id = 'pay_9' where id = pg_temp.chave(49);
select is(pg_temp.codigo('select pg_temp.pedir(9, 100, 0, 201)'), 'cobranca_sem_recebimento',
  'em revisão sem recebimento');
select pg_temp.cobrar(10);
select pg_temp.receber(10, 'revisao_manual');
select pg_temp.pedir(10, 13488, 13000, 202);
select is((pg_temp.pedido(202)).estado, 'pendente', 'em revisão com recebimento: aceito');
select is(pg_temp.enviar(), 'enviar', 'sem turno não é pulado no envio');
select is((pg_temp.pedido(202)).estado, 'enviando', 'e fica reivindicado');
select pg_temp.concluir(202, 'concluido');

-- ── 18. Valores e devolução em duas parciais (DEV-B05) ───────────────────────
select pg_temp.cobrar(11);
select pg_temp.receber(11);
select is(pg_temp.codigo('select pg_temp.pedir(11, 0, 0, 203)'), 'valor_invalido', 'valor zero');
select is(pg_temp.codigo('select pg_temp.pedir(11, 100, -1, 203)'), 'repasse_invalido', 'repasse negativo');
select pg_temp.pedir(11, 5000, 4000, 203);
select pg_temp.concluir(203, 'concluido');
select ok((select devolvida_em is null from privado.pagamento_cobranca where id = pg_temp.chave(51)),
  'a primeira parcial não marca a devolução');
select throws_ok(
  $$ update privado.pagamento_cobranca set devolvida_em = privado.agora() where id = pg_temp.chave(51) $$,
  '23514', 'devolução incompleta', 'nem à mão');
select throws_ok(pg_temp.confirmar(31, 6), '23P01', null, 'e a posição segue presa');
select pg_temp.pedir(11, 8488, 8000, 204);
select pg_temp.concluir(204, 'concluido');
select ok((select devolvida_em is not null from privado.pagamento_cobranca where id = pg_temp.chave(51)),
  'a segunda fecha o total e marca');
select is(pg_temp.codigo('select pg_temp.pedir(11, 1, 0, 205)'), 'valor_invalido', 'depois do total, nem 1 centavo');
select lives_ok(pg_temp.confirmar(31, 6), 'posição solta');

-- ── 19. Divergência antes do POST solta o lugar da emissora (DEV-B18) ────────
select pg_temp.cobrar(14);
select pg_temp.receber(14);
select pg_temp.pedir(14, 13488, 13000, 208);
select is(pg_temp.enviar(), 'enviar', 'reivindicado');
select ok((pg_temp.pedido(208)).ocupa_lugar, 'ocupa o lugar');
select set_config('teste.divergentes', pg_temp.alertas('estorno_divergente')::text, true);
select is(pg_temp.concluir(208, 'revisao_sem_envio'), 'revisao_manual', 'vai para uma pessoa');
select ok(not (pg_temp.pedido(208)).ocupa_lugar, 'e solta o lugar');
select is(pg_temp.alertas('estorno_divergente'), current_setting('teste.divergentes')::int + 1, 'com alerta');
select pg_temp.cobrar(15);
select pg_temp.receber(15);
select pg_temp.pedir(15, 13488, 13000, 209);
select is(pg_temp.enviar(), 'enviar', 'o seguinte é enviado');
select pg_temp.concluir(209, 'concluido');

-- ── 20. Turno fechado sem check-in pela rotina real (DEV-B07) ────────────────
select pg_temp.cobrar(n), pg_temp.receber(n, 'recebida', 13488, true) from unnest(array[12, 13]) n;
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(3),
  confirmado_em = privado.agora() where id = pg_temp.chave(32);
-- Aceite tardio em cima do fim: sem tempo hábil, não conta falta.
update public.posicao set estado = 'confirmada', profissional_id = pg_temp.chave(3),
  confirmado_em = fim_em - interval '1 minute' where id = pg_temp.chave(33);
select set_config('frila.agora', (select (fim_em + interval '1 minute')::text from public.posicao
  where id = pg_temp.chave(33)), true);
select privado.fechar_turnos_passados();
select is((select string_agg(estado || '/' || falta, ',' order by id) from public.posicao
            where id in (pg_temp.chave(32), pg_temp.chave(33))), 'cancelada/true,cancelada/false',
  'a rotina fecha com e sem falta');
select set_config('teste.recusadas', pg_temp.alertas('devolucao_recusada')::text, true);
select pg_temp.pedir(12, 13488, 13000, 206);
select pg_temp.pedir(13, 13488, 13000, 207);
select is((pg_temp.pedido(206)).estado || '/' || (pg_temp.pedido(206)).ultimo_motivo, 'recusado/sem_checkin',
  'no-show com falta: recusa');
select is((pg_temp.pedido(207)).estado || '/' || (pg_temp.pedido(207)).ultimo_motivo, 'recusado/sem_checkin',
  'aceite tardio sem falta: recusa igual');
select is(pg_temp.intencao(206) || '/' || pg_temp.intencao(207), 'recusada/recusada', 'intenções recusadas');
select is(pg_temp.alertas('devolucao_recusada'), current_setting('teste.recusadas')::int + 2, 'um alerta cada');
select is(pg_temp.enviar(), null, 'nada vai ao provedor');

select * from finish();
rollback;
