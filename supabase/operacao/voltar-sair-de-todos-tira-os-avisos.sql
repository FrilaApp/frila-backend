-- Volta de 20261225320000 (sair de todos tira os avisos): a função volta a não mexer na lista de aparelhos.
-- As linhas já apagadas não voltam; o aparelho se registra de novo quando a pessoa entra.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-sair-de-todos-tira-os-avisos.sql
begin;
select set_config('lock_timeout', '2s', true);

create or replace function privado.revogar_todos_dispositivos(
  p_usuario_id uuid
)
returns integer
language plpgsql
security definer set search_path = ''
as $$
declare
  v_agora     timestamptz := privado.agora();
  v_revogados integer := 0;
begin
  update privado.dispositivos_confiaveis
     set revogado_em = v_agora
   where usuario_id = p_usuario_id
     and revogado_em is null;

  get diagnostics v_revogados = row_count;

  delete from privado.sessoes_verificadas
   where usuario_id = p_usuario_id;

  delete from auth.sessions
   where user_id = p_usuario_id;

  return v_revogados;
end $$;

commit;
