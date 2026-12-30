-- Volta de 20261225424000_marca_e_correcao_do_classificado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Proposta pendente se perde; o registro dela fica. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
lock table privado.ordem_de_autoridade in exclusive mode;

do $ajustes$
declare
  r        record;
  v_funcao text;
  v_def    text;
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
    ('privado.operacao_decidir_aviso_menor(uuid,text,text,uuid)',
     $b$'escondido_id', v_e) as corpo where v_e is not null$b$,
     $a$'escondido_id', v_e) as corpo$a$),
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
     $b$perform privado.ligar_denuncia(v_id);
    if privado.conteudo_ja_fora(v_id) or v_e.id is null then
      if (v_aviso = 'foto') <> (coalesce(v_e.conteudo, (select 'foto_perfil' from public.ocorrencia o
                                                         where o.id = v_id and o.midia_id is not null), 'texto') = 'foto_perfil') then
        perform public.erro(422, 'campo_invalido', 'aviso');
      end if;
      if privado.conteudo_ja_fora(v_id) then
        perform privado.classificar_sem_refazer(v_id, v_op);
      end if;
      -- O aviso novo sobre o que já tem decisão se encerra com ela, sem refazê-la.
      if v_e.decisao = 'retirar' and v_e.devolvido_em is null
         and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
        perform set_config('privado.guarda_menor', 'on', true);
        perform privado.aplicar_decisao(v_id, 'retirar',
          case v_aviso when 'foto' then 'aparece na foto uma criança ou um adolescente'
                       when 'dados' then 'o texto traz dados de uma criança ou de um adolescente'
                       else 'o texto fala de uma pessoa com menos de 18 anos trabalhando' end, v_op,
          array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
        perform set_config('privado.guarda_menor', '', true);
      end if;
    else
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$b$,
     $a$if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in$a$),
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $b$v_antes.comunicado_em is not null or (v_marca = 'nao_menor' and v_e.decisao is not null$b$,
     $a$v_antes.comunicado_em is not null or (v_e.decisao is not null$a$)
  ) x (funcao, antes, depois) loop
    -- Como na ida: a função é recriada uma vez, já inteira.
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regprocedure);
    end if;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $ajustes$;

-- O aviso depois da guarda sai de avisos-sem-confirmacao.
do $aviso$
declare
  r     record;
  v_def text;
  v_i   integer;
begin
  for r in select * from (values
    ('privado.pendencia_de_aviso(text,uuid,boolean)', '  , guarda as (',
     'select i.chave, i.vence_em from (select * from item union all select * from guarda) i where',
     '  select i.chave, i.vence_em from item i where'),
    ('privado.pendencias_do_protocolo(uuid)', E'\n          union all\n          select ''guarda''', ') x', ') x'),
    ('privado.pendencias_de_aviso()', E'\n          union all\n          select privado.protocolo_do_classificado', ') x', ') x'),
    ('privado.o_que_segura_o_aviso(uuid)', 'if r.tipo = ''guarda'' then', 'elsif r.tipo = ''retirada'' then', 'if r.tipo = ''retirada'' then'),
    ('privado.exigir_sem_relacao_com_o_aviso(uuid,uuid)', 'if r.tipo = ''guarda'' then', 'elsif r.tipo = ''retirada'' then', 'if r.tipo = ''retirada'' then'),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)', '  perform 1 from privado.guarda_do_classificado g',
     '  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);', '  perform privado.exigir_sem_relacao_com_o_aviso(p_operador, v_oc);'),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)', E'\n       or exists (select 1 from privado.guarda_do_classificado g', ') then', ' then'),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)',
     '  perform privado.confirmar_aviso_de_apagamento(''apagamento_em_7_dias_guarda_''',
     '  perform privado.confirmar_aviso_de_apagamento(''apagamento_em_7_dias_'' ||', '  perform privado.confirmar_aviso_de_apagamento(''apagamento_em_7_dias_'' ||'),
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)', E'\n                          when ''guarda'' then', E'\n                        end', E'\n                        end')
  ) x (funcao, inicio, fim, fica) loop
    -- Tira do começo do acréscimo até o começo do trecho original, que volta.
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    v_i := position(r.inicio in v_def);
    if v_i = 0 or position(r.fim in substr(v_def, v_i)) = 0 then
      raise exception '%: o acréscimo não foi achado', r.funcao;
    end if;
    execute substr(v_def, 1, v_i - 1) || r.fica || substr(v_def, v_i + position(r.fim in substr(v_def, v_i)) - 1 + length(r.fim));
  end loop;
end $aviso$;
drop trigger alerta_pedido_da_guarda on privado.alerta_emitido;
delete from privado.aviso_pedido where pendencia like 'guarda:%';
drop function privado.guardar_pedido_da_guarda(), privado.exigir_sem_relacao_com_a_guarda(uuid, uuid);

drop function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid), privado.conteudo_ja_fora(uuid),
  privado.classificar_sem_refazer(uuid, uuid);
drop table privado.proposta_de_correcao;
