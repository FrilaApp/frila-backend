-- Volta de 20261225390000_aviso_so_com_sessao_aberta.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-aviso-so-com-sessao-aberta.sql
-- A sessão guardada de cada aparelho se perde; volta a ser guardada quando o app registrar de novo, com a ida reaplicada. A
-- enviar-push nova pode ficar no ar: sem a função do banco, a conferência falha e o aviso sai para todos.

begin;
select set_config('lock_timeout', '2s', true);

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select y.funcao, y.antes, y.depois from (select row_number() over () as n, x.* from (values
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
  ) x (funcao, antes, depois)) y order by y.n desc loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho da ida não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

drop function privado.aparelhos_de_sessao_encerrada(uuid[]);
alter table public.dispositivo drop column sessao_id;

commit;
