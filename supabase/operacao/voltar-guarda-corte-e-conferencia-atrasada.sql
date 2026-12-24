-- A volta da migração 20261225130000. Vai ao servidor como migração nova, nunca à mão.
-- Devolve o corte do vigia ao de interval '30 days' e tira o alerta de conferência atrasada. Para se o trecho não estiver
-- como a 20261225130000 deixou.

select set_config('lock_timeout', '2s', true);

do $volta$
declare
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  c_a1 constant text := E'       and o.criada_em < v_agora - interval ''30 days''\n';
  c_r1 constant text := E'       and floor(extract(epoch from (v_agora - o.criada_em)) / 86400) > 30\n';
  c_a2 constant text := E'       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.conferida_em > o.criada_em + interval ''30 days'')\n';
  c_r2 constant text := E'       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where floor(extract(epoch from (k.conferida_em - o.criada_em)) / 86400) > 30)\n';
  c_a3 constant text := E'    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n';
  c_r3 constant text := E'    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n  -- Conferência da guarda atrasada: mais de 10 dias sem nenhuma conferência, havendo caso aberto. Só a contagem de dias (nunca\n  -- qual caso). Nunca conferida: conta os dias desde o caso aberto mais antigo, então um caso recém-aberto ainda não alerta.\n  declare v_dias_sem numeric; v_tem_aberto boolean;\n  begin\n    select exists (select 1 from public.ocorrencia o where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null) into v_tem_aberto;\n    select extract(epoch from (v_agora - max(c.conferida_em))) / 86400 into v_dias_sem from privado.guarda_da_apuracao_conferencia c;\n    if v_dias_sem is null then\n      select extract(epoch from (v_agora - min(o.criada_em))) / 86400 into v_dias_sem\n        from public.ocorrencia o where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null;\n    end if;\n    if v_tem_aberto and v_dias_sem > 10 and privado.emitir_alerta(''conferencia_da_guarda_atrasada'', round(v_dias_sem)) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n';
begin
  if (length(v_def) - length(replace(v_def, c_r1, ''))) <> length(c_r1)
     or (length(v_def) - length(replace(v_def, c_r2, ''))) <> length(c_r2)
     or (length(v_def) - length(replace(v_def, c_r3, ''))) <> length(c_r3) then
    raise exception 'voltar_guarda_corte: verificar_saude não está como a 20261225130000 deixou';
  end if;
  v_def := replace(v_def, c_r3, c_a3);
  v_def := replace(v_def, c_r2, c_a2);
  v_def := replace(v_def, c_r1, c_a1);
  execute v_def;
end $volta$;
