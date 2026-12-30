-- 20261225290000_responder_a_quem_denunciou.sql
--
-- A equipe responde por e-mail a quem denunciou. O banco diz a quem ainda falta responder, com os dois prazos contados do registro
-- da denúncia (análise e resposta, 5 dias úteis), e grava quando a resposta saiu, qual modelo e quem respondeu; o pedido de mais
-- informação fica em campo próprio e não conta como resposta. Quem tem decisão com e-mail automático só conta como avisado com o
-- envio registrado ou com o pedido na fila: se ele não saiu, entra na lista, e a equipe manda o mesmo texto à mão. A má-fé passa a
-- guardar quando o e-mail saiu. Sem cópia do e-mail. Os campos ficam em `denuncia_detalhe`: guarda,
-- apuração e exclusão de conta os tratam como o resto da denúncia. Na exportação, quem denunciou vê só as duas datas.
--
-- Volta: supabase/operacao/voltar-responder-a-quem-denunciou.sql.

set local lock_timeout = '5s';

alter table privado.denuncia_detalhe
  add column respondida_em        timestamptz,
  add column modelo_da_resposta   text,
  add column respondida_por       uuid,
  add column informacao_pedida_em timestamptz,
  add column ma_fe_avisada_em     timestamptz,
  add constraint denuncia_detalhe_modelo_da_resposta check (modelo_da_resposta in ('F1', 'F2', 'F3', 'automatico_a_mao', 'sem_resposta_conta_excluida')),
  add constraint denuncia_detalhe_resposta_datada check ((respondida_em is not null) = (coalesce(modelo_da_resposta, '') in ('F1', 'F2', 'automatico_a_mao'))),
  add constraint denuncia_detalhe_resposta_assinada check ((modelo_da_resposta is not null) = (respondida_por is not null)),
  add constraint denuncia_detalhe_informacao_datada check (modelo_da_resposta is distinct from 'F3' or informacao_pedida_em is not null);

comment on column privado.denuncia_detalhe.respondida_em is 'Quando a resposta saiu para quem denunciou, à mão (F1, F2 ou o texto do automático).';
comment on column privado.denuncia_detalhe.ma_fe_avisada_em is 'Quando o e-mail automático de má-fé saiu.';
comment on column privado.denuncia_detalhe.modelo_da_resposta is 'O último modelo registrado; F3 é pedido de informação, e não resposta.';
comment on column privado.denuncia_detalhe.respondida_por is 'A conta da equipe que registrou. Não é dita a quem denunciou nem sai na exportação.';
comment on column privado.denuncia_detalhe.informacao_pedida_em is 'Quando se pediu mais informação a quem denunciou (F3).';

-- Avisado é quem tem o envio registrado, ou o pedido ainda na fila. Decisão sem um nem outro não avisou ninguém.
create function privado.denuncia_avisada_por_email(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia
                    and (d.email_decisao_em is not null or d.ma_fe_avisada_em is not null))
      or exists (select 1 from pgmq.q_email q where q.message ->> 'tipo' in ('decisao_denuncia', 'ma_fe')
                    and q.message ->> 'ocorrencia_id' = p_ocorrencia::text)
$$;

-- Havia e-mail automático a mandar, e ele não saiu: fora do Frila, má-fé, ou a decisão do conteúdo tomada no próprio encerramento
-- (mesma transação). Denúncia de conteúdo que já estava decidido e foi só encerrada não tinha e-mail pedido.
create function privado.denuncia_automatico_nao_saiu(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not privado.denuncia_avisada_por_email(p_ocorrencia)
     and exists (select 1 from public.ocorrencia o
                   join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                   left join privado.conteudo_escondido e on e.id = d.escondido_id
                  where o.id = p_ocorrencia
                    and (d.fora_do_frila_em is not null or d.ma_fe_em is not null or coalesce(e.decidido_em = o.resolvido_em, false)))
$$;

-- O e-mail que o automático diria, no formato que a prévia do moderar.sh lê, sem o endereço. Nulo quando não há o que mandar.
create function privado.email_que_nao_saiu(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select case when x.dados is not null then jsonb_build_object('emails', jsonb_build_array((x.dados - 'para') || '{"lado": "quem_denunciou"}')) end
    from (select privado.dados_do_email_da_decisao(
                   case when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.ma_fe_em is not null)
                        then 'ma_fe' else 'decisao_denuncia' end, p_ocorrencia) as dados) x
   where privado.denuncia_automatico_nao_saiu(p_ocorrencia)
$$;

CREATE OR REPLACE FUNCTION privado.registrar_email_da_decisao(p_tipo text, p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  case p_tipo
    when 'ma_fe' then update privado.denuncia_detalhe d set ma_fe_avisada = case when d.ma_fe_em is null then 'desfeita' else 'reconhecida' end,
                                                         ma_fe_avisada_em = privado.agora() where d.ocorrencia_id = p_id;
    when 'conteudo_escondido' then update privado.conteudo_escondido e set email_escondido_em = coalesce(e.email_escondido_em, privado.agora()) where e.id = p_id;
    when 'decisao_conteudo'   then update privado.conteudo_escondido e set email_decisao_em = coalesce(e.email_decisao_em, privado.agora()) where e.id = p_id;
    when 'decisao_denuncia'   then update privado.denuncia_detalhe d set email_decisao_em = coalesce(d.email_decisao_em, privado.agora()) where d.ocorrencia_id = p_id;
  end case;
end $function$;

-- Encerrada e sem resposta. Toda denúncia é encerrada por alguém da equipe. Fora: caso separado, quem foi avisado por e-mail e
-- quem já está registrado. Primeiro risco, assédio, discriminação e os dois de prazo em lei; depois a mais antiga.
create function privado.denuncias_a_responder()
returns table (ocorrencia_id uuid, motivo text, criada_em timestamptz, analise_ate timestamptz, responder_ate date,
               para text, conta_excluida boolean, informacao_pedida_em timestamptz, automatico_nao_saiu boolean)
language sql stable security definer set search_path to '' as $$
  select o.id, o.motivo, o.criada_em, privado.denuncia_decidir_ate(o.id), privado.prazo_de_resposta(o.criada_em),
         case when u.estado <> 'anonimizada' then u.email end, u.estado = 'anonimizada', d.informacao_pedida_em,
         privado.denuncia_automatico_nao_saiu(o.id)
    from public.ocorrencia o
    join public.usuario u on u.id = o.autor_id
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and o.resolvido_em is not null
     and d.respondida_em is null and d.modelo_da_resposta is distinct from 'sem_resposta_conta_excluida'
     and not privado.denuncia_separada(o.id)
     and not privado.denuncia_avisada_por_email(o.id)
   order by o.motivo in ('risco_seguranca', 'assedio', 'discriminacao', 'violencia_mulher', 'conteudo_intimo') desc, o.criada_em, o.id
$$;

create function privado.operacao_registrar_resposta_de_denuncia(ocorrencia_id uuid, modelo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := operacao_registrar_resposta_de_denuncia.ocorrencia_id;
  v_modelo text := pg_catalog.btrim(operacao_registrar_resposta_de_denuncia.modelo);
  v_op     uuid := operacao_registrar_resposta_de_denuncia.operador_id;
  v_o      public.ocorrencia%rowtype;
  v_d      privado.denuncia_detalhe%rowtype;
  v_agora  timestamptz := privado.agora();
begin
  if v_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'ocorrencia_id');
  end if;
  if v_modelo is null or v_modelo not in ('F1', 'F2', 'F3', 'automatico_a_mao', 'sem_resposta_conta_excluida') then
    perform public.erro(422, 'campo_invalido', 'modelo');
  end if;
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_separado');
  end if;
  if privado.denuncia_avisada_por_email(v_id) then
    perform public.erro(409, 'ja_avisada_por_email');
  end if;
  -- F3 pede informação com o caso aberto; os outros respondem ou dão baixa no que já foi encerrado.
  if v_modelo = 'F3' and v_o.resolvido_em is not null then
    perform public.erro(409, 'denuncia_encerrada');
  elsif v_modelo <> 'F3' and v_o.resolvido_em is null then
    perform public.erro(409, 'denuncia_aberta');
  end if;

  -- O primeiro registro vale: o prazo conta dele.
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  if (v_modelo = 'F3' and v_d.informacao_pedida_em is not null)
     or (v_modelo <> 'F3' and (v_d.respondida_em is not null or v_d.modelo_da_resposta is not distinct from 'sem_resposta_conta_excluida')) then
    return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_registrada', true,
                              'modelo', case when v_modelo = 'F3' then 'F3' else v_d.modelo_da_resposta end,
                              'registrada_em', case when v_modelo = 'F3' then v_d.informacao_pedida_em else v_d.respondida_em end);
  end if;
  -- Com o automático que não saiu, o texto é o dele, e não F1 nem F2.
  if v_modelo in ('F1', 'F2') and privado.denuncia_automatico_nao_saiu(v_id) then
    perform public.erro(409, 'automatico_nao_saiu');
  elsif v_modelo = 'automatico_a_mao' and not privado.denuncia_automatico_nao_saiu(v_id) then
    perform public.erro(409, 'sem_automatico');
  end if;
  if v_modelo = 'sem_resposta_conta_excluida'
     and exists (select 1 from public.usuario u where u.id = v_o.autor_id and u.estado <> 'anonimizada') then
    perform public.erro(409, 'conta_ativa');
  end if;

  insert into privado.denuncia_detalhe as d (ocorrencia_id, modelo_da_resposta, respondida_por, respondida_em, informacao_pedida_em)
  values (v_id, v_modelo, v_op, case when v_modelo in ('F1', 'F2', 'automatico_a_mao') then v_agora end, case when v_modelo = 'F3' then v_agora end)
  on conflict on constraint denuncia_detalhe_pkey do update
    set modelo_da_resposta = excluded.modelo_da_resposta, respondida_por = excluded.respondida_por, respondida_em = excluded.respondida_em,
        informacao_pedida_em = coalesce(d.informacao_pedida_em, excluded.informacao_pedida_em);

  return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_registrada', false, 'modelo', v_modelo, 'registrada_em', v_agora);
end $$;

revoke all on function privado.denuncia_avisada_por_email(uuid), privado.denuncia_automatico_nao_saiu(uuid), privado.email_que_nao_saiu(uuid),
  privado.denuncias_a_responder(), privado.operacao_registrar_resposta_de_denuncia(uuid, text, uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION privado.ocorrencias_do_arquivo(p_usuario uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id',           o.id,
           'tipo',         o.tipo,
           'papel',        case when o.autor_id = p_usuario then 'autor' else 'alvo' end,
           'criada_em',    o.criada_em,
           'resolvido_em', o.resolvido_em,
           'motivo',       case when o.autor_id = p_usuario then o.motivo when o.tipo = 'suspensao' then privado.motivo_da_suspensao(o.motivo) end)
         -- Só para quem denunciou, e só as datas: quando foi respondido, e quando se pediu mais informação.
         || coalesce((select jsonb_strip_nulls(jsonb_build_object('respondida_em', d.respondida_em, 'informacao_pedida_em', d.informacao_pedida_em))
                        from privado.denuncia_detalhe d
                       where d.ocorrencia_id = o.id and o.autor_id = p_usuario and o.tipo = 'denuncia'), '{}'::jsonb)
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   -- O que a pessoa abriu. O que ela gravou como equipe (suspensão e atos de tipo suporte) é sobre outras pessoas, e não entra.
   where (o.autor_id = p_usuario
          and (o.tipo in ('denuncia', 'contestacao', 'revisao_despacho', 'cancelamento') or (o.tipo = 'suporte' and o.origem = 'app')))
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$function$;
