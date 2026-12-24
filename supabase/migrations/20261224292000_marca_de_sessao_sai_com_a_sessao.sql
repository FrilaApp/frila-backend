-- A marca de sessão confirmada sai com a sessão (parecer do Jurídico de 24/12/2026, G4).
--
-- Antes ela ficava até a conta ser excluída, os aparelhos serem cancelados ou a senha ser trocada. A marca de uma sessão que acabou
-- não serve para nada. A rotina diária apaga a marca cuja sessão não existe mais em auth.sessions.
-- Fica a marca da conta com guarda pedida por autoridade (privado.registro_acesso_guarda), como a sessão e a trilha dela já ficam.
--
-- Não depende de 20261224270000, e pode ir ao real antes ou depois dela.
-- Volta: tirar o passo de privado.executar_retencao_diaria e apagar a função. A marca de sessão que acabou não volta, nem faz falta.

select set_config('lock_timeout', '2s', true);

create function privado.apagar_marcas_de_sessao_encerrada(p_limite integer default 5000)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  -- Se o dono da função não enxergar as sessões ou a guarda, toda sessão pareceria encerrada. Aí não apaga nada: falha, e a rotina
  -- avisa a equipe (a mesma conferência de privado.limpar_trilha_e_sessoes_auth).
  if (select count(*) filter (where not row_security_active(c.oid)) from pg_catalog.pg_class c
       where c.oid in (to_regclass('auth.sessions'), to_regclass('privado.registro_acesso_guarda'))) <> 2 then
    raise exception 'sem_acesso_as_sessoes' using errcode = 'insufficient_privilege';
  end if;

  with alvo as (
    select m.session_id
      from privado.sessoes_verificadas m
     where not exists (select 1 from auth.sessions s where s.id = m.session_id)
       and not exists (select 1 from privado.registro_acesso_guarda g
                        where g.usuario_id = m.usuario_id and g.desde <= privado.agora() and privado.agora() < g.ate)
     order by m.verificada_em
     limit least(greatest(coalesce(p_limite, 5000), 1), 20000)
       for update of m skip locked
  )
  delete from privado.sessoes_verificadas m using alvo a where m.session_id = a.session_id;
  get diagnostics v_total = row_count;
  return v_total;
end $$;
comment on function privado.apagar_marcas_de_sessao_encerrada(integer) is
  'Apaga a marca de sessão confirmada cuja sessão já acabou, menos a da conta com guarda pedida por autoridade. Falha, sem apagar nada, se não enxergar auth.sessions. Passo da rotina diária.';
comment on table privado.sessoes_verificadas is
  'Sessões confirmadas. Sai com a sessão, na rotina diária (privado.apagar_marcas_de_sessao_encerrada), e antes disso quando a pessoa cancela os aparelhos, troca a senha em outra sessão ou exclui a conta.';

do $passo$
declare
  c_antes text := '[''ocorrencias_vencidas'',';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  -- Entra antes de um passo que existe com o nome novo ou com o antigo: esta migração pode ir sozinha.
  if position(c_antes in v_def) = 0 then
    c_antes := '[''anonimizacao_ocorrencias_antigas'',';
  end if;
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'executar_retencao_diaria mudou: confira onde entra o passo das marcas de sessão';
  end if;
  execute replace(v_def, c_antes, '[''marcas_de_sessao_encerrada'',       ''privado.apagar_marcas_de_sessao_encerrada(5000)''],
    ' || c_antes);
end $passo$;

revoke all on function privado.apagar_marcas_de_sessao_encerrada(integer) from public, anon, authenticated, service_role;
grant execute on function privado.apagar_marcas_de_sessao_encerrada(integer) to service_role;
