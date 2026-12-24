-- supabase/operacao/voltar-guarda-nada-se-perde.sql
--
-- A volta da migração 20261224255000. Vai ao servidor como migração nova, nunca à mão. Gerada a partir das funções da 20261224254000.
--
-- Sempre: a cópia volta a funcionar como na 20261224254000 (sem pendência), e o evento, o convite e a foto da casa deixam de entrar.
-- O que já está pendente ou guardado NÃO se apaga aqui. Se houver pendência, ou cópia de evento, convite ou foto, ficam a tabela da
-- pendência, a tentativa diária e as regras que prendem essas peças, até acabarem. Sem nada disso, o banco fica como na 20261224254000.
-- Pode rodar de novo quando acabarem. A conferência de relação com o caso, a contagem das pendências e o filtro das listas de chamadas
-- só saem nesse segundo momento. A chamada que espera uma pendência continua esperando.
-- Esta volta APAGA as duas colunas de contagem das conferências já feitas (pendentes_antigas e casos_ocultos): esses números das
-- conferências antigas se perdem. As conferências em si (operador, data, casos abertos, cópias, casos antigos) ficam.
-- Se a 20261225130000 (corte e conferência atrasada) estiver no banco, volte antes a dela.
-- Se a 20261225120000 (#840, a ordem sobre a vaga prende a ocorrência) estiver no banco, esta volta recria as funções da
-- 254000 e TIRA o alvo de vaga da ocorrência (o conserto do #840). Reaplique a 20261225120000 depois, numa migração nova.

select set_config('lock_timeout', '2s', true);

do $confere$
begin
  if to_regclass('privado.guarda_pendente') is null then
    raise exception 'voltar_guarda_36: a 20261224255000 não está neste banco. Não há o que voltar';
  end if;
end $confere$;

drop trigger if exists evento_guarda_da_apuracao on public.evento;
drop trigger if exists convite_guarda_da_apuracao on privado.convite_membro;
drop trigger if exists chamada_apagada_guarda_da_apuracao on public.chamada;

CREATE OR REPLACE FUNCTION privado.guardar_se_em_apuracao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_origem text := tg_argv[0];
  v_velho  jsonb := to_jsonb(old);
  v_novo   jsonb := case when tg_op = 'DELETE' then '{}'::jsonb else to_jsonb(new) end;
  v_dados  jsonb;
  v_casos  uuid[];
  v_ordens uuid[];
begin
  begin
    -- Só os campos citados no gatilho, e só os que mudaram e tinham algo que não fosse a marca de "removido".
    select jsonb_object_agg(c, v_velho -> c) into v_dados
      from unnest(tg_argv[1:]) c
     where v_velho -> c is distinct from v_novo -> c and v_velho ->> c is not null
       and v_velho ->> c not in ('[removido por exclusão de conta]', 'Expurgado (LGPD)');
    if v_dados is not null then
      v_casos  := privado.casos_que_prendem(v_origem, old.id);
      v_ordens := privado.ordens_que_prendem(v_origem, old.id);
      if cardinality(v_casos) + cardinality(v_ordens) > 0 then
        insert into privado.guarda_da_apuracao as g (origem, origem_id, vaga_id, dados, casos, ordens, nunca_antes_de)
        values (v_origem, old.id, case v_origem when 'vaga' then old.id when 'chamada' then (v_velho ->> 'vaga_id')::uuid end, v_dados, v_casos, v_ordens,
                -- Na exclusão da conta o texto sai na hora, e os 15 dias ainda vão correr. Nas rotinas, já correram.
                privado.agora() + case when coalesce(current_setting('frila.exclusao_de_conta', true), 'off') = 'on' then interval '15 days' else interval '0' end)
        on conflict (origem, origem_id) do update
          set dados = excluded.dados || g.dados,
              casos = coalesce((select array_agg(distinct x) from unnest(g.casos || excluded.casos) x), '{}'),
              ordens = coalesce((select array_agg(distinct x) from unnest(g.ordens || excluded.ordens) x), '{}'),
              nunca_antes_de = greatest(g.nunca_antes_de, excluded.nunca_antes_de);
      end if;
    end if;
  exception when others then
    -- A guarda nunca impede a exclusão.
    begin
      perform privado.registrar_falha_execucao('guarda_da_apuracao', 'guarda_nao_gravada',
        jsonb_build_object('origem', v_origem, 'sqlstate', sqlstate));
    exception when others then
      null;
    end;
  end;
  -- Antes de apagar, devolver nulo cancelaria o apagamento.
  return case when tg_op = 'DELETE' then old else null end;
end $function$;

CREATE TRIGGER chamada_apagada_guarda_da_apuracao BEFORE DELETE ON public.chamada FOR EACH ROW WHEN ((old.recado IS NOT NULL)) EXECUTE FUNCTION privado.guardar_se_em_apuracao('chamada', 'recado');

do $volta$
begin
  drop trigger if exists chamada_espera_pendencia on public.chamada;
  drop function if exists privado.chamada_espera_pendencia();
  if exists (select 1 from privado.guarda_pendente where origem = 'chamada') then
    -- Sem a chamada, não dá mais para saber de que caso o recado é: ela continua esperando.
    create function privado.chamada_espera_pendencia() returns trigger language plpgsql security definer set search_path to '' as $espera$
    begin
      if pg_trigger_depth() = 1 and exists (select 1 from privado.guarda_pendente x where x.origem = 'chamada' and x.origem_id = old.id) then
        return null;
      end if;
      return old;
    end $espera$;
    revoke all on function privado.chamada_espera_pendencia() from public, anon, authenticated, service_role;
    create trigger chamada_espera_pendencia before delete on public.chamada for each row execute function privado.chamada_espera_pendencia();
  end if;
  if exists (select 1 from privado.guarda_pendente) or exists (select 1 from privado.guarda_da_apuracao where origem in ('evento', 'convite', 'foto')) then
    raise notice 'voltar_guarda_36: há pendência ou cópia de evento, convite ou foto. O que as segura fica até acabarem';
    return;
  end if;
  execute $antes$CREATE OR REPLACE FUNCTION privado.guardar_foto_da_ordem(p_midia uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ordens uuid[] := privado.ordens_que_prendem('foto', p_midia);
begin
  if cardinality(v_ordens) = 0 then
    return false;
  end if;
  insert into privado.guarda_da_apuracao as g (origem, origem_id, dados, ordens, nunca_antes_de)
  select 'foto', m.id, jsonb_build_object('arquivo', m.storage_path), v_ordens, privado.agora() from privado.midia m where m.id = p_midia
  on conflict (origem, origem_id) do update set ordens = excluded.ordens;
  return true;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.casos_que_prendem(p_origem text, p_id uuid)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with vagas as (
    select v.id, v.estabelecimento_id, v.publicado_em, v.fim_em from public.vaga v where p_origem = 'vaga' and v.id = p_id
  )
  select coalesce(array_agg(distinct a.prende order by a.prende), '{}')
    from privado.casos_em_apuracao() a
    join public.ocorrencia o on o.id = a.caso
   where (p_origem = 'ocorrencia' and o.id = p_id)
      -- A chamada denunciada, ou a que levou a pessoa ao turno denunciado.
      or (p_origem = 'chamada'
          and (o.chamada_id = p_id
               or exists (select 1 from public.chamada c join public.posicao p on p.vaga_id = c.vaga_id and p.profissional_id = c.profissional_id
                                     left join public.turno t on t.posicao_id = p.id
                           where c.id = p_id and (t.id = o.turno_id or p.id = o.posicao_id))
               -- Ou, na denúncia da casa sem dizer a vaga, a que ela fez a quem denunciou.
               or (o.turno_id is null and o.chamada_id is null and o.posicao_id is null
                   and exists (select 1 from public.chamada c join public.profissional r on r.id = c.profissional_id
                                where c.id = p_id and c.estabelecimento_id = o.estabelecimento_id and r.usuario_id = o.autor_id
                                  and c.vaga_id = coalesce((select d.vaga_id from privado.denuncia_vaga d where d.denuncia_id = o.id), c.vaga_id)))))
      or (p_origem = 'estabelecimento'
          and (o.estabelecimento_id = p_id
               or exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga v on v.id = p.vaga_id
                           where t.id = o.turno_id and v.estabelecimento_id = p_id)
               or exists (select 1 from public.chamada c where c.id = o.chamada_id and c.estabelecimento_id = p_id)))
      or exists (
        select 1 from vagas v
         where exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id and p.vaga_id = v.id)
            or exists (select 1 from public.posicao p where p.id = o.posicao_id and p.vaga_id = v.id)
            or exists (select 1 from public.chamada c where c.id = o.chamada_id and c.vaga_id = v.id)
            or exists (select 1 from privado.vaga_ocultada x where x.ocorrencia_id = o.id and x.vaga_id = v.id)
            or exists (select 1 from privado.texto_da_vaga_ocultado x where x.ocorrencia_id = o.id and x.vaga_id = v.id)
            -- A denúncia da casa, sem turno nem chamada, não diz a vaga. Dita pela triagem, vale só ela. Antes disso, valem as que
            -- estavam no ar na hora da denúncia e as que ligam a casa a quem denunciou: candidatura, turno ou chamada direta.
            or (o.estabelecimento_id = v.estabelecimento_id and o.turno_id is null and o.chamada_id is null and o.posicao_id is null
                and case when exists (select 1 from privado.denuncia_vaga d where d.denuncia_id = o.id)
                         then exists (select 1 from privado.denuncia_vaga d where d.denuncia_id = o.id and d.vaga_id = v.id)
                         else o.criada_em between v.publicado_em and v.fim_em
                              or exists (select 1 from public.profissional r where r.usuario_id = o.autor_id
                                            and (exists (select 1 from public.posicao p where p.vaga_id = v.id and p.profissional_id = r.id)
                                                 or exists (select 1 from public.candidatura c join public.posicao p on p.id = c.posicao_id where p.vaga_id = v.id and c.profissional_id = r.id)
                                                 or exists (select 1 from public.chamada c where c.vaga_id = v.id and c.profissional_id = r.id))) end))
$function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.ordens_que_prendem(p_origem text, p_id uuid)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  with alvo(tipo, id) as (
    select p_origem, p_id
    union all select x.tipo, x.id from public.vaga v, lateral (values ('conta', v.publicado_por), ('estabelecimento', v.estabelecimento_id)) x(tipo, id)
               where p_origem = 'vaga' and v.id = p_id
    union all select x.tipo, x.id from public.chamada c,
                     lateral (values ('conta', c.criada_por), ('conta', (select r.usuario_id from public.profissional r where r.id = c.profissional_id)),
                                     ('estabelecimento', c.estabelecimento_id), ('vaga', c.vaga_id)) x(tipo, id)
               where p_origem = 'chamada' and c.id = p_id
    union all select x.tipo, x.id from public.ocorrencia o,
                     lateral (values ('conta', o.autor_id), ('conta', o.usuario_id), ('estabelecimento', o.estabelecimento_id), ('chamada', o.chamada_id)) x(tipo, id)
               where p_origem = 'ocorrencia' and o.id = p_id
    union all select 'conta', v.publicado_por from public.vaga v where p_origem = 'estabelecimento' and v.estabelecimento_id = p_id
    union all select 'conta', p_id where p_origem in ('nome', 'email')
    union all select case when m.estabelecimento_id is null then 'conta' else 'estabelecimento' end, coalesce(m.estabelecimento_id, m.dono_usuario_id)
                from privado.midia m where p_origem = 'foto' and m.id = p_id
  )
  select coalesce(array_agg(distinct m.id order by m.id), '{}')
    from privado.ordem_de_autoridade m join alvo a on a.tipo = m.alvo and a.id = m.alvo_id
   where p_origem = any (m.pecas)
     and m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
$function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.executar_retencao_diaria()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  -- (chave do resultado, chamada). As chamadas são fixas e qualificadas; nada vem de fora.
  c_passos constant text[][] := array[
    ['contas_anonimizadas_limpas',       'privado.limpar_contas_anonimizadas(15)'],
    ['vagas_de_casa_sem_ninguem',        'privado.limpar_vagas_de_casa_sem_ninguem(15)'],
    ['foto_e_perfil_rico_de_contas_excluidas', 'privado.limpar_foto_e_perfil_rico_de_contas_anonimizadas(15)'],
    ['higiene',                          'privado.higienizar_tabelas()'],
    ['eventos_app_limpos',               'privado.limpar_eventos_app(90)'],
    ['expurgo_midia_identidade',         'privado.expurgar_midias_verificacao_identidade()'],
    ['expurgo_midia_perfil',             'privado.expurgar_midias_recusadas()'],
    ['expurgo_chamadas_nao_aceitas',     'privado.limpar_chamadas_expurgadas(90)'],
    ['expurgo_checkin_por_codigo',       'privado.limpar_checkin_por_codigo(90, 500)'],
    ['expurgo_equipe_confianca',         'privado.expurgar_equipe_confianca_inativa(5, 500)'],
    ['expurgo_turnos_antigos',           'privado.expurgar_turnos_antigos(5, 500)'],
    ['expurgo_vagas_antigas',            'privado.expurgar_vagas_antigas(5, 500)'],
    ['anonimizacao_ocorrencias_antigas', 'privado.anonimizar_ocorrencias_antigas(5, 500)'],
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
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_identificar_vaga(p_denuncia uuid, p_vaga uuid, p_operador uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.ocorrencia%rowtype;
  v_soltos uuid[];
  v_total  integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  select * into v_o from public.ocorrencia o where o.id = p_denuncia and o.tipo = 'denuncia' and o.resolvido_em is null;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'denuncia_id');
  end if;
  -- A que veio de um turno ou de uma chamada já diz a vaga.
  if v_o.estabelecimento_id is null or v_o.turno_id is not null or v_o.chamada_id is not null or v_o.posicao_id is not null then
    perform public.erro(422, 'campo_invalido', 'denuncia_id');
  end if;
  if not exists (select 1 from public.vaga v where v.id = p_vaga and v.estabelecimento_id = v_o.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado', 'vaga_id');
  end if;
  insert into privado.denuncia_vaga (denuncia_id, vaga_id, identificada_por) values (p_denuncia, p_vaga, p_operador)
  on conflict (denuncia_id) do update set vaga_id = excluded.vaga_id, identificada_por = excluded.identificada_por, identificada_em = privado.agora();

  -- A denúncia e as contestações que só tratam dela.
  select array_agg(distinct a.prende) into v_soltos from privado.casos_em_apuracao() a
   where a.caso = p_denuncia
     and not exists (select 1 from privado.casos_em_apuracao() b where b.prende = a.prende and b.caso not in (a.prende, p_denuncia));
  update privado.guarda_da_apuracao g
     set casos = array(select x from unnest(g.casos) x where x <> all (v_soltos) union select unnest(privado.casos_que_prendem(g.origem, g.origem_id)))
   where g.origem in ('vaga', 'chamada') and g.vaga_id is distinct from p_vaga and g.casos && v_soltos;
  get diagnostics v_total = row_count;
  return v_total;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_ler_guarda(p_caso uuid, p_motivo text, p_operador uuid)
 RETURNS TABLE(origem text, origem_id uuid, dados jsonb, guardado_em timestamp with time zone)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_linhas integer;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_motivo is null or length(btrim(p_motivo)) < 3 then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if p_caso is null then
    perform public.erro(422, 'campo_obrigatorio', 'caso_id');
  end if;
  select count(*) into v_linhas from privado.guarda_da_apuracao g where p_caso = any (g.casos || g.ordens);
  insert into privado.guarda_da_apuracao_leitura (operador_id, caso_id, motivo, linhas) values (p_operador, p_caso, btrim(p_motivo), v_linhas);
  return query select g.origem, g.origem_id, g.dados, g.guardado_em from privado.guarda_da_apuracao g
                where p_caso = any (g.casos || g.ordens) order by g.guardado_em, g.id;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_casos_da_guarda(p_operador uuid)
 RETURNS TABLE(caso_id uuid, tipo text, aberto_em timestamp with time zone, dias integer, copias integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  return query
    select o.id, o.tipo::text, o.criada_em, floor(extract(epoch from privado.agora() - o.criada_em) / 86400)::int,
           (select count(*)::int from privado.guarda_da_apuracao g where o.id = any (g.casos))
      from public.ocorrencia o where o.tipo in ('denuncia', 'contestacao') and o.resolvido_em is null
     order by o.criada_em, o.id;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_conferir_guarda(p_motivos jsonb, p_operador uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_abertos integer;
  v_antigos jsonb;
  v_c       privado.guarda_da_apuracao_conferencia%rowtype;
begin
  select count(*), coalesce(jsonb_object_agg(c.caso_id::text, btrim(p_motivos ->> c.caso_id::text)) filter (where c.dias > 30), '{}')
    into v_abertos, v_antigos from privado.operacao_casos_da_guarda(p_operador) c;
  if exists (select 1 from jsonb_each_text(v_antigos) m where m.value is null or length(m.value) < 3) then
    perform public.erro(422, 'campo_obrigatorio', 'motivos');
  end if;
  insert into privado.guarda_da_apuracao_conferencia (operador_id, casos_abertos, ordens_em_vigor, copias, casos_antigos)
  values (p_operador, v_abertos,
          (select count(*) from privado.ordem_de_autoridade m where m.encerrada_em is null and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)),
          (select count(*) from privado.guarda_da_apuracao), v_antigos)
  returning * into v_c;
  return jsonb_build_object('conferida_em', v_c.conferida_em, 'casos_abertos', v_c.casos_abertos, 'ordens_em_vigor', v_c.ordens_em_vigor,
                            'copias', v_c.copias, 'casos_antigos', v_c.casos_antigos);
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_marcar_ordem(p_alvo text, p_alvo_id uuid, p_referencia text, p_vale_ate date, p_operador uuid, p_pecas text[] DEFAULT ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text])
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id uuid;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if p_referencia is null or length(btrim(p_referencia)) not between 3 and 120 then
    perform public.erro(422, 'campo_obrigatorio', 'referencia');
  end if;
  if p_alvo is null or p_alvo not in ('conta', 'estabelecimento', 'vaga', 'chamada', 'ocorrencia') then
    perform public.erro(422, 'campo_invalido', 'alvo');
  end if;
  if p_pecas is null or cardinality(p_pecas) = 0 or not p_pecas <@ array['vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto']
     or (p_alvo <> 'conta' and p_pecas && array['nome', 'email']) or (p_alvo not in ('conta', 'estabelecimento') and 'foto' = any (p_pecas)) then
    perform public.erro(422, 'campo_invalido', 'pecas');
  end if;
  if not (case p_alvo when 'conta' then exists (select 1 from public.usuario x where x.id = p_alvo_id)
                     when 'estabelecimento' then exists (select 1 from public.estabelecimento x where x.id = p_alvo_id)
                     when 'vaga' then exists (select 1 from public.vaga x where x.id = p_alvo_id)
                     when 'chamada' then exists (select 1 from public.chamada x where x.id = p_alvo_id)
                     else exists (select 1 from public.ocorrencia x where x.id = p_alvo_id) end) then
    perform public.erro(404, 'nao_encontrado', 'alvo_id');
  end if;
  insert into privado.ordem_de_autoridade (alvo, alvo_id, referencia, pecas, vale_ate, criada_por)
  values (p_alvo, p_alvo_id, btrim(p_referencia), p_pecas, p_vale_ate, p_operador) returning id into v_id;
  -- O que já está guardado passa a ser preso também pela ordem.
  update privado.guarda_da_apuracao g set ordens = array_append(g.ordens, v_id)
   where v_id = any (privado.ordens_que_prendem(g.origem, g.origem_id));
  return v_id;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION privado.operacao_encerrar_ordem(p_ordem uuid, p_operador uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  update privado.ordem_de_autoridade set encerrada_em = privado.agora(), encerrada_por = p_operador where id = p_ordem and encerrada_em is null;
  if not found and not exists (select 1 from privado.ordem_de_autoridade where id = p_ordem) then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  return true;
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION public.minhas_chamadas(estado text DEFAULT NULL::text, cursor text DEFAULT NULL::text, limite integer DEFAULT 20)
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
end $function$$antes$;
  execute $antes$CREATE OR REPLACE FUNCTION public.detalhe_chamada(chamada_id uuid)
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
  v_tudo        boolean;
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

  v_tudo := v_eh_membro or privado.turno_confirmado_na_vaga(v_c.vaga_id, v_c.profissional_id);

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
      v_faixa := privado.faixa_de_distancia(
        extensions.st_distance(v_prof.ponto_base, privado.ponto_da_vaga(v_v, v_tudo), false));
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
      'local',             privado.local_da_vaga(v_v, v_tudo),
      'ponto',             privado.ponto_em_json(privado.ponto_da_vaga(v_v, v_tudo)),
      'responsavel_local', privado.responsavel_da_vaga(v_v, v_tudo)
    ) || case when v_turno_id is not null then jsonb_build_object('turno_id', v_turno_id) else '{}'::jsonb end;
  end if;

  return v_res;
end $function$$antes$;
  -- Tira o alerta do ponto cego do verificar_saude (se o bloco estiver lá como a 20261224255000 deixou).
  declare v_vs text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  begin
    if strpos(v_vs, 'caso_guarda_sem_conferencia') > 0 then
      execute replace(v_vs, E'  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma\n  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.\n  declare v_guarda_cegos int;\n  begin\n    select count(*) into v_guarda_cegos from public.ocorrencia o\n     where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null\n       and o.criada_em < v_agora - interval ''30 days''\n       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.conferida_em > o.criada_em + interval ''30 days'')\n       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);\n    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n', '');
    end if;
  end;
  alter table privado.guarda_da_apuracao_conferencia drop column pendentes_antigas;
  alter table privado.guarda_da_apuracao_conferencia drop column casos_ocultos;
  alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
  alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check CHECK ((origem = ANY (ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text, 'nome'::text, 'email'::text, 'foto'::text])));
  drop function privado.concluir_guarda_pendente(), privado.guardar_peca(text, uuid, uuid, jsonb, timestamptz), privado.avisar_guarda_nao_gravada(text, text), privado.tem_relacao_com_o_caso(uuid, uuid);
  drop table privado.guarda_pendente;
  raise notice 'voltar_guarda_36: o banco ficou como na 20261224254000';
end $volta$;
