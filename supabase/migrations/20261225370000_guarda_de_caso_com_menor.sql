-- Caso com criança ou adolescente, parte 1: a marca do caso separado e a espera pela decisão sobre o aviso a quem publicou.
--   * A marca tem três saídas: não é menor (o caso é liberado), sem indício (o conteúdo é retirado e ninguém é avisado até a
--     decisão) e há indício (segue separado).
--   * Na saída sem indício o caso continua separado: é a separação que segura os e-mails, num lugar só. Decidido "não comunicar",
--     o caso é solto e sai o aviso da retirada, aos dois lados, uma vez. O de "escondemos" não sai.
--   * A equipe é avisada do caso sem marca e da decisão que passa de 12 horas. O alerta leva só o protocolo curto e o prazo.

create table privado.guarda_menor (
  ocorrencia_id    uuid primary key references public.ocorrencia (id) on delete cascade,
  marca            text not null,
  marcado_por      uuid not null,
  marcado_em       timestamptz not null,
  motivo           text not null,
  aviso_decisao text,
  aviso_decidido_em      timestamptz,
  aviso_decidido_por     uuid,
  historico        jsonb not null default '[]'
);
comment on table privado.guarda_menor is
  'A marca do caso com criança ou adolescente: qual, quem, quando e por quê, com o histórico. marca: nao_menor, sem_indicio, indicio.';
alter table privado.guarda_menor enable row level security;
revoke all on privado.guarda_menor from public, anon, authenticated, service_role;

create function privado.operacao_marcar_menor(ocorrencia_id uuid, marca text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_marca  text := marca;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_e      uuid;
  v_antes  privado.guarda_menor%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_marca is null or v_marca not in ('nao_menor', 'sem_indicio', 'indicio') then
    perform public.erro(422, 'campo_invalido', 'marca');
  end if;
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
  select * into v_antes from privado.guarda_menor g where g.ocorrencia_id = v_id;
  select d.escondido_id into v_e from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  -- Já retirado como de criança ou adolescente: daí só se sobe para "há indício".
  if v_marca <> 'indicio' and exists (select 1 from privado.conteudo_escondido e where e.id = v_e and e.decisao is not null) then
    perform public.erro(409, 'conteudo_ja_decidido');
  end if;
  if v_marca = 'sem_indicio' then
    -- Imagem íntima de menor não tem esta saída, e o motivo aprovado fala de foto.
    if privado.motivo_do_caso(v_id) = 'conteudo_intimo'
       or not exists (select 1 from privado.conteudo_escondido e where e.id = v_e and e.conteudo = 'foto_perfil' and e.devolvido_em is null) then
      perform public.erro(409, 'use_indicio');
    end if;
    perform set_config('privado.guarda_menor', 'on', true);
    perform privado.aplicar_decisao(v_id, 'retirar', 'aparece na foto uma criança ou um adolescente', v_op,
      array(select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
             where d.escondido_id = v_e and o.resolvido_em is null and o.id <> v_id), false, 'crianca');
    perform set_config('privado.guarda_menor', '', true);
  end if;
  insert into privado.guarda_menor as g (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
  values (v_id, v_marca, v_op, privado.agora(), v_motivo)
  on conflict on constraint guarda_menor_pkey do update
    set marca = excluded.marca, marcado_por = excluded.marcado_por, marcado_em = excluded.marcado_em, motivo = excluded.motivo,
        aviso_decisao = null, aviso_decidido_em = null, aviso_decidido_por = null,
        historico = g.historico || (to_jsonb(v_antes) - 'historico' - 'ocorrencia_id');
  -- Não é menor: o caso segue o caminho comum, pelo "liberar" de sempre, que solta o que estava segurado.
  if v_marca = 'nao_menor' then
    perform privado.operacao_liberar_com_regra(v_id, v_motivo, v_op, 'sem-retirada');
  end if;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', v_marca);
end $$;

create function privado.operacao_decidir_aviso_menor(ocorrencia_id uuid, decisao text, motivo text, operador_id uuid)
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
  v_outras := array(select d.ocorrencia_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_id or d.escondido_id = v_e);
  -- Solta só o aviso da retirada. O "liberar" comum mandaria também o de "escondemos".
  update privado.denuncia_detalhe d set separada_em = null where d.ocorrencia_id = any (v_outras);
  update privado.conteudo_escondido e set aviso_liberado_em = coalesce(e.aviso_liberado_em, privado.agora()) where e.id = v_e;
  perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e));
  perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', x)) from unnest(v_outras) x;
  return jsonb_build_object('ocorrencia_id', v_id, 'marca', 'sem_indicio', 'aviso', 'solto');
end $$;

revoke execute on function privado.operacao_marcar_menor(uuid, text, text, uuid), privado.operacao_decidir_aviso_menor(uuid, text, text, uuid)
  from public, anon, authenticated;
grant  execute on function privado.operacao_marcar_menor(uuid, text, text, uuid), privado.operacao_decidir_aviso_menor(uuid, text, text, uuid)
  to service_role;

-- Caso sem marca: um alerta por dia. Decisão esperada: às 12 horas e, depois das 24, de hora em hora. Nada sai sozinho.
create function privado.vigiar_guarda_menor()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_c     record;
  v_sem   integer;
begin
  for v_c in select g.ocorrencia_id, g.marcado_em, 'caso_separado_prazo_' || left(replace(g.ocorrencia_id::text, '-', ''), 8) as codigo
               from privado.guarda_menor g
              where g.marca = 'sem_indicio' and g.aviso_decisao is null and g.marcado_em <= v_agora - interval '12 hours' loop
    if v_c.marcado_em <= v_agora - interval '24 hours'
       or not exists (select 1 from privado.alerta_emitido a where a.codigo = v_c.codigo and a.ultimo_em >= v_c.marcado_em + interval '12 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('prazo',
                   to_char((v_c.marcado_em + interval '24 hours') at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI')))::int;
    end if;
  end loop;
  select count(*) into v_sem from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.tipo = 'denuncia' and d.separada_em <= v_agora - interval '12 hours'
     and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id);
  if v_sem > 0 and not exists (select 1 from privado.alerta_emitido a
                                where a.codigo = 'caso_separado_sem_marca' and a.ultimo_em > v_agora - interval '24 hours') then
    v_total := v_total + privado.emitir_alerta('caso_separado_sem_marca', v_sem)::int;
  end if;
  return v_total;
end $$;
revoke execute on function privado.vigiar_guarda_menor() from public, anon, authenticated;

-- Trocas pontuais, cada uma conferida. A recusa do caso separado e o gatilho de encerramento abrem só para a retirada sem indício,
-- dentro da própria transação dela.
do $troca$
declare
  t record;
  v_def text;
  c_fora constant text := ' and coalesce(current_setting(''privado.guarda_menor'', true), '''') <> ''on''';
begin
  for t in select * from (values
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     E'if privado.denuncia_separada(v_id) then\n    perform public.erro(409, ''caso_separado'');',
     E'if privado.denuncia_separada(v_id)' || c_fora || E' then\n    perform public.erro(409, ''caso_separado'');'),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     'and v_e.aviso_liberado_em is null then', 'and v_e.aviso_liberado_em is null' || c_fora || ' then'),
    ('privado.denuncia_exige_decisao()',
     'if privado.denuncia_separada(new.id) then', 'if privado.denuncia_separada(new.id)' || c_fora || ' then'),
    -- O "liberar" de sempre não passa por cima da marca: soltaria o aviso antes da decisão, ou um caso com indício.
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     'update privado.denuncia_detalhe d set separada_em = null, vista_em',
     E'if exists (select 1 from privado.guarda_menor g join privado.denuncia_detalhe x on x.ocorrencia_id = g.ocorrencia_id\n                where (g.ocorrencia_id = v_id or x.escondido_id = v_e.id)\n                  and (g.marca = ''indicio'' or g.marca = ''sem_indicio'' and g.aviso_decisao is null)) then\n      perform public.erro(409, ''caso_com_marca'');\n    end if;\n    update privado.denuncia_detalhe d set separada_em = null, vista_em'),
    ('privado.verificar_saude()',
     'v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();',
     E'v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();\n  v_alertas := v_alertas + privado.vigiar_guarda_menor();')
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
