-- Volta de 20261225424000_marca_e_correcao_do_classificado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Proposta pendente se perde; o registro dela fica. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
lock table privado.ordem_de_autoridade in exclusive mode;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     'privado.gravar_classificacao(v_id, case when operacao_corrigir_classificacao.regra = ''nenhuma'' then ''pendente'' else operacao_corrigir_classificacao.regra end,',
     'privado.gravar_classificacao(v_id, operacao_corrigir_classificacao.regra,'),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $b$if operacao_corrigir_classificacao.regra = 'nenhuma' and v_antes is distinct from 'crianca' then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_antes = 'crianca' and not privado.confirmar_por_outra_pessoa(v_id, operacao_corrigir_classificacao.regra, v_motivo,
                                                                    operacao_corrigir_classificacao.operador_id) then
    return false;
  end if;
  if operacao_corrigir_classificacao.regra = 'nenhuma' then
    raise notice 'Sem regra violada: a volta ao ar é pelo devolver.';
  end if;
  perform set_config('frila.troca_de_classificacao', 'correcao', true);$b$,
     $a$perform set_config('frila.troca_de_classificacao', 'correcao', true);$a$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $b$operacao_corrigir_classificacao.regra not in ('termos', 'nenhuma')$b$,
     $a$operacao_corrigir_classificacao.regra <> 'termos'$a$),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     E'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);\n'
     || E'  if v_regra = ''crianca'' and exists (select 1 from privado.casos_do_conteudo(v_id) c (id)\n'
     || E'                                       join privado.guarda_menor g on g.ocorrencia_id = c.id where g.marca = ''nao_menor'') then\n'
     || E'    perform public.erro(409, ''marca_nao_menor'', ''regra'');\n  end if;',
     'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);'),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);\n    end if;',
     E'false, ''crianca'');\n    perform set_config(''privado.guarda_menor'', '''', true);'),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $b$if privado.conteudo_ja_fora(v_id) then
      if (v_aviso = 'foto') <> (coalesce(v_e.conteudo, 'foto_perfil') = 'foto_perfil') then
        perform public.erro(422, 'campo_invalido', 'aviso');
      end if;
      perform privado.classificar_sem_refazer(v_id, v_op);
    else
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$b$,
     $a$if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$a$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $b$v_antes.comunicado_em is not null or (v_marca = 'nao_menor' and v_e.decisao is not null$b$,
     $a$v_antes.comunicado_em is not null or (v_e.decisao is not null$a$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid), privado.conteudo_ja_fora(uuid),
  privado.classificar_sem_refazer(uuid, uuid);
drop table privado.proposta_de_correcao;
