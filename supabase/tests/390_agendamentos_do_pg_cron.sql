-- S2 · Backend · Jobs que só existiam em comentário passam a ser agendados no pg_cron
--
-- Achado do ESTADO de 29/09: `fechar_turnos_passados`, `reconciliar_reputacao_diaria` e
-- `fechar-turnos-e-vagas` estavam documentados em comentário de migração, mas nenhum
-- `cron.schedule` os registrava. Turno passado não fechava, a posição não virava
-- cumprida, a avaliação não abria e o cache da taxa de comparecimento não era conferido.
--
-- O fechamento de turnos passados roda dentro de `privado.fechar_turnos_e_vagas()`,
-- antes de concluir as posições. Um job separado para ele seria a mesma função rodando
-- duas vezes no mesmo minuto, disputando as mesmas linhas, sem garantir a ordem
-- "no-show antes de cumprida". Por isso há um job só, e este teste prova as duas coisas:
-- o job existe e a função dele chama o fechamento de turnos.
begin;

select plan(14);

-- ── 1. Fechamento de turnos e vagas a cada cinco minutos ──────────────────────────
select is(
  (select count(*)::int from cron.job
    where jobname = 'fechar_turnos_e_vagas'
      and command = 'select privado.fechar_turnos_e_vagas()'),
  1,
  'Job fechar_turnos_e_vagas está agendado no pg_cron chamando privado.fechar_turnos_e_vagas()');

select is(
  (select schedule from cron.job where jobname = 'fechar_turnos_e_vagas'),
  '*/5 * * * *',
  'Job fechar_turnos_e_vagas roda a cada cinco minutos');

select ok(
  (select active from cron.job where jobname = 'fechar_turnos_e_vagas'),
  'Job fechar_turnos_e_vagas está ativo');

select ok(
  pg_get_functiondef('privado.fechar_turnos_e_vagas()'::regprocedure)
    like '%privado.fechar_turnos_passados()%',
  'privado.fechar_turnos_e_vagas() chama privado.fechar_turnos_passados(): o fechamento de turnos passados roda a cada cinco minutos');

select is(
  (select count(*)::int from cron.job
    where jobname in ('fechar_turnos_passados', 'fechar-turnos-e-vagas')),
  0,
  'Nenhum job paralelo para fechar_turnos_passados nem com o nome antigo com hífen');

-- ── 2. Reconciliação diária da reputação ─────────────────────────────────────────
select is(
  (select count(*)::int from cron.job
    where jobname = 'reconciliar_reputacao_diaria'
      and command = 'select privado.reconciliar_comparecimento()'),
  1,
  'Job reconciliar_reputacao_diaria está agendado no pg_cron chamando privado.reconciliar_comparecimento()');

select is(
  (select schedule from cron.job where jobname = 'reconciliar_reputacao_diaria'),
  '0 6 * * *',
  'Job reconciliar_reputacao_diaria roda uma vez por dia às 06:00 UTC (03:00 em Brasília)');

select ok(
  (select active from cron.job where jobname = 'reconciliar_reputacao_diaria'),
  'Job reconciliar_reputacao_diaria está ativo');

-- ── 3. Verificação de saúde operacional a cada cinco minutos (5bPJvMIo) ──────────
select is(
  (select count(*)::int from cron.job
    where jobname = 'verificar_saude'
      and command = 'select privado.verificar_saude()'),
  1,
  'Job verificar_saude está agendado no pg_cron chamando privado.verificar_saude()');

select is(
  (select schedule from cron.job where jobname = 'verificar_saude'),
  '*/5 * * * *',
  'Job verificar_saude roda a cada cinco minutos');

select ok(
  (select active from cron.job where jobname = 'verificar_saude'),
  'Job verificar_saude está ativo');

-- ── 4. O conjunto inteiro de jobs ──────────────────────────────────────────────────
-- Todo job agendado é `select privado.<função>()` e a função existe e aceita a chamada
-- sem argumento (todos os parâmetros com default, como `liberar_teto(p_limite)`). Um job
-- cujo comando aponta para função renomeada ou removida falha em silêncio a cada execução.
select is(
  (select count(*)::int from cron.job j
    where j.command !~ '^select privado\.[a-z_]+\(\)$'
       or not exists (
         select 1
           from pg_proc p
           join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'privado'
            and p.proname = substring(j.command from '^select privado\.([a-z_]+)\(\)$')
            and p.pronargs = p.pronargdefaults)),
  0,
  'Todo job do pg_cron chama uma função privado.* que existe e aceita a chamada sem argumento');

select is(
  (select count(*)::int from cron.job where not active),
  0,
  'Nenhum job do pg_cron está desativado');

select set_eq(
  'select jobname::text from cron.job',
  array[
    'reprocessar_despacho',
    'limpar_dispositivos_inativos',
    'retencao_e_limpeza_diaria',
    'enviar_lembretes_turno',
    'alertar_vagas_vazias',
    'liberar_teto',
    'alertar_atrasos',
    'fechar_turnos_e_vagas',
    'reconciliar_reputacao_diaria',
    'fechar_selecoes',
    -- Drena a fila `email` e acorda a Edge Function `enviar-email` (cartão 7yq1flLG).
    'processar_fila_email',
    -- Avisa os dois lados quando o fim passa sem check-out (cartão qcVimM84).
    'alertar_fim_sem_checkout',
    -- Varre saúde, filas, falhas e emite alertas à equipe (cartão 5bPJvMIo).
    'verificar_saude',
    -- Purga periódica de notificações com mais de 60 dias (K-001, LGPD art. 37).
    'limpar_notificacoes_antigas',
    -- Acorda a Edge Function `enviar-push` quando há notificação pendente (cartão hQDlvpHi).
    'processar_fila_push',
    -- Dispara limpar-contas-orfas e expurgar-midias por pg_net (cartão bebr4VIE).
    'limpar_contas_orfas_diaria',
    'expurgar_midias_diaria',
    -- Processa a fila de moderação de mídia periódica (B4c / RN37).
    'processar_fila_moderacao_midia',
    -- Expurgo horário de mídias recusadas ou não publicadas (B4b / RN37).
    'expurgar_midias_horario',
    -- Jobs de expiração e lembrete de chamadas diretas (B5c / RN31).
    'expirar_chamadas_diretas',
    'lembrar_chamadas_diretas',
    -- Consumidor do registro de acessos, a cada minuto (LGPD-J6 R11, Marco Civil art. 15).
    'consumir_registro_acesso',
    -- Limpa a trilha do Auth e as sessões paradas há mais de 6 meses (LGPD-J6 T2b, 20261108120000).
    'limpar_trilha_e_sessoes_auth',
    -- Apaga o valor do código de check-in vencido, a cada minuto (check-in por código, LGPD).
    'apagar_codigos_checkin_vencidos',
    -- Apaga o convite de membro 30 dias depois de vencer ou ser aceito, uma vez por dia (LGPD, 20261112200000).
    'apagar_convites_membro_vencidos',
    -- Apaga o contador de buscas de profissionais com mais de um dia, uma vez por dia (CD-B09, 20261116210000).
    'limpar_contador_busca',
    -- Limpeza limitada de transações PKCE e hashes de id_token expirados há mais de 1h, uma vez por hora (20261125213000).
    'limpar_artefatos_login_social_expirados',
    -- Apaga o aparelho confiável e o pedido de confirmação 30 dias depois de vencidos, uma vez por dia (20261219234000).
    'apagar_registros_de_aparelho_vencidos',
    -- Apaga a entrada não terminada depois de 1 dia, uma vez por dia (LGPD, 20261220110500).
    'apagar_entradas_nao_terminadas',
    -- Apaga avisos de pagamento após 180 dias de retenção, uma vez por dia (PR-09a, 20261222150000).
    'limpar_avisos_pagamento_vencidos',
    -- Varre reservas de pagamento vencidas (1 agenda por transação, sem tocar em envio incerto, PR-08a).
    'varrer_reservas_pagamento_vencidas',
    -- Tira o código da foto escondida por denúncia, com a chave ligada e pedido na fila (20261225388500).
    'calcular_codigo_da_foto',
    -- Com a denúncia urgente ligada, repete o que ela precisa para continuar valendo (20261225388500).
    'vigiar_denuncia_urgente',
    -- Pede o e-mail que junta as denúncias de uma conta à equipe, a cada minuto (20261225403000).
    'pedir_emails_juntos'
  ],
  'Os jobs agendados são exatamente os trinta e quatro conhecidos: job novo entra aqui junto com a migração');

select * from finish();
rollback;
