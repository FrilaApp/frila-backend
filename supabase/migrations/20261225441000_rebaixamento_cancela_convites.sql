-- Quem deixa de administrar a casa também não deixa convite pendente, e quem administra é conferido com a casa travada.
-- · Ao aceitar um convite que troca administrador por operador, caem, só naquela casa, os convites pendentes que a pessoa
--   enviou e os de administrador para o e-mail dela.
-- · `remover_membro` e `transferir_administracao` conferem quem administra com a casa travada.
-- · O cancelamento que `remover_membro` fazia passa para `privado.cancelar_convites_da_pessoa`, usado pelos dois caminhos.
-- Respostas e códigos de erro não mudam.
-- Rollback: supabase/operacao/voltar-rebaixamento-cancela-convites.sql. A volta da exclusão de conta (20261225442000), que usa
-- privado.cancelar_convites_da_pessoa, vem ANTES desta; a volta desta para com erro enquanto outra função a usar.

-- contrato: corpo-sem-mudanca-de-superficie public.aceitar_convite_membro 0.2.165
-- contrato: corpo-sem-mudanca-de-superficie public.remover_membro 0.2.165
-- contrato: corpo-sem-mudanca-de-superficie public.transferir_administracao 0.2.165

set local lock_timeout = '2s';

-- Quem chama já travou a casa: a ordem é sempre a casa, depois o convite.
-- p_papel_para_ela nulo: todos os convites para o e-mail da pessoa; com papel: só os daquele papel. Os que ela enviou caem sempre.
create function privado.cancelar_convites_da_pessoa(p_casa uuid, p_usuario uuid, p_papel_para_ela public.papel_membro default null)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_email    text;
  v_convites uuid[];
begin
  -- O e-mail do login, o mesmo que o aceite confere.
  select lower(btrim(u.email)) into v_email from auth.users u where u.id = p_usuario;

  -- O código deixa de valer antes de a linha sair, como no cancelamento.
  with cancelados as (
    update privado.convite_membro c
       set expira_em = privado.agora() - interval '1 day'
     where c.estabelecimento_id = p_casa
       and c.usado_em is null
       and c.expira_em > privado.agora()
       and (c.convidado_por = p_usuario
            or (lower(btrim(c.email)) = v_email and (p_papel_para_ela is null or c.papel = p_papel_para_ela)))
    returning c.id
  )
  select array_agg(x.id) into v_convites from cancelados x;

  delete from privado.convite_membro c where c.id = any (v_convites);

  -- Só segue se nenhum desses convites ainda abre.
  if exists (select 1 from privado.convite_membro c
              where c.estabelecimento_id = p_casa
                and c.usado_em is null
                and c.expira_em > privado.agora()
                and (c.convidado_por = p_usuario
                     or (lower(btrim(c.email)) = v_email and (p_papel_para_ela is null or c.papel = p_papel_para_ela)))) then
    raise exception 'convite_nao_cancelado';
  end if;
end $$;
comment on function privado.cancelar_convites_da_pessoa(uuid, uuid, public.papel_membro) is
  'Cancela os convites pendentes de uma casa enviados pela pessoa e os enviados para o e-mail dela. Quem chama já travou a casa.';
revoke all on function privado.cancelar_convites_da_pessoa(uuid, uuid, public.papel_membro) from public, anon, authenticated;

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
  v_uid    uuid := (select auth.uid());
  v_membro public.membro_estabelecimento%rowtype;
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

  -- Com a casa travada, confere quem administra.
  if not privado.eh_administrador(remover_membro.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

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

  perform privado.cancelar_convites_da_pessoa(remover_membro.estabelecimento_id, v_membro.usuario_id);

  return jsonb_build_object(
    'estabelecimento_id', remover_membro.estabelecimento_id,
    'membro_id',          v_membro.id,
    'usuario_id',         v_membro.usuario_id,
    'removido',           true
  );
end $$;

create or replace function public.transferir_administracao(
  estabelecimento_id uuid,
  novo_admin_id      uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := (select auth.uid());
  v_novo public.membro_estabelecimento%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_conta_ativa();

  if not privado.eh_administrador(transferir_administracao.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- A mesma trava da remoção e do convite. Com a casa travada, confere quem administra.
  perform 1 from public.estabelecimento e where e.id = transferir_administracao.estabelecimento_id for no key update;
  if not privado.eh_administrador(transferir_administracao.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  select * into v_novo
    from public.membro_estabelecimento m
   where m.estabelecimento_id = transferir_administracao.estabelecimento_id
     and (m.id = transferir_administracao.novo_admin_id or m.usuario_id = transferir_administracao.novo_admin_id);

  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  update public.membro_estabelecimento
     set papel = 'administrador'
   where id = v_novo.id
  returning * into v_novo;

  return jsonb_build_object(
    'estabelecimento_id',    transferir_administracao.estabelecimento_id,
    'novo_admin_id',         v_novo.id,
    'novo_admin_usuario_id', v_novo.usuario_id,
    'papel',                 v_novo.papel
  );
end $$;

-- O aceite já tem ajuste aplicado por cima do texto original: a troca é sobre o texto em vigor. Se o trecho não aparecer
-- exatamente uma vez, ou se algo além dele mudar, a migração para.
do $aceite$
declare
  c_funcao constant regprocedure := 'public.aceitar_convite_membro(text)';
  c_antes  constant text := E'perform public.erro(422, \'ultimo_administrador\');\n    end if;\n';
  c_depois constant text := c_antes
    || E'    perform privado.cancelar_convites_da_pessoa(v_convite.estabelecimento_id, v_uid, \'administrador\');\n';
  v_def    text := pg_get_functiondef(c_funcao);
  v_ficha  text;
begin
  if position(c_depois in v_def) > 0 then
    raise exception 'aceitar_convite_membro: a troca já está aplicada';
  end if;
  if length(v_def) - length(replace(v_def, c_antes, '')) is distinct from length(c_antes) then
    raise exception 'aceitar_convite_membro: o trecho esperado não está uma vez só';
  end if;
  select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proconfig, p.proacl) into v_ficha from pg_proc p where p.oid = c_funcao;
  execute replace(v_def, c_antes, c_depois);
  if replace(pg_get_functiondef(c_funcao), c_depois, c_antes) is distinct from v_def then
    raise exception 'aceitar_convite_membro: mudou mais do que o trecho';
  end if;
  if (select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proconfig, p.proacl) from pg_proc p where p.oid = c_funcao) is distinct from v_ficha then
    raise exception 'aceitar_convite_membro: dono, permissões ou configuração mudaram';
  end if;
end $aceite$;
