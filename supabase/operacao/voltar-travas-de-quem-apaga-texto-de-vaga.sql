-- Volta da 20261225415000. Vem antes da volta da 20261225413000 e da volta da 20261225405000.
begin;
set local lock_timeout = '5s';
do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.travar_ordens_para_apagar()',
     E'  or privado.ha_vaga_a_apagar()\n  then\n    lock table privado.ordem_de_autoridade in share mode;',
     E'then\n    lock table privado.ordem_de_autoridade in share mode;'),
    ('privado.expurgar_turnos_antigos(integer,integer)', E'\n  perform privado.travar_ordens_para_apagar();', ''),
    ('privado.expurgar_vagas_antigas(integer,integer)', E'\n  perform privado.travar_ordens_para_apagar();', ''),
    ('privado.vaga_escondida_presa(uuid)',
     $a$return false;
  end if;
$a$,
     $b$return false;
  end if;
  lock table privado.ordem_de_autoridade in share mode;
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'voltar travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;
do $decisoes$
declare
  r     record;
  v_def text := pg_get_functiondef('privado.apagar_decisoes_vencidas(integer)'::regprocedure);
begin
  for r in select * from (values
    (E'v_c       record;\n  v_espera  text := current_setting(''lock_timeout'');\n  v_feitas  integer := 0;\n  v_depois  integer := 0;\n  v_limite  integer := least(greatest(coalesce(p_limite, 500), 1), 5000);',
     E'v_c       record;'),
    (E'\n  loop\n    exit when v_feitas >= v_limite;\n    begin\n    perform set_config(''lock_timeout'', ''1ms'', true);\n    -- A mesma ordem dos comandos',
     E'\n     limit least(greatest(coalesce(p_limite, 500), 1), 5000)\n  loop\n    -- A mesma ordem dos comandos'),
    ($a$perform privado.travar_conteudo_sem_esperar(v_c.conteudo, v_c.referencia);$a$,
     $b$if v_c.conteudo = 'nome' then
      perform 1 from public.usuario u where u.id = v_c.referencia for no key update;
      perform 1 from public.estabelecimento c where c.id = v_c.referencia for no key update;
    else
      perform privado.travar_conteudo(v_c.conteudo, v_c.referencia);
    end if;$b$),
    (E'for update skip locked;\n    if not found then\n      raise exception using errcode = ''lock_not_available'';\n    end if;',
     E'for update skip locked;\n    continue when not found;'),
    ($a$perform privado.travar_ligadas_sem_esperar(v_c.id, true);
      delete from privado.conteudo_escondido e where e.id = v_c.id;$a$,
     $b$delete from privado.conteudo_escondido e where e.id = v_c.id;$b$),
    ($a$perform privado.travar_ligadas_sem_esperar(v_c.id, false);
      update privado.conteudo_escondido e
         set decisao_motivo = c_marca,$a$,
     $b$update privado.conteudo_escondido e
         set decisao_motivo = c_marca,$b$),
    ($a$lock table privado.ordem_de_autoridade in share mode nowait;$a$,
     $b$lock table privado.ordem_de_autoridade in share mode;$b$),
    (E'\n    v_feitas := v_feitas + 1;\n    exception when lock_not_available then\n      v_depois := v_depois + 1;\n    end;\n  end loop;\n  perform set_config(''lock_timeout'', v_espera, true);\n  perform set_config(''frila.decisoes_para_depois'', v_depois::text, true);\n  return v_n;',
     E'\n  end loop;\n  return v_n;')
  ) x (antes, depois) loop
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'voltar travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em privado.apagar_decisoes_vencidas';
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  declare
    c_com constant text := $a$jsonb_build_object('falhas', v_falhas, 'decisoes_para_depois',
    coalesce(nullif(current_setting('frila.decisoes_para_depois', true), ''), '0')::integer)$a$;
  begin
    if (length(v_def) - length(replace(v_def, c_com, ''))) <> length(c_com) then
      raise exception 'voltar travas_de_quem_apaga_texto_de_vaga: o retorno da rotina diária mudou';
    end if;
    execute replace(v_def, c_com, $b$jsonb_build_object('falhas', v_falhas)$b$);
  end;
end $decisoes$;
drop function privado.travar_ligadas_sem_esperar(uuid, boolean);
drop function privado.travar_conteudo_sem_esperar(text, uuid);
drop function privado.ha_vaga_a_apagar();
commit;
