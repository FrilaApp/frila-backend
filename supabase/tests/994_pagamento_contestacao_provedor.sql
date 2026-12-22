-- PR-13: marca própria e imutável de contestação/estorno externo vindo do provedor.

begin;
select plan(46);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99400000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 994', '+5561999400001', 'c1_994@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 994', '+5561999400002', 'p2_994@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 994', 'TESTE994000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 13) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 13) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (
  ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa,
  estorno_margem_centavos, estorno_reserva_minima_centavos, devolucao_automatica_teto_centavos
)
values (true, true, true, 375, 'casa', 0, 0, 1000000)
on conflict (id) do update set
  ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa',
  estorno_margem_centavos = 0, estorno_reserva_minima_centavos = 0,
  devolucao_automatica_teto_centavos = 1000000;

create function pg_temp.cobrar(n int) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
end $$;

create function pg_temp.cancelar(n_pos int) returns void language sql as $$
  update public.posicao set estado = 'cancelada' where id = pg_temp.chave(n_pos);
  insert into public.ocorrencia (tipo, posicao_id, autor_id, motivo, criada_em)
  select 'cancelamento', p.id, pg_temp.chave(1), 'vaga_cancelada', p.inicio_em - interval '2 hours'
    from public.posicao p where p.id = pg_temp.chave(n_pos);
$$;

create function pg_temp.receber(n int, estado text default 'recebida', valor bigint default 13488, cancelar_turno boolean default true)
returns void language sql as $$
  insert into public.turno (id, posicao_id, valor_acordado_centavos)
  select pg_temp.chave(80 + n), pg_temp.chave(20 + n), 13000 where estado = 'recebida';
  update privado.pagamento_cobranca
     set cobranca_estado = estado, conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_994_' || n,
         turno_id = case when estado = 'recebida' then pg_temp.chave(80 + n) end,
         recebimento_gravado = true, recebimento_valor_centavos = valor,
         recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
   where id = pg_temp.chave(40 + n);
  select pg_temp.cancelar(20 + n) where estado = 'recebida' and cancelar_turno;
$$;

create function pg_temp.provedor_diz(n int, motivo text, valor_estornado bigint default null) returns text language sql as $$
  select privado.aplicar_consulta_cobranca_pagamento(
    p_cobranca_id => pg_temp.chave(40 + n),
    p_status_provedor => 'ESTORNO_OU_DISPUTA',
    p_motivo => motivo,
    p_valor_estornado_centavos => valor_estornado
  )
$$;

create function pg_temp.alertas_contestacao(n int) returns int language sql as $$
  select count(*)::int
    from privado.falha_execucao
   where origem = 'aplicar_avisos'
     and codigo = 'contestacao_provedor_sem_pedido'
     and (detalhes ->> 'cobranca_id')::uuid = pg_temp.chave(40 + n)
$$;

-- ── 1. Permissões e RLS ──────────────────────────────────────────────────────
select ok(not has_table_privilege(r, 'privado.pagamento_contestacao_provedor', 'select'), r || ' não lê contestação')
  from unnest(array['anon', 'authenticated']) r;

select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.encerrar_contestacao_provedor(uuid, text, text, text)',
         'privado.cobranca_em_contestacao_aberta(uuid)',
         'privado.cobranca_contestacao_bloqueia_repasse(uuid)'
       ]) f;

-- ── 2. Estorno externo sem pedido nosso + idempotência + lista da operação ──
select pg_temp.cobrar(1);
select pg_temp.receber(1, 'recebida', 13488, true);
select is(pg_temp.provedor_diz(1, 'refunded', 13488), 'revisao_manual', 'estorno sem pedido nosso volta revisao_manual');
select is(
  (select tipo || '/' || motivo_provedor || '/' || (encerrada_em is null)
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(41)),
  'estorno_externo/refunded/true',
  'marca própria criada com tipo e motivo'
);
select is(pg_temp.alertas_contestacao(1), 1, 'emite alerta contestacao_provedor_sem_pedido');
select is(
  (select origem || '/' || situacao || '/' || motivo
     from privado.listar_devolucoes_pendentes()
    where cobranca_id = pg_temp.chave(41) and origem = 'contestacao_provedor'),
  'contestacao_provedor/aguarda_operacao/estorno_externo:refunded',
  'entra na lista da operação'
);

-- Reenvio não sobrescreve a marca nem duplica o alerta.
select set_config('frila.agora', '2026-12-22 10:05:00+00', true);
select pg_temp.provedor_diz(1, 'chargeback_requested', null);
select is(
  (select tipo || '/' || motivo_provedor || '/' || pg_temp.alertas_contestacao(1)
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(41)),
  'estorno_externo/refunded/1',
  'on conflict do nothing preserva a marca original sem duplicar alerta'
);

select is(
  (select c.cobranca_estado || '/' || privado.cobranca_em_contestacao_aberta(c.id) || '/' || privado.cobranca_contestacao_bloqueia_repasse(c.id)
     from privado.pagamento_cobranca c where c.id = pg_temp.chave(41)),
  'recebida/true/true',
  'mesmo recebida, telas em análise e repasse bloqueado'
);

-- ── 3. Disputa (chargeback) grava sempre, mesmo com pedido nosso ─────────────
select pg_temp.cobrar(2);
select pg_temp.receber(2, 'recebida', 13488, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(42), 13488, 13000, pg_temp.chave(202))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(42)), 'concluido')).estado;
select pg_temp.provedor_diz(2, 'chargeback_requested', null);
select is(
  (select tipo || '/' || motivo_provedor
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(42)),
  'disputa/chargeback_requested',
  'disputa grava tipo disputa mesmo com estorno nosso concluído'
);

-- ── 4. Correção do CTO: valor diferente do nosso pedido concluído ────────────
select pg_temp.cobrar(3);
select pg_temp.receber(3, 'recebida', 13488, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(43), 5000, 0, pg_temp.chave(203))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(43)), 'concluido')).estado;
select pg_temp.provedor_diz(3, 'refund_in_progress', 8000);
select is(
  (select tipo || '/' || motivo_provedor
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(43)),
  'estorno_externo/refund_in_progress',
  'valor maior que o pedido concluído nasce como contestação'
);

select pg_temp.cobrar(4);
select pg_temp.receber(4, 'recebida', 13488, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(44), 5000, 0, pg_temp.chave(204))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(44)), 'concluido')).estado;
select pg_temp.provedor_diz(4, 'refund_in_progress', 3000);
select is(
  (select tipo || '/' || motivo_provedor
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(44)),
  'estorno_externo/refund_in_progress',
  'valor menor que o pedido concluído também nasce como contestação'
);

-- Valor igual ao nosso pedido concluído integral -> estorno_nosso, sem contestação.
select pg_temp.cobrar(5);
select pg_temp.receber(5, 'recebida', 13488, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(45), 13488, 13000, pg_temp.chave(205))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(45)), 'concluido')).estado;
select is(
  pg_temp.provedor_diz(5, 'refunded', 13488) || '/' ||
  exists (select 1 from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(45)),
  'estorno_nosso/false',
  'valor idêntico ao pedido concluído não gera contestação'
);

-- Estorno parcial informado em cobrança já recebida (status RECEIVED com refunds > 0).
select pg_temp.cobrar(6);
select pg_temp.receber(6, 'recebida', 13488, true);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(46),
  p_recurso_id => 'pay_994_6',
  p_referencia_externa => pg_temp.chave(46)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select is(
  (select tipo || '/' || motivo_provedor
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(46)),
  'estorno_externo/estorno_parcial_em_recebida',
  'estorno parcial em cobrança RECEIVED sem pedido nosso nasce como contestação'
);

-- RECEIVED com valor estornado > 0 em `revisao_manual` bloqueia devolução automática (PR-08d).
select pg_temp.cobrar(10);
select pg_temp.receber(10, 'revisao_manual', 13488, false);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(50),
  p_recurso_id => 'pay_994_10',
  p_referencia_externa => pg_temp.chave(50)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select privado.processar_devolucao_sem_turno();
select is(
  (select k.tipo || '/' || k.motivo_provedor || '/' || d.situacao || '/' || coalesce(d.motivo, '-') || '/' || (d.pedido_id is null)
     from privado.pagamento_contestacao_provedor k
     join privado.pagamento_devolucao_pendente d on d.cobranca_id = k.cobranca_id
    where k.cobranca_id = pg_temp.chave(50)),
  'estorno_externo/estorno_parcial_em_recebida/aguarda_operacao/contestacao_provedor_aberta/true',
  'RECEIVED com estorno externo em revisao_manual grava marca e bloqueia PR-08d'
);

-- RECEIVED com valor estornado > 0 em `expirada` (vira revisao_manual) também grava marca e bloqueia PR-08d.
select pg_temp.cobrar(11);
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(51);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(51),
  p_recurso_id => 'pay_994_11',
  p_referencia_externa => pg_temp.chave(51)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select privado.processar_devolucao_sem_turno();
select is(
  (select k.tipo || '/' || k.motivo_provedor || '/' || d.situacao || '/' || coalesce(d.motivo, '-') || '/' || (d.pedido_id is null)
     from privado.pagamento_contestacao_provedor k
     join privado.pagamento_devolucao_pendente d on d.cobranca_id = k.cobranca_id
    where k.cobranca_id = pg_temp.chave(51)),
  'estorno_externo/estorno_parcial_em_recebida/aguarda_operacao/contestacao_provedor_aberta/true',
  'RECEIVED com estorno externo em expirada grava marca e bloqueia PR-08d'
);

-- RECEIVED com valor estornado igual ao nosso pedido concluído em `revisao_manual` NÃO marca contestação.
select pg_temp.cobrar(12);
select pg_temp.receber(12, 'revisao_manual', 13488, false);
select (privado.registrar_pedido_estorno(pg_temp.chave(52), 4000, 0, pg_temp.chave(212))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(52)), 'concluido')).estado;
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(52),
  p_recurso_id => 'pay_994_12',
  p_referencia_externa => pg_temp.chave(52)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select is(
  exists (select 1 from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(52)),
  false,
  'RECEIVED com valor estornado igual ao nosso pedido concluído não marca contestação'
);
-- Drena a pendência da cobrança 12 (`ja_ha_estorno`) para não interferir na fila da seção 6.
select privado.processar_devolucao_sem_turno();

-- Motivo fora do enum em ESTORNO_OU_DISPUTA cai em código fixo (nunca grava texto livre/nome).
select pg_temp.cobrar(13);
select pg_temp.receber(13, 'recebida', 13488, true);
select pg_temp.provedor_diz(13, 'Chargeback de Maria Souza', null);
select is(
  (select tipo || '/' || motivo_provedor
     from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(53)),
  'disputa/outro_estorno_ou_disputa',
  'motivo do provedor fora do enum cai em outro_estorno_ou_disputa'
);

-- ── 5. Imutabilidade e restrições CHECK garantidas pelo banco ───────────────
select pg_temp.cobrar(9);
select throws_ok(
  $$insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
    values (pg_temp.chave(49), 'invalido', 'refunded')$$,
  '23514', null, 'CHECK pagamento_contestacao_tipo_valido barra tipo inválido'
);
select throws_ok(
  $$insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, detectada_em, motivo_provedor)
    values (pg_temp.chave(49), 'disputa', 'infinity', 'chargeback_requested')$$,
  '23514', null, 'CHECK pagamento_contestacao_detectada_em_finita barra data infinita'
);
select throws_ok(
  $$insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
    values (pg_temp.chave(49), 'disputa', 'motivo_livre')$$,
  '23514', null, 'CHECK pagamento_contestacao_motivo_provedor_valido barra motivo fora do enum'
);
select throws_ok(
  $$insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor, encerrada_em)
    values (pg_temp.chave(49), 'disputa', 'chargeback_requested', privado.agora())$$,
  '23514', null, 'CHECK pagamento_contestacao_fechamento_coerente barra fechamento incompleto'
);
select throws_ok(
  $$delete from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'DELETE na contestação é proibido'
);
select throws_ok(
  $$update privado.pagamento_contestacao_provedor set tipo = 'disputa' where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'alterar campos iniciais da marca é proibido'
);
select throws_ok(
  $$update privado.pagamento_contestacao_provedor
       set encerrada_em = privado.agora(), desfecho = 'a_nosso_favor',
           encerrada_por = 'op_direto', motivo_fechamento = 'tentativa_direta'
     where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'fechamento direto sem a função da operação é proibido'
);

-- ── 6. Bloqueio de devolução automática (PR-08b/c e PR-08d) ──────────────────
select is(
  privado.motivo_recusa_devolucao(pg_temp.chave(41)),
  'contestacao_provedor_aberta',
  'motivo_recusa_devolucao bloqueia devolução com contestação aberta'
);
select is(
  (select estado || '/' || ultimo_motivo
     from privado.registrar_pedido_estorno(pg_temp.chave(41), 13488, 13000, pg_temp.chave(211))),
  'recusado/contestacao_provedor_aberta',
  'registrar_pedido_estorno recusa com contestacao_provedor_aberta'
);

-- PR-08d: pagamento sem turno com contestação aberta não vira pedido automático.
select pg_temp.cobrar(7);
select pg_temp.receber(7, 'revisao_manual', 13488, false);
select pg_temp.provedor_diz(7, 'chargeback_requested', null);
select privado.processar_devolucao_sem_turno();
select is(
  (select situacao || '/' || coalesce(motivo, '-') || '/' || (pedido_id is null)
     from privado.pagamento_devolucao_pendente where cobranca_id = pg_temp.chave(47)),
  'aguarda_operacao/contestacao_provedor_aberta/true',
  'PR-08d bloqueia devolução automática sem turno quando há contestação aberta'
);

-- PR-08d: pedido automático já pendente quando chega contestação é barrado na hora do envio.
select pg_temp.cobrar(8);
select pg_temp.receber(8, 'revisao_manual', 13488, false);
select privado.processar_devolucao_sem_turno();
select pg_temp.provedor_diz(8, 'refunded', 13488);
select is(
  (select acao from privado.reivindicar_envio_estorno('emissora', 1000000)),
  null,
  'reivindicar_envio_estorno não envia pedido automático se contestação chegou depois'
);
select is(
  (select estado || '/' || ultimo_motivo
     from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(48)),
  'recusado/contestacao_provedor_aberta',
  'e recusa o pedido automático com contestacao_provedor_aberta'
);

-- ── 7. Fechamento explícito pela operação (uso único) ────────────────────────
select throws_ok(
  $$select privado.encerrar_contestacao_provedor(pg_temp.chave(41), 'invalido', 'op_s3', 'disputa_ganha')$$,
  'PGRST', null, 'desfecho inválido é rejeitado'
);
select throws_ok(
  $$select privado.encerrar_contestacao_provedor(pg_temp.chave(41), 'a_nosso_favor', 'op_s3', 'Joao Silva aprovou')$$,
  'PGRST', null, 'motivo de fechamento fora da lista fixa é rejeitado com 422'
);
select throws_ok(
  $$select privado.encerrar_contestacao_provedor(pg_temp.chave(41), 'a_nosso_favor', 'João Silva', 'disputa_ganha')$$,
  'PGRST', null, 'encerrada_por fora do padrão é rejeitado com 422 sem reescrita'
);
select throws_ok(
  $$select privado.encerrar_contestacao_provedor(pg_temp.chave(49), 'a_nosso_favor', 'op_s3', 'disputa_ganha')$$,
  'PGRST', null, 'cobrança sem contestação retorna erro'
);

select privado.encerrar_contestacao_provedor(pg_temp.chave(41), 'a_nosso_favor', 'op_s3', 'disputa_ganha');
select is(
  privado.cobranca_em_contestacao_aberta(pg_temp.chave(41))::text || '/' ||
  privado.cobranca_contestacao_bloqueia_repasse(pg_temp.chave(41))::text || '/' ||
  coalesce(privado.motivo_recusa_devolucao(pg_temp.chave(41)), 'livre') || '/' ||
  exists (select 1 from privado.listar_devolucoes_pendentes()
           where cobranca_id = pg_temp.chave(41) and origem = 'contestacao_provedor'),
  'false/false/contestacao_provedor_encerrada/false',
  'a_nosso_favor libera telas e repasse e sai da lista, mas mantém devolução automática bloqueada'
);

-- PR-08d também permanece bloqueado mesmo após encerramento a_nosso_favor.
select privado.encerrar_contestacao_provedor(pg_temp.chave(47), 'a_nosso_favor', 'op_s3', 'disputa_ganha');
update privado.pagamento_devolucao_pendente set motivo = null where cobranca_id = pg_temp.chave(47);
select privado.processar_devolucao_sem_turno();
select is(
  (select situacao || '/' || coalesce(motivo, '-') || '/' || (pedido_id is null)
     from privado.pagamento_devolucao_pendente where cobranca_id = pg_temp.chave(47)),
  'aguarda_operacao/contestacao_provedor_encerrada/true',
  'PR-08d mantém devolução automática bloqueada após encerramento a_nosso_favor'
);

-- Sinal novo do provedor (ESTORNO_OU_DISPUTA) em linha já encerrada gera 1 alerta sem alterar a marca e sem repetir.
select pg_temp.provedor_diz(1, 'chargeback_requested', null);
select pg_temp.provedor_diz(1, 'chargeback_requested', null);
select is(
  (select k.tipo || '/' || k.motivo_provedor || '/' || k.desfecho || '/' || k.motivo_fechamento || '/' ||
          (select count(*)::int from privado.falha_execucao f
            where f.origem = 'aplicar_avisos'
              and f.codigo = 'contestacao_provedor_apos_encerramento'
              and f.detalhes ->> 'cobranca_id' = k.cobranca_id::text)
     from privado.pagamento_contestacao_provedor k where k.cobranca_id = pg_temp.chave(41)),
  'estorno_externo/refunded/a_nosso_favor/disputa_ganha/1',
  'sinal novo em linha encerrada gera 1 alerta sem alterar a marca nem repetir'
);

select throws_ok(
  $$select privado.encerrar_contestacao_provedor(pg_temp.chave(41), 'contra_nos', 'op_s3', 'disputa_perdida')$$,
  'PGRST', null, 'fechamento é de uso único'
);

select throws_ok(
  $$update privado.pagamento_contestacao_provedor
       set encerrada_em = null, desfecho = null, encerrada_por = null, motivo_fechamento = null
     where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'não é possível reabrir contestação encerrada'
);

select privado.encerrar_contestacao_provedor(pg_temp.chave(42), 'contra_nos', 'op_s3', 'disputa_perdida');
select is(
  privado.cobranca_em_contestacao_aberta(pg_temp.chave(42))::text || '/' ||
  privado.cobranca_contestacao_bloqueia_repasse(pg_temp.chave(42))::text || '/' ||
  coalesce(privado.motivo_recusa_devolucao(pg_temp.chave(42)), 'livre') || '/' ||
  exists (select 1 from privado.listar_devolucoes_pendentes()
           where cobranca_id = pg_temp.chave(42) and origem = 'contestacao_provedor'),
  'false/true/contestacao_provedor_contra_nos/false',
  'contra_nos mantém repasse e devolução bloqueados como fato final'
);

-- Sinal novo via RECEIVED com valor estornado divergente em linha já encerrada também gera 1 alerta sem repetir.
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(42),
  p_recurso_id => 'pay_994_2',
  p_referencia_externa => pg_temp.chave(42)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(42),
  p_recurso_id => 'pay_994_2',
  p_referencia_externa => pg_temp.chave(42)::text,
  p_conta_emissora_id => 'emissora',
  p_status_provedor => 'RECEIVED',
  p_valor_centavos => 13488,
  p_split_carteira_id => 'wal_prof_a',
  p_split_valor_centavos => 13000,
  p_valor_estornado_centavos => 4000
);
select is(
  (select k.tipo || '/' || k.motivo_provedor || '/' || k.desfecho || '/' ||
          (select count(*)::int from privado.falha_execucao f
            where f.origem = 'aplicar_avisos'
              and f.codigo = 'contestacao_provedor_apos_encerramento'
              and f.detalhes ->> 'cobranca_id' = k.cobranca_id::text)
     from privado.pagamento_contestacao_provedor k where k.cobranca_id = pg_temp.chave(42)),
  'disputa/chargeback_requested/contra_nos/1',
  'sinal novo em RECEIVED após encerramento gera 1 alerta sem alterar a marca nem repetir'
);

select * from finish();
rollback;
