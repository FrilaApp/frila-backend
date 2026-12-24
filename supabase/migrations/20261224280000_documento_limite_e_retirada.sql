-- Documento da conta (CPF ou CNPJ): limite de tentativas ao informar e operações do suporte.
--
-- 1. informar_documento e criar_conta com documento passam a contar as tentativas: 5 por hora por conta e 20 por hora por
--    endereço de rede. Acima disso, 429 limite_excedido. Repetir o documento que a conta já tem não conta.
-- 2. A recusa documento_ja_em_uso passa a responder por response.status, sem exceção, para a contagem não ser desfeita
--    junto (o mesmo motivo de validar_codigo_checkin, 20261111201000). O app recebe o mesmo status e o mesmo corpo.
-- 3. O suporte passa a poder retirar o documento de uma conta, a pedido da pessoa, para corrigir ou por contestação. A
--    pessoa continua entrando com o e-mail e pode informar o documento de novo.
--
-- Nada é apagado por esta migração, e nenhum recurso é ligado.

select set_config('lock_timeout', '2s', true);

create function privado.recusar_sem_desfazer(p_status integer, p_codigo text)
returns jsonb language plpgsql set search_path = '' as $$
begin
  perform set_config('response.status', p_status::text, true);
  return jsonb_build_object('code', p_codigo, 'message', p_codigo, 'details', null, 'hint', null);
end $$;
comment on function privado.recusar_sem_desfazer(integer, text) is
  'Recusa com o envelope de public.erro, por response.status e sem exceção: o que a operação gravou antes dela fica.';
revoke all on function privado.recusar_sem_desfazer(integer, text) from public, anon, authenticated;
grant execute on function privado.recusar_sem_desfazer(integer, text) to service_role;

create function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos text := nullif(current_setting('request.headers', true), '');
  v_ip         text;
begin
  -- O mesmo endereço do registro de acessos: o da borda ou, na web, o assinado pelo servidor dela.
  if v_cabecalhos is not null then
    v_ip := case when strpos(v_cabecalhos, 'x-frila-ip-') > 0
                 then (select a.p_ip from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a)
                 else v_cabecalhos::json ->> 'cf-connecting-ip' end;
  end if;
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  return v_ip is not null
     and not privado.consumir_rate_limit_auth(
           'documento:ip:' || encode(sha256(convert_to(v_ip, 'UTF8')), 'hex'), 20, 3600);
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 20 por hora por endereço de rede. Guarda só o id da conta e o endereço embaralhado, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

-- contrato: corpo-sem-mudanca-de-superficie public.informar_documento 0.2.134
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

  if privado.limite_de_documento_excedido(v_uid) then perform public.erro(429, 'limite_excedido'); end if;

  begin
    insert into privado.identificador_documento(usuario_id, origem, perfil, documento_hmac, documento_mascarado)
    values (v_uid, 'conta', v_linha.perfil, v_hmac, privado.documento_em_mascara(v_documento))
    on conflict (usuario_id) where origem = 'conta' do nothing;
    get diagnostics v_inserida = row_count;
  exception when unique_violation then
    return privado.recusar_sem_desfazer(409, 'documento_ja_em_uso');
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

-- criar_conta: a troca é feita sobre a definição em vigor, porque outra migração (20261224190000) também mexe num trecho dela.
-- Para se o trecho não estiver lá exatamente uma vez.
do $troca$
declare
  v_funcao constant regprocedure := 'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)'::regprocedure;
  v_trecho constant text := E'  begin\n    insert into public.usuario (';
  v_novo   constant text := $novo$  if v_hmac is not null then
    if privado.limite_de_documento_excedido(v_uid) then perform public.erro(429, 'limite_excedido'); end if;
    if exists (select 1 from privado.identificador_documento d
                where d.documento_hmac = v_hmac and d.perfil = criar_conta.perfil and d.origem = 'conta') then
      return privado.recusar_sem_desfazer(409, 'documento_ja_em_uso');
    end if;
  end if;
$novo$;
  v_antes  text := pg_get_functiondef(v_funcao);
begin
  if (length(v_antes) - length(replace(v_antes, v_trecho, ''))) <> length(v_trecho) then
    raise exception 'public.criar_conta: confira onde entra o limite do documento';
  end if;
  execute replace(v_antes, v_trecho, v_novo || v_trecho);
end $troca$;

-- ── Operações do suporte (supabase/operacao/documento-da-conta.md) ───────────

create function privado.conta_do_documento(p_documento text, p_perfil public.perfil_conta)
returns uuid language plpgsql stable security definer set search_path = '' as $$
declare
  v_documento text := privado.normalizar_documento(p_documento);
begin
  if not coalesce(privado.documento_valido(v_documento), false) then
    raise exception 'documento_invalido' using errcode = '22023';
  end if;
  return (select d.usuario_id from privado.identificador_documento d
           where d.documento_hmac = privado.documento_hmac(v_documento) and d.perfil = p_perfil and d.origem = 'conta');
end $$;
comment on function privado.conta_do_documento(text, public.perfil_conta) is
  'Suporte: a conta desse tipo que informou o documento, ou nulo. Só para documento contestado. Não devolve nem grava o número.';
revoke all on function privado.conta_do_documento(text, public.perfil_conta) from public, anon, authenticated;
grant execute on function privado.conta_do_documento(text, public.perfil_conta) to service_role;

create function privado.retirar_documento_da_conta(p_usuario uuid, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if p_motivo is null or p_motivo not in ('pedido_do_titular', 'correcao', 'contestado') then
    raise exception 'motivo_invalido: use pedido_do_titular, correcao ou contestado' using errcode = '22023';
  end if;
  if p_operador is null or p_operador = p_usuario
     or not exists (select 1 from public.usuario u where u.id = p_operador and u.estado = 'ativa') then
    raise exception 'operador_invalido: diga a conta ativa de quem executa, que não pode ser a própria conta atendida' using errcode = '22023';
  end if;

  -- A mesma trava de informar_documento.
  perform 1 from public.usuario u where u.id = p_usuario for update;
  if not found then raise exception 'conta_inexistente' using errcode = 'P0002'; end if;

  delete from privado.identificador_documento where usuario_id = p_usuario and origem = 'conta';
  if not found then raise exception 'conta_sem_documento' using errcode = 'P0002'; end if;

  return jsonb_build_object('conta', p_usuario, 'motivo', p_motivo, 'operador', p_operador, 'retirado_em', privado.agora());
end $$;
comment on function privado.retirar_documento_da_conta(uuid, text, uuid) is
  'Suporte: tira o código e a máscara do documento da conta (motivo pedido_do_titular, correcao ou contestado). A pessoa segue entrando com o e-mail e pode informar de novo. Não toca o documento da casa. Devolve o registro para guardar no atendimento, sem o número.';
revoke all on function privado.retirar_documento_da_conta(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.retirar_documento_da_conta(uuid, text, uuid) to service_role;
