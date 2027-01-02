-- Remover alguém da equipe também cancela os convites pendentes dela naquela casa.
-- · Caem os que foram para o e-mail da pessoa e os que ela enviou. Os usados, os vencidos, os de outras pessoas e os de
--   outras casas não mudam.
-- · Cancelado como no `cancelar_convite_membro`: o código passa a responder `422 convite_invalido` e o convite é apagado.
--   A guarda de dados em apuração, que já vale ao apagar, continua valendo.
-- · `convidar_membro` trava a casa e confere quem administra com ela travada.
-- · Travas na ordem do aceite e do cancelamento: a casa, depois o convite.
-- Respostas e códigos de erro das duas funções não mudam.
-- Rollback: recriar `convidar_membro` e `remover_membro` (e o comentário desta) com os blocos delas em 20261117120000,
-- só eles: o arquivo inteiro traz um aceite antigo.

-- contrato: corpo-sem-mudanca-de-superficie public.convidar_membro 0.2.165
-- contrato: corpo-sem-mudanca-de-superficie public.remover_membro 0.2.165

set local lock_timeout = '2s';

create or replace function public.convidar_membro(
  estabelecimento_id uuid,
  email              text,
  papel              public.papel_membro
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid        uuid := (select auth.uid());
  v_email      text := lower(btrim(convidar_membro.email));
  v_token      text;
  v_token_hash text;
  v_expira     timestamptz;
  v_convite    privado.convite_membro%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();
  perform privado.exigir_perfil('contratante');

  if not privado.eh_administrador(convidar_membro.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- A mesma trava do aceite, do cancelamento e da remoção. Com a casa travada, confere quem administra.
  perform 1 from public.estabelecimento e where e.id = convidar_membro.estabelecimento_id for no key update;
  if not privado.eh_administrador(convidar_membro.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  if not exists (select 1 from public.estabelecimento e where e.id = convidar_membro.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if v_email is null or v_email = '' or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    perform public.erro(422, 'campo_invalido', 'email');
  end if;

  if convidar_membro.papel is null then
    perform public.erro(422, 'campo_obrigatorio', 'papel');
  end if;

  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_token_hash := encode(sha256(convert_to(v_token, 'UTF8')), 'hex');
  v_expira := privado.agora() + interval '7 days';

  insert into privado.convite_membro (
    estabelecimento_id, email, papel, convidado_por, token_hash, expira_em, criado_em
  ) values (
    convidar_membro.estabelecimento_id, v_email, convidar_membro.papel, v_uid, v_token_hash, v_expira, privado.agora()
  )
  returning * into v_convite;

  return jsonb_build_object(
    'convite_id',         v_convite.id,
    'estabelecimento_id', v_convite.estabelecimento_id,
    'email',              v_convite.email,
    'papel',              v_convite.papel,
    'token',              v_token,
    'expira_em',          v_convite.expira_em
  );
end $$;

create or replace function public.remover_membro(
  estabelecimento_id uuid,
  membro_id          uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid      uuid := (select auth.uid());
  v_membro   public.membro_estabelecimento%rowtype;
  v_email    text;
  v_convites uuid[];
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();

  if not privado.eh_administrador(remover_membro.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- Dois administradores removendo um ao outro ao mesmo tempo passariam os dois pela contagem
  -- abaixo e zerariam os administradores. A linha trancada serializa as chamadas; a contagem
  -- que vem depois lê o que a primeira já gravou (READ COMMITTED, uma foto por comando).
  perform 1 from public.estabelecimento e where e.id = remover_membro.estabelecimento_id for no key update;

  select * into v_membro
    from public.membro_estabelecimento m
   where m.estabelecimento_id = remover_membro.estabelecimento_id
     and (m.id = remover_membro.membro_id or m.usuario_id = remover_membro.membro_id);

  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if v_membro.papel = 'administrador' then
    if (select count(*) from public.membro_estabelecimento m
         where m.estabelecimento_id = remover_membro.estabelecimento_id
           and m.papel = 'administrador') <= 1 then
      perform public.erro(422, 'ultimo_administrador');
    end if;
  end if;

  delete from public.membro_estabelecimento where id = v_membro.id;

  -- Os convites pendentes ligados a quem saiu, nesta casa. O e-mail é o do login, o mesmo que o aceite confere.
  select lower(btrim(u.email)) into v_email from auth.users u where u.id = v_membro.usuario_id;

  -- O código deixa de valer antes de a linha sair, como no cancelamento.
  with cancelados as (
    update privado.convite_membro c
       set expira_em = privado.agora() - interval '1 day'
     where c.estabelecimento_id = remover_membro.estabelecimento_id
       and c.usado_em is null
       and c.expira_em > privado.agora()
       and (c.convidado_por = v_membro.usuario_id or lower(btrim(c.email)) = v_email)
    returning c.id
  )
  select array_agg(x.id) into v_convites from cancelados x;

  delete from privado.convite_membro c where c.id = any (v_convites);

  -- "Removido" só se nenhum desses convites ainda abre.
  if exists (select 1 from privado.convite_membro c
              where c.estabelecimento_id = remover_membro.estabelecimento_id
                and c.usado_em is null
                and c.expira_em > privado.agora()
                and (c.convidado_por = v_membro.usuario_id or lower(btrim(c.email)) = v_email)) then
    raise exception 'convite_nao_cancelado';
  end if;

  return jsonb_build_object(
    'estabelecimento_id', remover_membro.estabelecimento_id,
    'membro_id',          v_membro.id,
    'usuario_id',         v_membro.usuario_id,
    'removido',           true
  );
end $$;

comment on function public.remover_membro(uuid, uuid) is
  'Remove membro do estabelecimento (RF21) e cancela os convites pendentes dele na casa. Exige administrador. Impede remoção do último administrador.';
