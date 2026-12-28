-- Volta de 20261225413000_ordem_na_denuncia_e_comandos_da_equipe.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Recusa enquanto houver ordem em vigor sobre denúncia, porque sem a regra o conteúdo dela volta aos prazos de sempre.
-- A restrição de privado.guarda_da_apuracao fica como está, para não perder cópia já guardada. Depois, apague a linha da migração
-- em supabase_migrations.schema_migrations.

do $confere$
begin
  lock table privado.ordem_de_autoridade in share mode;
  if exists (select 1 from privado.ordem_de_autoridade m where m.alvo = 'ocorrencia' and m.encerrada_em is null
                and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)) then
    raise exception 'há ordem em vigor sobre denúncia: a volta deixaria de segurar o conteúdo dela';
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.ordens_que_prendem(text,uuid)',
     E'\n    -- A ordem sobre a denúncia alcança o que ela denunciou, sejam quais forem as peças.\n    union all select \'na_denuncia\', x from unnest(privado.ordens_na_denuncia(p_origem, p_id)) x',
     ''),
    ('privado.ordens_que_prendem(text,uuid)',
     $b$join alvo a on (a.tipo = m.alvo and a.id = m.alvo_id) or (a.tipo = 'na_denuncia' and a.id = m.id)$b$,
     'join alvo a on a.tipo = m.alvo and a.id = m.alvo_id'),
    ('privado.ordens_que_prendem(text,uuid)',
     $b$where (a.tipo = 'na_denuncia' or case p_origem when 'evento' then 'vaga' when 'convite' then 'estabelecimento' else p_origem end = any (m.pecas))$b$,
     $a$where case p_origem when 'evento' then 'vaga' when 'convite' then 'estabelecimento' else p_origem end = any (m.pecas)$a$),
    ('privado.retirada_ainda_presa(uuid)', E'\n      or privado.ordem_na_denuncia_do_registro(e.id)', ''),
    ('privado.ordem_sobre_o_registro(uuid)', E'\n      or privado.ordem_na_denuncia_do_registro(e.id)', ''),
    ('privado.nome_devolvido_segurado(uuid)', E'\n      or privado.ordem_na_denuncia_do_registro(e.id)', ''),
    ('privado.apagar_conteudo_retirado_vencido()', E'\n  perform privado.travar_ordens_para_apagar();', ''),
    ('privado.limpar_guarda_da_apuracao()', E'perform privado.travar_ordens_para_apagar();\n  ', ''),
    ('privado.apagar_decisoes_vencidas(integer)', E'\n  perform privado.travar_ordens_para_apagar();', ''),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)', E'lock table privado.ordem_de_autoridade in row exclusive mode;\n  ', ''),
    ('privado.executar_retencao_diaria()', E'\n  perform privado.travar_ordens_para_apagar();', ''),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])', E'lock table privado.ordem_de_autoridade in row exclusive mode;\n  ', ''),
    ('privado.exigir_equipe_sem_relacao(uuid,uuid)',
     'privado.equipe_impedida(p_ocorrencia, p_operador) then',
     'privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then'),
    ('privado.operacao_encerrar_denuncia(uuid,text,uuid)',
     'if privado.equipe_impedida(v_d.id, v_op) then',
     'if privado.tem_relacao_com_a_denuncia(v_d.id, v_op) then'),
    ('privado.operacao_identificar_vaga(uuid,uuid,uuid)',
     'if privado.equipe_impedida(p_denuncia, p_operador) then',
     'if privado.tem_relacao_com_a_denuncia(p_denuncia, p_operador) then'),
    ('privado.travar_retirada(uuid,uuid)',
     E'perform privado.exigir_equipe_sem_relacao(p_operador, x.id)\n     from (select d.ocorrencia_id as id from privado.denuncia_detalhe d where d.escondido_id = p_retirada\n           union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = p_retirada) x;\n  if privado.retirada_separada(p_retirada) then',
     'if privado.retirada_separada(p_retirada) then'),
    ('privado.operacao_tirar_do_arquivo(uuid,uuid)',
     E'\n  -- A relação é com a denúncia: a própria, ou as ligadas à ocultação.\n  perform privado.exigir_equipe_sem_relacao(operacao_tirar_do_arquivo.operador_id, x.id)\n     from (select v_o.id where v_o.tipo = \'denuncia\'\n           union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = v_o.id) x (id);',
     ''),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     E'if privado.relacao_com_a_ordem(v_id, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n  return v_id;',
     'return v_id;'),
    ('privado.operacao_encerrar_ordem(uuid,uuid)',
     E'if privado.relacao_com_a_ordem(p_ordem, p_operador) then\n    perform public.erro(404, \'nao_encontrado\', \'ordem_id\');\n  end if;\n  update privado.ordem_de_autoridade set encerrada_em',
     'update privado.ordem_de_autoridade set encerrada_em'),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $b$if v_e.decisao is distinct from 'retirar' or v_encerrada
         or v_nome <> c_retirado
            and (select t.acao from privado.troca_de_nome t where t.escondido_id = v_e.id order by t.ordem desc limit 1) is distinct from 'novo' then$b$,
     $a$if v_e.decisao is distinct from 'retirar' or v_encerrada or v_nome <> c_retirado then$a$),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $b$if length(v_novo) < 2 or v_novo in (c_analise, c_retirado) or v_novo = coalesce(v_e.original ->> 'nome', '')
         or not (privado.texto_aceitavel(v_novo) and privado.texto_sem_contato_ou_pix(v_novo)) then$b$,
     $a$if v_novo = '' or v_novo in (c_analise, c_retirado) or v_novo = coalesce(v_e.original ->> 'nome', '') then$a$),
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     E'if privado.denuncia_separada(v_id) and v_e.id is null and not privado.caso_olhado(v_id) then\n      perform public.erro(409, \'marque_antes\');\n    end if;\n    update privado.denuncia_detalhe d set separada_em = null, vista_em',
     'update privado.denuncia_detalhe d set separada_em = null, vista_em')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop trigger profissional_guarda_do_perfil_denunciado on public.profissional;
drop trigger servico_guarda_do_perfil_denunciado on public.profissional_servico;
drop trigger servico_apagado_guarda_do_perfil_denunciado on public.profissional_servico;
drop trigger estabelecimento_nome_guarda_da_apuracao on public.estabelecimento;

drop function privado.operacao_listar_ordens(uuid), privado.operacao_resumo_da_ordem(uuid, uuid), privado.guardado_por_ordem(),
  privado.relacao_com_a_ordem(uuid, uuid), privado.equipe_impedida(uuid, uuid), privado.guardar_perfil_denunciado(),
  privado.ordem_na_denuncia_do_registro(uuid), privado.ordens_na_denuncia(text, uuid), privado.foto_denunciada(uuid),
  privado.travar_ordens_para_apagar(), privado.denuncia_da_versao(uuid, uuid), privado.texto_da_peca(jsonb),
  privado.versao_do_perfil(uuid, uuid), privado.mesma_versao_do_nome(uuid, timestamptz, timestamptz);
