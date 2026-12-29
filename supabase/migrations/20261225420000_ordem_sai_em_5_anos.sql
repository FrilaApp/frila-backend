-- O registro de uma ordem de autoridade sai 5 anos depois do fim dela (20261225420000).
--
-- Fim é o encerramento pela equipe ou a data final, o que vier primeiro (privado.fim_da_ordem, da 20261225419000): ordem em
-- vigor não tem fim. A ordem espera enquanto algo a citar: peça na guarda da apuração, registro de cópia à mão, leitura de
-- texto escondido ou leitura da guarda. Cada um desses sai no prazo dele. O aviso de cópia incompleta sai junto com ela.
-- Precisa da 20261225416000 e da 20261225419000.
--
-- Volta: supabase/operacao/voltar-ordem-sai-em-5-anos.sql. O que já saiu não volta.

set local lock_timeout = '2s';

create function privado.ordens_que_podem_sair()
returns setof uuid language sql stable security definer set search_path to '' as $$
  select m.id from privado.ordem_de_autoridade m
   where ((privado.fim_da_ordem(m.id) at time zone 'America/Sao_Paulo') + interval '5 years') at time zone 'America/Sao_Paulo'
           <= privado.agora()
     and not exists (select 1 from privado.guarda_da_apuracao g cross join unnest(g.ordens) o (id) where o.id = m.id)
     and not exists (select 1 from privado.copia_manual_do_perfil c where c.ordem_id = m.id)
     and not exists (select 1 from privado.leitura_do_escondido l where l.ordem_id = m.id)
     and not exists (select 1 from privado.guarda_da_apuracao_leitura r where r.caso_id = m.id)
$$;

create function privado.apagar_ordens_vencidas(p_limite integer default 500)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_ids uuid[];
  v_n   integer;
begin
  -- A linha é presa antes: quem lê a guarda por uma ordem também a prende, e o que ele gravar é visto no comando seguinte.
  -- A ordem ocupada fica para a próxima rodada.
  v_ids := array(select m.id from privado.ordem_de_autoridade m
                  where m.id in (select privado.ordens_que_podem_sair())
                  order by m.criada_em, m.id
                  limit least(greatest(coalesce(p_limite, 500), 1), 5000)
                  for update skip locked);
  delete from privado.ordem_de_autoridade m
   where m.id = any (v_ids) and m.id in (select privado.ordens_que_podem_sair());
  get diagnostics v_n = row_count;
  return v_n;
end $$;
comment on function privado.apagar_ordens_vencidas(integer) is
  'Apaga o registro das ordens de autoridade que terminaram há 5 anos e que nada mais cita. Devolve quantas saíram.';

revoke all on function privado.ordens_que_podem_sair(), privado.apagar_ordens_vencidas(integer)
  from public, anon, authenticated, service_role;

-- A rotina diária ganha o passo por último, depois dos que tiram o que cita as ordens. Trecho conferido.
do $passo$
declare
  c_antes constant text := $a$['guarda_da_apuracao_vencida',      'privado.limpar_guarda_da_apuracao()']$a$;
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'ordem_sai_em_5_anos: trecho esperado não encontrado uma vez na rotina diária';
  end if;
  execute replace(v_def, c_antes, c_antes || E',\n    [''registros_de_ordem_vencidos'',     ''privado.apagar_ordens_vencidas(500)'']');
end $passo$;
