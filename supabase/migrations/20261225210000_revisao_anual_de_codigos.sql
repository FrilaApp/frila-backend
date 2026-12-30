-- Uma pessoa da equipe revê, uma vez por ano, os códigos que impedem o reenvio de foto e de texto: mantém ou apaga, por lote.
--
--   * O lote é o tipo (foto ou texto) e o mês em que os códigos foram criados, no horário de Brasília. Ninguém julga código por código.
--   * A lista mostra os lotes com código há 11 meses sem revisão: tipo, mês, quantos, última revisão e quantos têm caso guardado.
--     Não mostra conta, conteúdo, situação nem categoria.
--   * Manter é o padrão, e não há prazo máximo: nada sai sozinho.
--   * O motivo é obrigatório e de lista fechada, sem campo livre.
--   * Código com caso guardado fica, com qualquer um dos dois comandos, e é registrado como tal: apagar não o toca.
--   * Do ato fica quem, quando, o lote, o que fez, o motivo e quantos, sem o código nem o número dele, por 5 anos.
--   * O aviso é diário a partir de 11 meses. Passados 12, diz que a revisão está atrasada.
--   * A revisão pedida por e-mail (`revisar-texto` com `liberar`) não apaga nada se algum código que casa é de caso separado.
--
-- Volta: supabase/operacao/voltar-revisao-anual-de-codigos.sql, antes das voltas do reenvio.

select set_config('lock_timeout', '2s', true);

-- ── 1. O registro ─────────────────────────────────────────────────────────────

create table privado.revisao_de_codigo (
  id         bigint generated always as identity primary key,
  tipo       text not null constraint revisao_de_codigo_tipo check (tipo in ('foto', 'texto')),
  lote       date not null,
  acao       text not null constraint revisao_de_codigo_acao check (acao in ('manter', 'apagar')),
  motivo     text not null constraint revisao_de_codigo_motivo check (motivo in
               ('em_uso', 'caso_guardado', 'funcao_encerrada', 'calculo_mudou', 'criado_por_erro', 'ordem_ou_lei')),
  quantidade integer not null constraint revisao_de_codigo_quantidade check (quantidade > 0),
  feito_por  uuid not null references public.usuario (id),
  feito_em   timestamptz not null default privado.agora(),
  constraint revisao_de_codigo_motivo_da_acao check ((acao = 'manter') = (motivo in ('em_uso', 'caso_guardado')))
);
create index revisao_de_codigo_por_data on privado.revisao_de_codigo (feito_em);
comment on table privado.revisao_de_codigo is
  'Quem da equipe reviu um lote de códigos, quando, o que fez, por quê e quantos. Sem o código e sem o número dele. Nenhum papel lê.';
comment on column privado.revisao_de_codigo.lote is 'O primeiro dia do mês em que os códigos foram criados.';
alter table privado.revisao_de_codigo enable row level security;
revoke all on privado.revisao_de_codigo from public, anon, authenticated, service_role;

-- ── 2. Os lotes ───────────────────────────────────────────────────────────────

-- O prazo é somado à data da última revisão, ou à de criação, no calendário de Brasília: o código de 31/03 vence em 28/02, e o de
-- 29/02 faz um ano em 28/02. Tirar os meses de agora atrasaria um dia ou três.
create function privado.codigos_de_reenvio()
returns table (codigo uuid, tipo text, lote date, criado_em timestamptz, revisto_em timestamptz, com_caso boolean, vence_em timestamptz,
               atrasa_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select x.codigo, x.tipo, date_trunc('month', x.criado_em at time zone 'America/Sao_Paulo')::date, x.criado_em, x.revisto_em, x.com_caso,
         (coalesce(x.revisto_em, x.criado_em) at time zone 'America/Sao_Paulo' + interval '11 months') at time zone 'America/Sao_Paulo',
         (coalesce(x.revisto_em, x.criado_em) at time zone 'America/Sao_Paulo' + interval '12 months') at time zone 'America/Sao_Paulo'
    from (
      select c.id, 'foto', c.criado_em, c.revisto_em, exists (select 1 from privado.codigo_do_caso k where k.codigo_id = c.id)
        from privado.codigo_de_reenvio c
      union all
      select t.id, 'texto', t.criado_em, t.revisto_em, t.escondido_id is not null from privado.codigo_de_texto t
    ) x (codigo, tipo, criado_em, revisto_em, com_caso)
$$;

-- O que está na hora de rever, do mais antigo ao mais novo. A última revisão é 'nunca' se algum código do lote nunca foi revisto.
create function privado.lotes_para_rever()
returns table (tipo text, mes text, quantos integer, ultima_revisao text, com_caso_guardado integer)
language sql stable security definer set search_path to '' as $$
  select c.tipo, to_char(c.lote, 'MM/YYYY'), count(*)::int,
         case when bool_or(c.revisto_em is null) then 'nunca' else to_char(min(c.revisto_em) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') end,
         (count(*) filter (where c.com_caso))::int
    from privado.codigos_de_reenvio() c
   group by c.tipo, c.lote
  having bool_or(c.vence_em <= privado.agora())
   order by min(coalesce(c.revisto_em, c.criado_em)), c.tipo
$$;

-- ── 3. Manter ou apagar ───────────────────────────────────────────────────────

create function privado.rever_lote(p_acao text, p_tipo text, p_mes text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_lote    date;
  v_com     integer;
  v_sem     integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_tipo is null or p_tipo not in ('foto', 'texto') then
    perform public.erro(422, 'campo_invalido', 'tipo');
  end if;
  if p_mes is null or p_mes !~ '^(0[1-9]|1[0-2])/[0-9]{4}$' then
    perform public.erro(422, 'campo_invalido', 'mes');
  end if;
  v_lote := to_date(p_mes, 'MM/YYYY');
  if coalesce(p_motivo, '') = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if p_motivo <> all (case p_acao when 'manter' then array['em_uso', 'caso_guardado']
                                  else array['funcao_encerrada', 'calculo_mudou', 'criado_por_erro', 'ordem_ou_lei'] end) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;

  -- O lote inteiro é travado antes de conferido: quem chega junto espera, e encontra o lote já revisto.
  if p_tipo = 'foto' then
    perform 1 from privado.codigo_de_reenvio c
      where date_trunc('month', c.criado_em at time zone 'America/Sao_Paulo')::date = v_lote order by c.id for update;
  else
    perform 1 from privado.codigo_de_texto t
      where date_trunc('month', t.criado_em at time zone 'America/Sao_Paulo')::date = v_lote order by t.id for update;
  end if;
  if not exists (select 1 from privado.codigos_de_reenvio() c where c.tipo = p_tipo and c.lote = v_lote) then
    perform public.erro(404, 'nao_encontrado', 'lote');
  end if;
  if not exists (select 1 from privado.lotes_para_rever() l where l.tipo = p_tipo and l.mes = p_mes) then
    perform public.erro(409, 'fora_da_revisao', 'lote');
  end if;
  -- 'caso ainda guardado' é o motivo de quem tem caso: num lote misto, o resto pede 'função em uso'.
  if p_motivo = 'caso_guardado' and exists (select 1 from privado.codigos_de_reenvio() c where c.tipo = p_tipo and c.lote = v_lote and not c.com_caso) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;

  -- O que tem caso guardado fica, nos dois comandos. O resto é revisto ou apagado.
  if p_tipo = 'foto' then
    update privado.codigo_de_reenvio c set revisto_em = privado.agora()
     where date_trunc('month', c.criado_em at time zone 'America/Sao_Paulo')::date = v_lote
       and exists (select 1 from privado.codigo_do_caso k where k.codigo_id = c.id);
    get diagnostics v_com = row_count;
    if p_acao = 'manter' then
      update privado.codigo_de_reenvio c set revisto_em = privado.agora()
       where date_trunc('month', c.criado_em at time zone 'America/Sao_Paulo')::date = v_lote
         and not exists (select 1 from privado.codigo_do_caso k where k.codigo_id = c.id);
    else
      delete from privado.codigo_de_reenvio c
       where date_trunc('month', c.criado_em at time zone 'America/Sao_Paulo')::date = v_lote
         and not exists (select 1 from privado.codigo_do_caso k where k.codigo_id = c.id);
    end if;
    get diagnostics v_sem = row_count;
  else
    update privado.codigo_de_texto t set revisto_em = privado.agora()
     where date_trunc('month', t.criado_em at time zone 'America/Sao_Paulo')::date = v_lote and t.escondido_id is not null;
    get diagnostics v_com = row_count;
    -- Sem caso, o código vale para todos e não entra na conta do alcance dos outros: apagá-lo não muda os que ficam.
    if p_acao = 'manter' then
      update privado.codigo_de_texto t set revisto_em = privado.agora()
       where date_trunc('month', t.criado_em at time zone 'America/Sao_Paulo')::date = v_lote and t.escondido_id is null;
    else
      delete from privado.codigo_de_texto t
       where date_trunc('month', t.criado_em at time zone 'America/Sao_Paulo')::date = v_lote and t.escondido_id is null;
    end if;
    get diagnostics v_sem = row_count;
  end if;

  insert into privado.revisao_de_codigo (tipo, lote, acao, motivo, quantidade, feito_por)
  select p_tipo, v_lote, x.acao, x.motivo, x.quantidade, p_operador
    from (values ('manter', 'caso_guardado', v_com), (p_acao, p_motivo, v_sem)) x (acao, motivo, quantidade)
   where x.quantidade > 0;
  return jsonb_build_object('com_caso_guardado_mantidos', v_com, case p_acao when 'manter' then 'mantidos' else 'apagados' end, v_sem);
end $$;

create function privado.operacao_manter_codigos(tipo text, mes text, motivo text, operador_id uuid)
returns jsonb language sql security definer set search_path to '' as $$
  select privado.rever_lote('manter', operacao_manter_codigos.tipo, operacao_manter_codigos.mes, operacao_manter_codigos.motivo,
                            operacao_manter_codigos.operador_id)
$$;
comment on function privado.operacao_manter_codigos(text, text, text, uuid) is
  'A equipe reviu o lote e o bloqueio continua: grava a data da revisão nos códigos dele.';

create function privado.operacao_apagar_codigos(tipo text, mes text, motivo text, operador_id uuid)
returns jsonb language sql security definer set search_path to '' as $$
  select privado.rever_lote('apagar', operacao_apagar_codigos.tipo, operacao_apagar_codigos.mes, operacao_apagar_codigos.motivo,
                            operacao_apagar_codigos.operador_id)
$$;
comment on function privado.operacao_apagar_codigos(text, text, text, uuid) is
  'A equipe reviu o lote e o bloqueio dos códigos sem caso acaba: o conteúdo pode ser publicado de novo. Não se desfaz. Os com caso guardado ficam.';

-- ── 4. O aviso ────────────────────────────────────────────────────────────────

create or replace function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
  v_atrasados int;
  v_aviso  text;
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
  -- Antes de fazer um ano, e o aviso uma vez por dia até alguém rever. Passado o ano, o aviso diz que a revisão está atrasada.
  -- Atrasada ou não, nada se apaga sozinho.
  select count(*), count(*) filter (where c.atrasa_em <= v_agora)
    into v_n, v_atrasados
    from privado.codigos_de_reenvio() c where c.vence_em <= v_agora;
  v_aviso := case when v_atrasados > 0 then 'codigos_de_reenvio_revisao_atrasada' else 'codigos_de_reenvio_para_rever' end;
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = v_aviso and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta(v_aviso, v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

-- ── 5. O prazo do registro ────────────────────────────────────────────────────

create function privado.apagar_revisoes_de_codigo_vencidas(p_limite integer default 1000)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  with alvo as (
    select r.id from privado.revisao_de_codigo r where r.feito_em <= privado.agora() - interval '5 years'
     order by r.feito_em limit least(greatest(coalesce(p_limite, 1000), 1), 5000) for update of r skip locked
  )
  delete from privado.revisao_de_codigo r using alvo a where r.id = a.id;
  get diagnostics v_total = row_count;
  return v_total;
end $$;
comment on function privado.apagar_revisoes_de_codigo_vencidas(integer) is 'Apaga o registro da revisão dos códigos 5 anos depois. Passo da rotina diária.';

-- A rotina muito recortada ganha o corpo inteiro. O que muda é o passo `revisoes_de_codigo_vencidas`.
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
    ['revisoes_de_codigo_vencidas',      'privado.apagar_revisoes_de_codigo_vencidas(1000)'],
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

-- ── 6. A liberação por e-mail ─────────────────────────────────────────────────

-- A revisão pedida por e-mail não libera o código de um caso separado: quem manda é a decisão do caso.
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
  -- Para liberar, os casos são travados antes do código, na ordem de quem decide e separa: quem separa no mesmo instante espera,
  -- ou é visto aqui.
  if operacao_revisar_texto.liberar then
    for v_k in select e.id, e.conteudo, e.referencia from privado.conteudo_escondido e
                where e.id in (select k.escondido_id from privado.codigo_de_texto k where k.codigo = v_codigo) order by e.id loop
      perform privado.travar_conteudo(v_k.conteudo, v_k.referencia);
      perform 1 from privado.conteudo_escondido e where e.id = v_k.id for no key update;
    end loop;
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
    -- Um só de caso separado e nada é liberado, nem o resto.
    if exists (select 1 from privado.codigo_de_texto k where k.id = any (v_ids) and privado.conteudo_separado(k.escondido_id)) then
      perform public.erro(409, 'caso_separado', 'decida o caso e tire a separação antes de liberar');
    end if;
    insert into privado.liberacao_de_texto (escondido_id, liberado_por)
    select k.escondido_id, operacao_revisar_texto.operador_id from privado.codigo_de_texto k where k.id = any (v_ids);
    delete from privado.codigo_de_texto k where k.id = any (v_ids);
  end if;
  return jsonb_build_object('casou', v_casos <> '[]', 'codigos', v_casos, 'liberado', coalesce(operacao_revisar_texto.liberar, false) and v_casos <> '[]');
end $$;

revoke all on function privado.codigos_de_reenvio(), privado.lotes_para_rever(), privado.rever_lote(text, text, text, text, uuid),
  privado.operacao_manter_codigos(text, text, text, uuid), privado.operacao_apagar_codigos(text, text, text, uuid),
  privado.apagar_revisoes_de_codigo_vencidas(integer)
  from public, anon, authenticated, service_role;
