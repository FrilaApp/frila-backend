-- A contagem de tentativas ao informar o documento vale também quando a rede não é conhecida.
--
-- Volta: supabase/operacao/voltar-contagem-do-documento-sem-rede.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.rede_da_requisicao(p_uid uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_cabecalhos text := nullif(current_setting('request.headers', true), '');
  v_ip         text;
  v_inet       inet;
begin
  if v_cabecalhos is null then return null; end if;
  if strpos(v_cabecalhos, 'x-frila-ip-') > 0 then
    -- Pela web, o endereço assinado; sem assinatura que valha, a avaliação já devolve o da conexão.
    select a.p_ip into v_ip from privado.avaliar_ip_do_acesso(v_cabecalhos::json, p_uid) a;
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
  'A rede de quem chama: o IPv4, ou o /64 do IPv6. Na web, o endereço assinado pelo servidor dela; sem assinatura que valha, o da conexão. Nulo quando não dá para saber.';
revoke all on function privado.rede_da_requisicao(uuid) from public, anon, authenticated;
grant execute on function privado.rede_da_requisicao(uuid) to service_role;

create or replace function privado.limite_de_documento_excedido(p_uid uuid)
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
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;
