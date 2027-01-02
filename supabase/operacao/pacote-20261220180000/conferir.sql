-- CONFERIR antes e depois. Só leitura.
-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão. Só a 20261220180000 (privado.excluir_conta).
select 'excluir_conta' as o_que,
       case (select coalesce(string_agg(md5(prosrc), ',' order by md5(prosrc)), 'ausente') from pg_proc
      where pronamespace = 'privado'::regnamespace and proname = 'excluir_conta')
         when '08ef93fba5ea64184f06e67f25d7f056' then 'a da main'
         when '8ed71b7dc02355d66aade43a21e53c67' then 'a da 20261220180000'
         else 'OUTRA: pare' end as valor
union all
select 'historico', max(version) || ' | ' || count(*) || ' | a 20261220180000: ' || count(*) filter (where version = '20261220180000')
  from supabase_migrations.schema_migrations
union all
select 'pedidos de exclusao (pendentes | concluidos)',
       count(*) filter (where estado = 'pendente') || ' | ' || count(*) filter (where estado = 'concluido')
  from public.pedido_de_exclusao;
