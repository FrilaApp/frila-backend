-- APLICAR o pacote de 20/12/2026 no real: uma transação só. Gerado por scripts/ensaio-pacote-20261220.sh --gerar;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa (sem escrever nada) se o banco não for o da `main`.
-- APAGA SEM VOLTA o nome e a foto já guardados nas ligações, nas contas e na auditoria do Auth.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261220120000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
-- As três tabelas do Auth de uma vez, sem nunca esperar segurando parte delas: se uma estiver ocupada, solta todas e
-- tenta de novo, por até 5 s. Assim o pacote não entra em impasse com uma entrada em curso.
do $trava$
begin
  for tentativa in 1..50 loop
    begin
      lock table auth.users, auth.identities, auth.audit_log_entries in exclusive mode nowait;
      return;
    exception when lock_not_available then
      perform pg_sleep(0.1);
    end;
  end loop;
  raise exception 'recusado: o Auth não liberou as tabelas em 5 segundos; nada foi gravado, rode de novo';
end $trava$;
do $guarda$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261219234000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 261
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500','20261220120000')) <> 0 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261219234000, 261 versões, 0 do pacote)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.verificar_saude()')) is distinct from '18d8080a64255fc84616ae9a18a487a4' then
    raise exception 'recusado: o corpo de privado.verificar_saude() não é o esperado';
  end if;
  if to_regprocedure('privado.ligacao_sem_nome_nem_foto(jsonb)') is not null then
    raise exception 'recusado: privado.ligacao_sem_nome_nem_foto(jsonb) já existe';
  end if;
  if to_regprocedure('privado.metadados_sem_nome_nem_foto(jsonb)') is not null then
    raise exception 'recusado: privado.metadados_sem_nome_nem_foto(jsonb) já existe';
  end if;
  if to_regprocedure('privado.gatilho_ligacao_sem_nome_nem_foto()') is not null then
    raise exception 'recusado: privado.gatilho_ligacao_sem_nome_nem_foto() já existe';
  end if;
  if to_regprocedure('privado.gatilho_conta_sem_nome_nem_foto()') is not null then
    raise exception 'recusado: privado.gatilho_conta_sem_nome_nem_foto() já existe';
  end if;
  if to_regprocedure('privado.gatilho_auditoria_sem_nome()') is not null then
    raise exception 'recusado: privado.gatilho_auditoria_sem_nome() já existe';
  end if;
  if to_regprocedure('privado.apagar_entradas_nao_terminadas(integer)') is not null then
    raise exception 'recusado: privado.apagar_entradas_nao_terminadas(integer) já existe';
  end if;
  if exists (select 1 from pg_trigger where tgname = 'frila_sem_nome_nem_foto') then
    raise exception 'recusado: o gatilho frila_sem_nome_nem_foto já existe';
  end if;
end $guarda$;

-- ═══ json de auditoria que não vira jsonb (\u0000, meio par de surrogate, número fora de escala) ═══
do $ilegiveis$
declare
  r record;
  v jsonb;
  consertadas integer := 0;
  trocadas    integer := 0;
begin
  for r in select a.ctid as onde, a.payload::text as texto from auth.audit_log_entries a where a.payload is not null loop
    begin
      v := r.texto::jsonb;
      -- Uma string solta "actor_name" passa na conversão, mas não dá para tirar chave dela.
      if not (jsonb_typeof(v) = 'string' and v ? 'actor_name') then continue; end if;
      v := null;
    exception when others then
      begin
        v := regexp_replace(r.texto, '\\u(0000|[dD][89a-fA-F][0-9a-fA-F]{2})', '\\ufffd', 'g')::jsonb;
        if jsonb_typeof(v) = 'string' and v ? 'actor_name' then v := null; end if;
      exception when others then
        v := null;
      end;
    end;
    if v is null then trocadas := trocadas + 1; else consertadas := consertadas + 1; end if;
    update auth.audit_log_entries set payload = coalesce(v, '{"frila_ilegivel": true}'::jsonb)::json where ctid = r.onde;
  end loop;
  raise notice 'auditoria ilegível: % linha(s) consertada(s), % trocada(s) por uma marca', consertadas, trocadas;
end $ilegiveis$;

-- ═══ supabase/migrations/20261220110000_login_social_sem_nome_nem_foto.sql (byte a byte) ═══
-- O nome e o endereço da foto que a Apple ou o Google mandam não ficam guardados (condição 1 do Jurídico para a
-- Política 1.8, 20/12/2026).
--
-- O GoTrue grava esses campos a cada entrada em auth.identities.identity_data e em auth.users.raw_user_meta_data, e
-- copia o nome para auth.audit_log_entries.payload (`actor_name`). A limpeza é feita na própria gravação, por gatilho
-- BEFORE: vale para a `autenticar-social` e para a porta direta do Auth, e o valor não chega à tabela.
--
--   · auth.identities: nas ligações que não são de e-mail nem de telefone, fica só a lista permitida (identificador,
--     emissor, e-mail, confirmação e, na Apple, se o e-mail é oculto). Campo novo do provedor já nasce de fora;
--   · auth.users: saem as chaves de nome e de foto, e `custom_claims` fica só com `is_private_email`. O resto dos
--     metadados não muda, e a entrada por senha não muda;
--   · auth.audit_log_entries: sai `actor_name`.
--
-- Entrar nunca depende da limpeza: cada gatilho prende o próprio erro, grava a linha como veio e deixa um aviso no log
-- do Postgres (tabela e sqlstate, sem dado). Os gatilhos não citam coluna na definição (nem `update of`, nem `when`),
-- então uma migração do Auth que renomeie ou troque a coluna não é barrada por eles: passa, e a limpeza avisa no log.
--
-- O `postgres` não é dono dessas tabelas: tem o privilégio TRIGGER nelas, e a remoção é liberada pela plataforma
-- (`supautils.drop_trigger_grants`). Por isso não há `comment on trigger`, que exige ser dono.
--
-- A limpeza do que já existe, no fim do arquivo, apaga sem volta.
-- Volta do código: drop trigger dos três gatilhos `frila_sem_nome_nem_foto` e drop das cinco funções.

select set_config('lock_timeout', '2s', true);

create function privado.ligacao_sem_nome_nem_foto(p_dados jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select case
    when jsonb_typeof(p_dados) is distinct from 'object' then p_dados
    else coalesce((select jsonb_object_agg(e.key, e.value)
                     from jsonb_each(p_dados) e
                    where e.key in ('sub', 'iss', 'provider_id', 'email', 'email_verified', 'phone_verified')),
                  '{}'::jsonb)
         || case when p_dados #> '{custom_claims,is_private_email}' is null then '{}'::jsonb
                 else jsonb_build_object('custom_claims',
                        jsonb_build_object('is_private_email', p_dados #> '{custom_claims,is_private_email}'))
            end
  end
$$;

create function privado.metadados_sem_nome_nem_foto(p_dados jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select case
    when jsonb_typeof(p_dados) is distinct from 'object' then p_dados
    else (p_dados - array[
            'name', 'full_name', 'given_name', 'family_name', 'middle_name', 'first_name', 'last_name', 'nickname',
            'preferred_username', 'user_name', 'username', 'display_name', 'slug', 'profile', 'website',
            'picture', 'avatar_url', 'avatar', 'photo', 'photo_url', 'custom_claims'])
         || case when p_dados #> '{custom_claims,is_private_email}' is null then '{}'::jsonb
                 else jsonb_build_object('custom_claims',
                        jsonb_build_object('is_private_email', p_dados #> '{custom_claims,is_private_email}'))
            end
  end
$$;

create function privado.gatilho_ligacao_sem_nome_nem_foto() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.provider not in ('email', 'phone') then
      new.identity_data := privado.ligacao_sem_nome_nem_foto(new.identity_data);
    end if;
  exception when others then
    raise warning 'nome_e_foto_nao_removidos tabela=auth.identities sqlstate=%', sqlstate;
  end;
  return new;
end $$;

create function privado.gatilho_conta_sem_nome_nem_foto() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    new.raw_user_meta_data := privado.metadados_sem_nome_nem_foto(new.raw_user_meta_data);
  exception when others then
    raise warning 'nome_e_foto_nao_removidos tabela=auth.users sqlstate=%', sqlstate;
  end;
  return new;
end $$;

create function privado.gatilho_auditoria_sem_nome() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.payload::jsonb ? 'actor_name' then
      new.payload := (new.payload::jsonb - 'actor_name')::json;
    end if;
  exception when others then
    raise warning 'nome_e_foto_nao_removidos tabela=auth.audit_log_entries sqlstate=%', sqlstate;
  end;
  return new;
end $$;

comment on function privado.ligacao_sem_nome_nem_foto(jsonb) is
  'identity_data de uma ligação social só com o que a Política promete guardar: sub, iss, provider_id, email, email_verified, phone_verified e custom_claims.is_private_email.';
comment on function privado.metadados_sem_nome_nem_foto(jsonb) is
  'raw_user_meta_data sem as chaves de nome e de foto; custom_claims fica só com is_private_email.';
comment on function privado.gatilho_ligacao_sem_nome_nem_foto() is
  'BEFORE INSERT OR UPDATE em auth.identities (LGPD, Política 1.8). Erro na limpeza não impede a entrada: grava como veio e avisa no log.';
comment on function privado.gatilho_conta_sem_nome_nem_foto() is
  'BEFORE INSERT OR UPDATE em auth.users (LGPD, Política 1.8). Erro na limpeza não impede a entrada: grava como veio e avisa no log.';
comment on function privado.gatilho_auditoria_sem_nome() is
  'BEFORE INSERT OR UPDATE em auth.audit_log_entries: o GoTrue copia o nome para payload.actor_name. Erro na limpeza não impede a entrada.';

revoke all on function privado.ligacao_sem_nome_nem_foto(jsonb) from public, anon, authenticated;
revoke all on function privado.metadados_sem_nome_nem_foto(jsonb) from public, anon, authenticated;
revoke all on function privado.gatilho_ligacao_sem_nome_nem_foto() from public, anon, authenticated;
revoke all on function privado.gatilho_conta_sem_nome_nem_foto() from public, anon, authenticated;
revoke all on function privado.gatilho_auditoria_sem_nome() from public, anon, authenticated;

create trigger frila_sem_nome_nem_foto before insert or update on auth.identities
  for each row execute function privado.gatilho_ligacao_sem_nome_nem_foto();
create trigger frila_sem_nome_nem_foto before insert or update on auth.users
  for each row execute function privado.gatilho_conta_sem_nome_nem_foto();
create trigger frila_sem_nome_nem_foto before insert or update on auth.audit_log_entries
  for each row execute function privado.gatilho_auditoria_sem_nome();

-- ── O que já existe ──────────────────────────────────────────────────────────
-- Só as linhas que têm o que tirar; updated_at não muda.
update auth.identities
   set identity_data = privado.ligacao_sem_nome_nem_foto(identity_data)
 where provider not in ('email', 'phone')
   and identity_data is distinct from privado.ligacao_sem_nome_nem_foto(identity_data);

update auth.users
   set raw_user_meta_data = privado.metadados_sem_nome_nem_foto(raw_user_meta_data)
 where raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(raw_user_meta_data);

update auth.audit_log_entries
   set payload = (payload::jsonb - 'actor_name')::json
 where payload::jsonb ? 'actor_name';

-- ═══ supabase/migrations/20261220110500_apagar_entradas_nao_terminadas.sql (byte a byte) ═══
-- Entrada começada e não terminada sai depois de completar 1 dia, na rotina diária seguinte (condição 2 do Jurídico
-- para a Política 1.8, 20/12/2026).
--
-- A linha mora em auth.flow_state e pode guardar a chave de acesso do provedor. O GoTrue a apaga quando a entrada
-- termina e não limpa as abandonadas. Ela vale 5 minutos (no link mágico, 5 minutos depois do clique, e o link vence
-- junto com o código do e-mail), então com 1 dia nenhum fluxo a usa: entrada social, confirmação de e-mail, troca de
-- e-mail, recuperação de senha, link mágico e SAML. A entrada por código de 6 dígitos nem passa por ela. A única
-- chave que aponta para a tabela é auth.saml_relay_states (on delete cascade), também de minutos.
--
-- Um lote por rodada, sem esperar linha travada pelo Auth (skip locked). Falha aparece em cron.job_run_details, e a
-- privado.verificar_saude avisa a equipe.
--
-- A limpeza apaga sem volta. Volta do código: cron.unschedule('apagar_entradas_nao_terminadas') e drop da função.

select set_config('lock_timeout', '2s', true);

create function privado.apagar_entradas_nao_terminadas(p_limite integer default 10000)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_corte     timestamptz := privado.agora() - interval '1 day';
  v_lim       integer := least(greatest(coalesce(p_limite, 10000), 1), 50000);
  v_apagadas  integer;
  v_restantes integer;
begin
  with alvo as (
    select f.id
      from auth.flow_state f
     where f.created_at <= v_corte
     order by f.created_at
     limit v_lim
       for update skip locked
  )
  delete from auth.flow_state f using alvo a where f.id = a.id;
  get diagnostics v_apagadas = row_count;

  select count(*)::integer into v_restantes from auth.flow_state f where f.created_at <= v_corte;

  -- Só contagens: o pg_cron guarda "1 row", então o registro da rodada é esta linha no log do Postgres.
  raise log 'apagar_entradas_nao_terminadas: entradas_apagadas=% entradas_vencidas_restantes=%', v_apagadas, v_restantes;

  return jsonb_build_object('entradas_apagadas', v_apagadas, 'entradas_vencidas_restantes', v_restantes);
end $$;

comment on function privado.apagar_entradas_nao_terminadas(integer) is
  'Retenção (LGPD, Política 1.8): apaga de auth.flow_state a entrada não terminada depois de completar 1 dia. Lote de 10000 (teto 50000), diária no pg_cron. Devolve e registra no log só contagens.';
revoke all on function privado.apagar_entradas_nao_terminadas(integer) from public, anon, authenticated;
grant execute on function privado.apagar_entradas_nao_terminadas(integer) to service_role;

-- Diária às 05:38 UTC (02:38 de Brasília), fora dos horários que já existem.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('apagar_entradas_nao_terminadas')
      where exists (select 1 from cron.job where jobname = 'apagar_entradas_nao_terminadas');
    perform cron.schedule(
      'apagar_entradas_nao_terminadas',
      '38 5 * * *',
      'select privado.apagar_entradas_nao_terminadas()'
    );
  end if;
end $$;

-- ═══ supabase/migrations/20261220120000_alerta_protecao_nome_e_foto.sql (byte a byte) ═══
-- A privado.verificar_saude avisa a equipe quando a proteção de nome e foto do login social deixa de valer (revisão
-- independente do #739, 20/12/2026). Os gatilhos das migrações 20261220110000 prendem o próprio erro para não barrar
-- a entrada: sem este aviso, uma atualização do Auth faria o nome voltar a ser guardado sem ninguém ver.
--
-- privado.verificar_saude(): cópia exata de 20261125120000, mais o item 12 (e a menção dele no comentário). Os avisos
-- levam só contagem.
--
-- Volta: aplicar de novo a definição de 20261125120000.

select set_config('lock_timeout', '2s', true);

create or replace function privado.verificar_saude()
returns int
language plpgsql
security definer
set search_path = ''
as $$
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
   where criada_em > v_agora - interval '15 minutes';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

  -- 7. Denúncias abertas além do prazo do tipo (Diretriz 1.2 da App Store, Item 21; regra do Cauê, 24/11/2026):
  --    a regra mora em privado.denuncia_prazo_ate (a mesma que a fila de plantão, privado.moderacao_pendente,
  --    e o console consultar-ocorrencias.sql usam): motivo 'outro' sem foto vence depois de 5 dias úteis; todo o
  --    resto (foto, risco_seguranca, assedio, discriminacao e motivo irreconhecível, falha fechada) vence em 24 h.
  select count(*) into v_moderacoes_vencidas
    from public.ocorrencia
   where tipo = 'denuncia'
     and resolvido_em is null
     and v_agora > privado.denuncia_prazo_ate(motivo, midia_id, criada_em);
  if v_moderacoes_vencidas > 0 then
    if privado.emitir_alerta('moderacao_vencida', v_moderacoes_vencidas) then
      v_alertas := v_alertas + 1;
    end if;
  end if;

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

  return v_alertas;
end $$;

comment on function privado.verificar_saude() is
  'Varre filas pgmq, falhas de cron, notificações com erro (incluindo NOT_FOUND do FCM), despachos retidos, falhas de execução, denúncias sem moderação fora do prazo do tipo (24 h; 5 dias úteis para o motivo outro sem foto) (Diretriz 1.2), contestações vencidas (RN13), falhas assíncronas do pg_net, tentativas recusadas de demonstração (Item 19) e o registro de acessos (autoproteção do slot lógico no começo; consumidor parado há mais de 15 min; atraso do slot acima da metade do teto) e a proteção de nome e foto do login social (gatilho ausente, nome ou foto guardados, entrada não terminada com mais de 2 dias). Emite alertas à equipe por e-mail com limite de 1/hora por tipo.';

revoke execute on function privado.verificar_saude() from public, anon, authenticated;
grant  execute on function privado.verificar_saude() to service_role;

-- ═══ histórico ═══
insert into supabase_migrations.schema_migrations (version, name, statements) values
  ('20261220110000', 'login_social_sem_nome_nem_foto', array['aplicada pelo pacote de 20/12/2026']),
  ('20261220110500', 'apagar_entradas_nao_terminadas', array['aplicada pelo pacote de 20/12/2026']),
  ('20261220120000', 'alerta_protecao_nome_e_foto', array['aplicada pelo pacote de 20/12/2026']);

-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.
do $confere$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261220120000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 264
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500','20261220120000')) <> 3 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261220120000, 264 versões, 3 do pacote)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.ligacao_sem_nome_nem_foto(jsonb)')) is distinct from '7d2e9bb66e57a820f010f775b624ecb9' then
    raise exception 'recusado: o corpo de privado.ligacao_sem_nome_nem_foto(jsonb) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.metadados_sem_nome_nem_foto(jsonb)')) is distinct from '78a74fae4fddb32d5a80dc9811ab9b1d' then
    raise exception 'recusado: o corpo de privado.metadados_sem_nome_nem_foto(jsonb) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_ligacao_sem_nome_nem_foto()')) is distinct from 'a86d24cf27f3cb27f6a510e106355e4a' then
    raise exception 'recusado: o corpo de privado.gatilho_ligacao_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_conta_sem_nome_nem_foto()')) is distinct from '4ab62354600c52d38266f65687e0a0c7' then
    raise exception 'recusado: o corpo de privado.gatilho_conta_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_auditoria_sem_nome()')) is distinct from '696ca5ef76157095131185839838b7a7' then
    raise exception 'recusado: o corpo de privado.gatilho_auditoria_sem_nome() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.apagar_entradas_nao_terminadas(integer)')) is distinct from '53535527ed67b0df7ef3027cfbdd1edd' then
    raise exception 'recusado: o corpo de privado.apagar_entradas_nao_terminadas(integer) não é o esperado';
  end if;
  if (select count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto' and tgenabled = 'O') <> 3 then
    raise exception 'recusado: os três gatilhos não estão ligados';
  end if;
  if (select count(*) from cron.job where jobname = 'apagar_entradas_nao_terminadas' and active) <> 1 then
    raise exception 'recusado: o job da limpeza não está agendado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.verificar_saude()')) is distinct from '6b0eb4598bd09374f21f976025de12f8' then
    raise exception 'recusado: o corpo de privado.verificar_saude() não é o esperado';
  end if;
  if exists (select 1 from auth.identities where provider not in ('email', 'phone')
              and identity_data is distinct from privado.ligacao_sem_nome_nem_foto(identity_data))
     or exists (select 1 from auth.users
                 where raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(raw_user_meta_data))
     or exists (select 1 from auth.audit_log_entries where payload::jsonb ? 'actor_name') then
    raise exception 'recusado: sobrou nome ou foto depois da limpeza';
  end if;
end $confere$;
commit;
