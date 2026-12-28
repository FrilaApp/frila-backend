-- 20261225405000_texto_escondido_vence.sql
--
-- O texto de vaga que a equipe esconde à mão (`ocultar-texto`) segue as regras da vaga inteira escondida: 6 meses do que vier
-- por último, esconder ou a decisão que confirmou a violação; sem ela, nunca antes do fim do último turno; só se apaga 7 dias
-- depois de o alerta sair; contestação por protocolo, denúncia, apuração, pedido de autoridade e outra retirada do mesmo texto
-- seguram, inclusive contra o expurgo de 5 anos. A conta excluída leva os 15 dias dela.
--
-- Volta: supabase/operacao/voltar-texto-escondido-vence.sql.

alter table privado.texto_da_vaga_ocultado
  add column aviso_de_apagamento_em    timestamptz,
  add column apagado_em                timestamptz;

comment on column privado.texto_da_vaga_ocultado.apagado_em is
  'Quando quem recebe, traje e observações guardados saíram. Depois disso o texto não se reexibe.';

create table privado.contestacao_do_texto_escondido (
  vaga_id       uuid not null references privado.texto_da_vaga_ocultado (vaga_id) on delete cascade,
  protocolo     uuid not null references public.ocorrencia (id) on delete cascade,
  ate           timestamptz not null,
  respondida_em timestamptz,
  primary key (vaga_id, protocolo)
);
alter table privado.contestacao_do_texto_escondido enable row level security;
revoke all on table privado.contestacao_do_texto_escondido from public, anon, authenticated;
grant  all on table privado.contestacao_do_texto_escondido to service_role;

-- As que a equipe escondeu à mão. As do automático e as de decisão têm o prazo da retirada a que pertencem.
create function privado.textos_escondidos_a_mao()
returns setof privado.texto_da_vaga_ocultado language sql stable security definer set search_path to '' as $$
  select t.* from privado.texto_da_vaga_ocultado t
    join public.ocorrencia o on o.id = t.ocorrencia_id
   where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
$$;

create function privado.texto_escondido_vence_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case
           when c.em is not null then greatest(t.oculto_em, c.em) + interval '6 months'
           else greatest(t.oculto_em + interval '6 months',
                         (select max(p.fim_em) from public.posicao p where p.vaga_id = t.vaga_id and p.estado <> 'cancelada'))
         end
    from privado.texto_da_vaga_ocultado t cross join lateral (select privado.vaga_confirmada_em(t.vaga_id) as em) c
   where t.vaga_id = p_vaga
$$;

-- Como na vaga inteira: o aviso que vale saiu depois da decisão que confirmou.
create function privado.texto_avisado_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select t.aviso_de_apagamento_em from privado.texto_da_vaga_ocultado t
   where t.vaga_id = p_vaga
     and t.aviso_de_apagamento_em >= coalesce(privado.vaga_confirmada_em(p_vaga), t.aviso_de_apagamento_em)
$$;

create function privado.contestacoes_abertas_do_texto(p_vaga uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(c.protocolo order by c.protocolo), '{}')
    from privado.contestacao_do_texto_escondido c where c.vaga_id = p_vaga and c.respondida_em is null
$$;

-- Há contestação marcada, do texto escondido ou da vaga inteira, numa vaga que a retirada alcança.
create function privado.retirada_com_vaga_contestada(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1
      from unnest(privado.vagas_derivadas(array(select privado.vagas_do_registro(p_escondido)
                                                union select privado.vagas_do_texto(p_escondido)))) v (id)
     where cardinality(privado.contestacoes_abertas_do_texto(v.id)) > 0
        or cardinality(privado.contestacoes_abertas_da_vaga(v.id)) > 0)
$$;

-- Trava os pedidos de autoridade antes de olhar, como na vaga inteira.
create function privado.texto_escondido_preso(p_vaga uuid)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
begin
  if not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = p_vaga) then
    return false;
  end if;
  lock table privado.ordem_de_autoridade in share mode;
  return cardinality(privado.contestacoes_abertas_do_texto(p_vaga) || privado.contestacoes_abertas_da_vaga(p_vaga)) > 0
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
                    and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = p_vaga));
end $$;

create function privado.texto_escondido_segura_o_expurgo(p_vaga uuid)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
declare
  t privado.texto_da_vaga_ocultado%rowtype;
begin
  select * into t from privado.textos_escondidos_a_mao() x where x.vaga_id = p_vaga;
  if not found then
    return false;
  end if;
  return privado.texto_escondido_preso(p_vaga)
      or t.apagado_em is null and not coalesce(privado.texto_avisado_em(p_vaga) <= privado.agora() - interval '7 days', false);
end $$;

-- Quem publicou saiu (conta excluída, ou a casa ficou sem ninguém) há 15 dias, e a vaga já não está em uso. O texto só sai
-- por isso 15 dias depois de escondido.
create function privado.quem_publicou_a_vaga_saiu(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from public.vaga g
      join public.usuario u on u.id = g.publicado_por
      join public.estabelecimento e on e.id = g.estabelecimento_id
     where g.id = p_vaga
       and (u.estado = 'anonimizada' and u.anonimizado_em <= privado.agora() - interval '15 days'
            or not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
               and e.sem_membros_em <= privado.agora() - interval '15 days')
       and not (g.estado = 'publicada' and g.inicio_em > privado.agora())
       and not exists (select 1 from public.posicao po join public.turno tu on tu.posicao_id = po.id
                        where po.vaga_id = g.id and po.estado <> 'cancelada' and tu.checkout_em is null
                          and po.fim_em + interval '7 days' >= privado.agora()))
$$;

create function privado.apagar_texto_escondido_vencido()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_r      record;
  t        privado.texto_da_vaga_ocultado%rowtype;
  v_total  integer := 0;
begin
  for v_r in
    select x.vaga_id, x.ocorrencia_id from privado.textos_escondidos_a_mao() x
     where x.apagado_em is null
       and (privado.quem_publicou_a_vaga_saiu(x.vaga_id) and x.oculto_em <= privado.agora() - interval '15 days'
            or privado.texto_avisado_em(x.vaga_id) <= privado.agora() - interval '7 days'
               and privado.texto_escondido_vence_em(x.vaga_id) <= privado.agora())
     order by x.vaga_id
  loop
    -- A vaga antes da retirada, na ordem da reexibição. Travadas as duas, confere-se de novo: é a mesma retirada, ainda
    -- vencida e avisada (ou de quem saiu), e nada a segura.
    perform 1 from public.vaga v where v.id = v_r.vaga_id for no key update skip locked;
    continue when not found;
    select * into t from privado.texto_da_vaga_ocultado x where x.vaga_id = v_r.vaga_id for update;
    continue when not found or t.ocorrencia_id <> v_r.ocorrencia_id or t.apagado_em is not null
      or not (privado.quem_publicou_a_vaga_saiu(v_r.vaga_id) and t.oculto_em <= privado.agora() - interval '15 days'
              or coalesce(privado.texto_avisado_em(v_r.vaga_id) <= privado.agora() - interval '7 days', false)
                 and privado.texto_escondido_vence_em(v_r.vaga_id) <= privado.agora());
    continue when privado.texto_escondido_preso(v_r.vaga_id);
    update privado.texto_da_vaga_ocultado x
       set responsavel_local = 'Texto não disponível', traje = null, observacoes = null, apagado_em = privado.agora()
     where x.vaga_id = v_r.vaga_id;
    v_total := v_total + 1;
  end loop;
  return v_total;
end $$;

-- A contestação vencida sem resposta e o aviso de 7 dias, pedido de novo até o envio se confirmar.
create function privado.avisar_texto_escondido()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_c     record;
begin
  for v_c in
    select distinct 'contestacao_vencida_' || left(replace(c.protocolo::text, '-', ''), 8) as codigo
      from privado.contestacao_do_texto_escondido c
     where c.respondida_em is null and c.ate <= v_agora
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;

  for v_c in
    select 'apagamento_em_7_dias_'
             || case when exists (select 1 from public.posicao p join public.turno tu on tu.posicao_id = p.id
                                   where p.vaga_id = t.vaga_id and p.estado <> 'cancelada'
                                     and p.fim_em > greatest(privado.texto_escondido_vence_em(t.vaga_id), v_agora + interval '7 days'))
                     then 'turno_' else '' end
             || left(replace(t.ocorrencia_id::text, '-', ''), 8) as codigo
      from privado.textos_escondidos_a_mao() t
     where privado.texto_avisado_em(t.vaga_id) is null and t.apagado_em is null
       and (privado.texto_escondido_vence_em(t.vaga_id) <= v_agora + interval '7 days'
            or privado.vaga_expirada(t.vaga_id, v_agora + interval '7 days' - interval '5 years'))
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;
  return v_total;
end $$;

-- A confirmação do envio vale para a vaga inteira e para o texto escondido.
create or replace function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{8}$' then
    return;
  end if;
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and left(replace(o.ocorrencia_id::text, '-', ''), 8) = right(p_codigo, 8);
  update privado.texto_da_vaga_ocultado t set aviso_de_apagamento_em = privado.agora()
   where privado.texto_avisado_em(t.vaga_id) is null and left(replace(t.ocorrencia_id::text, '-', ''), 8) = right(p_codigo, 8);
end $$;

-- A vaga do texto escondido a que um protocolo se refere: o da própria retirada ou o da denúncia sobre a vaga.
create function privado.texto_escondido_do_protocolo(p_oc uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select t.vaga_id from privado.textos_escondidos_a_mao() t where t.ocorrencia_id = p_oc
  union all
  select t.vaga_id
    from public.ocorrencia c
    join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
    join privado.textos_escondidos_a_mao() t on t.vaga_id = d.vaga_id
   where c.id = p_oc and c.tipo = 'denuncia' and d.escondido_id is null
   limit 1
$$;

create function privado.marcar_contestacao_do_texto(p_oc uuid, p_acao text, p_motivo text, p_op uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  t       privado.texto_da_vaga_ocultado%rowtype;
  v_vaga  public.vaga%rowtype;
  v_ate   timestamptz;
begin
  select * into v_vaga from public.vaga v where v.id = privado.texto_escondido_do_protocolo(p_oc) for no key update;
  -- Quem escondeu pode registrar a contestação; quem publicou, a casa e quem é parte na denúncia, não.
  perform privado.operacao_exigir_operador(p_op, v_vaga.publicado_por);
  if exists (select 1 from public.membro_estabelecimento m where m.usuario_id = p_op and m.estabelecimento_id = v_vaga.estabelecimento_id)
     or exists (select 1 from public.ocorrencia c
                 where c.tipo = 'denuncia' and privado.tem_relacao_com_a_denuncia(c.id, p_op)
                   and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = v_vaga.id)) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_acao is null or p_acao not in ('em_analise', 'respondida') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;
  if p_motivo is null or length(p_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select * into t from privado.texto_da_vaga_ocultado x where x.vaga_id = v_vaga.id for update;

  if p_acao = 'em_analise' then
    if t.apagado_em is not null then
      perform public.erro(409, 'conteudo_apagado');
    end if;
    v_ate := privado.agora() + interval '30 days';
    insert into privado.contestacao_do_texto_escondido (vaga_id, protocolo, ate) values (t.vaga_id, p_oc, v_ate)
    on conflict (vaga_id, protocolo) do update set ate = excluded.ate, respondida_em = null;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao', p_motivo);
  else
    update privado.contestacao_do_texto_escondido c set respondida_em = privado.agora()
     where c.vaga_id = t.vaga_id and c.protocolo = p_oc and c.respondida_em is null;
    if not found then
      perform public.erro(409, 'sem_contestacao_aberta');
    end if;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao_respondida', p_motivo);
  end if;

  return jsonb_strip_nulls(jsonb_build_object('ocorrencia_id', p_oc, 'vaga_id', t.vaga_id, 'acao', p_acao, 'em_analise_ate', v_ate,
           'apaga_a_partir_de', case when p_acao = 'respondida' and cardinality(privado.contestacoes_abertas_do_texto(t.vaga_id)) = 0
                                     then greatest(privado.texto_escondido_vence_em(t.vaga_id),
                                                   coalesce(privado.texto_avisado_em(t.vaga_id), privado.agora()) + interval '7 days') end));
end $$;

revoke all on function privado.textos_escondidos_a_mao(), privado.texto_escondido_vence_em(uuid), privado.texto_avisado_em(uuid), privado.texto_escondido_preso(uuid),
  privado.contestacoes_abertas_do_texto(uuid), privado.texto_escondido_segura_o_expurgo(uuid),
  privado.quem_publicou_a_vaga_saiu(uuid), privado.apagar_texto_escondido_vencido(), privado.avisar_texto_escondido(),
  privado.texto_escondido_do_protocolo(uuid), privado.marcar_contestacao_do_texto(uuid, text, text, uuid),
  privado.retirada_com_vaga_contestada(uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.contestacao_pendente(e.id)',
     'select privado.contestacao_pendente(e.id) or privado.retirada_com_vaga_contestada(e.id)'),
    -- A cópia do que não voltou guarda as vagas dela, que podem já não estar no registro.
    ('privado.nao_voltou_segurado(uuid)',
     $a$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0$a$,
     $b$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0
                            or cardinality(privado.contestacoes_abertas_do_texto((x ->> 'id')::uuid)
                                           || privado.contestacoes_abertas_da_vaga((x ->> 'id')::uuid)) > 0$b$),
    ('privado.vaga_escondida_presa(uuid)',
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga)) > 0',
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga) || privado.contestacoes_abertas_do_texto(p_vaga)) > 0'),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
     $a$     or exists (select 1 from public.ocorrencia c where c.id = p_oc and c.tipo = 'denuncia')
        and privado.tem_relacao_com_a_denuncia(p_oc, p_op) then$a$,
     $b$     or exists (select 1 from public.ocorrencia c
                 where c.tipo = 'denuncia' and privado.tem_relacao_com_a_denuncia(c.id, p_op)
                   and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = v_vaga.id)) then$b$),
    ('privado.vigiar_contestacoes()',
     'v_total := v_total + privado.avisar_vaga_escondida();',
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  v_total := v_total + privado.avisar_texto_escondido();$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- O texto escondido à mão também.
  if privado.texto_escondido_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_do_texto(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     $a$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;$a$,
     $b$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;
    if exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = v_vaga_id and t.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id);',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id) and not privado.texto_escondido_segura_o_expurgo(v.id);'),
    ('privado.executar_retencao_diaria()',
     $a$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$a$,
     $b$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],
    ['texto_escondido_vencido',          'privado.apagar_texto_escondido_vencido()'],$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'texto_escondido_vence: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
