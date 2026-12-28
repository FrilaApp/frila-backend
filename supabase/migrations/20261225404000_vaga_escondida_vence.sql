-- 20261225404000_vaga_escondida_vence.sql
--
-- Prazo da vaga inteira escondida pela equipe: 6 meses, contados do que vier por último, esconder ou a decisão da denúncia que
-- confirmou a violação. Sem essa decisão, nunca antes do fim do último turno. O endereço e o ponto seguem com o turno (5 anos),
-- salvo quando o problema está neles. Só se apaga 7 dias depois de o alerta ter saído para a equipe. Contestação, denúncia,
-- apuração, pedido de autoridade e outra retirada do mesmo texto seguram, em qualquer rotina que apague.
--
-- Publique a função enviar-email junto: é ela que confirma o envio do alerta. Volta: supabase/operacao/voltar-vaga-escondida-vence.sql.

alter table privado.vaga_ocultada
  add column aviso_de_apagamento_em timestamptz,
  add column apagado_em             timestamptz,
  add column endereco_apagado_em    timestamptz,
  add column endereco_no_problema   boolean not null default false;

comment on column privado.vaga_ocultada.aviso_de_apagamento_em is
  'Quando o alerta de 7 dias saiu para a equipe. Nulo: ainda não saiu, e a rotina o pede de novo.';
comment on column privado.vaga_ocultada.apagado_em is
  'Quando quem recebe, traje e observações saíram. Depois disso a vaga não se reexibe.';

-- Uma marca por protocolo: responder a uma contestação não solta as outras.
create table privado.contestacao_da_vaga_escondida (
  vaga_id       uuid not null references privado.vaga_ocultada (vaga_id) on delete cascade,
  protocolo     uuid not null references public.ocorrencia (id) on delete cascade,
  ate           timestamptz not null,
  respondida_em timestamptz,
  primary key (vaga_id, protocolo)
);
alter table privado.contestacao_da_vaga_escondida enable row level security;
revoke all on table privado.contestacao_da_vaga_escondida from public, anon, authenticated;
grant  all on table privado.contestacao_da_vaga_escondida to service_role;

-- A decisão que confirmou a violação no texto desta vaga, na primeira análise ou na reanálise da contestação. Denúncia
-- recusada, encerrada sem decisão ou sobre outra coisa não conta.
create function privado.vaga_confirmada_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select max(e.decidido_em)
    from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where e.conteudo = 'texto_vaga' and e.decisao = 'retirar' and (e.devolvido_em is null or e.reanalise_em is not null)
     and (d.vaga_id = p_vaga or e.referencia = p_vaga)
$$;

create function privado.vaga_escondida_vence_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case
           when c.em is not null then greatest(o.oculta_em, c.em) + interval '6 months'
           else greatest(o.oculta_em + interval '6 months',
                         (select max(p.fim_em) from public.posicao p where p.vaga_id = o.vaga_id and p.estado <> 'cancelada'))
         end
    from privado.vaga_ocultada o cross join lateral (select privado.vaga_confirmada_em(o.vaga_id) as em) c
   where o.vaga_id = p_vaga
$$;

-- O aviso que vale saiu depois da decisão que confirmou: ela muda o prazo, e o aviso anterior não é deste.
create function privado.vaga_avisada_em(p_vaga uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select o.aviso_de_apagamento_em from privado.vaga_ocultada o
   where o.vaga_id = p_vaga
     and o.aviso_de_apagamento_em >= coalesce(privado.vaga_confirmada_em(p_vaga), o.aviso_de_apagamento_em)
$$;

create function privado.contestacoes_abertas_da_vaga(p_vaga uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(c.protocolo order by c.protocolo), '{}')
    from privado.contestacao_da_vaga_escondida c where c.vaga_id = p_vaga and c.respondida_em is null
$$;

-- Trava os pedidos de autoridade antes de olhar: o que está entrando é visto, e o que vier depois espera esta transação.
create function privado.vaga_escondida_presa(p_vaga uuid)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
begin
  if not exists (select 1 from privado.vaga_ocultada o where o.vaga_id = p_vaga) then
    return false;
  end if;
  lock table privado.ordem_de_autoridade in share mode;
  return cardinality(privado.contestacoes_abertas_da_vaga(p_vaga)) > 0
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

-- O expurgo de 5 anos apaga a retirada junto: enquanto ela guarda o texto, vale o que segura e o aviso de 7 dias.
create function privado.vaga_escondida_segura_o_expurgo(p_vaga uuid)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
declare
  o privado.vaga_ocultada%rowtype;
begin
  select * into o from privado.vaga_ocultada x where x.vaga_id = p_vaga;
  if not found then
    return false;
  end if;
  return privado.vaga_escondida_presa(p_vaga)
      or o.apagado_em is null and not coalesce(privado.vaga_avisada_em(p_vaga) <= privado.agora() - interval '7 days', false);
end $$;

create function privado.apagar_vaga_escondida_vencida()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  c_marcas constant text[] := array['Expurgado (LGPD)', '[removido por exclusão de conta]'];
  v_r        record;
  o          privado.vaga_ocultada%rowtype;
  v_endereco boolean;
  v_total    integer := 0;
begin
  for v_r in
    select x.vaga_id, x.ocorrencia_id from privado.vaga_ocultada x
     where (x.apagado_em is null or x.endereco_apagado_em is null)
       and privado.vaga_avisada_em(x.vaga_id) <= privado.agora() - interval '7 days'
       and privado.vaga_escondida_vence_em(x.vaga_id) <= privado.agora()
     order by x.vaga_id
  loop
    -- A vaga antes da retirada, na ordem da reexibição. Travadas as duas, confere-se de novo: é a mesma retirada, vencida e
    -- avisada há 7 dias, e nada a segura.
    perform 1 from public.vaga v where v.id = v_r.vaga_id for no key update skip locked;
    continue when not found;
    select * into o from privado.vaga_ocultada x where x.vaga_id = v_r.vaga_id for update;
    continue when not found or o.ocorrencia_id <> v_r.ocorrencia_id
      or not coalesce(privado.vaga_avisada_em(v_r.vaga_id) <= privado.agora() - interval '7 days', false)
      or privado.vaga_escondida_vence_em(v_r.vaga_id) > privado.agora();
    continue when privado.vaga_escondida_presa(v_r.vaga_id);

    v_endereco := o.endereco_apagado_em is null
      and (o.endereco_no_problema or not privado.fica_pelo_turno(v_r.vaga_id, true))
      and not privado.dado_segurado_por_outro(v_r.vaga_id, '00000000-0000-0000-0000-000000000000', false);
    continue when o.apagado_em is not null and not v_endereco;

    update public.vaga v
       set responsavel_local = case when o.apagado_em is null and not v.responsavel_local = any (c_marcas)
                                    then 'Texto não disponível' else v.responsavel_local end,
           traje             = case when o.apagado_em is null then null else v.traje end,
           observacoes       = case when o.apagado_em is null then null else v.observacoes end,
           local             = case when v_endereco and not v.local = any (c_marcas) then 'Texto não disponível' else v.local end,
           ponto             = case when v_endereco then privado.ponto_expurgado() else v.ponto end
     where v.id = v_r.vaga_id;

    update privado.vaga_ocultada x
       set apagado_em          = coalesce(x.apagado_em, privado.agora()),
           endereco_apagado_em = case when v_endereco then privado.agora() else x.endereco_apagado_em end
     where x.vaga_id = v_r.vaga_id;
    v_total := v_total + 1;
  end loop;
  return v_total;
end $$;

-- A contestação vencida sem resposta e o aviso de 7 dias. O aviso é pedido de novo, um por dia, até a função de e-mail
-- confirmar que saiu; os 7 dias contam da confirmação.
create function privado.avisar_vaga_escondida()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_c     record;
begin
  for v_c in
    select distinct 'contestacao_vencida_' || left(replace(c.protocolo::text, '-', ''), 8) as codigo
      from privado.contestacao_da_vaga_escondida c
     where c.respondida_em is null and c.ate <= v_agora
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;

  for v_c in
    -- Com turno que termina depois do apagamento, o código diz: a equipe avisa antes quem tem o turno.
    select 'apagamento_em_7_dias_'
             || case when exists (select 1 from public.posicao p join public.turno t on t.posicao_id = p.id
                                   where p.vaga_id = o.vaga_id and p.estado <> 'cancelada'
                                     and p.fim_em > greatest(privado.vaga_escondida_vence_em(o.vaga_id), v_agora + interval '7 days'))
                     then 'turno_' else '' end
             || left(replace(o.ocorrencia_id::text, '-', ''), 8) as codigo
      from privado.vaga_ocultada o
     where privado.vaga_avisada_em(o.vaga_id) is null and o.apagado_em is null
       and (privado.vaga_escondida_vence_em(o.vaga_id) <= v_agora + interval '7 days'
            -- Ou o expurgo de 5 anos está para alcançá-la, e ele também espera o aviso.
            or privado.vaga_expirada(o.vaga_id, v_agora + interval '7 days' - interval '5 years'))
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;
  return v_total;
end $$;

-- A função de e-mail chama depois de o alerta sair. O começo do protocolo é o que o código do alerta traz.
create function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language sql security definer set search_path to '' as $$
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and p_codigo ~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{8}$'
     and left(replace(o.ocorrencia_id::text, '-', ''), 8) = right(p_codigo, 8)
$$;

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
    insert into privado.contestacao_da_vaga_escondida (vaga_id, protocolo, ate) values (o.vaga_id, p_oc, v_ate)
    on conflict (vaga_id, protocolo) do update set ate = excluded.ate, respondida_em = null;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao', p_motivo);
  else
    update privado.contestacao_da_vaga_escondida c set respondida_em = privado.agora()
     where c.vaga_id = o.vaga_id and c.protocolo = p_oc and c.respondida_em is null;
    if not found then
      perform public.erro(409, 'sem_contestacao_aberta');
    end if;
    perform privado.equipe_registrar(p_oc, p_op, 'contestacao_respondida', p_motivo);
  end if;

  return jsonb_strip_nulls(jsonb_build_object('ocorrencia_id', p_oc, 'vaga_id', o.vaga_id, 'acao', p_acao, 'em_analise_ate', v_ate,
           'apaga_a_partir_de', case when p_acao = 'respondida' and cardinality(privado.contestacoes_abertas_da_vaga(o.vaga_id)) = 0
                                     then greatest(privado.vaga_escondida_vence_em(o.vaga_id),
                                                   coalesce(privado.vaga_avisada_em(o.vaga_id), privado.agora()) + interval '7 days') end));
end $$;

-- O problema está no endereço: ele e o ponto saem com os textos, mesmo com turno. A marca se desfaz pelo mesmo comando.
create function privado.operacao_marcar_endereco_da_vaga(vaga_id uuid, motivo text, operador_id uuid, no_problema boolean default true)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := vaga_id;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_sim    boolean := coalesce(no_problema, true);
  v_vaga   public.vaga%rowtype;
  v_o      privado.vaga_ocultada%rowtype;
  v_oc     uuid;
begin
  select * into v_vaga from public.vaga v where v.id = v_id for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'vaga_id');
  end if;
  perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);
  if exists (select 1 from public.membro_estabelecimento m where m.usuario_id = v_op and m.estabelecimento_id = v_vaga.estabelecimento_id)
     or exists (select 1 from privado.denuncia_detalhe d join public.ocorrencia c on c.id = d.ocorrencia_id and c.tipo = 'denuncia'
                 where d.vaga_id = v_id and privado.tem_relacao_com_a_denuncia(c.id, v_op)) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select * into v_o from privado.vaga_ocultada x where x.vaga_id = v_id for update;
  if not found then
    perform public.erro(422, 'campo_invalido', 'vaga_nao_ocultada');
  end if;
  if v_o.endereco_apagado_em is not null then
    perform public.erro(409, 'conteudo_apagado');
  end if;
  update privado.vaga_ocultada x set endereco_no_problema = v_sim where x.vaga_id = v_id;
  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_vaga.publicado_por, v_vaga.estabelecimento_id, v_op,
          case when v_sim then 'Moderação Endereço no problema: ' else 'Moderação Endereço fora do problema: ' end || v_motivo,
          privado.agora(), privado.agora(), 'Endereço conferido pela Equipe Frila na vaga escondida.')
  returning id into v_oc;
  return jsonb_build_object('vaga_id', v_id, 'endereco_no_problema', v_sim, 'ocorrencia_id', v_oc);
end $$;

revoke all on function privado.vaga_confirmada_em(uuid), privado.vaga_avisada_em(uuid), privado.vaga_escondida_vence_em(uuid), privado.contestacoes_abertas_da_vaga(uuid),
  privado.vaga_escondida_presa(uuid), privado.vaga_escondida_segura_o_expurgo(uuid), privado.apagar_vaga_escondida_vencida(),
  privado.avisar_vaga_escondida(), privado.confirmar_aviso_de_apagamento(text), privado.vaga_escondida_do_protocolo(uuid),
  privado.marcar_contestacao_da_vaga(uuid, text, text, uuid), privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid, boolean)
  from public, anon, authenticated;
grant execute on function privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid, boolean) to service_role;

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
    -- O expurgo de 5 anos respeita o mesmo que segura e o mesmo aviso.
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     'and privado.vaga_expirada(v.id, v_limite_data);',
     'and privado.vaga_expirada(v.id, v_limite_data) and not privado.vaga_escondida_segura_o_expurgo(v.id);'),
    -- Contestação em análise conta como apuração: o texto que a exclusão da conta tira na hora vai para a guarda, e fica.
    ('privado.guardar_peca(text,uuid,uuid,jsonb,timestamp with time zone)', 1,
     'privado.casos_que_prendem(p_origem, p_id);',
     $b$privado.casos_que_prendem(p_origem, p_id)
    || case when p_origem = 'vaga' then privado.contestacoes_abertas_da_vaga(p_id) else '{}'::uuid[] end;$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     'and cardinality(privado.casos_que_prendem(g.origem, g.origem_id)) = 0',
     $b$and cardinality(privado.casos_que_prendem(g.origem, g.origem_id)) = 0
     and not (g.origem = 'vaga' and cardinality(privado.contestacoes_abertas_da_vaga(g.origem_id)) > 0)$b$),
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
