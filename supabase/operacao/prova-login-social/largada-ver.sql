-- Só leitura: as duas linhas fictícias (a chave não é mostrada) e as últimas rodadas da rotina.
\set ON_ERROR_STOP on
begin transaction read only;
select 'agora' as o_que, now();
select 'linha_ficticia' as o_que, l.qual, f.id is not null as existe,
       coalesce(f.provider_access_token, '') <> '' as tem_chave, age(now(), f.created_at) as idade
  from (values ('f1c71c10-0000-4000-8000-000000000001'::uuid, 'largada ha 2 dias'),
               ('f1c71c10-0000-4000-8000-000000000002'::uuid, 'recente')) l(id, qual)
  left join auth.flow_state f on f.id = l.id
 order by l.qual;
select 'rodada' as o_que, d.status, d.return_message, d.start_time
  from cron.job_run_details d join cron.job j using (jobid)
 where j.jobname = 'apagar_entradas_nao_terminadas'
 order by d.start_time desc limit 3;
rollback;
