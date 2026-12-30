-- Caso separado: ajustes da guarda (partes 1 e 2 e dos registros de acesso).
--   * O conteúdo é julgado inteiro: o que um caso dele não permite, os outros não fazem, e a guarda só acaba quando todos têm fim.
--   * O autor do conteúdo é gravado na separação, direto, também com a conta excluída.
--   * A saída sem indício vale para foto e texto, com o motivo do e-mail escolhido entre três textos aprovados.
--   * A comunicação tem data conferida e comando de correção. O alerta avisa quando um indício é baixado.
--   * A denúncia encerrada sem marca sai do banco no prazo de sempre.

-- ── 1. O autor do conteúdo ────────────────────────────────────────────────────
alter table privado.denuncia_detalhe add column autor_do_conteudo uuid;
comment on column privado.denuncia_detalhe.autor_do_conteudo is
  'No caso separado, a conta que publicou o conteúdo, gravada na separação. Sem chave estrangeira: vale depois de a conta ser excluída.';

create function privado.autor_do_conteudo(p_ocorrencia uuid, p_conteudo text, p_vaga uuid, p_escondido uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(
    -- Já escondido: direto da peça.
    (select case e.conteudo
              when 'foto_perfil' then (select m.dono_usuario_id from privado.midia m where m.id = e.referencia)
              when 'texto_perfil' then (select p.usuario_id from public.profissional p where p.id = e.referencia)
              when 'texto_vaga' then (select v.publicado_por from public.vaga v where v.id = e.referencia)
              when 'recado_chamada' then (select c.criada_por from public.chamada c where c.id = e.referencia)
              when 'motivo_cancelamento' then (select x.autor_id from public.ocorrencia x where x.id = e.referencia)
            end
       from privado.conteudo_escondido e where e.id = p_escondido),
    -- Ainda não escondido: pelo que o caso aponta.
    (select case p_conteudo
              when 'texto_vaga' then (select v.publicado_por from public.vaga v where v.id = p_vaga)
              when 'recado_chamada' then (select c.criada_por from public.chamada c where c.id = o.chamada_id)
              when 'foto_perfil' then (select m.dono_usuario_id from privado.midia m
                                        where m.tipo = 'foto_perfil'
                                          and (m.id = o.midia_id
                                               or (o.midia_id is null and (m.estabelecimento_id = o.estabelecimento_id
                                                     or (m.estabelecimento_id is null and m.dono_usuario_id = o.usuario_id))))
                                        order by (m.estado = 'aprovada') desc, m.atualizado_em desc limit 1)
            end
       from public.ocorrencia o where o.id = p_ocorrencia),
    (select o.usuario_id from public.ocorrencia o where o.id = p_ocorrencia))
$$;

create function privado.gravar_autor_do_conteudo()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  -- Enquanto nada foi escondido, o perfil do caso ainda pode mudar. Escondido, o autor é o da peça e não muda mais.
  if tg_op = 'INSERT' or new.escondido_id is null or new.autor_do_conteudo is null
     or new.escondido_id is distinct from old.escondido_id then
    new.autor_do_conteudo := privado.autor_do_conteudo(new.ocorrencia_id, new.conteudo, new.vaga_id, new.escondido_id);
  end if;
  return new;
end $$;
create trigger denuncia_detalhe_grava_autor before insert or update on privado.denuncia_detalhe
  for each row when (new.separada_em is not null) execute function privado.gravar_autor_do_conteudo();
update privado.denuncia_detalhe set separada_em = separada_em where separada_em is not null;

-- ── 2. O conteúdo inteiro ─────────────────────────────────────────────────────
create function privado.casos_do_conteudo(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select p_ocorrencia
  union
  select d.ocorrencia_id from privado.denuncia_detalhe d
   where d.escondido_id = (select x.escondido_id from privado.denuncia_detalhe x where x.ocorrencia_id = p_ocorrencia)
$$;

-- Algum caso separado do conteúdo ainda sem como ter fim: indício sem validação, decisão esperada, ou aberto sem marca de indício.
create function privado.falta_fim_no_conteudo(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.casos_do_conteudo(p_ocorrencia) c (id)
      join public.ocorrencia o on o.id = c.id
      join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
      left join privado.guarda_menor g on g.ocorrencia_id = c.id
     where d.separada_em is not null
       and case g.marca when 'indicio' then g.validado_em is null
                        when 'sem_indicio' then g.aviso_decisao is null
                        else o.resolvido_em is null end)
$$;

create or replace function privado.fim_da_guarda_menor(p_ocorrencia uuid)
returns date language sql stable security definer set search_path to '' as $$
  select case when privado.falta_fim_no_conteudo(p_ocorrencia) then null else (
    select max(greatest((g.comunicado_em + interval '6 months')::date, g.validado_em))
      from privado.guarda_menor g
     where g.validado_em is not null and g.ocorrencia_id in (select c.id from privado.casos_do_conteudo(p_ocorrencia) c (id))) end
$$;

create or replace function privado.guarda_menor_presa(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.denuncia_separada(p_ocorrencia)
         and (privado.falta_fim_no_conteudo(p_ocorrencia)
              or coalesce(privado.fim_da_guarda_menor(p_ocorrencia) >= (privado.agora() at time zone 'America/Sao_Paulo')::date, false))
$$;
revoke execute on function privado.autor_do_conteudo(uuid, text, uuid, uuid), privado.gravar_autor_do_conteudo(),
  privado.casos_do_conteudo(uuid), privado.falta_fim_no_conteudo(uuid) from public, anon, authenticated;

-- ── 3. A marca ────────────────────────────────────────────────────────────────
-- A marca vale para a separação em que foi feita: separado de novo, o caso precisa ser olhado outra vez.
create function privado.caso_olhado(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.guarda_menor g join privado.denuncia_detalhe d on d.ocorrencia_id = g.ocorrencia_id
                  where g.ocorrencia_id = p_ocorrencia and g.marcado_em >= d.separada_em)
$$;
revoke execute on function privado.caso_olhado(uuid) from public, anon, authenticated;

drop function privado.operacao_marcar_menor(uuid, text, text, uuid);
create function privado.operacao_marcar_menor(ocorrencia_id uuid, marca text, motivo text, operador_id uuid, aviso text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_marca  text := marca;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_aviso  text := aviso;
  v_e      privado.conteudo_escondido%rowtype;
  v_antes  privado.guarda_menor%rowtype;
  v_texto  text;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_marca is null or v_marca not in ('nao_menor', 'sem_indicio', 'indicio') then
    perform public.erro(422, 'campo_invalido', 'marca');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if (v_marca = 'sem_indicio') <> (v_aviso is not null) or v_aviso not in ('foto', 'dados', 'trabalho') then
    perform public.erro(422, 'campo_invalido', 'aviso');
  end if;
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if not privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_nao_separado');
  end if;
  select * into v_antes from privado.guarda_menor g where g.ocorrencia_id = v_id;
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
  -- Comunicado, ou já retirado como de criança ou adolescente: daí só se sobe para "há indício".
  if v_marca <> 'indicio' and (v_antes.comunicado_em is not null or v_e.decisao is not null) then
    perform public.erro(409, 'conteudo_ja_decidido');
  end if;
  -- Há indício em outro caso do mesmo conteúdo: o conteúdo é de indício.
  if v_marca <> 'indicio' and exists (select 1 from privado.guarda_menor g
                                       where g.marca = 'indicio' and g.ocorrencia_id <> v_id
                                         and g.ocorrencia_id in (select c.id from privado.casos_do_conteudo(v_id) c (id))) then
    perform public.erro(409, 'use_indicio');
  end if;
  if v_marca = 'sem_indicio' then
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id) where privado.motivo_do_caso(c.id) = 'conteudo_intimo') then
      perform public.erro(409, 'use_indicio');
    end if;
    if v_e.id is null or v_e.devolvido_em is not null or v_e.conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada') then
      perform public.erro(409, 'sem_texto_aprovado');
    end if;
    if (v_aviso = 'foto') <> (v_e.conteudo = 'foto_perfil') then
      perform public.erro(422, 'campo_invalido', 'aviso');
    end if;
    -- Os três textos aprovados. Não repetem nome nem escola.
    v_texto := case v_aviso when 'foto' then 'aparece na foto uma criança ou um adolescente'
                            when 'dados' then 'o texto traz dados de uma criança ou de um adolescente'
                            else 'o texto fala de uma pessoa com menos de 18 anos trabalhando' end;
    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
      array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    perform set_config('privado.guarda_menor', '', true);
  end if;
  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (v_id, v_marca, v_op, privado.agora(), v_motivo)
  on conflict on constraint guarda_menor_pkey do update
    set marca = excluded.marca, marcado_por = excluded.marcado_por, marcado_em = excluded.marcado_em, motivo = excluded.motivo,
        aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null,
        historico = g.historico || (to_jsonb(v_antes) - 'historico' - 'ocorrencia_id');
  if v_antes.marca = 'indicio' and v_marca <> 'indicio' then
    perform privado.emitir_alerta('caso_separado_baixado_' || left(replace(v_id::text, '-', ''), 8), 1);
  end if;
  if v_marca = 'nao_menor' then
    -- O conteúdo só é solto quando todos os casos separados dele foram olhados.
    if exists (select 1 from privado.casos_do_conteudo(v_id) c (id)
                 join privado.denuncia_detalhe d on d.ocorrencia_id = c.id
                 left join privado.guarda_menor g on g.ocorrencia_id = c.id
                where d.separada_em is not null and (g.marca is distinct from 'nao_menor' or not privado.caso_olhado(c.id))) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'esperando_outro_caso', true);
    end if;
    -- Com retirada ligada a este caso, quem libera precisa dizer a regra: a marca fica, e falta o "liberar".
    if exists (select 1 from privado.retiradas_ligadas(v_id)) then
      return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca, 'falta_liberar_com_regra', true);
    end if;
    perform privado.operacao_liberar_com_regra(v_id, v_motivo, v_op, 'sem-retirada');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca);
end $$;
revoke execute on function privado.operacao_marcar_menor(uuid, text, text, uuid, text) from public, anon, authenticated;
grant  execute on function privado.operacao_marcar_menor(uuid, text, text, uuid, text) to service_role;

create or replace function privado.operacao_decidir_aviso_menor(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_dec    text := decisao;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      uuid;
  v_outras uuid[];
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_dec is null or v_dec not in ('nao_comunicar', 'comunicar') then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  -- Não comunicar solta o conteúdo inteiro: nenhum outro caso dele pode ter indício ou decisão pendente.
  if v_dec = 'nao_comunicar' and exists (
       select 1 from privado.guarda_menor g
        where g.ocorrencia_id <> v_id and g.ocorrencia_id in (select c.id from privado.casos_do_conteudo(v_id) c (id))
          and (g.marca = 'indicio' or (g.marca = 'sem_indicio' and g.aviso_decisao is null))) then
    perform public.erro(409, 'outro_caso_no_conteudo');
  end if;
  update privado.guarda_menor g set aviso_decisao = v_dec, aviso_decidido_em = privado.agora(), aviso_decidido_por = v_op
   where g.ocorrencia_id = v_id and g.marca = 'sem_indicio' and g.aviso_decisao is null;
  if not found then
    perform public.erro(409, 'sem_aviso_esperando');
  end if;
  if v_dec = 'comunicar' then
    update privado.guarda_menor g set marca = 'indicio', historico = g.historico || jsonb_build_object('marca', 'sem_indicio', 'marcado_por', g.marcado_por,
             'marcado_em', g.marcado_em, 'motivo', g.motivo), marcado_por = v_op, marcado_em = privado.agora(), motivo = v_motivo
     where g.ocorrencia_id = v_id;
    return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'indicio');
  end if;
  select d.escondido_id into v_e from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  v_outras := array(select c.id from privado.casos_do_conteudo(v_id) c (id));
  -- Solta só o aviso da retirada. O "liberar" comum mandaria também o de "escondemos".
  update privado.denuncia_detalhe d set separada_em = null where d.ocorrencia_id = any (v_outras);
  update privado.conteudo_escondido e set aviso_liberado_em = coalesce(e.aviso_liberado_em, privado.agora()) where e.id = v_e;
  -- Um envio só para os dois lados: quem publicou e cada um que avisou.
  perform pgmq.send('email', m.corpo)
     from (select jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e) as corpo
           union all
           select jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', x) from unnest(v_outras) x) m;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'sem_indicio', 'aviso', 'solto');
end $$;

-- ── 4. A comunicação e a validação ────────────────────────────────────────────
create function privado.conferir_data_da_comunicacao(p_ocorrencia uuid, p_em date)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_em is null or p_em > (privado.agora() at time zone 'America/Sao_Paulo')::date
     or p_em < (select (o.criada_em at time zone 'America/Sao_Paulo')::date from public.ocorrencia o where o.id = p_ocorrencia) then
    perform public.erro(422, 'campo_invalido', 'em');
  end if;
end $$;

create or replace function privado.operacao_registrar_comunicacao(ocorrencia_id uuid, em date, canal text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := ocorrencia_id;
  v_em    date := em;
  v_canal text := btrim(canal);
  v_op    uuid := operador_id;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  perform privado.conferir_data_da_comunicacao(v_id, v_em);
  if v_canal is null or length(v_canal) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'canal');
  end if;
  -- Uma vez. Data errada se acerta por operacao_corrigir_comunicacao.
  update privado.guarda_menor g
     set comunicado_em = v_em, canal = v_canal,
         historico = g.historico || jsonb_build_object('comunicado_em', v_em, 'canal', v_canal, 'por', v_op, 'quando', privado.agora())
   where g.ocorrencia_id = v_id and g.marca = 'indicio' and g.comunicado_em is null;
  if not found then
    perform public.erro(409, 'sem_indicio_a_comunicar');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'comunicado_em', v_em);
end $$;

create function privado.operacao_corrigir_comunicacao(ocorrencia_id uuid, em date, canal text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_em     date := em;
  v_canal  text := btrim(canal);
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  perform privado.conferir_data_da_comunicacao(v_id, v_em);
  if v_canal is null or length(v_canal) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'canal');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  -- O fim da guarda é calculado na hora: corrigida a data, ele muda junto.
  update privado.guarda_menor g
     set comunicado_em = v_em, canal = v_canal,
         historico = g.historico || jsonb_build_object('corrigido_de', g.comunicado_em, 'comunicado_em', v_em, 'canal', v_canal,
                                                       'motivo', v_motivo, 'por', v_op, 'quando', privado.agora())
   where g.ocorrencia_id = v_id and g.comunicado_em is not null and (g.validado_em is null or v_em <= g.validado_em);
  if not found then
    perform public.erro(409, 'sem_comunicacao_a_corrigir');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'comunicado_em', v_em, 'guarda_ate', privado.fim_da_guarda_menor(v_id));
end $$;
revoke execute on function privado.conferir_data_da_comunicacao(uuid, date), privado.operacao_corrigir_comunicacao(uuid, date, text, text, uuid)
  from public, anon, authenticated;
grant  execute on function privado.operacao_corrigir_comunicacao(uuid, date, text, text, uuid) to service_role;

create or replace function privado.operacao_registrar_validacao(ocorrencia_id uuid, em date, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid := ocorrencia_id;
  v_em date := em;
  v_op uuid := operador_id;
  v_e  privado.conteudo_escondido%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  update privado.guarda_menor g
     set validado_em = v_em, historico = g.historico || jsonb_build_object('validado_em', v_em, 'por', v_op, 'quando', privado.agora())
   where g.ocorrencia_id = v_id and g.marca = 'indicio' and g.validado_em is null
     and v_em >= g.comunicado_em and v_em <= (privado.agora() at time zone 'America/Sao_Paulo')::date;
  if not found then
    perform public.erro(409, 'sem_comunicacao_a_validar');
  end if;
  -- Outro caso do mesmo conteúdo ainda sem fim: nada é retirado nem encerrado, e o conteúdo segue guardado.
  if privado.falta_fim_no_conteudo(v_id) then
    return jsonb_build_object('ocorrencia_id', v_id, 'validado_em', v_em, 'esperando_outro_caso', true);
  end if;
  if exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
    select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
    perform set_config('privado.guarda_menor', 'on', true);
    if v_e.id is not null and v_e.decisao is null then
      -- Motivo interno: no caso separado nada vai a quem publicou.
      perform privado.aplicar_decisao(v_id, 'retirar',
        case when v_e.conteudo = 'foto_perfil' then 'aparece na foto uma criança ou um adolescente'
             else 'o texto traz dados de uma criança ou de um adolescente' end, v_op,
        array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
               where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    else
      perform privado.operacao_encerrar_denuncia(v_id, 'Guarda: a autoridade validou a comunicação.', v_op);
    end if;
    perform set_config('privado.guarda_menor', '', true);
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'validado_em', v_em, 'guarda_ate', privado.fim_da_guarda_menor(v_id));
end $$;

-- ── 5. Os registros de quem publicou ──────────────────────────────────────────
create or replace function privado.cuidar_guarda_dos_registros()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_c     record;
  v_ate   timestamptz;
  v_total integer := 0;
begin
  for v_c in select o.id, d.autor_do_conteudo as conta, privado.falta_fim_no_conteudo(o.id) as falta, privado.fim_da_guarda_menor(o.id) as fim
               from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
              where o.tipo = 'denuncia' and d.separada_em is not null loop
    continue when v_c.conta is null;
    -- Sem como ter fim: um ano adiante, renovado quando faltam seis meses. Sem caso a guardar: acaba agora.
    v_ate := case when v_c.falta then v_agora + interval '12 months'
                  else coalesce((v_c.fim + 1)::timestamp at time zone 'America/Sao_Paulo', v_agora) end;
    if not exists (select 1 from privado.registro_acesso_guarda g
                    where g.so_registros and g.referencia = v_c.id::text and g.usuario_id = v_c.conta) then
      continue when v_ate <= v_agora;
      insert into privado.registro_acesso_guarda (usuario_id, desde, ate, referencia, so_registros)
      values (v_c.conta, v_agora, v_ate, v_c.id::text, true);
    else
      update privado.registro_acesso_guarda g set ate = greatest(v_ate, g.desde + interval '1 second')
       where g.so_registros and g.referencia = v_c.id::text and g.usuario_id = v_c.conta
         and case when v_c.falta then g.ate < v_agora + interval '6 months'
                  when v_c.fim is null then g.ate > v_agora
                  else g.ate <> greatest(v_ate, g.desde + interval '1 second') end;
      continue when not found;
    end if;
    v_total := v_total + 1;
  end loop;

  -- Caso liberado, ou autor que mudou: aquela guarda acaba e vale o prazo comum.
  update privado.registro_acesso_guarda g set ate = greatest(v_agora, g.desde + interval '1 second')
   where g.so_registros and g.ate > v_agora
     and not exists (select 1 from privado.denuncia_detalhe d
                      where d.ocorrencia_id::text = g.referencia and d.separada_em is not null and d.autor_do_conteudo = g.usuario_id);
  return v_total;
end $$;

-- ── 6. Trocas pontuais, cada uma conferida ────────────────────────────────────
do $troca$
declare
  t record;
  v_def text;
begin
  for t in select * from (values
    ('privado.casos_que_prendem(text,uuid)',
     'and o.usuario_id = p_id and privado.denuncia_separada(o.id))',
     'and exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = o.id and d.autor_do_conteudo = p_id) and privado.denuncia_separada(o.id))'),
    -- O "liberar" de sempre não solta caso separado sem marca quando isso mandaria o "escondemos".
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     E'perform public.erro(409, ''caso_com_marca'');\n    end if;',
     E'perform public.erro(409, ''caso_com_marca'');\n    end if;\n    if privado.denuncia_separada(v_id) and v_e.id is not null and v_e.decisao is null and v_e.email_escondido_em is null\n       and exists (select 1 from privado.casos_do_conteudo(v_id) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id\n                    where d.separada_em is not null and not privado.caso_olhado(c.id)) then\n      perform public.erro(409, ''marque_antes'');\n    end if;'),
    -- Um erro na guarda não derruba os outros alertas: fica isolado, e a equipe é avisada.
    ('privado.vigiar_guarda_menor()',
     'perform privado.cuidar_guarda_dos_registros();',
     E'begin\n    perform privado.cuidar_guarda_dos_registros();\n  exception when others then\n    raise warning ''guarda dos registros falhou (%)'', sqlstate;\n    v_total := v_total + privado.emitir_alerta(''caso_separado_guarda_falhou'', 1)::int;\n  end;'),
    ('privado.verificar_saude()',
     'v_alertas := v_alertas + privado.vigiar_guarda_menor();',
     E'begin\n    v_alertas := v_alertas + privado.vigiar_guarda_menor();\n  exception when others then\n    raise warning ''vigilância do caso separado falhou (%)'', sqlstate;\n    v_alertas := v_alertas + privado.emitir_alerta(''caso_separado_guarda_falhou'', 1)::int;\n  end;')
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
