-- Volta de 20261225426000_equipe_ve_o_texto_do_perfil.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Depois, apague a linha da migração em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

do $ajuste$
declare
  c_antes  constant text := $a$     where p.id = coalesce(v_ref, (select q.id from public.profissional q where q.usuario_id = o.usuario_id))
       and nullif(btrim(t.texto), '') is not null;$a$;
  c_depois constant text := $b$     where p.id = v_ref and nullif(btrim(t.texto), '') is not null;$b$;
  v_def    text := pg_get_functiondef('privado.equipe_conteudo(uuid)'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'equipe_conteudo: o trecho esperado não está uma vez só';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;
