-- Volta da 20261225405000. Recusa enquanto houver texto guardado já apagado ou contestação aberta.
begin;
set local lock_timeout = '5s';
-- As duas antes de conferir, na ordem de quem marca: a marca que está entrando termina e é vista.
lock table privado.texto_da_vaga_ocultado in exclusive mode;
lock table privado.contestacao_do_texto_escondido in exclusive mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.texto_da_vaga_ocultado t where t.apagado_em is not null) then
    raise exception 'há texto escondido já apagado: sem a migração ele poderia ser reexibido';
  end if;
  if exists (select 1 from privado.contestacao_do_texto_escondido c where c.respondida_em is null) then
    raise exception 'há contestação aberta de texto escondido: responda antes';
  end if;
  if to_regprocedure('privado.ha_vaga_a_apagar()') is not null then
    raise exception 'volte antes a 20261225415000: ela usa o que esta volta tira';
  end if;
  -- A 20261225410000 deixa um comentário na coluna do alerta; sem ela, não há.
  if col_description('privado.conteudo_escondido'::regclass,
       (select attnum from pg_attribute where attrelid = 'privado.conteudo_escondido'::regclass and attname = 'aviso_de_apagamento_em')) is not null then
    raise exception 'volte antes a 20261225410000: o alerta das retiradas depende da confirmação que esta volta tira';
  end if;
  -- A 20261225414000 remenda a contestação do texto escondido e conta o prazo dela.
  if to_regprocedure('privado.operacao_devolver_conteudo(uuid,text,uuid,text,text)') is not null then
    raise exception 'volte antes a 20261225414000: ela usa a contestação do texto escondido';
  end if;
  -- Os trechos da ida, do último para o primeiro.
  for r in select * from (values
    ('privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid,boolean)', 1,
     $a$select * into v_vaga from public.vaga v where v.id = v_id for no key update;$a$,
     $b$perform privado.travar_alcance(array[v_id], false, true);
  select * into v_vaga from public.vaga v where v.id = v_id for no key update;$b$),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)', 1,
     $a$update privado.ordem_de_autoridade
     set judicial = true$a$,
     $b$lock table only privado.ordem_de_autoridade in row exclusive mode;
  perform privado.travar_alcance(privado.vagas_do_alvo(m.alvo, m.alvo_id), false, true)
     from privado.ordem_de_autoridade m where m.id = p_ordem;
  update privado.ordem_de_autoridade
     set judicial = true$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])', 1,
     $a$insert into privado.ordem_de_autoridade ($a$,
     $b$lock table only privado.ordem_de_autoridade in row exclusive mode;
  perform privado.travar_alcance(privado.vagas_do_alvo(p_alvo, p_alvo_id), false, true);
  insert into privado.ordem_de_autoridade ($b$),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)', 1,
     $a$select * into v_vaga from public.vaga v where v.id = privado.vaga_escondida_do_protocolo(p_oc) for no key update;$a$,
     $b$perform privado.travar_alcance(array[privado.vaga_escondida_do_protocolo(p_oc)], false, true);
  select * into v_vaga from public.vaga v where v.id = privado.vaga_escondida_do_protocolo(p_oc) for no key update;$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     $a$if v_acao = 'em_analise' then$a$,
     $b$perform privado.travar_alcance_da_retirada(v_e.id, false);

  if v_acao = 'em_analise' then$b$),
    ('privado.excluir_conta(uuid)', 1,
     $a$perform 1 from public.vaga g
   where (g.estado in ('publicada', 'preenchida')$a$,
     $b$perform privado.travar_alcance(array(
    select g.id from public.vaga g
     where g.publicado_por = v_uid
        or g.estabelecimento_id in (select m.estabelecimento_id from public.membro_estabelecimento m where m.usuario_id = v_uid)
        or g.id in (select c.vaga_id from public.chamada c
                     where (c.criada_por = v_uid or c.profissional_id = (select p.id from public.profissional p where p.usuario_id = v_uid))
                       and c.estado = 'aberta')), true, true);

  perform 1 from public.vaga g
   where (g.estado in ('publicada', 'preenchida')$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     E'begin\n',
     $b$begin
  v_livres := privado.travar_alcance(array(select distinct g.origem_id from privado.guarda_da_apuracao g
                                             where g.origem = 'vaga' and g.nunca_antes_de <= privado.agora()), true, false);
$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     $a$where g.nunca_antes_de <= privado.agora()$a$,
     $b$where g.nunca_antes_de <= privado.agora()
     and (g.origem <> 'vaga' or g.origem_id = any (v_livres))$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     $a$v_total integer;$a$,
     $b$v_total integer;
  v_livres uuid[];$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$where not s.em_uso and not privado.vaga_escondida_presa(g.id)$a$,
     $b$where not s.em_uso and g.id = any (v_livres) and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$with casa as ($a$,
     $b$v_livres := privado.travar_alcance(array(
    select g.id from public.vaga g join public.estabelecimento e on e.id = g.estabelecimento_id
     where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
       and (to_jsonb(e) ->> 'sem_membros_em')::timestamptz <= v_agora - make_interval(days => p_dias)
       and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]', 'Expurgado (LGPD)'])), true, false);

  with casa as ($b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$v_total integer;$a$,
     $b$v_total integer;
  v_livres uuid[];$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 2,
     $a$where g.publicado_por = v_candidato.id
       and not privado.vaga_escondida_presa(g.id)$a$,
     $b$where g.publicado_por = v_candidato.id and g.id = any (v_livres)
       and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 1,
     $a$for v_candidato in$a$,
     $b$v_livres := privado.travar_alcance(array(
    select g.id from public.vaga g join public.usuario u on u.id = g.publicado_por
     where u.estado = 'anonimizada' and u.anonimizado_em <= privado.agora() - (p_dias || ' days')::interval
       and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]'])), true, true);

  for v_candidato in$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 1,
     $a$v_total     integer := 0;$a$,
     $b$v_total     integer := 0;
  v_livres    uuid[];$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     $a$select coalesce(array_agg(v.id), '{}')
    into v_vagas$a$,
     $b$p_vagas := privado.travar_alcance(array(select v.id from public.vaga v
                                             where v.id = any(p_vagas) and privado.vaga_expirada(v.id, v_limite_data)), true, false);

  select coalesce(array_agg(v.id), '{}')
    into v_vagas$b$),
    ('privado.apagar_vaga_escondida_vencida()', 1,
     $a$perform 1 from public.vaga v where v.id = v_r.vaga_id for no key update skip locked;
    continue when not found;$a$,
     $b$continue when cardinality(privado.travar_alcance(array[v_r.vaga_id], true, false)) = 0;$b$),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     $a$v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;$a$,
     $b$continue when not privado.travar_alcance_da_retirada(e.id, true);
    v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;$b$),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     $a$continue when privado.retirada_ainda_presa(e.id)$a$,
     $b$continue when not privado.travar_alcance_da_retirada(e.id, true);
    continue when privado.retirada_ainda_presa(e.id)$b$),
    ('privado.executar_retencao_diaria()', 1,
     $a$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$a$,
     $b$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],
    ['texto_escondido_vencido',          'privado.apagar_texto_escondido_vencido()'],$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     'and not privado.vaga_escondida_segura_o_expurgo(v.id);',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id) and not privado.texto_escondido_segura_o_expurgo(v.id);'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)', 1,
     $a$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;$a$,
     $b$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;
    if exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = v_vaga_id and t.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- O texto escondido à mão também.
  if privado.texto_escondido_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_do_texto(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.vigiar_contestacoes()', 1,
     'v_total := v_total + privado.avisar_vaga_escondida();',
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  v_total := v_total + privado.avisar_texto_escondido();$b$),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)', 1,
     $a$     or exists (select 1 from public.ocorrencia c where c.id = p_oc and c.tipo = 'denuncia')
        and privado.tem_relacao_com_a_denuncia(p_oc, p_op) then$a$,
     $b$     or exists (select 1 from public.ocorrencia c
                 where c.tipo = 'denuncia' and privado.tem_relacao_com_a_denuncia(c.id, p_op)
                   and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = v_vaga.id)) then$b$),
    ('privado.vaga_escondida_presa(uuid)', 1,
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga)) > 0',
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga) || privado.contestacoes_abertas_do_texto(p_vaga)) > 0'),
    ('privado.nao_voltou_segurado(uuid)', 1,
     $a$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0$a$,
     $b$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0
                            or cardinality(privado.contestacoes_abertas_do_texto((x ->> 'id')::uuid)
                                           || privado.contestacoes_abertas_da_vaga((x ->> 'id')::uuid)) > 0$b$),
    ('privado.retirada_ainda_presa(uuid)', 1,
     'select privado.contestacao_pendente(e.id)',
     'select privado.contestacao_pendente(e.id) or privado.retirada_com_vaga_contestada(e.id)')
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> r.vezes * length(r.depois) then
      raise exception 'voltar texto_escondido_vence: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
create or replace function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language sql security definer set search_path to '' as $$
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and p_codigo ~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$'
     and replace(o.ocorrencia_id::text, '-', '') = right(p_codigo, 32)
$$;
drop function privado.marcar_contestacao_do_texto(uuid, text, text, uuid);
drop function privado.texto_escondido_do_protocolo(uuid);
drop function privado.avisar_texto_escondido();
drop function privado.apagar_texto_escondido_vencido();
drop function privado.quem_publicou_a_vaga_saiu(uuid);
drop function privado.texto_escondido_segura_o_expurgo(uuid);
drop function privado.texto_escondido_preso(uuid);
drop function privado.retirada_com_vaga_contestada(uuid);
drop function privado.travar_alcance_da_retirada(uuid, boolean);
drop function privado.travar_alcance(uuid[], boolean, boolean);
drop function privado.vaga_com_texto_a_limpar(public.vaga, text[]);
drop function privado.vagas_do_alvo(text, uuid);
drop function privado.contestacoes_abertas_do_texto(uuid);
drop function privado.texto_avisado_em(uuid);
drop function privado.texto_escondido_vence_em(uuid);
drop function privado.textos_escondidos_a_mao();
drop table privado.contestacao_do_texto_escondido;
alter table privado.texto_da_vaga_ocultado
  drop column aviso_de_apagamento_em,
  drop column apagado_em;
commit;
