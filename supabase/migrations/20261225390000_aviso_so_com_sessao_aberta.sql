-- O aviso só sai para aparelho cuja sessão ainda existe. Cada aparelho guarda a sessão que o registrou, sem chave estrangeira
-- para o Auth. Aparelho sem sessão guardada (registro anterior) segue como antes, até o app registrar de novo. Renovar o acesso
-- não troca a sessão.
--
-- A limpeza diária de sessões paradas solta o aparelho antes de apagar a sessão que ainda está no prazo, para o aviso
-- continuar saindo; o aparelho de sessão vencida continua identificado e não recebe. E tira o aparelho de sessão que já não
-- existe e está há mais de 30 dias sem registro.
--
-- Volta: supabase/operacao/voltar-aviso-so-com-sessao-aberta.sql.

select set_config('lock_timeout', '2s', true);

alter table public.dispositivo add column sessao_id uuid;
comment on column public.dispositivo.sessao_id is
  'Sessão do Auth que registrou o aparelho. Nulo: registro anterior a esta coluna, ou sessão solta pela limpeza de sessões paradas.';

-- Devolve só o que não deve receber: quem não está na resposta recebe. Se o dono da função não enxergar as sessões, ninguém fica de
-- fora.
create function privado.aparelhos_de_sessao_encerrada(p_ids uuid[])
returns setof uuid language sql stable security definer set search_path to '' as $$
  select d.id from public.dispositivo d
   where d.id = any (p_ids) and d.sessao_id is not null
     and not pg_catalog.row_security_active('auth.sessions'::regclass)
     and not exists (select 1 from auth.sessions s
                      where s.id = d.sessao_id and (s.not_after is null or s.not_after > privado.agora()))
$$;
revoke execute on function privado.aparelhos_de_sessao_encerrada(uuid[]) from public, anon, authenticated;
grant execute on function privado.aparelhos_de_sessao_encerrada(uuid[]) to service_role;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('public.registrar_dispositivo(text,text,text)',
     $a$  insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app, atualizado_em, vinculo_id)
  values (v_uid, v_token, v_plataforma, v_versao, v_agora, gen_random_uuid())
  on conflict (token_fcm) do update
    set usuario_id    = excluded.usuario_id,$a$,
     $b$  insert into public.dispositivo (usuario_id, token_fcm, plataforma, versao_app, atualizado_em, vinculo_id, sessao_id)
  values (v_uid, v_token, v_plataforma, v_versao, v_agora, gen_random_uuid(), v_sessao)
  on conflict (token_fcm) do update
    set usuario_id    = excluded.usuario_id,
        sessao_id     = excluded.sessao_id,$b$),
    ('privado.limpar_trilha_e_sessoes_auth(integer,integer)',
     'delete from auth.sessions s using alvo where s.id = alvo.id;',
     $b$, soltos as (
        -- Solta só o aparelho da sessão que ainda está no prazo. O de sessão vencida continua identificado, até o expurgo.
        update public.dispositivo d set sessao_id = null from alvo join auth.sessions a on a.id = alvo.id
         where d.sessao_id = a.id and (a.not_after is null or a.not_after > v_agora)
      )
      delete from auth.sessions s using alvo where s.id = alvo.id;$b$),
    -- Sem enxergar as sessões, todo aparelho pareceria sem sessão: então nada sai.
    ('privado.limpar_trilha_e_sessoes_auth(integer,integer)',
     '-- Falha registrada sem dado pessoal; o registro também não derruba a rotina.',
     $b$-- Aparelho de sessão que já não existe, há mais de 30 dias sem registro.
  if cardinality(v_bloqueio_sessoes) = 0 then
    begin
      delete from public.dispositivo d
       where d.sessao_id is not null and d.atualizado_em < v_agora - interval '30 days'
         and not exists (select 1 from auth.sessions s where s.id = d.sessao_id);
    exception when others or query_canceled then
      v_falhas := v_falhas || jsonb_build_object('etapa', 'aparelhos_sem_sessao', 'sqlstate', sqlstate);
    end;
  end if;

  -- Falha registrada sem dado pessoal; o registro também não derruba a rotina.$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
