-- Quem põe uma foto nova no lugar trava as antigas sem disputar com a denúncia que aponta para elas. A denúncia referencia a
-- linha da foto (chave estrangeira) e depois pede a trava do dono, que quem troca já tem. A troca só muda o estado da linha,
-- então "for no key update" basta: duas trocas da mesma foto continuam uma esperando a outra, pela trava do dono.
--
-- Volta: supabase/operacao/voltar-troca-da-foto-e-denuncia.sql.

select set_config('lock_timeout', '2s', true);

do $ajuste$
declare
  c_antes  constant text := E'       for update\n  loop';
  c_depois constant text := E'       for no key update\n  loop';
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
