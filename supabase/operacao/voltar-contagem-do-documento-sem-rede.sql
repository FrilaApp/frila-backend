-- A volta da migração 20261225140000. Vai ao servidor como migração nova, nunca à mão.
--
-- Devolve privado.limite_de_documento_excedido à forma da 20261224280000. Compara a definição inteira: se outra migração mexeu
-- nela depois, PARA sem trocar nada. Vai num bloco só.

do $volta$
begin
  perform set_config('lock_timeout', '2s', true);
  if md5(pg_get_functiondef('privado.limite_de_documento_excedido(uuid)'::regprocedure)) <> '1dfc5f661dfaa8ed77e746d1b54c33ae' then
    raise exception 'voltar_contagem_do_documento: limite_de_documento_excedido não está como a 20261225140000 deixou';
  end if;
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
