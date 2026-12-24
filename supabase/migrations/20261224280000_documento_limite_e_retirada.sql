-- Documento da conta (CPF ou CNPJ): limite de tentativas ao informar e operações do suporte.
--
-- 1. informar_documento e criar_conta com documento passam a contar as tentativas: 5 por hora por conta e 200 por hora por
--    rede. Acima disso, 429 limite_excedido. Repetir o documento que a conta já tem não conta.
-- 2. A recusa documento_ja_em_uso passa a responder por response.status, sem exceção, para a contagem não ser desfeita
--    junto (o mesmo motivo de validar_codigo_checkin, 20261111201000). O app recebe o mesmo status e o mesmo corpo. Em
--    criar_conta, o documento só é comparado depois de a conta poder ser gravada.
-- 3. O suporte passa a poder retirar o documento de uma conta, a pedido da pessoa, para corrigir ou por contestação. A
--    pessoa continua entrando com o e-mail e pode informar o documento de novo.
--
-- Por que 200 por rede: uma equipe inteira pode informar o documento na mesma rede, no mesmo dia. A escala de evento vai a
-- 100 posições, e 200 dá duas tentativas a cada pessoa. Quem passar disso recebe o 429, continua entrando com o e-mail e
-- pode se cadastrar sem documento; na hora seguinte, informa.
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

create function privado.exigir_resposta_inteira()
returns void language plpgsql set search_path = '' as $$
begin
  if (strpos(current_query(), 'pgrst_') > 0 and current_query() ~* '\mwhere\M')
     or coalesce(current_setting('request.path', true), '') !~ '^((/rest/v1)?/rpc/(informar_documento|criar_conta))?$' then
    perform public.erro(422, 'campo_invalido', 'filtro');
  end if;
end $$;
comment on function privado.exigir_resposta_inteira() is
  'A operação responde sempre inteira e só pela sua rota. Fora da API (sem rota), vale igual.';
revoke all on function privado.exigir_resposta_inteira() from public, anon, authenticated;
grant execute on function privado.exigir_resposta_inteira() to service_role;

create function privado.rede_da_requisicao(p_uid uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  v_cabecalhos text := nullif(current_setting('request.headers', true), '');
  v_ip         text;
  v_motivo     text;
  v_inet       inet;
begin
  if v_cabecalhos is null then return null; end if;
  if strpos(v_cabecalhos, 'x-frila-ip-') > 0 then
    -- Pela web, só vale o endereço assinado. Sem assinatura válida, o endereço é o do servidor da web, de todo mundo.
    select a.p_ip, a.p_motivo into v_ip, v_motivo from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
    if v_motivo is not null then return null; end if;
  else
    v_ip := v_cabecalhos::json ->> 'cf-connecting-ip';
  end if;
  if v_ip is null or not pg_input_is_valid(v_ip, 'inet') then return null; end if;
  v_inet := v_ip::inet;
  if family(v_inet) = 6 then
    if v_inet << '::ffff:0.0.0.0/96'::inet then
      return host('0.0.0.0'::inet + (v_inet - '::ffff:0.0.0.0'::inet));
    end if;
    return network(set_masklen(v_inet, 64))::text;  -- a mesma casa ou aparelho troca de endereço dentro do /64
  end if;
  return host(v_inet);
end $$;
comment on function privado.rede_da_requisicao(uuid) is
  'A rede de quem chama: o IPv4, ou o /64 do IPv6. Na web, só o endereço assinado pelo servidor dela. Nulo quando não dá para saber.';
revoke all on function privado.rede_da_requisicao(uuid) from public, anon, authenticated;
grant execute on function privado.rede_da_requisicao(uuid) to service_role;

create function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_rede text := privado.rede_da_requisicao(p_uid);
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  return v_rede is not null
     and not privado.consumir_rate_limit_auth(
           'documento:rede:' || encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 200, 3600);
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede. Sem rede conhecida, conta só por conta. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

-- contrato: corpo-sem-mudanca-de-superficie public.informar_documento 0.2.138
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
  perform privado.exigir_resposta_inteira();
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
-- Para se algum trecho não estiver lá exatamente uma vez. A conta e o documento passam a ser gravados num bloco só: com o
-- documento já em uso, a conta sai junto e a contagem fica.
do $troca$
declare
  v_funcao constant regprocedure := 'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)'::regprocedure;
  v_def text := pg_get_functiondef(v_funcao);
  v_par text[];
begin
  foreach v_par slice 1 in array array[
    [E'  begin\n    insert into public.usuario (',
     $novo$  if v_hmac is not null then
    perform privado.exigir_resposta_inteira();
    if privado.limite_de_documento_excedido(v_uid) then perform public.erro(429, 'limite_excedido'); end if;
  end if;
  begin
  begin
    insert into public.usuario ($novo$],
    [E'      perform public.erro(409, ''documento_ja_em_uso'');\n    end;\n  end if;\n',
     $novo$      raise exception using errcode = 'FRDUP', message = 'documento_ja_em_uso';
    end;
  end if;
  exception when sqlstate 'FRDUP' then
    return privado.recusar_sem_desfazer(409, 'documento_ja_em_uso');
  end;
$novo$]]
  loop
    if (length(v_def) - length(replace(v_def, v_par[1], ''))) <> length(v_par[1]) then
      raise exception 'public.criar_conta mudou: não achei uma vez só %', v_par[1];
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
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
declare
  v_agora constant timestamptz := privado.agora();
  v_hmac  bytea;
  v_casa  boolean;
  v_audit uuid;
begin
  if p_usuario is null then perform public.erro(422, 'campo_obrigatorio', 'usuario_id'); end if;
  if p_motivo is null or p_motivo not in ('pedido_do_titular', 'correcao', 'contestado') then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  perform privado.operacao_exigir_operador(p_operador, p_usuario);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;

  -- A mesma trava de informar_documento.
  perform 1 from public.usuario u where u.id = p_usuario for update;
  if not found then perform public.erro(404, 'nao_encontrado', 'usuario_id'); end if;

  delete from privado.identificador_documento where usuario_id = p_usuario and origem = 'conta' returning documento_hmac into v_hmac;
  if v_hmac is null then perform public.erro(404, 'nao_encontrado', 'documento'); end if;
  v_casa := exists (select 1 from privado.identificador_documento d
                     where d.usuario_id = p_usuario and d.origem = 'estabelecimento' and d.documento_hmac = v_hmac);

  -- Sem apontar a pessoa atendida em usuario_id: quem é apontado lê a ocorrência.
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', p_operador, 'Retirada do documento da conta ' || p_usuario || ': ' || p_motivo, v_agora, v_agora,
          'Documento retirado pela Equipe Frila via procedimento operacional.')
  returning id into v_audit;

  return jsonb_build_object('conta', p_usuario, 'motivo', p_motivo, 'retirado_em', v_agora, 'auditoria_id', v_audit)
    || case when v_casa then jsonb_build_object('aviso',
         'A casa desta pessoa usa o mesmo documento: ela continua podendo entrar com ele. O documento da casa segue o procedimento do estabelecimento.')
       else '{}'::jsonb end;
end $$;
comment on function privado.retirar_documento_da_conta(uuid, text, uuid) is
  'Suporte: tira o código e a máscara do documento da conta (motivo pedido_do_titular, correcao ou contestado). Exige operador da Equipe Frila e grava a ocorrência, sem o número. A pessoa segue entrando com o e-mail e pode informar de novo. Não toca o documento da casa, e avisa quando ele é o mesmo.';
revoke all on function privado.retirar_documento_da_conta(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.retirar_documento_da_conta(uuid, text, uuid) to service_role;
