-- 20261225260000_prazo_das_chamadas_as_funcoes.sql
--
-- As cinco chamadas do banco às funções (enviar-email, enviar-push, despachar, expurgar-midias e limpar-contas-orfas) passam a
-- esperar 10 segundos pela resposta, e não 5.
--
-- Por que 10, e não mais: o prazo é o teto do atraso do lote seguinte. O pg_net só pega o próximo lote quando todas as chamadas
-- do atual terminam, e o aviso de vaga não pode esperar por um e-mail travado além disso.
--
-- Só o `timeout_milliseconds` muda. Volta: supabase/operacao/voltar-prazo-das-chamadas-as-funcoes.sql.

CREATE OR REPLACE FUNCTION privado.disparar_despacho(p_vaga_id uuid DEFAULT NULL::uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    nullif(current_setting('frila.edge_function_url', true), ''),
    'http://127.0.0.1:54321/functions/v1/despachar'
  );
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  if v_secret is null or v_secret = '' then
    raise exception 'Configuração frila.agendador_secret ausente no banco de dados';
  end if;

  -- Dispara o webhook assíncrono pós-commit via pg_net
  begin
    v_req_id := net.http_post(
      url => v_url,
      headers => jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer ' || v_secret,
        'x-agendador-secret', v_secret
      ),
      body => jsonb_build_object(
        'vaga_id', p_vaga_id,
        'origem', 'pos_commit'
      ),
      timeout_milliseconds => 10000
    );
  exception when others then
    -- Só falha de transporte é recuperável: registra sem dado pessoal em privado.falha_execucao
    -- e deixa a mensagem na fila para o pg_cron reprocessar.
    perform privado.registrar_falha_execucao(
      'despacho_imediato',
      'falha_transporte_pg_net',
      case when p_vaga_id is not null then jsonb_build_object('vaga_id', p_vaga_id) else null end
    );
    v_req_id := null;
  end;
  return v_req_id;
end $function$;

CREATE OR REPLACE FUNCTION privado.disparar_email()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'email_function_url' limit 1),
    nullif(current_setting('frila.email_function_url', true), ''),
    (select regexp_replace(decrypted_secret, '/despachar$', '/enviar-email')
       from vault.decrypted_secrets
      where name = 'edge_function_url'
        and decrypted_secret like '%/despachar'
      limit 1)
  );
  v_url_padrao boolean := (v_url is null);
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  if v_url_padrao then
    v_url := 'http://127.0.0.1:54321/functions/v1/enviar-email';
  end if;

  -- Fila vazia não acorda ninguém: o job de um minuto rodaria um POST por minuto para
  -- sempre, e o provedor de e-mail cobra por chamada em quase todo plano.
  if not exists (select 1 from pgmq.q_email limit 1) then
    return null;
  end if;

  if v_secret is null or v_secret = '' then
    raise warning 'frila.agendador_secret ausente: o pedido de e-mail fica na fila até o segredo voltar';
    return null;
  end if;

  if v_url_padrao then
    raise warning 'email_function_url ausente: usando o endereço local padrão; grave email_function_url (ou edge_function_url) no Vault';
  end if;

  begin
    v_req_id := net.http_post(
      url     => v_url,
      headers => jsonb_build_object(
        'Content-Type',       'application/json',
        'x-agendador-secret', v_secret
      ),
      body    => jsonb_build_object('origem', 'fila'),
      timeout_milliseconds => 10000
    );
  exception when others then
    -- Só falha de transporte cai aqui, e ela é recuperável por desenho: a mensagem
    -- continua na fila e o job do minuto seguinte tenta de novo. Nada é registrado,
    -- porque o texto do erro de rede pode trazer a URL com o segredo no cabeçalho.
    v_req_id := null;
  end;

  return v_req_id;
end $function$;

CREATE OR REPLACE FUNCTION privado.disparar_push()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'push_function_url' limit 1),
    nullif(current_setting('frila.push_function_url', true), ''),
    (select replace(decrypted_secret, '/despachar', '/enviar-push')
       from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    'http://127.0.0.1:54321/functions/v1/enviar-push'
  );
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  if not exists (
    select 1
      from public.notificacao n
     where n.estado_entrega = 'pendente'
       and (n.proxima_tentativa_em is null or n.proxima_tentativa_em <= privado.agora())
  ) then
    return null;
  end if;

  if v_secret is null or v_secret = '' then
    raise warning 'frila.agendador_secret ausente: a notificação fica pendente até o segredo voltar';
    return null;
  end if;

  begin
    v_req_id := net.http_post(
      url     => v_url,
      headers => jsonb_build_object(
        'Content-Type',       'application/json',
        'Authorization',      'Bearer ' || v_secret,
        'x-agendador-secret', v_secret
      ),
      body    => jsonb_build_object('origem', 'fila'),
      timeout_milliseconds => 10000
    );
  exception when others then
    v_req_id := null;
  end;

  return v_req_id;
end $function$;

CREATE OR REPLACE FUNCTION privado.disparar_expurgo_midias()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'expurgar_midias_function_url' limit 1),
    nullif(current_setting('frila.expurgar_midias_function_url', true), ''),
    (select replace(decrypted_secret, '/despachar', '/expurgar-midias')
       from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    'http://127.0.0.1:54321/functions/v1/expurgar-midias'
  );
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  -- Enfileira mídias elegíveis antes de disparar o expurgo físico no Storage (achados 1 e 3 do Lince Codex)
  perform privado.expurgar_midias_recusadas();

  if v_secret is null or v_secret = '' then
    raise warning 'frila.agendador_secret ausente: o expurgo de mídias não foi disparado';
    return null;
  end if;

  begin
    v_req_id := net.http_post(
      url     => v_url,
      headers => jsonb_build_object(
        'Content-Type',       'application/json',
        'Authorization',      'Bearer ' || v_secret,
        'x-agendador-secret', v_secret
      ),
      body    => jsonb_build_object('origem', 'cron'),
      timeout_milliseconds => 10000
    );
  exception when others then
    v_req_id := null;
  end;

  return v_req_id;
end $function$;

CREATE OR REPLACE FUNCTION privado.disparar_limpeza_contas_orfas()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_url text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'limpar_contas_function_url' limit 1),
    nullif(current_setting('frila.limpar_contas_function_url', true), ''),
    (select replace(decrypted_secret, '/despachar', '/limpar-contas-orfas')
       from vault.decrypted_secrets where name = 'edge_function_url' limit 1),
    'http://127.0.0.1:54321/functions/v1/limpar-contas-orfas'
  );
  v_secret text := coalesce(
    (select decrypted_secret from vault.decrypted_secrets where name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), '')
  );
  v_req_id bigint;
begin
  if v_secret is null or v_secret = '' then
    raise warning 'frila.agendador_secret ausente: a limpeza de contas órfãs não foi disparada';
    return null;
  end if;

  begin
    v_req_id := net.http_post(
      url     => v_url,
      headers => jsonb_build_object(
        'Content-Type',       'application/json',
        'Authorization',      'Bearer ' || v_secret,
        'x-agendador-secret', v_secret
      ),
      body    => jsonb_build_object('origem', 'cron'),
      timeout_milliseconds => 10000
    );
  exception when others then
    v_req_id := null;
  end;

  return v_req_id;
end $function$;
