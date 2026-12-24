-- Cancelar a vaga poupa quem já tem a presença confirmada ou a saída registrada.
--
-- Depois da presença confirmada ninguém cancela o turno, nem a casa (20261224240000). A vaga se fecha para o resto: saem os
-- lugares abertos, os confirmados sem presença, as candidaturas e as chamadas. Quem já está no turno segue até o fim, sem
-- aviso de cancelamento. A vaga fica `preenchida`, como quando a seleção fecha com alguém confirmado, e se encerra no fim.
-- Se só resta gente com presença confirmada, não há o que cancelar: 409 posicao_nao_cancelavel, details presenca_confirmada.
-- Sem ninguém presente, nada muda: a vaga vai a `cancelada`.
--
-- A vaga que a casa fechou não volta ao ar: fica anotada em privado.vaga_fechada_pela_casa. Se quem foi poupado excluir a conta
-- ou for suspenso, o lugar não reabre e não há despacho; sem mais ninguém, a vaga vai a `cancelada`. Ela também não oferece
-- "republicar restantes". E o reenvio é o da mesma pessoa que a fechou, com a contagem daquela vez. A marca guarda o id dessa
-- pessoa e sai na higiene diária, 7 dias depois do fim do turno.
--
-- Só cancelar_vaga poupa. A exclusão e a suspensão da conta continuam cancelando tudo, como antes. Quem chama
-- cancelar_uma_posicao: com `reabrir`, a própria pessoa ou a casa num turno só (cancelar_posicao), e a exclusão e a suspensão de
-- quem trabalha; sem `reabrir`, cancelar_vaga, a exclusão e a suspensão da casa e o gatilho da vaga cancelada. Estes últimos
-- cuidam eles mesmos do estado e do texto da vaga.

select set_config('lock_timeout', '2s', true);

create table privado.vaga_fechada_pela_casa (
  vaga_id             uuid primary key references public.vaga (id) on delete cascade,
  autor_id            uuid not null,
  posicoes_canceladas integer not null,
  fechada_em          timestamptz not null default privado.agora()
);
comment on table privado.vaga_fechada_pela_casa is
  'A vaga que a casa cancelou com gente já no turno: fechada para os outros e `preenchida` até o fim. Não reabre, não republica. autor_id é o id da conta de quem fechou: sai 7 dias depois do fim do turno (privado.higienizar_tabelas).';
alter table privado.vaga_fechada_pela_casa enable row level security;
revoke all on privado.vaga_fechada_pela_casa from public, anon, authenticated, service_role;

-- Cancela a posição para fechar a vaga, ou devolve falso se a pessoa já está no turno (ou se a posição já tinha saído).
create function privado.cancelar_para_fechar_vaga(p_posicao uuid, p_autor uuid, p_motivo text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_saiu boolean;
begin
  perform set_config('frila.fechando_vaga', 'on', true);
  v_saiu := privado.cancelar_uma_posicao(p_posicao, p_autor, p_motivo, false) is not null;
  perform set_config('frila.fechando_vaga', 'off', true);
  return v_saiu;
end $$;
create function privado.resposta_da_vaga_fechada(p_vaga uuid, p_autor uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('vaga_id', g.id, 'estado', g.estado, 'posicoes_canceladas', f.posicoes_canceladas)
    from privado.vaga_fechada_pela_casa f join public.vaga g on g.id = f.vaga_id
   where f.vaga_id = p_vaga and f.autor_id = p_autor
$$;
revoke all on function privado.resposta_da_vaga_fechada(uuid, uuid) from public, anon, authenticated, service_role;
revoke all on function privado.cancelar_para_fechar_vaga(uuid, uuid, text) from public, anon, authenticated, service_role;

do $troca$
declare
  v_def text;
  v_par text[];
begin
  v_def := pg_get_functiondef('privado.cancelar_uma_posicao(uuid,uuid,text,boolean)'::regprocedure);
  foreach v_par slice 1 in array array[
    [$a$  -- `reabrir` fora da exclusão de conta é o cancelamento pedido por uma das partes (cancelar_posicao).
  if reabrir and coalesce($a$, $b$  -- `reabrir` fora da exclusão de conta é o cancelamento pedido por uma das partes (cancelar_posicao): recebe a recusa.
  -- cancelar_vaga (frila.fechando_vaga) pula a posição. A exclusão e a suspensão da conta não passam por aqui.
  if (reabrir or coalesce(current_setting('frila.fechando_vaga', true), 'off') = 'on') and coalesce($b$],
    [$a$      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
$a$, $b$      if not reabrir then
        return null;
      end if;
      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
$b$],
    [$a$  if reabrir and v_pos.inicio_em > v_agora
     and v_estado_vaga in ('publicada', 'preenchida') then
$a$, $b$  if reabrir and v_pos.inicio_em > v_agora and v_estado_vaga in ('publicada', 'preenchida')
     and exists (select 1 from privado.vaga_fechada_pela_casa f where f.vaga_id = v_pos.vaga_id) then
    -- A casa já fechou esta vaga, e quem foi poupado excluiu a conta ou foi suspenso: o lugar não reabre. Sem mais ninguém, ela
    -- acabou.
    update public.vaga g set estado = 'cancelada'
     where g.id = v_pos.vaga_id
       and not exists (select 1 from public.posicao p where p.vaga_id = g.id and p.estado = 'confirmada');
  elsif reabrir and v_pos.inicio_em > v_agora
     and v_estado_vaga in ('publicada', 'preenchida') then
$b$]] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'cancelar_uma_posicao mudou perto de: %', left(v_par[1], 60);
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('public.cancelar_vaga(uuid,text)'::regprocedure);
  foreach v_par slice 1 in array array[
    [$a$  -- Curto-circuito idempotente (0.2.35, decisão pVvubZJy): reenvio após queda de rede pelo MESMO autor
$a$, $b$  -- Reenvio de quem fechou a vaga com gente no turno: a resposta daquela vez, com o estado de agora.
  v_fechada := privado.resposta_da_vaga_fechada(v.id, v_uid);
  if v_fechada is not null then
    return v_fechada;
  end if;

  -- Curto-circuito idempotente (0.2.35, decisão pVvubZJy): reenvio após queda de rede pelo MESMO autor
$b$],
    [$a$    perform privado.cancelar_uma_posicao(v_pos, v_uid, v_motivo, false);
    v_confirmadas := v_confirmadas + 1;
$a$, $b$    if privado.cancelar_para_fechar_vaga(v_pos, v_uid, v_motivo) then
      v_confirmadas := v_confirmadas + 1;
    end if;
$b$],
    [$a$  v_confirmadas int := 0;
$a$, $b$  v_confirmadas int := 0;
  v_fechada     jsonb;
$b$],
    [$a$  select * into v from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;
$a$, $b$  select * into v from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;

  -- Dois envios da mesma pessoa ao mesmo tempo: o outro fechou a vaga enquanto este esperava.
  v_fechada := privado.resposta_da_vaga_fechada(v.id, v_uid);
  if v_fechada is not null then
    return v_fechada;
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
      if privado.cancelar_para_fechar_vaga(v_pos, v_uid, v_motivo) then
        v_confirmadas := v_confirmadas + 1;
      end if;
    end loop;

    if v_abertas + v_confirmadas = 0 then
      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
    end if;

    insert into privado.vaga_fechada_pela_casa (vaga_id, autor_id, posicoes_canceladas) values (v.id, v_uid, v_abertas + v_confirmadas);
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

  -- "Republicar restantes" trata a vaga que a casa fechou como a cancelada.
  v_def := pg_get_functiondef('privado.republicacao_da_selecao(uuid)'::regprocedure);
  v_par := array[$a$  if v_vaga.estado = 'cancelada' then
$a$, $b$  if v_vaga.estado = 'cancelada' or exists (select 1 from privado.vaga_fechada_pela_casa f where f.vaga_id = v_vaga.id) then
$b$];
  if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
    raise exception 'republicacao_da_selecao mudou';
  end if;
  execute replace(v_def, v_par[1], v_par[2]);

  v_def := pg_get_functiondef('privado.higienizar_tabelas()'::regprocedure);
  v_par := array[$a$  return jsonb_build_object(
    'cron_job_run_details',$a$, $b$  -- A marca da vaga que a casa fechou só serve até o fim do turno.
  delete from privado.vaga_fechada_pela_casa f using public.vaga g
   where g.id = f.vaga_id and g.fim_em < privado.agora() - interval '7 days';

  return jsonb_build_object(
    'cron_job_run_details',$b$];
  if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
    raise exception 'higienizar_tabelas mudou';
  end if;
  execute replace(v_def, v_par[1], v_par[2]);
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
