-- Volta de 20261225442000: devolve `privado.excluir_conta` ao texto de antes, pela troca inversa. Convite já cancelado não volta.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-convites-na-exclusao-de-conta.sql
begin;
select set_config('lock_timeout', '2s', true);

do $volta$
declare
  c_funcao constant regprocedure := 'privado.excluir_conta(uuid)';
  c_linha  constant text := E'    delete from public.membro_estabelecimento where usuario_id = v_uid;\n';
  c_bloco  constant text := E'    -- Nas casas que continuam com gente, os convites pendentes ligados à pessoa são cancelados, como na remoção.\n'
    || E'    -- A casa antes do convite, na mesma ordem das primeiras travas, e sem esperar por outra transação.\n'
    || E'    for v_estab in\n'
    || E'      select m.estabelecimento_id from public.membro_estabelecimento m\n'
    || E'       where m.usuario_id = v_uid\n'
    || E'         and exists (select 1 from public.membro_estabelecimento x\n'
    || E'                      where x.estabelecimento_id = m.estabelecimento_id and x.usuario_id <> v_uid)\n'
    || E'       order by m.estabelecimento_id\n'
    || E'    loop\n'
    || E'      perform 1 from public.estabelecimento e where e.id = v_estab for no key update nowait;\n'
    || E'      perform privado.cancelar_convites_da_pessoa(v_estab, v_uid);\n'
    || E'    end loop;\n';
  c_antes  constant text := c_bloco || c_linha;
  c_depois constant text := c_linha;
  v_def    text := pg_get_functiondef(c_funcao);
  v_ficha  text;
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) is distinct from length(c_antes) then
    raise exception 'excluir_conta: o trecho esperado não está uma vez só';
  end if;
  select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proparallel, p.prorettype, p.proargtypes, p.proconfig, p.proacl)
    into v_ficha from pg_proc p where p.oid = c_funcao;
  execute replace(v_def, c_antes, c_depois);
  if pg_get_functiondef(c_funcao) is distinct from replace(v_def, c_antes, c_depois)
     or replace(pg_get_functiondef(c_funcao), c_depois, c_antes) is distinct from v_def then
    raise exception 'excluir_conta: mudou mais do que o trecho';
  end if;
  if (select concat_ws('|', p.proowner, p.prosecdef, p.provolatile, p.proparallel, p.prorettype, p.proargtypes, p.proconfig, p.proacl)
        from pg_proc p where p.oid = c_funcao) is distinct from v_ficha then
    raise exception 'excluir_conta: dono, permissões, security definer ou search_path mudaram';
  end if;
end $volta$;

commit;
