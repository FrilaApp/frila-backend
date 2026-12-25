-- A volta da migração 20261225140000. Vai ao servidor como migração nova, nunca à mão.
--
-- Devolve privado.rede_da_requisicao e privado.limite_de_documento_excedido à forma da 20261224280000. Antes da primeira
-- mudança, compara a definição inteira das duas: se outra migração mexeu numa delas, PARA sem trocar nada. Vai num bloco só.

do $volta$
declare
  v_trava record;
begin
  perform set_config('lock_timeout', '2s', true);
  for v_trava in
    select * from (values
      ('privado.rede_da_requisicao(uuid)',            'bf7d9272b908d20b6c0ce9b94ece37c3'),
      ('privado.limite_de_documento_excedido(uuid)',  '606773ec9173e1d7951ada2f7b5f00b8')
    ) x(funcao, resumo)
  loop
    if md5(pg_get_functiondef(v_trava.funcao::regprocedure)) <> v_trava.resumo then
      raise exception 'voltar_contagem_do_documento: % não está como a 20261225140000 deixou', split_part(split_part(v_trava.funcao, '.', 2), '(', 1);
    end if;
  end loop;

  execute $antes$create or replace function privado.rede_da_requisicao(p_uid uuid)
returns text language plpgsql security definer set search_path = '' as $$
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
end $$;$antes$;
  comment on function privado.rede_da_requisicao(uuid) is
  'A rede de quem chama: o IPv4, ou o /64 do IPv6. Na web, só o endereço assinado pelo servidor dela. Nulo quando não dá para saber.';
  execute $antes$create or replace function privado.limite_de_documento_excedido(p_uid uuid)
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
end $$;$antes$;
  comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede. Sem rede conhecida, conta só por conta. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
end $volta$;
