-- Volta de 20261225385300_troca_da_foto_e_denuncia.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-troca-da-foto-e-denuncia.sql
-- Nenhuma linha muda. Com o gatilho da denúncia pegando a trava do dono (20261225385100), voltar só isto devolve o impasse
-- entre a denúncia e a troca da foto: volte junto a 20261225385100 ou não volte.

begin;
select set_config('lock_timeout', '2s', true);

do $ajuste$
declare
  c_antes  constant text := E'       for no key update\n  loop';
  c_depois constant text := E'       for update\n  loop';
  v_funcao text;
  v_def    text;
begin
  foreach v_funcao in array array['privado.concluir_foto(bigint,uuid,boolean,text,text)', 'privado.publicar_foto_decidida(uuid)'] loop
    v_def := pg_get_functiondef(v_funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
      raise exception '%: o trecho esperado não está uma vez só', v_funcao;
    end if;
    execute replace(v_def, c_antes, c_depois);
  end loop;
end $ajuste$;

commit;
