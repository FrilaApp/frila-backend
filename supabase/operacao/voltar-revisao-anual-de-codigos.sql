-- Volta de 20261225210000 (revisão anual dos códigos). Antes das voltas do reenvio de texto e de foto.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-revisao-anual-de-codigos.sql
--
-- RECUSA se há revisão registrada: o registro de quem reviu não se refaz. Os códigos e a data da última revisão ficam como estão.
begin;
set local lock_timeout = '2s';
-- Travada antes de conferida e até o fim: uma revisão que confirma no meio é vista, ou espera a volta.
lock table privado.revisao_de_codigo in access exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.revisao_de_codigo) then
    raise exception 'voltar_revisao_anual_de_codigos: há revisão registrada';
  end if;
end $guarda$;

create or replace function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
begin
  -- Passado o teto, o conteúdo sem código não segura mais ninguém: uma pessoa confere.
  if privado.reenvio_ligado() then
    select count(*) into v_n from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id))
       and (e.codigo_falhou or (e.codigo_em is null and e.escondido_em <= v_agora - privado.teto_do_codigo()));
    if v_n > 0 and privado.emitir_alerta('reenvio_sem_codigo', v_n) then
      v_avisos := v_avisos + 1;
    end if;
  end if;
  -- Passadas 72 horas, o arquivo não pode mais existir, tenha a rotina pedido o apagamento ou não.
  select count(*) into v_n from privado.midia m
   where m.motivo_codigo = 'conteudo_retirado' and m.estado in ('recusada', 'expurgada') and not m.guardada_pelo_caso
     and m.recusada_em <= v_agora - interval '72 hours' and not privado.foto_presa_a_caso(m.id)
     and (m.estado = 'recusada' or exists (select 1 from storage.objects o where o.bucket_id = 'midia-perfil'
                                              and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))));
  if v_n > 0 and privado.emitir_alerta('foto_barrada_sem_apagar', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Antes de fazer um ano, e o aviso uma vez por dia até alguém rever.
  select (select count(*) from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= v_agora - interval '11 months')
       + (select count(*) from privado.codigo_de_texto k where coalesce(k.revisto_em, k.criado_em) <= v_agora - interval '11 months')
    into v_n;
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'codigos_de_reenvio_para_rever' and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta('codigos_de_reenvio_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

CREATE OR REPLACE FUNCTION privado.executar_retencao_diaria()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- (chave do resultado, chamada). As chamadas são fixas e qualificadas; nada vem de fora.
  c_passos constant text[][] := array[
    ['guarda_da_apuracao_pendente',     'privado.concluir_guarda_pendente()'],
    ['contas_anonimizadas_limpas',       'privado.limpar_contas_anonimizadas(15)'],
    ['vagas_de_casa_sem_ninguem',        'privado.limpar_vagas_de_casa_sem_ninguem(15)'],
    ['foto_e_perfil_rico_de_contas_excluidas', 'privado.limpar_foto_e_perfil_rico_de_contas_anonimizadas(15)'],
    ['higiene',                          'privado.higienizar_tabelas()'],
    ['eventos_app_limpos',               'privado.limpar_eventos_app(90)'],
    ['expurgo_midia_identidade',         'privado.expurgar_midias_verificacao_identidade()'],
    ['expurgo_midia_perfil',             'privado.expurgar_midias_recusadas()'],
    ['ligacoes_das_ocorrencias',         'privado.guardar_ligacoes_das_ocorrencias()'],
    ['expurgo_chamadas_nao_aceitas',     'privado.limpar_chamadas_expurgadas(90)'],
    ['expurgo_checkin_por_codigo',       'privado.limpar_checkin_por_codigo(90, 500)'],
    ['expurgo_equipe_confianca',         'privado.expurgar_equipe_confianca_inativa(5, 500)'],
    ['expurgo_turnos_antigos',           'privado.expurgar_turnos_antigos(5, 500)'],
    ['expurgo_vagas_antigas',            'privado.expurgar_vagas_antigas(5, 500)'],
    ['suporte_de_conta_excluida',        'privado.encerrar_suporte_de_conta_excluida()'],
    ['marcas_de_sessao_encerrada',       'privado.apagar_marcas_de_sessao_encerrada(5000)'],
    ['ocorrencias_vencidas',             'privado.apagar_ocorrencias_vencidas(500)'],
    ['decisoes_da_foto_vencidas',        'privado.apagar_decisoes_da_foto_vencidas(1000)'],
    ['revisoes_de_foto_vencidas',        'privado.apagar_revisoes_de_foto_vencidas(1000)'],
    ['expurgo_marcas_notificacao',       'privado.limpar_marcas_notificacao(5, 1000)'],
    ['expurgo_registros_acesso',         'privado.limpar_registros_acesso(6, 1000)'],
    ['expurgo_inventario_leituras',      'privado.limpar_inventario_leituras_registro_acesso(5, 1000)'],
    ['guarda_da_apuracao_vencida',      'privado.limpar_guarda_da_apuracao()']
  ];
  v_resultado jsonb := jsonb_build_object('executado_em', privado.agora());
  v_falhas    jsonb := '[]'::jsonb;
  v_valor     jsonb;
begin
  for i in 1 .. array_length(c_passos, 1) loop
    begin
      if c_passos[i][1] in ('expurgo_chamadas_nao_aceitas', 'expurgo_turnos_antigos', 'expurgo_vagas_antigas')
         and v_falhas @> '[{"passo": "ligacoes_das_ocorrencias"}]' then
        raise exception 'o passo ligacoes_das_ocorrencias falhou' using errcode = 'object_not_in_prerequisite_state';
      end if;
      execute format('select to_jsonb(%s)', c_passos[i][2]) into v_valor;
    exception when others then
      v_valor := null;
      v_falhas := v_falhas || jsonb_build_object('passo', c_passos[i][1], 'sqlstate', sqlstate);
      begin
        perform privado.registrar_falha_execucao('executar_retencao_diaria', 'retencao_passo_falhou',
          jsonb_build_object('passo', c_passos[i][1], 'sqlstate', sqlstate));
      exception when others then
        null;  -- a falha segue no retorno ('falhas'); o registro não pode parar a rotina
      end;
    end;
    v_resultado := v_resultado || jsonb_build_object(c_passos[i][1], v_valor);
  end loop;

  return v_resultado || jsonb_build_object('falhas', v_falhas);
end $function$;

create or replace function privado.operacao_revisar_texto(texto text, operador_id uuid, liberar boolean default false)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_codigo text := privado.codigo_do_texto(operacao_revisar_texto.texto);
  v_ids    uuid[];
  v_casos  jsonb;
  v_k      record;
begin
  perform privado.operacao_exigir_operador(operacao_revisar_texto.operador_id, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = operacao_revisar_texto.operador_id) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_codigo is null then
    perform public.erro(422, 'campo_obrigatorio', 'texto');
  end if;
  -- O conjunto é travado antes de conferido: libera-se o que foi conferido, e o código marcado depois fica.
  perform privado.travar_codigos(array[v_codigo]);
  v_ids := array(select k.id from privado.codigo_de_texto k where k.codigo = v_codigo for update);
  for v_k in select distinct k.escondido_id from privado.codigo_de_texto k where k.id = any (v_ids) and k.escondido_id is not null loop
    perform privado.exigir_equipe_do_texto(v_k.escondido_id, operacao_revisar_texto.operador_id);
  end loop;
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('retirada', k.escondido_id, 'conteudo', e.conteudo, 'so_de_quem_publicou', k.so_do_autor,
           'criado_em', k.criado_em)) order by k.criado_em), '[]')
    into v_casos
    from privado.codigo_de_texto k left join privado.conteudo_escondido e on e.id = k.escondido_id
   where k.id = any (v_ids);
  if operacao_revisar_texto.liberar then
    insert into privado.liberacao_de_texto (escondido_id, liberado_por)
    select k.escondido_id, operacao_revisar_texto.operador_id from privado.codigo_de_texto k where k.id = any (v_ids);
    delete from privado.codigo_de_texto k where k.id = any (v_ids);
  end if;
  return jsonb_build_object('casou', v_casos <> '[]', 'codigos', v_casos, 'liberado', coalesce(operacao_revisar_texto.liberar, false) and v_casos <> '[]');
end $$;

drop function privado.operacao_manter_codigos(text, text, text, uuid), privado.operacao_apagar_codigos(text, text, text, uuid),
  privado.rever_lote(text, text, text, text, uuid), privado.lotes_para_rever(), privado.codigos_de_reenvio(),
  privado.apagar_revisoes_de_codigo_vencidas(integer);
drop table privado.revisao_de_codigo;
commit;
