-- YzW5Am3U: encerra na hora o acesso (leitura e escrita) quando a sessão já não existe em auth.sessions.
--
-- Até aqui, um JWT emitido pelo Supabase Auth (GoTrue) continuava aceito pelo PostgREST até vencer
-- (até 1 hora, jwt_expiry = 3600), mesmo depois de a pessoa sair da conta, sair de todos os aparelhos
-- ou trocar a senha (brechas-lgpd-2026-11.md item 6; plano-de-incidente.md seção 1.3 A.4).
--
-- Esta migração acrescenta, no início de `requisicao.conferir_limite()` (`pgrst.db_pre_request`),
-- 1 lookup por chave primária em `auth.sessions` (`id = v_sid and user_id = v_uid`) antes de
-- qualquer guarda de dispositivo/senha, registro de acesso ou retorno de GET/HEAD. Se `session_id`
-- estiver ausente/inválido, a linha não existir mais ou `not_after <= now()`, recusa com
-- `401 nao_autenticado` (`public.erro(401, 'nao_autenticado')`).
--
-- Como desfazer: reaplicar a definição anterior de `requisicao.conferir_limite()` da migração
-- `20261124235000_autenticacao_dispositivo_confiavel_30d.sql`.
-- Sem mudança de superfície de RPC nem de contrato; preserva `security definer`, `set search_path = ''`
-- e privilégios (`anon`, `authenticated`, `service_role`).

create or replace function requisicao.conferir_limite() returns void
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid      uuid := (select auth.uid());
  v_claims   jsonb := coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb);
  v_sid_txt  text := nullif(v_claims ->> 'session_id', '');
  v_sid      uuid := case when v_sid_txt is not null and pg_input_is_valid(v_sid_txt, 'uuid') then v_sid_txt::uuid else null end;
  v_papel    text := v_claims ->> 'role';
  v_app_meta jsonb := coalesce(v_claims -> 'app_metadata', '{}'::jsonb);
  v_path     text := coalesce(current_setting('request.path', true), '');
  v_metodo   text := coalesce(current_setting('request.method', true), '');
  v_cab      text;
  v_ip       text;
  v_em       timestamptz;
  v_janela   timestamptz;
  v_contagem int;
begin
  if v_uid is null or v_papel is distinct from 'authenticated' then
    return;
  end if;

  -- YzW5Am3U: confere se a sessão do JWT ainda existe em auth.sessions (1 PK lookup).
  -- Cobre leitura (GET/HEAD) e escrita (POST/PATCH/DELETE/RPCs) imediatamente após sair da conta,
  -- sair de todos os aparelhos ou trocar a senha. Fail-closed se session_id estiver ausente/inválido.
  if v_sid is null
     or not exists (
       select 1
         from auth.sessions s
        where s.id = v_sid
          and s.user_id = v_uid
          and (s.not_after is null or s.not_after > now())
     ) then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- Guarda central contra bypass direto ao GoTrue + revogação imediata (1 PK lookup em sessoes_verificadas).
  -- Isenta automaticamente sessões pré-corte e contas de demonstração via sessao_tem_dispositivo_verificado().
  if privado.exigir_dispositivo_verificado_ativo()
     and v_path <> '/rpc/estado_autenticacao'
     and (
       coalesce((v_app_meta ->> 'dispositivo_verificado')::boolean, false) is not true
       or not privado.sessao_tem_dispositivo_verificado(v_sid, v_uid)
     ) then
    perform public.erro(401, 'dispositivo_nao_verificado');
  end if;

  -- Guarda central de definição obrigatória de senha (nunca dispara em sessões legadas pré-corte).
  if v_path not in ('/rpc/estado_autenticacao', '/rpc/minha_conta')
     and coalesce((v_app_meta ->> 'precisa_definir_senha')::boolean, false) is true then
    perform public.erro(403, 'senha_pendente');
  end if;

  -- Registro de acessos (Marco Civil art. 15), preservado integralmente.
  begin
    if exists (select 1 from privado.registro_acesso_coleta c where c.unica and c.ligada) then
      v_cab := nullif(current_setting('request.headers', true), '');
      v_ip := case when strpos(v_cab, 'x-frila-ip-') > 0 then privado.ip_do_acesso(v_cab::json, v_uid)
                   else v_cab::json ->> 'cf-connecting-ip' end;
      if v_ip is not null and pg_input_is_valid(v_ip, 'inet') then
        v_em := privado.agora();
        if not exists (select 1 from privado.registro_acesso_recente r
                        where r.usuario_id = v_uid and r.ip = v_ip::inet
                          and r.balde = privado.balde_registro_acesso(v_em)) then
          perform pg_logical_emit_message(false, 'frila_registro_acesso',
            v_uid::text || ' ' || host(v_ip::inet) || ' ' || to_char(v_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
        end if;
      end if;
    end if;
  exception
    when others then
      begin
        perform pg_logical_emit_message(false, 'frila_registro_acesso_falha', sqlstate);
      exception when others then
        null;
      end;
  end;

  if v_metodo in ('', 'GET', 'HEAD')
     or current_setting('transaction_read_only') = 'on' then
    return;
  end if;

  v_janela := date_trunc('minute', privado.agora());

  insert into privado.escrita_por_conta as e (usuario_id, janela, contagem)
  values (v_uid, v_janela, 1)
  on conflict (usuario_id) do update
     set contagem = case when e.janela = excluded.janela then e.contagem + 1 else 1 end,
         janela   = excluded.janela
  returning e.contagem into v_contagem;

  if v_contagem > privado.limite_de_escrita_por_minuto() then
    perform public.erro(429, 'limite_excedido');
  end if;
end $$;

revoke execute on function requisicao.conferir_limite() from public;
grant  execute on function requisicao.conferir_limite() to anon, authenticated, service_role;

comment on function requisicao.conferir_limite() is
  'db_pre_request do PostgREST: (1) confere se o session_id do JWT autenticado ainda existe e está válido em auth.sessions (YzW5Am3U; 401 nao_autenticado na hora após sair, sair de todos os aparelhos ou trocar a senha); (2) impõe as guardas de dispositivo verificado e senha pendente; (3) registra o acesso (Marco Civil art. 15); (4) limita escritas por minuto (429 limite_excedido, RNF07).';
