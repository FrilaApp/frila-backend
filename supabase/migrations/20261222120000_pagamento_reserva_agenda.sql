-- A passagem do tempo não altera entradas de índice. Antes de ocupar a agenda,
-- expirar sob a mesma trava que serializa a reserva e a confirmação da posição.
alter table privado.pagamento_cobranca add constraint pagamento_reserva_sem_sobreposicao
  exclude using gist (favorecido_profissional_id with =, tstzrange(turno_inicio_em, turno_fim_em) with &&)
  where (cobranca_estado = 'aguardando_pix');

create function privado.travar_agenda_pagamento(p_profissional uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('frila_agenda_prof'), hashtext(p_profissional::text));
  update privado.pagamento_cobranca set cobranca_estado = 'expirada'
   where favorecido_profissional_id = p_profissional
     and cobranca_estado = 'aguardando_pix' and pix_expira_em <= privado.agora();
end $$;

-- BEFORE INSERT de mesmo tipo executam em ordem de nome. pagamento_cobrar
-- já travou vaga e posição aberta e copiou os dados da cotação. Não se
-- adquire trava de linha sobre posição confirmada depois de travar a vaga.
create function privado.reservar_agenda_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.turno where posicao_id = new.posicao_id for update;
  if found then perform public.erro(403, 'sem_permissao'); end if;
  perform privado.travar_agenda_pagamento(new.favorecido_profissional_id);
  if exists (
    select from public.posicao p
     where p.profissional_id = new.favorecido_profissional_id and p.estado in ('confirmada','cumprida')
       and tstzrange(p.inicio_em,p.fim_em) && tstzrange(new.turno_inicio_em,new.turno_fim_em)
  ) then
    raise exception 'horário já ocupado' using errcode = '23P01';
  end if;
  return new;
end $$;

create trigger pagamento_reservar before insert on privado.pagamento_cobranca
  for each row execute function privado.reservar_agenda_pagamento();

-- Ponto comum a candidatura, seleção e chamada. A futura promoção por Pix
-- deve tirar a reserva de aguardando_pix na mesma transação antes de confirmar.
create function privado.conferir_agenda_posicao()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select from privado.pagamento_configuracao where id and ativo)
     and not exists (select from privado.pagamento_cobranca where cobranca_estado = 'aguardando_pix') then
    return new;
  end if;
  perform privado.travar_agenda_pagamento(new.profissional_id);
  if exists (
    select from privado.pagamento_cobranca c
     where c.cobranca_estado = 'aguardando_pix' and c.pix_expira_em > privado.agora()
       and (c.posicao_id = new.id or (c.favorecido_profissional_id = new.profissional_id
            and tstzrange(c.turno_inicio_em,c.turno_fim_em) && tstzrange(new.inicio_em,new.fim_em)))
  ) then
    raise exception 'horário reservado' using errcode = '23P01';
  end if;
  return new;
end $$;

create trigger pagamento_conferir_posicao before insert or update of estado, profissional_id, inicio_em, fim_em
  on public.posicao for each row when (new.estado in ('confirmada','cumprida'))
  execute function privado.conferir_agenda_posicao();

-- Sair da agenda não é comprovar cancelamento no provedor. Uma reserva sem
-- destino exige conciliação, sem provocar estorno ou confirmação automática.
create function privado.retirar_reserva_pagamento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_prof uuid;
begin
  if tg_table_name = 'posicao' then
    select favorecido_profissional_id into v_prof from privado.pagamento_cobranca
      where posicao_id = new.id and cobranca_estado = 'aguardando_pix';
    if found then
      perform privado.travar_agenda_pagamento(v_prof);
      update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual'
        where posicao_id = new.id and cobranca_estado = 'aguardando_pix';
    end if;
  else
    -- A linha de usuário já está travada. Não voltar a travar vaga nem posição.
    for v_prof in
      select distinct c.favorecido_profissional_id from privado.pagamento_cobranca c
        join privado.pagamento_cotacao q on q.id = c.cotacao_id
        join public.profissional p on p.id = c.favorecido_profissional_id
       where c.cobranca_estado = 'aguardando_pix' and new.id in (q.contratante_id,p.usuario_id)
       order by 1
    loop
      perform privado.travar_agenda_pagamento(v_prof);
      update privado.pagamento_cobranca c set cobranca_estado = 'revisao_manual'
        from privado.pagamento_cotacao q, public.profissional p
       where q.id = c.cotacao_id and p.id = c.favorecido_profissional_id and p.id = v_prof
         and new.id in (q.contratante_id,p.usuario_id) and c.cobranca_estado = 'aguardando_pix';
    end loop;
  end if;
  return new;
end $$;

create trigger pagamento_retirar_posicao after update of estado on public.posicao
  for each row when (old.estado = 'aberta' and new.estado = 'cancelada')
  execute function privado.retirar_reserva_pagamento();
create trigger pagamento_retirar_usuario after update of estado, demonstracao on public.usuario
  for each row when (new.estado <> 'ativa' or new.demonstracao)
  execute function privado.retirar_reserva_pagamento();

revoke all on function privado.travar_agenda_pagamento(uuid), privado.reservar_agenda_pagamento(),
  privado.conferir_agenda_posicao(), privado.retirar_reserva_pagamento()
from public, anon, authenticated, service_role;
