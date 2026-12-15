-- A fila guarda apenas a referência opaca. O destinatário é resolvido no envio.
create table privado.aviso_identidade_social (
  usuario_id uuid not null references auth.users (id) on delete cascade,
  provedor text not null check (provedor in ('apple', 'google')),
  enfileirado_em timestamptz not null,
  enviado_em timestamptz,
  primary key (usuario_id, provedor)
);

alter table privado.aviso_identidade_social enable row level security;
revoke all on table privado.aviso_identidade_social from public, anon, authenticated, service_role;

create or replace function privado.concluir_login_social(
  p_usuario_id        uuid,
  p_session_id        uuid,
  p_provedor          text,
  p_id_token_hash     text default null
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora                timestamptz := privado.agora();
  v_tem_identidade       boolean;
  v_tem_outra_identidade boolean;
  v_token_gravado        text;
  v_lock_timeout         text;
begin
  if p_usuario_id is null or p_session_id is null or p_provedor not in ('apple', 'google') then
    return jsonb_build_object('ok', false, 'motivo', 'parametro_invalido');
  end if;

  if exists (
    select 1 from public.usuario u where u.id = p_usuario_id and u.estado = 'anonimizada'
  ) then
    return jsonb_build_object('ok', false, 'motivo', 'conta_anonimizada');
  end if;

  select exists (
    select 1
      from auth.identities ai
     where ai.user_id = p_usuario_id
       and ai.provider = p_provedor
  ) into v_tem_identidade;

  if not v_tem_identidade then
    return jsonb_build_object('ok', false, 'motivo', 'identidade_social_ausente');
  end if;

  -- Proteção atômica contra replay de id_token (nunca persiste token bruto; apenas hash de 64 hex).
  if p_id_token_hash is not null then
    if char_length(p_id_token_hash) <> 64 then
      return jsonb_build_object('ok', false, 'motivo', 'parametro_invalido');
    end if;

    insert into privado.tokens_sociais_consumidos (token_hash, provedor, usuario_id, consumido_em, expira_em)
    values (p_id_token_hash, p_provedor, p_usuario_id, v_agora, v_agora + interval '24 hours')
    on conflict (token_hash) do nothing
    returning token_hash into v_token_gravado;

    if v_token_gravado is null then
      return jsonb_build_object('ok', false, 'motivo', 'token_ja_usado');
    end if;
  end if;

  insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id)
  values (p_session_id, p_usuario_id, null)
  on conflict (session_id) do nothing;

  -- Aviso auxiliar: falha na gravação ou na fila reverte as duas operações juntas.
  -- Limita a espera por lock deste bloco e restaura a configuração da chamada.
  begin
    v_lock_timeout := current_setting('lock_timeout');
    if (select setting::int from pg_settings where name = 'lock_timeout') not between 1 and 100 then
      perform set_config('lock_timeout', '100ms', true);
    end if;

    select exists (
      select 1 from auth.identities ai
       where ai.user_id = p_usuario_id and ai.provider <> p_provedor
    ) into v_tem_outra_identidade;

    if v_tem_outra_identidade then
      insert into privado.aviso_identidade_social (usuario_id, provedor, enfileirado_em)
      values (p_usuario_id, p_provedor, v_agora)
      on conflict (usuario_id, provedor) do nothing;

      if found then
        if (select pgmq.send('email', jsonb_build_object(
          'tipo', 'identidade_social_vinculada',
          'usuario_id', p_usuario_id,
          'provedor', p_provedor
        ))) is null then
          raise exception 'aviso_identidade_social_sem_msg_id';
        end if;
      end if;
    else
      -- Primeira entrada social-only: registra a identidade como já conhecida sem enfileirar
      -- e-mail, evitando falso positivo se outro provedor for vinculado no futuro.
      insert into privado.aviso_identidade_social (usuario_id, provedor, enfileirado_em, enviado_em)
      values (p_usuario_id, p_provedor, v_agora, v_agora)
      on conflict (usuario_id, provedor) do nothing;
    end if;

    perform set_config('lock_timeout', v_lock_timeout, true);
  exception when others then
    null;
  end;

  return jsonb_build_object(
    'ok', true,
    'precisa_definir_senha', privado.usuario_precisa_definir_senha(p_usuario_id, p_session_id)
  );
end $$;

create function privado.dados_do_aviso_identidade_social(p_usuario_id uuid, p_provedor text)
returns text
language sql stable
security definer set search_path = ''
as $$
  select u.email::text
    from privado.aviso_identidade_social a
    join auth.users u on u.id = a.usuario_id
   where a.usuario_id = p_usuario_id
     and a.provedor = p_provedor
     and a.enviado_em is null
     and u.deleted_at is null
     and not exists (
       select 1 from public.usuario perfil
        where perfil.id = a.usuario_id and perfil.estado = 'anonimizada'
     );
$$;

create function privado.registrar_aviso_identidade_social_enviado(p_usuario_id uuid, p_provedor text)
returns void
language sql
security definer set search_path = ''
as $$
  update privado.aviso_identidade_social
     set enviado_em = privado.agora()
   where usuario_id = p_usuario_id and provedor = p_provedor and enviado_em is null;
$$;

revoke execute on function privado.dados_do_aviso_identidade_social(uuid, text) from public, anon, authenticated;
revoke execute on function privado.registrar_aviso_identidade_social_enviado(uuid, text) from public, anon, authenticated;
grant execute on function privado.dados_do_aviso_identidade_social(uuid, text) to service_role;
grant execute on function privado.registrar_aviso_identidade_social_enviado(uuid, text) to service_role;
