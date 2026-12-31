-- O limite das limpezas por lote vale em qualquer plano: a busca limitada é feita uma vez, antes de apagar. Filtros, ordem, travas e
-- contagem são os de 20261225422000 e 20261225437000. As permissões das funções não mudam.

set local lock_timeout = '2s';

create or replace function privado.limpar_guarda_do_classificado(p_limite integer)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_n     integer;
  v_total integer;
begin
  with lote as materialized (
     select x.conteudo, x.alvo from privado.guarda_do_classificado x
      where not privado.classificado_como_crianca(x.conteudo, x.alvo) and not privado.guarda_do_registro_vale(x.conteudo, x.alvo)
      limit p_limite for update skip locked)
  delete from privado.guarda_do_classificado g using lote where g.conteudo = lote.conteudo and g.alvo = lote.alvo;
  get diagnostics v_total = row_count;
  with lote as materialized (
     select x.conteudo, x.alvo, x.ocorrencia_id from privado.pendencia_do_classificado x
      where not privado.classificado_como_crianca(x.conteudo, x.alvo)
        and not exists (select 1 from privado.guarda_do_classificado g where g.conteudo = x.conteudo and g.alvo = x.alvo)
      limit p_limite for update skip locked)
  delete from privado.pendencia_do_classificado p using lote
   where p.conteudo = lote.conteudo and p.alvo = lote.alvo and p.ocorrencia_id = lote.ocorrencia_id;
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;
  with lote as materialized (
     select x.ocorrencia_id from privado.repeticao_do_caso x
      where not exists (select 1 from public.ocorrencia o where o.id = x.ocorrencia_id)
        and not exists (select 1 from privado.pendencia_do_classificado p where p.ocorrencia_id = x.ocorrencia_id)
      limit p_limite for update skip locked)
  delete from privado.repeticao_do_caso r using lote where r.ocorrencia_id = lote.ocorrencia_id;
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;
  -- Vínculos que já não servem.
  with lote as materialized (
     select x.copia, x.origem from privado.copia_do_classificado x
      where exists (select 1 from privado.midia m where m.id = x.copia and m.arquivo_apagado_em is not null)
         or not exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'foto_perfil' and e.referencia = x.origem)
      limit p_limite for update skip locked)
  delete from privado.copia_do_classificado v using lote where v.copia = lote.copia and v.origem = lote.origem;
  get diagnostics v_n = row_count;
  return v_total + v_n;
end $$;

create or replace function privado.apagar_guardas_de_acesso_vencidas(p_limite integer default 500)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_n integer;
begin
  -- Sem a guarda das apurações no banco não dá para saber se há caso em aberto: nada sai.
  if to_regprocedure('privado.casos_que_prendem(text,uuid)') is null or to_regprocedure('privado.ordens_que_prendem(text,uuid)') is null then
    return 0;
  end if;
  if exists (select 1 from privado.registro_acesso_guarda g where g.ate <= privado.agora() - interval '5 years') then
    lock table privado.ordem_de_autoridade in share mode;
  end if;
  with lote as materialized (
                  select x.id from privado.registro_acesso_guarda x
                   where x.ate <= privado.agora() - interval '5 years'
                     -- A referência que é uma denúncia: enquanto o caso dela ou um pedido sobre ela estiver em aberto, fica.
                     and not exists (
                       select 1 from public.ocorrencia o
                        where o.id = substring(lower(x.referencia) from '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')::uuid
                          and (cardinality(privado.casos_que_prendem('ocorrencia', o.id)) > 0
                               or cardinality(privado.ordens_que_prendem('ocorrencia', o.id)) > 0))
                     -- Pedido de autoridade em aberto com a mesma referência. O pedido sobre uma conta segura só a linha dela.
                     and not exists (
                       select 1 from privado.ordem_de_autoridade m
                        where m.referencia = x.referencia and (m.alvo <> 'conta' or m.alvo_id = x.usuario_id) and m.encerrada_em is null
                          and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
                   order by x.ate, x.id
                   limit least(greatest(coalesce(p_limite, 500), 1), 5000)
                   for update skip locked)
  delete from privado.registro_acesso_guarda g using lote where g.id = lote.id;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
