-- Volta de 20261225422000_guarda_do_classificado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Recusa enquanto houver conteúdo na guarda. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';
lock table privado.ordem_de_autoridade in exclusive mode;
-- Ninguém grava nas fontes da guarda enquanto a volta confere e desfaz. Ocupado: rode de novo.
lock table privado.denuncia_detalhe, privado.guarda_menor, privado.retirada_ligada_a_denuncia, privado.decisao_da_foto,
  privado.conteudo_escondido, privado.guarda_do_classificado in share row exclusive mode nowait;

do $confere$
begin
  if exists (select 1 from privado.guarda_do_classificado g where privado.guarda_do_classificado_vale(g.conteudo, g.alvo)) then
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
    ('privado.o_que_segura_a_decisao(uuid)',
     E'when exists (select 1 from e where privado.guarda_do_classificado_vale(e.conteudo, privado.alvo_da_guarda(e.conteudo, e.id, e.referencia))) then ''guarda_do_classificado''\n    when exists (select 1 from e where e.nao_voltou is not null',
     'when exists (select 1 from e where e.nao_voltou is not null', 1),
    ('privado.apagar_decisoes_da_foto_vencidas(integer)',
     E'where f.em <= privado.agora() - interval ''5 years''\n       and not privado.guarda_do_classificado_vale(''foto_perfil'', f.midia_id)',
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
     where g.solta_em is not null and g.aviso_confirmado_em is null and g.aviso_emitido_em >= g.solta_em
       and replace(privado.protocolo_do_classificado(g.conteudo, g.alvo)::text, '-', '') = right(p_codigo, 32);
    return;
  end if;
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$y$,
     $x$if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then$x$, 1),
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

drop trigger guarda_do_classificado_no_registro on privado.conteudo_escondido;
drop trigger guarda_do_classificado_na_foto on privado.decisao_da_foto;
drop trigger guarda_do_classificado_na_marca on privado.guarda_menor;
drop trigger guarda_do_classificado_no_caso on privado.denuncia_detalhe;
drop trigger guarda_do_classificado_na_ligacao on privado.retirada_ligada_a_denuncia;
drop function privado.acompanhar_guarda_pelo_registro(), privado.acompanhar_guarda_pela_foto(), privado.acompanhar_guarda_pelo_caso(),
  privado.semear_guarda_do_classificado(), privado.vigiar_guarda_do_classificado(), privado.acompanhar_guarda_do_classificado(text, uuid),
  privado.guarda_do_classificado_vale(text, uuid), privado.guarda_propria_do_classificado(text, uuid),
  privado.protocolo_do_classificado(text, uuid), privado.analise_registrada(text, uuid), privado.casos_do_classificado(text, uuid),
  privado.classificado_no_lugar(text, uuid), privado.classificado_como_crianca(text, uuid), privado.alvo_da_guarda(text, uuid, uuid),
  privado.teto_da_guarda_do_classificado();
drop table privado.guarda_do_classificado;
