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
