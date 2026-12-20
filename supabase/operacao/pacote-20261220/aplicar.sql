-- APLICAR o pacote de 20/12/2026 no real: uma transação só. Gerado por scripts/ensaio-pacote-20261220.sh --gerar;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa (sem escrever nada) se o banco não for o da `main`.
-- APAGA SEM VOLTA o nome e a foto já guardados nas ligações, nas contas e na auditoria do Auth.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261220110500);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261219234000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 261
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500')) <> 0 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261219234000, 261 versões, 0 do pacote)';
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

-- ═══ histórico ═══
insert into supabase_migrations.schema_migrations (version, name, statements) values
  ('20261220110000', 'login_social_sem_nome_nem_foto', array['aplicada pelo pacote de 20/12/2026']),
  ('20261220110500', 'apagar_entradas_nao_terminadas', array['aplicada pelo pacote de 20/12/2026']);

-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.
do $confere$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261220110500'
     or (select count(*) from supabase_migrations.schema_migrations) <> 263
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500')) <> 2 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261220110500, 263 versões, 2 do pacote)';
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
  if exists (select 1 from auth.identities where provider not in ('email', 'phone')
              and identity_data is distinct from privado.ligacao_sem_nome_nem_foto(identity_data))
     or exists (select 1 from auth.users
                 where raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(raw_user_meta_data))
     or exists (select 1 from auth.audit_log_entries where payload::jsonb ? 'actor_name') then
    raise exception 'recusado: sobrou nome ou foto depois da limpeza';
  end if;
end $confere$;
commit;
