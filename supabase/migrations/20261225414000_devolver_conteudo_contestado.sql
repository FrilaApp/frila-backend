-- Quem publicou contestou a retirada com razão: o conteúdo volta, os dois lados são avisados e a equipe vê o prazo.
-- Vem depois de 20261225405000: a contestação do texto escondido à mão entra no mesmo prazo.
--
-- 1. Um comando devolve o conteúdo, solta o bloqueio de reenvio, guarda a decisão desfeita e fecha a contestação.
-- 2. Com ordem de autoridade sobre o registro, o original é copiado antes e fica enquanto a ordem valer.
-- 3. A equipe vê o prazo de cada contestação aberta, contado da chegada.
-- 4. Quem tem relação com a vaga não a oculta nem a reexibe, e a relação com a ordem vale também para ler a guarda
--    e para a marcação judicial.

set local lock_timeout = '5s';

alter table privado.conteudo_escondido add column copia_sob_ordem jsonb;
-- Vazio: nada voltou, ou é a reanálise desfeita.
alter table privado.aviso_da_reanalise_desfeita add column devolvido text constraint aviso_desfeito_devolvido check (devolvido in ('tudo', 'parte'));
alter table privado.contestacao_da_retirada add column if not exists chegou_em timestamptz;
alter table privado.contestacao_da_vaga_escondida add column if not exists chegou_em timestamptz;
alter table privado.contestacao_do_texto_escondido add column if not exists chegou_em timestamptz;

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita',
                  'reanalise_desfeita', 'conteudo_devolvido')) not valid;
alter table privado.equipe_registro validate constraint equipe_registro_acao;

-- ── 1. Os avisos ─────────────────────────────────────────────────────────────

-- Fora do registro, há outro motivo para o conteúdo não aparecer: conta suspensa ou vaga escondida à mão.
create function privado.fora_do_ar_por_outro_motivo(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
  vagas as (select x.id from e, lateral privado.vagas_do_registro(e.id) x (id) where e.conteudo = 'texto_vaga'),
  autores (id) as (
    select privado.quem_publicou(e.conteudo, e.referencia) from e
    union select v.publicado_por from public.vaga v join vagas x on x.id = v.id
    union select f.usuario_id from e join public.profissional f on e.conteudo = 'texto_perfil' and f.id = e.referencia
    union select m.dono_usuario_id from e join privado.midia m on e.conteudo = 'foto_perfil' and m.id = e.referencia
    union select c.criada_por from e join public.chamada c on e.conteudo = 'recado_chamada' and c.id = e.referencia
    union select u.id from e join public.usuario u on e.conteudo = 'nome' and u.id = e.referencia
  )
  select exists (select 1 from public.usuario u join autores a on a.id = u.id where u.estado = 'suspensa')
      or exists (select 1 from vagas x where privado.vaga_oculta(x.id))
      or exists (select 1 from vagas x join privado.textos_escondidos_a_mao() t on t.vaga_id = x.id)
$$;

-- A vaga pode ter o texto de volta e não ser exibida: aí o e-mail da decisão mantida não diz que voltou.
create function privado.voltou_a_tela(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(e.voltou and (e.conteudo <> 'texto_vaga' or exists (
           select 1 from public.vaga v join public.usuario u on u.id = v.publicado_por and u.estado = 'ativa'
            where v.id in (select privado.vagas_do_registro(e.id)) and v.estado in ('publicada', 'preenchida')
              and v.fim_em > privado.agora() and not privado.vaga_oculta(v.id)
              and not exists (select 1 from privado.textos_escondidos_a_mao() t where t.vaga_id = v.id))), false)
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

do $tela$
declare
  r     record;
  v_def text := pg_get_functiondef('privado.dados_do_email_da_decisao(text,uuid)'::regprocedure);
begin
  for r in select * from (values
    ($a$v_modelo := case when v_e.voltou then 'voltou' else 'apagado' end;$a$,
     $b$v_modelo := case when privado.voltou_a_tela(p_id) then 'voltou' else 'apagado' end;$b$),
    ($a$elsif v_e.voltou and v_e.escondido_em < v_e.decidido_em then$a$,
     $b$elsif privado.voltou_a_tela(p_id) and v_e.escondido_em < v_e.decidido_em then$b$)
  ) x (antes, depois) loop
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'devolver_conteudo: trecho esperado não encontrado em privado.dados_do_email_da_decisao';
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $tela$;

create or replace function privado.dados_do_aviso_desfeito(p_aviso uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_a     privado.aviso_da_reanalise_desfeita%rowtype;
  v_e     privado.conteudo_escondido%rowtype;
  v_email text;
begin
  select * into v_a from privado.aviso_da_reanalise_desfeita a where a.id = p_aviso;
  if not found or v_a.enviado_em is not null then
    return null;
  end if;
  select * into v_e from privado.conteudo_escondido e where e.id = v_a.escondido_id;
  if v_e.decisao is distinct from 'manter' or v_e.decidido_em is distinct from v_a.decidido_em or privado.conteudo_separado(v_e.id) then
    return null;
  end if;
  if v_a.lado = 'publicou' then
    -- O nome não é peça publicada: vale a conta do nome, ou quem administra a casa há mais tempo.
    if v_e.conteudo = 'nome' then
      select u.email::text into v_email
        from (select v_e.referencia as id, 0 as ordem, null::timestamptz as desde
              union all
              select m.usuario_id, 1, m.criado_em from public.membro_estabelecimento m
               where m.estabelecimento_id = v_e.referencia and m.papel = 'administrador') c
        join public.usuario u on u.id = c.id and u.estado <> 'anonimizada' and u.email is not null
       order by c.ordem, c.desde, u.id limit 1;
    else
      -- quem_publicou não devolve conta excluída nem sem endereço.
      select u.email::text into v_email from public.usuario u where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia);
    end if;
    if v_email is null then
      return null;
    end if;
    return jsonb_build_object('modelo', case v_a.devolvido when 'tudo' then 'devolvida_publicou' when 'parte' then 'devolvida_parte_publicou' else 'desfeita_publicou' end,
      'para', v_email, 'conteudo', v_e.conteudo, 'motivo', v_e.decisao_motivo,
      'outro_bloqueio', v_a.outro_bloqueio or privado.fora_do_ar_por_outro_motivo(v_e.id),
      'turnos_cancelados', coalesce(v_e.turnos_cancelados, 0) > 0,
      'inicio_em', (select v.inicio_em from public.vaga v where v_e.conteudo = 'texto_vaga' and v.id = v_e.referencia));
  end if;
  if privado.denuncia_separada(v_a.ocorrencia_id) then
    return null;
  end if;
  select u.email::text into v_email from public.ocorrencia o join public.usuario u on u.id = o.autor_id
   where o.id = v_a.ocorrencia_id and u.estado <> 'anonimizada';
  if v_email is null then
    select s.email into v_email from privado.aviso_sem_conta s where s.ocorrencia_id = v_a.ocorrencia_id;
  end if;
  if v_email is null then
    return null;
  end if;
  return jsonb_build_object('modelo', case v_a.devolvido when 'tudo' then 'devolvida_denunciou' when 'parte' then 'devolvida_parte_denunciou' else 'desfeita_denunciou' end,
    'para', v_email, 'protocolo', v_a.ocorrencia_id, 'motivo', v_e.decisao_motivo,
    'outro_bloqueio', v_a.outro_bloqueio or privado.fora_do_ar_por_outro_motivo(v_e.id),
    'violencia_mulher', privado.motivo_do_caso(v_a.ocorrencia_id) = 'violencia_mulher');
end $$;

-- A quem publicou, e a quem denunciou e já tinha ouvido que houve violação. Sobre nome, o protocolo está no registro.
create function privado.avisar_devolucao(p_escondido uuid, p_protocolo uuid, p_desde timestamptz, p_devolvido text, p_outro_bloqueio boolean)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_id    uuid;
  v_dados jsonb;
  v_r     jsonb := '[]'::jsonb;
  r       record;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  for r in
    select 'publicou'::text as lado, null::uuid as ocorrencia_id
    union all
    select 'denunciou', d.ocorrencia_id from privado.denuncia_detalhe d
     where v_e.conteudo <> 'nome' and d.escondido_id = p_escondido and d.email_decisao_em >= p_desde
    union all
    select 'denunciou', p_protocolo where v_e.conteudo = 'nome'
    order by 1 desc, 2
  loop
    insert into privado.aviso_da_reanalise_desfeita (escondido_id, lado, ocorrencia_id, decidido_em, outro_bloqueio, devolvido)
    values (p_escondido, r.lado, r.ocorrencia_id, v_e.decidido_em, p_outro_bloqueio, p_devolvido)
    returning id into v_id;
    v_dados := privado.dados_do_aviso_desfeito(v_id);
    if v_dados is null then
      delete from privado.aviso_da_reanalise_desfeita a where a.id = v_id;
    else
      -- O endereço fica no envio: a prévia não mostra o de ninguém.
      v_r := v_r || jsonb_build_array((v_dados - 'para') || jsonb_build_object('lado', case r.lado when 'publicou' then 'quem_publicou' else 'quem_denunciou' end));
      perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_desfeita', 'aviso_id', v_id));
    end if;
  end loop;
  return v_r;
end $$;

-- ── 2. O que voltou, pedaço por pedaço ───────────────────────────────────────

-- Os pedaços originais do registro, lidos antes da devolução. O que já tinha sido apagado conta como pedaço que não volta.
create function privado.pecas_do_registro(p_escondido uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
  pecas (de, id, funcao, campo, valor) as (
    select 'perfil', e.referencia, null::text, k.campo, k.valor
      from e cross join lateral (values ('apresentacao', e.original ->> 'apresentacao'), ('onde_trabalhei', e.original ->> 'onde_trabalhei'),
                                        ('cursos', e.original ->> 'cursos')) k (campo, valor)
     where e.conteudo = 'texto_perfil'
    union all
    select 'servico', e.referencia, s.key, k.campo, s.value ->> k.campo
      from e cross join lateral jsonb_each(coalesce(e.original -> 'servicos', '{}')) s cross join (values ('descricao_pacote'), ('inclui')) k (campo)
     where e.conteudo = 'texto_perfil'
    union all
    select 'vaga', x.id, null, k.campo, k.valor
      from e
     cross join lateral (select e.referencia as id where e.original ? 'texto' union select unnest(privado.vagas_listadas(e.original))) x
      left join privado.texto_da_vaga_ocultado t on t.vaga_id = x.id
      left join privado.endereco_da_vaga_ocultado a on a.vaga_id = x.id
     cross join lateral (values ('responsavel_local', t.responsavel_local), ('traje', t.traje), ('observacoes', t.observacoes),
                                ('local', coalesce(t.local, a.local))) k (campo, valor)
     where e.conteudo = 'texto_vaga'
    union all
    select 'evento', (y ->> 'id')::uuid, null, k.campo, k.valor
      from e
     cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos',
             case when e.original ? 'evento_nome' then jsonb_build_array(jsonb_build_object('id', e.original -> 'evento_id', 'nome', e.original -> 'evento_nome')) end,
             '[]')) y
     cross join lateral (values ('nome', y ->> 'nome'), ('local', y ->> 'local')) k (campo, valor)
     where e.conteudo = 'texto_vaga'
    union all select 'recado', e.referencia, null, 'recado', e.original ->> 'recado' from e where e.conteudo = 'recado_chamada'
    union all select 'motivo', e.referencia, null, 'motivo', e.original ->> 'motivo' from e where e.conteudo = 'motivo_cancelamento'
    union all select 'foto', e.referencia, null, 'foto', 'aprovada' from e where e.conteudo = 'foto_perfil'
    union all select 'nome', e.referencia, null, 'nome', e.original ->> 'nome' from e where e.conteudo = 'nome'
    union all select 'apagado', e.referencia, null, 'apagado', 'apagado' from e
              where cardinality(e.apagado) > 0 or e.apagado_em is not null or e.endereco_apagado_em is not null
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(p))), '[]') from pecas p
   where p.valor is not null and p.valor not in ('Texto não disponível', '[removido por exclusão de conta]', '[removido pela moderação]',
                                                 'Expurgado (LGPD)', 'Nome do evento não disponível')
$$;

-- O pedaço está à vista de quem usa o app: o texto é o original, a conta está ativa e, na vaga, ela ainda é oferecida.
create function privado.peca_no_ar(p jsonb)
returns boolean language sql stable security definer set search_path to '' as $$
  with vaga_a_vista as (
    select v.* from public.vaga v join public.usuario u on u.id = v.publicado_por and u.estado = 'ativa'
     where v.estado in ('publicada', 'preenchida') and v.fim_em > privado.agora() and not privado.vaga_oculta(v.id)
  ), dono as (
    select f.* from public.profissional f join public.usuario u on u.id = f.usuario_id and u.estado = 'ativa' where f.id = (p ->> 'id')::uuid
  )
  select coalesce(case p ->> 'de'
    when 'perfil' then exists (select 1 from dono f
                                where case p ->> 'campo' when 'apresentacao' then f.apresentacao when 'onde_trabalhei' then f.onde_trabalhei
                                                         else to_jsonb(f.cursos)::text end = p ->> 'valor')
    when 'servico' then exists (select 1 from dono f join public.profissional_servico s on s.profissional_id = f.id
                                 where s.funcao_id::text = p ->> 'funcao'
                                   and case p ->> 'campo' when 'inclui' then s.inclui else s.descricao_pacote end = p ->> 'valor')
    when 'vaga' then exists (select 1 from vaga_a_vista v
                              where v.id = (p ->> 'id')::uuid
                                and case p ->> 'campo' when 'responsavel_local' then v.responsavel_local when 'traje' then v.traje
                                                       when 'observacoes' then v.observacoes else v.local end = p ->> 'valor')
    when 'evento' then exists (select 1 from public.evento e
                                where e.id = (p ->> 'id')::uuid and case p ->> 'campo' when 'nome' then e.nome else e.local end = p ->> 'valor'
                                  and exists (select 1 from vaga_a_vista v where v.id = any (e.vagas)))
    when 'recado' then exists (select 1 from public.chamada c join public.usuario u on u.id = c.criada_por and u.estado = 'ativa'
                                where c.id = (p ->> 'id')::uuid and c.recado = p ->> 'valor')
    when 'motivo' then exists (select 1 from public.ocorrencia o where o.id = (p ->> 'id')::uuid and o.motivo = p ->> 'valor')
    when 'foto' then exists (select 1 from privado.midia m join public.usuario u on u.id = m.dono_usuario_id and u.estado = 'ativa'
                              where m.id = (p ->> 'id')::uuid and m.estado = 'aprovada')
    when 'nome' then exists (select 1 from public.usuario u where u.id = (p ->> 'id')::uuid and u.estado = 'ativa' and u.nome = p ->> 'valor')
                     or exists (select 1 from public.estabelecimento c where c.id = (p ->> 'id')::uuid and c.nome = p ->> 'valor')
  end, false)
$$;

-- ── 3. A devolução ───────────────────────────────────────────────────────────

create function privado.devolver_retirado(p_ocorrencia uuid, p_motivo text, p_operador uuid, p_justificativa text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id      uuid;
  v_e       privado.conteudo_escondido%rowtype;
  v_antes   privado.conteudo_escondido%rowtype;
  v_agora   timestamptz := privado.agora();
  v_motivo  text;
  v_mesma   boolean;
  v_tem     boolean;
  v_ordem   boolean;
  v_pecas   jsonb;
  v_voltou  text;
  v_codigos text[];
  v_exato   text;
  v_marca   bit(64);
  v_barrado boolean;
  v_emails  jsonb;
begin
  -- As ordens primeiro (a ordem das travas): a devolução tira o original do registro.
  lock table privado.ordem_de_autoridade in share mode;
  if privado.vaga_escondida_do_protocolo(p_ocorrencia) is not null then
    perform public.erro(409, 'sem_retirada_para_devolver', 'use reexibir');
  end if;
  if privado.texto_escondido_do_protocolo(p_ocorrencia) is not null then
    perform public.erro(409, 'sem_retirada_para_devolver', 'use reexibir-texto');
  end if;
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1;
  end if;
  -- Depois o conteúdo e o registro, na ordem de quem decide e de quem troca o nome.
  v_id := v_e.id;
  if v_e.conteudo = 'nome' then
    perform 1 from public.usuario u where u.id = v_e.referencia for no key update;
    perform 1 from public.estabelecimento c where c.id = v_e.referencia for no key update;
    perform 1 from public.ocorrencia o where o.id = p_ocorrencia for no key update;
  elsif v_id is not null then
    perform privado.travar_vagas_da_denuncia(p_ocorrencia);
    perform privado.travar_conteudo_de(p_ocorrencia);
  end if;
  select e.* into v_e from privado.conteudo_escondido e where e.id = v_id for no key update;

  v_mesma := privado.exigir_quem_julga_a_reanalise(p_operador, p_ocorrencia, v_e.id);
  -- O motivo vai por e-mail: confere-se contra todas as denúncias do mesmo conteúdo.
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array(select p_ocorrencia union select privado.denuncias_do_mesmo_conteudo(v_e.id)));
  -- A retirada da reanálise se desfaz pelo comando próprio.
  if v_e.id is not null and v_e.decisao = 'retirar' and v_e.reanalise_em is not null then
    perform public.erro(409, 'sem_retirada_para_devolver', 'use reanalise-desfeita');
  end if;
  if v_e.id is null or v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then
    perform public.erro(409, 'sem_retirada_para_devolver');
  end if;
  if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio'))
     -- A decisão sobre a própria foto também classifica.
     or v_e.conteudo = 'foto_perfil' and exists (
          select 1 from privado.decisao_da_foto f
           where f.classificacao = 'crianca' and (f.midia_id = v_e.referencia or f.retirada_id = v_e.id or f.escondido_id = v_e.id)) then
    perform public.erro(409, 'caso_separado');
  end if;
  if privado.conteudo_validado(v_e.id) or privado.original_validado(v_e.id) then
    perform public.erro(409, 'conteudo_validado');
  end if;
  perform privado.recusar_pelo_mesmo_conteudo(v_e.id);
  if privado.denuncias_abertas_do_conteudo(v_e.id) <> '[]' then
    perform public.erro(409, 'outras_denuncias_abertas');
  end if;
  if exists (select 1 from privado.conteudo_escondido x
              where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia and x.id <> v_e.id
                and x.decisao = 'retirar' and x.devolvido_em is null) then
    perform public.erro(409, 'outra_retirada_em_vigor');
  end if;
  -- Sem o original não há como marcar a contestação: aí ela não é pedida, e nada volta.
  v_tem := not privado.conteudo_ja_apagado(v_e.id);
  if v_tem and not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;

  v_antes := v_e;
  v_pecas := privado.pecas_do_registro(v_e.id);
  v_ordem := false;
  if v_tem then
    update privado.conteudo_escondido c
       set copia_sob_ordem = jsonb_strip_nulls(jsonb_build_object('original', c.original, 'copiada_em', v_agora,
             'vagas', (select jsonb_agg(to_jsonb(t)) from privado.texto_da_vaga_ocultado t
                        where c.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(c.id))),
             'enderecos', (select jsonb_agg(to_jsonb(a)) from privado.endereco_da_vaga_ocultado a
                            where c.conteudo = 'texto_vaga' and a.vaga_id in (select privado.vagas_do_registro(c.id)))))
     where c.id = v_e.id;
    -- Só fica se alguma ordem pede o registro ou o que a cópia guarda.
    v_ordem := privado.ordem_sobre_a_copia(v_e.id);
    if not v_ordem then
      update privado.conteudo_escondido c set copia_sob_ordem = null where c.id = v_e.id;
    end if;
  end if;
  v_codigos := array(select t.codigo from privado.codigo_de_texto t where t.escondido_id = v_e.id);
  select c.exato, c.marca into v_exato, v_marca
    from privado.codigo_do_caso k join privado.codigo_de_reenvio c on c.id = k.codigo_id where k.escondido_id = v_e.id;

  -- A classificação gravada só se troca como correção.
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  update privado.conteudo_escondido c
     set reanalises_desfeitas = c.reanalises_desfeitas || jsonb_strip_nulls(jsonb_build_object(
           'regra', c.regra_aplicada, 'motivo', c.decisao_motivo, 'decidido_em', c.decidido_em, 'decidido_por', c.decidido_por,
           'classificacao', c.classificacao, 'classificada_por', c.classificada_por,
           'desfeita_em', v_agora, 'desfeita_por', p_operador, 'porque', v_motivo,
           'justificativa_da_mesma_pessoa', case when v_mesma then nullif(btrim(p_justificativa), '') end,
           'justificativa_sem_contestacao', case when not v_tem then nullif(btrim(p_justificativa), '') end)),
         classificacao = null, classificada_por = null, motivo_publico = false, aviso_de_apagamento_em = null,
         -- O aviso da decisão antiga não sai depois deste.
         email_decisao_em = coalesce(c.email_decisao_em, v_agora), original = c.original - 'passou_em'
   where c.id = v_e.id;

  if v_e.conteudo = 'nome' and v_tem and v_antes.original ? 'nome' then
    perform privado.operacao_trocar_nome((v_antes.original ->> 'ocorrencia_id')::uuid, p_operador, 'devolver', v_motivo);
  else
    update privado.conteudo_escondido c
       set decisao = 'manter', regra_aplicada = null, decisao_motivo = v_motivo, decidido_em = v_agora, decidido_por = p_operador,
           devolvido_em = case when c.conteudo = 'nome' then v_agora else c.devolvido_em end
     where c.id = v_e.id;
    if v_e.conteudo <> 'nome' then
      perform privado.devolver_e_guardar(v_e.id);
    end if;
  end if;
  perform set_config('frila.troca_de_classificacao', '', true);

  -- Confere que voltou: "tudo" só sem nenhum pedaço de fora, "parte" só com algum pedaço original à vista.
  select case when v_tem and count(*) > 0 and count(*) = count(*) filter (where privado.peca_no_ar(x)) then 'tudo'
              when v_tem and count(*) filter (where privado.peca_no_ar(x)) > 0 then 'parte' else 'nada' end
    into v_voltou from jsonb_array_elements(v_pecas) x;
  select e.* into v_e from privado.conteudo_escondido e where e.id = v_e.id;
  if v_e.conteudo <> 'nome' then
    update privado.conteudo_escondido c set voltou = v_voltou <> 'nada' where c.id = v_e.id;
  end if;

  -- A contestação só se fecha depois da volta.
  update privado.contestacao_da_retirada c set respondida_em = v_agora, respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'conteudo_devolvido', v_motivo);

  v_barrado := exists (select 1 from privado.codigo_de_texto t where t.codigo = any (v_codigos))
    or v_exato is not null and privado.codigo_que_casa(array[v_exato], v_marca) is not null
    or exists (select 1 from privado.conteudo_escondido x where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia
                  and x.id <> v_e.id and x.devolvido_em is null and x.decisao is distinct from 'manter');
  v_emails := privado.avisar_devolucao(v_e.id, p_ocorrencia, v_antes.decidido_em, nullif(v_voltou, 'nada'), v_barrado);

  return jsonb_build_object(
    'ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'conteudo', v_e.conteudo, 'decisao', 'manter',
    'antes', jsonb_build_object('decisao', 'retirar', 'regra', v_antes.regra_aplicada, 'motivo', v_antes.decisao_motivo,
                                'decidido_em', v_antes.decidido_em),
    'original_guardado', v_tem,
    'voltou', v_voltou,
    'turnos_cancelados', coalesce(v_antes.turnos_cancelados, 0),
    'copia_guardada_por_ordem', v_ordem,
    -- Sobre nome não há peça publicada: vale a conta do nome, ou quem administra a casa.
    'conta_suspensa', exists (select 1 from public.usuario u
                               where u.estado = 'suspensa'
                                 and (u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia)
                                   or v_e.conteudo = 'nome'
                                      and (u.id = v_e.referencia
                                        or exists (select 1 from public.membro_estabelecimento m
                                                    where m.estabelecimento_id = v_e.referencia and m.usuario_id = u.id
                                                      and m.papel = 'administrador')))),
    'mesma_pessoa', v_mesma,
    'motivo_cita_contestacao', privado.normalizar(v_motivo) ~ '(contest|reanalis|recurso)',
    'emails', v_emails);
end $$;

-- A prévia faz tudo e desfaz; o código dela confirma.
create function privado.operacao_devolver_conteudo(ocorrencia_id uuid, motivo text, operador_id uuid,
                                                   confirmacao text default null, justificativa text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.devolver_retirado(operacao_devolver_conteudo.ocorrencia_id, operacao_devolver_conteudo.motivo,
                                     operacao_devolver_conteudo.operador_id, operacao_devolver_conteudo.justificativa);
    v_codigo := left(md5(v_r::text || operacao_devolver_conteudo.motivo), 8);
    if operacao_devolver_conteudo.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
    if ((v_r ->> 'mesma_pessoa')::boolean or not (v_r ->> 'original_guardado')::boolean)
       and length(btrim(coalesce(operacao_devolver_conteudo.justificativa, ''))) < 10 then
      perform public.erro(422, 'justificativa_insuficiente');
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

-- ── 4. O prazo da contestação ────────────────────────────────────────────────

-- As denúncias da contestação: a do protocolo, as do mesmo conteúdo e, na vaga escondida, as que apontam para ela.
create function privado.denuncias_da_contestacao(p_protocolo uuid, p_escondido uuid, p_vaga uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select o.id from public.ocorrencia o where o.id = p_protocolo and o.tipo = 'denuncia'
  union
  select x.id from privado.denuncias_do_mesmo_conteudo(p_escondido) x (id)
  union
  select o.id from public.ocorrencia o
   where p_vaga is not null and o.tipo = 'denuncia'
     and exists (select 1 from privado.vagas_da_denuncia(o.id) y (id) where y.id = p_vaga)
$$;

-- 24 horas se alguma delas é de imagem íntima ou violência contra a mulher; no resto, até o fim do 5º dia útil.
create function privado.prazo_da_contestacao(p_denuncias uuid[], p_chegou timestamptz)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select case when exists (select 1 from unnest(p_denuncias) x (id) where privado.motivo_do_caso(x.id) in ('conteudo_intimo', 'violencia_mulher'))
              then privado.prazo_de_moderacao(p_chegou)
              else (privado.prazo_de_resposta(p_chegou) + 1)::timestamp at time zone 'America/Sao_Paulo' end
$$;

-- A casa da vaga, ou quem tem relação com uma denúncia que a alcança.
create function privado.relacao_com_a_vaga(p_vaga uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.vaga v join public.membro_estabelecimento m on m.estabelecimento_id = v.estabelecimento_id
                  where v.id = p_vaga and m.usuario_id = p_usuario)
      or exists (select 1 from public.ocorrencia o
                  where o.tipo = 'denuncia' and exists (select 1 from privado.vagas_da_denuncia(o.id) x (id) where x.id = p_vaga)
                    and privado.equipe_impedida(o.id, p_usuario))
$$;

-- Quem tem relação com qualquer das denúncias, com quem publicou ou com a vaga.
create function privado.impedido_na_contestacao(p_protocolo uuid, p_escondido uuid, p_vaga uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncias_da_contestacao(p_protocolo, p_escondido, p_vaga) x (id)
                  where privado.equipe_impedida(x.id, p_usuario))
      or p_escondido is not null and privado.e_de_quem_publicou(p_escondido, p_usuario)
      or p_vaga is not null and (privado.relacao_com_a_vaga(p_vaga, p_usuario)
           or exists (select 1 from public.vaga v where v.id = p_vaga and v.publicado_por = p_usuario))
$$;

create function privado.contestacoes_abertas()
returns table (protocolo uuid, escondido_id uuid, vaga_id uuid, conteudo text, chegou_em timestamptz)
language sql stable security definer set search_path to '' as $$
  select coalesce((select d.ocorrencia_id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                    where d.escondido_id = e.id order by o.criada_em, o.id limit 1),
                  (e.original ->> 'ocorrencia_id')::uuid),
         e.id, null::uuid, e.conteudo, coalesce(c.chegou_em, c.marcada_em)
    from privado.contestacao_da_retirada c join privado.conteudo_escondido e on e.id = c.escondido_id
   where c.respondida_em is null
  union all
  select c.protocolo, null, c.vaga_id, 'vaga', coalesce(c.chegou_em, c.ate - interval '30 days')
    from privado.contestacao_da_vaga_escondida c
   where c.respondida_em is null
  union all
  select c.protocolo, null, c.vaga_id, 'texto_vaga', coalesce(c.chegou_em, c.ate - interval '30 days')
    from privado.contestacao_do_texto_escondido c
   where c.respondida_em is null
$$;

-- As abertas, com o prazo, sem as de caso com que o operador tem relação. Só a equipe lista.
create function privado.operacao_listar_contestacoes(operador_id uuid)
returns table (protocolo uuid, conteudo text, chegou_em timestamptz, vence_em timestamptz, atrasada boolean)
language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(operacao_listar_contestacoes.operador_id, null);
  return query
    select x.protocolo, x.conteudo, x.chegou_em, p.vence, p.vence <= privado.agora()
      from privado.contestacoes_abertas() x
     cross join lateral (select privado.prazo_da_contestacao(
             array(select privado.denuncias_da_contestacao(x.protocolo, x.escondido_id, x.vaga_id)), x.chegou_em) as vence) p
     where not privado.impedido_na_contestacao(x.protocolo, x.escondido_id, x.vaga_id, operacao_listar_contestacoes.operador_id)
     order by 4, 1;
end $$;

-- A contestação chegou antes de ser marcada: o prazo conta da chegada.
create function privado.operacao_registrar_chegada_da_contestacao(ocorrencia_id uuid, chegou_em timestamptz, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := operacao_registrar_chegada_da_contestacao.ocorrencia_id;
  v_chegou timestamptz := operacao_registrar_chegada_da_contestacao.chegou_em;
  v_op     uuid := operacao_registrar_chegada_da_contestacao.operador_id;
  v_vaga   uuid;
  v_e      uuid;
  v_total  integer;
  v_linhas integer;
begin
  perform privado.operacao_exigir_operador(v_op, null);
  select x.escondido_id, x.vaga_id into v_e, v_vaga from privado.contestacoes_abertas() x where x.protocolo = v_id limit 1;
  if not found then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  if privado.impedido_na_contestacao(v_id, v_e, v_vaga, v_op) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if v_chegou is null or v_chegou > privado.agora() then
    perform public.erro(422, 'campo_invalido', 'chegou_em');
  end if;
  update privado.contestacao_da_retirada c set chegou_em = v_chegou
   where c.escondido_id = v_e and c.respondida_em is null and v_chegou <= c.marcada_em;
  get diagnostics v_total = row_count;
  update privado.contestacao_da_vaga_escondida c set chegou_em = v_chegou
   where c.vaga_id = v_vaga and c.protocolo = v_id and c.respondida_em is null and v_chegou <= c.ate - interval '30 days';
  get diagnostics v_linhas = row_count;
  v_total := v_total + v_linhas;
  update privado.contestacao_do_texto_escondido c set chegou_em = v_chegou
   where c.vaga_id = v_vaga and c.protocolo = v_id and c.respondida_em is null and v_chegou <= c.ate - interval '30 days';
  get diagnostics v_linhas = row_count;
  if v_total + v_linhas = 0 then
    perform public.erro(422, 'campo_invalido', 'chegou_em');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'chegou_em', v_chegou,
           'vence_em', privado.prazo_da_contestacao(array(select privado.denuncias_da_contestacao(v_id, v_e, v_vaga)), v_chegou));
end $$;

-- ── 5. Quem tem relação ──────────────────────────────────────────────────────

-- A cópia vale enquanto alguma ordem pede o registro ou uma das vagas que a cópia guarda.
create function privado.ordem_sobre_a_copia(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.ordem_sobre_o_registro(e.id)
      or e.conteudo = 'texto_vaga' and exists (
           select 1
             from unnest(privado.vagas_derivadas(
                    privado.vagas_listadas(e.copia_sob_ordem -> 'original')
                    || array(select (x ->> 'vaga_id')::uuid
                               from jsonb_array_elements(coalesce(e.copia_sob_ordem -> 'vagas', '[]')
                                                         || coalesce(e.copia_sob_ordem -> 'enderecos', '[]')) x))) v (id)
            where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
      or e.conteudo = 'texto_vaga' and exists (
           select 1 from jsonb_array_elements(coalesce(e.copia_sob_ordem -> 'original' -> 'eventos', '[]')) y
            where cardinality(privado.ordens_que_prendem('evento', (y ->> 'id')::uuid)) > 0)
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     'perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);',
     E'perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);\n  if privado.relacao_com_a_vaga(v_vaga_id, v_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     'perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);',
     E'perform privado.operacao_exigir_operador(v_operador, v_vaga.publicado_por);\n  if privado.relacao_com_a_vaga(v_vaga_id, v_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;'),
    ('privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid,boolean)',
     'privado.tem_relacao_com_a_denuncia(c.id, v_op)',
     'privado.equipe_impedida(c.id, v_op)'),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
     'privado.tem_relacao_com_a_denuncia(c.id, p_op)',
     'privado.equipe_impedida(c.id, p_op)'),
    ('privado.marcar_contestacao_do_texto(uuid,text,text,uuid)',
     'privado.tem_relacao_com_a_denuncia(c.id, p_op)',
     'privado.equipe_impedida(c.id, p_op)'),
    ('privado.marcar_contestacao_do_texto(uuid,text,text,uuid)',
     'do update set ate = excluded.ate, respondida_em = null;',
     $b$do update set ate = excluded.ate, respondida_em = null,
      chegou_em = case when contestacao_do_texto_escondido.respondida_em is null
                       then coalesce(contestacao_do_texto_escondido.chegou_em, contestacao_do_texto_escondido.ate - interval '30 days') end;$b$),
    -- Remarcar a contestação aberta não muda a chegada dela; a nova começa do zero.
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
     'do update set ate = excluded.ate, respondida_em = null;',
     $b$do update set ate = excluded.ate, respondida_em = null,
      chegou_em = case when contestacao_da_vaga_escondida.respondida_em is null
                       then coalesce(contestacao_da_vaga_escondida.chegou_em, contestacao_da_vaga_escondida.ate - interval '30 days') end;$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'respondida_em = null, respondida_por = null,',
     'respondida_em = null, respondida_por = null, chegou_em = case when c.respondida_em is null then coalesce(c.chegou_em, c.marcada_em) end,'),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     'if privado.tem_relacao_com_o_caso(p_caso, p_operador) then',
     'if privado.tem_relacao_com_o_caso(p_caso, p_operador) or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador) then'),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)',
     '-- Fica quem marcou primeiro: repetir não troca.',
     E'if privado.relacao_com_a_ordem(p_ordem, p_operador) then\n    perform public.erro(404, \'nao_encontrado\', \'ordem_id\');\n  end if;\n  -- Fica quem marcou primeiro: repetir não troca.'),
    -- A cópia feita na devolução: a equipe a lê, e ela sai quando nenhuma ordem a pede.
    ('privado.operacao_ler_original(uuid,text,uuid)',
     'v_e.nao_voltou is null and not',
     'v_e.nao_voltou is null and v_e.copia_sob_ordem is null and not'),
    ('privado.operacao_ler_original(uuid,text,uuid)',
     $a$|| case when v_e.conteudo = 'foto_perfil' then$a$,
     $b$|| case when v_e.copia_sob_ordem is not null then jsonb_build_object('copia', v_e.copia_sob_ordem) else '{}'::jsonb end
    || case when v_e.conteudo = 'foto_perfil' then$b$),
    ('privado.travar_ordens_para_apagar()',
     'where c.nao_voltou is not null)',
     E'where c.nao_voltou is not null)\n     or exists (select 1 from privado.conteudo_escondido c where c.copia_sob_ordem is not null)'),
    ('privado.limpar_guarda_da_apuracao()',
     'delete from privado.guarda_da_apuracao g',
     E'update privado.conteudo_escondido c set copia_sob_ordem = null\n   where c.copia_sob_ordem is not null and not privado.ordem_sobre_a_copia(c.id);\n  delete from privado.guarda_da_apuracao g')
    ,
    -- A ordem sobre outra vaga copiada também segura, nos 5 anos, o registro que leva a cópia. Só alarga a guarda.
    ('privado.o_que_segura_a_decisao(uuid)',
     'privado.ordem_sobre_o_registro(m.id)', 'privado.ordem_sobre_a_copia(m.id)')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

revoke all on function privado.fora_do_ar_por_outro_motivo(uuid), privado.voltou_a_tela(uuid),
  privado.avisar_devolucao(uuid, uuid, timestamptz, text, boolean), privado.devolver_retirado(uuid, text, uuid, text),
  privado.operacao_devolver_conteudo(uuid, text, uuid, text, text), privado.prazo_da_contestacao(uuid[], timestamptz), privado.contestacoes_abertas(),
  privado.operacao_listar_contestacoes(uuid), privado.operacao_registrar_chegada_da_contestacao(uuid, timestamptz, uuid),
  privado.relacao_com_a_vaga(uuid, uuid), privado.ordem_sobre_a_copia(uuid), privado.pecas_do_registro(uuid), privado.peca_no_ar(jsonb),
  privado.denuncias_da_contestacao(uuid, uuid, uuid), privado.impedido_na_contestacao(uuid, uuid, uuid, uuid)
  from public, anon, authenticated;
