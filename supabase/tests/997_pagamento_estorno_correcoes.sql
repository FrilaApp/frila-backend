-- Correções do fluxo de estorno (A1, A3, A10 + itens 2 e 3 da leitura do CTO).

begin;
select plan(41);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 13:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99700000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 997', '+5561999700001', 'c1_997@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 997', '+5561999700002', 'p2_997@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 997', 'TESTE997000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  privado.agora() + ((i + 2) || ' days')::interval,
  privado.agora() + ((i + 3) || ' days')::interval,
  'Teste', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Teste', 'urgencia',
  pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 10) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 10) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (
  ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa,
  estorno_margem_centavos, estorno_reserva_minima_centavos
) values (true, true, true, 375, 'casa', 500, 10000)
on conflict (id) do update set
  ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa',
  estorno_margem_centavos = 500, estorno_reserva_minima_centavos = 10000;

-- Helper: cria cobrança recebida + turno cancelado antes do início por pessoa (elegível à devolução) ou ativo (com_checkin).
create function pg_temp.criar_cobranca(
  n int,
  p_emissora text default 'emissora',
  p_cancelada boolean default true
) returns uuid language plpgsql as $$
declare
  v_cob uuid := pg_temp.chave(40 + n);
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));

  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (v_cob, pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');

  insert into public.turno (id, posicao_id, valor_acordado_centavos)
  values (pg_temp.chave(80 + n), pg_temp.chave(20 + n), 13000);

  update privado.pagamento_cobranca
     set cobranca_estado = 'recebida',
         conta_emissora_id = p_emissora,
         provedor_cobranca_id = 'pay_997_' || n,
         numero_fatura_provedor = '9970' || n,
         turno_id = pg_temp.chave(80 + n),
         recebimento_gravado = true,
         recebimento_valor_centavos = 13488,
         recebimento_provedor_precisao = 'ausente',
         recebimento_conhecido_em = privado.agora() - interval '1 hour'
   where id = v_cob;

  if p_cancelada then
    update public.posicao set estado = 'cancelada' where id = pg_temp.chave(20 + n);
    insert into public.ocorrencia (tipo, posicao_id, autor_id, motivo, criada_em)
    select 'cancelamento', p.id, pg_temp.chave(1), 'vaga_cancelada', p.inicio_em - interval '1 hour'
      from public.posicao p where p.id = pg_temp.chave(20 + n);
  end if;

  return v_cob;
end $$;

-- ── 1. Permissões das funções novas e assinatura antiga removida (10 testes) ─
select ok(
  to_regprocedure('privado.reivindicar_pedido_estorno()') is null,
  'assinatura antiga reivindicar_pedido_estorno() foi removida'
);
select ok(
  to_regprocedure('privado.reivindicar_pedido_estorno(text)') is not null,
  'nova assinatura reivindicar_pedido_estorno(text) existe'
);
select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.anotar_credencial_estorno(text, integer)',
         'privado.encerrar_estorno_revisao_manual(uuid, text, text, text, integer)',
         'privado.registrar_pedido_estorno_operacao(uuid, bigint, bigint, uuid, text, text, text)',
         'privado.reivindicar_pedido_estorno(text)'
       ]) f;

-- ── 2. CHECKs novos (2 testes — matadores de mutação) ────────────────────────
select pg_temp.criar_cobranca(1);
select privado.registrar_pedido_estorno(pg_temp.chave(41), 13488, 13000, pg_temp.chave(101));

select throws_ok(
  $$update privado.pagamento_pedido_estorno
       set revisao_decisao = 'saiu'
     where chave = pg_temp.chave(101)$$,
  '23514', null, 'CHECK pagamento_estorno_revisao_coerente'
);
select throws_ok(
  $$update privado.pagamento_pedido_estorno
       set dispensa_regra_devolucao = true, dispensa_por = 'op_1', dispensa_conferencia = 'ref', dispensa_motivo = 'livre'
     where chave = pg_temp.chave(101)$$,
  '23514', null, 'CHECK pagamento_estorno_dispensa_coerente'
);

-- ── 3. A1: encerrar_estorno_revisao_manual (13 testes) ───────────────────────
-- Caso 3a: intenção 'registrada' (revisao_sem_envio): nao_saiu NÃO precisa esperar 24h.
select privado.reivindicar_envio_estorno('emissora', 50000);
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(101)),
  'revisao_sem_envio', 400, 'divergencia'
);
-- Vistos != outros (0) recusa com 409.
select throws_ok(
  $$select privado.encerrar_estorno_revisao_manual(
      (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(101)),
      'op_1', 'painel-asaas-101', 'nao_saiu', 1)$$,
  'PGRST', null, 'A1: nao_saiu recusa quando estornos_vistos != outros conhecidos'
);
-- Com vistos = 0 e intenção 'registrada', nao_saiu encerra imediatamente sem esperar 24h.
select is(
  (select estado || '/' || ocupa_lugar::text || '/' || revisao_decisao
     from privado.encerrar_estorno_revisao_manual(
       (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(101)),
       'op_1', 'painel-asaas-101', 'nao_saiu', 0)),
  'recusado/false/nao_saiu',
  'A1: nao_saiu com intenção registrada encerra sem esperar 24h e libera novo pedido'
);
-- Repetir com mesmo resultado é idempotente; resultado divergente dá 409.
select is(
  (select estado from privado.encerrar_estorno_revisao_manual(
    (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(101)),
    'op_2', 'painel-asaas-101-b', 'nao_saiu', 0)),
  'recusado',
  'A1: repetir mesma decisão retorna sem mudar'
);
select throws_ok(
  $$select privado.encerrar_estorno_revisao_manual(
      (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(101)),
      'op_2', 'painel-asaas-101-b', 'saiu', 1)$$,
  'PGRST', null, 'A1: repetir com resultado diferente recusa com 409'
);
-- Novo pedido na mesma cobrança agora é aceito!
select is(
  (select estado from privado.registrar_pedido_estorno(pg_temp.chave(41), 13488, 13000, pg_temp.chave(102))),
  'pendente',
  'A1: após nao_saiu, novo pedido na mesma cobrança é aceito'
);
-- Limpa o pedido 102 da fila para não ser reivindicado antes do 103 no caso 3b.
update privado.pagamento_pedido_estorno
   set estado = 'recusado', ocupa_lugar = false, proxima_em = null
 where chave = pg_temp.chave(102);

-- Caso 3b: intenção 'desconhecida' (POST pode ter saído): nao_saiu exige 24h desde envio_iniciado_em.
select pg_temp.criar_cobranca(2);
select privado.registrar_pedido_estorno(pg_temp.chave(42), 13488, 13000, pg_temp.chave(103));
select privado.reivindicar_envio_estorno('emissora', 50000);
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(103)),
  'revisao_manual', 500, 'sem_prova'
);
select throws_ok(
  $$select privado.encerrar_estorno_revisao_manual(
      (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(103)),
      'op_1', 'painel-asaas-103', 'nao_saiu', 0)$$,
  'PGRST', null, 'A1: nao_saiu com intenção desconhecida antes de 24h é recusado'
);
-- Avança 24h -> agora nao_saiu passa!
select set_config('frila.agora', '2026-12-23 13:01:00+00', true);
select is(
  (select estado from privado.encerrar_estorno_revisao_manual(
    (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(103)),
    'op_1', 'painel-asaas-103-24h', 'nao_saiu', 0)),
  'recusado',
  'A1: nao_saiu com intenção desconhecida após 24h é aceito'
);

-- Caso 3c: 'saiu' exige outros + 1, marca devolvida_em e funciona MESMO com contestação aberta (Ajuste 3).
select pg_temp.criar_cobranca(3);
select privado.registrar_pedido_estorno(pg_temp.chave(43), 13488, 13000, pg_temp.chave(104));
select privado.reivindicar_envio_estorno('emissora', 50000);
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(104)),
  'revisao_manual', 500, 'sem_prova'
);
insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
values (pg_temp.chave(43), 'disputa', 'chargeback_requested');
-- vistos = 0 (outros) falha para 'saiu' (exige outros + 1 = 1).
select throws_ok(
  $$select privado.encerrar_estorno_revisao_manual(
      (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(104)),
      'op_1', 'painel-asaas-104', 'saiu', 0)$$,
  'PGRST', null, 'A1: saiu exige estornos_vistos == outros + 1'
);
select is(
  (select estado || '/' || visto_no_provedor::text
     from privado.encerrar_estorno_revisao_manual(
       (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(104)),
       'op_1', 'painel-asaas-104', 'saiu', 1)),
  'concluido/true',
  'A1: saiu conclui e marca visto_no_provedor mesmo com contestação aberta'
);
select is(
  (select (devolvida_em is not null) from privado.pagamento_cobranca where id = pg_temp.chave(43)),
  true,
  'A1: saiu marca devolvida_em na cobrança quando completa o total'
);

-- Caso 3d: 'cancelado_no_provedor' exige outros + 1, recusa intenção, mantém visto_no_provedor=true;
-- e pedido já visto no provedor recusa 'nao_saiu'.
select pg_temp.criar_cobranca(4);
select privado.registrar_pedido_estorno(pg_temp.chave(44), 13488, 13000, pg_temp.chave(105));
select privado.reivindicar_envio_estorno('emissora', 50000);
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(105)),
  'em_processamento', 200, null
);
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(105)),
  'ausente', 200, null
);
select throws_ok(
  $$select privado.encerrar_estorno_revisao_manual(
      (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(105)),
      'op_1', 'painel-asaas-105', 'nao_saiu', 0)$$,
  'PGRST', null, 'A1: nao_saiu é recusado se pedido já foi visto no provedor'
);
select is(
  (select estado || '/' || visto_no_provedor::text || '/' || revisao_decisao
     from privado.encerrar_estorno_revisao_manual(
       (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(105)),
       'op_1', 'painel-asaas-105', 'cancelado_no_provedor', 1)),
  'recusado/true/cancelado_no_provedor',
  'A1: cancelado_no_provedor recusa intenção e mantém visto_no_provedor=true'
);

-- ── 4. A3: registrar_pedido_estorno_operacao + reivindicar_envio_estorno (6 testes) ─
-- Cobrança 5: turno ativo (não cancelado -> motivo_recusa_devolucao recusaria), mas operação dispensa.
select pg_temp.criar_cobranca(5, 'emissora', false);
select is(
  (select estado || '/' || dispensa_regra_devolucao::text
     from privado.registrar_pedido_estorno_operacao(
       pg_temp.chave(45), 13488, 13000, pg_temp.chave(106),
       'op_1', 'chamado-555', 'acordo_operacao')),
  'pendente/true',
  'A3: registrar_pedido_estorno_operacao dispensa motivo_recusa_devolucao e nasce pendente'
);
-- Valor acima do permitido segue recusado com 422.
select throws_ok(
  $$select privado.registrar_pedido_estorno_operacao(
      pg_temp.chave(45), 99999, 13000, pg_temp.chave(107),
      'op_1', 'chamado-555', 'acordo_operacao')$$,
  'PGRST', null, 'A3: não dispensa intenção em curso / trava de valor'
);
-- Testar até 'enviar' com o pedido da operação (chave 106).
select is(
  (select acao || '/' || provedor_cobranca_id
     from privado.reivindicar_envio_estorno('emissora', 50000)),
  'enviar/pay_997_5',
  'A3: reivindicar_envio_estorno respeita dispensa_regra_devolucao e chega até enviar'
);
-- Solta lugar da cobrança 5 para os próximos testes.
select privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(106)),
  'concluido', 200, null
);

-- Contestação ABERTA barra em registrar_pedido_estorno_operacao E em reivindicar_envio_estorno!
select pg_temp.criar_cobranca(6, 'emissora', false);
insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
values (pg_temp.chave(46), 'disputa', 'chargeback_requested');
select throws_ok(
  $$select privado.registrar_pedido_estorno_operacao(
      pg_temp.chave(46), 13488, 13000, pg_temp.chave(108),
      'op_1', 'chamado-666', 'acordo_operacao')$$,
  'PGRST', null, 'A3: contestação ABERTA barra registrar_pedido_estorno_operacao'
);
-- Se contestação abrir DEPOIS do registro da operação, reivindicar_envio_estorno barra antes do envio!
select pg_temp.criar_cobranca(7, 'emissora', false);
select privado.registrar_pedido_estorno_operacao(
  pg_temp.chave(47), 13488, 13000, pg_temp.chave(109),
  'op_1', 'chamado-777', 'acordo_operacao'
);
insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
values (pg_temp.chave(47), 'disputa', 'chargeback_requested');
select is(
  (select count(*)::int from privado.reivindicar_envio_estorno('emissora', 50000)),
  0,
  'A3: contestação aberta depois do registro barra o envio em reivindicar_envio_estorno'
);
select is(
  (select estado || '/' || ultimo_motivo from privado.pagamento_pedido_estorno where chave = pg_temp.chave(109)),
  'recusado/contestacao_provedor_aberta',
  'A3: pedido da operação é recusado com contestacao_provedor_aberta se disputa abrir antes do envio'
);

-- ── 5. Item 2: consulta atrasada de 'ausente' em pedido 'pendente' (2 testes) ─
select pg_temp.criar_cobranca(8);
select privado.registrar_pedido_estorno(pg_temp.chave(48), 13488, 13000, pg_temp.chave(110));
select is(
  (select estado from privado.concluir_pedido_estorno(
    (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(110)),
    'ausente', 200, null)),
  'pendente',
  'Item 2: ausente em pedido pendente é ignorado e não vira incerto'
);
select is(
  (select consultas from privado.pagamento_pedido_estorno where chave = pg_temp.chave(110)),
  0,
  'Item 2: ausente ignorado não incrementa consultas'
);

-- ── 6. Item 3: episódio de credencial por emissora + estorno_ativo (5 testes) ─
delete from privado.falha_execucao where origem = 'pedido_estorno' and codigo = 'credencial_provedor_recusada';
select privado.anotar_credencial_estorno('emissora', 401);
select privado.anotar_credencial_estorno('emissora', 401);
select is(
  (select ativo::text || '/' || estorno_ativo::text from privado.pagamento_configuracao where id),
  'false/false',
  'Item 3: credencial recusada desliga ativo e estorno_ativo'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'pedido_estorno' and codigo = 'credencial_provedor_recusada'),
  1,
  'Item 3: emite exatamente 1 alerta por episódio na mesma emissora'
);
-- Mesmo com as chaves já desligadas, novo episódio após chamada aceita volta a alertar 1 vez.
select privado.anotar_credencial_estorno('emissora', null);
select is(
  (select alerta_credencial from privado.pagamento_estorno_reserva where conta_emissora_id = 'emissora'),
  false,
  'Item 3: chamada aceita (null) encerra o episódio de credencial'
);
select privado.anotar_credencial_estorno('emissora', 403);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'pedido_estorno' and codigo = 'credencial_provedor_recusada'),
  2,
  'Item 3: novo episódio volta a alertar mesmo com ativo/estorno_ativo já desligados'
);
update privado.pagamento_configuracao set ativo = true, estorno_ativo = true where id;
select privado.anotar_credencial_estorno('emissora', null);
select is(
  (select estorno_ativo from privado.pagamento_configuracao where id),
  true,
  'Item 3: após religar manualmente, estorno_ativo volta a true'
);

-- ── 7. A10: filtro por emissora e alerta único de outra emissora (4 testes) ──
select pg_temp.criar_cobranca(9, 'emissora_outra');
select privado.registrar_pedido_estorno(pg_temp.chave(49), 13488, 13000, pg_temp.chave(111));
update privado.pagamento_pedido_estorno
   set estado = 'incerto', proxima_em = privado.agora() - interval '1 minute'
 where chave = pg_temp.chave(111);

select is(
  (select count(*)::int from privado.reivindicar_pedido_estorno('emissora')),
  0,
  'A10: reivindicar_pedido_estorno(emissora) não reivindica pedido de emissora_outra'
);
-- Segunda chamada não duplica alerta.
select privado.reivindicar_pedido_estorno('emissora');
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'pedido_estorno' and codigo = 'estorno_outra_emissora_parado'
      and (detalhes ->> 'cobranca_id')::uuid = pg_temp.chave(49)),
  1,
  'A10: pedido parado de outra emissora gera exatamente 1 alerta'
);
select is(
  (select provedor_cobranca_id from privado.reivindicar_pedido_estorno('emissora_outra')),
  'pay_997_9',
  'A10: emissora_outra consegue reivindicar o próprio pedido'
);
select throws_ok(
  $$select * from privado.reivindicar_pedido_estorno('   ')$$,
  'PGRST', null, 'A10: conta_emissora vazia é recusada com 422'
);

select * from finish();
rollback;
