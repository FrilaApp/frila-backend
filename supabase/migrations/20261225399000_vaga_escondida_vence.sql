-- 20261225399000_vaga_escondida_vence.sql
--
-- A vaga inteira escondida pela equipe ficava com quem recebe, traje, observações e endereço sem prazo. Passa a vencer em 6
-- meses, com alerta à equipe 7 dias antes. Sem denúncia sobre a vaga, a escondida espera o fim do último turno; com
-- denúncia, o prazo é o da decisão, mesmo com turno por terminar, e o alerta diz que há turno. Denúncia aberta, contestação, outra retirada
-- do mesmo texto e pedido de autoridade seguram. O endereço e o ponto seguem com o turno (5 anos), salvo quando o problema
-- está neles.

alter table privado.vaga_ocultada
  add column aviso_de_apagamento_em   timestamptz,
  add column apagado_em               timestamptz,
  add column endereco_apagado_em      timestamptz,
  add column endereco_no_problema     boolean not null default false,
  add column contestada_ate           timestamptz,
  add column contestacao_respondida_em timestamptz;

comment on column privado.vaga_ocultada.apagado_em is
  'Quando quem recebe, traje e observações saíram. Depois disso a vaga não se reexibe.';

-- Havia denúncia sobre a vaga quando ela foi escondida.
create function privado.vaga_escondida_por_denuncia(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.vaga_ocultada o
      join privado.denuncia_detalhe d on d.vaga_id = o.vaga_id
      join public.ocorrencia c on c.id = d.ocorrencia_id
     where o.vaga_id = p_vaga and c.tipo = 'denuncia' and c.criada_em <= o.oculta_em)
$$;

-- Seis meses depois de esconder. Sem denúncia, com turno que termina depois disso, no fim dele.
create function privado.vaga_escondida_vence_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select greatest(o.oculta_em + interval '6 months',
                  (select max(p.fim_em) from public.posicao p
                    where p.vaga_id = o.vaga_id and p.estado <> 'cancelada' and not privado.vaga_escondida_por_denuncia(p_vaga)))
    from privado.vaga_ocultada o where o.vaga_id = p_vaga
$$;

create function privado.vaga_escondida_presa(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.vaga_ocultada o
     where o.vaga_id = p_vaga
       and (o.contestada_ate is not null and o.contestacao_respondida_em is null
            or privado.dado_segurado_por_outro(p_vaga, '00000000-0000-0000-0000-000000000000', true)
            or exists (select 1 from unnest(privado.vagas_derivadas(array[p_vaga])) d (id)
                        where cardinality(privado.ordens_que_prendem('vaga', d.id)) > 0)
            or exists (select 1
                         from public.ocorrencia c
                         left join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
                         left join privado.guarda_menor g on g.ocorrencia_id = c.id
                        where c.tipo = 'denuncia'
                          and (c.resolvido_em is null
                               or privado.contestacao_pendente(d.escondido_id)
                               or d.separada_em is not null and case when g.marca is null then true
                                                                     when g.marca = 'indicio' then g.validado_em is null
                                                                     when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                                     else false end)
                          and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = p_vaga))))
$$;

create function privado.apagar_vaga_escondida_vencida()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  c_marcas constant text[] := array['Expurgado (LGPD)', '[removido por exclusão de conta]'];
  v_vaga     uuid;
  o          privado.vaga_ocultada%rowtype;
  v_endereco boolean;
  v_total    integer := 0;
begin
  for v_vaga in
    select x.vaga_id from privado.vaga_ocultada x
     where (x.apagado_em is null or x.endereco_apagado_em is null)
       and x.aviso_de_apagamento_em <= privado.agora() - interval '7 days'
       and privado.vaga_escondida_vence_em(x.vaga_id) <= privado.agora()
     order by x.vaga_id
  loop
    -- A vaga antes da retirada, na ordem da reexibição. Travadas as duas, as guardas são lidas de novo.
    perform 1 from public.vaga v where v.id = v_vaga for no key update skip locked;
    continue when not found;
    select * into o from privado.vaga_ocultada x where x.vaga_id = v_vaga for update;
    continue when not found or privado.vaga_escondida_presa(v_vaga);

    v_endereco := o.endereco_apagado_em is null
      and (o.endereco_no_problema or not privado.fica_pelo_turno(v_vaga, true))
      and not privado.dado_segurado_por_outro(v_vaga, '00000000-0000-0000-0000-000000000000', false);
    continue when o.apagado_em is not null and not v_endereco;

    update public.vaga v
       set responsavel_local = case when o.apagado_em is null and not v.responsavel_local = any (c_marcas)
                                    then 'Texto não disponível' else v.responsavel_local end,
           traje             = case when o.apagado_em is null then null else v.traje end,
           observacoes       = case when o.apagado_em is null then null else v.observacoes end,
           local             = case when v_endereco and not v.local = any (c_marcas) then 'Texto não disponível' else v.local end,
           ponto             = case when v_endereco then privado.ponto_expurgado() else v.ponto end
     where v.id = v_vaga;

    update privado.vaga_ocultada x
       set apagado_em          = coalesce(x.apagado_em, privado.agora()),
           endereco_apagado_em = case when v_endereco then privado.agora() else x.endereco_apagado_em end
     where x.vaga_id = v_vaga;
    v_total := v_total + 1;
  end loop;
  return v_total;
end $$;

-- A contestação vencida sem resposta e o aviso de 7 dias antes de apagar.
create function privado.avisar_vaga_escondida()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_c     record;
begin
  for v_c in
    select 'contestacao_vencida_' || left(replace(o.ocorrencia_id::text, '-', ''), 8) as codigo
      from privado.vaga_ocultada o
     where o.contestacao_respondida_em is null and o.contestada_ate <= v_agora
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;

  for v_c in
    -- Com turno que termina depois do apagamento, o código diz: a equipe avisa antes quem tem o turno.
    select o.vaga_id, 'apagamento_em_7_dias_'
             || case when exists (select 1 from public.posicao p join public.turno t on t.posicao_id = p.id
                                   where p.vaga_id = o.vaga_id and p.estado <> 'cancelada'
                                     and p.fim_em > greatest(privado.vaga_escondida_vence_em(o.vaga_id), v_agora + interval '7 days'))
                     then 'turno_' else '' end
             || left(replace(o.ocorrencia_id::text, '-', ''), 8) as codigo
      from privado.vaga_ocultada o
     where o.aviso_de_apagamento_em is null and o.apagado_em is null
       and privado.vaga_escondida_vence_em(o.vaga_id) <= v_agora + interval '7 days'
     for no key update of o skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.vaga_ocultada o set aviso_de_apagamento_em = v_agora where o.vaga_id = v_c.vaga_id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;
end $$;

-- A vaga escondida a que um protocolo se refere: o da própria retirada ou o da denúncia sobre a vaga.
create function privado.vaga_escondida_do_protocolo(p_oc uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select o.vaga_id from privado.vaga_ocultada o where o.ocorrencia_id = p_oc
  union all
  select o.vaga_id
    from public.ocorrencia c
    join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
    join privado.vaga_ocultada o on o.vaga_id = d.vaga_id
   where c.id = p_oc and c.tipo = 'denuncia' and d.escondido_id is null
   limit 1
$$;

create function privado.marcar_contestacao_da_vaga(p_oc uuid, p_acao text, p_motivo text, p_op uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  o         privado.vaga_ocultada%rowtype;
  v_vaga    public.vaga%rowtype;
  v_ate     timestamptz;
begin
  select * into v_vaga from public.vaga v where v.id = privado.vaga_escondida_do_protocolo(p_oc) for no key update;
  -- Quem escondeu pode registrar a contestação; quem publicou, a casa e quem é parte na denúncia, não.
  perform privado.operacao_exigir_operador(p_op, v_vaga.publicado_por);
  if exists (select 1 from public.membro_estabelecimento m where m.usuario_id = p_op and m.estabelecimento_id = v_vaga.estabelecimento_id)
     or exists (select 1 from public.ocorrencia c where c.id = p_oc and c.tipo = 'denuncia')
        and privado.tem_relacao_com_a_denuncia(p_oc, p_op) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_acao is null or p_acao not in ('em_analise', 'respondida') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;
  if p_motivo is null or length(p_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select * into o from privado.vaga_ocultada x where x.vaga_id = v_vaga.id for update;

  if p_acao = 'em_analise' then
    if o.apagado_em is not null then
      perform public.erro(409, 'conteudo_apagado');
    end if;
    v_ate := privado.agora() + interval '30 days';
    update privado.vaga_ocultada x set contestada_ate = v_ate, contestacao_respondida_em = null where x.vaga_id = o.vaga_id;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao', p_motivo);
  else
    if o.contestada_ate is null or o.contestacao_respondida_em is not null then
      perform public.erro(409, 'sem_contestacao_aberta');
    end if;
    update privado.vaga_ocultada x set contestacao_respondida_em = privado.agora() where x.vaga_id = o.vaga_id;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao_respondida', p_motivo);
  end if;

  return jsonb_strip_nulls(jsonb_build_object('ocorrencia_id', p_oc, 'vaga_id', o.vaga_id, 'acao', p_acao, 'em_analise_ate', v_ate,
           'apaga_a_partir_de', case when p_acao = 'respondida'
                                     then greatest(privado.vaga_escondida_vence_em(o.vaga_id), privado.agora(),
                                                   coalesce(o.aviso_de_apagamento_em, privado.agora()) + interval '7 days') end));
end $$;

-- O problema está no endereço: ele e o ponto saem com os textos, mesmo com turno.
create function privado.operacao_marcar_endereco_da_vaga(vaga_id uuid, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := vaga_id;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_vaga   public.vaga%rowtype;
  v_oc     uuid;
begin
  select * into v_vaga from public.vaga v where v.id = v_id for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'vaga_id');
  end if;
  perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);
  if exists (select 1 from public.membro_estabelecimento m where m.usuario_id = v_op and m.estabelecimento_id = v_vaga.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  update privado.vaga_ocultada o set endereco_no_problema = true where o.vaga_id = v_id;
  if not found then
    perform public.erro(422, 'campo_invalido', 'vaga_nao_ocultada');
  end if;
  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_vaga.publicado_por, v_vaga.estabelecimento_id, v_op, 'Moderação Endereço no problema: ' || v_motivo,
          privado.agora(), privado.agora(), 'Endereço apontado pela Equipe Frila na vaga escondida.')
  returning id into v_oc;
  return jsonb_build_object('vaga_id', v_id, 'endereco_no_problema', true, 'ocorrencia_id', v_oc);
end $$;

revoke all on function privado.vaga_escondida_por_denuncia(uuid), privado.vaga_escondida_vence_em(uuid), privado.vaga_escondida_presa(uuid), privado.apagar_vaga_escondida_vencida(),
  privado.avisar_vaga_escondida(), privado.vaga_escondida_do_protocolo(uuid), privado.marcar_contestacao_da_vaga(uuid, text, text, uuid),
  privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid) from public, anon, authenticated;
grant execute on function privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid) to service_role;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.vigiar_contestacoes()', 1,
     $a$for v_c in
    select 'contestacao_vencida_'$a$,
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  for v_c in
    select 'contestacao_vencida_'$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- A vaga inteira escondida tem a marca própria.
  if privado.vaga_escondida_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_da_vaga(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 1,
     'delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     $b$if exists (select 1 from privado.vaga_ocultada o where o.vaga_id = v_vaga_id and o.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;
    delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;$b$),
    -- Conta excluída: os 15 dias da exclusão valem, com as mesmas guardas. A trava e a limpeza leem as mesmas vagas.
    ('privado.limpar_contas_anonimizadas(integer)', 2,
     'where g.publicado_por = v_candidato.id',
     $b$where g.publicado_por = v_candidato.id
       and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     'where not s.em_uso',
     'where not s.em_uso and not privado.vaga_escondida_presa(g.id)'),
    ('privado.executar_retencao_diaria()', 1,
     $a$['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],$a$,
     $b$['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],
    ['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$b$)
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> r.vezes * length(r.antes) then
      raise exception 'vaga_escondida_vence: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
