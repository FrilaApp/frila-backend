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

-- A vaga de quem saiu que ainda tem texto ou endereço a limpar: fora de uso, e o endereço só se não houve turno verificado.
create function privado.vaga_com_texto_a_limpar(g public.vaga, p_marcas text[])
returns boolean language sql stable security definer set search_path to '' as $$
  select not (g.estado = 'publicada' and g.inicio_em > privado.agora()
              or exists (select 1 from public.posicao po join public.turno tu on tu.posicao_id = po.id
                          where po.vaga_id = g.id and po.estado <> 'cancelada' and tu.checkout_em is null
                            and po.fim_em + interval '7 days' >= privado.agora()))
     and (not g.responsavel_local = any (p_marcas) or g.traje is not null or g.observacoes is not null
          or not g.local = any (p_marcas)
             and not exists (select 1 from public.posicao po join public.turno tu on tu.posicao_id = po.id
                              where po.vaga_id = g.id and tu.verificacao = 'verificado'
                                and not privado.turno_cancelado_antes_do_inicio(po.id)))
$$;

-- A trava de quem apaga texto de vaga e de quem marca o que o segura, na ordem única de travas, por transação: primeiro as
-- ordens de autoridade, depois as vagas alcançadas, com as republicadas a partir delas, em ordem de id, depois o resto. Quem apaga trava e só então relê guarda,
-- prazo e aviso. Devolve, das vagas pedidas, as que ficaram travadas por inteiro.
--   p_para_apagar: a vaga fica contra qualquer gravação que aponte para ela, e as ordens contra quem está marcando uma.
--   p_esperar: sem ele, a vaga presa fica para a próxima vez. Com ele, espera em ordem de id e depois vê o que ficou preso por
--   quem está criando algo na vaga. Só espera quem ainda não tem vaga presa na transação: a exclusão da conta e a limpeza das
--   contas, que é o primeiro passo da rotina diária a travar vaga. Os passos seguintes nunca esperam.
create function privado.travar_alcance(p_vagas uuid[], p_para_apagar boolean, p_esperar boolean)
returns uuid[] language plpgsql volatile security definer set search_path to '' as $$
declare
  v_todas    uuid[] := privado.vagas_derivadas(coalesce(p_vagas, '{}'));
  v_travadas uuid[];
  v_livres   uuid[] := coalesce(p_vagas, '{}');
begin
  -- Antes da primeira vaga presa. Sem vaga a tratar, as ordens não se travam.
  if p_para_apagar and cardinality(v_todas) > 0 then
    lock table privado.ordem_de_autoridade in share mode;
  end if;
  if not p_para_apagar then
    perform 1 from public.vaga g where g.id = any (v_todas) order by g.id for no key update;
  else
    if p_esperar then
      perform 1 from public.vaga g where g.id = any (v_todas) order by g.id for no key update;
    end if;
    v_travadas := array(select g.id from public.vaga g where g.id = any (v_todas) order by g.id for update skip locked);
    v_livres := array(select x from unnest(p_vagas) x
                       where not exists (select 1 from unnest(privado.vagas_derivadas(array[x])) d (id)
                                           join public.vaga g on g.id = d.id
                                          where g.id <> all (v_travadas)));
  end if;
  return v_livres;
end $$;

-- A mesma trava para o que uma retirada alcança: o texto, o endereço e a cópia do que não voltou. Falso: algo está preso.
create function privado.travar_alcance_da_retirada(p_escondido uuid, p_para_apagar boolean)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
declare
  v_vagas uuid[] := array(
    select privado.vagas_do_registro(p_escondido)
    union select privado.vagas_do_texto(p_escondido)
    union select (x ->> 'id')::uuid from privado.conteudo_escondido e
           cross join lateral jsonb_array_elements(coalesce(e.nao_voltou -> 'vagas', '[]')) x
           where e.id = p_escondido);
begin
  return cardinality(privado.travar_alcance(v_vagas, p_para_apagar, not p_para_apagar)) = cardinality(v_vagas);
end $$;

-- As vagas de que uma ordem de autoridade trata.
create function privado.vagas_do_alvo(p_alvo text, p_id uuid)
returns uuid[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(g.id), '{}') from public.vaga g
   where case p_alvo
           when 'vaga' then g.id = p_id
           when 'estabelecimento' then g.estabelecimento_id = p_id
           when 'conta' then g.publicado_por = p_id
           when 'chamada' then g.id = (select c.vaga_id from public.chamada c where c.id = p_id)
           when 'ocorrencia' then g.id = (select p.vaga_id from public.ocorrencia o
                                          join public.posicao p on p.id = coalesce(o.posicao_id, (select tu.posicao_id from public.turno tu where tu.id = o.turno_id))
                                         where o.id = p_id)
         end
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

-- Quem chama já travou as ordens (travar_alcance).
create function privado.texto_escondido_preso(p_vaga uuid)
returns boolean language plpgsql volatile security definer set search_path to '' as $$
begin
  if not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = p_vaga) then
    return false;
  end if;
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
      or t.apagado_em is null and not coalesce(privado.texto_avisado_em(p_vaga) <= privado.agora() - interval '7 days'
                                              and privado.texto_escondido_vence_em(p_vaga) <= privado.agora(), false);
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
    continue when cardinality(privado.travar_alcance(array[v_r.vaga_id], true, false)) = 0;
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
             || replace(t.ocorrencia_id::text, '-', '') as codigo
      from privado.textos_escondidos_a_mao() t
     where privado.texto_avisado_em(t.vaga_id) is null and t.apagado_em is null
       and privado.texto_escondido_vence_em(t.vaga_id) <= v_agora + interval '7 days'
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
  if p_codigo !~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{32}$' then
    return;
  end if;
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and replace(o.ocorrencia_id::text, '-', '') = right(p_codigo, 32);
  update privado.texto_da_vaga_ocultado t set aviso_de_apagamento_em = privado.agora()
   where privado.texto_avisado_em(t.vaga_id) is null and replace(t.ocorrencia_id::text, '-', '') = right(p_codigo, 32);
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
  perform privado.travar_alcance(array[privado.texto_escondido_do_protocolo(p_oc)], false, true);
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
  privado.retirada_com_vaga_contestada(uuid),
  privado.vaga_com_texto_a_limpar(public.vaga, text[]), privado.travar_alcance(uuid[], boolean, boolean),
  privado.travar_alcance_da_retirada(uuid, boolean), privado.vagas_do_alvo(text, uuid)
  from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)', 1,
     'select privado.contestacao_pendente(e.id)',
     'select privado.contestacao_pendente(e.id) or privado.retirada_com_vaga_contestada(e.id)'),
    -- A cópia do que não voltou guarda as vagas dela, que podem já não estar no registro.
    ('privado.nao_voltou_segurado(uuid)', 1,
     $a$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0$a$,
     $b$where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0
                            or cardinality(privado.contestacoes_abertas_do_texto((x ->> 'id')::uuid)
                                           || privado.contestacoes_abertas_da_vaga((x ->> 'id')::uuid)) > 0$b$),
    ('privado.vaga_escondida_presa(uuid)', 1,
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga)) > 0',
     'cardinality(privado.contestacoes_abertas_da_vaga(p_vaga) || privado.contestacoes_abertas_do_texto(p_vaga)) > 0'),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)', 1,
     $a$     or exists (select 1 from public.ocorrencia c where c.id = p_oc and c.tipo = 'denuncia')
        and privado.tem_relacao_com_a_denuncia(p_oc, p_op) then$a$,
     $b$     or exists (select 1 from public.ocorrencia c
                 where c.tipo = 'denuncia' and privado.tem_relacao_com_a_denuncia(c.id, p_op)
                   and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = v_vaga.id)) then$b$),
    ('privado.vigiar_contestacoes()', 1,
     'v_total := v_total + privado.avisar_vaga_escondida();',
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  v_total := v_total + privado.avisar_texto_escondido();$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- O texto escondido à mão também.
  if privado.texto_escondido_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_do_texto(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)', 1,
     $a$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;$a$,
     $b$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;
    if exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = v_vaga_id and t.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     'and not privado.vaga_escondida_segura_o_expurgo(v.id);',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id) and not privado.texto_escondido_segura_o_expurgo(v.id);'),
    ('privado.executar_retencao_diaria()', 1,
     $a$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$a$,
     $b$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],
    ['texto_escondido_vencido',          'privado.apagar_texto_escondido_vencido()'],$b$),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     $a$continue when privado.retirada_ainda_presa(e.id)$a$,
     $b$continue when not privado.travar_alcance_da_retirada(e.id, true);
    continue when privado.retirada_ainda_presa(e.id)$b$),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     $a$v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;$a$,
     $b$continue when not privado.travar_alcance_da_retirada(e.id, true);
    v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;$b$),
    ('privado.apagar_vaga_escondida_vencida()', 1,
     $a$perform 1 from public.vaga v where v.id = v_r.vaga_id for no key update skip locked;
    continue when not found;$a$,
     $b$continue when cardinality(privado.travar_alcance(array[v_r.vaga_id], true, false)) = 0;$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     $a$select coalesce(array_agg(v.id), '{}')
    into v_vagas$a$,
     $b$p_vagas := privado.travar_alcance(array(select v.id from public.vaga v
                                             where v.id = any(p_vagas) and privado.vaga_expirada(v.id, v_limite_data)), true, false);

  select coalesce(array_agg(v.id), '{}')
    into v_vagas$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 1,
     $a$v_total     integer := 0;$a$,
     $b$v_total     integer := 0;
  v_livres    uuid[];$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 1,
     $a$for v_candidato in$a$,
     $b$v_livres := privado.travar_alcance(array(
    select g.id from public.vaga g join public.usuario u on u.id = g.publicado_por
     where u.estado = 'anonimizada' and u.anonimizado_em <= privado.agora() - (p_dias || ' days')::interval
       and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]'])), true, true);

  for v_candidato in$b$),
    ('privado.limpar_contas_anonimizadas(integer)', 2,
     $a$where g.publicado_por = v_candidato.id
       and not privado.vaga_escondida_presa(g.id)$a$,
     $b$where g.publicado_por = v_candidato.id and g.id = any (v_livres)
       and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$v_total integer;$a$,
     $b$v_total integer;
  v_livres uuid[];$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$with casa as ($a$,
     $b$v_livres := privado.travar_alcance(array(
    select g.id from public.vaga g join public.estabelecimento e on e.id = g.estabelecimento_id
     where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
       and (to_jsonb(e) ->> 'sem_membros_em')::timestamptz <= v_agora - make_interval(days => p_dias)
       and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]', 'Expurgado (LGPD)'])), true, false);

  with casa as ($b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     $a$where not s.em_uso and not privado.vaga_escondida_presa(g.id)$a$,
     $b$where not s.em_uso and g.id = any (v_livres) and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     $a$v_total integer;$a$,
     $b$v_total integer;
  v_livres uuid[];$b$),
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
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     $a$if v_acao = 'em_analise' then$a$,
     $b$perform privado.travar_alcance_da_retirada(v_e.id, false);

  if v_acao = 'em_analise' then$b$),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)', 1,
     $a$select * into v_vaga from public.vaga v where v.id = privado.vaga_escondida_do_protocolo(p_oc) for no key update;$a$,
     $b$perform privado.travar_alcance(array[privado.vaga_escondida_do_protocolo(p_oc)], false, true);
  select * into v_vaga from public.vaga v where v.id = privado.vaga_escondida_do_protocolo(p_oc) for no key update;$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])', 1,
     $a$insert into privado.ordem_de_autoridade ($a$,
     $b$lock table only privado.ordem_de_autoridade in row exclusive mode;
  perform privado.travar_alcance(privado.vagas_do_alvo(p_alvo, p_alvo_id), false, true);
  insert into privado.ordem_de_autoridade ($b$),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)', 1,
     $a$update privado.ordem_de_autoridade
     set judicial = true$a$,
     $b$lock table only privado.ordem_de_autoridade in row exclusive mode;
  perform privado.travar_alcance(privado.vagas_do_alvo(m.alvo, m.alvo_id), false, true)
     from privado.ordem_de_autoridade m where m.id = p_ordem;
  update privado.ordem_de_autoridade
     set judicial = true$b$),
    ('privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid,boolean)', 1,
     $a$select * into v_vaga from public.vaga v where v.id = v_id for no key update;$a$,
     $b$perform privado.travar_alcance(array[v_id], false, true);
  select * into v_vaga from public.vaga v where v.id = v_id for no key update;$b$)
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> r.vezes * length(r.antes) then
      raise exception 'texto_escondido_vence: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
