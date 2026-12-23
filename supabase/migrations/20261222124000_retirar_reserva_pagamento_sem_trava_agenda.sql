-- Remove ciclo de travas entre confirmação de posição (`responder_chamada` -> agenda ->
-- `public.notificacao` FK `public.usuario`) e suspensão/exclusão de conta (`public.usuario` ->
-- `retirar_reserva_pagamento`), além da divergência de ordem entre duas Casas (#750).
--
-- 1. `privado.travar_agenda_pagamento(uuid)` passa a APENAS adquirir a advisory lock da agenda,
--    sem expirar cobranças. `privado.conferir_agenda_posicao()` já ignora reservas vencidas
--    (`pix_expira_em > privado.agora()`); quem expira linhas é apenas `privado.reservar_agenda_pagamento()`
--    (e a futura varredura periódica). Assim, quem confirma vaga nunca segura linha de cobrança
--    enquanto aguarda `public.usuario`.
-- 2. `privado.retirar_reserva_pagamento()` não adquire mais trava de agenda (nos caminhos de
--    `posicao` e `usuario`): trava apenas as cobranças `aguardando_pix` ainda válidas
--    (`pix_expira_em > privado.agora()`) em ordem crescente de `id` e as move para `revisao_manual`.
--    Ela só libera horário, nunca ocupa.

create or replace function privado.travar_agenda_pagamento(p_profissional uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('frila_agenda_prof'), hashtext(p_profissional::text));
end $$;

create or replace function privado.retirar_reserva_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_ids uuid[];
begin
  if tg_table_name = 'posicao' then
    select array_agg(id) into v_ids
      from (
        select c.id
          from privado.pagamento_cobranca c
         where c.posicao_id = new.id
           and c.cobranca_estado = 'aguardando_pix'
           and c.pix_expira_em > privado.agora()
         order by c.id
           for update of c
      ) s;
  else
    -- A linha de usuário já está travada. Não voltar a travar vaga, posição nem agenda.
    -- Trava somente cobranças ainda válidas em ordem crescente de id.
    select array_agg(id) into v_ids
      from (
        select c.id
          from privado.pagamento_cobranca c
          join privado.pagamento_cotacao q on q.id = c.cotacao_id
          join public.profissional p on p.id = c.favorecido_profissional_id
         where c.cobranca_estado = 'aguardando_pix'
           and c.pix_expira_em > privado.agora()
           and new.id in (q.contratante_id, p.usuario_id)
         order by c.id
           for update of c
      ) s;
  end if;

  if v_ids is not null then
    update privado.pagamento_cobranca
       set cobranca_estado = 'revisao_manual'
     where id = any(v_ids)
       and cobranca_estado = 'aguardando_pix'
       and pix_expira_em > privado.agora();
  end if;

  return new;
end $$;
