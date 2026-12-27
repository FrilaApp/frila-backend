-- O convite da casa que ainda não foi aceito se cancela (contrato 0.2.158).
-- · `convites_do_estabelecimento`: os pendentes, para quem administra. Sem o token, que o banco não guarda.
-- · Cancelado, o código deixa de valer sempre.
-- · `cancelar_convite_membro`: só quem pode convidar. O convite é apagado, com o e-mail do convidado; o código dele
--   passa a responder `422 convite_invalido`. A guarda de dados em apuração, que já vale ao apagar, continua valendo.
-- · Travas na ordem do aceite (a casa, depois o convite): ou a pessoa entrou, ou o convite foi cancelado, nunca os dois.
-- Rollback: drop function public.cancelar_convite_membro(uuid); drop function public.convites_do_estabelecimento(uuid);

select set_config('lock_timeout', '2s', true);

create function public.convites_do_estabelecimento(estabelecimento_id uuid)
returns jsonb
language plpgsql
-- volatile como membros_do_estabelecimento: as conferências que ela chama são voláteis. Por GET, o PostgREST a roda só para leitura.
volatile
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();
  perform privado.exigir_perfil('contratante');
  if not privado.eh_administrador(convites_do_estabelecimento.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  return (select coalesce(jsonb_agg(jsonb_build_object(
                   'convite_id', c.id, 'email', c.email, 'papel', c.papel, 'criado_em', c.criado_em, 'expira_em', c.expira_em)
                 order by c.criado_em desc, c.id), '[]'::jsonb)
            from privado.convite_membro c
           where c.estabelecimento_id = convites_do_estabelecimento.estabelecimento_id
             and c.usado_em is null and c.expira_em > privado.agora());
end $$;
comment on function public.convites_do_estabelecimento(uuid) is
  'Os convites pendentes da casa (nem usados, nem vencidos), para quem a administra. Sem o token.';
revoke all on function public.convites_do_estabelecimento(uuid) from public, anon;
grant execute on function public.convites_do_estabelecimento(uuid) to authenticated;

create function public.cancelar_convite_membro(convite_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := (select auth.uid());
  v_casa    uuid;
  v_convite privado.convite_membro%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();
  perform privado.exigir_perfil('contratante');

  -- Quem não é da casa não descobre se o convite existe.
  select c.estabelecimento_id into v_casa
    from privado.convite_membro c
   where c.id = cancelar_convite_membro.convite_id;
  if v_casa is null or not exists (select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v_casa and m.usuario_id = v_uid) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- A mesma ordem de travas do aceite: a casa, depois o convite. O que se confere daqui para baixo não muda até o fim.
  perform 1 from public.estabelecimento e where e.id = v_casa for no key update;
  if not privado.eh_administrador(v_casa) then
    perform public.erro(403, 'sem_permissao');
  end if;

  select * into v_convite
    from privado.convite_membro c
   where c.id = cancelar_convite_membro.convite_id
     for update;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;
  if v_convite.usado_em is not null then
    perform public.erro(409, 'convite_ja_aceito');
  end if;
  if v_convite.expira_em <= privado.agora() then
    perform public.erro(409, 'convite_expirado');
  end if;

  -- O código deixa de valer antes de a linha sair. Um dia para trás: vale também para o aceite que já tinha começado,
  -- porque ele compara o prazo com a hora em que começou.
  update privado.convite_membro c set expira_em = privado.agora() - interval '1 day' where c.id = v_convite.id;
  delete from privado.convite_membro c where c.id = v_convite.id;
  -- "Cancelado" só se o convite de fato não abre mais.
  if exists (select 1 from privado.convite_membro c
              where c.id = v_convite.id and c.usado_em is null and c.expira_em > privado.agora()) then
    raise exception 'convite_nao_cancelado';
  end if;

  return jsonb_build_object('convite_id', v_convite.id, 'cancelado', true);
end $$;
comment on function public.cancelar_convite_membro(uuid) is
  'Cancela um convite pendente e apaga o e-mail do convidado. Só o administrador da casa.';
revoke all on function public.cancelar_convite_membro(uuid) from public, anon;
grant execute on function public.cancelar_convite_membro(uuid) to authenticated;
