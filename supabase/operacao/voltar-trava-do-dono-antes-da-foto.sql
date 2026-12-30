-- Volta de 20261225385100_trava_do_dono_antes_da_foto.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-trava-do-dono-antes-da-foto.sql

do $ajuste$
declare
  c_linha constant text := E'perform privado.travar_dono_da_foto(privado.dono_da_foto(new.midia_id));\n  ';
  v_def   text := pg_get_functiondef('privado.processar_denuncia_midia()'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_linha, ''))) <> length(c_linha) then
    raise exception 'privado.processar_denuncia_midia(): o trecho da ida não está uma vez só';
  end if;
  execute replace(v_def, c_linha, '');
end $ajuste$;
