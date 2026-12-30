-- Caso com criança ou adolescente, parte 2: comunicado, validado e o fim da guarda.
--   * Com indício, a equipe registra a comunicação à autoridade (data e canal) e depois a validação (data).
--   * A guarda acaba no que vier por último: 6 meses depois da comunicação, ou a validação. Sem validação, nunca solta.
--   * Validado, o conteúdo é retirado e o caso encerrado, sem avisar ninguém. A guarda continua até o fim, também com o caso
--     encerrado: dados do aviso, cópias da conta excluída e o que mais a apuração guarda.
--   * O nome e o e-mail de quem publicou passam a ser guardados desde a separação, se a conta for excluída.

alter table privado.guarda_menor
  add column comunicado_em date,
  add column canal         text,
  add column validado_em   date;

-- O último dia da guarda do caso, ou nulo enquanto não há como saber. Vale para todas as denúncias do mesmo conteúdo.
create function privado.fim_da_guarda_menor(p_ocorrencia uuid)
returns date language sql stable security definer set search_path to '' as $$
  select max(greatest((g.comunicado_em + interval '6 months')::date, g.validado_em))
    from privado.guarda_menor g
    join privado.denuncia_detalhe d on d.ocorrencia_id = g.ocorrencia_id
   where g.validado_em is not null
     and (g.ocorrencia_id = p_ocorrencia
          or d.escondido_id = (select x.escondido_id from privado.denuncia_detalhe x where x.ocorrencia_id = p_ocorrencia))
$$;

create function privado.guarda_menor_presa(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.denuncia_separada(p_ocorrencia)
         and coalesce(privado.fim_da_guarda_menor(p_ocorrencia) >= (privado.agora() at time zone 'America/Sao_Paulo')::date, true)
$$;
revoke execute on function privado.fim_da_guarda_menor(uuid), privado.guarda_menor_presa(uuid) from public, anon, authenticated;

create function privado.operacao_registrar_comunicacao(ocorrencia_id uuid, em date, canal text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := ocorrencia_id;
  v_em    date := em;
  v_canal text := btrim(canal);
  v_op    uuid := operador_id;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_em is null or v_em > (privado.agora() at time zone 'America/Sao_Paulo')::date then
    perform public.erro(422, 'campo_invalido', 'em');
  end if;
  if v_canal is null or length(v_canal) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'canal');
  end if;
  -- Depois de validada, a comunicação não muda.
  update privado.guarda_menor g
     set comunicado_em = v_em, canal = v_canal,
         historico = g.historico || jsonb_build_object('comunicado_em', v_em, 'canal', v_canal, 'por', v_op, 'quando', privado.agora())
   where g.ocorrencia_id = v_id and g.marca = 'indicio' and g.validado_em is null;
  if not found then
    perform public.erro(409, 'sem_indicio_a_comunicar');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'comunicado_em', v_em);
end $$;

create function privado.operacao_registrar_validacao(ocorrencia_id uuid, em date, operador_id uuid)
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
  if exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null) then
    select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = v_id;
    perform set_config('privado.guarda_menor', 'on', true);
    if v_e.id is not null and v_e.decisao is null then
      perform privado.aplicar_decisao(v_id, 'retirar', 'aparece na foto uma criança ou um adolescente', v_op,
        array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
               where d.escondido_id = v_e.id and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    else
      perform privado.operacao_encerrar_denuncia(v_id, 'Guarda: a autoridade validou a comunicação.', v_op);
    end if;
    perform set_config('privado.guarda_menor', '', true);
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'validado_em', v_em, 'guarda_ate', privado.fim_da_guarda_menor(v_id));
end $$;

revoke execute on function privado.operacao_registrar_comunicacao(uuid, date, text, uuid), privado.operacao_registrar_validacao(uuid, date, uuid)
  from public, anon, authenticated;
grant  execute on function privado.operacao_registrar_comunicacao(uuid, date, text, uuid), privado.operacao_registrar_validacao(uuid, date, uuid)
  to service_role;

-- O que faz os prazos de quem avisou esperarem: a ordem de autoridade e a guarda do caso, agora com fim.
create or replace function privado.aviso_sem_conta_guardado(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(privado.o_que_prende_a_ocorrencia(p_ocorrencia) in ('ordem', 'sem_guarda'), false) or privado.guarda_menor_presa(p_ocorrencia)
$$;

-- A guarda da apuração também segura o caso separado já encerrado, até o fim da guarda dele.
create or replace function privado.casos_em_apuracao()
returns table (prende uuid, caso uuid) language sql stable security definer set search_path to '' as $$
  select o.id, o.id from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
  union
  select o.id, o.id from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and o.resolvido_em is not null and d.separada_em is not null and privado.guarda_menor_presa(o.id)
  union
  select c.id, d.id
    from public.ocorrencia c
    join public.ocorrencia d on d.tipo = 'denuncia'
     and (d.usuario_id = c.usuario_id
          or exists (select 1 from public.vaga v where v.estabelecimento_id = d.estabelecimento_id and v.publicado_por = c.usuario_id))
   where c.tipo = 'contestacao' and c.resolvido_em is null
$$;

-- O alerta do indício sem comunicação, o nome e o e-mail de quem publicou no caso separado, e a marca que não desce depois de
-- comunicada.
do $troca$
declare
  t record;
  v_def text;
begin
  for t in select * from (values
    ('privado.casos_que_prendem(text,uuid)', 'where (p_origem = ''ocorrencia'' and o.id = p_id)',
     E'where (p_origem = ''ocorrencia'' and o.id = p_id)\n      or (p_origem in (''nome'', ''email'') and o.usuario_id = p_id and privado.denuncia_separada(o.id))'),
    ('privado.vigiar_guarda_menor()', 'select count(*) into v_sem',
     E'-- Há indício e ainda não se comunicou: de hora em hora, com o prazo de 12 horas.\n  for v_c in select g.marcado_em, ''caso_separado_comunicar_'' || left(replace(g.ocorrencia_id::text, ''-'', ''''), 8) as codigo\n               from privado.guarda_menor g where g.marca = ''indicio'' and g.comunicado_em is null loop\n    v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object(''prazo'',\n                 to_char((v_c.marcado_em + interval ''12 hours'') at time zone ''America/Sao_Paulo'', ''DD/MM HH24:MI'')))::int;\n  end loop;\n  select count(*) into v_sem')
  ,
    ('privado.operacao_marcar_menor(uuid,text,text,uuid)',
     'if v_marca <> ''indicio'' and exists (select 1 from privado.conteudo_escondido e where e.id = v_e and e.decisao is not null) then',
     'if v_marca <> ''indicio'' and (v_antes.comunicado_em is not null or exists (select 1 from privado.conteudo_escondido e where e.id = v_e and e.decisao is not null)) then')
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
