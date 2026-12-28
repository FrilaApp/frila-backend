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
drop function privado.ha_vaga_a_apagar();
commit;
