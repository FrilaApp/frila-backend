-- "Não violou as regras", com o conteúdo já apagado ou trocado por quem publicou: o original fica por 15 dias depois da decisão,
-- para quem denunciou poder contestar, e sai na rotina diária seguinte.
--   * Vale para nome, foto e textos. Só fica o que não voltou à tela: o que voltou não ganha cópia.
--   * Fica na guarda, fora das telas e dos arquivos; a equipe lê por `original`, e cada leitura é anotada.
--   * Fica por mais tempo só com contestação ou outra denúncia sobre o mesmo conteúdo em análise, ou ordem de autoridade.
--   * A retirada confirmada continua com os 6 meses.
--
-- Volta: supabase/operacao/voltar-original-por-15-dias.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.conteudo_escondido add column nao_voltou jsonb;
comment on column privado.conteudo_escondido.nao_voltou is 'Conteúdo mantido pela decisão e que não voltou à tela, guardado pelo prazo de contestação. Nulo: nada a guardar.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita'));

create function privado.prazo_do_original()
returns interval language sql immutable set search_path to '' as $$
  select interval '15 days'
$$;

-- Devolve o conteúdo mantido e guarda o que não voltou.
create function privado.devolver_e_guardar(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  c_marcas constant text[] := array['Texto não disponível', '[removido por exclusão de conta]', '[removido pela moderação]',
                                    'Expurgado (LGPD)', 'Nome do evento não disponível'];
  e       privado.conteudo_escondido%rowtype;
  v_vagas jsonb;
  v_fica  jsonb := '{}'::jsonb;
begin
  select * into e from privado.conteudo_escondido c where c.id = p_id;
  if e.conteudo = 'texto_vaga' then
    -- O texto da vaga fica fora do registro e a devolução o apaga de lá: lê-se antes.
    select jsonb_agg(jsonb_build_object('id', x.id, 'responsavel_local', t.responsavel_local, 'traje', t.traje,
                                        'observacoes', t.observacoes, 'local', coalesce(t.local, a.local)))
      into v_vagas
      from (select e.referencia as id where e.original ? 'texto'
            union
            select y::uuid from jsonb_array_elements_text(coalesce(e.original -> 'copias', '[]') || coalesce(e.original -> 'locais', '[]')
                                                          || coalesce(e.original -> 'enderecos', '[]')) y) x
      left join privado.texto_da_vaga_ocultado t on t.vaga_id = x.id
      left join privado.endereco_da_vaga_ocultado a on a.vaga_id = x.id;
  end if;

  if not privado.devolver_conteudo(p_id) then
    return;
  end if;

  case e.conteudo
    when 'foto_perfil' then
      if exists (select 1 from privado.midia m where m.id = e.referencia and m.estado <> 'aprovada')
         and privado.arquivo_da_foto_existe(e.referencia) then
        v_fica := jsonb_build_object('foto', e.referencia);
      end if;

    when 'texto_perfil' then
      select jsonb_strip_nulls(jsonb_build_object(
               'apresentacao',   case when e.original ->> 'apresentacao' is distinct from p.apresentacao then e.original -> 'apresentacao' end,
               'onde_trabalhei', case when e.original ->> 'onde_trabalhei' is distinct from p.onde_trabalhei then e.original -> 'onde_trabalhei' end,
               'cursos',         case when e.original -> 'cursos' is distinct from to_jsonb(p.cursos) then e.original -> 'cursos' end,
               -- Cada campo do serviço por si: o que voltou não vai junto do que foi trocado.
               'servicos',       (select jsonb_object_agg(s.key, k.v)
                                    from jsonb_each(coalesce(e.original -> 'servicos', '{}')) s
                                    left join public.profissional_servico q on q.profissional_id = p.id and q.funcao_id::text = s.key
                                   cross join lateral (select jsonb_strip_nulls(jsonb_build_object(
                                          'descricao_pacote', case when q.descricao_pacote is distinct from s.value ->> 'descricao_pacote' then s.value -> 'descricao_pacote' end,
                                          'inclui',           case when q.inclui is distinct from s.value ->> 'inclui' then s.value -> 'inclui' end)) as v) k
                                   where k.v <> '{}')))
        into v_fica
        from (select e.referencia as id) r left join public.profissional p on p.id = r.id;

    when 'texto_vaga' then
      select jsonb_strip_nulls(jsonb_build_object(
               'vagas', (
                 select jsonb_agg(q.k order by q.k ->> 'id') from (
                   select jsonb_strip_nulls(jsonb_build_object(
                            'id', x -> 'id',
                            -- O que segue na guarda do texto ocultado à mão continua lá, e não se copia.
                            'responsavel_local', case when s.solto and v.responsavel_local is distinct from x ->> 'responsavel_local'
                                                       and not coalesce(x ->> 'responsavel_local', '') = any (c_marcas) then x -> 'responsavel_local' end,
                            'traje',             case when s.solto and v.traje is distinct from x ->> 'traje' then x -> 'traje' end,
                            'observacoes',       case when s.solto and v.observacoes is distinct from x ->> 'observacoes' then x -> 'observacoes' end,
                            'local',             case when s.sem_endereco and v.local is distinct from x ->> 'local'
                                                       and not coalesce(x ->> 'local', '') = any (c_marcas) then x -> 'local' end)) as k
                     from jsonb_array_elements(coalesce(v_vagas, '[]')) x
                     left join public.vaga v on v.id = (x ->> 'id')::uuid
                     cross join lateral (
                       select not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = (x ->> 'id')::uuid) as solto,
                              not exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = (x ->> 'id')::uuid and t.local is not null)
                              and not exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id = (x ->> 'id')::uuid) as sem_endereco) s
                 ) q where q.k ?| array['responsavel_local', 'traje', 'observacoes', 'local']),
               'eventos', (
                 select jsonb_agg(q.k order by q.k ->> 'id') from (
                   select jsonb_strip_nulls(jsonb_build_object('id', y -> 'id',
                            'nome',  case when ev.nome is distinct from y ->> 'nome' and not coalesce(y ->> 'nome', '') = any (c_marcas) then y -> 'nome' end,
                            'local', case when ev.local is distinct from y ->> 'local' and not coalesce(y ->> 'local', '') = any (c_marcas) then y -> 'local' end)) as k
                     from jsonb_array_elements(coalesce(e.original -> 'eventos',
                            case when e.original ? 'evento_nome' then jsonb_build_array(jsonb_build_object('id', e.original -> 'evento_id', 'nome', e.original -> 'evento_nome')) end,
                            '[]')) y
                     left join public.evento ev on ev.id = (y ->> 'id')::uuid
                 ) q where q.k ?| array['nome', 'local'])))
        into v_fica;

    when 'recado_chamada' then
      if e.original ? 'recado' and not exists (select 1 from public.chamada c where c.id = e.referencia and c.recado = e.original ->> 'recado') then
        v_fica := jsonb_build_object('recado', e.original -> 'recado');
      end if;

    when 'motivo_cancelamento' then
      if e.original ? 'motivo' and not exists (select 1 from public.ocorrencia o where o.id = e.referencia and o.motivo = e.original ->> 'motivo') then
        v_fica := jsonb_build_object('motivo', e.original -> 'motivo');
      end if;

    else
      null;
  end case;

  if v_fica <> '{}' then
    update privado.conteudo_escondido c set nao_voltou = v_fica where c.id = p_id;
  end if;
end $$;

-- Depois do prazo, o que ainda segura: contestação, outra denúncia sobre o mesmo conteúdo em análise ou ordem de autoridade.
create function privado.nao_voltou_segurado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case e.conteudo
           -- A foto não pergunta `retirada_ainda_presa`: esta própria guarda a seguraria para sempre.
           when 'foto_perfil' then privado.contestacao_pendente(e.id) or privado.pendencia_no_registro(e.id)
             or privado.foto_presa_a_denuncia(e.referencia) or privado.copia_de_caso_separado(e.referencia)
             or cardinality(privado.ordens_que_prendem('foto', e.referencia)) > 0
           else privado.retirada_ainda_presa(e.id)
             or exists (select 1 from jsonb_array_elements(coalesce(e.nao_voltou -> 'vagas', '[]')) x
                         where cardinality(privado.ordens_que_prendem('vaga', (x ->> 'id')::uuid)) > 0
                            or exists (select 1 from public.ocorrencia o cross join lateral privado.vagas_da_denuncia(o.id) d (id)
                                        where o.tipo = 'denuncia' and o.resolvido_em is null and d.id = (x ->> 'id')::uuid))
         end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- A leitura do original guardado, para reexaminar o caso. A foto se abre por `denuncia-foto`.
create function privado.operacao_ler_original(ocorrencia_id uuid, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      privado.conteudo_escondido%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = v_id;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = v_id::text order by e.escondido_em desc limit 1;
  end if;
  if v_e.id is null or (v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome')) then
    perform public.erro(404, 'nao_encontrado', 'original');
  end if;
  if privado.denuncia_separada(v_id) or privado.conteudo_separado(v_e.id)
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  perform privado.equipe_registrar(v_id, v_op, 'ver_original', v_motivo);
  return jsonb_build_object('ocorrencia_id', v_id, 'conteudo', v_e.conteudo, 'decidida_em', v_e.decidido_em,
           'guardado_ate_pelo_menos', privado.vence_o_original(v_e.decisao, v_e.decidido_em),
           'original', case when v_e.conteudo = 'nome' then jsonb_build_object('nome', v_e.original -> 'nome')
                            else v_e.nao_voltou - 'passou_em' end)
    || case when v_e.conteudo = 'foto_perfil' then jsonb_build_object('aviso', 'Para ver a foto, use denuncia-foto.') else '{}'::jsonb end;
end $$;

revoke execute on function privado.prazo_do_original(), privado.devolver_e_guardar(uuid), privado.nao_voltou_segurado(uuid),
  privado.operacao_ler_original(uuid, text, uuid) from public, anon, authenticated;

-- A violação confirmada depois leva o prazo das retiradas.
create function privado.vence_o_original(p_decisao text, p_decidido_em timestamptz)
returns timestamptz language sql stable set search_path to '' as $$
  select p_decidido_em + case when p_decisao = 'retirar' then interval '6 months' else privado.prazo_do_original() end
$$;

-- A autoridade validou a comunicação de crime sobre este conteúdo, neste caso ou em outro sobre a mesma peça.
create function privado.original_validado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
      join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia
      join privado.denuncia_detalhe d on d.escondido_id = r.id
      join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
     where e.id = p_escondido and g.marca = 'indicio' and g.comunicado_em is not null and g.validado_em is not null
       and not privado.falta_fim_no_conteudo(d.ocorrencia_id))
$$;

-- Passado o prazo de um guardado: apaga, a não ser que algo segure. Diz se apagou alguma coisa.
create function privado.apagar_nao_voltou(p_escondido uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  e        privado.conteudo_escondido%rowtype;
  v_presos jsonb;
begin
  select * into e from privado.conteudo_escondido c where c.id = p_escondido;
  -- A foto tem as guardas próprias do arquivo; no texto, a validação dispensa o prazo e não quem segura.
  if e.conteudo <> 'foto_perfil' or not privado.original_validado(e.id) then
    if privado.nao_voltou_segurado(e.id) then
      -- A primeira passagem fica anotada no que se guarda: depois dela não se abre contestação nova.
      update privado.conteudo_escondido c set nao_voltou = c.nao_voltou || jsonb_build_object('passou_em', privado.agora())
       where c.id = e.id and not c.nao_voltou ? 'passou_em';
      return false;
    end if;
    -- O nome de cada evento olha o que corre em qualquer vaga dele: fica só o que segura, e o resto sai.
    select jsonb_agg(x) into v_presos from jsonb_array_elements(coalesce(e.nao_voltou -> 'eventos', '[]')) x
     where privado.evento_com_pendencia((x ->> 'id')::uuid);
    if v_presos is not null then
      update privado.conteudo_escondido c
         set nao_voltou = jsonb_build_object('eventos', v_presos, 'passou_em', coalesce(c.nao_voltou -> 'passou_em', to_jsonb(privado.agora())))
       where c.id = e.id and c.nao_voltou - 'passou_em' is distinct from jsonb_build_object('eventos', v_presos);
      return found;
    end if;
  end if;
  update privado.conteudo_escondido c set nao_voltou = null, apagado_em = coalesce(c.apagado_em, privado.agora()) where c.id = e.id;
  return true;
end $$;

-- A reanálise da contestação concluiu que houve violação: o guardado passa à guarda de 6 meses, contados desta decisão, e quem
-- publicou recebe a decisão nova, que pode contestar.
create function privado.operacao_aceitar_contestacao(ocorrencia_id uuid, regra text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_regra  text := btrim(regra);
  v_op     uuid := operador_id;
  v_motivo text;
  v_e      privado.conteudo_escondido%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_regra is null or v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro') then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_motivo := privado.conferir_motivo_da_decisao(operacao_aceitar_contestacao.motivo, array[v_id]);
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = v_id for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = v_id::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  if v_e.id is null or v_e.decisao is distinct from 'manter'
     or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
    perform public.erro(409, 'sem_retirada_para_contestar');
  end if;
  if privado.conteudo_separado(v_e.id)
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  if not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  update privado.conteudo_escondido c
     set decisao = 'retirar', regra_aplicada = v_regra, decisao_motivo = v_motivo, decidido_em = privado.agora(), decidido_por = v_op,
         motivo_publico = false, email_decisao_em = null, aviso_de_apagamento_em = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  update privado.contestacao_da_retirada c set respondida_em = privado.agora(), respondida_por = v_op
   where c.escondido_id = v_e.id and c.respondida_em is null;
  -- O e-mail do nome é mandado à mão, como em toda decisão sobre ele.
  if v_e.conteudo <> 'nome' then
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e.id));
  end if;
  perform privado.equipe_registrar(v_id, v_op, 'contestacao_aceita', v_motivo);
  return jsonb_build_object('ocorrencia_id', v_id, 'decisao', 'retirar', 'regra', v_regra,
           'guardado_ate_pelo_menos', privado.agora() + interval '6 months', 'email_a_mao', v_e.conteudo = 'nome');
end $$;

revoke execute on function privado.vence_o_original(text, timestamptz), privado.original_validado(uuid),
  privado.apagar_nao_voltou(uuid), privado.operacao_aceitar_contestacao(uuid, text, text, uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     'perform privado.devolver_conteudo(v_e.id);',
     'perform privado.devolver_e_guardar(v_e.id);'),
    -- A foto guardada por este prazo não se apaga; a validada como crime segue a regra dela.
    ('privado.foto_guardada_por_decisao(uuid)',
     'and not privado.conteudo_validado(e.id))',
     $b$and not privado.conteudo_validado(e.id))
      or exists (select 1 from privado.conteudo_escondido g
                  where g.conteudo = 'foto_perfil' and g.referencia = p_midia and g.nao_voltou is not null and not privado.original_validado(g.id))$b$),
    -- O nome não se apaga nem se anota antes do prazo.
    ('privado.apagar_conteudo_retirado_vencido()',
     'if privado.nome_devolvido_segurado(e.id) then',
     $b$-- O validado como crime não espera o prazo; a violação confirmada depois leva os 6 meses, com aviso.
    continue when not privado.original_validado(e.id)
      and not (privado.vence_o_original(e.decisao, e.decidido_em) <= privado.agora()
               and (e.decisao = 'manter' or coalesce(e.aviso_de_apagamento_em <= privado.agora() - interval '7 days', false)));
    if privado.nome_devolvido_segurado(e.id) then$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     'return v_n;',
     $b$for e in select * from privado.conteudo_escondido c
            where c.nao_voltou is not null
              and (privado.original_validado(c.id)
                   or privado.vence_o_original(c.decisao, c.decidido_em) <= privado.agora()
                      and (c.decisao = 'manter' or c.aviso_de_apagamento_em <= privado.agora() - interval '7 days'))
            order by c.id for no key update skip locked loop
    v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;
  end loop;
  return v_n;$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     $a$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then$a$,
     $b$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome')
     and v_e.nao_voltou is null then$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     $a$if v_e.original ? 'passou_em' and not exists ($a$,
     $b$if (v_e.original ? 'passou_em' or coalesce(v_e.nao_voltou ? 'passou_em', false)) and not exists ($b$),
    ('privado.conteudo_ja_apagado(uuid)',
     'select not privado.original_existe(p_escondido)',
     $b$select not exists (select 1 from privado.conteudo_escondido g where g.id = p_escondido and g.nao_voltou is not null)
     and not privado.original_existe(p_escondido)$b$),
    -- Validado como crime, o que está guardado de um conteúdo mantido sai na hora.
    ('privado.apagar_original_validado(uuid)',
     $a$return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');$a$,
     $b$if not privado.original_validado(p_escondido)
       or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
      return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');
    end if;
    -- A validação dispensa o prazo, não quem segura: outro caso ou pedido de autoridade continuam valendo.
    if v_e.conteudo = 'nome' and privado.nome_devolvido_segurado(v_e.id)
       or v_e.conteudo not in ('nome', 'foto_perfil') and privado.nao_voltou_segurado(v_e.id) then
      return jsonb_build_object('apaga', false, 'porque', 'outro_caso_ou_ordem');
    end if;
    perform privado.apagar_conteudo_retirado_vencido();
    perform privado.soltar_fotos_guardadas_pelo_caso();
    return jsonb_build_object('apaga', true, 'o_que', case when v_e.conteudo = 'foto_perfil' then 'foto' else 'texto' end);$b$),
    -- O aviso de 7 dias antes, para o que passou a ser violação.
    ('privado.vigiar_contestacoes()',
     'return v_total;',
     $b$for v_c in
    select e.id, 'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo
      from privado.conteudo_escondido e
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = e.id order by o.criada_em, o.id limit 1) p on true
     where e.decisao = 'retirar' and e.devolvido_em is not null and e.aviso_de_apagamento_em is null
       and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')
       and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'
     for no key update of e skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'original_por_15_dias: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
