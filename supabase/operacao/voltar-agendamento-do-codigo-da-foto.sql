-- Volta de 20261225388500 (o agendamento que tira só o código da foto escondida).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-agendamento-do-codigo-da-foto.sql
--
-- Para só parar, sem voltar nada: select cron.alter_job((select jobid from cron.job where jobname = 'calcular_codigo_da_foto'), active := false);
-- Desliga a denúncia urgente antes: sem este agendamento, a foto escondida pode ficar sem código. O que já ganhou código não muda, e os
-- pedidos ficam na fila. O agendamento da moderação automática não é tocado.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

select privado.mudar_denuncia_urgente(false, 'volta do agendamento do código da foto') from privado.denuncia_urgente_chave where ligada;
select cron.unschedule(j.jobname) from cron.job j where j.jobname in ('calcular_codigo_da_foto', 'vigiar_denuncia_urgente');

do $vigia$
declare
  c_bloco constant text := E'\n  begin\n    v_alertas := v_alertas + privado.conferir_vigia_da_denuncia();\n  exception when others then\n    perform privado.registrar_falha_execucao(''vigia_da_denuncia'', ''erro'');\n  end;';
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_bloco, '')) <> length(c_bloco) then
    raise exception 'verificar_saude mudou: tire o bloco do vigia da denúncia urgente à mão';
  end if;
  execute replace(v_def, c_bloco, '');
end $vigia$;

drop function privado.vigiar_denuncia_urgente(), privado.conferir_vigia_da_denuncia(), privado.vigiar_codigo_da_foto(), privado.conferir_codigo_da_foto(), privado.disparar_codigo_da_foto(), privado.chave_do_codigo();
update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = 'codigo_da_foto';
