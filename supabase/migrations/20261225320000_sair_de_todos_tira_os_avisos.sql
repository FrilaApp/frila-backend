-- "Sair de todos os dispositivos" também tira os aparelhos da conta da lista de avisos (public.dispositivo), na mesma transação
-- em que encerra as sessões e a confiança dos aparelhos. Assinatura, retorno e permissões não mudam.
--
-- Ordem das travas: a exclusão de conta trava o usuario antes de apagar esta tabela e não apaga sessão, então não há ciclo.
-- O aparelho volta à lista quando a pessoa entra de novo (registrar_dispositivo).
--
-- Volta: supabase/operacao/voltar-sair-de-todos-tira-os-avisos.sql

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

  -- Os avisos vão para os aparelhos desta lista: sair de todos tira a conta dela.
  delete from public.dispositivo
   where usuario_id = p_usuario_id;

  return v_revogados;
end $$;
