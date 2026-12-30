-- Volta de 20261225424000_marca_e_correcao_do_classificado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Só vale junto com a volta de 20261225422000, e com os comandos de correção de classificação parados.
-- Proposta pendente se perde; o registro dela fica. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
lock table privado.ordem_de_autoridade in exclusive mode;

do $ajustes$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('privado.aceitar_contestacao(uuid,text,text,uuid)',
     $b$  perform privado.travar_vagas_da_denuncia(p_ocorrencia);
  perform privado.travar_conteudo_de(p_ocorrencia);
  select e.* into v_e from privado.denuncia_detalhe d join$b$,
     $a$  select e.* into v_e from privado.denuncia_detalhe d join$a$),
    ('privado.desfazer_reanalise(uuid,text,uuid,text)',
     $b$  perform privado.travar_vagas_da_denuncia(p_ocorrencia);
  perform privado.travar_conteudo_de(p_ocorrencia);
  -- A linha fica presa:$b$,
     $a$  -- A linha fica presa:$a$),
    ('privado.conferir_original_apagado()',
     $b$and privado.conteudo_validado(d.escondido_id) order by g.ocorrencia_id loop$b$,
     $a$and privado.conteudo_validado(d.escondido_id) loop$a$),
    ('privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     $b$  perform privado.travar_o_caso(v_caso);
  perform privado.travar_o_caso(v_id);
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;$b$,
     $a$  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;$a$),
    ('privado.operacao_registrar_validacao(uuid,date,uuid)',
     $b$  perform privado.travar_o_caso(v_id);
  update privado.guarda_menor g
     set validado_em = v_em,$b$,
     $a$  update privado.guarda_menor g
     set validado_em = v_em,$a$),
    ('privado.operacao_corrigir_comunicacao(uuid,date,text,text,uuid)',
     $b$  perform privado.travar_o_caso(v_id);
  select g.comunicado_em into v_antes from$b$,
     $a$  select g.comunicado_em into v_antes from$a$),
    ('privado.operacao_registrar_comunicacao(uuid,date,text,uuid)',
     $b$  perform privado.travar_o_caso(v_id);
  perform privado.refazer_o_indicio(v_id, v_op);
  -- Uma vez. Data errada$b$,
     $a$  -- Uma vez. Data errada$a$),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     'privado.gravar_classificacao(v_id, case when operacao_corrigir_classificacao.regra = ''nenhuma'' then ''pendente'' else operacao_corrigir_classificacao.regra end,',
     'privado.gravar_classificacao(v_id, operacao_corrigir_classificacao.regra,'),
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $b$if operacao_corrigir_classificacao.regra = 'nenhuma' and v_antes is distinct from 'crianca' then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_antes = 'crianca' and not privado.confirmar_a_correcao(v_id, operacao_corrigir_classificacao.regra, v_motivo,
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
    ('privado.operacao_corrigir_classificacao(uuid,text,text,uuid)',
     $b$perform set_config('frila.corrigindo', v_id::text, true);
  v_antes := privado.travar_retirada(v_id, operacao_corrigir_classificacao.operador_id);
  perform set_config('frila.corrigindo', '', true);$b$,
     $a$v_antes := privado.travar_retirada(v_id, operacao_corrigir_classificacao.operador_id);$a$),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     E'if exists (select 1 from unnest(v_alvos) a (id) where not privado.sem_regra_violada(a.id)) then\n      perform public.erro(409, ''ha_retirada'', ''regra'');',
     E'if cardinality(v_alvos) > 0 then\n      perform public.erro(409, ''ha_retirada'', ''regra'');'),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)',
     E'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);\n'
     || E'  if v_regra = ''crianca'' and exists (select 1 from privado.casos_do_conteudo(v_id) c (id)\n'
     || E'                                       join privado.guarda_menor g on g.ocorrencia_id = c.id where g.marca = ''nao_menor'') then\n'
     || E'    perform public.erro(409, ''marca_nao_menor'', ''regra'');\n  end if;',
     'perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);'),
    ('privado.travar_retirada(uuid,uuid)',
     $b$if privado.retirada_separada(p_retirada)
     and not (v.classificacao = 'crianca' and coalesce(current_setting('frila.corrigindo', true), '') = p_retirada::text) then$b$,
     $a$if privado.retirada_separada(p_retirada) then$a$)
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

-- A marca e a decisão do aviso voltam inteiras ao texto anterior.
CREATE OR REPLACE FUNCTION privado.operacao_marcar_menor(ocorrencia_id uuid, marca text, motivo text, operador_id uuid, aviso text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := ocorrencia_id;
  v_marca  text := marca;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_aviso  text := aviso;
  v_e      privado.conteudo_escondido%rowtype;
  v_antes  privado.guarda_menor%rowtype;
  v_texto  text;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_marca is null or v_marca not in ('nao_menor', 'sem_indicio', 'indicio') then
    perform public.erro(422, 'campo_invalido', 'marca');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if (v_marca = 'sem_indicio') <> (v_aviso is not null) or v_aviso not in ('foto', 'dados', 'trabalho') then
    perform public.erro(422, 'campo_invalido', 'aviso');
  end if;
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if not privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_nao_separado');
  end if;
  select * into v_antes from privado.guarda_menor g where g.ocorrencia_id = v_id;
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
  -- Comunicado, ou já retirado como de criança ou adolescente: daí só se sobe para "há indício".
  if v_marca <> 'indicio' and (v_antes.comunicado_em is not null or (v_e.decisao is not null
       and (v_e.regra_aplicada = 'crianca'
            or exists (select 1 from privado.retiradas() t where t.retirada = v_e.id and t.classificacao = 'crianca')))) then
    perform public.erro(409, 'conteudo_ja_decidido');
  end if;
  -- Há indício em outro caso do mesmo conteúdo: o conteúdo é de indício.
  if v_marca <> 'indicio' and exists (select 1 from privado.guarda_menor g
                                       where g.marca = 'indicio' and g.ocorrencia_id <> v_id
                                         and g.ocorrencia_id in (select c.id from privado.casos_do_conteudo(v_id) c (id))) then
    perform public.erro(409, 'use_indicio');
  end if;
  if v_marca = 'sem_indicio' then
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id) where privado.motivo_do_caso(c.id) = 'conteudo_intimo') then
      perform public.erro(409, 'use_indicio');
    end if;
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada') then
      perform public.erro(409, 'sem_texto_aprovado');
    end if;
    if (v_aviso = 'foto') <> (v_e.conteudo = 'foto_perfil') then
      perform public.erro(422, 'campo_invalido', 'aviso');
    end if;
    -- Os três textos aprovados. Não repetem nome nem escola.
    v_texto := case v_aviso when 'foto' then 'aparece na foto uma criança ou um adolescente'
                            when 'dados' then 'o texto traz dados de uma criança ou de um adolescente'
                            else 'o texto fala de uma pessoa com menos de 18 anos trabalhando' end;
    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
      array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    perform set_config('privado.guarda_menor', '', true);
  end if;
  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (v_id, v_marca, v_op, privado.agora(), v_motivo)
  on conflict on constraint guarda_menor_pkey do update
    set marca = excluded.marca, marcado_por = excluded.marcado_por, marcado_em = excluded.marcado_em, motivo = excluded.motivo,
        aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null,
        historico = g.historico || (to_jsonb(v_antes) - 'historico' - 'ocorrencia_id');
  if v_antes.marca = 'indicio' and v_marca <> 'indicio' then
    perform privado.emitir_alerta('caso_separado_baixado_' || left(replace(v_id::text, '-', ''), 8), 1);
  end if;
  if v_marca = 'nao_menor' then
    -- O conteúdo só é solto quando todos os casos separados dele foram olhados.
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id)
                 join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
                 left join privado.guarda_menor g on g.ocorrencia_id = c.id
                where d.separada_em is not null and (g.marca is distinct from 'nao_menor' or not privado.caso_olhado(c.id))) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'esperando_outro_caso', true);
    end if;
    -- Com retirada ligada a este caso, quem libera precisa dizer a regra: a marca fica, e falta o "liberar".
    if v_e.decisao is not null and not exists (select 1 from privado.retiradas_ligadas(v_id) r (id) where r.id is distinct from v_e.id) then
      perform set_config('frila.regra_na_liberacao', v_id::text, true);
      perform privado.operacao_separar_denuncia(v_id, v_motivo, v_op, false);
      perform set_config('frila.regra_na_liberacao', '', true);
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'decisao_anterior', v_e.decisao) || privado.aviso_do_original(v_id);
    end if;
    if exists (select 1 from privado.retiradas_ligadas(v_id)) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'falta_liberar_com_regra', true);
    end if;
    perform privado.operacao_liberar_com_regra(v_id, v_motivo, v_op, 'sem-retirada');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca);
end $function$;

CREATE OR REPLACE FUNCTION privado.operacao_decidir_aviso_menor(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := ocorrencia_id;
  v_dec    text := decisao;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      uuid;
  v_outras uuid[];
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_dec is null or v_dec not in ('nao_comunicar', 'comunicar') then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  -- Não comunicar solta o conteúdo inteiro: nenhum outro caso dele pode ter indício ou decisão pendente.
  if v_dec = 'nao_comunicar' and exists (
       select 1 from privado.guarda_menor g
        where g.ocorrencia_id <> v_id and g.ocorrencia_id in (select c.id from privado.casos_do_conteudo(v_id) c (id))
          and (g.marca = 'indicio' or (g.marca = 'sem_indicio' and g.aviso_decisao is null))) then
    perform public.erro(409, 'outro_caso_no_conteudo');
  end if;
  -- "Não comunicar" solta tudo do conteúdo: cada caso separado dele precisa ter sido olhado.
  if v_dec = 'nao_comunicar' and exists (
       select 1 from privado.casos_do_conteudo(v_id) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
        where d.separada_em is not null and not privado.caso_olhado(c.id)) then
    perform public.erro(409, 'outro_caso_no_conteudo');
  end if;
  update privado.guarda_menor g set aviso_decisao = v_dec, aviso_decidido_em = privado.agora(), aviso_decidido_por = v_op
   where g.ocorrencia_id = v_id and g.marca = 'sem_indicio' and g.aviso_decisao is null;
  if not found then
    perform public.erro(409, 'sem_aviso_esperando');
  end if;
  if v_dec = 'comunicar' then
    update privado.guarda_menor g set marca = 'indicio', historico = g.historico || jsonb_build_object('marca', 'sem_indicio', 'marcado_por', g.marcado_por,
             'marcado_em', g.marcado_em, 'motivo', g.motivo), marcado_por = v_op, marcado_em = privado.agora(), motivo = v_motivo
     where g.ocorrencia_id = v_id;
    return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'indicio');
  end if;
  select d.escondido_id into v_e from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  v_outras := array(select c.id from privado.casos_do_conteudo(v_id) c (id));
  -- Solta só o aviso da retirada. O "liberar" comum mandaria também o de "escondemos".
  update privado.denuncia_detalhe d set separada_em = null where d.ocorrencia_id = any (v_outras);
  update privado.conteudo_escondido e set aviso_liberado_em = coalesce(e.aviso_liberado_em, privado.agora()) where e.id = v_e;
  -- Um envio só para os dois lados: quem publicou e cada um que avisou.
  perform pgmq.send('email', m.corpo)
     from (select jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e) as corpo
           union all
           select jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', x) from unnest(v_outras) x) m;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'sem_indicio', 'aviso', 'solto') || privado.aviso_do_original(v_id);
end $function$;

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
    ('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)', E'\n                          when ''guarda'' then', 'and g.aviso_confirmado_em is not null)', '')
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

drop trigger marca_desfaz_proposta on privado.guarda_menor;
drop function privado.derrubar_propostas_do_conteudo(), privado.ver_proposta_de_correcao(uuid, uuid),
  privado.refazer_o_indicio(uuid, uuid), privado.travar_o_caso(uuid), privado.travar_as_marcas(uuid),
  privado.marca_da_proposta(privado.proposta_de_correcao);
drop function privado.confirmar_por_outra_pessoa(uuid, text, text, uuid, uuid[]), privado.confirmar_a_correcao(uuid, text, text, uuid),
  privado.sem_regra_violada(uuid), privado.caso_de_crianca_ja_decidido(uuid), privado.casos_que_soltam_juntos(uuid),
  privado.casos_ligados(uuid), privado.retiradas_por_tras_do_caso(uuid), privado.casos_da_retirada(uuid),
  privado.conteudo_ja_fora(uuid), privado.classificar_sem_refazer(uuid, uuid);
drop table privado.proposta_de_correcao;
