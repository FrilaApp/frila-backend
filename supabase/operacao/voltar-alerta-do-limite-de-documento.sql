-- A volta da migração 20261225150000. Vai ao servidor como migração nova, nunca à mão.
--
-- Devolve privado.limite_de_documento_excedido à forma da 20261225140000 e tira de privado.verificar_saude o alerta próprio.
-- Antes da primeira mudança confere as duas; se outra migração mexeu nelas, PARA sem trocar nada. Vai num bloco só.

do $volta$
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
  v_def   text;
begin
  perform set_config('lock_timeout', '2s', true);
  if md5(pg_get_functiondef('privado.limite_de_documento_excedido(uuid)'::regprocedure)) <> '60ec229e03c49a972cc2170ea5c83c6b' then
    raise exception 'voltar_alerta_do_limite: limite_de_documento_excedido não está como a 20261225150000 deixou';
  end if;
  v_def := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  if length(v_def) - length(replace(v_def, c_novo, '')) <> length(c_novo) then
    raise exception 'voltar_alerta_do_limite: verificar_saude não está como a 20261225150000 deixou';
  end if;

  execute replace(v_def, c_novo, c_antes);
  execute $limite$create or replace function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos jsonb := nullif(current_setting('request.headers', true), '')::jsonb;
  v_rede       text;
  v_chave      text;
  v_assinada   boolean;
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
  -- Aos 100 numa conexão sem assinatura que valha, um aviso por hora, sem endereço nem conta.
  if v_cabecalhos ? 'x-frila-ip-assinatura' then
    select a.p_motivo is null into v_assinada from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
  end if;
  if v_assinada is not true then
    if (select r.contagem from privado.rate_limit_auth r where r.chave = v_chave order by r.janela desc limit 1) >= 100 then
      if privado.consumir_rate_limit_auth('documento:aviso:contagem-na-metade', 1, 3600) then
        perform privado.registrar_falha_execucao('limite_documento', 'contagem_na_metade');
      end if;
    end if;
  end if;
  return false;
end $$;$limite$;
  comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
end $volta$;
