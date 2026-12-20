-- APLICAR o pacote de 19/12/2026 no real: uma transação só. Gerado por scripts/ensaio-pacote-real.sh --gerar;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa (sem escrever nada) se o banco não for o da `main`.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261219234000);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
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
  if to_regprocedure('privado.apagar_registros_de_aparelho_vencidos(integer)') is not null then
    raise exception 'recusado: a limpeza dos aparelhos já existe';
  end if;
end $guarda$;

-- ═══ supabase/migrations/20261127080000_preferencia_chamadas_aceita_chamadas_no_perfil.sql (byte a byte) ═══
-- TcZoKK7i: `privado.perfil_com_servicos` passa a montar `preferencia_chamadas` com `aceita_chamadas` e, quando ligado, `pendencias_para_busca`.
--
-- A definição vigente (20261107370000) montava `preferencia_chamadas` com 4 chaves. Só `definir_preferencia_chamadas` (20261116210000) mandava
-- `aceita_chamadas` e `pendencias_para_busca`, então quem ligava "Aceito chamadas diretas" reabria a tela (`meu_perfil_detalhado`) e a via
-- desligada, no iOS e no Android. O contrato `PreferenciaChamadas` declara os dois campos (`aceita_chamadas` ausente vale false).
--
-- Corpo de 20261107370000 com duas coisas a mais no objeto `preferencia_chamadas`: `'aceita_chamadas', coalesce(pref.aceita_chamadas, false)` e,
-- só com `aceita_chamadas` true, `pendencias_para_busca` (a mesma regra de `definir_preferencia_chamadas`). Assinatura, `language sql stable`,
-- `search_path` e permissões não mudam; sem linha de preferência o objeto continua ausente, como antes.
--
-- Quem chama a função: `meu_perfil_detalhado`, `atualizar_apresentacao_profissional`, `definir_servicos`, `definir_regioes_atendidas` (todas
-- devolvem o perfil do próprio profissional) e `privado.meus_dados` (a exportação do titular passa a trazer as duas chaves).
-- Função de `privado`: não toca a superfície pública do contrato.

create or replace function privado.perfil_com_servicos(prof public.profissional) returns jsonb
language sql stable set search_path = '' as $$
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
      'aceita_de', pref.aceita_de,
      -- "Aceito chamadas diretas" (0.2.88): a tela lê o que o `definir_preferencia_chamadas` gravou; ausente valeria false.
      'aceita_chamadas', coalesce(pref.aceita_chamadas, false)
    )
    -- `pendencias_para_busca` só vem com `aceita_chamadas` true: a mesma regra de `definir_preferencia_chamadas`.
    || case when coalesce(pref.aceita_chamadas, false)
         then jsonb_build_object('pendencias_para_busca', privado.pendencias_para_busca(pref.profissional_id))
         else '{}'::jsonb end)
    from public.profissional_preferencia_chamada pref
    where pref.profissional_id = prof.id),
    '{}'::jsonb
  )
$$;

-- ═══ supabase/migrations/20261127090000_detalhe_chamada_turno_id.sql (byte a byte) ═══
-- lWuOxMAQ: `public.detalhe_chamada` passa a devolver `turno_id` na chamada aceita (`ChamadaDetalhe.turno_id`, contrato 0.2.56).
--
-- O contrato declara `turno_id` em `ChamadaDetalhe`, mas o ramo `estado = 'aceita'` da definição vigente (20261109150000) só acrescentava
-- `local`, `ponto` e `responsavel_local`. Quem abre a chamada aceita (o "Ver turno" do app) ficava sem o turno que o aceite criou.
--
-- Corpo de 20261109150000 com uma consulta e uma chave a mais no ramo `aceita`: o turno da posição da vaga ocupada pelo profissional da
-- chamada, a mesma busca que `responder_chamada` faz ao devolver `turno_id`. Sem turno achado a chave não sai. Nos outros estados (aberta,
-- recusada, expirada, cancelada, encerrada) nada muda. Assinatura, `security definer set search_path = ''`, recusas e grants não mudam.
--
-- Não muda a superfície: o contrato já declara o campo.
-- contrato: corpo-sem-mudanca-de-superficie public.detalhe_chamada 0.2.121

create or replace function public.detalhe_chamada(chamada_id uuid)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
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
  v_turno_id    uuid;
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
    -- O turno que o aceite criou na posição da vaga (o mesmo `turno_id` que `responder_chamada` devolveu, 0.2.56).
    select t.id into v_turno_id
      from public.turno t
      join public.posicao pos on pos.id = t.posicao_id
     where pos.vaga_id = v_c.vaga_id and pos.profissional_id = v_c.profissional_id
     limit 1;
    v_res := v_res || jsonb_build_object(
      'local',             v_v.local,
      'ponto',             privado.ponto_em_json(v_v.ponto),
      'responsavel_local', v_v.responsavel_local
    ) || case when v_turno_id is not null then jsonb_build_object('turno_id', v_turno_id) else '{}'::jsonb end;
  end if;

  return v_res;
end $$;

comment on function public.detalhe_chamada(uuid) is
  'A chamada por inteiro (0.2.56), para as duas partes. A outra parte vem com foto_url/foto_id (0.2.54) quando as condições de perfil_publico valem. Na chamada aceita traz local, ponto, responsavel_local e turno_id.';

-- ═══ supabase/migrations/20261127130000_sair_da_equipe_exige_conta_ativa.sql (byte a byte) ═══
-- DlXntCMo: `public.sair_da_equipe` passa a recusar o token de conta encerrada ou anonimizada com 401 `nao_autenticado` (RF25).
--
-- O contrato promete o 401 para "token ... de conta já encerrada/anonimizada" (tabela de erros, RF25) e, nas operações de escrita, "token de conta encerrada
-- recebe 401 nao_autenticado". A definição de 20261109200000 não chamava `privado.exigir_conta_ativa()`. Aqui a chamada vem logo depois da conferência de
-- `auth.uid()`; o 403 `conta_suspensa` existente fica como está (`exigir_conta_ativa` dá o mesmo 403 à conta suspensa).
--
-- Corpo de 20261109200000 com um `perform` a mais. Assinatura, grants e comentário não mudam.

-- contrato: corpo-sem-mudanca-de-superficie public.sair_da_equipe 0.2.121
create or replace function public.sair_da_equipe(
  estabelecimento_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid             uuid := (select auth.uid());
  v_profissional_id uuid;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- RF25: token de conta encerrada ou anonimizada é 401 nao_autenticado (contrato, tabela de erros e 0.2.x "Token de conta encerrada").
  -- A conta suspensa segue com o 403 conta_suspensa logo abaixo.
  perform privado.exigir_conta_ativa();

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
end $$;

-- ═══ supabase/migrations/20261219192500_minhas_chamadas_cursor_do_ultimo_devolvido.sql (byte a byte) ═══
-- minhas_chamadas pulava uma chamada por página, para o profissional e para a casa.
--
-- O proximo_cursor era montado com o item limite+1, lido só para saber se havia mais e não devolvido, e a
-- página seguinte usa `<`: aquele item nunca aparecia. O cursor passa a apontar para o último item devolvido.
--
-- O formato do cursor não muda, então o já emitido continua aceito. Ele aponta para o item pulado e segue do
-- seguinte, como antes; recarregar a lista traz tudo.
--
-- Corpo copiado de 20261108070000, com só a mudança acima.

select set_config('lock_timeout', '2s', true);

-- contrato: corpo-sem-mudanca-de-superficie public.minhas_chamadas 0.2.124

create or replace function public.minhas_chamadas(
  estado text default null,
  cursor text default null,
  limite int default 20
)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid       uuid := (select auth.uid());
  v_perfil    text;
  v_prof_id   uuid;
  v_limite    int := coalesce(minhas_chamadas.limite, 20);
  v_cursor_ts timestamptz;
  v_cursor_id uuid;
  v_itens     jsonb := '[]'::jsonb;
  v_prox      text := null;
  v_ult_ts    timestamptz;
  v_ult_id    uuid;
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
        v_ult_ts := r.criada_em;
        v_ult_id := r.id;
      else
        v_prox := encode(convert_to(v_ult_ts::text || '#' || v_ult_id::text, 'UTF8'), 'base64');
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
        v_ult_ts := r.criada_em;
        v_ult_id := r.id;
      else
        v_prox := encode(convert_to(v_ult_ts::text || '#' || v_ult_id::text, 'UTF8'), 'base64');
      end if;
    end loop;
  end if;

  return jsonb_build_object('itens', v_itens, 'proximo_cursor', v_prox);
end $$;

-- ═══ supabase/migrations/20261219234000_apagar_registros_de_aparelho_vencidos.sql (byte a byte) ═══
-- Retenção dos registros de aparelho da entrada (ok do Cauê em 19/12/2026, com este limite):
--   · privado.dispositivos_confiaveis: apagado 30 dias depois de vencer (expira_em) ou de ser cancelado (revogado_em), o que vier primeiro;
--   · privado.desafios_dispositivo (o pedido de confirmação): apagado 30 dias depois de vencer ou de ser usado.
-- Não apaga conta, senha, sessão, perfil nem aparelho ainda lembrado, e não escreve em privado.sessoes_verificadas.
--
-- O aparelho com sessão viva ligada a ele fica. A FK sessoes_verificadas.dispositivo_id é `on delete set null`, e
-- privado.sessao_tem_dispositivo_verificado trata `dispositivo_id` nulo como verificado: apagar o aparelho vencido de
-- uma sessão que continua em auth.sessions a faria voltar de não verificada para verificada.
--
-- Volta: select cron.unschedule('apagar_registros_de_aparelho_vencidos'), drop function da função e
-- comment on table ... is null nas duas tabelas. A limpeza só apaga registro vencido; não há volta de dado.

select set_config('lock_timeout', '2s', true);

create function privado.apagar_registros_de_aparelho_vencidos(p_limite integer default 500)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_corte    timestamptz := privado.agora() - interval '30 days';
  v_lim      integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_alvo     uuid[];
  v_aparelhos integer;
  v_pedidos   integer;
  v_mantidos  integer;
begin
  -- 1. Escolhe e trava o lote. `least` ignora o nulo: sem revogação, vale o vencimento. O aparelho mantido por sessão
  --    viva fica fora do lote, para não ocupar o lugar de quem pode sair.
  v_alvo := array(
    select d.id
      from privado.dispositivos_confiaveis d
     where least(d.expira_em, d.revogado_em) <= v_corte
       and not exists (select 1 from privado.sessoes_verificadas sv
                         join auth.sessions s on s.id = sv.session_id
                        where sv.dispositivo_id = d.id)
     order by least(d.expira_em, d.revogado_em)
     limit v_lim
       for update of d skip locked
  );

  -- 2. Instrução nova, com retrato novo e as linhas já travadas: quem tenta gravar uma marca para um aparelho travado
  --    espera na FK, e a marca gravada antes da trava aparece aqui. Sem brecha entre a conferência e a exclusão.
  delete from privado.dispositivos_confiaveis d
   where d.id = any (v_alvo)
     and not exists (select 1 from privado.sessoes_verificadas sv
                       join auth.sessions s on s.id = sv.session_id
                      where sv.dispositivo_id = d.id);
  get diagnostics v_aparelhos = row_count;

  with alvo as (
    select p.id
      from privado.desafios_dispositivo p
     where least(p.expira_em, p.usado_em) <= v_corte
     order by least(p.expira_em, p.usado_em)
     limit v_lim
       for update skip locked
  )
  delete from privado.desafios_dispositivo p using alvo a where p.id = a.id;
  get diagnostics v_pedidos = row_count;

  select count(*)::integer into v_mantidos
    from privado.dispositivos_confiaveis d
   where least(d.expira_em, d.revogado_em) <= v_corte
     and exists (select 1 from privado.sessoes_verificadas sv
                   join auth.sessions s on s.id = sv.session_id
                  where sv.dispositivo_id = d.id);

  -- Só contagens: o pg_cron guarda "1 row", então o registro da rodada é esta linha no log do Postgres.
  raise log 'apagar_registros_de_aparelho_vencidos: dispositivos_apagados=% desafios_apagados=% dispositivos_mantidos_por_sessao=%',
    v_aparelhos, v_pedidos, v_mantidos;

  return jsonb_build_object(
    'dispositivos_apagados', v_aparelhos,
    'desafios_apagados', v_pedidos,
    'dispositivos_mantidos_por_sessao', v_mantidos
  );
end $$;

comment on function privado.apagar_registros_de_aparelho_vencidos(integer) is
  'Retenção (LGPD, ok do Cauê em 19/12/2026): apaga o aparelho confiável 30 dias depois de vencer ou de ser revogado, o que vier primeiro, e o pedido de confirmação 30 dias depois de vencer ou de ser usado. Aparelho com sessão viva em auth.sessions ligada a ele fica até a sessão acabar: a FK é on delete set null e sessao_tem_dispositivo_verificado trata dispositivo_id nulo como verificado, então apagá-lo faria a sessão não verificada voltar a ser verificada. Lote de 500 por tabela (teto 5000), diária no pg_cron. Devolve e registra no log só contagens.';
revoke all on function privado.apagar_registros_de_aparelho_vencidos(integer) from public, anon, authenticated;
grant execute on function privado.apagar_registros_de_aparelho_vencidos(integer) to service_role;

comment on table privado.dispositivos_confiaveis is
  'Aparelhos lembrados na entrada (hash do token, plataforma e datas). Retenção: apagado 30 dias depois de vencer ou de ser revogado, o que vier primeiro (privado.apagar_registros_de_aparelho_vencidos, diária); com sessão viva ligada a ele, só depois que a sessão acaba.';
comment on table privado.desafios_dispositivo is
  'Pedidos de confirmação de aparelho por código (guarda e-mail e hash do e-mail). Retenção: apagado 30 dias depois de vencer ou de ser usado (privado.apagar_registros_de_aparelho_vencidos, diária).';

-- Diária às 05:53 UTC, fora dos horários que já existem.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('apagar_registros_de_aparelho_vencidos')
      where exists (select 1 from cron.job where jobname = 'apagar_registros_de_aparelho_vencidos');
    perform cron.schedule(
      'apagar_registros_de_aparelho_vencidos',
      '53 5 * * *',
      'select privado.apagar_registros_de_aparelho_vencidos()'
    );
  end if;
end $$;

-- ═══ histórico ═══
insert into supabase_migrations.schema_migrations (version, name, statements) values
  ('20261127080000', 'preferencia_chamadas_aceita_chamadas_no_perfil', array['aplicada pelo pacote de 19/12/2026']),
  ('20261127090000', 'detalhe_chamada_turno_id', array['aplicada pelo pacote de 19/12/2026']),
  ('20261127130000', 'sair_da_equipe_exige_conta_ativa', array['aplicada pelo pacote de 19/12/2026']),
  ('20261219192500', 'minhas_chamadas_cursor_do_ultimo_devolvido', array['aplicada pelo pacote de 19/12/2026']),
  ('20261219234000', 'apagar_registros_de_aparelho_vencidos', array['aplicada pelo pacote de 19/12/2026']);

-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.
do $confere$ begin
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
  if (select count(*) from cron.job where jobname = 'apagar_registros_de_aparelho_vencidos' and active) <> 1 then
    raise exception 'recusado: o job da limpeza não ficou agendado';
  end if;
end $confere$;
notify pgrst, 'reload schema';
commit;
