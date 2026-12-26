-- Volta de 20261225280000 (ocultar não encerra denúncia). Volte junto a função `enviar-email` e o `scripts/moderar.sh`.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-ocultar-nao-encerra-denuncia.sql
--
-- RECUSA, sem mudar nada, se alguma das quatro funções não estiver como a ida a deixou: outra migração a mudou, e esta volta
-- apagaria o que ela fez. Depois dela, ocultar volta a encerrar a denúncia de turno da vaga; o que está aberto continua aberto.
begin;
do $guarda$
declare f record;
begin
  for f in select * from (values
    ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)', '41cc3b0a8c8388ac1883075ecdd10452'),
    ('privado.dados_do_email(uuid)', '653f3f3b2984081d22ed17afd26ed8fb'),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)', '4f49bb1e040bd5088fdc48aa634d5cf8'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)', '65ba89952eb306396cca312211d5edad')
  ) as v(funcao, marca) loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = f.funcao::regprocedure) is distinct from f.marca then
      raise exception 'voltar_ocultar_nao_encerra: % não está como a ida deixou', f.funcao;
    end if;
  end loop;
end $guarda$;

create function privado.faltas_suspensas_da_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('posicao_id', p.id, 'ocorrencia_id', d.ocorrencia_id) order by p.id), '[]'::jsonb)
    from public.posicao p
   cross join lateral privado.denuncia_que_suspende_falta(p.id) d
   where p.vaga_id = p_vaga and p.falta and d.resolvido_em is null and not privado.denuncia_espera_decisao(d.ocorrencia_id)
$$;

create function privado.aviso_de_faltas(p_faltas jsonb)
returns jsonb language sql immutable set search_path to '' as $$
  select case when jsonb_array_length(p_faltas) = 0 then '{}'::jsonb
              else jsonb_build_object(
                'faltas_que_voltam_a_contar', p_faltas,
                'aviso', 'Estas faltas estavam suspensas por denúncia da própria pessoa e voltaram a contar. Decida se anula cada uma com privado.anular_falta (supabase/operacao/anular-falta.sql).') end
$$;

revoke all on function privado.faltas_suspensas_da_vaga(uuid), privado.aviso_de_faltas(jsonb) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION privado.operacao_moderar_conteudo(vaga_id uuid, acao text, motivo text, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_vaga_id  uuid := operacao_moderar_conteudo.vaga_id;
  v_acao     text := pg_catalog.btrim(operacao_moderar_conteudo.acao);
  v_motivo   text := pg_catalog.btrim(operacao_moderar_conteudo.motivo);
  v_operador uuid := operacao_moderar_conteudo.operador_id;
  v_vaga     public.vaga%rowtype;
  v_agora    timestamptz := privado.agora();
  v_oc_id    uuid;
  v_retirada uuid;
  v_faltas   jsonb;
begin
  if v_vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;

  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;

  select * into v_vaga
    from public.vaga g
   where g.id = v_vaga_id
     for update;

  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);

  if v_acao is null or v_acao not in ('ocultar', 'reexibir') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;

  if v_acao = 'ocultar' then
    if privado.vaga_oculta(v_vaga_id) then
      return jsonb_build_object(
        'vaga_id',          v_vaga_id,
        'estado_atual',     v_vaga.estado,
        'oculta',           true,
        'ja_estava_oculta', true
      );
    end if;

    -- Só a vaga que ainda é oferecida tem o que ocultar.
    if v_vaga.estado not in ('publicada', 'preenchida') then
      perform public.erro(422, 'campo_invalido', 'estado_da_vaga');
    end if;

    -- `suporte`, não `denuncia`: a denúncia é de quem a abriu (`denunciar`), e esta
    -- ocorrência é a ação da Equipe Frila sobre ela.
    insert into public.ocorrencia (
      tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado
    ) values (
      'suporte',
      v_vaga.publicado_por,
      v_vaga.estabelecimento_id,
      v_operador,
      'Moderação Diretriz 1.2: ' || v_motivo,
      v_agora,
      v_agora,
      'Vaga ocultada em até 24h pela Equipe Frila, sem cancelar os turnos confirmados.'
    ) returning id into v_oc_id;

    insert into privado.vaga_ocultada (vaga_id, ocorrencia_id, oculta_em)
    values (v_vaga_id, v_oc_id, v_agora);

    -- Fecha denúncias abertas associadas à vaga denunciada (Diretriz 1.2, Item 21c)
    -- Fechamento estrito por turno da vaga moderada: denúncias de outras vagas do mesmo
    -- estabelecimento ou contra o perfil do estabelecimento permanecem abertas e vencíveis.
    v_faltas := privado.faltas_suspensas_da_vaga(v_vaga_id);
    update public.ocorrencia o
       set resolvido_em = v_agora,
           resultado    = coalesce(o.resultado, 'Conteúdo moderado em até 24h pela Equipe Frila (Diretriz 1.2).')
     where o.tipo = 'denuncia'
       and o.resolvido_em is null
       and not privado.denuncia_espera_decisao(o.id)
       and not privado.denuncia_separada(o.id)
       and exists (
         select 1 from public.turno t
           join public.posicao p on p.id = t.posicao_id
          where p.vaga_id = v_vaga_id
            and t.id = o.turno_id
       );

    return jsonb_build_object(
      'vaga_id',       v_vaga_id,
      'estado_atual',  v_vaga.estado,
      'oculta',        true,
      'ocorrencia_id', v_oc_id,
      'acao',          'ocultar',
      'moderado_em',   v_agora
    ) || privado.aviso_de_faltas(v_faltas);
  else -- v_acao = 'reexibir'
    -- Só a vaga que a Equipe ocultou. Reexibir tira a marca e não mexe no `estado`: a
    -- vaga que a casa cancelou (antes ou depois de ocultada) segue cancelada.
    if not privado.vaga_oculta(v_vaga_id) then
      perform public.erro(422, 'campo_invalido', 'vaga_nao_ocultada');
    end if;

    delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;

    insert into public.ocorrencia (
      tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado
    ) values (
      'suporte',
      v_vaga.publicado_por,
      v_vaga.estabelecimento_id,
      v_operador,
      'Moderação Reexibir: ' || v_motivo,
      v_agora,
      v_agora,
      'Vaga reexibida pela Equipe Frila após análise da moderação.'
    ) returning id into v_oc_id;
    insert into privado.devolucao_da_retirada (devolucao_id, retirada_id) select v_oc_id, v_retirada where v_retirada is not null;

    -- O despacho que chegou enquanto ela estava oculta saiu sem ninguém; esta volta a
    -- oferecê-la a quem ainda não recebeu (despacho é único por vaga e profissional).
    if v_vaga.estado = 'publicada' and v_vaga.inicio_em > v_agora then
      perform pgmq.send('despacho', jsonb_build_object(
        'vaga_id', v_vaga_id,
        'motivo',  'reexibicao'));
    end if;

    return jsonb_build_object(
      'vaga_id',       v_vaga_id,
      'estado_atual',  v_vaga.estado,
      'oculta',        false,
      'ocorrencia_id', v_oc_id,
      'acao',          'reexibir',
      'moderado_em',   v_agora
    );
  end if;
end $function$;

CREATE OR REPLACE FUNCTION privado.operacao_moderar_texto(vaga_id uuid, acao text, motivo text, operador_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_vaga_id  uuid := operacao_moderar_texto.vaga_id;
  v_acao     text := pg_catalog.btrim(operacao_moderar_texto.acao);
  v_motivo   text := pg_catalog.btrim(operacao_moderar_texto.motivo);
  v_operador uuid := operacao_moderar_texto.operador_id;
  v_vaga     public.vaga%rowtype;
  v_guardado privado.texto_da_vaga_ocultado%rowtype;
  v_agora    timestamptz := privado.agora();
  v_oc_id    uuid;
  v_retirada uuid;
  v_faltas   jsonb;
begin
  if v_vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;
  if v_motivo is null or v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;

  select * into v_vaga from public.vaga g where g.id = v_vaga_id for update;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);

  if v_acao is null or v_acao not in ('ocultar', 'reexibir') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;

  if v_acao = 'ocultar' then
    -- Reenvio: devolve o que já foi feito, sem gravar uma segunda ocorrência.
    if privado.texto_da_vaga_oculto(v_vaga_id) then
      return jsonb_build_object(
        'vaga_id',              v_vaga_id,
        'texto_oculto',        true,
        'ja_estava_oculto',    true);
    end if;

    insert into public.ocorrencia (
      tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado
    ) values (
      'suporte',
      v_vaga.publicado_por,
      v_vaga.estabelecimento_id,
      v_operador,
      'Moderação Diretriz 1.2 (texto): ' || v_motivo,
      v_agora,
      v_agora,
      'Texto livre da vaga ocultado em até 24h pela Equipe Frila; a vaga segue no ar.'
    ) returning id into v_oc_id;

    insert into privado.texto_da_vaga_ocultado
      (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
    values
      (v_vaga_id, v_oc_id, v_agora, v_vaga.responsavel_local, v_vaga.traje, v_vaga.observacoes);

    -- O texto sai da linha. `responsavel_local` é not null e recebe o marcador neutro,
    -- como a retenção faz com o motivo da ocorrência.
    update public.vaga g
       set responsavel_local = 'Texto não disponível',
           traje             = null,
           observacoes       = null
     where g.id = v_vaga_id;

    -- Fecha denúncias abertas associadas à vaga (Diretriz 1.2, Item 21c)
    -- Fechamento estrito por turno da vaga moderada: denúncias de outras vagas do mesmo
    -- estabelecimento ou contra o perfil do estabelecimento permanecem abertas e vencíveis.
    v_faltas := privado.faltas_suspensas_da_vaga(v_vaga_id);
    update public.ocorrencia o
       set resolvido_em = v_agora,
           resultado    = coalesce(o.resultado, 'Texto ofensivo moderado em até 24h pela Equipe Frila (Diretriz 1.2).')
     where o.tipo = 'denuncia'
       and o.resolvido_em is null
       and not privado.denuncia_espera_decisao(o.id)
       and not privado.denuncia_separada(o.id)
       and exists (
         select 1 from public.turno t
           join public.posicao p on p.id = t.posicao_id
          where p.vaga_id = v_vaga_id
            and t.id = o.turno_id
       );

    return jsonb_build_object(
      'vaga_id',       v_vaga_id,
      'texto_oculto',  true,
      'ocorrencia_id', v_oc_id,
      'acao',          'ocultar',
      'moderado_em',   v_agora
    ) || privado.aviso_de_faltas(v_faltas);
  else
    -- reexibir
    select * into v_guardado
      from privado.texto_da_vaga_ocultado o
     where o.vaga_id = v_vaga_id;

    if not found then
      perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;

    if exists (select 1 from privado.conteudo_escondido e
                where e.conteudo = 'texto_vaga' and e.referencia = v_vaga_id and e.devolvido_em is null and e.original ? 'texto') then
      perform public.erro(409, 'conteudo_em_denuncia', 'vaga_id');
    end if;

    delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;

    update public.vaga g
       set responsavel_local = v_guardado.responsavel_local,
           traje             = v_guardado.traje,
           observacoes       = v_guardado.observacoes
     where g.id = v_vaga_id;

    insert into public.ocorrencia (
      tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado
    ) values (
      'suporte',
      v_vaga.publicado_por,
      v_vaga.estabelecimento_id,
      v_operador,
      'Moderação Reexibir (texto): ' || v_motivo,
      v_agora,
      v_agora,
      'Texto livre da vaga reexibido pela Equipe Frila após análise.'
    ) returning id into v_oc_id;
    insert into privado.devolucao_da_retirada (devolucao_id, retirada_id) select v_oc_id, v_retirada where v_retirada is not null;

    return jsonb_build_object(
      'vaga_id',       v_vaga_id,
      'texto_oculto',  false,
      'ocorrencia_id', v_oc_id,
      'acao',          'reexibir',
      'moderado_em',   v_agora
    );
  end if;
end $function$;

CREATE OR REPLACE FUNCTION privado.aplicar_ma_fe(ocorrencia_id uuid, motivo text, operador_id uuid, reconhecer boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id     uuid := aplicar_ma_fe.ocorrencia_id;
  v_op     uuid := aplicar_ma_fe.operador_id;
  v_sim    boolean := coalesce(aplicar_ma_fe.reconhecer, true);
  v_agora  timestamptz := privado.agora();
  v_motivo text;
  v_o      public.ocorrencia%rowtype;
  v_antes  timestamptz;
  v_ate    timestamptz;
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_sim = exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_id and d.ma_fe_em is not null) then
    return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', false);
  end if;

  if v_sim then
    -- O aviso fala do efeito automático, que só existe com a chave ligada. Desfazer vale sempre.
    if not (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
      perform public.erro(409, 'denuncia_urgente_desligada');
    end if;
    -- Só depois da análise, e nunca na denúncia que a equipe confirmou: retirou o conteúdo, ocultou a vaga ou o texto, ou anulou a falta.
    if v_o.resolvido_em is null then
      perform public.erro(409, 'denuncia_aberta');
    end if;
    if privado.denuncia_separada(v_id) then
      perform public.erro(409, 'caso_separado');
    end if;
    if v_o.resultado is distinct from 'Denúncia analisada e encerrada pela Equipe Frila.'
       or exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id and e.decisao = 'retirar') then
      perform public.erro(409, 'denuncia_confirmada');
    end if;
  end if;
  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;

  insert into privado.denuncia_detalhe as d (ocorrencia_id, ma_fe_em, ma_fe_motivo) values (v_id, case when v_sim then v_agora end, v_motivo)
  on conflict on constraint denuncia_detalhe_pkey do update set ma_fe_em = excluded.ma_fe_em, ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_op, case when v_sim then 'Má-fé reconhecida, denúncia ' else 'Má-fé desfeita, denúncia ' end || v_id || ': ' || v_motivo,
          v_agora, v_agora, 'Registro interno da Equipe Frila.');
  perform pgmq.send('email', jsonb_build_object('tipo', 'ma_fe', 'ocorrencia_id', v_id));
  return jsonb_build_object('ocorrencia_id', v_id, 'ma_fe', v_sim, 'mudou', true, 'em_90_dias', privado.denuncias_de_ma_fe(v_o.autor_id),
                            'sem_automatico_ate', privado.sem_automatico_ate(v_o.autor_id),
                            'emails', coalesce((select jsonb_build_array((x.dados - 'para') || '{"lado": "quem_denunciou"}') from (select privado.dados_do_email_da_ma_fe(v_id) as dados) x where x.dados is not null), '[]'::jsonb));
end $function$;

CREATE OR REPLACE FUNCTION privado.dados_do_email(p_ocorrencia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.ocorrencia%rowtype;
  v_email  text;
  v_estado public.estado_conta;
  v_prazo  date;
  v_decidir timestamptz;
  v_automatico text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia_id;
  if not found then
    return null;
  end if;

  select u.email::text, u.estado into v_email, v_estado
    from public.usuario u where u.id = v_o.autor_id;

  select d.automatico into v_automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;
  if v_o.tipo = 'denuncia' and (privado.motivo_urgente(v_o.motivo) or v_automatico is not null) then
    v_decidir := privado.denuncia_decidir_ate(v_o.id);
    v_prazo   := (v_decidir at time zone 'America/Sao_Paulo')::date;
  else
    v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));
  end if;

  return jsonb_build_object(
    'ocorrencia_id',      v_o.id,
    'tipo',               v_o.tipo::text,
    'motivo',             v_o.motivo,
    'criada_em',          v_o.criada_em,
    'prazo_resposta_ate', v_prazo,
    -- A casa ou a pessoa, sem dizer qual: o e-mail da equipe cita o protocolo, e quem
    -- abre o protocolo vê o resto.
    'alvo_tipo',          case
                            when v_o.estabelecimento_id is not null then 'estabelecimento'
                            when v_o.usuario_id is not null         then 'profissional'
                          end,
    'equipe_pendente',    v_o.email_equipe_em is null,
    -- Conta anonimizada perdeu o endereço (RF25): não há para onde mandar, e insistir
    -- seria retentativa infinita. `suspensa` continua recebendo — é justamente quem
    -- precisa do protocolo da contestação (RF24).
    'autor_pendente',     v_o.email_autor_em is null
                            and v_email is not null
                            and v_estado <> 'anonimizada'
                            and not exists (select 1 from privado.denuncia_detalhe d left join privado.conteudo_escondido e on e.id = d.escondido_id
                                             where d.ocorrencia_id = v_o.id and v_o.resolvido_em is not null and (e.decisao is not null or d.fora_do_frila_em is not null)),
    'autor_email',        case when v_estado <> 'anonimizada' then v_email end,
    'tentativas',         v_o.email_tentativas
  ) || case when v_decidir is null then '{}'::jsonb
            else jsonb_build_object('decidir_ate', v_decidir, 'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end
    -- Em `outro`, o prazo do alerta e da fila depende da foto (`privado.denuncia_prazo_ate`).
    || case when v_o.tipo = 'denuncia' and v_o.motivo = 'outro' then jsonb_build_object('com_foto', v_o.midia_id is not null) else '{}'::jsonb end
    || case when v_automatico in ('limite', 'ma_fe') then jsonb_build_object('freio', v_automatico) else '{}'::jsonb end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end;
end $function$;

drop function privado.vaga_da_denuncia(uuid);
commit;
