-- PR-11a: situação do repasse pela garantia (ACTIVE/DONE/404, nao_verificado, devolvido e contestação).

begin;
select plan(50);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('99500000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 995', '+5561999500001', 'c1_995@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 995', '+5561999500002', 'p2_995@example.test', '1990-01-01', '2026-09-22', now());

insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 995', 'TESTE995000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 16) i;

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 16) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (
  ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa,
  estorno_margem_centavos, estorno_reserva_minima_centavos
)
values (true, true, true, 375, 'casa', 0, 0)
on conflict (id) do update set
  ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa',
  estorno_margem_centavos = 0, estorno_reserva_minima_centavos = 0;

create function pg_temp.cobrar_e_receber(n int, cancelar_turno boolean default false) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
  insert into public.turno (id, posicao_id, valor_acordado_centavos, checkin_em, checkin_tipo, checkin_distancia_m, verificacao)
  values (
    pg_temp.chave(80 + n),
    pg_temp.chave(20 + n),
    13000,
    case when cancelar_turno then null else privado.agora() end,
    case when cancelar_turno then null else 'geolocalizado'::public.tipo_registro end,
    case when cancelar_turno then null else 50 end,
    case when cancelar_turno then 'pendente'::public.verificacao_turno else 'verificado'::public.verificacao_turno end
  );
  update privado.pagamento_cobranca
     set cobranca_estado = 'recebida',
         conta_emissora_id = 'emissora',
         provedor_cobranca_id = 'pay_995_' || n,
         turno_id = pg_temp.chave(80 + n),
         recebimento_gravado = true,
         recebimento_valor_centavos = 13488,
         recebimento_provedor_precisao = 'ausente',
         recebimento_conhecido_em = privado.agora()
   where id = pg_temp.chave(40 + n);
  if cancelar_turno then
    update public.posicao set estado = 'cancelada' where id = pg_temp.chave(20 + n);
    insert into public.ocorrencia (tipo, posicao_id, autor_id, motivo, criada_em)
    select 'cancelamento', p.id, pg_temp.chave(1), 'vaga_cancelada', p.inicio_em - interval '2 hours'
      from public.posicao p where p.id = pg_temp.chave(20 + n);
  end if;
end $$;

-- ── 1. Permissões e RLS ──────────────────────────────────────────────────────
select ok(not has_table_privilege(r, 'privado.pagamento_repasse', 'select'), r || ' não lê pagamento_repasse')
  from unnest(array['anon', 'authenticated']) r;

select ok(not has_function_privilege(r, f, 'execute'), r || ' não executa ' || f)
  from unnest(array['anon', 'authenticated']) r,
       unnest(array[
         'privado.bloqueio_repasse_cobranca(uuid)',
         'privado.situacao_efetiva_repasse(uuid)',
         'privado.reivindicar_repasse_para_consulta(text, integer)',
         'privado.aplicar_consulta_garantia_repasse(uuid, text, text, timestamptz, timestamptz, text)',
         'privado.recusar_credencial_repasse(integer)'
       ]) f;

-- ── 2. Enfileiramento, reivindicação, reserva e DELETE bloqueado ─────────────
select pg_temp.cobrar_e_receber(1);

update privado.pagamento_configuracao set processamento_ativo = false;
select is((select count(*)::int from privado.reivindicar_repasse_para_consulta('emissora', 10)), 0,
  'com processamento desligado não reivindica');
update privado.pagamento_configuracao set processamento_ativo = true;

select is((select count(*)::int from privado.reivindicar_repasse_para_consulta('emissora', 10)), 1,
  'reivindica cobrança recebida');
select is((select count(*)::int from privado.reivindicar_repasse_para_consulta('emissora', 10)), 0,
  'reservada_ate impede reivindicação duplicada imediata');

select throws_ok(
  $$delete from privado.pagamento_repasse where cobranca_id = pg_temp.chave(41)$$,
  '23514', null, 'DELETE em pagamento_repasse é proibido'
);

-- ── 3. ACTIVE, vencimento e nunca deduzir livre pelo tempo ───────────────────
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(41), 'active', 'esc_1', '2026-12-25 12:00:00+00'::timestamptz, null, null
);
select is(
  (select situacao || '/' || motivo || '/' || (proxima_consulta_em = '2026-12-25 12:05:00+00'::timestamptz)
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(41)),
  'bloqueado/garantia_ativa/true',
  'ACTIVE mantém bloqueado e agenda para 5 min após vencimento'
);

-- Mesmo passando do vencimento, sem novo GET DONE nunca vira livre.
select set_config('frila.agora', '2026-12-26 10:00:00+00', true);
select is((select situacao from privado.situacao_efetiva_repasse(pg_temp.chave(41))), 'bloqueado',
  'passar do vencimento nunca libera sozinho pelo tempo');

select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(41), 'active', 'esc_1', '2026-12-25 12:00:00+00'::timestamptz, null, null
);
select is(
  (select proxima_consulta_em = privado.agora() + interval '1 day'
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(41)),
  true,
  'ACTIVE após vencimento reagenda 1 vez por dia'
);

-- ── 4. DONE libera (livre) sem bloqueadores ──────────────────────────────────
select privado.aplicar_consulta_garantia_repasse(
  pg_temp.chave(41), 'done', 'esc_1', '2026-12-25 12:00:00+00'::timestamptz,
  '2026-12-26 09:00:00+00'::timestamptz, 'garantia_expirada'
);
select is(
  (select r.situacao || '/' || r.motivo || '/' || (r.proxima_consulta_em is null) || '/' || e.situacao
     from privado.pagamento_repasse r
     cross join privado.situacao_efetiva_repasse(pg_temp.chave(41)) e
    where r.cobranca_id = pg_temp.chave(41)),
  'livre/garantia_expirada/true/livre',
  'DONE sem bloqueadores libera e encerra consultas'
);

-- ── 5. 404, estado desconhecido e falha de consulta ──────────────────────────
select pg_temp.cobrar_e_receber(2);
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(42), 'ausente_404');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(42), 'ausente_404');
select is(
  (select situacao || '/' || motivo || '/' || (proxima_consulta_em = privado.agora() + interval '1 day')
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(42)),
  'desconhecido/garantia_ausente_404/true',
  '404 vira desconhecido e reagenda em 1 dia'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_repasse' and codigo = 'repasse_garantia_ausente'
      and detalhes ->> 'cobranca_id' = pg_temp.chave(42)::text),
  1,
  '404 emite 1 alerta único sem repetir'
);

select pg_temp.cobrar_e_receber(3);
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(43), 'desconhecido', 'esc_3');
select is(
  (select situacao || '/' || motivo || '/' ||
          (select count(*)::int from privado.falha_execucao
            where origem = 'conferir_repasse' and codigo = 'repasse_garantia_estado_desconhecido'
              and detalhes ->> 'cobranca_id' = pg_temp.chave(43)::text)
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(43)),
  'desconhecido/garantia_estado_desconhecido/1',
  'estado desconhecido grava desconhecido e alerta'
);

select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(43), 'consulta_falhou');
select is(
  (select situacao || '/' || (reservada_ate is null) || '/' || (proxima_consulta_em = privado.agora() + interval '30 minutes')
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(43)),
  'desconhecido/true/true',
  'consulta_falhou preserva situação e reagenda em 30 min'
);

-- ── 6. Todos os estados do pedido de estorno e estorno parcial (PR-08b / Lupa) ─
select pg_temp.cobrar_e_receber(4, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(44), 13488, 13000, pg_temp.chave(204))).id;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(44), 'done', 'esc_4', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(44)),
  'devolucao_pendente/estorno_em_andamento',
  'DONE com pedido pendente vira devolucao_pendente, nunca livre'
);

-- Demais estados em aberto do pedido: aguardando_saldo, enviando, incerto, aguardando.
update privado.pagamento_pedido_estorno set estado = 'aguardando_saldo' where cobranca_id = pg_temp.chave(44);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'devolucao_pendente/estorno_em_andamento',
  'pedido aguardando_saldo segura o repasse'
);
update privado.pagamento_pedido_estorno set estado = 'enviando', ocupa_lugar = true where cobranca_id = pg_temp.chave(44);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'devolucao_pendente/estorno_em_andamento',
  'pedido enviando segura o repasse'
);
update privado.pagamento_pedido_estorno set estado = 'incerto' where cobranca_id = pg_temp.chave(44);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'devolucao_pendente/estorno_em_andamento',
  'pedido incerto segura o repasse'
);
update privado.pagamento_pedido_estorno set estado = 'aguardando' where cobranca_id = pg_temp.chave(44);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(44))),
  'devolucao_pendente/estorno_em_andamento',
  'pedido aguardando segura o repasse'
);

select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(44)), 'concluido')).estado;
select privado.reivindicar_repasse_para_consulta('emissora', 10);
select is(
  (select situacao || '/' || motivo || '/' || (proxima_consulta_em is null)
     from privado.pagamento_repasse where cobranca_id = pg_temp.chave(44)),
  'devolvido/estorno_concluido/true',
  'estorno total concluído vira devolvido e sai da fila'
);

-- Pedido em `revisao_manual` + DONE nunca vira `livre` (achado REP-QA-05b).
select pg_temp.cobrar_e_receber(10, true);
update privado.pagamento_devolucao_pendente set situacao = 'processada' where cobranca_id = pg_temp.chave(50);
select (privado.registrar_pedido_estorno(pg_temp.chave(50), 13488, 13000, pg_temp.chave(210))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(50)), 'revisao_manual')).estado;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(50), 'done', 'esc_10', null, privado.agora(), 'garantia_expirada');
select is(
  (select r.situacao || '/' || r.motivo || '/' || e.situacao || '/' || e.motivo
     from privado.pagamento_repasse r
     cross join privado.situacao_efetiva_repasse(pg_temp.chave(50)) e
    where r.cobranca_id = pg_temp.chave(50)),
  'devolucao_pendente/estorno_em_revisao_manual/devolucao_pendente/estorno_em_revisao_manual',
  'pedido em revisao_manual nunca vira livre mesmo com garantia DONE'
);

-- Pedido `recusado` com posição `cancelada` (sem nao_verificado) nunca vira `livre`.
select pg_temp.cobrar_e_receber(11, false);
update public.posicao set estado = 'cancelada' where id = pg_temp.chave(31);
-- Sem ocorrência de cancelamento: registrar_pedido_estorno grava pedido `recusado`.
select (privado.registrar_pedido_estorno(pg_temp.chave(51), 13488, 13000, pg_temp.chave(211))).id;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(51), 'done', 'esc_11', null, privado.agora(), 'garantia_expirada');
select is(
  (select r.situacao || '/' || r.motivo || '/' || e.situacao || '/' || e.motivo
     from privado.pagamento_repasse r
     cross join privado.situacao_efetiva_repasse(pg_temp.chave(51)) e
    where r.cobranca_id = pg_temp.chave(51)),
  'bloqueado/estorno_recusado_posicao_cancelada/bloqueado/estorno_recusado_posicao_cancelada',
  'pedido recusado com posição cancelada nunca vira livre'
);

-- Pedido `recusado` com posição `cumprida` (turno cumprido): DONE libera normalmente.
select pg_temp.cobrar_e_receber(12, false);
update public.posicao set estado = 'cumprida', profissional_id = pg_temp.chave(3), confirmado_em = privado.agora()
 where id = pg_temp.chave(32);
select (privado.registrar_pedido_estorno(pg_temp.chave(52), 13488, 13000, pg_temp.chave(212))).id;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(52), 'done', 'esc_12', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(52)),
  'livre/garantia_expirada',
  'pedido recusado com turno cumprido libera normalmente com DONE'
);

-- Estorno parcial concluído abatendo PARTE do repasse (4000 de 13000) -> `desconhecido/estorno_parcial_repasse` (nunca livre).
select pg_temp.cobrar_e_receber(13, true);
update privado.pagamento_devolucao_pendente set situacao = 'processada' where cobranca_id = pg_temp.chave(53);
select (privado.registrar_pedido_estorno(pg_temp.chave(53), 5000, 4000, pg_temp.chave(213))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(53)), 'concluido')).estado;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(53), 'done', 'esc_13', null, privado.agora(), 'garantia_expirada');
select is(
  (select r.situacao || '/' || r.motivo || '/' || e.situacao || '/' || e.motivo || '/' ||
          (select count(*)::int from privado.falha_execucao f
            where f.origem = 'conferir_repasse' and f.codigo = 'repasse_garantia_done_com_bloqueio'
              and f.detalhes ->> 'cobranca_id' = pg_temp.chave(53)::text)
     from privado.pagamento_repasse r
     cross join privado.situacao_efetiva_repasse(pg_temp.chave(53)) e
    where r.cobranca_id = pg_temp.chave(53)),
  'desconhecido/estorno_parcial_repasse/desconhecido/estorno_parcial_repasse/1',
  'estorno parcial que abate parte do repasse fica desconhecido com a operação e alerta'
);

-- Estorno parcial concluído só da taxa (0 do repasse) -> segue livre com DONE.
select pg_temp.cobrar_e_receber(14);
select (privado.registrar_pedido_estorno_operacao(
  pg_temp.chave(54), 488, 0, pg_temp.chave(214), 'op_995', 'ref_taxa', 'acordo_operacao'
)).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(54)), 'concluido')).estado;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(54), 'done', 'esc_14', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(54)),
  'livre/garantia_expirada',
  'estorno parcial só da taxa (0 do repasse) segue livre'
);

-- Estorno parcial concluído devolvendo 100% do repasse (retendo taxa) -> devolvido/estorno_concluido.
select pg_temp.cobrar_e_receber(15, true);
select (privado.registrar_pedido_estorno(pg_temp.chave(55), 13000, 13000, pg_temp.chave(215))).id;
select (privado.concluir_pedido_estorno(
  (select id from privado.pagamento_pedido_estorno where cobranca_id = pg_temp.chave(55)), 'concluido')).estado;
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(55), 'done', 'esc_15', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(55)),
  'devolvido/estorno_concluido',
  'estorno que devolve 100% do repasse (retendo taxa) vira devolvido'
);

-- ── 7. Regra espelho: nao_verificado nunca libera nem devolve sozinho ────────
select pg_temp.cobrar_e_receber(5);
update public.turno set checkin_em = null, checkin_tipo = null, checkin_distancia_m = null, verificacao = 'nao_verificado' where id = pg_temp.chave(85);
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(45), 'done', 'esc_5', null, privado.agora(), 'garantia_expirada');
select is(
  (select r.situacao || '/' || r.motivo || '/' || e.situacao || '/' || e.motivo
     from privado.pagamento_repasse r
     cross join privado.situacao_efetiva_repasse(pg_temp.chave(45)) e
    where r.cobranca_id = pg_temp.chave(45)),
  'bloqueado/turno_nao_verificado/bloqueado/turno_nao_verificado',
  'nao_verificado segura o repasse mesmo com garantia DONE'
);
select is(
  (select count(*)::int from privado.falha_execucao
    where origem = 'conferir_repasse' and codigo = 'repasse_garantia_done_com_bloqueio'
      and detalhes ->> 'cobranca_id' = pg_temp.chave(45)::text),
  1,
  'DONE com bloqueio emite alerta para a operação'
);

-- ── 8. Contestações (aberta, contra_nos, a_nosso_favor, sinal pós-encerramento) ─
-- Aberta segura o repasse.
select pg_temp.cobrar_e_receber(6);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(46), p_status_provedor => 'ESTORNO_OU_DISPUTA', p_motivo => 'chargeback_requested'
);
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(46), 'done', 'esc_6', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(46)),
  'bloqueado/contestacao_aberta',
  'contestação aberta segura o repasse mesmo com DONE'
);

-- Encerrada contra_nos segura o repasse.
select pg_temp.cobrar_e_receber(7);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(47), p_status_provedor => 'ESTORNO_OU_DISPUTA', p_motivo => 'chargeback_requested'
);
select privado.encerrar_contestacao_provedor(pg_temp.chave(47), 'contra_nos', 'op_s3', 'disputa_perdida');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(47), 'done', 'esc_7', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(47)),
  'bloqueado/contestacao_contra_nos',
  'contestação contra_nos segura o repasse mesmo com DONE'
);

-- Encerrada a_nosso_favor sem sinal novo libera o repasse.
select pg_temp.cobrar_e_receber(8);
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(48), p_status_provedor => 'ESTORNO_OU_DISPUTA', p_motivo => 'chargeback_requested'
);
select privado.encerrar_contestacao_provedor(pg_temp.chave(48), 'a_nosso_favor', 'op_s3', 'disputa_ganha');
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(48), 'done', 'esc_8', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(48)),
  'livre/garantia_expirada',
  'contestação a_nosso_favor sem sinal novo libera o repasse'
);

-- Sinal novo do provedor após encerrada a_nosso_favor volta a segurar o repasse (leitura e escrita).
select privado.aplicar_consulta_cobranca_pagamento(
  p_cobranca_id => pg_temp.chave(48), p_status_provedor => 'ESTORNO_OU_DISPUTA', p_motivo => 'refunded'
);
select is(
  (select situacao || '/' || motivo from privado.situacao_efetiva_repasse(pg_temp.chave(48))),
  'bloqueado/contestacao_sinal_pos_encerramento',
  'sinal novo após encerramento segura o repasse na leitura efetiva'
);
select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(48), 'done', 'esc_8', null, privado.agora(), 'garantia_expirada');
select is(
  (select situacao || '/' || motivo from privado.pagamento_repasse where cobranca_id = pg_temp.chave(48)),
  'bloqueado/contestacao_sinal_pos_encerramento',
  'sinal novo após encerramento segura o repasse ao reaplicar DONE'
);

-- ── 9. Validações, restrições CHECK e recusa de credencial ──────────────────
select pg_temp.cobrar_e_receber(9);
select throws_ok(
  $$insert into privado.pagamento_repasse (cobranca_id, situacao)
    values (pg_temp.chave(49), 'invalida')$$,
  '23514', null, 'CHECK pagamento_repasse_situacao_valida barra situação inválida'
);
select throws_ok(
  $$insert into privado.pagamento_repasse (cobranca_id, garantia_id)
    values (pg_temp.chave(49), 'id invalido!')$$,
  '23514', null, 'CHECK pagamento_repasse_garantia_id_valido barra garantia_id inválido'
);
select throws_ok(
  $$insert into privado.pagamento_repasse (cobranca_id, garantia_vence_em)
    values (pg_temp.chave(49), 'infinity')$$,
  '23514', null, 'CHECK pagamento_repasse_datas_finitas barra data infinita'
);
select throws_ok(
  $$insert into privado.pagamento_repasse (cobranca_id, motivo)
    values (pg_temp.chave(49), 'motivo_livre')$$,
  '23514', null, 'CHECK pagamento_repasse_motivo_valido barra motivo fora do enum'
);
select throws_ok(
  $$select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(41), 'invalido')$$,
  'PGRST', null, 'resultado inválido rejeitado'
);
select throws_ok(
  $$select privado.aplicar_consulta_garantia_repasse(pg_temp.chave(41), 'done', 'esc_1', null, null, 'texto livre')$$,
  'PGRST', null, 'motivo livre rejeitado'
);
select privado.recusar_credencial_repasse(401);
select is(
  (select ativo::text || '/' ||
          (select count(*)::int from privado.falha_execucao
            where origem = 'conferir_repasse' and codigo = 'credencial_provedor_recusada')
     from privado.pagamento_configuracao where id),
  'false/1',
  'recusar_credencial_repasse pausa geração e emite alerta'
);

select * from finish();
rollback;
