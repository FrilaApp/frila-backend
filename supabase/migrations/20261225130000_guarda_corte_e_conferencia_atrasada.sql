-- O mesmo corte de "antigo" na lista e no vigia, e um alerta quando a conferência da guarda atrasa (observações do Revisor no #831).
--
-- 1. A lista (operacao_casos_da_guarda) chama de antigo o caso com floor(dias) > 30 (31 dias completos). O vigia
--    (verificar_saude, 20261224255000) contava a partir de 30 dias corridos: no intervalo de 30 a 31 dias alertava um caso
--    que a conferência ainda não registrava como antigo. Agora o vigia usa o MESMO corte, no "antigo" e na janela.
-- 2. Se a conferência semanal simplesmente parar, nenhum caso vira "sem conferência" e nada alerta. O vigia passa a avisar
--    quando faz mais de 10 dias sem nenhuma conferência e há caso aberto. Só a contagem de dias; nunca conferida, conta os dias
--    desde o caso aberto mais antigo (um caso recém-aberto ainda não alerta).
--
-- Vai sobre a definição em vigor (pg_get_functiondef + replace). Para se algum trecho não estiver como a 20261224255000 deixou.
-- Volta: supabase/operacao/voltar-guarda-corte-e-conferencia-atrasada.sql.

select set_config('lock_timeout', '2s', true);

do $corte$
declare
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  c_a1 constant text := E'       and o.criada_em < v_agora - interval ''30 days''\n';
  c_r1 constant text := E'       and floor(extract(epoch from (v_agora - o.criada_em)) / 86400) > 30\n';
  c_a2 constant text := E'       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.conferida_em > o.criada_em + interval ''30 days'')\n';
  c_r2 constant text := E'       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where floor(extract(epoch from (k.conferida_em - o.criada_em)) / 86400) > 30)\n';
  c_a3 constant text := E'    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n';
  c_r3 constant text := E'    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n  -- Conferência da guarda atrasada: mais de 10 dias sem nenhuma conferência, havendo caso aberto. Só a contagem de dias (nunca\n  -- qual caso). Nunca conferida: conta os dias desde o caso aberto mais antigo, então um caso recém-aberto ainda não alerta.\n  declare v_dias_sem numeric; v_tem_aberto boolean;\n  begin\n    select exists (select 1 from public.ocorrencia o where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null) into v_tem_aberto;\n    select extract(epoch from (v_agora - max(c.conferida_em))) / 86400 into v_dias_sem from privado.guarda_da_apuracao_conferencia c;\n    if v_dias_sem is null then\n      select extract(epoch from (v_agora - min(o.criada_em))) / 86400 into v_dias_sem\n        from public.ocorrencia o where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null;\n    end if;\n    if v_tem_aberto and v_dias_sem > 10 and privado.emitir_alerta(''conferencia_da_guarda_atrasada'', round(v_dias_sem)) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n';
begin
  if (length(v_def) - length(replace(v_def, c_a1, ''))) <> length(c_a1)
     or (length(v_def) - length(replace(v_def, c_a2, ''))) <> length(c_a2)
     or (length(v_def) - length(replace(v_def, c_a3, ''))) <> length(c_a3) then
    raise exception 'verificar_saude mudou: confira o corte do caso antigo e o bloco do ponto cego';
  end if;
  v_def := replace(v_def, c_a1, c_r1);
  v_def := replace(v_def, c_a2, c_r2);
  v_def := replace(v_def, c_a3, c_r3);
  execute v_def;
end $corte$;
