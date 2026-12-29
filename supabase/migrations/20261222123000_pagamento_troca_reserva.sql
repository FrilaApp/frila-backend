-- BEFORE INSERT de mesmo tipo executam em ordem de nome. pagamento_cobrar
-- já travou vaga e posição aberta e copiou os dados da cotação. Não se
-- adquire trava de linha sobre posição confirmada depois de travar a vaga.
create or replace function privado.reservar_agenda_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_chave integer;
  v_ids   uuid[];
begin
  perform 1 from public.turno where posicao_id = new.posicao_id for update;
  if found then perform public.erro(403, 'sem_permissao'); end if;

  -- A posição já está travada. Ao trocar A por B, tomar ambas as agendas
  -- antes de expirar qualquer linha. Ordenar pelas próprias chaves das travas
  -- também mantém a ordem quando dois UUIDs têm o mesmo hash.
  for v_chave in
    select hashtext(new.favorecido_profissional_id::text)
    union
    select hashtext(c.favorecido_profissional_id::text)
      from privado.pagamento_cobranca c
     where c.posicao_id = new.posicao_id and c.cobranca_estado = 'aguardando_pix'
       and c.pix_expira_em <= privado.agora()
    order by 1
  loop
    perform pg_advisory_xact_lock(hashtext('frila_agenda_prof'), v_chave);
  end loop;

  -- Alinhado a privado.retirar_reserva_pagamento(): trava todas as linhas elegíveis
  -- em ordem crescente de id antes do UPDATE, evitando deadlock com múltiplas linhas
  -- e relógios cruzados.
  select array_agg(id order by id) into v_ids
    from (
      select c.id
        from privado.pagamento_cobranca c
       where c.cobranca_estado = 'aguardando_pix'
         and c.pix_expira_em <= privado.agora()
         and (c.posicao_id = new.posicao_id or c.favorecido_profissional_id = new.favorecido_profissional_id)
       order by c.id
         for update of c
    ) s;

  if v_ids is not null then
    update privado.pagamento_cobranca
       set cobranca_estado = 'expirada'
     where id = any(v_ids)
       and cobranca_estado = 'aguardando_pix'
       and pix_expira_em <= privado.agora();
  end if;

  if exists (
    select from public.posicao p
     where p.profissional_id = new.favorecido_profissional_id and p.estado in ('confirmada','cumprida')
       and tstzrange(p.inicio_em,p.fim_em) && tstzrange(new.turno_inicio_em,new.turno_fim_em)
  ) then
    raise exception 'horário já ocupado' using errcode = '23P01';
  end if;
  return new;
end $$;
