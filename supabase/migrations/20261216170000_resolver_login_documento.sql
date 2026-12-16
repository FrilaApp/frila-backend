-- BE-3: resolução de candidatas de login por documento e limites de tentativa.
-- Entrada crua é estritamente normalizada e validada antes do HMAC; o documento
-- nunca é persistido nem devolvido pela função.

select set_config('lock_timeout', '2s', true);

-- R2 do Prumo: serializa coletas da mesma conta na linha do usuário, para que um
-- reenvio simultâneo do mesmo documento observe o HMAC já gravado e responda 200.
-- contrato: corpo-sem-mudanca-de-superficie public.informar_documento 0.2.124
create or replace function public.informar_documento(documento text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_linha public.usuario%rowtype;
  v_documento text;
  v_hmac bytea;
  v_atual bytea;
  v_inserida integer;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  select * into v_linha from public.usuario u where u.id = v_uid for update;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;
  if v_linha.estado = 'anonimizada' then perform public.erro(401, 'nao_autenticado'); end if;
  if v_linha.estado = 'suspensa' then perform public.erro(403, 'sem_permissao', 'conta_suspensa'); end if;
  if exists(select 1 from public.membro_estabelecimento m where m.usuario_id = v_uid and m.papel = 'operador') then
    perform public.erro(422, 'perfil_incompativel');
  end if;
  if documento is null or btrim(documento) = '' then perform public.erro(422, 'campo_obrigatorio', 'documento'); end if;
  v_documento := privado.normalizar_documento(informar_documento.documento);
  if not privado.documento_valido(v_documento)
     or (v_linha.perfil = 'profissional' and length(v_documento) <> 11) then
    perform public.erro(422, 'documento_invalido', 'documento');
  end if;
  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception when sqlstate 'P0002' then
    perform public.erro(503, 'indisponivel');
  end;

  select d.documento_hmac into v_atual from privado.identificador_documento d
   where d.usuario_id = v_uid and d.origem = 'conta' for update;
  if found then
    if v_atual = v_hmac then return public.conta_em_json(v_linha); end if;
    perform public.erro(409, 'documento_ja_informado');
  end if;

  begin
    insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
    values (v_uid, 'conta', v_linha.perfil, v_hmac, privado.documento_em_mascara(v_documento))
    on conflict (usuario_id) where origem = 'conta' do nothing;
    get diagnostics v_inserida = row_count;
  exception when unique_violation then
    perform public.erro(409, 'documento_ja_em_uso');
  end;

  if v_inserida = 0 then
    select d.documento_hmac into v_atual from privado.identificador_documento d
     where d.usuario_id = v_uid and d.origem = 'conta' for update;
    if found and v_atual = v_hmac then return public.conta_em_json(v_linha); end if;
    if found then perform public.erro(409, 'documento_ja_informado'); end if;
    perform public.erro(401, 'nao_autenticado');
  end if;

  return public.conta_em_json(v_linha);
end
$$;

revoke execute on function public.informar_documento(text) from public, anon;
grant execute on function public.informar_documento(text) to authenticated;

create function privado.resolver_login_por_documento(
  p_documento text,
  p_ip_hash text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_documento text;
  v_hmac bytea;
  v_hmac_hex text;
  v_documento_ip_ok boolean;
  v_candidatas jsonb;
begin
  if p_documento is null then
    return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end if;
  if p_ip_hash is null or p_ip_hash !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('status', 503, 'code', 'indisponivel');
  end if;

  v_documento := privado.normalizar_documento(p_documento);
  if not privado.documento_valido(v_documento) then
    return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end if;

  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception
    when sqlstate 'P0002' then
      return jsonb_build_object('status', 503, 'code', 'indisponivel');
    when sqlstate '22023' then
      return jsonb_build_object('status', 422, 'code', 'documento_invalido', 'details', 'identificador');
  end;
  v_hmac_hex := encode(v_hmac, 'hex');

  -- O bucket de documento/IP vem antes do global. Se já excedeu, não debita o
  -- global. As chaves guardam somente HMAC/hash, nunca o documento em claro.
  v_documento_ip_ok := privado.consumir_rate_limit_auth(
    'auth:senha:documento-ip:' || v_hmac_hex || ':' || p_ip_hash, 10, 600);
  if not v_documento_ip_ok then
    return jsonb_build_object('status', 429, 'code', 'limite_excedido');
  end if;

  if not privado.consumir_rate_limit_auth(
    'auth:senha:documento-global:' || v_hmac_hex, 100, 3600) then
    return jsonb_build_object('status', 429, 'code', 'limite_excedido');
  end if;

  -- Uma única consulta de resolução para documento existente, inexistente e rate limit.
  -- A união das origens deduplica a pessoa que tem documento pessoal e também o da casa.
  with usuarios_candidatos as (
    select distinct d.usuario_id
      from privado.identificador_documento d
      join public.usuario u on u.id = d.usuario_id
     where d.documento_hmac = v_hmac
       and u.estado <> 'anonimizada'
       and (
         d.origem = 'conta'
         or (
           d.origem = 'estabelecimento'
           and exists (
             select 1 from public.membro_estabelecimento m
              where m.usuario_id = d.usuario_id
                and m.estabelecimento_id = d.estabelecimento_id
           )
         )
       )
  ), ordenadas as (
    select u.id as usuario_id, u.criado_em, au.email::text as email
      from usuarios_candidatos c
      join public.usuario u on u.id = c.usuario_id
      join auth.users au on au.id = u.id
     where u.estado <> 'anonimizada' and au.email is not null
     order by u.criado_em asc, u.id asc
     limit 5
  )
  select coalesce(
    jsonb_agg(jsonb_build_object('usuario_id', usuario_id, 'email', email)
              order by criado_em asc, usuario_id asc),
    '[]'::jsonb
  )
    into v_candidatas
    from ordenadas;

  return jsonb_build_object('status', 200, 'candidatas', v_candidatas);
end
$$;

comment on function privado.resolver_login_por_documento(text, text) is
  'Resolve até cinco contas por CPF/CNPJ validado e HMAC, deduplicadas por usuário e ordenadas por criação/id. Depois do bucket IP compartilhado (20/600s, consumido pela Edge Function), consome limite por documento/IP (10/600s) e só então o global (100/3600s); limite anterior bloqueado não consome o global. O limite próprio por conta (10/600s) é consumido pela Edge Function após resolução. Retorna e-mails somente ao service_role; nunca persiste nem ecoa o documento.';
revoke all on function privado.resolver_login_por_documento(text, text) from public, anon, authenticated;
grant execute on function privado.resolver_login_por_documento(text, text) to service_role;
