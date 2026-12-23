-- Correção do PR-11b (#764): o banco recusar o extrato de um dia vira pendência com motivo próprio e alerta.
-- Antes, o erro derrubava a rodada inteira e o dia sumia sem registro.
-- `registrar_falha_conferencia_dia` só ganha o motivo `gravacao_falhou`; o resto do corpo é o do #764.
-- `create or replace` mantém as permissões.

alter table privado.pagamento_conferencia_dia
  drop constraint pagamento_conferencia_dia_motivo_valido,
  add constraint pagamento_conferencia_dia_motivo_valido
    check (motivo is null or motivo in (
      'extrato_falhou',
      'extrato_incompleto',
      'carteira_nao_conferida',
      'chave_de_outra_conta',
      'credencial_recusada',
      'gravacao_falhou'
    ));

create or replace function privado.registrar_falha_conferencia_dia(
  p_conta_emissora_id text,
  p_dia date,
  p_motivo text
)
returns privado.pagamento_conferencia_dia
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_agora timestamptz := privado.agora();
  v_row privado.pagamento_conferencia_dia;
begin
  if p_conta_emissora_id is null or btrim(p_conta_emissora_id) = '' then
    perform public.erro(422, 'conta_emissora_obrigatoria');
  end if;
  if p_dia is null or not isfinite(p_dia) then
    perform public.erro(422, 'dia_invalido');
  end if;
  if p_motivo is null or p_motivo not in (
    'extrato_falhou', 'extrato_incompleto', 'carteira_nao_conferida',
    'chave_de_outra_conta', 'credencial_recusada', 'gravacao_falhou'
  ) then
    perform public.erro(422, 'motivo_conferencia_invalido');
  end if;

  insert into privado.pagamento_conferencia_dia (
    conta_emissora_id, dia, estado, linhas_lidas, tentativas,
    proxima_tentativa_em, motivo, atualizado_em
  ) values (
    p_conta_emissora_id, p_dia, 'pendente', 0, 1,
    v_agora + interval '1 hour', p_motivo, v_agora
  )
  on conflict (conta_emissora_id, dia) do update
     set estado = 'pendente',
         tentativas = privado.pagamento_conferencia_dia.tentativas + 1,
         proxima_tentativa_em = v_agora + interval '1 hour',
         motivo = excluded.motivo,
         atualizado_em = v_agora
  returning * into v_row;

  if not exists (
    select 1
      from privado.falha_execucao f
     where f.origem = 'conferir_extrato'
       and f.codigo = 'conferencia_extrato_dia_pendente'
       and f.detalhes ->> 'dia' = p_dia::text
       and f.detalhes ->> 'motivo' = p_motivo
  ) then
    perform privado.registrar_falha_execucao(
      'conferir_extrato',
      'conferencia_extrato_dia_pendente',
      jsonb_build_object('dia', p_dia, 'motivo', p_motivo)
    );
  end if;

  return v_row;
end $$;
