-- A contestação em análise segura o apagamento do conteúdo retirado.
--   * A equipe marca "há contestação em análise" (foto, texto e endereço), com motivo, por 30 dias, renovável.
--   * Vencida, não apaga sozinha: avisa a equipe todo dia, até renovar ou marcar "respondida".
--   * Respondida e mantida a retirada, vale o prazo de sempre.
--   * Sete dias antes de todo apagamento, um aviso pergunta se há contestação sem resposta no e-mail. Sem o aviso há 7 dias, não
--     se apaga: o que já venceu recebe o aviso antes de sair.
--   * Depois de apagado, não se marca mais.
--   * Caso de criança ou adolescente segue a regra dele: não se marca, e o conteúdo validado não é segurado por aqui.
--
-- Volta: supabase/operacao/voltar-contestacao-segura-o-apagamento.sql.

select set_config('lock_timeout', '2s', true);

create table privado.contestacao_da_retirada (
  escondido_id   uuid primary key references privado.conteudo_escondido (id) on delete cascade,
  ate            timestamptz not null,
  motivo         text not null,
  marcada_por    uuid not null,
  marcada_em     timestamptz not null,
  respondida_em  timestamptz,
  respondida_por uuid,
  historico      jsonb not null default '[]'
);
alter table privado.contestacao_da_retirada enable row level security;
revoke all on privado.contestacao_da_retirada from public, anon, authenticated;
comment on table privado.contestacao_da_retirada is
  'Contestação de uma retirada que a equipe está analisando. Sem resposta marcada, segura o apagamento, mesmo vencida.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro
  add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida')) not valid;
alter table privado.equipe_registro validate constraint equipe_registro_acao;

alter table privado.conteudo_escondido
  add column if not exists aviso_de_apagamento_em timestamptz,
  add column if not exists apagado_em             timestamptz;

create function privado.apagamento_avisado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e
                  where e.id = p_escondido and e.aviso_de_apagamento_em <= privado.agora() - interval '7 days')
$$;

-- O que vale é o original ainda existir, e não a marca apagado_em: ela não está no que saiu antes dela e é gravada também
-- quando sai só uma parte.
create function privado.conteudo_ja_apagado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not privado.original_existe(p_escondido)
     and not exists (select 1 from privado.conteudo_escondido e
                      cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos', '[]')
                                                              || coalesce(e.original -> 'eventos_retidos', '[]')) x
                     where e.id = p_escondido and x ? 'nome')
$$;

create function privado.contestacao_pendente(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.contestacao_da_retirada c where c.escondido_id = p_escondido and c.respondida_em is null)
     and not privado.conteudo_validado(p_escondido)
$$;

create function privado.operacao_marcar_contestacao(ocorrencia_id uuid, acao text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_acao   text := btrim(acao);
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      privado.conteudo_escondido%rowtype;
  v_ate    timestamptz;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_acao is null or v_acao not in ('em_analise', 'respondida') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select e.* into v_e
    from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = v_id for no key update of e;
  if not found or v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then
    perform public.erro(409, 'sem_retirada_para_contestar');
  end if;

  if v_acao = 'em_analise' then
    if privado.conteudo_ja_apagado(v_e.id) then
      perform public.erro(409, 'conteudo_apagado');
    end if;
    if privado.conteudo_separado(v_e.id)
       or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                   where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
      perform public.erro(409, 'caso_separado');
    end if;
    v_ate := privado.agora() + interval '30 days';
    insert into privado.contestacao_da_retirada as c (escondido_id, ate, motivo, marcada_por, marcada_em)
    values (v_e.id, v_ate, v_motivo, v_op, privado.agora())
    on conflict (escondido_id) do update
      set ate = excluded.ate, motivo = excluded.motivo, marcada_por = excluded.marcada_por, marcada_em = excluded.marcada_em,
          respondida_em = null, respondida_por = null,
          historico = c.historico || jsonb_build_object('ate', c.ate, 'motivo', c.motivo, 'por', c.marcada_por, 'em', c.marcada_em,
                                                        'respondida_em', c.respondida_em);
    perform privado.equipe_registrar(v_id, v_op, 'contestacao', v_motivo);
  else
    update privado.contestacao_da_retirada c set respondida_em = privado.agora(), respondida_por = v_op
     where c.escondido_id = v_e.id and c.respondida_em is null;
    if not found then
      perform public.erro(409, 'sem_contestacao_aberta');
    end if;
    perform privado.equipe_registrar(v_id, v_op, 'contestacao_respondida', v_motivo);
  end if;

  return jsonb_strip_nulls(jsonb_build_object('ocorrencia_id', v_id, 'acao', v_acao, 'em_analise_ate', v_ate,
           'apaga_a_partir_de', case when v_acao = 'respondida' and privado.retirada_urgente(v_e.id)
                                     then greatest(v_e.decidido_em + interval '6 months', privado.agora(),
                                                  coalesce(v_e.aviso_de_apagamento_em, privado.agora()) + interval '7 days') end));
end $$;

-- A contestação vencida avisa todo dia; o apagamento que chega avisa uma vez, 7 dias antes.
create function privado.vigiar_contestacoes()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_total  integer := 0;
  v_c      record;
begin
  for v_c in
    select 'contestacao_vencida_' || left(replace(coalesce(p.id, c.escondido_id)::text, '-', ''), 8) as codigo
      from privado.contestacao_da_retirada c
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = c.escondido_id order by o.criada_em, o.id limit 1) p on true
     where c.respondida_em is null and c.ate <= v_agora
  loop
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em > v_agora - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;

  -- Sem limite para trás: o que já venceu sem aviso é avisado agora, e só sai 7 dias depois.
  for v_c in
    select e.id, 'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo
      from privado.conteudo_escondido e
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = e.id order by o.criada_em, o.id limit 1) p on true
     where e.decisao = 'retirar' and e.devolvido_em is null and e.aviso_de_apagamento_em is null and e.apagado_em is null
       and e.decidido_em <= v_agora - interval '6 months' + interval '7 days'
       and privado.retirada_urgente(e.id)
     for no key update of e skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;
end $$;

revoke execute on function privado.contestacao_pendente(uuid), privado.operacao_marcar_contestacao(uuid, text, text, uuid),
  privado.vigiar_contestacoes(), privado.apagamento_avisado(uuid),
  privado.conteudo_ja_apagado(uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.pendencia_no_registro(e.id)',
     E'select privado.contestacao_pendente(e.id)\n      or privado.pendencia_no_registro(e.id)'),
    -- A foto segue presa enquanto a contestação estiver aberta, mesmo passado o prazo.
    ('privado.foto_guardada_por_decisao(uuid)',
     $a$e.decidido_em > privado.agora() - interval '6 months'$a$,
     $b$(e.decidido_em > privado.agora() - interval '6 months' or privado.contestacao_pendente(e.id)
            or not privado.apagamento_avisado(e.id))$b$),
    -- Sem o aviso há 7 dias, não se apaga. O conteúdo validado segue a regra própria.
    ('privado.apagar_conteudo_retirado_vencido()',
     'or privado.retirada_ainda_presa(e.id);',
     E'or privado.retirada_ainda_presa(e.id)\n      or not (privado.conteudo_validado(e.id) or privado.apagamento_avisado(e.id));'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'perform privado.pedir_expurgo_da_foto(e.referencia);',
     E'perform privado.pedir_expurgo_da_foto(e.referencia);\n        update privado.conteudo_escondido c set apagado_em = coalesce(c.apagado_em, privado.agora()) where c.id = e.id;'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'if found or v_linhas > 0 then',
     E'if found or v_linhas > 0 then\n      update privado.conteudo_escondido c set apagado_em = coalesce(c.apagado_em, privado.agora()) where c.id = e.id;'),
    ('privado.retirada_vencida(uuid)',
     'and not privado.retirada_ainda_presa(e.id))',
     E'and not privado.retirada_ainda_presa(e.id)\n       and (privado.conteudo_validado(e.id) or privado.apagamento_avisado(e.id)))'),
    ('privado.verificar_saude()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes()')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
