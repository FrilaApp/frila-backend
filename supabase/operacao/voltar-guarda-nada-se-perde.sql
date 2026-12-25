-- supabase/operacao/voltar-guarda-nada-se-perde.sql
--
-- A volta da migração 20261224255000. Vai ao servidor como migração nova, nunca à mão.
--
-- As funções que a 20261224255000 muda POR SUBSTITUIÇÃO (executar_retencao_diaria, operacao_identificar_vaga,
-- operacao_ler_guarda, operacao_marcar_ordem, operacao_encerrar_ordem, minhas_chamadas, detalhe_chamada e
-- verificar_saude) são desfeitas aqui também POR SUBSTITUIÇÃO INVERSA no texto de agora, cada trecho exigido
-- exatamente uma vez, senão a volta PARA com erro claro — para não apagar o que outros PRs puseram nessas
-- funções (a rotina diária, em especial, ganha passos de vários PRs). As que a 255000 reescreve inteiras
-- (guardar_se_em_apuracao, guardar_foto_da_ordem, casos_que_prendem, ordens_que_prendem, operacao_casos_da_guarda
-- e operacao_conferir_guarda) voltam à forma da 20261224254000, que é o inverso exato de uma reescrita inteira.
--
-- Sempre: a cópia volta a funcionar como na 20261224254000 (sem pendência), e o evento, o convite e a foto da casa deixam de entrar.
-- O que já está pendente ou guardado NÃO se apaga aqui. Se houver pendência, ou cópia de evento, convite ou foto, ficam a tabela da
-- pendência, a tentativa diária e as regras que prendem essas peças, até acabarem. Sem nada disso, o banco fica como na 20261224254000.
-- Pode rodar de novo quando acabarem. A conferência de relação com o caso, a contagem das pendências e o filtro das listas de chamadas
-- só saem nesse segundo momento. A chamada que espera uma pendência continua esperando.
--
-- A volta inteira é um único bloco: ou tudo se aplica, ou nada. Ela não usa BEGIN nem COMMIT, para poder ser ensaiada dentro de uma
-- transação desfeita (scripts/ensaio-voltar-guarda-nada-se-perde.sh).
-- Antes de regravar cada uma das seis funções que a 20261224255000 reescreve inteiras, compara o resumo do texto de agora com o do que
-- ela deixou. Se outra migração mexeu depois, PARA sem trocar nada: volte antes a dela. É o caso da 20261225120000 (a ordem sobre a
-- vaga prende a ocorrência), com a volta em voltar-ordem-sobre-a-vaga-prende-a-ocorrencia.sql.

do $volta$
declare
  v_trava record;
begin
  perform set_config('lock_timeout', '2s', true);
  if to_regclass('privado.guarda_pendente') is null then
    raise exception 'voltar_guarda_36: a 20261224255000 não está neste banco. Não há o que voltar';
  end if;
  -- O gatilho: como a ida deixou, ou como esta volta o deixa (segunda rodada, depois que as pendências acabam).
  if md5(pg_get_functiondef('privado.guardar_se_em_apuracao()'::regprocedure))
     not in ('7cddbd9247f5e45a613af1b1e2780b07', '66a14e7905ddbf9f97c85826c19b08c2') then
    raise exception 'voltar_guarda_36: guardar_se_em_apuracao não está como a 20261224255000 deixou';
  end if;

  drop trigger if exists evento_guarda_da_apuracao on public.evento;
  drop trigger if exists convite_guarda_da_apuracao on privado.convite_membro;
  drop trigger if exists chamada_apagada_guarda_da_apuracao on public.chamada;

  execute $antes$CREATE OR REPLACE FUNCTION privado.guardar_se_em_apuracao()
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
end $function$$antes$;

  CREATE TRIGGER chamada_apagada_guarda_da_apuracao BEFORE DELETE ON public.chamada FOR EACH ROW WHEN ((old.recado IS NOT NULL)) EXECUTE FUNCTION privado.guardar_se_em_apuracao('chamada', 'recado');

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
  -- As outras cinco que a ida reescreve inteiras: só se regravam se estiverem como ela deixou.
  for v_trava in
    select * from (values
      ('privado.guardar_foto_da_ordem(uuid)',           'a26553d89da6a59a3921d2b3940590d3'),
      ('privado.casos_que_prendem(text,uuid)',          'e71ca0c2b20b6c93136bdedb9efeb011'),
      ('privado.ordens_que_prendem(text,uuid)',         'edfb97f15e08a885513843a6559a5aaf'),
      ('privado.operacao_casos_da_guarda(uuid)',        '7c0189db52fa8f07786efaa416df3523'),
      ('privado.operacao_conferir_guarda(jsonb,uuid)',  '0499e9a505b3e37a3a04a0c808c45ef8')
    ) x(funcao, resumo)
  loop
    if md5(pg_get_functiondef(v_trava.funcao::regprocedure)) <> v_trava.resumo then
      raise exception 'voltar_guarda_36: % não está como a 20261224255000 deixou', split_part(split_part(v_trava.funcao, '.', 2), '(', 1);
    end if;
  end loop;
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
  -- A rotina diária: tira SÓ o passo da pendência que a 20261224255000 pôs, por substituição no texto de
  -- AGORA da função (o inverso exato da ida), nunca regravando a função inteira — senão a volta apagaria os
  -- passos que outros PRs acrescentaram depois. Se o passo não estiver exatamente uma vez, PARA sem trocar.
  declare
    v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
    c_passo constant text := E'    [\'guarda_da_apuracao_pendente\',     \'privado.concluir_guarda_pendente()\'],\n';
  begin
    if length(v_def) - length(replace(v_def, c_passo, '')) <> length(c_passo) then
      raise exception 'voltar_guarda_36: executar_retencao_diaria não está como a 20261224255000 deixou (passo da pendência)';
    end if;
    execute replace(v_def, c_passo, '');
  end;
  -- operacao_identificar_vaga: desfaz as duas inserções da ida (o 'evento' no filtro e o cheque de relação).
  declare
    v_def    text := pg_get_functiondef('privado.operacao_identificar_vaga(uuid,uuid,uuid)'::regprocedure);
    c_triag3 constant text := E'where g.origem in (\'vaga\', \'chamada\', \'evento\')';
    c_triag2 constant text := E'where g.origem in (\'vaga\', \'chamada\')';
    c_denun  constant text := E'  if privado.tem_relacao_com_a_denuncia(p_denuncia, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n';
  begin
    if length(v_def) - length(replace(v_def, c_triag3, '')) <> length(c_triag3)
       or length(v_def) - length(replace(v_def, c_denun, '')) <> length(c_denun) then
      raise exception 'voltar_guarda_36: operacao_identificar_vaga não está como a 20261224255000 deixou';
    end if;
    execute replace(replace(v_def, c_denun, ''), c_triag3, c_triag2);
  end;
  -- operacao_ler_guarda: tira o cheque de relação que a ida pôs.
  declare
    v_def  text := pg_get_functiondef('privado.operacao_ler_guarda(uuid,text,uuid)'::regprocedure);
    c_caso constant text := E'  if privado.tem_relacao_com_o_caso(p_caso, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n';
  begin
    if length(v_def) - length(replace(v_def, c_caso, '')) <> length(c_caso) then
      raise exception 'voltar_guarda_36: operacao_ler_guarda não está como a 20261224255000 deixou';
    end if;
    execute replace(v_def, c_caso, '');
  end;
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
  -- operacao_marcar_ordem: tira o cheque de relação que a ida pôs depois do returning.
  declare
    v_def     text := pg_get_functiondef('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])'::regprocedure);
    c_marca_v constant text := E'  if privado.tem_relacao_com_o_caso(v_id, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n';
  begin
    if length(v_def) - length(replace(v_def, c_marca_v, '')) <> length(c_marca_v) then
      raise exception 'voltar_guarda_36: operacao_marcar_ordem não está como a 20261224255000 deixou';
    end if;
    execute replace(v_def, c_marca_v, '');
  end;
  -- operacao_encerrar_ordem: tira o cheque de relação que a ida pôs antes do update.
  declare
    v_def   text := pg_get_functiondef('privado.operacao_encerrar_ordem(uuid,uuid)'::regprocedure);
    c_ordem constant text := E'  if privado.tem_relacao_com_o_caso(p_ordem, p_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;\n';
  begin
    if length(v_def) - length(replace(v_def, c_ordem, '')) <> length(c_ordem) then
      raise exception 'voltar_guarda_36: operacao_encerrar_ordem não está como a 20261224255000 deixou';
    end if;
    execute replace(v_def, c_ordem, '');
  end;
  -- minhas_chamadas: tira as duas linhas "and not exists(... guarda_pendente ...)" que a ida pôs (profissional e casa).
  declare
    v_def    text := pg_get_functiondef('public.minhas_chamadas(text,text,integer)'::regprocedure);
    c_saiu_l constant text := E'         and not exists (select 1 from privado.guarda_pendente x where x.origem = \'chamada\' and x.origem_id = c.id and x.apagando)\n';
  begin
    if length(v_def) - length(replace(v_def, c_saiu_l, '')) <> 2 * length(c_saiu_l) then
      raise exception 'voltar_guarda_36: minhas_chamadas não está como a 20261224255000 deixou';
    end if;
    execute replace(v_def, c_saiu_l, '');
  end;
  -- detalhe_chamada: tira o "or exists(... guarda_pendente ... v_c.id ...)" que a ida pôs no if not found.
  declare
    v_def text := pg_get_functiondef('public.detalhe_chamada(uuid)'::regprocedure);
    c_ou  constant text := E' or exists (select 1 from privado.guarda_pendente x where x.origem = \'chamada\' and x.origem_id = v_c.id and x.apagando)';
  begin
    if length(v_def) - length(replace(v_def, c_ou, '')) <> length(c_ou) then
      raise exception 'voltar_guarda_36: detalhe_chamada não está como a 20261224255000 deixou';
    end if;
    execute replace(v_def, c_ou, '');
  end;
  -- verificar_saude: tira o alerta do ponto cego que a ida pôs, por substituição, com a mesma disciplina:
  -- o bloco tem de estar exatamente uma vez, senão PARA sem trocar.
  declare
    v_vs   text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
    c_cego constant text := E'  -- Ponto cego das listas: caso aberto há mais de 30 dias que, mesmo havendo conferência depois disso, não entrou em nenhuma\n  -- (a lista esconde de cada operador os casos com que ele tem relação). Só a contagem; nunca o id.\n  declare v_guarda_cegos int;\n  begin\n    select count(*) into v_guarda_cegos from public.ocorrencia o\n     where o.tipo in (''denuncia'', ''contestacao'') and o.resolvido_em is null\n       and o.criada_em < v_agora - interval ''30 days''\n       and exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.conferida_em > o.criada_em + interval ''30 days'')\n       and not exists (select 1 from privado.guarda_da_apuracao_conferencia k where k.casos_antigos ? o.id::text);\n    if v_guarda_cegos > 0 and privado.emitir_alerta(''caso_guarda_sem_conferencia'', v_guarda_cegos) then\n      v_alertas := v_alertas + 1;\n    end if;\n  exception when others then null;\n  end;\n';
  begin
    if length(v_vs) - length(replace(v_vs, c_cego, '')) <> length(c_cego) then
      raise exception 'voltar_guarda_36: verificar_saude não está como a 20261224255000 deixou (alerta do ponto cego)';
    end if;
    execute replace(v_vs, c_cego, '');
  end;
  alter table privado.guarda_da_apuracao_conferencia drop column pendentes_antigas;
  alter table privado.guarda_da_apuracao_conferencia drop column casos_ocultos;
  alter table privado.guarda_da_apuracao drop constraint guarda_da_apuracao_origem_check;
  alter table privado.guarda_da_apuracao add constraint guarda_da_apuracao_origem_check CHECK ((origem = ANY (ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text, 'nome'::text, 'email'::text, 'foto'::text])));
  drop function privado.concluir_guarda_pendente(), privado.guardar_peca(text, uuid, uuid, jsonb, timestamptz), privado.avisar_guarda_nao_gravada(text, text), privado.tem_relacao_com_o_caso(uuid, uuid);
  drop table privado.guarda_pendente;
  raise notice 'voltar_guarda_36: o banco ficou como na 20261224254000';
end $volta$;
