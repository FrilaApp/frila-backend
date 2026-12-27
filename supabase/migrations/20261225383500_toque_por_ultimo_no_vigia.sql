-- O toque é o último passo do vigia, por qualquer caminho.
--
-- No banco montado do zero, a 381000 entra depois da 378500 e põe o bloco dela depois do toque. Em servidor que já tinha a
-- 381000, a 378500 já deixou o toque no fim. Aqui o texto da função fica o mesmo nos dois.
select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_bloco constant text := E'\n  begin\n    perform privado.tocar();\n  exception when others then\n    perform privado.registrar_falha_execucao(''alerta_que_toca'', ''erro'');\n  end;';
  c_fim   constant text := E'\n  return v_alertas;';
  v_def   text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco)
     or length(v_def) - length(replace(v_def, c_fim, '')) <> length(c_fim) then
    raise exception 'verificar_saude mudou: confira o lugar do toque';
  end if;
  execute replace(replace(v_def, c_bloco, ''), c_fim, c_bloco || c_fim);
end $troca$;
