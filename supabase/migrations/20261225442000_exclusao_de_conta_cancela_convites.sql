-- Excluir a conta também cancela os convites pendentes ligados à pessoa nas casas dela que continuam com gente.
-- · Caem os que ela enviou e os enviados para o e-mail dela. Na casa que fica sem ninguém nada muda: os convites vencem.
-- · O trecho entra depois das travas que a exclusão já tem (as casas primeiro, em ordem de id), antes de tirar a pessoa das
--   equipes. A casa antes do convite, sem espera: ocupada por outra transação, a exclusão para inteira e se repete.
-- · A guarda de dados em apuração vale igual, e a exclusão não depende de o convite guardado poder sair.
-- · A troca é sobre o texto em vigor de `privado.excluir_conta`: se o trecho não aparecer exatamente uma vez, se algo além
--   dele mudar, ou se dono, permissões, security definer ou search_path mudarem, a migração para.
-- Volta: supabase/operacao/voltar-convites-na-exclusao-de-conta.sql

set local lock_timeout = '2s';

do $exclusao$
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
  c_antes  constant text := c_linha;
  c_depois constant text := c_bloco || c_linha;
  v_def    text := pg_get_functiondef(c_funcao);
  v_ficha  text;
begin
  if position(c_bloco in v_def) > 0 then
    raise exception 'excluir_conta: a troca já está aplicada';
  end if;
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
end $exclusao$;
