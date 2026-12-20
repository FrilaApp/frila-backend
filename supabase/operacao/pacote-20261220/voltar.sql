-- VOLTAR o pacote de 20/12/2026: tira os três gatilhos, o job, as funções e as duas versões do histórico. Uma transação
-- só; só roda no estado que o aplicar.sql deixou. NÃO DEVOLVE o nome e a foto apagados nem as entradas que a rotina já
-- apagou. Com a volta, o Auth volta a guardar nome e foto a cada entrada: o texto da Política 1.8 deixa de valer.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261220110500);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
do $guarda$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261220110500'
     or (select count(*) from supabase_migrations.schema_migrations) <> 263
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500')) <> 2 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261220110500, 263 versões, 2 do pacote)';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.ligacao_sem_nome_nem_foto(jsonb)')) is distinct from '7d2e9bb66e57a820f010f775b624ecb9' then
    raise exception 'recusado: o corpo de privado.ligacao_sem_nome_nem_foto(jsonb) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.metadados_sem_nome_nem_foto(jsonb)')) is distinct from '78a74fae4fddb32d5a80dc9811ab9b1d' then
    raise exception 'recusado: o corpo de privado.metadados_sem_nome_nem_foto(jsonb) não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_ligacao_sem_nome_nem_foto()')) is distinct from 'a86d24cf27f3cb27f6a510e106355e4a' then
    raise exception 'recusado: o corpo de privado.gatilho_ligacao_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_conta_sem_nome_nem_foto()')) is distinct from '4ab62354600c52d38266f65687e0a0c7' then
    raise exception 'recusado: o corpo de privado.gatilho_conta_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_auditoria_sem_nome()')) is distinct from '696ca5ef76157095131185839838b7a7' then
    raise exception 'recusado: o corpo de privado.gatilho_auditoria_sem_nome() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.apagar_entradas_nao_terminadas(integer)')) is distinct from '53535527ed67b0df7ef3027cfbdd1edd' then
    raise exception 'recusado: o corpo de privado.apagar_entradas_nao_terminadas(integer) não é o esperado';
  end if;
  if (select count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto' and tgenabled = 'O') <> 3 then
    raise exception 'recusado: os três gatilhos não estão ligados';
  end if;
  if (select count(*) from cron.job where jobname = 'apagar_entradas_nao_terminadas' and active) <> 1 then
    raise exception 'recusado: o job da limpeza não está agendado';
  end if;
end $guarda$;

drop trigger frila_sem_nome_nem_foto on auth.identities;
drop trigger frila_sem_nome_nem_foto on auth.users;
drop trigger frila_sem_nome_nem_foto on auth.audit_log_entries;
select cron.unschedule('apagar_entradas_nao_terminadas');
drop function privado.ligacao_sem_nome_nem_foto(jsonb);
drop function privado.metadados_sem_nome_nem_foto(jsonb);
drop function privado.gatilho_ligacao_sem_nome_nem_foto();
drop function privado.gatilho_conta_sem_nome_nem_foto();
drop function privado.gatilho_auditoria_sem_nome();
drop function privado.apagar_entradas_nao_terminadas(integer);
delete from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500');

do $confere$ begin
  if (select max(version) from supabase_migrations.schema_migrations) <> '20261219234000'
     or (select count(*) from supabase_migrations.schema_migrations) <> 261
     or (select count(*) from supabase_migrations.schema_migrations where version in ('20261220110000','20261220110500')) <> 0 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo 20261219234000, 261 versões, 0 do pacote)';
  end if;
end $confere$;
commit;
