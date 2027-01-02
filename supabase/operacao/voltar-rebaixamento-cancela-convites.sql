-- Volta de 20261225441000: devolve `remover_membro`, `transferir_administracao` e o aceite ao que eram e apaga
-- `privado.cancelar_convites_da_pessoa`. Convite já cancelado não volta.
-- Com a exclusão de conta (20261225442000) aplicada, rodar ANTES supabase/operacao/voltar-convites-na-exclusao-de-conta.sql:
-- sem isso, esta volta para com erro e não muda nada.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-rebaixamento-cancela-convites.sql
begin;
select set_config('lock_timeout', '2s', true);

do $guarda$
declare v_usam text;
begin
  select string_agg(p.oid::regprocedure::text, ', ') into v_usam
    from pg_proc p
   where p.prosrc like '%cancelar_convites_da_pessoa%'
     and p.oid not in ('public.remover_membro(uuid,uuid)'::regprocedure, 'public.aceitar_convite_membro(text)'::regprocedure,
                       'privado.cancelar_convites_da_pessoa(uuid,uuid,public.papel_membro)'::regprocedure);
  if v_usam is not null then
    raise exception 'volta recusada: % ainda usa cancelar_convites_da_pessoa. Volte antes a exclusão de conta.', v_usam;
  end if;
end $guarda$;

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

do $aceite$
declare
  c_funcao constant regprocedure := 'public.aceitar_convite_membro(text)';
  c_antes  constant text := E'perform public.erro(422, \'ultimo_administrador\');\n    end if;\n';
  c_depois constant text := c_antes
    || E'    perform privado.cancelar_convites_da_pessoa(v_convite.estabelecimento_id, v_uid, \'administrador\');\n';
  v_def    text := pg_get_functiondef(c_funcao);
  v_ficha  text;
begin
  if length(v_def) - length(replace(v_def, c_depois, '')) is distinct from length(c_depois) then
    raise exception 'aceitar_convite_membro: o trecho a tirar não está uma vez só';
  end if;
  select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proconfig, p.proacl) into v_ficha from pg_proc p where p.oid = c_funcao;
  execute replace(v_def, c_depois, c_antes);
  if pg_get_functiondef(c_funcao) is distinct from replace(v_def, c_depois, c_antes) then
    raise exception 'aceitar_convite_membro: mudou mais do que o trecho';
  end if;
  if (select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proconfig, p.proacl) from pg_proc p where p.oid = c_funcao) is distinct from v_ficha then
    raise exception 'aceitar_convite_membro: dono, permissões ou configuração mudaram';
  end if;
end $aceite$;

drop function privado.cancelar_convites_da_pessoa(uuid, uuid, public.papel_membro);

commit;
