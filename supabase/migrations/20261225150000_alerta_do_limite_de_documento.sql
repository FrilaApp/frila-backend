-- Alerta próprio para o limite de tentativas ao informar o documento.
--
-- Volta: supabase/operacao/voltar-alerta-do-limite-de-documento.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos jsonb := nullif(current_setting('request.headers', true), '')::jsonb;
  v_rede       text;
  v_chave      text;
  v_assinada   boolean;
  v_aviso      text := 'contagem_na_metade';
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  v_rede := privado.rede_da_requisicao(p_uid);
  v_chave := 'documento:rede:' || coalesce(encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 'desconhecida');
  if v_rede is null then
    -- O endereço da conexão veio e não se lê: recusa.
    if v_cabecalhos ? 'cf-connecting-ip' then return true; end if;
    -- Não veio: conta à parte, não recusa, e avisa uma vez por hora.
    perform privado.consumir_rate_limit_auth(v_chave, 200, 3600);
    if privado.consumir_rate_limit_auth('documento:aviso:rede-nao-conhecida', 1, 3600) then
      perform privado.registrar_falha_execucao('limite_documento', 'rede_nao_conhecida');
    end if;
    return false;
  end if;
  if not privado.consumir_rate_limit_auth(v_chave, 200, 3600) then
    return true;
  end if;
  -- Aos 100 numa conexão sem assinatura que valha, um aviso por hora, sem endereço nem conta. O da web tem a vez dele,
  -- separada da das outras conexões: web é a assinatura presente que não vale, ou a rede abaixo.
  if v_cabecalhos ? 'x-frila-ip-assinatura' then
    select a.p_motivo is null into v_assinada from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
    v_aviso := 'contagem_na_metade_web';
  end if;
  -- A rede de saída dos Workers da Cloudflare também conta como web, para o aviso. A contagem e o teto não mudam.
  if v_rede = '2a06:98c0:3600::/64' then
    v_aviso := 'contagem_na_metade_web';
  end if;
  if v_assinada is not true then
    if (select r.contagem from privado.rate_limit_auth r where r.chave = v_chave order by r.janela desc limit 1) >= 100 then
      if privado.consumir_rate_limit_auth('documento:aviso:' || v_aviso, 1, 3600) then
        perform privado.registrar_falha_execucao('limite_documento', v_aviso);
      end if;
    end if;
  end if;
  return false;
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;

do $vigia$
declare
  c_antes constant text := $antes$    from privado.falha_execucao
   where criada_em > v_agora - interval '15 minutes';
  if v_falhas_exec > 0 then
    if privado.emitir_alerta('falha_execucao_edge_function', v_falhas_exec) then
      v_alertas := v_alertas + 1;
    end if;
  end if;
$antes$;
  c_novo  constant text := $novo$    from privado.falha_execucao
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
$novo$;
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'verificar_saude mudou: confira o item das falhas de execução';
  end if;
  execute replace(v_def, c_antes, c_novo);
end $vigia$;
