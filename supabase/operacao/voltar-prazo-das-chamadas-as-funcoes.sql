-- Volta de 20261225260000 (prazo das chamadas às funções). Independe das outras voltas.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-prazo-das-chamadas-as-funcoes.sql
--
-- Troca só o número, na definição que estiver valendo: o que outra migração mudou no resto de cada função fica.
-- RECUSA, sem mudar nada, se alguma das cinco não tiver o prazo de 10000.
begin;
do $volta$
declare
  f text;
  v text;
begin
  foreach f in array array['privado.disparar_despacho(uuid)', 'privado.disparar_email()', 'privado.disparar_push()',
                           'privado.disparar_expurgo_midias()', 'privado.disparar_limpeza_contas_orfas()'] loop
    v := pg_get_functiondef(f::regprocedure);
    if regexp_count(v, 'timeout_milliseconds => 10000\y') <> 1 then
      raise exception 'voltar_prazo_das_chamadas: % não está como a ida deixou', f;
    end if;
    execute replace(v, 'timeout_milliseconds => 10000', 'timeout_milliseconds => 5000');
  end loop;
end $volta$;
commit;
