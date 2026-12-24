-- Decisão do JP em 23/12/2026 (ADR-004): incluir as casas com CPF (11 dígitos) que JÁ estavam sem
-- nenhum membro antes da migração 20261223050000_exclusao_dados_casa_pf.sql.
--
-- Esta migração NÃO apaga nem anonimiza nada: apenas grava `sem_membros_em = privado.agora()`
-- (iniciando a carência de 15 dias para que a rotina existente `privado.limpar_casas_pf_sem_membros(15)`
-- faça a anonimização depois; após os 15 dias, a anonimização é irreversível) e expira eventuais
-- convites pendentes dessas casas, exatamente como `privado.excluir_conta` faz.
--
-- Escopo e garantias:
-- - Somente casas com CPF (`documento ~ '^[0-9]{11}$'`), ainda não marcadas (`sem_membros_em is null`),
--   não anonimizadas (`anonimizado_em is null`) e sem nenhum membro em `public.membro_estabelecimento`.
-- - Casas com CNPJ (numérico ou alfanumérico, inclusive MEI) ficam intocadas.
-- - Casas já marcadas ou já anonimizadas ficam intocadas.
-- - Ordem canônica de travas do #769: `public.estabelecimento (ORDER BY e.id FOR NO KEY UPDATE)` ->
--   reconfirma ausência de membros sob a trava -> `privado.convite_membro`. Zero deadlock com
--   `privado.excluir_conta` e `public.aceitar_convite_membro`.

select set_config('lock_timeout', '2s', true);

create or replace function privado.marcar_casas_pf_orfas_anteriores()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_estab record;
  v_total integer := 0;
begin
  -- Ordem canônica: trava public.estabelecimento (ORDER BY id, FOR NO KEY UPDATE) antes de
  -- reconfirmar ausência de membros e antes de expirar convites pendentes.
  for v_estab in
    select e.id
      from public.estabelecimento e
     where e.documento ~ '^[0-9]{11}$'
       and e.sem_membros_em is null
       and e.anonimizado_em is null
       and not exists (
         select 1
           from public.membro_estabelecimento m
          where m.estabelecimento_id = e.id
       )
     order by e.id
       for no key update of e
  loop
    -- Reconfirma após adquirir a trava (READ COMMITTED): se um aceitar_convite_membro concorrente
    -- inseriu membro antes da trava ser obtida, não marca a casa.
    if exists (
      select 1
        from public.membro_estabelecimento m
       where m.estabelecimento_id = v_estab.id
    ) then
      continue;
    end if;

    update public.estabelecimento
       set sem_membros_em = v_agora
     where id = v_estab.id
       and sem_membros_em is null
       and anonimizado_em is null;

    if not found then
      continue;
    end if;

    update privado.convite_membro
       set expira_em = least(expira_em, v_agora)
     where estabelecimento_id = v_estab.id
       and usado_em is null
       and expira_em > v_agora;

    v_total := v_total + 1;
  end loop;

  return v_total;
end $$;

comment on function privado.marcar_casas_pf_orfas_anteriores() is
  'Marca sem_membros_em = privado.agora() e expira convites pendentes em casas com CPF (11 dígitos) já órfãs (sem membros, sem sem_membros_em e não anonimizadas), iniciando os 15 dias de carência antes da anonimização por privado.limpar_casas_pf_sem_membros(15). Não apaga nem anonimiza dados. Idempotente.';

revoke execute on function privado.marcar_casas_pf_orfas_anteriores() from public, anon, authenticated;
grant  execute on function privado.marcar_casas_pf_orfas_anteriores() to service_role;

-- Marca casas PF já órfãs existentes no momento da migração (15 dias de carência a partir daqui).
select privado.marcar_casas_pf_orfas_anteriores();
