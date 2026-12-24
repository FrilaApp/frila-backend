-- Repasse não vira livre quando um estorno já aceito pelo provedor termina cancelado.

alter table privado.pagamento_repasse
  drop constraint pagamento_repasse_motivo_valido,
  add constraint pagamento_repasse_motivo_valido
    check (motivo is null or motivo in (
      'garantia_ativa',
      'garantia_expirada',
      'garantia_encerrada',
      'garantia_encerrada_outro_motivo',
      'garantia_ausente_404',
      'garantia_estado_desconhecido',
      'estorno_em_andamento',
      'estorno_em_revisao_manual',
      'estorno_recusado_posicao_cancelada',
      'estorno_parcial_repasse',
      'estorno_cancelado_apos_aceito',
      'estorno_concluido',
      'turno_nao_verificado',
      'turno_pendente',
      'contestacao_aberta',
      'contestacao_contra_nos',
      'contestacao_sinal_pos_encerramento',
      'consulta_falhou'
    ));

create or replace function privado.bloqueio_repasse_cobranca(p_cobranca_id uuid)
returns table (situacao text, motivo text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_c privado.pagamento_cobranca;
  v_q privado.pagamento_cotacao;
  v_verificacao text;
  v_posicao_estado text;
  v_repasse_estornado bigint;
  v_k privado.pagamento_contestacao_provedor;
begin
  select * into v_c
    from privado.pagamento_cobranca
   where id = p_cobranca_id;

  if not found then
    return;
  end if;

  select * into v_q
    from privado.pagamento_cotacao
   where id = v_c.cotacao_id;

  -- 1. Devolvido: cobrança devolvida por inteiro ou 100% do repasse devolvido em estornos concluídos.
  select coalesce(sum(p.repasse_centavos), 0)
    into v_repasse_estornado
    from privado.pagamento_pedido_estorno p
   where p.cobranca_id = v_c.id
     and p.estado = 'concluido';

  if v_c.devolvida_em is not null
     or (v_q.repasse_centavos > 0 and v_repasse_estornado >= v_q.repasse_centavos) then
    return query select 'devolvido'::text, 'estorno_concluido'::text;
    return;
  end if;

  -- 2. Devolução pendente: pedido em andamento ou fila pendente.
  if exists (
       select 1
         from privado.pagamento_pedido_estorno p
        where p.cobranca_id = v_c.id
          and p.estado in ('pendente', 'aguardando_saldo', 'enviando', 'incerto', 'aguardando')
     )
     or exists (
       select 1
         from privado.pagamento_devolucao_pendente d
        where d.cobranca_id = v_c.id
          and d.situacao in ('a_processar', 'aguarda_operacao')
     ) then
    return query select 'devolucao_pendente'::text, 'estorno_em_andamento'::text;
    return;
  end if;

  -- 3. Pedido de estorno em `revisao_manual`: nunca libera sozinho enquanto não resolvido.
  if exists (
    select 1
      from privado.pagamento_pedido_estorno p
     where p.cobranca_id = v_c.id
       and p.estado = 'revisao_manual'
  ) then
    return query select 'devolucao_pendente'::text, 'estorno_em_revisao_manual'::text;
    return;
  end if;

  -- 4. Estorno concluído que abate PARTE do repasse (> 0 e < 100%): fica não livre (`desconhecido`).
  if v_repasse_estornado > 0 and v_repasse_estornado < v_q.repasse_centavos then
    return query select 'desconhecido'::text, 'estorno_parcial_repasse'::text;
    return;
  end if;

  -- 4b. Estorno que o provedor chegou a aceitar e terminou cancelado: o split já foi estornado e o
  -- cancelamento não o refaz (sandbox, 23/12). A garantia aparece encerrada sem o dinheiro na conta.
  if exists (
    select 1
      from privado.pagamento_pedido_estorno p
     where p.cobranca_id = v_c.id
       and p.estado = 'recusado'
       and p.visto_no_provedor
       and p.repasse_centavos > 0
  ) then
    return query select 'desconhecido'::text, 'estorno_cancelado_apos_aceito'::text;
    return;
  end if;

  -- 5. Pedido de estorno `recusado` com posição `cancelada`: nunca vira `livre` sozinho.
  select p.estado::text
    into v_posicao_estado
    from public.posicao p
   where p.id = v_c.posicao_id;

  if v_posicao_estado = 'cancelada'
     and exists (
       select 1
         from privado.pagamento_pedido_estorno e
        where e.cobranca_id = v_c.id
          and e.estado = 'recusado'
     ) then
    return query select 'bloqueado'::text, 'estorno_recusado_posicao_cancelada'::text;
    return;
  end if;

  -- 6. Contestação do provedor (A4: marca durável `sinal_pos_encerramento_em`, nunca `falha_execucao`).
  select * into v_k
    from privado.pagamento_contestacao_provedor k
   where k.cobranca_id = v_c.id;

  if found then
    if v_k.encerrada_em is null then
      return query select 'bloqueado'::text, 'contestacao_aberta'::text;
      return;
    elsif v_k.desfecho = 'contra_nos' then
      return query select 'bloqueado'::text, 'contestacao_contra_nos'::text;
      return;
    elsif v_k.sinal_pos_encerramento_em is not null then
      return query select 'bloqueado'::text, 'contestacao_sinal_pos_encerramento'::text;
      return;
    end if;
  end if;

  -- 7. Turno: `nao_verificado` e `pendente` (H2) bloqueiam o repasse com motivos próprios.
  if v_c.turno_id is not null then
    select t.verificacao::text
      into v_verificacao
      from public.turno t
     where t.id = v_c.turno_id;

    if v_verificacao = 'nao_verificado' then
      return query select 'bloqueado'::text, 'turno_nao_verificado'::text;
      return;
    elsif v_verificacao = 'pendente' then
      return query select 'bloqueado'::text, 'turno_pendente'::text;
      return;
    end if;
  end if;
end $$;
