-- PR-11b: conferência diária do extrato da emissora, diferenças, alertas, fechamento e retenção.

begin;
select plan(80);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

-- Hoje em Brasília: 2026-12-22 (13:00 UTC = 10:00 BRT).
select set_config('frila.agora', '2026-12-22 13:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99600000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 996', '+5561999600001', 'c1_996@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 996', '+5561999600002', 'p2_996@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 996', 'TESTE996000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 24) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 24) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (ativo, processamento_ativo, taxa_bps, pagador_taxa)
values (true, true, 375, 'casa')
on conflict (id) do update set
  ativo = true, processamento_ativo = true, taxa_bps = 375, pagador_taxa = 'casa',
  extrato_retencao_dias = null, extrato_tarifa_esperada_centavos = null;

create function pg_temp.criar_cobranca(
  n int,
  gravada boolean default true,
  conhecida_em timestamptz default '2026-12-20 15:00:00+00'::timestamptz,
  fatura text default null,
  valor bigint default 13488
) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
  if gravada then
    insert into public.turno (id, posicao_id, valor_acordado_centavos)
    values (pg_temp.chave(80 + n), pg_temp.chave(20 + n), 13000);
    update privado.pagamento_cobranca
       set cobranca_estado = 'recebida',
           conta_emissora_id = 'emissora',
           provedor_cobranca_id = 'pay_996_' || n,
           numero_fatura_provedor = coalesce(fatura, '9960' || n),
           turno_id = pg_temp.chave(80 + n),
           recebimento_gravado = true,
           recebimento_valor_centavos = valor,
           recebimento_provedor_precisao = 'ausente',
           recebimento_conhecido_em = conhecida_em
     where id = pg_temp.chave(40 + n);
  else
    update privado.pagamento_cobranca
       set conta_emissora_id = 'emissora',
           provedor_cobranca_id = 'pay_996_' || n,
           numero_fatura_provedor = coalesce(fatura, '9960' || n)
     where id = pg_temp.chave(40 + n);
  end if;
end $$;

-- ── 1. Permissões e RLS (14 testes) ──────────────────────────────────────────
select ok(not has_table_privilege(r, t, 'select'), r || ' não lê ' || t)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.pagamento_extrato_linha',
         'privado.pagamento_conferencia_dia',
         'privado.pagamento_conferencia_diferenca'
       ]) t;

select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.registrar_extrato_e_conferir_dia(text, date, jsonb)',
         'privado.registrar_falha_conferencia_dia(text, date, text)',
         'privado.encerrar_diferenca_conferencia(uuid, text, text)',
         'privado.limpar_extrato_antigo()'
       ]) f;

-- ── 2. Restrições CHECK, unicidade e triggers (23 testes) ────────────────────
select throws_ok(
  $$update privado.pagamento_configuracao set extrato_retencao_dias = 6 where id$$,
  '23514', null, 'CHECK pagamento_extrato_retencao_valida (piso 7 dias)'
);
select throws_ok(
  $$update privado.pagamento_configuracao set extrato_tarifa_esperada_centavos = -1 where id$$,
  '23514', null, 'CHECK pagamento_extrato_tarifa_valida'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos)
    values ('   ', 'l1', 'PAYMENT_RECEIVED', 100)$$,
  '23514', null, 'CHECK pagamento_extrato_linha_conta_nao_vazia'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos)
    values ('emissora', 'id invalido!', 'PAYMENT_RECEIVED', 100)$$,
  '23514', null, 'CHECK pagamento_extrato_linha_id_valido'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos)
    values ('emissora', 'l1', 'tipo invalido', 100)$$,
  '23514', null, 'CHECK pagamento_extrato_linha_tipo_valido'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos, data_lancamento)
    values ('emissora', 'l1', 'PAYMENT_RECEIVED', 100, 'infinity')$$,
  '23514', null, 'CHECK pagamento_extrato_linha_data_finita'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos, provedor_cobranca_id)
    values ('emissora', 'l1', 'PAYMENT_RECEIVED', 100, 'pay invalido!')$$,
  '23514', null, 'CHECK pagamento_extrato_linha_cobranca_valida'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos, numero_fatura_provedor)
    values ('emissora', 'l1', 'PAYMENT_RECEIVED', 100, 'fatura invalida!')$$,
  '23514', null, 'CHECK pagamento_extrato_linha_fatura_valida'
);
select throws_ok(
  $$insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos, registrado_em)
    values ('emissora', 'l1', 'PAYMENT_RECEIVED', 100, 'infinity')$$,
  '23514', null, 'CHECK pagamento_extrato_linha_registrado_finito'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_dia (conta_emissora_id, dia, estado)
    values ('emissora', 'infinity', 'pendente')$$,
  '23514', null, 'CHECK pagamento_conferencia_dia_finito'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_dia (conta_emissora_id, dia, estado)
    values ('emissora', '2026-12-20', 'invalido')$$,
  '23514', null, 'CHECK pagamento_conferencia_dia_estado_valido'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_dia (conta_emissora_id, dia, estado, linhas_lidas)
    values ('emissora', '2026-12-20', 'pendente', -1)$$,
  '23514', null, 'CHECK pagamento_conferencia_dia_contadores_validos'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_dia (conta_emissora_id, dia, estado, motivo)
    values ('emissora', '2026-12-20', 'pendente', 'motivo_livre')$$,
  '23514', null, 'CHECK pagamento_conferencia_dia_motivo_valido'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo, lancamento_id)
    values ('emissora', 'infinity', 'cobranca_desconhecida', 'l1')$$,
  '23514', null, 'CHECK pagamento_conferencia_dif_dia_finito'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo, lancamento_id)
    values ('emissora', '2026-12-20', 'invalido', 'l1')$$,
  '23514', null, 'CHECK pagamento_conferencia_dif_tipo_valido'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo)
    values ('emissora', '2026-12-20', 'cobranca_desconhecida')$$,
  '23514', null, 'CHECK pagamento_conferencia_dif_ref_obrigatoria'
);
select throws_ok(
  $$insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo, lancamento_id, encerrada_em)
    values ('emissora', '2026-12-20', 'cobranca_desconhecida', 'l1', privado.agora())$$,
  '23514', null, 'CHECK pagamento_conferencia_dif_fechamento_coerente'
);

insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos)
values ('emissora', 'l_imutavel', 'PAYMENT_FEE', -199);
select throws_ok(
  $$update privado.pagamento_extrato_linha set valor_centavos = -200 where lancamento_id = 'l_imutavel'$$,
  '23514', null, 'UPDATE em pagamento_extrato_linha bloqueado pelo trigger'
);
select throws_ok(
  $$delete from privado.pagamento_extrato_linha where lancamento_id = 'l_imutavel'$$,
  '23514', null, 'DELETE direto em pagamento_extrato_linha bloqueado pelo trigger'
);

insert into privado.pagamento_conferencia_dia (conta_emissora_id, dia, estado)
values ('emissora', '2026-12-10', 'concluida');
select throws_ok(
  $$delete from privado.pagamento_conferencia_dia where dia = '2026-12-10'$$,
  '23514', null, 'DELETE em pagamento_conferencia_dia bloqueado pelo trigger'
);

insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo, lancamento_id)
values ('emissora', '2026-12-10', 'cobranca_desconhecida', 'l_dup');
select throws_ok(
  $$insert into privado.pagamento_conferencia_diferenca (conta_emissora_id, dia, tipo, lancamento_id)
    values ('emissora', '2026-12-10', 'cobranca_desconhecida', 'l_dup')$$,
  '23505', null, 'índice único pagamento_conferencia_dif_unica impede duplicata'
);
select throws_ok(
  $$delete from privado.pagamento_conferencia_diferenca where lancamento_id = 'l_dup'$$,
  '23514', null, 'DELETE em pagamento_conferencia_diferenca bloqueado pelo trigger'
);
select throws_ok(
  $$update privado.pagamento_conferencia_diferenca
       set encerrada_em = privado.agora(), encerrada_por = 'op_s3', motivo_fechamento = 'ajustado_operacao'
     where lancamento_id = 'l_dup'$$,
  '23514', null, 'UPDATE direto de fechamento em diferença bloqueado pelo trigger'
);

-- ── 3. Dia normal, desfazimento no vencimento e repetição sem duplicar ───────
select pg_temp.criar_cobranca(1, true, '2026-12-20 15:00:00+00', '99601');
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(41), 'active', 'esc_996_1', '2026-12-20 12:00:00+00'::timestamptz, null, null
);
select is(
  (privado.registrar_extrato_e_conferir_dia(
    'emissora',
    '2026-12-20',
    jsonb_build_array(
      jsonb_build_object('id', 'ftn_ok_1', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-20', 'cobranca_id', 'pay_996_1'),
      jsonb_build_object('id', 'ftn_ok_2', 'tipo', 'INTERNAL_TRANSFER_DEBIT', 'valor_centavos', -13000, 'data', '2026-12-20', 'cobranca_id', 'pay_996_1'),
      jsonb_build_object('id', 'ftn_ok_3', 'tipo', 'PAYMENT_FEE', 'valor_centavos', -199, 'data', '2026-12-20', 'cobranca_id', 'pay_996_1'),
      jsonb_build_object('id', 'ftn_ok_4', 'tipo', 'PAYMENT_CUSTODY_BLOCK', 'valor_centavos', -1201, 'data', '2026-12-20', 'fatura', '99601'),
      jsonb_build_object('id', 'ftn_ok_5', 'tipo', 'PAYMENT_CUSTODY_BLOCK_REVERSAL', 'valor_centavos', 1201, 'data', '2026-12-20', 'fatura', '99601')
    )
  ) ->> 'diferencas_novas') || '/' ||
  (select count(*)::int from privado.falha_execucao where origem = 'conferir_extrato'),
  '0/0',
  'dia normal com desfazimento no vencimento gera 0 diferenças e 0 alertas'
);

-- Repetir o mesmo dia não duplica linhas e incrementa tentativas.
select is(
  (privado.registrar_extrato_e_conferir_dia(
    'emissora',
    '2026-12-20',
    jsonb_build_array(
      jsonb_build_object('id', 'ftn_ok_1', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-20', 'cobranca_id', 'pay_996_1')
    )
  ) ->> 'linhas_novas'),
  '0',
  'repetir o dia não duplica linhas'
);
select is(
  (select tentativas from privado.pagamento_conferencia_dia where conta_emissora_id = 'emissora' and dia = '2026-12-20'),
  2,
  'e incrementa tentativas'
);

-- ── 4. Espera antes de acusar (meia-noite + D-1 concluida + reprocessamento) ─
-- Cobrança 8: recebida às 23:59 BRT em D-2 (2026-12-20) antes de D-1 (2026-12-21) estar concluida.
-- Conferir D-2 antes de D-1 NÃO pode acusar registro_sem_lancamento.
select pg_temp.criar_cobranca(8, true, '2026-12-21 02:59:00+00', '99608'); -- 23:59 BRT de 2026-12-20
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(48) and tipo = 'registro_sem_lancamento'),
  0,
  'pagamento 23:59 em D-2 não acusa antes de D-1 estar concluida'
);

-- Cobrança 2 e Cobrança 8: recebidas perto da meia-noite em 2026-12-20, caem no extrato de 2026-12-21.
select pg_temp.criar_cobranca(2, true, '2026-12-21 02:55:00+00', '99602'); -- 23:55 BRT de 2026-12-20
select privado.registrar_extrato_e_conferir_dia(
  'emissora',
  '2026-12-21',
  jsonb_build_array(
    jsonb_build_object('id', 'ftn_meia_noite', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-21', 'cobranca_id', 'pay_996_2'),
    jsonb_build_object('id', 'ftn_meia_noite_2359', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-21', 'cobranca_id', 'pay_996_8')
  )
);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(42) and tipo = 'registro_sem_lancamento'),
  0,
  'pagamento perto da meia-noite que caiu no dia seguinte não gera falso positivo'
);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(48) and tipo = 'registro_sem_lancamento'),
  0,
  'após D-1 concluida com recebimento da cobrança 23:59, D-2 segue sem diferença'
);

-- Reprocessamento de dia antigo (2026-12-18) com dia seguinte (2026-12-19) pendente não acusa;
-- depois que 2026-12-19 fica concluida sem lançamento, reprocessar 2026-12-18 acusa.
select pg_temp.criar_cobranca(9, true, '2026-12-18 15:00:00+00', '99609');
select privado.registrar_falha_conferencia_dia('emissora', '2026-12-19', 'extrato_falhou');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-18', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(49) and tipo = 'registro_sem_lancamento'),
  0,
  'reprocessamento de dia antigo com dia seguinte pendente não acusa registro_sem_lancamento'
);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-19', '[]'::jsonb);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-18', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(49) and tipo = 'registro_sem_lancamento'),
  1,
  'após dia seguinte ficar concluida sem lançamento, reprocessar dia antigo acusa registro_sem_lancamento'
);

-- Cobrança 3: recebida em D-1 (2026-12-21) sem lançamento -> NÃO acusa ainda (espera D+1).
select pg_temp.criar_cobranca(3, true, '2026-12-21 15:00:00+00', '99603');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-21', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(43) and tipo = 'registro_sem_lancamento'),
  0,
  'registro sem lançamento em D-1 ainda espera (não acusa antes de D+1)'
);

-- Cobrança 4: recebida em D-2 (2026-12-20) sem lançamento -> acusa registro_sem_lancamento com 1 alerta.
select pg_temp.criar_cobranca(4, true, '2026-12-20 15:00:00+00', '99604');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', '[]'::jsonb);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(44) and tipo = 'registro_sem_lancamento') || '/' ||
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'conferencia_extrato_diferenca'
      and (detalhes ->> 'cobranca_id')::uuid = pg_temp.chave(44)),
  '1/1',
  'registro sem lançamento em D-2 gera exatamente 1 diferença e 1 alerta'
);

-- ── 5. Demais 6 tipos de diferença + 1 alerta por diferença ────────────────────
update privado.pagamento_configuracao set extrato_tarifa_esperada_centavos = 199 where id;
select pg_temp.criar_cobranca(5, false, null, '99605'); -- recebimento_gravado = false
select pg_temp.criar_cobranca(6, true, '2026-12-20 15:00:00+00', '99606');
select privado.registrar_extrato_e_conferir_dia(
  'emissora',
  '2026-12-20',
  jsonb_build_array(
    jsonb_build_object('id', 'ftn_desc', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-20', 'cobranca_id', 'pay_inexistente'),
    jsonb_build_object('id', 'ftn_sem_reg', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-20', 'cobranca_id', 'pay_996_5'),
    jsonb_build_object('id', 'ftn_val_div', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13400, 'data', '2026-12-20', 'cobranca_id', 'pay_996_6'),
    jsonb_build_object('id', 'ftn_spl_div', 'tipo', 'INTERNAL_TRANSFER_DEBIT', 'valor_centavos', -12500, 'data', '2026-12-20', 'cobranca_id', 'pay_996_6'),
    jsonb_build_object('id', 'ftn_dev_sem', 'tipo', 'PAYMENT_REVERSAL', 'valor_centavos', -13488, 'data', '2026-12-20', 'cobranca_id', 'pay_996_6'),
    jsonb_build_object('id', 'ftn_tar_div', 'tipo', 'PAYMENT_FEE', 'valor_centavos', -299, 'data', '2026-12-20', 'cobranca_id', 'pay_996_6')
  )
);
select is(
  (select string_agg(tipo, ',' order by tipo)
     from privado.pagamento_conferencia_diferenca
    where lancamento_id in ('ftn_desc', 'ftn_sem_reg', 'ftn_val_div', 'ftn_spl_div', 'ftn_dev_sem', 'ftn_tar_div')),
  'cobranca_desconhecida,devolucao_sem_intencao,recebido_sem_registro,split_divergente,tarifa_divergente,valor_recebido_divergente',
  'detecta todos os 6 tipos de diferença de linha'
);
-- Repetir não duplica alertas.
select is(
  (privado.registrar_extrato_e_conferir_dia(
    'emissora',
    '2026-12-20',
    jsonb_build_array(
      jsonb_build_object('id', 'ftn_desc', 'tipo', 'PAYMENT_RECEIVED', 'valor_centavos', 13488, 'data', '2026-12-20', 'cobranca_id', 'pay_inexistente')
    )
  ) ->> 'diferencas_novas'),
  '0',
  'repetir linha divergente não gera nova diferença nem novo alerta'
);

-- ── 6. Só alerta: transferência sem cobrança, tipo desconhecido e unblock cedo ─
select pg_temp.criar_cobranca(7, true, '2026-12-20 15:00:00+00', '99607');
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(47), 'active', 'esc_996_7', '2026-12-25 12:00:00+00'::timestamptz, null, null
);
select privado.registrar_extrato_e_conferir_dia(
  'emissora',
  '2026-12-20',
  jsonb_build_array(
    jsonb_build_object('id', 'ftn_transf', 'tipo', 'TRANSFER', 'valor_centavos', -5000, 'data', '2026-12-20'),
    jsonb_build_object('id', 'ftn_unk', 'tipo', 'TIPO_NOVO_ASAAS', 'valor_centavos', 100, 'data', '2026-12-20'),
    jsonb_build_object('id', 'ftn_unblock_cedo', 'tipo', 'PAYMENT_CUSTODY_BLOCK_REVERSAL', 'valor_centavos', 1201, 'data', '2026-12-20', 'fatura', '99607')
  )
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'extrato_transferencia_sem_cobranca'
      and detalhes ->> 'lancamento_id' = 'ftn_transf'),
  1,
  'transferência sem cobrança gera só alerta'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'extrato_tipo_desconhecido'
      and detalhes ->> 'lancamento_id' = 'ftn_unk'),
  1,
  'tipo desconhecido gera só alerta'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'extrato_desfazimento_bloqueio_inesperado'
      and detalhes ->> 'lancamento_id' = 'ftn_unblock_cedo'),
  1,
  'desfazimento de bloqueio antes do vencimento gera alerta'
);

-- ── 7. Falha na leitura do extrato deixa dia pendente com 1 alerta ───────────
select privado.registrar_falha_conferencia_dia('emissora', '2026-12-17', 'extrato_incompleto');
select privado.registrar_falha_conferencia_dia('emissora', '2026-12-17', 'extrato_incompleto');
select is(
  (select estado || '/' || motivo || '/' || tentativas from privado.pagamento_conferencia_dia
    where conta_emissora_id = 'emissora' and dia = '2026-12-17') || '/' ||
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'conferencia_extrato_dia_pendente'
      and detalhes ->> 'dia' = '2026-12-17'),
  'pendente/extrato_incompleto/2/1',
  'falha de leitura deixa dia pendente, conta tentativas e emite 1 alerta'
);

-- ── 8. Fechamento de diferença pela operação (uso único, sem texto livre) ────
select throws_ok(
  $$select privado.encerrar_diferenca_conferencia(
      (select id from privado.pagamento_conferencia_diferenca where lancamento_id = 'ftn_desc'),
      'João Silva', 'ajustado_operacao')$$,
  'PGRST', null, 'encerrada_por fora do padrão é recusado com 422'
);
select throws_ok(
  $$select privado.encerrar_diferenca_conferencia(
      (select id from privado.pagamento_conferencia_diferenca where lancamento_id = 'ftn_desc'),
      'op_s3', 'texto livre')$$,
  'PGRST', null, 'motivo_fechamento fora da lista fixa é recusado com 422'
);
select is(
  (select encerrada_por || '/' || motivo_fechamento
     from privado.encerrar_diferenca_conferencia(
       (select id from privado.pagamento_conferencia_diferenca where lancamento_id = 'ftn_desc'),
       'op_s3', 'ajustado_operacao')),
  'op_s3/ajustado_operacao',
  'encerrar_diferenca_conferencia grava quem e por quê'
);
select throws_ok(
  $$select privado.encerrar_diferenca_conferencia(
      (select id from privado.pagamento_conferencia_diferenca where lancamento_id = 'ftn_desc'),
      'op_s3', 'falso_positivo_extrato')$$,
  'PGRST', null, 'fechamento de diferença é de uso único'
);

-- ── 8b. Devolução conferida pela soma ────────────────────────────────────────
create function pg_temp.pedido_estorno(n int, valor bigint, situacao text) returns void language plpgsql as $$
declare
  v_intencao uuid;
begin
  insert into privado.pagamento_intencao_estorno (cobranca_id, valor_centavos)
  values (pg_temp.chave(40 + n), valor)
  returning id into v_intencao;
  insert into privado.pagamento_pedido_estorno
    (intencao_id, cobranca_id, chave, conta_emissora_id, valor_centavos, repasse_centavos, estado)
  values (v_intencao, pg_temp.chave(40 + n), gen_random_uuid(), 'emissora', valor, 0, situacao);
end $$;

create function pg_temp.devolucao(n int, id text, tipo text, centavos bigint) returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'tipo', tipo, 'valor_centavos', centavos, 'data', '2026-12-20',
    'cobranca_id', 'pay_996_' || n)
$$;

select pg_temp.criar_cobranca(11);
select pg_temp.pedido_estorno(11, 13488, 'recusado');
select pg_temp.criar_cobranca(12);
select pg_temp.pedido_estorno(12, 13488, 'concluido');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.devolucao(11, 'ftn_rec', 'PAYMENT_REVERSAL', -13488),
  pg_temp.devolucao(12, 'ftn_nosso', 'PAYMENT_REVERSAL', -13488),
  pg_temp.devolucao(99, 'ftn_alheio', 'PAYMENT_REVERSAL', -500)
));
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(51) and tipo = 'devolucao_sem_intencao'),
  1,
  'pedido recusado não cala a devolução que apareceu no extrato'
);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(52) and tipo = 'devolucao_sem_intencao'),
  0,
  'devolução coberta por pedido concluído não acusa'
);
select is(
  (select tipo from privado.pagamento_conferencia_diferenca where lancamento_id = 'ftn_alheio'),
  'cobranca_desconhecida',
  'devolução de cobrança que não é nossa é acusada'
);

select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.devolucao(12, 'ftn_nosso_2', 'PAYMENT_REVERSAL', -13488)
));
select is(
  (select valor_esperado_centavos || '/' || valor_encontrado_centavos
     from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(52) and tipo = 'devolucao_sem_intencao'),
  '13488/26976',
  'segunda devolução além do pedido é acusada pela soma'
);

select pg_temp.criar_cobranca(13);
select pg_temp.pedido_estorno(13, 13488, 'enviando');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.devolucao(13, 'ftn_em_curso', 'PAYMENT_REVERSAL', -13488)
));
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(53) and tipo = 'devolucao_sem_intencao'),
  0,
  'estorno enviado e ainda em curso não é acusado'
);

-- ── 8c. Sequência real do extrato da emissora (sandbox, 21/12/2026) ──────────
-- Tipos, sinais, valores e presença de cobrança/fatura como o Asaas devolveu; identificadores inventados.
-- Recebimento 143,00, tarifa 0,99, split 130,00, bloqueio e desbloqueio 12,01, estorno total.
update privado.pagamento_configuracao set extrato_tarifa_esperada_centavos = 99, taxa_bps = 1000 where id;
select pg_temp.criar_cobranca(14, true, '2026-12-22 12:00:00+00', '99614', 14300);
update privado.pagamento_configuracao set taxa_bps = 375 where id;
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(54), 'active', 'esc_996_14', '2026-12-22 12:00:00+00'::timestamptz, null, null
);
select pg_temp.pedido_estorno(14, 14300, 'concluido');

select is(
  (select (r ->> 'diferencas_novas') || '/' || (r ->> 'alertas_novos')
     from privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-22', (
       select jsonb_agg(jsonb_build_object('id', l.id, 'tipo', l.tipo, 'valor_centavos', l.centavos,
                'data', '2026-12-22', 'cobranca_id', l.cobranca, 'fatura', '99614'))
         from (values
           ('ftn_s1', 'PAYMENT_RECEIVED', 14300, 'pay_996_14'),
           ('ftn_s2', 'PAYMENT_FEE', -99, 'pay_996_14'),
           ('ftn_s3', 'INTERNAL_TRANSFER_DEBIT', -13000, 'pay_996_14'),
           ('ftn_s4', 'PAYMENT_CUSTODY_BLOCK', -1201, null),
           ('ftn_s5', 'PAYMENT_CUSTODY_BLOCK_REVERSAL', 1201, null),
           ('ftn_s6', 'INTERNAL_TRANSFER_CREDIT', 13000, null),
           ('ftn_s7', 'PAYMENT_REVERSAL', -14300, 'pay_996_14')
         ) l(id, tipo, centavos, cobranca)
     )) r),
  '0/0',
  'ciclo completo do sandbox não gera diferença nem alerta'
);

-- PAYMENT_REFUND_CANCELLED: visto no sandbox em 23/12 ao excluir a autorização do estorno.
select pg_temp.criar_cobranca(15);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.devolucao(15, 'ftn_c1', 'PAYMENT_REVERSAL', -13488),
  pg_temp.devolucao(15, 'ftn_c2', 'PAYMENT_REFUND_CANCELLED', 13488)
));
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(55) and tipo = 'devolucao_sem_intencao'),
  0,
  'estorno cancelado anula a saída na soma'
);

select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  jsonb_build_object('id', 'ftn_n1', 'tipo', 'TIPO_OUTRO', 'valor_centavos', 1, 'data', '2026-12-20'),
  jsonb_build_object('id', 'ftn_n2', 'tipo', 'TIPO_OUTRO', 'valor_centavos', 2, 'data', '2026-12-20')
));
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_extrato' and codigo = 'extrato_tipo_desconhecido'
      and detalhes ->> 'tipo' = 'TIPO_OUTRO'),
  1,
  'tipo desconhecido alerta uma vez por tipo por dia'
);

-- ── 8e. Desbloqueio de garantia que vem do nosso estorno (sandbox, 23/12/2026) ─
-- No Asaas, o estorno de cobrança em garantia solta o bloqueio antes do vencimento: a fatura aparece com
-- PAYMENT_CUSTODY_BLOCK_REVERSAL (sem paymentId) e, no mesmo dia, PAYMENT_REVERSAL.
create function pg_temp.desbloqueio(n int, id text, dia text default '2026-12-20') returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'tipo', 'PAYMENT_CUSTODY_BLOCK_REVERSAL', 'valor_centavos', 81, 'data', dia,
    'fatura', '9960' || n)
$$;
create function pg_temp.alertas_de(lanc text) returns int language sql as $$
  select count(*)::int from privado.falha_execucao
   where origem = 'conferir_extrato' and codigo = 'extrato_desfazimento_bloqueio_inesperado'
     and detalhes ->> 'lancamento_id' = lanc
$$;

select pg_temp.criar_cobranca(16);  -- estorno concluído, sem linha de repasse
select pg_temp.pedido_estorno(16, 13488, 'concluido');
select pg_temp.criar_cobranca(17);  -- estorno ainda em curso, garantia com vencimento à frente
select pg_temp.pedido_estorno(17, 13488, 'aguardando');
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(57), 'active', 'esc_996_17', '2026-12-25 12:00:00+00'::timestamptz, null, null
);
select pg_temp.criar_cobranca(18);  -- devolvida por fora: não há pedido nosso
select pg_temp.criar_cobranca(19);  -- nosso pedido foi recusado
select pg_temp.pedido_estorno(19, 13488, 'recusado');
select pg_temp.criar_cobranca(20);  -- temos estorno, mas o extrato não mostra a saída
select pg_temp.pedido_estorno(20, 13488, 'concluido');
select pg_temp.criar_cobranca(21);  -- desbloqueio em dia anterior ao estorno
select pg_temp.pedido_estorno(21, 13488, 'concluido');
select pg_temp.criar_cobranca(22);  -- saiu mais do que pedimos
select pg_temp.pedido_estorno(22, 13488, 'concluido');

select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-19', jsonb_build_array(
  pg_temp.desbloqueio(21, 'ftn_u21', '2026-12-19')
));
-- O desbloqueio vem ANTES da saída, como no extrato real.
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.desbloqueio(16, 'ftn_u16'), pg_temp.devolucao(16, 'ftn_r16', 'PAYMENT_REVERSAL', -13488),
  pg_temp.desbloqueio(17, 'ftn_u17'), pg_temp.devolucao(17, 'ftn_r17', 'PAYMENT_REVERSAL', -13488),
  pg_temp.desbloqueio(18, 'ftn_u18'), pg_temp.devolucao(18, 'ftn_r18', 'PAYMENT_REVERSAL', -13488),
  pg_temp.desbloqueio(19, 'ftn_u19'), pg_temp.devolucao(19, 'ftn_r19', 'PAYMENT_REVERSAL', -13488),
  pg_temp.desbloqueio(20, 'ftn_u20'),
  pg_temp.devolucao(21, 'ftn_r21', 'PAYMENT_REVERSAL', -13488),
  pg_temp.desbloqueio(22, 'ftn_u22'), pg_temp.devolucao(22, 'ftn_r22', 'PAYMENT_REVERSAL', -13488),
  pg_temp.devolucao(22, 'ftn_r22b', 'PAYMENT_REVERSAL', -13488)
));
select is(pg_temp.alertas_de('ftn_u16'), 0, 'desbloqueio do nosso estorno concluído não alerta');
select is(pg_temp.alertas_de('ftn_u17'), 0, 'desbloqueio do nosso estorno em curso não alerta');
select is(pg_temp.alertas_de('ftn_u18'), 1, 'devolução sem pedido nosso: o desbloqueio segue alertando');
select is(pg_temp.alertas_de('ftn_u19'), 1, 'pedido recusado não cala o desbloqueio');
select is(pg_temp.alertas_de('ftn_u20'), 1, 'desbloqueio sem saída de estorno no extrato alerta, mesmo com pedido nosso');
select is(pg_temp.alertas_de('ftn_u21'), 1, 'desbloqueio em dia anterior à saída do estorno alerta');
select is(pg_temp.alertas_de('ftn_u22'), 1, 'devolvido acima do que pedimos não cala o desbloqueio');

-- Estorno excluído no painel (sandbox, 23/12): o Asaas lança a saída e depois o cancelamento, a garantia
-- fica encerrada e o split não é refeito. O nosso pedido ainda pode estar "aguardando".
-- As 8 linhas da emissora no T2 (tipos, sinais, valores e presença de cobrança como o sandbox devolveu;
-- identificadores inventados). Cobrança 143,00, split 130,00, bloqueio 12,01.
update privado.pagamento_configuracao set taxa_bps = 1000 where id;
select pg_temp.criar_cobranca(23, true, '2026-12-20 15:00:00+00', '99623', 14300);
update privado.pagamento_configuracao set taxa_bps = 375 where id;
select pg_temp.pedido_estorno(23, 14300, 'aguardando');
select pg_temp.criar_cobranca(24);
select pg_temp.pedido_estorno(24, 13488, 'aguardando');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', jsonb_build_array(
  pg_temp.desbloqueio(24, 'ftn_u24'), pg_temp.devolucao(24, 'ftn_r24', 'PAYMENT_REVERSAL', -13488)
));
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-20', (
  select jsonb_agg(jsonb_build_object('id', l.id, 'tipo', l.tipo, 'valor_centavos', l.centavos,
           'data', '2026-12-20', 'cobranca_id', l.cobranca, 'fatura', '99623'))
    from (values
      ('ftn_t1', 'PAYMENT_RECEIVED', 14300, 'pay_996_23'),
      ('ftn_t2', 'PAYMENT_FEE', -99, 'pay_996_23'),
      ('ftn_t3', 'INTERNAL_TRANSFER_DEBIT', -13000, 'pay_996_23'),
      ('ftn_t4', 'PAYMENT_CUSTODY_BLOCK', -1201, null),
      ('ftn_t5', 'INTERNAL_TRANSFER_CREDIT', 13000, null),
      ('ftn_u23', 'PAYMENT_CUSTODY_BLOCK_REVERSAL', 1201, null),
      ('ftn_t7', 'PAYMENT_REVERSAL', -14300, 'pay_996_23'),
      ('ftn_t8', 'PAYMENT_REFUND_CANCELLED', 14300, 'pay_996_23')
    ) l(id, tipo, centavos, cobranca)
));
select is(pg_temp.alertas_de('ftn_u23'), 1, 'estorno cancelado no mesmo dia não cala o desbloqueio');
-- O cancelamento pode chegar dias depois, quando o desbloqueio já foi calado.
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-21', jsonb_build_array(
  jsonb_build_object('id', 'ftn_c24', 'tipo', 'PAYMENT_REFUND_CANCELLED', 'valor_centavos', 13488,
    'data', '2026-12-21', 'cobranca_id', 'pay_996_24')
));
select is(pg_temp.alertas_de('ftn_u24'), 1, 'cancelamento em dia posterior levanta o desbloqueio calado');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-21', jsonb_build_array(
  jsonb_build_object('id', 'ftn_c24', 'tipo', 'PAYMENT_REFUND_CANCELLED', 'valor_centavos', 13488,
    'data', '2026-12-21', 'cobranca_id', 'pay_996_24')
));
select is(pg_temp.alertas_de('ftn_u24'), 1, 'repetir o dia não duplica o alerta');

-- ── 9. Retenção configurável de linhas do extrato (piso 7 dias) ──────────────
select is(privado.limpar_extrato_antigo(), 0, 'sem extrato_retencao_dias configurado não apaga nada');

-- Com retenção = 7 dias (piso válido), dia fora da retenção (2026-12-15 = D-7) NÃO acusa registro_sem_lancamento.
update privado.pagamento_configuracao set extrato_retencao_dias = 7 where id;
select pg_temp.criar_cobranca(10, true, '2026-12-15 15:00:00+00', '99610');
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-16', '[]'::jsonb);
select privado.registrar_extrato_e_conferir_dia('emissora', '2026-12-15', '[]'::jsonb);
select is(
  (select count(*)::int from privado.pagamento_conferencia_diferenca
    where cobranca_id = pg_temp.chave(50) and tipo = 'registro_sem_lancamento'),
  0,
  'dia fora da retenção (D-7 com retenção=7) não acusa registro_sem_lancamento'
);

insert into privado.pagamento_extrato_linha (conta_emissora_id, lancamento_id, tipo, valor_centavos, data_lancamento, registrado_em)
values
  ('emissora', 'l_antiga', 'PAYMENT_FEE', -100, '2026-11-01', privado.agora() - interval '45 days'),
  ('emissora', 'l_pendente', 'PAYMENT_RECEIVED', 13488, '2026-12-17', privado.agora() - interval '45 days');
update privado.pagamento_configuracao set extrato_retencao_dias = 30 where id;
select is(privado.limpar_extrato_antigo(), 1, 'com extrato_retencao_dias=30 apaga 1 linha antiga fora de pendência');
select is(
  exists (select 1 from privado.pagamento_extrato_linha where lancamento_id = 'l_antiga')::text || '/' ||
  exists (select 1 from privado.pagamento_extrato_linha where lancamento_id = 'ftn_ok_1')::text,
  'false/true',
  'mantendo as linhas recentes intactas'
);
select is(
  exists (select 1 from privado.pagamento_extrato_linha where lancamento_id = 'l_pendente'),
  true,
  'limpar_extrato_antigo preserva linha ligada a dia pendente'
);

select * from finish();
rollback;
