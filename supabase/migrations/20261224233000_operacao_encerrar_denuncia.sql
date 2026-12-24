-- A equipe encerra uma denúncia analisada, sem precisar anular a falta nem ocultar conteúdo.
--
-- Até aqui a denúncia só se encerrava como efeito de outra ação (anular a falta, moderar a vaga ou o texto). A análise que
-- termina sem nenhuma delas também precisa de fim: o prazo para de correr e a falta suspensa pela denúncia volta a contar
-- (20261224160000, pelo gatilho).
--
-- Quem denunciou lê `resultado`: ele leva um texto fixo. A justificativa da equipe fica na linha de auditoria, que não aponta
-- a casa, o turno nem a pessoa denunciada, só o protocolo da denúncia.

create function privado.operacao_encerrar_denuncia(ocorrencia_id uuid, justificativa text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_just  text := pg_catalog.btrim(operacao_encerrar_denuncia.justificativa);
  v_op    uuid := operacao_encerrar_denuncia.operador_id;
  v_agora timestamptz := privado.agora();
  v_d     public.ocorrencia%rowtype;
  v_audit uuid;
begin
  if operacao_encerrar_denuncia.ocorrencia_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  if v_just is null or v_just = '' then
    perform public.erro(422, 'campo_obrigatorio', 'justificativa');
  end if;
  if pg_catalog.length(v_just) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  perform privado.operacao_exigir_operador(v_op, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = v_op) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;

  select * into v_d from public.ocorrencia o where o.id = operacao_encerrar_denuncia.ocorrencia_id and o.tipo = 'denuncia' for update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  -- Quem denunciou, foi denunciado ou é da casa denunciada não encerra a denúncia.
  if v_op in (v_d.autor_id, v_d.usuario_id)
     or exists (select 1 from public.membro_estabelecimento m where m.usuario_id = v_op and m.estabelecimento_id = v_d.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;

  if v_d.resolvido_em is not null then
    return jsonb_build_object('ocorrencia_id', v_d.id, 'ja_estava_encerrada', true, 'encerrada_em', v_d.resolvido_em, 'auditoria_id', null);
  end if;

  update public.ocorrencia o
     set resolvido_em = v_agora, resultado = 'Denúncia analisada e encerrada pela Equipe Frila.'
   where o.id = v_d.id;

  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, 'Encerramento da denúncia ' || v_d.id || ': ' || v_just, v_agora, v_agora,
          'Denúncia encerrada pela Equipe Frila via procedimento operacional.')
  returning id into v_audit;

  return jsonb_build_object('ocorrencia_id', v_d.id, 'ja_estava_encerrada', false, 'encerrada_em', v_agora, 'auditoria_id', v_audit);
end $$;
comment on function privado.operacao_encerrar_denuncia(uuid, text, uuid) is
  'Encerra uma denúncia analisada pela Equipe Frila. Exige operador da equipe sem relação com o caso e justificativa de 10 letras ou mais. A falta que a denúncia suspendia volta a contar. Não avisa ninguém. Repetir não muda nada.';
revoke all on function privado.operacao_encerrar_denuncia(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.operacao_encerrar_denuncia(uuid, text, uuid) to service_role;
