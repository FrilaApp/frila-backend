-- A equipe vê o texto de perfil a julgar, também quando ele está no ar.
--
-- 1. Sem retirada, o perfil é o da conta denunciada. Os campos e os rótulos são os de sempre.
-- 2. O que já saiu do ar continua sendo lido pelo original. Quem pode abrir o caso e o registro de abertura não mudam.
--
-- Volta: supabase/operacao/voltar-equipe-ve-o-texto-do-perfil.sql.

select set_config('lock_timeout', '2s', true);

do $ajuste$
declare
  c_antes  constant text := $a$     where p.id = v_ref and nullif(btrim(t.texto), '') is not null;
  elsif v_tipo = 'recado_chamada' then$a$;
  c_depois constant text := $b$     where p.id = coalesce(v_ref, (select q.id from public.profissional q where q.usuario_id = o.usuario_id))
       and nullif(btrim(t.texto), '') is not null;
  elsif v_tipo = 'recado_chamada' then$b$;
  v_def    text := pg_get_functiondef('privado.equipe_conteudo(uuid)'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'equipe_conteudo: o trecho esperado não está uma vez só';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;
