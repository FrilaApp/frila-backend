-- `privado.verificar_saude()` inteira, como as migrações a montam na ordem das versões (25/12/2026).
--
-- Várias migrações a recortam, e o resultado depende da ordem de aplicação: onde a 20261224321000 entrou depois das 20261225xxxx, os
-- mesmos trechos ficaram em outra ordem. Daqui em diante, função que muita migração recorta ganha o corpo inteiro.
--
-- Volta: não há o que desfazer. O corpo é o do repositório, e a volta da 20261225180000 não a toca.
CREATE OR REPLACE FUNCTION privado.verificar_saude()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_alertas               int := 0;
  v_idade_despacho        interval;
  v_idade_email           interval;
  v_falhas_cron           int;
  v_notif_falhas          int;
  v_fcm_config_falhas     int;
  v_despachos_travados    int;
  v_falhas_exec           int;
  v_moderacoes_vencidas   int;
  v_contestacoes_vencidas int;
  v_tentativas            int;
  v_pgnet_transporte_falhas int;
  v_pgnet_recusadas_falhas  int;
  v_agora                 timestamptz := privado.agora();
  v_teto_janela           interval;
  v_coleta                privado.registro_acesso_coleta%rowtype;
  v_atraso_mb             numeric;
  v_gatilhos_ausentes     int := 0;
  v_com_nome_ou_foto      int := 0;
  v_entradas_antigas      int := 0;
  v_conferiu_nome_e_foto  boolean := true;
  v_lock_timeout          text;
begin
  -- 0. Autoproteção do slot do registro de acessos (20261108110000). Vem antes de qualquer alerta, porque recriar
  --    o slot exige uma transação sem escrita. Se falhar aqui, o item 11 ainda alerta pelo atraso.
  begin
    perform privado.proteger_slot_registro_acesso('verificar_saude');
  exception when others then
    null;
  end;

  -- 1. Job de despacho ativo (RNF12)
  if not exists (
    select 1 from cron.job
     where jobname = 'reprocessar_despacho' and active = true
  ) then
    if privado.emitir_alerta('job_despacho_parado', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 2. Idade da mensagem mais velha nas filas pgmq (teto de 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_despacho') then
    select v_agora - min(enqueued_at) into v_idade_despacho from pgmq.q_despacho;
    if v_idade_despacho is not null and v_idade_despacho > interval '15 minutes' then
      if privado.emitir_alerta('fila_despacho_antiga', extract(epoch from v_idade_despacho)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  if exists (select 1 from pg_tables where schemaname = 'pgmq' and tablename = 'q_email') then
    select v_agora - min(enqueued_at) into v_idade_email from pgmq.q_email;
    if v_idade_email is not null and v_idade_email > interval '15 minutes' then
      if privado.emitir_alerta('fila_email_antiga', extract(epoch from v_idade_email)::numeric) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 3. Falhas recentes em cron.job_run_details (últimos 15 minutos)
  if exists (select 1 from pg_tables where schemaname = 'cron' and tablename = 'job_run_details') then
    select count(*) into v_falhas_cron
      from cron.job_run_details
     where status = 'failed'
       and end_time > v_agora - interval '15 minutes';
    if v_falhas_cron > 0 then
      if privado.emitir_alerta('job_cron_falhou', v_falhas_cron) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  end if;

  -- 4. Notificações com estado 'falhou' na última hora, menos as que não tinham aparelho capaz de receber
  --    ('sem_dispositivo', 'versao_nao_suportada'): não são falha de entrega nossa (B-119). 'is distinct from'
  --    para motivo nulo (ou motivo novo) continuar contando.
  select count(*) into v_notif_falhas
    from public.notificacao
   where estado_entrega = 'falhou'
     and motivo_falha is distinct from 'sem_dispositivo'
     and motivo_falha is distinct from 'versao_nao_suportada'
     and enviada_em > v_agora - interval '1 hour';
  if v_notif_falhas > 0 then
    if privado.emitir_alerta('notificacao_push_falhou', v_notif_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 4b. Falha de configuração do FCM (projeto inexistente ou URL incorreta):
  -- Notificações que falharam com motivo 'NOT_FOUND' nos últimos 15 minutos (sugestão do Oráculo).
  select count(*) into v_fcm_config_falhas
    from public.notificacao
   where motivo_falha = 'NOT_FOUND'
     and estado_entrega = 'falhou'
     and enviada_em > v_agora - interval '15 minutes';
  if v_fcm_config_falhas > 0 then
    if privado.emitir_alerta('fcm_configuracao_suspeita', v_fcm_config_falhas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 5. Despachos esperando além do teto de RN23
  v_teto_janela := coalesce(privado.parametro_de_notificacao('teto_janela'), interval '30 minutes');
  select count(*) into v_despachos_travados
    from public.despacho d
    join public.vaga v on v.id = d.vaga_id
   where d.notificacao_id is null
     and v.estado = 'publicada'
     and v.inicio_em > v_agora
     and d.criado_em < v_agora - (v_teto_janela + interval '15 minutes');
  if v_despachos_travados > 0 then
    if privado.emitir_alerta('despacho_esperando_alem_do_teto', v_despachos_travados) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 6. Falhas de execução registradas por Edge Functions nos últimos 15 minutos
  select count(*) into v_falhas_exec
    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes' and origem <> 'limite_documento';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Alerta próprio para o limite de tentativas ao informar o documento: um por código, sem disputar a vez de outra falha.
  declare v_limite record;
  begin
    for v_limite in
      select f.codigo, count(*) as total from privado.falha_execucao f
       where f.origem = 'limite_documento' and f.criada_em > v_agora - interval '15 minutes'
       group by f.codigo
    loop
      if privado.emitir_alerta(left('limite_documento_' || v_limite.codigo, 60), v_limite.total) then
        v_alertas := v_alertas + 1;
      end if;
    end loop;
  end;

  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Documento de teste: avisa sempre que houver linha na tabela.
  declare v_documentos_de_teste integer;
  begin
    select count(*) into v_documentos_de_teste from privado.documento_de_teste;
    if v_documentos_de_teste > 0 and privado.emitir_alerta('documento_de_teste_no_banco', v_documentos_de_teste) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- Nova análise de foto esperando: a equipe sabe com 24 horas de espera, de novo no 5º dia e, passado o teto, uma vez por dia.
  declare
    v_analises integer;
    v_marca    record;
  begin
    for v_marca in
      select * from (values ('nova_analise_24h', interval '24 hours'), ('nova_analise_5_dias', interval '96 hours')) t (codigo, espera)
    loop
      -- Só quem chegou à marca depois do último aviso dela.
      select count(*) into v_analises from privado.midia m
       where m.estado = 'em_analise' and m.nova_analise_pedida_em + v_marca.espera <= v_agora
         and m.nova_analise_pedida_em + v_marca.espera
             > coalesce((select a.ultimo_em from privado.alerta_emitido a where a.codigo = v_marca.codigo), '-infinity');
      if v_analises > 0 and privado.emitir_alerta(v_marca.codigo, v_analises) then v_alertas := v_alertas + 1; end if;
    end loop;

    select count(*) into v_analises from privado.midia m
     where m.estado = 'em_analise' and m.nova_analise_pedida_em <= v_agora - privado.teto_da_nova_analise();
    if v_analises > 0
       and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'nova_analise_espera_pessoa' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('nova_analise_espera_pessoa', v_analises) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- 7. Denúncias abertas além do prazo do tipo (Diretriz 1.2 da App Store, Item 21; regra do Cauê, 24/11/2026):
  --    a regra mora em privado.denuncia_prazo_ate (a mesma que a fila de plantão, privado.moderacao_pendente,
  --    e o console consultar-ocorrencias.sql usam): motivo 'outro' sem foto vence depois de 5 dias úteis; todo o
  --    resto (foto, risco_seguranca, assedio, discriminacao e motivo irreconhecível, falha fechada) vence em 24 h.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia
   where tipo = 'denuncia'
     and resolvido_em is null
     and v_agora > privado.denuncia_decidir_ate(id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('moderacao_vencida', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7b. Denúncia urgente aberta com o conteúdo ainda no ar: repete a cada hora até alguém agir, sem esperar vencer.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia'
     and o.resolvido_em is null
     and privado.motivo_urgente(o.motivo)
     and d.conteudo <> 'nenhum'
     and not privado.denuncia_esconde(o.id)
     and not privado.denuncia_de_conteudo_mantido(o.id);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('denuncia_urgente_aberta', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7c. Conteúdo escondido e sem decisão perto do fim das 24 horas.
  v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();

  -- 8. Contestações de suspensão abertas há mais de 5 dias úteis sem resolução (RN13, Item 21b)
  select count(*) into v_contestacoes_vencidas
    from public.ocorrencia
   where tipo = 'contestacao'
     and resolvido_em is null
     and (v_agora at time zone 'America/Sao_Paulo')::date > privado.prazo_de_resposta(criada_em);
  if v_contestacoes_vencidas > 0 then
    if privado.emitir_alerta('contestacao_vencida', v_contestacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 9. Falhas assíncronas do pg_net em net._http_response nos últimos 15 min (Item 22)
  begin
    if (
      exists (select 1 from privado.ambiente where eh_teste)
      and coalesce(current_setting('frila.simular_sem_pgnet', true), 'off') = 'on'
    ) then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    elsif exists (select 1 from pg_tables where schemaname = 'net' and tablename = '_http_response')
       and has_table_privilege('postgres', 'net._http_response', 'select') then
      if (
        exists (select 1 from privado.ambiente where eh_teste)
        and coalesce(current_setting('frila.simular_excecao_pgnet', true), 'off') = 'on'
      ) then
        raise exception 'simulacao de erro pgnet em tempo de execucao';
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and (
             timed_out = true
             or error_msg is not null
             or status_code >= 500
           )
      $dyn$ into v_pgnet_transporte_falhas using v_agora;

      if v_pgnet_transporte_falhas >= 3 then
        if privado.emitir_alerta('pgnet_falha_transporte', v_pgnet_transporte_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;

      execute $dyn$
        select count(*)
          from net._http_response
         where created > $1 - interval '15 minutes'
           and status_code in (401, 403, 404)
      $dyn$ into v_pgnet_recusadas_falhas using v_agora;

      if v_pgnet_recusadas_falhas > 0 then
        if privado.emitir_alerta('pgnet_resposta_recusada', v_pgnet_recusadas_falhas) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    else
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('pgnet_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 10. Tentativas recusadas de demonstração nos últimos 15 min (demonstracao_sob_ataque)
  select count(*) into v_tentativas
    from public.entrada_demonstracao
   where aceita = false
     and em >= v_agora - interval '15 minutes';

  if v_tentativas >= 10 then
    if privado.emitir_alerta(
      'demonstracao_sob_ataque',
      jsonb_build_object(
        'tentativas_recusadas_15min', v_tentativas,
        'teto', 10
      )
    ) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 11. Registro de acessos (Marco Civil art. 15, 20261108110000), só com a coleta ligada:
  --  a) o consumidor não consome há mais de 15 minutos;
  --  b) o atraso do slot passou da metade do teto (a autoproteção derruba no teto).
  -- Os buracos já entram em privado.falha_execucao e acendem o item 6.
  begin
    select c.* into v_coleta from privado.registro_acesso_coleta c where c.unica;
    if coalesce(v_coleta.ligada, false) then
      if coalesce(v_coleta.consumido_em, v_coleta.alterada_em) < v_agora - interval '15 minutes' then
        if privado.emitir_alerta('registro_acesso_parado', jsonb_build_object(
             'valor', round(extract(epoch from v_agora - coalesce(v_coleta.consumido_em, v_coleta.alterada_em)) / 60),
             'unidade', 'minutos')) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
      -- Pelo restart_lsn, que é o que retém o WAL (Lince AG 2, E7b).
      select round(pg_wal_lsn_diff(pg_current_wal_lsn(), s.restart_lsn) / 1048576.0, 1)
        into v_atraso_mb
        from pg_catalog.pg_replication_slots s
       where s.slot_name = privado.slot_registro_acesso();
      if v_atraso_mb is not null and v_atraso_mb > v_coleta.teto_wal_mb / 2.0 then
        if privado.emitir_alerta('registro_acesso_wal_atrasado', jsonb_build_object(
             'valor', v_atraso_mb, 'teto_mb', v_coleta.teto_wal_mb)) then
          v_alertas := v_alertas + 1;
        end if;
      end if;
    end if;
  exception
    when others then
      if privado.emitir_alerta('registro_acesso_monitor_indisponivel', 1) then
        v_alertas := v_alertas + 1;
      end if;
  end;

  -- 12. Nome e foto do login social (Política 1.8, 20/12/2026; migrações 20261220110000 e 20261220110500). Só
  --     contagens. Falha na própria conferência (o Auth mudou uma tabela, a função sumiu, a tabela está travada) também
  --     avisa e não derruba o resto.
  --
  --     A rodada é uma transação só: esperar por uma tabela do Auth travada (um `alter table` de atualização) seguraria
  --     os alertas dos itens acima. Por isso a leitura espera trava por no máximo 2 s, só aqui; o valor de quem chamou
  --     volta no fim (na falha, o próprio rollback do bloco o devolve). Limite deste cuidado: o `statement_timeout` do
  --     comando inteiro, se estourar, ainda derruba a rodada toda, porque o `when others` não pega o cancelamento.
  --     Os avisos saem fora do bloco, para uma falha na leitura não desfazer o que já foi medido.
  v_lock_timeout := current_setting('lock_timeout');
  begin
    perform set_config('lock_timeout', '2s', true);

    -- a) gatilho ausente ou desligado, em qualquer das três tabelas do Auth.
    select count(*) into v_gatilhos_ausentes
      from (values ('auth.users'), ('auth.identities'), ('auth.audit_log_entries')) t(tabela)
     where not exists (select 1 from pg_catalog.pg_trigger g
                        where g.tgrelid = to_regclass(t.tabela) and g.tgname = 'frila_sem_nome_nem_foto'
                          and g.tgenabled in ('O', 'A'));

    -- b) a rotina diária deixou entrada não terminada com mais de 2 dias. Entre o agendamento e a primeira rodada as
    --    antigas ainda estão lá: enquanto o job está ativo e nunca rodou, não é falha. O histórico do pg_cron é
    --    guardado por 7 dias, então um job diário que já rodou sempre tem registro.
    select count(*) into v_entradas_antigas
      from auth.flow_state f
     where f.created_at < v_agora - interval '2 days'
       and not exists (
         select 1 from cron.job j
          where j.jobname = 'apagar_entradas_nao_terminadas' and j.active
            and not exists (select 1 from cron.job_run_details d where d.jobid = j.jobid));

    -- c) ligação social ou conta que guarda o que os gatilhos teriam tirado. Por último: são as tabelas mais usadas,
    --    e o que foi medido acima sai mesmo se esta leitura falhar.
    select (select count(*) from auth.identities i
             where i.provider not in ('email', 'phone')
               and i.identity_data is distinct from privado.ligacao_sem_nome_nem_foto(i.identity_data))
         + (select count(*) from auth.users u
             where u.raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(u.raw_user_meta_data))
      into v_com_nome_ou_foto;

    perform set_config('lock_timeout', v_lock_timeout, true);
  exception
    when others then
      v_conferiu_nome_e_foto := false;
  end;

  if v_gatilhos_ausentes > 0 then
    if privado.emitir_alerta('nome_foto_gatilho_ausente', v_gatilhos_ausentes) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_com_nome_ou_foto > 0 then
    if privado.emitir_alerta('nome_foto_guardado', v_com_nome_ou_foto) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if v_entradas_antigas > 0 then
    if privado.emitir_alerta('entrada_nao_terminada_antiga', v_entradas_antigas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
  if not v_conferiu_nome_e_foto then
    if privado.emitir_alerta('nome_foto_monitor_indisponivel', 1) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma
  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.
  declare v_guarda_cegos int;
  begin
    select count(*) into v_guarda_cegos from public.ocorrencia o
     where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
       and floor(extract(epoch from (v_agora - o.criada_em)) / 86400) > 30
       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where floor(extract(epoch from (k.conferida_em - o.criada_em)) / 86400) > 30)
       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);
    if v_guarda_cegos > 0 and privado.emitir_alerta('caso_guarda_sem_conferencia', v_guarda_cegos) then
      v_alertas := v_alertas + 1;
    end if;
  exception when others then null;
  end;
  -- Conferência da guarda atrasada: só existe com caso aberto. Passam mais de 10 dias desde o mais recente entre a última
  -- conferência e o caso aberto mais antigo: um caso recém-chegado não herda o atraso de uma conferência velha. Só a contagem
  -- de dias (nunca qual caso).
  declare v_aberto_desde timestamptz; v_dias_sem numeric;
  begin
    select min(o.criada_em) into v_aberto_desde from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null;
    if v_aberto_desde is not null then
      -- greatest ignora nulo: nunca conferida, conta desde o caso.
      select extract(epoch from (v_agora - greatest(v_aberto_desde, max(c.conferida_em)))) / 86400 into v_dias_sem
        from privado.guarda_da_apuracao_conferencia c;
      if v_dias_sem > 10 and privado.emitir_alerta('conferencia_da_guarda_atrasada', round(v_dias_sem)) then
        v_alertas := v_alertas + 1;
      end if;
    end if;
  exception when others then null;
  end;
  return v_alertas;
end $function$;
