-- Volta de 20261225422000_guarda_do_classificado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Recusa enquanto houver conteúdo na guarda. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';
lock table privado.ordem_de_autoridade in exclusive mode;
-- Ninguém grava nas fontes da guarda enquanto a volta confere e desfaz. Ocupado: rode de novo.
lock table privado.denuncia_detalhe, privado.guarda_menor, privado.retirada_ligada_a_denuncia, privado.decisao_da_foto,
  privado.conteudo_escondido, privado.regra_da_decisao, privado.foto_barrada, privado.codigo_do_caso, privado.guarda_do_classificado in share row exclusive mode nowait;

do $confere$
begin
  if exists (select 1 from privado.guarda_do_classificado g where privado.guarda_do_registro_vale(g.conteudo, g.alvo)) then
    raise exception 'há conteúdo na guarda: registre a análise ou corrija a classificação antes de voltar';
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
  v_n   integer;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)',
     E'select privado.guarda_do_classificado_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))\n      or privado.contestacao_pendente(e.id)',
     'select privado.contestacao_pendente(e.id)', 1),
    ('privado.foto_presa_a_caso(uuid)',
     E'or privado.foto_guardada_por_decisao(p_midia)\n      or privado.guarda_do_classificado_vale(''foto_perfil'', p_midia)',
     'or privado.foto_guardada_por_decisao(p_midia)', 1),
    ('privado.excluir_conta(uuid)',
     E'responsavel_local = case when privado.vaga_inteira_guardada(g.id) then g.responsavel_local', 'responsavel_local = case', 1),
    ('privado.excluir_conta(uuid)',
     E'traje             = case when privado.vaga_inteira_guardada(g.id) then g.traje', E'traje             = case', 1),
    ('privado.excluir_conta(uuid)',
     E'observacoes       = case when privado.vaga_inteira_guardada(g.id) then g.observacoes', E'observacoes       = case', 1),
    ('privado.excluir_conta(uuid)',
     E'local             = case when privado.vaga_inteira_guardada(g.id) then g.local\n', E'local             = case\n', 1),
    ('privado.excluir_conta(uuid)',
     $b$and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora and not privado.vaga_inteira_guardada(g.id);$b$,
     $a$and g.estado = 'encerrada' and g.busca_encerrada_em is not null and g.inicio_em > v_agora;$a$, 1),
    ('privado.executar_retencao_diaria()',
     E'[\'decisoes_escondidas_vencidas\',     \'privado.apagar_decisoes_vencidas(500)\'],\n    [\'guarda_do_classificado_encerrada\', \'privado.limpar_guarda_do_classificado(500)\'],',
     $a$['decisoes_escondidas_vencidas',     'privado.apagar_decisoes_vencidas(500)'],$a$, 1),
    ('privado.o_que_segura_a_decisao(uuid)',
     E'when exists (select 1 from e where privado.guarda_do_registro_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))) then ''guarda_do_classificado''\n    when exists (select 1 from e where e.nao_voltou is not null',
     'when exists (select 1 from e where e.nao_voltou is not null', 1),
    ('privado.apagar_decisoes_da_foto_vencidas(integer)',
     E'where f.em <= privado.agora() - interval ''5 years''\n       and not privado.guarda_do_registro_vale(''foto_perfil'', f.midia_id)',
     'where f.em <= privado.agora() - interval ''5 years''', 1),
    ('privado.vigiar_guarda_menor()',
     E'v_total := v_total + privado.vigiar_guarda_do_classificado();\n  return v_total;',
     'return v_total;', 1),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $y$if privado.conteudo_separado(v_e.id) or privado.classificado_no_lugar(v_e.conteudo, v_e.referencia)
         or exists (select 1 from privado.conteudo_escondido x
                     cross join lateral privado.casos_do_classificado(x.conteudo, privado.alvo_da_guarda(x.conteudo, x.id, x.referencia)) c
                     where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia and c.marca in ('indicio', 'sem_indicio')) then
        perform public.erro(409, 'caso_separado');
      end if;
      if not v_e.original ? 'nome' then$y$,
     $x$if not v_e.original ? 'nome' then$x$, 1),
    ('privado.desfazer_reanalise(uuid,text,uuid,text)',
     $y$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or privado.classificado_no_lugar(v_e.conteudo, v_e.referencia)$y$,
     $x$if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'$x$, 1),
    ('privado.confirmar_aviso_de_apagamento(text)',
     $y$if p_codigo ~ '^apagamento_em_7_dias_guarda_[0-9a-f]{32}$' then
    update privado.guarda_do_classificado g set aviso_confirmado_em = privado.agora()
     where g.soltura = right(p_codigo, 32)::uuid and g.aviso_confirmado_em is null;
    return;
  end if;
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$y$,
     $x$if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$x$, 1),
    ('privado.dado_segurado_por_outro(uuid,uuid,boolean)',
     'select privado.vaga_com_classificado_da_equipe(p_vaga) or exists (',
     'select exists (', 1),
    ('privado.por_que_fica(uuid)',
     E'if privado.guarda_do_registro_vale(''texto_vaga'', p_ocorrencia) or privado.denuncia_com_pendencia_guardada(p_ocorrencia) then\n    return ''guarda_do_classificado'';\n  end if;\n  if v_motivo is not null then',
     'if v_motivo is not null then', 1),
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     E'insert into privado.repeticao_do_caso (ocorrencia_id, caso_id) values (v_id, v_caso)\n  on conflict on constraint repeticao_do_caso_pkey do update set caso_id = excluded.caso_id;\n  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)',
     'insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)', 1),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     E'perform privado.recusar_volta_do_classificado(array[v_vaga_id], ''vaga'');\n    delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     'delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;', 1),
    ('privado.operacao_gravar_regra(uuid,text,uuid)',
     $b$ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'))
     for key share;$b$,
     $a$ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'));$a$, 1),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     E'perform privado.recusar_volta_do_classificado(array[v_vaga_id], ''texto'');\n    delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     'delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;', 1),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     E'perform privado.recusar_volta_do_classificado(v_vagas || array(select x::uuid from jsonb_array_elements_text(coalesce(p_original -> ''locais'', ''[]'')) x), ''texto'');\n  with guardado as (',
     'with guardado as (', 1),
    ('privado.ordem_sobre_a_copia(uuid)',
     'or e.copia_sob_ordem is not null and e.conteudo = ''texto_vaga'' and exists (',
     'or e.conteudo = ''texto_vaga'' and exists (', 2)
  ) x (funcao, antes, depois, vezes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    v_n := (length(v_def) - length(replace(v_def, r.antes, ''))) / length(r.antes);
    if v_n <> r.vezes then
      raise exception '%: o trecho esperado não está % vez(es)', r.funcao, r.vezes;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- A conferência da 20261224321000, como era.
create or replace function privado.retirada_com_denuncia_liberada(p_retirada uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                  where d.vista_em is not null and p_retirada in (select privado.retiradas_ligadas(d.ocorrencia_id)))
$$;

drop trigger guarda_do_classificado_no_registro on privado.conteudo_escondido;
drop trigger guarda_do_classificado_na_foto on privado.decisao_da_foto;
drop trigger guarda_do_classificado_na_regra on privado.regra_da_decisao;
drop trigger guarda_do_classificado_na_marca on privado.guarda_menor;
drop trigger guarda_do_classificado_no_caso on privado.denuncia_detalhe;
drop trigger guarda_do_classificado_na_ligacao on privado.retirada_ligada_a_denuncia;
drop trigger guarda_do_classificado_na_copia on privado.foto_barrada;
drop trigger guarda_do_classificado_no_codigo on privado.codigo_do_caso;
drop function privado.acompanhar_guarda_pelo_registro(), privado.acompanhar_guarda_pela_foto(), privado.acompanhar_guarda_pela_equipe(),
  privado.acompanhar_guarda_pelo_caso(), privado.acompanhar_guarda_pela_copia(), privado.acompanhar_guarda_pelo_codigo(),
  privado.semear_guarda_do_classificado(), privado.vigiar_guarda_do_classificado(), privado.limpar_guarda_do_classificado(integer),
  privado.anotar_caso_do_classificado(uuid), privado.guardar_vinculo_da_copia(uuid), privado.acompanhar_guarda_do_classificado(text, uuid),
  privado.repetido_sai(uuid, text, uuid), privado.recusar_volta_do_classificado(uuid[], text), privado.vaga_inteira_guardada(uuid),
  privado.vaga_com_classificado_da_equipe(uuid), privado.denuncia_com_pendencia_guardada(uuid),
  privado.guarda_do_registro_vale(text, uuid), privado.guarda_do_classificado_vale(text, uuid),
  privado.guarda_propria_do_classificado(text, uuid, boolean), privado.protocolo_do_classificado(text, uuid),
  privado.analise_registrada(text, uuid), privado.casos_do_classificado(text, uuid), privado.retiradas_do_caso(uuid),
  privado.classificado_no_lugar(text, uuid), privado.classificado_como_crianca(text, uuid), privado.alvo_da_guarda(text, uuid, uuid),
  privado.teto_da_guarda_do_classificado();
drop table privado.guarda_do_classificado, privado.pendencia_do_classificado, privado.repeticao_do_caso,
  privado.copia_do_classificado;
