-- Caso separado: o que precisa estar no servidor antes de o caso separado ir ao real.
--   * "Não comunicar" não solta caso separado do mesmo conteúdo que ninguém olhou.
--   * Denúncia repetida sobre conteúdo já decidido se liga ao caso decidido e se encerra, sem marcar indício de novo.
--     A de imagem íntima não se liga a caso "sem indício": é mais grave, e segue como "indício".
--   * Conteúdo retirado por decisão comum não obriga a marcar indício no aviso que chega depois.
--   * Caso separado em aberto se decide seja qual for o motivo da denúncia.
--   * Corrigir a data da comunicação para antes avisa a equipe.
--   * Suspender uma conta com caso separado avisa quem opera.

comment on table privado.guarda_menor is
  'A marca do caso com criança ou adolescente: qual, quem, quando e por quê, com o histórico. marca: nao_menor, sem_indicio, indicio, repetido (mesmo conteúdo de um caso já decidido).';

-- ── 1. O repetido ─────────────────────────────────────────────────────────────
create function privado.operacao_encerrar_repetido(ocorrencia_id uuid, caso_id uuid, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_caso   uuid := caso_id;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_texto  text;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  perform privado.exigir_equipe_sem_relacao(v_op, v_caso);
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  perform 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if not privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_nao_separado');
  end if;
  if privado.caso_olhado(v_id) then
    perform public.erro(409, 'caso_com_marca');
  end if;
  -- Só se liga a um caso decidido: comunicado, ou retirado como "sem indício".
  if v_caso = v_id or not exists (select 1 from privado.guarda_menor g
                                   where g.ocorrencia_id = v_caso
                                     and (g.marca = 'sem_indicio' or (g.marca = 'indicio' and g.comunicado_em is not null))) then
    perform public.erro(409, 'caso_sem_decisao', 'caso_id');
  end if;
  -- Imagem íntima é mais grave que o caso "sem indício": não entra como repetida dele.
  if privado.motivo_do_caso(v_id) = 'conteudo_intimo'
     and exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = v_caso and g.marca = 'sem_indicio') then
    perform public.erro(409, 'use_indicio');
  end if;
  -- O mesmo conteúdo, e não outro da mesma conta.
  if not exists (select 1 from privado.denuncia_detalhe r join privado.denuncia_detalhe k on k.escondido_id = r.escondido_id
                  where r.ocorrencia_id = v_id and k.ocorrencia_id = v_caso) then
    perform public.erro(409, 'conteudo_diferente', 'caso_id');
  end if;

  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (v_id, 'repetido', v_op, privado.agora(), v_motivo)
  on conflict on constraint guarda_menor_pkey do update
    set marca = excluded.marca, marcado_por = excluded.marcado_por, marcado_em = excluded.marcado_em, motivo = excluded.motivo,
        historico = g.historico || (to_jsonb(g) - 'historico' - 'ocorrencia_id');

  v_texto := 'Caso repetido, ligado ao caso ' || v_caso || ': ' || v_motivo;
  if exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.operacao_encerrar_denuncia(v_id, v_texto, v_op);
    perform set_config('privado.guarda_menor', '', true);
  else
    insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
    values ('suporte', v_op, 'Denúncia ' || v_id || '. ' || v_texto, privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'repetido', 'caso_id', v_caso);
end $$;
revoke execute on function privado.operacao_encerrar_repetido(uuid, uuid, text, uuid) from public, anon, authenticated;
grant  execute on function privado.operacao_encerrar_repetido(uuid, uuid, text, uuid) to service_role;

-- ── 2. A data corrigida para antes ────────────────────────────────────────────
create or replace function privado.operacao_corrigir_comunicacao(ocorrencia_id uuid, em date, canal text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_em     date := em;
  v_canal  text := btrim(canal);
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_antes  date;
  v_fim    date;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  perform privado.conferir_data_da_comunicacao(v_id, v_em);
  if v_canal is null or length(v_canal) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'canal');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select g.comunicado_em into v_antes from privado.guarda_menor g where g.ocorrencia_id = v_id for no key update;
  v_fim := privado.fim_da_guarda_menor(v_id);
  -- O fim da guarda é calculado na hora: corrigida a data, ele muda junto.
  update privado.guarda_menor g
     set comunicado_em = v_em, canal = v_canal,
         historico = g.historico || jsonb_build_object('corrigido_de', g.comunicado_em, 'comunicado_em', v_em, 'canal', v_canal,
                                                       'motivo', v_motivo, 'por', v_op, 'quando', privado.agora())
   where g.ocorrencia_id = v_id and g.comunicado_em is not null and (g.validado_em is null or v_em <= g.validado_em);
  if not found then
    perform public.erro(409, 'sem_comunicacao_a_corrigir');
  end if;
  -- A guarda encurtou, ou vai encurtar quando vier a validação: a equipe confere.
  if privado.fim_da_guarda_menor(v_id) < v_fim or (v_fim is null and v_em < v_antes) then
    perform privado.emitir_alerta('caso_separado_prazo_menor_' || left(replace(v_id::text, '-', ''), 8), 1);
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'comunicado_em', v_em, 'guarda_ate', privado.fim_da_guarda_menor(v_id));
end $$;

-- ── 3. A suspensão ────────────────────────────────────────────────────────────
create function privado.conta_com_caso_separado(p_conta uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                  where d.separada_em is not null and (d.autor_do_conteudo = p_conta or o.usuario_id = p_conta))
$$;
revoke execute on function privado.conta_com_caso_separado(uuid) from public, anon, authenticated;
grant  execute on function privado.conta_com_caso_separado(uuid) to service_role;

-- ── 4. Trocas pontuais, cada uma conferida ────────────────────────────────────
do $troca$
declare
  t record;
  v_def text;
begin
  for t in select * from (values
    ('privado.operacao_decidir_aviso_menor(uuid,text,text,uuid)',
     'update privado.guarda_menor g set aviso_decisao = v_dec,',
     E'-- "Não comunicar" solta tudo do conteúdo: cada caso separado dele precisa ter sido olhado.\n  if v_dec = ''nao_comunicar'' and exists (\n       select 1 from privado.casos_do_conteudo(v_id) c (id) join privado.denuncia_detalhe d on d.ocorrencia_id = c.id\n        where d.separada_em is not null and not privado.caso_olhado(c.id)) then\n    perform public.erro(409, ''outro_caso_no_conteudo'');\n  end if;\n  update privado.guarda_menor g set aviso_decisao = v_dec,'),
    -- O repetido de caso comunicado e ainda não validado se encerra com o conteúdo sem decisão: quem o segura é o outro caso.
    ('privado.denuncia_exige_decisao()',
     'if privado.denuncia_espera_decisao(new.id) then',
     'if privado.denuncia_espera_decisao(new.id) and coalesce(current_setting(''privado.guarda_menor'', true), '''') <> ''on'' then'),
    -- Só a retirada feita como de criança ou adolescente obriga a subir para "indício". A decisão comum deixa as outras saídas.
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     'if v_marca <> ''indicio'' and (v_antes.comunicado_em is not null or v_e.decisao is not null) then',
     E'if v_marca <> ''indicio'' and (v_antes.comunicado_em is not null or (v_e.decisao is not null\n       and (v_e.regra_aplicada = ''crianca''\n            or exists (select 1 from privado.retiradas() t where t.retirada = v_e.id and t.classificacao = ''crianca'')))) then'),
    -- "Sem indício" sobre o que já saiu: a retirada comum continua como está, sem nova decisão.
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     $antes$    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
      array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    perform set_config('privado.guarda_menor', '', true);$antes$,
     $depois$    if v_e.decisao is distinct from 'retirar' then
    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.aplicar_decisao(v_id, 'retirar', v_texto, v_op,
      array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    perform set_config('privado.guarda_menor', '', true);
    end if;$depois$),
    -- "Não é menor" sobre conteúdo com decisão comum: o caso deixa de ser separado, e a decisão fica como estava.
    ('privado.operacao_marcar_menor(uuid,text,text,uuid,text)',
     'if exists (select 1 from privado.retiradas_ligadas(v_id)) then',
     E'if v_e.decisao is not null then\n      perform set_config(''frila.regra_na_liberacao'', v_id::text, true);\n      perform privado.operacao_separar_denuncia(v_id, v_motivo, v_op, false);\n      perform set_config(''frila.regra_na_liberacao'', '''', true);\n      return jsonb_build_object(''ocorrencia_id'', v_id, ''marca'', v_marca, ''decisao_anterior'', v_e.decisao);\n    end if;\n    if exists (select 1 from privado.retiradas_ligadas(v_id)) then')
    ,
    -- Caso separado em aberto se decide seja qual for o motivo: a marca e a validação podem retirar o conteúdo.
    ('privado.denuncia_se_decide(uuid)',
     'select privado.motivo_urgente(privado.motivo_do_caso(o.id))',
     'select (d.separada_em is not null and o.resolvido_em is null) or privado.motivo_urgente(privado.motivo_do_caso(o.id))')
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
