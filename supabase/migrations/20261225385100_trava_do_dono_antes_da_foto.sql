-- A denúncia com foto trava o dono dela antes de tocar a linha da foto, na mesma ordem de quem esconde, decide, devolve ou
-- publica (20261225190000: a trava do dono antes de qualquer linha).
--
-- Volta: supabase/operacao/voltar-trava-do-dono-antes-da-foto.sql.

select set_config('lock_timeout', '2s', true);

do $ajuste$
declare
  c_antes  constant text := 'perform 1 from privado.midia where id = new.midia_id for no key update;';
  c_depois constant text := E'perform privado.travar_dono_da_foto(privado.dono_da_foto(new.midia_id));\n  perform 1 from privado.midia where id = new.midia_id for no key update;';
  v_def    text := pg_get_functiondef('privado.processar_denuncia_midia()'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) or position('travar_dono_da_foto' in v_def) > 0 then
    raise exception 'privado.processar_denuncia_midia(): o trecho esperado não está uma vez só';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;
