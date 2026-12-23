-- Correções do repasse pela garantia (A2, A4 e H2).

begin;
select plan(26);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 13:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99800000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 998', '+5561999800001', 'c1_998@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 998', '+5561999800002', 'p2_998@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 998', 'TESTE998000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  privado.agora() + ((i + 1) || ' days')::interval,
  privado.agora() + ((i + 2) || ' days')::interval,
  'Teste', 'POINT(-47 -15)', 13000, 1, false, false, false, 'Teste', 'urgencia',
  pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 8) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 8) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (ativo, processamento_ativo, taxa_bps, pagador_taxa)
values (true, true, 375, 'casa')
on conflict (id) do update set
  ativo = true, processamento_ativo = true, taxa_bps = 375, pagador_taxa = 'casa',
  antecedencia_maxima_dias = null;

create function pg_temp.criar_cobranca(n int, p_verificacao public.verificacao_turno default 'verificado')
returns uuid language plpgsql as $$
declare
  v_cob uuid := pg_temp.chave(40 + n);
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));

  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (v_cob, pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');

  insert into public.turno (id, posicao_id, valor_acordado_centavos, checkin_em, checkin_tipo, checkin_distancia_m, verificacao)
  values (
    pg_temp.chave(80 + n),
    pg_temp.chave(20 + n),
    13000,
    case when p_verificacao = 'verificado' then privado.agora() else null end,
    case when p_verificacao = 'verificado' then 'geolocalizado'::public.tipo_registro else null end,
    case when p_verificacao = 'verificado' then 50 else null end,
    p_verificacao
  );

  update privado.pagamento_cobranca
     set cobranca_estado = 'recebida',
         conta_emissora_id = 'emissora',
         provedor_cobranca_id = 'pay_998_' || n,
         numero_fatura_provedor = '9980' || n,
         turno_id = pg_temp.chave(80 + n),
         recebimento_gravado = true,
         recebimento_valor_centavos = 13488,
         recebimento_provedor_precisao = 'ausente',
         recebimento_conhecido_em = privado.agora() - interval '1 hour'
   where id = v_cob;

  return v_cob;
end $$;

-- ── 1. Permissões das funções novas (4 testes) ───────────────────────────────
select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.marcar_sinal_pos_encerramento_contestacao(uuid, text)',
         'privado.verificar_antecedencia_pagamento(timestamptz)'
       ]) f;

-- ── 2. CHECKs novos (4 testes — matadores de mutação) ────────────────────────
select pg_temp.criar_cobranca(1, 'nao_verificado');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(41), 'done', 'esc_1', null, privado.agora(), 'garantia_expirada');

select throws_ok(
  $$update privado.pagamento_repasse set garantia_estado = 'invalido' where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'CHECK pagamento_repasse_garantia_estado_valido'
);
select throws_ok(
  $$update privado.pagamento_repasse set garantia_motivo = 'invalido' where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'CHECK pagamento_repasse_garantia_motivo_valido'
);
select throws_ok(
  $$update privado.pagamento_configuracao set antecedencia_maxima_dias = 0 where id$$,
  '23514', null, 'CHECK pagamento_antecedencia_maxima_valida'
);

select pg_temp.criar_cobranca(5, 'verificado');
select throws_ok(
  $$insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor, sinal_pos_encerramento_em)
    values (pg_temp.chave(45), 'disputa', 'chargeback_requested', privado.agora())$$,
  '23514', null, 'CHECK pagamento_contestacao_sinal_pos_coerente'
);

-- ── 3. A2: bloqueio passageiro libera automaticamente após `done` (4 testes) ─
select pg_temp.criar_cobranca(2, 'nao_verificado');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(42), 'done', 'esc_2', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(42))),
  'bloqueado/turno_nao_verificado',
  'A2: com turno nao_verificado após done, fica bloqueado'
);
update public.turno set checkin_em = privado.agora(), checkin_tipo = 'geolocalizado', checkin_distancia_m = 50, verificacao = 'verificado' where id = pg_temp.chave(82);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(42))),
  'livre/garantia_expirada',
  'A2: ao verificar o turno depois do done, vira livre automaticamente sem nova consulta'
);

-- Mesmo cenário para contestação encerrada `a_nosso_favor` depois do `done`.
select pg_temp.criar_cobranca(3, 'verificado');
insert into privado.pagamento_contestacao_provedor (cobranca_id, tipo, motivo_provedor)
values (pg_temp.chave(43), 'disputa', 'chargeback_requested');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(43), 'done', 'esc_3', null, privado.agora(), 'garantia_encerrada');
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(43))),
  'bloqueado/contestacao_aberta',
  'A2: contestação aberta segura repasse mesmo com done'
);
select privado.encerrar_contestacao_provedor(pg_temp.chave(43), 'a_nosso_favor', 'op_1', 'disputa_ganha');
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(43))),
  'livre/garantia_encerrada',
  'A2: ao encerrar contestação a_nosso_favor depois do done, vira livre automaticamente'
);

-- ── 4. A4: sinal pós-encerramento durável sobrevive à limpeza de falha_execucao (4 testes) ─
-- Simula alerta de `aplicar_avisos` -> trigger propaga para marca durável em `pagamento_contestacao_provedor`.
select privado.registrar_falha_execucao(
  'aplicar_avisos',
  'contestacao_provedor_apos_encerramento',
  jsonb_build_object('cobranca_id', pg_temp.chave(43), 'tipo', 'disputa', 'motivo', 'chargeback_requested')
);
select ok(
  (select sinal_pos_encerramento_em is not null from privado.pagamento_contestacao_provedor where cobranca_id = pg_temp.chave(43)),
  'A4: trigger propaga alerta para marca durável sinal_pos_encerramento_em'
);
-- Simula limpeza de 60 dias de falha_execucao!
delete from privado.falha_execucao where codigo = 'contestacao_provedor_apos_encerramento';
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(43))),
  'bloqueado/contestacao_sinal_pos_encerramento',
  'A4: mesmo após apagar falha_execucao (dia 61), repasse segue bloqueado pela marca durável'
);
select throws_ok(
  $$update privado.pagamento_contestacao_provedor set sinal_pos_encerramento_em = null where cobranca_id = pg_temp.chave(43)$$,
  '23514', null, 'A4: trigger impede apagar marca durável sinal_pos_encerramento_em'
);
select is(
  privado.marcar_sinal_pos_encerramento_contestacao(pg_temp.chave(43), 'chargeback_dispute'),
  false,
  'A4: marcar_sinal_pos_encerramento_contestacao é idempotente (não sobrescreve marca existente)'
);

-- ── 5. H2: turno `pendente` bloqueia + limite de antecedência nulo recusa cobrar (6 testes) ─
select pg_temp.criar_cobranca(4, 'pendente');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(44), 'done', 'esc_4', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'bloqueado/turno_pendente',
  'H2: turno com verificação pendente bloqueia repasse com motivo turno_pendente (nunca livre)'
);
update public.turno set checkin_em = privado.agora(), checkin_tipo = 'geolocalizado', checkin_distancia_m = 50, verificacao = 'verificado' where id = pg_temp.chave(84);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'livre/garantia_expirada',
  'H2+A2: quando turno pendente passa a verificado após done, vira livre'
);

-- Limite de antecedência: nulo recusa cobrar.
select throws_ok(
  $$select privado.verificar_antecedencia_pagamento(privado.agora() + interval '1 day')$$,
  'PGRST', null, 'H2: antecedencia_maxima_dias nulo recusa cobrar'
);
-- Configurado para 7 dias: dentro do limite aceita, acima recusa.
update privado.pagamento_configuracao set antecedencia_maxima_dias = 7 where id;
select lives_ok(
  $$select privado.verificar_antecedencia_pagamento(privado.agora() + interval '5 days')$$,
  'H2: turno dentro do limite de antecedência é aceito'
);
select throws_ok(
  $$select privado.verificar_antecedencia_pagamento(privado.agora() + interval '8 days')$$,
  'PGRST', null, 'H2: turno além do limite de antecedência é recusado'
);
select throws_ok(
  $$select privado.verificar_antecedencia_pagamento(null)$$,
  'PGRST', null, 'H2: início nulo é recusado'
);

-- ── Estorno aceito pelo provedor e depois cancelado (sandbox 23/12, T2) ──────
-- O split foi estornado e não é refeito; a garantia aparece encerrada. Posição não cancelada.
create function pg_temp.pedido_aceito(n int) returns uuid language plpgsql as $$
declare v_id uuid;
begin
  perform pg_temp.criar_cobranca(n, 'verificado');
  select (privado.registrar_pedido_estorno_operacao(pg_temp.chave(40 + n), 13488, 13000, pg_temp.chave(500 + n),
    'op_1', 'chamado', 'acordo_operacao')).id into v_id;
  return v_id;
end $$;
create function pg_temp.repasse(n int) returns text language sql as $$
  select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(40 + n), 'done', 'esc_' || n, null,
    privado.agora(), 'garantia_encerrada');
  select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(40 + n))
$$;

-- Excluído no painel: o estorno some da lista ("ausente") e o pedido vai para revisão manual.
create function pg_temp.concluir(n int, resultado text) returns text language sql as $$
  select (privado.concluir_pedido_estorno(
    (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(500 + n)), resultado, 200)).estado
$$;
select pg_temp.pedido_aceito(6);
select pg_temp.concluir(6, 'aguardando_autorizacao');
select pg_temp.concluir(6, 'ausente');
select is(pg_temp.repasse(6), 'devolucao_pendente/estorno_em_revisao_manual',
  'estorno que some depois de aceito não libera o repasse');
-- O operador encerra como cancelado no provedor.
select privado.encerrar_estorno_revisao_manual(
  (select id from privado.pagamento_pedido_estorno where chave = pg_temp.chave(506)),
  'op_1', 'painel', 'cancelado_no_provedor', 1);
select is(pg_temp.repasse(6), 'desconhecido/estorno_cancelado_apos_aceito',
  'encerrado pelo operador como cancelado, o repasse não vira livre');

-- O provedor informa o estorno como cancelado.
select pg_temp.pedido_aceito(7);
select pg_temp.concluir(7, 'aguardando_autorizacao');
select pg_temp.concluir(7, 'cancelado');
select is(pg_temp.repasse(7), 'desconhecido/estorno_cancelado_apos_aceito',
  'cancelado informado pelo provedor não vira livre');

-- Controle: recusa do próprio envio (nada foi criado, split intacto) continua livre.
select pg_temp.pedido_aceito(8);
update privado.pagamento_pedido_estorno set estado = 'enviando', envio_iniciado_em = privado.agora()
 where chave = pg_temp.chave(508);
select pg_temp.concluir(8, 'recusado');
select is(pg_temp.repasse(8), 'livre/garantia_encerrada', 'envio recusado não segura o repasse');

select * from finish();
rollback;
