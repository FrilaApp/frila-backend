-- Volta de 20261225378000 (o alerta que toca). O e-mail de alerta não é mexido. Só se apagam as tabelas do próprio alerta.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-alerta-que-toca.sql
--
-- Para só calar, sem voltar nada: delete from privado.toque_destino;
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

do $troca$
declare
  c_bloco constant text := E'\n  begin\n    perform privado.tocar();\n  exception when others then\n    perform privado.registrar_falha_execucao(''alerta_que_toca'', ''erro'');\n  end;';
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco) then
    raise exception 'verificar_saude mudou: tire o bloco do toque à mão';
  end if;
  execute replace(v_def, c_bloco, '');
end $troca$;

drop function privado.operacao_assumir_toque(text, uuid);
drop function privado.tocar();
drop function privado.toque_casos();
drop function if exists privado.toque_no_ar(uuid);
drop table privado.toque_posse, privado.toque, privado.toque_destino;
