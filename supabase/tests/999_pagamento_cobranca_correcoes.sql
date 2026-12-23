-- Correções da cobrança (A7 rede de segurança, A8, A9, H1 e antecedência pelo fim_em).

begin;
select plan(27);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-23 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 999', '+5561999900001', 'c1_999@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 999', '+5561999900002', 'p2_999@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 999', 'TESTE999000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

-- Vagas 1..8: início em +i dias, fim em +(i+1) dias.
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  privado.agora() + (i || ' days')::interval,
  privado.agora() + ((i + 1) || ' days')::interval,
  'Teste', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Teste', 'urgencia',
  pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 8) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 8) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (
  ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa,
  devolucao_automatica_teto_centavos, antecedencia_maxima_dias
) values (true, true, true, 375, 'casa', 50000, null)
on conflict (id) do update set
  ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa',
  devolucao_automatica_teto_centavos = 50000, antecedencia_maxima_dias = null;

create function pg_temp.criar_cobranca(n int, cob_n int default null) returns uuid language plpgsql as $$
declare
  v_cot uuid := pg_temp.chave(30 + coalesce(cob_n, n));
  v_cob uuid := pg_temp.chave(40 + coalesce(cob_n, n));
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (v_cot, pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));

  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (v_cob, v_cot, 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');

  return v_cob;
end $$;

-- ── 1. Permissões das funções novas (4 testes) ───────────────────────────────
select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.encerrar_cobranca_revisao_sem_dinheiro(uuid, text, text, text)',
         'privado.anotar_carteira_reconciliacao(text, text)'
       ]) f;

-- ── 2. Antecedência pelo fim_em na criação do pedido (3 testes) ──────────────
-- Posição 1: inicio=+1d, fim=+2d. Com antecedencia_maxima_dias = null -> recusa 422.
select pg_temp.criar_cobranca(1);
select throws_ok(
  $$select privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_1', 'wal_prof_a', date '2026-12-23')$$,
  'PGRST', null, 'antecedencia nula recusa registrar_pedido_cobranca'
);
-- Com limite = 1 dia: inicio (+1d) caberia, mas fim (+2d) excede -> recusa 422!
update privado.pagamento_configuracao set antecedencia_maxima_dias = 1 where id;
select throws_ok(
  $$select privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_1', 'wal_prof_a', date '2026-12-23')$$,
  'PGRST', null, 'antecedencia confere pelo fim_em do turno, não pelo inicio_em'
);
-- Com limite = 30 dias -> aceita!
update privado.pagamento_configuracao set antecedencia_maxima_dias = 30 where id;
select is(
  (select estado from privado.registrar_pedido_cobranca(pg_temp.chave(41), 'cus_1', 'wal_prof_a', date '2026-12-23')),
  'pendente',
  'com fim_em dentro da antecedencia_maxima_dias, registrar_pedido_cobranca aceita'
);

-- ── 3. CHECKs novos (2 testes — matadores de mutação) ────────────────────────
select throws_ok(
  $$update privado.pagamento_pedido_cobranca set falhas_pre_envio = -1 where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'CHECK pagamento_pedido_cobranca_falhas_validas'
);
select throws_ok(
  $$update privado.pagamento_cobranca set revisao_sem_dinheiro_motivo = 'sem_cobranca_no_asaas' where id = pg_temp.chave(41)$$,
  '23514', null, 'CHECK pagamento_cobranca_revisao_sem_dinheiro_coerente'
);

-- ── 4. A8a: nao_enviado volta a pendente com espera crescente e respeita reserva (3 testes) ─
select * from privado.reivindicar_pedidos_cobranca(1);
select is(
  (select estado || '/' || falhas_pre_envio::text || '/' || (proxima_consulta_em = privado.agora() + interval '15 seconds')::text
     from privado.concluir_pedido_cobranca(
       (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
       'nao_enviado', null, null, null, null, 'erro_rede_pre_post')),
  'pendente/1/true',
  'A8a: nao_enviado volta a pendente com espera de 15s'
);
-- Antes de 15s não reivindica.
select is(
  (select count(*)::int from privado.reivindicar_pedidos_cobranca(1)),
  0,
  'A8a: reivindicar_pedidos_cobranca respeita proxima_consulta_em em pendente'
);
-- Avança 15s -> reivindica novamente e segunda falha agenda 45s.
select set_config('frila.agora', '2026-12-23 10:00:15+00', true);
select * from privado.reivindicar_pedidos_cobranca(1);
select is(
  (select estado || '/' || falhas_pre_envio::text || '/' || (proxima_consulta_em = privado.agora() + interval '45 seconds')::text
     from privado.concluir_pedido_cobranca(
       (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
       'nao_enviado', null, null, null, null, 'erro_rede_pre_post')),
  'pendente/2/true',
  'A8a: segunda falha pre-envio agenda espera crescente de 45s'
);

-- ── 5. A8b: consulta_falhou reagenda sem gastar tentativa e alerta após 3 falhas (3 testes) ─
select set_config('frila.agora', '2026-12-23 10:01:00+00', true);
select * from privado.reivindicar_pedidos_cobranca(1);
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'incerto', null, null, null, 504, 'timeout_post'
);
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'consulta_falhou', null, null, null, 503, 'consulta_erro_503'
);
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'consulta_falhou', null, null, null, 503, 'consulta_erro_503'
);
select is(
  (select estado || '/' || tentativas_consulta::text || '/' || falhas_consulta::text || '/' || alerta_consulta_falhando::text
     from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'incerto/0/2/false',
  'A8b: 2 consulta_falhou reagendam sem gastar tentativas_consulta e ainda sem alerta'
);
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'consulta_falhou', null, null, null, 503, 'consulta_erro_503'
);
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'consulta_falhou', null, null, null, 503, 'consulta_erro_503'
);
select is(
  (select estado || '/' || tentativas_consulta::text || '/' || falhas_consulta::text || '/' ||
          (select count(*)::int from privado.falha_execucao
            where origem = 'pedido_cobranca' and codigo = 'cobranca_incerta_consulta_falhando'
              and detalhes ->> 'cobranca_id' = pg_temp.chave(41)::text)
     from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)),
  'incerto/0/4/1',
  'A8b: a partir da 3a falha emite 1 alerta único e segue sem gastar tentativas_consulta'
);
-- 3 ausências reais ('incerto') esgotam e levam para revisao_manual.
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)), 'incerto', null, null, null, 200, 'nao_encontrada');
select privado.concluir_pedido_cobranca(
  (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)), 'incerto', null, null, null, 200, 'nao_encontrada');
select is(
  (select estado from privado.concluir_pedido_cobranca(
    (select id from privado.pagamento_pedido_cobranca where cobranca_id = pg_temp.chave(41)), 'incerto', null, null, null, 200, 'nao_encontrada')),
  'revisao_manual',
  'A8b: 3 ausências reais levam o pedido para revisao_manual'
);

-- ── 6. A8c: encerrar_cobranca_revisao_sem_dinheiro (4 testes) ────────────────
-- Antes de 24h com envio_iniciado_em preenchido -> recusa 409!
select throws_ok(
  $$select privado.encerrar_cobranca_revisao_sem_dinheiro(pg_temp.chave(41), 'op_1', 'painel-asaas-sem-cobranca', 'sem_cobranca_no_asaas')$$,
  'PGRST', null, 'A8c: recusa encerrar antes de 24h quando POST pode ter saído'
);
-- Após 24h, recusa motivo 'falha_antes_do_envio' porque houve envio iniciado.
select set_config('frila.agora', '2026-12-24 10:02:00+00', true);
select throws_ok(
  $$select privado.encerrar_cobranca_revisao_sem_dinheiro(pg_temp.chave(41), 'op_1', 'painel-asaas-sem-cobranca', 'falha_antes_do_envio')$$,
  'PGRST', null, 'A8c: recusa falha_antes_do_envio se envio foi iniciado'
);
-- Com motivo 'sem_cobranca_no_asaas' após 24h -> transita para expirada e destrava nova cobrança na posição 1!
select is(
  (select cobranca_estado || '/' || revisao_sem_dinheiro_motivo
     from privado.encerrar_cobranca_revisao_sem_dinheiro(pg_temp.chave(41), 'op_1', 'painel-asaas-sem-cobranca', 'sem_cobranca_no_asaas')),
  'expirada/sem_cobranca_no_asaas',
  'A8c: após 24h e conferência no Asaas, encerra para expirada'
);
-- Nova cobrança na mesma posição 1 agora é aceita (não dá 23505)!
select lives_ok(
  $$select pg_temp.criar_cobranca(1, 51)$$,
  'A8c: posição 1 destravada aceita nova cobrança'
);

-- ── 7. A7 (rede de segurança): pagamento em dobro vs turno sem cobrança paga (4 testes) ─
-- Ordem real do A7 na posição 2:
-- 1) Cobrança A (52 -> chave 92) nasce e expira;
-- 2) Cobrança B (2 -> chave 42) nasce na mesma posição, é paga e confirma o turno 82;
-- 3) Pix antigo de A (chave 92) é pago tardiamente -> revisao_manual + devolução pendente.
select pg_temp.criar_cobranca(2, 52);
update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(92);

select pg_temp.criar_cobranca(2, 2);
insert into public.turno (id, posicao_id, valor_acordado_centavos, checkin_em, checkin_tipo, checkin_distancia_m, verificacao)
values (pg_temp.chave(82), pg_temp.chave(22), 13000, privado.agora(), 'geolocalizado', 50, 'verificado');
update privado.pagamento_cobranca
   set cobranca_estado = 'recebida', conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_999_2',
       turno_id = pg_temp.chave(82), recebimento_gravado = true, recebimento_valor_centavos = 13488,
       recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
 where id = pg_temp.chave(42);

update privado.pagamento_cobranca
   set cobranca_estado = 'revisao_manual', conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_999_52',
       recebimento_gravado = true, recebimento_valor_centavos = 13488,
       recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
 where id = pg_temp.chave(92);
update privado.pagamento_devolucao_pendente
   set automatica_permitida = true
 where cobranca_id = pg_temp.chave(92);

-- Com estorno_ativo = false, não processa!
update privado.pagamento_configuracao set estorno_ativo = false where id;
select is(privado.processar_devolucao_sem_turno(), false, 'A7: respeita estorno_ativo = false');

update privado.pagamento_configuracao set estorno_ativo = true where id;
select is(privado.processar_devolucao_sem_turno(), true, 'A7: processa pagamento em dobro quando estorno_ativo = true');
select is(
  (select d.situacao || '/' || d.motivo || '/' || (d.pedido_id is not null)::text || '/' ||
          (select count(*)::int from privado.falha_execucao
            where origem = 'pedido_estorno' and codigo = 'pagamento_em_dobro_detectado'
              and detalhes ->> 'cobranca_id' = pg_temp.chave(92)::text)
     from privado.pagamento_devolucao_pendente d
    where d.cobranca_id = pg_temp.chave(92)),
  'processada/pagamento_em_dobro/true/1',
  'A7: abre estorno automático e emite alerta pagamento_em_dobro_detectado'
);

-- Posição 3: existe turno na posição SEM outra cobrança recebida -> continua turno_encontrado para a operação!
select pg_temp.criar_cobranca(3, 3);
insert into public.turno (id, posicao_id, valor_acordado_centavos)
values (pg_temp.chave(83), pg_temp.chave(23), 13000);
update privado.pagamento_cobranca
   set cobranca_estado = 'revisao_manual', conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_999_3',
       recebimento_gravado = true, recebimento_valor_centavos = 13488,
       recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
 where id = pg_temp.chave(43);
update privado.pagamento_devolucao_pendente
   set automatica_permitida = true
 where cobranca_id = pg_temp.chave(43);
select privado.processar_devolucao_sem_turno();
select is(
  (select situacao || '/' || motivo || '/' || (pedido_id is null)::text
     from privado.pagamento_devolucao_pendente where cobranca_id = pg_temp.chave(43)),
  'aguarda_operacao/turno_encontrado/true',
  'A7: turno sem outra cobrança recebida continua em turno_encontrado para a operação'
);

-- ── 8. A9: reconciliação de revisao_manual sem recebimento (cadência 6h, fim 7d com alerta) (2 testes) ─
select pg_temp.criar_cobranca(4, 4);
update privado.pagamento_cobranca
   set cobranca_estado = 'revisao_manual', conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_999_4'
 where id = pg_temp.chave(44);
select is(
  (select count(*)::int from privado.listar_cobrancas_para_reconciliacao(50) where cobranca_id = pg_temp.chave(44)),
  1,
  'A9: listar_cobrancas_para_reconciliacao inclui revisao_manual sem recebimento que saiu'
);
-- Avança 8 dias -> encerra a reconciliação e emite 1 alerta único (nunca silêncio).
select set_config('frila.agora', '2027-01-02 10:00:00+00', true);
select * from privado.listar_cobrancas_para_reconciliacao(50);
select is(
  (select (r.encerrada_em is not null)::text || '/' ||
          (select count(*)::int from privado.falha_execucao
            where origem = 'aplicar_avisos' and codigo = 'revisao_manual_reconciliacao_encerrada'
              and detalhes ->> 'cobranca_id' = pg_temp.chave(44)::text)
     from privado.pagamento_reconciliacao r
    where r.cobranca_id = pg_temp.chave(44)),
  'true/1',
  'A9: após 7 dias sem recebimento, encerra com alerta revisao_manual_reconciliacao_encerrada'
);

-- ── 9. H1: anotar_carteira_reconciliacao (2 testes) ──────────────────────────
select privado.anotar_carteira_reconciliacao('emissora', 'chave_de_outra_conta');
select privado.anotar_carteira_reconciliacao('emissora', 'chave_de_outra_conta');
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos' and codigo = 'conta_da_reconciliacao_nao_conferida'),
  1,
  'H1: emite 1 alerta único por episódio de carteira divergente'
);
select privado.anotar_carteira_reconciliacao('emissora', null);
select privado.anotar_carteira_reconciliacao('emissora', 'carteira_nao_conferida');
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'aplicar_avisos' and codigo = 'conta_da_reconciliacao_nao_conferida'),
  2,
  'H1: novo episódio após carteira normalizada volta a alertar 1 vez'
);

select * from finish();
rollback;
