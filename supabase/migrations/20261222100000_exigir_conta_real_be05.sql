-- Barreira fail-closed de contas de demonstração para operações financeiras (PR-02 / BE-05 Parte A).
--
-- `privado.conta_de_demonstracao()` (20260924180000) lê `auth.uid()` e trata conta ausente como
-- real (`coalesce(..., false)`), servindo a fluxos existentes que não devem ser alterados.
-- Para qualquer operação financeira futura (cobrança, subconta, repasse, estorno), a checagem
-- precisa receber `p_usuario_id` explícito (inclusive sob `service_role`, quando `auth.uid()` é
-- nulo) e falhar fechado: nega se o id for nulo, inexistente em `public.usuario`, marcado como
-- demonstração (`usuario.demonstracao`), ou em qualquer dúvida (`is distinct from false`).
--
-- Escopo explícito: esta função cobre APENAS a barreira `real vs demonstração / nulo / inexistente`.
-- Conta suspensa ou excluída/anonimizada continua responsabilidade de `privado.exigir_conta_ativa()`,
-- que os fluxos chamadores devem combinar na ordem canônica quando aplicável.
--
-- Esta migração apenas cria a função de guarda e suas permissões; nenhum fluxo existente é
-- ligado a ela aqui.

create or replace function privado.exigir_conta_real(p_usuario_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_demonstracao boolean;
begin
  if p_usuario_id is null then
    perform public.erro(403, 'sem_permissao');
  end if;

  select u.demonstracao
    into v_demonstracao
    from public.usuario u
   where u.id = p_usuario_id;

  if not found or v_demonstracao is distinct from false then
    perform public.erro(403, 'sem_permissao');
  end if;
end $$;

comment on function privado.exigir_conta_real(uuid) is
  'Barreira fail-closed de contas de demonstração (BE-05 Parte A): recebe usuario_id explícito e recusa com 403 sem_permissao se nulo, inexistente em public.usuario, marcado como demonstracao ou em qualquer dúvida. Cobre somente real vs demonstração/nulo/inexistente; conta suspensa ou excluída continua em privado.exigir_conta_ativa(). Execução restrita a service_role e funções SECURITY DEFINER.';

revoke all on function privado.exigir_conta_real(uuid) from public, anon, authenticated;
grant execute on function privado.exigir_conta_real(uuid) to service_role;
