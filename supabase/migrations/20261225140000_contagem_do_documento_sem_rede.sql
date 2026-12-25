-- A contagem de tentativas ao informar o documento vale também quando a rede não é conhecida.
--
-- Volta: supabase/operacao/voltar-contagem-do-documento-sem-rede.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.limite_de_documento_excedido(p_uid uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_rede text := privado.rede_da_requisicao(p_uid);
begin
  if not privado.consumir_rate_limit_auth('documento:conta:' || p_uid::text, 5, 3600) then
    return true;
  end if;
  return not privado.consumir_rate_limit_auth(
           'documento:rede:' || coalesce(encode(sha256(convert_to(v_rede, 'UTF8')), 'hex'), 'desconhecida'), 200, 3600);
end $$;
comment on function privado.limite_de_documento_excedido(uuid) is
  'Conta uma tentativa de informar documento e diz se passou do limite: 5 por hora por conta e 200 por hora por rede; a contagem vale também quando a rede não é conhecida. Guarda só o id da conta e a rede embaralhada, em privado.rate_limit_auth, nunca o documento.';
revoke all on function privado.limite_de_documento_excedido(uuid) from public, anon, authenticated;
grant execute on function privado.limite_de_documento_excedido(uuid) to service_role;
