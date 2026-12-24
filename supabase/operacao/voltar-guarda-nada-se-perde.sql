-- supabase/operacao/voltar-guarda-nada-se-perde.sql
--
-- A volta da migração 20261224255000. Vai ao servidor como migração nova, nunca à mão. Gerada a partir das funções da 20261224254000.
--
-- Sempre: a cópia volta a funcionar como na 20261224254000 (sem pendência), e o evento, o convite e a foto da casa deixam de entrar.
-- O que já está pendente ou guardado NÃO se apaga aqui. Se houver pendência, ou cópia de evento, convite ou foto, ficam a tabela da
-- pendência, a tentativa diária e as regras que prendem essas peças, até acabarem. Sem nada disso, o banco fica como na 20261224254000.
-- Pode rodar de novo quando acabarem. A conferência de relação com o caso na leitura só sai nesse segundo momento.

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
  alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
  alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check CHECK ((origem = ANY (ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text, 'nome'::text, 'email'::text, 'foto'::text])));
  drop function privado.concluir_guarda_pendente(), privado.guardar_peca(text, uuid, uuid, jsonb, timestamptz), privado.avisar_guarda_nao_gravada(text, text), privado.tem_relacao_com_o_caso(uuid, uuid);
  drop table privado.guarda_pendente;
  raise notice 'voltar_guarda_36: o banco ficou como na 20261224254000';
end $volta$;
