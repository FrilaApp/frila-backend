-- 985_pagamento_envio_estorno.sql
-- PR-08b: fila do estorno. Só `concluido` devolve; só o total libera posição e agenda; nunca reenvia às cegas.

begin;
select plan(48);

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
from generate_series(1, 6) i;

-- A vaga 16 tem o mesmo horário da 11: serve para provar a agenda.
update public.vaga set (inicio_em, fim_em) = (select inicio_em, fim_em from public.vaga where id = pg_temp.chave(11))
 where id = pg_temp.chave(16);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 6) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (ativo, taxa_bps, pagador_taxa)
values (true, 375, 'casa')
on conflict (id) do update set ativo = true, taxa_bps = 375, pagador_taxa = 'casa';

-- Cobrança `n` (posição 20+n, profissional A). Total 13488, repasse 13000.
create function pg_temp.cobrar(n int) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
end $$;
create function pg_temp.receber(n int) returns void language sql as $$
  update privado.pagamento_cobranca
     set cobranca_estado = 'recebida', conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_' || n
   where id = pg_temp.chave(40 + n)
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

-- ── 1. Acesso ────────────────────────────────────────────────────────────────
select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.registrar_pedido_estorno(uuid, bigint, bigint, uuid)',
                    'privado.reivindicar_pedido_estorno()',
                    'privado.concluir_pedido_estorno(uuid, text, integer, text)']) f;
select ok(not has_table_privilege('service_role', 'privado.pagamento_pedido_estorno', 'insert'),
  'ninguém grava na fila por fora das funções');

-- ── 2. Registro ──────────────────────────────────────────────────────────────
select pg_temp.cobrar(1);
select throws_ok('select pg_temp.pedir(1, 13488, 13000, 101)', 'PGRST', null, 'sem recebimento não há estorno');
select pg_temp.receber(1);
select throws_ok('select pg_temp.pedir(1, 13489, 13000, 101)', 'PGRST', null, 'não devolve mais que o total');
select throws_ok('select pg_temp.pedir(1, 100, 101, 101)', 'PGRST', null, 'repasse não passa do valor');
select lives_ok('select pg_temp.pedir(1, 13488, 13000, 101)', 'registra o estorno total');
select is(pg_temp.pedir(1, 13488, 13000, 101), (pg_temp.pedido(101)).id, 'mesma chave devolve o mesmo pedido');
select throws_ok('select pg_temp.pedir(1, 100, 0, 101)', 'PGRST', null, 'mesma chave com outro valor é recusada');
select throws_ok('select pg_temp.pedir(1, 100, 0, 102)', 'PGRST', null, 'um estorno aberto por cobrança');

-- ── 3. Envio com geração desligada e conta suspensa ──────────────────────────
update privado.pagamento_configuracao set ativo = false;
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(1);
select is((select acao from privado.reivindicar_pedido_estorno()), 'enviar', 'devolve mesmo desligado e suspenso');
select is((select count(*)::int from privado.reivindicar_pedido_estorno()), 0, 'não reivindica duas vezes');
update public.usuario set estado = 'ativa' where id = pg_temp.chave(1);

-- ── 4. Aceito não é devolvido ────────────────────────────────────────────────
select is(pg_temp.concluir(101, 'aguardando_autorizacao'), 'aguardando', 'aguarda autorização');
select is(pg_temp.intencao(101), 'pendente_autorizacao', 'estado próprio na intenção');
select throws_ok(pg_temp.confirmar(21, 6), '23P01', null, 'enquanto não conclui, a posição segue presa');
select throws_ok(pg_temp.confirmar(26, 3), '23P01', null, 'e a agenda também');
select is(pg_temp.concluir(101, 'saldo_insuficiente'), 'aguardando', 'quem consulta não reabre envio');
select is((select count(*)::int from privado.reivindicar_pedido_estorno()), 0, 'respeita a espera');
select pg_temp.passar('1 minute');
select is((select acao from privado.reivindicar_pedido_estorno()), 'consultar', 'depois só consulta');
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
select lives_ok(pg_temp.confirmar(26, 3), 'agenda livre');
select lives_ok(pg_temp.confirmar(21, 6), 'posição livre para outra pessoa');

-- ── 6. Parcial não libera ────────────────────────────────────────────────────
update privado.pagamento_configuracao set ativo = true;
select pg_temp.cobrar(2);
select pg_temp.receber(2);
select pg_temp.pedir(2, 5000, 4000, 103);
select privado.reivindicar_pedido_estorno();
select pg_temp.concluir(103, 'concluido');
select ok((select devolvida_em is null from privado.pagamento_cobranca where id = pg_temp.chave(42)),
  'parcial não libera');

-- ── 7. Sem saldo: espera com teto ────────────────────────────────────────────
select pg_temp.pedir(2, 8488, 8000, 104);
select privado.reivindicar_pedido_estorno();
select is(pg_temp.concluir(104, 'saldo_insuficiente'), 'aguardando_saldo', 'fica na fila, visível');
select is(pg_temp.intencao(104), 'registrada', 'não vira devolvido nem some');
do $$
begin
  for i in 2..8 loop
    perform pg_temp.passar('25 hours');
    perform privado.reivindicar_pedido_estorno();
    perform pg_temp.concluir(104, 'saldo_insuficiente');
  end loop;
end $$;
select is((pg_temp.pedido(104)).estado, 'revisao_manual', 'no teto vai para uma pessoa');

-- ── 8. Envio interrompido: nunca reenvia ─────────────────────────────────────
select pg_temp.cobrar(3);
select pg_temp.receber(3);
select pg_temp.pedir(3, 13488, 13000, 105);
select privado.reivindicar_pedido_estorno();
select pg_temp.passar('61 seconds');
select is((select acao from privado.reivindicar_pedido_estorno()), 'consultar', 'enviando velho só consulta');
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
select privado.reivindicar_pedido_estorno();
select is(pg_temp.concluir(106, 'credencial_recusada'), 'pendente', 'volta para a fila');
select ok(not (select ativo from privado.pagamento_configuracao), 'e a geração para');
select pg_temp.passar('1 hour');
select privado.reivindicar_pedido_estorno();
select pg_temp.concluir(106, 'cancelado');
select is(pg_temp.intencao(106), 'recusada', 'cancelado no provedor não vira devolvido');

-- ── 10. Regras da tabela ─────────────────────────────────────────────────────
select throws_ok(format('update privado.pagamento_pedido_estorno set %s where chave = %L', c.mudanca, pg_temp.chave(106)),
  '23514', 'new row for relation "pagamento_pedido_estorno" violates check constraint "' || c.regra || '"', c.regra)
  from (values
    ('repasse_centavos = valor_centavos + 1', 'pagamento_estorno_pedido_valores_validos'),
    ('estado = ''outro''', 'pagamento_estorno_pedido_estado_valido'),
    ('consultas = -1', 'pagamento_estorno_pedido_contadores_validos'),
    ('ultimo_motivo = ''Nome Sobrenome''', 'pagamento_estorno_pedido_motivo_sanitizado')
  ) c(mudanca, regra);
select throws_ok(format('update privado.pagamento_pedido_estorno set chave = %L where chave = %L', pg_temp.chave(101), pg_temp.chave(106)),
  '23505', 'duplicate key value violates unique constraint "pagamento_estorno_pedido_chave_unica"', 'chave única');
select throws_ok(format('update privado.pagamento_pedido_estorno set intencao_id = %L where chave = %L',
    (pg_temp.pedido(101)).intencao_id, pg_temp.chave(106)),
  '23505', 'duplicate key value violates unique constraint "pagamento_estorno_pedido_intencao_unica"', 'um pedido por intenção');

select * from finish();
rollback;
