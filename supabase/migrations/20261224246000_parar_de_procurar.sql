-- A casa pode parar de procurar gente para uma vaga: fecham-se só os lugares vazios.
--
-- public.parar_de_procurar(vaga_id), antes ou depois do início: saem os lugares abertos, as candidaturas pendentes e as chamadas
-- abertas. Quem já aceitou não muda: segue no turno e, se não vier, vale o caminho do atraso, com a falta. Com alguém confirmado a
-- vaga fica `preenchida`; sem ninguém, `encerrada`.
--
-- A decisão fica gravada em vaga.busca_encerrada_em. Com ela, nenhum lugar reabre, saia quem sair: nem no cancelamento de um turno,
-- nem na exclusão ou suspensão de quem trabalha, nem na reabertura por atraso. Se a última pessoa sair antes do início, a vaga se
-- encerra. Repetir o pedido responde igual. A casa que exclui a conta perde na mesma hora também o texto dessa vaga encerrada.
--
-- A vaga é travada antes dos lugares, como em candidatar: o aceite que chega junto vale, ou lê a vaga já fechada.

select set_config('lock_timeout', '2s', true);

alter table public.vaga add column busca_encerrada_em timestamptz;
comment on column public.vaga.busca_encerrada_em is
  'Quando a casa parou de procurar gente para esta vaga (parar_de_procurar). Preenchida, nenhum lugar reabre.';

-- O que o gatilho da vaga cancelada fazia com as chamadas, agora também para a vaga que parou de procurar.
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

create function public.parar_de_procurar(vaga_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
#variable_conflict use_column
declare
  v_uid  uuid := (select auth.uid());
  v      public.vaga%rowtype;
  v_cand record;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();
  perform privado.exigir_perfil('contratante');
  if parar_de_procurar.vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;

  select * into v from public.vaga g where g.id = parar_de_procurar.vaga_id;
  if not found or not privado.eh_membro(v.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v from public.vaga g where g.id = parar_de_procurar.vaga_id for update;
  if v.busca_encerrada_em is null then
    if v.estado not in ('publicada', 'preenchida') or v.fim_em <= privado.agora() then
      perform public.erro(409, 'vaga_encerrada');
    end if;

    for v_cand in
      select c.id, r.usuario_id
        from public.candidatura c
        join public.posicao x on x.id = c.posicao_id
        join public.profissional r on r.id = c.profissional_id
       where x.vaga_id = v.id and c.estado = 'pendente'
       order by c.id
    loop
      update public.candidatura c set estado = 'expirada' where c.id = v_cand.id;
      perform privado.notificar(v_cand.usuario_id, 'selecao_encerrada', v.id, jsonb_build_object('vaga_id', v.id));
    end loop;

    update public.posicao p set estado = 'cancelada' where p.vaga_id = v.id and p.estado = 'aberta';
    perform privado.fechar_chamadas_da_vaga(v.id);

    update public.vaga g
       set busca_encerrada_em = privado.agora(),
           estado = case when exists (select 1 from public.posicao p where p.vaga_id = g.id and p.estado = 'confirmada')
                         then 'preenchida'::public.estado_vaga else 'encerrada'::public.estado_vaga end
     where g.id = v.id
    returning * into v;
  end if;

  return jsonb_build_object('vaga_id', v.id, 'estado', v.estado, 'busca_encerrada_em', v.busca_encerrada_em);
end $$;
comment on function public.parar_de_procurar(uuid) is
  'A casa para de procurar gente para a vaga: fecha os lugares vazios, as candidaturas e as chamadas, e nenhum lugar reabre. Quem já aceitou não muda.';
revoke all on function public.parar_de_procurar(uuid) from public, anon;
grant execute on function public.parar_de_procurar(uuid) to authenticated, service_role;

do $troca$
declare
  v_par text[];
  v_def text;
begin
  foreach v_par slice 1 in array array[
    ['privado.cancelar_uma_posicao(uuid,uuid,text,boolean)', $a$  if reabrir and v_pos.inicio_em > v_agora
     and v_estado_vaga in ('publicada', 'preenchida') then
$a$, $b$  if reabrir and v_pos.inicio_em > v_agora and v_estado_vaga in ('publicada', 'preenchida')
     and exists (select 1 from public.vaga g where g.id = v_pos.vaga_id and g.busca_encerrada_em is not null) then
    -- A casa parou de procurar: o lugar não reabre. Sem mais ninguém, a vaga acabou.
    update public.vaga g set estado = 'encerrada'
     where g.id = v_pos.vaga_id
       and not exists (select 1 from public.posicao p where p.vaga_id = g.id and p.estado = 'confirmada');
  elsif reabrir and v_pos.inicio_em > v_agora
     and v_estado_vaga in ('publicada', 'preenchida') then
$b$],
    ['public.reabrir_por_atraso(uuid)', $a$  if v_agora < v_pos.fim_em - interval '1 hour' then
    insert into public.posicao$a$, $b$  -- Nem quando a casa já parou de procurar (parar_de_procurar), relido com a vaga travada.
  perform 1 from public.vaga g where g.id = v_pos.vaga_id for no key update;
  if v_agora < v_pos.fim_em - interval '1 hour'
     and not exists (select 1 from public.vaga g where g.id = v_pos.vaga_id and g.busca_encerrada_em is not null) then
    insert into public.posicao$b$],
    ['public.painel_estabelecimento(uuid,timestamptz,timestamptz)', $a$           'estado', v.estado,
$a$, $b$           'estado', v.estado,
           -- Quantos lugares ainda estão em oferta, pela regra de Vaga.posicoes_abertas, e quando a casa parou de procurar.
           'posicoes_abertas', privado.posicoes_candidataveis(v.id, v_agora),
           'busca_encerrada_em', v.busca_encerrada_em,
$b$],
    ['privado.excluir_conta(uuid)', $a$         and g.estado in ('publicada', 'preenchida')
       order by g.id
         for update;$a$, $b$         and (g.estado in ('publicada', 'preenchida') or (g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora))
       order by g.id
         for update;$b$],
    ['privado.excluir_conta(uuid)', $a$       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');
$a$, $b$       where g.estabelecimento_id = v_estab
         and g.estado in ('publicada', 'preenchida');

      -- A vaga que a casa parou de procurar e ficou sem ninguém antes do início perde o texto na mesma hora.
      update public.vaga g
         set local = '[removido por exclusão de conta]', responsavel_local = '[removido por exclusão de conta]', traje = null, observacoes = null
       where g.estabelecimento_id = v_estab
         and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora;
$b$],
    ['privado.republicacao_da_selecao(uuid)', $a$  if v_sobras <= 0 then
$a$, $b$  if v_sobras <= 0 or v_vaga.busca_encerrada_em is not null then
$b$]] loop
    v_def := pg_get_functiondef(v_par[1]::regprocedure);
    if length(v_def) - length(replace(v_def, v_par[2], '')) <> length(v_par[2]) then
      raise exception '% mudou: confira onde entra a busca encerrada', v_par[1];
    end if;
    execute replace(v_def, v_par[2], v_par[3]);
  end loop;
end $troca$;
