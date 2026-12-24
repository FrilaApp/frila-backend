-- Cancelar a vaga poupa quem já tem a presença confirmada ou a saída registrada.
--
-- Depois da presença confirmada ninguém cancela o turno, nem a casa (20261224240000). A vaga se fecha para o resto: saem os
-- lugares abertos, os confirmados sem presença, as candidaturas e as chamadas. Quem já está no turno segue até o fim, sem
-- aviso de cancelamento. A vaga fica `preenchida`, como quando a seleção fecha com alguém confirmado, e se encerra no fim.
-- Se só resta gente com presença confirmada, não há o que cancelar: 409 posicao_nao_cancelavel, details presenca_confirmada.
-- O reenvio pela mesma pessoa continua respondendo 200. Sem ninguém presente, nada muda: a vaga vai a `cancelada`.
--
-- A conferência fica em cancelar_uma_posicao, com o turno travado depois da posição, na ordem de sempre. A exclusão e a
-- suspensão da conta não mudam.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_def text;
  v_par text[];
begin
  v_def := pg_get_functiondef('privado.cancelar_uma_posicao(uuid,uuid,text,boolean)'::regprocedure);
  foreach v_par slice 1 in array array[
    [$a$  -- `reabrir` fora da exclusão de conta é o cancelamento pedido por uma das partes (cancelar_posicao).
  if reabrir and coalesce($a$, $b$  -- Fora da exclusão e da suspensão da conta, com a presença confirmada: a parte que pede (cancelar_posicao, `reabrir`) recebe a
  -- recusa; o laço de cancelar_vaga pula a posição.
  if coalesce($b$],
    [$a$      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
$a$, $b$      if not reabrir then
        return null;
      end if;
      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
$b$]] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'cancelar_uma_posicao mudou perto de: %', left(v_par[1], 60);
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('public.cancelar_vaga(uuid,text)'::regprocedure);
  foreach v_par slice 1 in array array[
    [$a$    perform privado.cancelar_uma_posicao(v_pos, v_uid, v_motivo, false);
    v_confirmadas := v_confirmadas + 1;
$a$, $b$    if privado.cancelar_uma_posicao(v_pos, v_uid, v_motivo, false) is not null then
      v_confirmadas := v_confirmadas + 1;
    end if;
$b$],
    [$a$  get diagnostics v_abertas = row_count;
$a$, $b$  get diagnostics v_abertas = row_count;

  -- Alguém já está no turno: a vaga se fecha para os outros e fica `preenchida` até o fim.
  if exists (select 1 from public.posicao p join public.turno t on t.posicao_id = p.id
              where p.vaga_id = v.id and p.estado = 'confirmada' and (t.verificacao = 'verificado' or t.checkout_em is not null)) then
    -- A confirmada que entrou no meio, como em vaga_cancelada_recolhe_confirmadas: só a de turno futuro, por id.
    for v_pos in select p.id from public.posicao p
                  where p.vaga_id = v.id and p.estado = 'confirmada' and p.inicio_em > privado.agora()
                  order by p.id
    loop
      if privado.cancelar_uma_posicao(v_pos, v_uid, v_motivo, false) is not null then
        v_confirmadas := v_confirmadas + 1;
      end if;
    end loop;

    if v_abertas + v_confirmadas = 0 then
      -- Nada a cancelar. O reenvio de quem já fechou a vaga responde como da primeira vez.
      if not exists (select 1 from privado.auditoria_ciclo a join public.posicao p on p.id = a.entidade_id
                      where a.entidade = 'posicao' and a.estado_novo = 'cancelada' and a.autor_id = v_uid and p.vaga_id = v.id) then
        perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
      end if;
      select count(*) into v_abertas from public.posicao p where p.vaga_id = v.id and p.estado = 'cancelada';
    end if;

    update public.candidatura c
       set estado = 'expirada'
      from public.posicao x
     where x.id = c.posicao_id and x.vaga_id = v.id and c.estado = 'pendente';
    perform privado.fechar_chamadas_da_vaga(v.id);
    update public.vaga g set estado = 'preenchida' where g.id = v.id and g.estado <> 'preenchida';

    return jsonb_build_object(
      'vaga_id',             v.id,
      'estado',              'preenchida',
      'posicoes_canceladas', v_abertas + v_confirmadas);
  end if;
$b$]] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'cancelar_vaga mudou perto de: %', left(v_par[1], 60);
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $troca$;

-- O que o gatilho da vaga cancelada fazia com as chamadas, agora também para a vaga que se fecha com alguém no turno.
create function privado.fechar_chamadas_da_vaga(p_vaga uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  r       record;
begin
  -- Por id, como o resto das travas de chamada. Uma chamada que outra transação segura (uma
  -- recusa em curso, por exemplo) é esperada e relida: se já não estiver aberta, fica como está.
  for r in
    select c.id, p.usuario_id as prof_usuario_id
      from public.chamada c
      join public.profissional p on p.id = c.profissional_id
     where c.vaga_id = p_vaga
       and c.estado = 'aberta'
       and c.expira_em > v_agora
     order by c.id
       for update of c
  loop
    update public.chamada c
       set estado = 'encerrada',
           respondida_em = coalesce(c.respondida_em, v_agora)
     where c.id = r.id;

    perform privado.notificar(r.prof_usuario_id, 'chamada_cancelada', r.id,
      jsonb_build_object('chamada_id', r.id, 'vaga_id', p_vaga));
  end loop;
end $$;
revoke all on function privado.fechar_chamadas_da_vaga(uuid) from public, anon, authenticated, service_role;

create or replace function privado.vaga_cancelada_fecha_chamadas()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.fechar_chamadas_da_vaga(new.id);
  return null;
end $$;
