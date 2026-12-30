-- Somente a revisão de uma cobrança já expirada deixa de disputar a posição.
-- Revisões comuns e resultados desconhecidos continuam bloqueando reemissão.
alter table privado.pagamento_cobranca
  add column revisao_tardia boolean not null default false,
  add constraint pagamento_revisao_tardia_valida check (not revisao_tardia or cobranca_estado = 'revisao_manual');

drop index privado.pagamento_posicao_ativa;
create unique index pagamento_posicao_ativa on privado.pagamento_cobranca(posicao_id)
  where cobranca_estado <> 'expirada' and not revisao_tardia;

create or replace function privado.validar_mudanca_cobranca()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'DELETE' then raise exception 'cobrança permanente' using errcode = '23514'; end if;
  -- Só completar referências externas e avançar o estado.
  if (to_jsonb(new) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor'])
     is distinct from (to_jsonb(old) - array['cobranca_estado','conta_emissora_id','provedor_cobranca_id','numero_fatura_provedor'])
     or (old.conta_emissora_id is not null and old.conta_emissora_id is distinct from new.conta_emissora_id)
     or (old.provedor_cobranca_id is not null and old.provedor_cobranca_id is distinct from new.provedor_cobranca_id)
     or (old.numero_fatura_provedor is not null and old.numero_fatura_provedor is distinct from new.numero_fatura_provedor)
     or not (new.cobranca_estado = old.cobranca_estado
       or (old.cobranca_estado = 'aguardando_pix' and new.cobranca_estado in
           ('recebida','expirada','falha_fechada_conciliacao','revisao_manual'))
       or (old.cobranca_estado in ('expirada','falha_fechada_conciliacao') and new.cobranca_estado = 'revisao_manual')
       or (old.cobranca_estado = 'falha_fechada_conciliacao' and new.cobranca_estado = 'recebida')) then
    raise exception 'mudança de cobrança inválida' using errcode = '23514';
  end if;
  -- O chamador não pode marcar uma revisão comum como tardia. A comparação
  -- acima protege este campo antes de derivá-lo da transição real.
  if old.cobranca_estado = 'expirada' and new.cobranca_estado = 'revisao_manual' then
    new.revisao_tardia := true;
  end if;
  return new;
end $$;

create or replace function privado.validar_intencao_estorno()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  c privado.pagamento_cobranca;
  v_total bigint;
begin
  if tg_op = 'INSERT' then
    -- A devolução exige prova imutável de recebimento (evento 'recebida' da cobrança),
    -- independente do estado atual de revisão, da chave ou das condições de emissão.
    -- Ler o estado sob a trava que serializa as intenções desta cobrança.
    select * into strict c from privado.pagamento_cobranca
      where id = new.cobranca_id for no key update;
    if not exists (
      select 1
        from privado.pagamento_evento e
       where e.cobranca_id = c.id
         and e.intencao_id is null
         and e.estado_novo = 'recebida'
    ) then
      raise exception 'cobrança sem recebimento comprovado' using errcode = '23514';
    end if;
    select valor_total_centavos into strict v_total from privado.pagamento_cotacao where id = c.cotacao_id;
    if new.estado = 'registrada' and new.valor_centavos between 1 and v_total -
        (select coalesce(sum(i.valor_centavos), 0) from privado.pagamento_intencao_estorno i
          where i.cobranca_id = new.cobranca_id and i.estado = 'concluida') then
      new.criada_em := privado.agora();
      return new;
    end if;
  elsif tg_op = 'UPDATE' and old.estado in ('registrada','desconhecida','pendente_autorizacao')
    and new.estado in ('desconhecida','pendente_autorizacao','recusada','concluida')
    and (to_jsonb(old) - 'estado') = (to_jsonb(new) - 'estado') then
    return new;
  end if;
  raise exception 'intenção inválida' using errcode = '23514';
end $$;
