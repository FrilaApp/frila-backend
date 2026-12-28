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
    (E'v_c       record;\n  v_espera  text := current_setting(''lock_timeout'');', E'v_c       record;'),
    (E'\n    begin\n    perform set_config(''lock_timeout'', ''1ms'', true);', ''),
    (E'\n    exception when lock_not_available then\n      null;\n    end;\n  end loop;\n  perform set_config(''lock_timeout'', v_espera, true);',
     E'\n  end loop;')
  ) x (antes, depois) loop
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'voltar travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em privado.apagar_decisoes_vencidas';
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $decisoes$;
drop function privado.ha_vaga_a_apagar();
commit;
