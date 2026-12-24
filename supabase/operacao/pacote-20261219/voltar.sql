-- VOLTAR o pacote de 19/12/2026: devolve as quatro funções ao corpo da `main`, tira a limpeza dos aparelhos e as cinco
-- versões do histórico. Uma transação só; só roda no estado que o aplicar.sql deixou. Registro que a limpeza já
-- apagou não volta. Gerado por scripts/ensaio-pacote-real.sh --gerar; não edite à mão.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261219234000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261219234000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 261
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261127080000','20261127090000','20261127130000','20261219192500','20261219234000')) <> 5 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261219234000, 261 versões, 5 do pacote)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.perfil_com_servicos(public.profissional)')) is distinct from 'e81b0d95af76416f555477879b27f94e' then
    raise exception 'recusado: o corpo de privado.perfil_com_servicos(public.profissional) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.detalhe_chamada(uuid)')) is distinct from '45087275d75aa7d8d11bcd8867af4c06' then
    raise exception 'recusado: o corpo de public.detalhe_chamada(uuid) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.sair_da_equipe(uuid)')) is distinct from '442c42846555f8340ba5b2cb9de5dd89' then
    raise exception 'recusado: o corpo de public.sair_da_equipe(uuid) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.minhas_chamadas(text,text,integer)')) is distinct from 'a2207bed97e0fd599c2a013d5d3bf6aa' then
    raise exception 'recusado: o corpo de public.minhas_chamadas(text,text,integer) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.apagar_registros_de_aparelho_vencidos(integer)')) is distinct from '83bf519452bb17cbb11f3ab1048f2b4d' then
    raise exception 'recusado: o corpo de privado.apagar_registros_de_aparelho_vencidos(integer) não é o esperado';
  end if;
end $guarda$;

-- ═══ privado.perfil_com_servicos(public.profissional) ═══
CREATE OR REPLACE FUNCTION privado.perfil_com_servicos(prof public.profissional)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select public.perfil_profissional_em_json(prof) || jsonb_build_object(
  'apresentacao', prof.apresentacao, 'onde_trabalhei', prof.onde_trabalhei, 'experiencia_faixa', prof.experiencia_faixa,
  'cursos', to_jsonb(coalesce(prof.cursos, '{}'::text[])), 'idiomas', to_jsonb(coalesce(prof.idiomas, '{}'::text[])),
  'atende_todo_df', prof.atende_todo_df,
  'regioes', coalesce((select jsonb_agg(to_jsonb(r) order by r.id) from public.profissional_regiao pr
    join public.regiao_administrativa r on r.id = pr.regiao_id where pr.profissional_id = prof.id), '[]'::jsonb),
  'servicos', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(s) - array['profissional_id','funcao_id','extras','atualizado_em']) ||
    jsonb_build_object('funcao', to_jsonb(f) - 'ativo', 'especialidades', coalesce((select jsonb_agg(to_jsonb(e) order by e.nome)
      from public.profissional_servico_especialidade se join public.especialidade e on e.id = se.especialidade_id
      where se.profissional_id = s.profissional_id and se.funcao_id = s.funcao_id), '[]'::jsonb)) order by f.nome)
    from public.profissional_servico s join public.funcao f on f.id = s.funcao_id
    where s.profissional_id = prof.id), '[]'::jsonb))
  || coalesce(
    (select jsonb_build_object('preferencia_chamadas', jsonb_build_object(
      'aceita_de_quem_ja_trabalhou', pref.aceita_de_quem_ja_trabalhou,
      'pausado_ate', pref.pausado_ate,
      'antecedencia_minima_h', pref.antecedencia_minima_h,
      'aceita_de', pref.aceita_de
    ))
    from public.profissional_preferencia_chamada pref
    where pref.profissional_id = prof.id),
    '{}'::jsonb
  )
$function$;
comment on function privado.perfil_com_servicos(public.profissional) is null;

-- ═══ public.detalhe_chamada(uuid) ═══
CREATE OR REPLACE FUNCTION public.detalhe_chamada(chamada_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid         uuid := (select auth.uid());
  v_c           public.chamada%rowtype;
  v_v           public.vaga%rowtype;
  v_f           public.funcao%rowtype;
  v_e           public.estabelecimento%rowtype;
  v_prof        public.profissional%rowtype;
  v_eh_prof     boolean := false;
  v_eh_membro   boolean := false;
  v_dist_m      double precision;
  v_faixa       text := null;
  v_conta_nova  boolean;
  v_outra_parte jsonb;
  v_res         jsonb;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  if not coalesce((select rec.ligado from privado.recurso rec where rec.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;
  -- Conta anonimizada (excluída) é 401 e suspensa é 403, pela mesma porta das outras RPCs (RF25,
  -- RN13). O JWT pode seguir válido depois da exclusão: a recusa tem de vir do banco.
  perform privado.exigir_conta_ativa();
  if detalhe_chamada.chamada_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'chamada_id');
  end if;

  select * into v_c from public.chamada where id = detalhe_chamada.chamada_id;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;

  select * into v_v from public.vaga where id = v_c.vaga_id;
  select * into v_f from public.funcao where id = v_v.funcao_id;
  select * into v_e from public.estabelecimento where id = v_c.estabelecimento_id;
  select * into v_prof from public.profissional where id = v_c.profissional_id;

  if v_prof.usuario_id = v_uid then v_eh_prof := true; end if;
  if privado.eh_membro(v_c.estabelecimento_id) then v_eh_membro := true; end if;

  -- Apenas as partes autorizadas e sem bloqueio mútuo (RF26)
  if (not v_eh_prof and not v_eh_membro)
     or privado.bloqueado_com_estabelecimento(v_prof.usuario_id, v_c.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Conta nova se estabelecimento não tem turnos cumpridos/verificados
  v_conta_nova := not exists (
    select 1 from public.turno t
      join public.posicao pos on pos.id = t.posicao_id
      join public.vaga vg on vg.id = pos.vaga_id
     where vg.estabelecimento_id = v_c.estabelecimento_id
       and pos.estado = 'cumprida'
       and t.verificacao = 'verificado'
  );

  if v_eh_prof then
    v_outra_parte := privado.estabelecimento_publico(v_c.estabelecimento_id)
                     || privado.foto_de_perfil_projecao(null, v_c.estabelecimento_id, v_uid);
    if v_prof.ponto_base is not null and v_v.ponto is not null then
      v_dist_m := extensions.st_distance(v_prof.ponto_base, v_v.ponto);
      if v_dist_m <= 5000 then v_faixa := 'ate_5_km';
      elsif v_dist_m <= 15000 then v_faixa := 'de_5_a_15_km';
      else v_faixa := 'mais_de_15_km'; end if;
    end if;
  else
    v_outra_parte := privado.perfil_publico_profissional(v_c.profissional_id)
                     || privado.foto_de_perfil_projecao(v_c.profissional_id, null, v_uid);
  end if;

  v_res := jsonb_build_object(
    'id',                     v_c.id,
    'vaga_id',                v_c.vaga_id,
    'profissional_id',        v_c.profissional_id,
    'estabelecimento_id',     v_c.estabelecimento_id,
    'estado',                 v_c.estado,
    'recado',                 v_c.recado,
    'motivo_recusa',          v_c.motivo_recusa,
    'expira_em',              v_c.expira_em,
    'respondida_em',          v_c.respondida_em,
    'criada_em',              v_c.criada_em,
    'funcao',                 jsonb_build_object('id', v_f.id, 'nome', v_f.nome, 'categoria', v_f.categoria),
    'inicio_em',              v_v.inicio_em,
    'fim_em',                 v_v.fim_em,
    'valor_centavos',         v_v.valor_centavos,
    'outra_parte',            v_outra_parte,
    'tipo_estabelecimento',   v_e.tipo,
    'conta_nova',             v_conta_nova,
    'regiao_administrativa',  v_v.regiao_administrativa,
    'distancia_faixa',        v_faixa,
    'inclui_refeicao',        v_v.inclui_refeicao,
    'inclui_transporte',      v_v.inclui_transporte,
    'exige_material_proprio', v_v.exige_material_proprio
  );

  -- Endereço e ponto só liberados com estado = 'aceita' (RN36). Nunca telefone.
  if v_c.estado = 'aceita' then
    v_res := v_res || jsonb_build_object(
      'local',             v_v.local,
      'ponto',             privado.ponto_em_json(v_v.ponto),
      'responsavel_local', v_v.responsavel_local
    );
  end if;

  return v_res;
end $function$;
comment on function public.detalhe_chamada(uuid) is 'A chamada por inteiro (0.2.56), para as duas partes. A outra parte vem com foto_url/foto_id (0.2.54) quando as condições de perfil_publico valem.';

-- ═══ public.sair_da_equipe(uuid) ═══
CREATE OR REPLACE FUNCTION public.sair_da_equipe(estabelecimento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid             uuid := (select auth.uid());
  v_profissional_id uuid;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  if exists (select 1 from public.usuario u where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  -- RN25: apenas o próprio profissional pode pedir sua autoexclusão da equipe
  v_profissional_id := privado.meu_profissional_id();
  if v_profissional_id is null then
    perform public.erro(403, 'sem_permissao');
  end if;

  if sair_da_equipe.estabelecimento_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'estabelecimento_id');
  end if;

  if not exists (
    select 1
      from public.equipe_confianca ec
     where ec.estabelecimento_id = sair_da_equipe.estabelecimento_id
       and ec.profissional_id = v_profissional_id
  ) then
    perform public.erro(422, 'campo_invalido', 'estabelecimento_id');
  end if;

  -- Remove a ligação sem penalidade nem aviso à casa (RN16, LGPD art. 18)
  delete from public.equipe_confianca ec
   where ec.estabelecimento_id = sair_da_equipe.estabelecimento_id
     and ec.profissional_id = v_profissional_id;

  return jsonb_build_object();
end $function$;
comment on function public.sair_da_equipe(uuid) is 'Profissional sai voluntariamente da equipe de confiança de um estabelecimento (LGPD art. 18, direito de autoexclusão). Sem penalidade nem aviso à casa.';

-- ═══ public.minhas_chamadas(text,text,integer) ═══
CREATE OR REPLACE FUNCTION public.minhas_chamadas(estado text DEFAULT NULL::text, cursor text DEFAULT NULL::text, limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid       uuid := (select auth.uid());
  v_perfil    text;
  v_prof_id   uuid;
  v_limite    int := coalesce(minhas_chamadas.limite, 20);
  v_cursor_ts timestamptz;
  v_cursor_id uuid;
  v_itens     jsonb := '[]'::jsonb;
  v_prox      text := null;
  r           record;
  v_cont      int := 0;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  if not coalesce((select rec.ligado from privado.recurso rec where rec.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;
  -- Conta anonimizada (excluída) é 401 e suspensa é 403, pela mesma porta das outras RPCs (RF25,
  -- RN13). O JWT pode seguir válido depois da exclusão: a recusa tem de vir do banco.
  perform privado.exigir_conta_ativa();

  select perfil into v_perfil from public.usuario where id = v_uid;
  if v_perfil is null then perform public.erro(404, 'nao_encontrado'); end if;

  if v_limite < 1 or v_limite > 20 then
    perform public.erro(422, 'campo_invalido', 'limite');
  end if;

  if minhas_chamadas.estado is not null
     and minhas_chamadas.estado not in ('aberta', 'aceita', 'recusada', 'expirada', 'cancelada', 'encerrada') then
    perform public.erro(422, 'campo_invalido', 'estado');
  end if;

  if minhas_chamadas.cursor is not null then
    begin
      v_cursor_ts := (split_part(convert_from(decode(minhas_chamadas.cursor, 'base64'), 'UTF8'), '#', 1))::timestamptz;
      v_cursor_id := (split_part(convert_from(decode(minhas_chamadas.cursor, 'base64'), 'UTF8'), '#', 2))::uuid;
    exception when others then
      perform public.erro(422, 'cursor_invalido');
    end;
    if v_cursor_ts is null or v_cursor_id is null then
      perform public.erro(422, 'cursor_invalido');
    end if;
  end if;

  if v_perfil = 'profissional' then
    select id into v_prof_id from public.profissional where usuario_id = v_uid;
    for r in
      select c.*, v.funcao_id, v.inicio_em, v.fim_em, v.valor_centavos, f.nome as funcao_nome, f.categoria as funcao_categoria
        from public.chamada c
        join public.vaga v on v.id = c.vaga_id
        join public.funcao f on f.id = v.funcao_id
       where c.profissional_id = v_prof_id
         and (minhas_chamadas.estado is null or c.estado = minhas_chamadas.estado)
         and not privado.bloqueado_com_estabelecimento(v_uid, c.estabelecimento_id)
         and (v_cursor_ts is null or (c.criada_em, c.id) < (v_cursor_ts, v_cursor_id))
       order by c.criada_em desc, c.id desc
       limit (v_limite + 1)
    loop
      v_cont := v_cont + 1;
      if v_cont <= v_limite then
        v_itens := v_itens || jsonb_build_array(
          jsonb_build_object(
            'id',                 r.id,
            'vaga_id',            r.vaga_id,
            'profissional_id',    r.profissional_id,
            'estabelecimento_id', r.estabelecimento_id,
            'estado',             r.estado,
            'recado',             r.recado,
            'motivo_recusa',      r.motivo_recusa,
            'expira_em',          r.expira_em,
            'respondida_em',      r.respondida_em,
            'criada_em',          r.criada_em,
            'funcao',             jsonb_build_object('id', r.funcao_id, 'nome', r.funcao_nome, 'categoria', r.funcao_categoria),
            'inicio_em',          r.inicio_em,
            'fim_em',             r.fim_em,
            'valor_centavos',     r.valor_centavos,
            'outra_parte',        privado.estabelecimento_publico(r.estabelecimento_id)
          )
        );
      else
        v_prox := encode(convert_to(r.criada_em::text || '#' || r.id::text, 'UTF8'), 'base64');
      end if;
    end loop;
  else
    -- Contratante: chamadas das casas de que é membro
    for r in
      select c.*, v.funcao_id, v.inicio_em, v.fim_em, v.valor_centavos, f.nome as funcao_nome, f.categoria as funcao_categoria
        from public.chamada c
        join public.vaga v on v.id = c.vaga_id
        join public.funcao f on f.id = v.funcao_id
        join public.membro_estabelecimento me on me.estabelecimento_id = c.estabelecimento_id
       where me.usuario_id = v_uid
         and (minhas_chamadas.estado is null or c.estado = minhas_chamadas.estado)
         and not privado.bloqueado_com_estabelecimento(privado.usuario_do_profissional(c.profissional_id), c.estabelecimento_id)
         and (v_cursor_ts is null or (c.criada_em, c.id) < (v_cursor_ts, v_cursor_id))
       order by c.criada_em desc, c.id desc
       limit (v_limite + 1)
    loop
      v_cont := v_cont + 1;
      if v_cont <= v_limite then
        v_itens := v_itens || jsonb_build_array(
          jsonb_build_object(
            'id',                 r.id,
            'vaga_id',            r.vaga_id,
            'profissional_id',    r.profissional_id,
            'estabelecimento_id', r.estabelecimento_id,
            'estado',             r.estado,
            'recado',             r.recado,
            'motivo_recusa',      r.motivo_recusa,
            'expira_em',          r.expira_em,
            'respondida_em',      r.respondida_em,
            'criada_em',          r.criada_em,
            'funcao',             jsonb_build_object('id', r.funcao_id, 'nome', r.funcao_nome, 'categoria', r.funcao_categoria),
            'inicio_em',          r.inicio_em,
            'fim_em',             r.fim_em,
            'valor_centavos',     r.valor_centavos,
            'outra_parte',        privado.perfil_publico_profissional(r.profissional_id)
          )
        );
      else
        v_prox := encode(convert_to(r.criada_em::text || '#' || r.id::text, 'UTF8'), 'base64');
      end if;
    end loop;
  end if;

  return jsonb_build_object('itens', v_itens, 'proximo_cursor', v_prox);
end $function$;
comment on function public.minhas_chamadas(text,text,integer) is '0.2.56. Lista as chamadas recebidas (profissional) ou enviadas (contratante) paginadas por cursor opaco (RN46).';

-- ═══ limpeza dos aparelhos ═══
select cron.unschedule('apagar_registros_de_aparelho_vencidos') where exists (select 1 from cron.job where jobname = 'apagar_registros_de_aparelho_vencidos');
drop function privado.apagar_registros_de_aparelho_vencidos(integer);
comment on table privado.dispositivos_confiaveis is null;
comment on table privado.desafios_dispositivo is null;
delete from supabase_migrations.schema_migrations where version in ('20261127080000','20261127090000','20261127130000','20261219192500','20261219234000');

do $confere$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261215100000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 256
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261127080000','20261127090000','20261127130000','20261219192500','20261219234000')) <> 0 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261215100000, 256 versões, 0 do pacote)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.perfil_com_servicos(public.profissional)')) is distinct from '010630e7cd5f17f4e65e2a58e0a24b21' then
    raise exception 'recusado: o corpo de privado.perfil_com_servicos(public.profissional) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.detalhe_chamada(uuid)')) is distinct from '87182fc3e11588c8a09d7e18854076ed' then
    raise exception 'recusado: o corpo de public.detalhe_chamada(uuid) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.sair_da_equipe(uuid)')) is distinct from '62e24e7458eaf7ae32ec686f13b3d763' then
    raise exception 'recusado: o corpo de public.sair_da_equipe(uuid) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('public.minhas_chamadas(text,text,integer)')) is distinct from 'efa5a78ae498632d0095df10a8b3e009' then
    raise exception 'recusado: o corpo de public.minhas_chamadas(text,text,integer) não é o esperado';
  end if;
end $confere$;
notify pgrst, 'reload schema';
commit;
