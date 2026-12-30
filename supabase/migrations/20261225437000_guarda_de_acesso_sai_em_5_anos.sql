-- A linha da guarda de registros de acesso pedida por autoridade sai 5 anos depois do fim do período guardado (20261225437000).
-- A guarda em vigor, ou ainda por começar, não é tocada, nem a que veio de uma denúncia que continua em aberto, nem a que
-- tem pedido de autoridade em aberto com a mesma referência. Os registros de acesso seguem os prazos deles.

set local lock_timeout = '5s';

create function privado.apagar_guardas_de_acesso_vencidas(p_limite integer default 500)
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
  delete from privado.registro_acesso_guarda g
   where g.id in (select x.id from privado.registro_acesso_guarda x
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
                   for update skip locked);
  get diagnostics v_n = row_count;
  return v_n;
end $$;
comment on function privado.apagar_guardas_de_acesso_vencidas(integer) is
  'Apaga as linhas de guarda de registros de acesso cujo período terminou há 5 anos. Devolve quantas saíram.';
revoke all on function privado.apagar_guardas_de_acesso_vencidas(integer) from public, anon, authenticated, service_role;

-- A rotina diária ganha o passo no fim da lista. Trecho conferido.
do $passo$
declare
  c_fim constant text := E'\n  ];';
  v_def text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_fim, '')) <> length(c_fim) then
    raise exception 'guarda_de_acesso_sai_em_5_anos: o fim da lista de passos da rotina diária não foi encontrado uma vez';
  end if;
  execute replace(v_def, c_fim, E',\n    [''guardas_de_acesso_vencidas'',      ''privado.apagar_guardas_de_acesso_vencidas(500)'']' || c_fim);
end $passo$;
