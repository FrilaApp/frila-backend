-- Pacote de 24/12/2026 (só funções Edge). Só leitura: o que as cinco funções usam no banco e o movimento.
-- Rode com `psql_url "$FRILA_DB_URL" -X -f supabase/operacao/pacote-20261224/conferir.sql`.
\pset format unaligned
\pset tuples_only on
\pset fieldsep '|'
set statement_timeout = '15s';
begin read only;
select 'historico', max(version), count(*) from supabase_migrations.schema_migrations;
select 'funcao', f, coalesce(has_function_privilege('postgres', to_regprocedure(f), 'execute')::text, 'NAO EXISTE')
  from (values ('privado.registrar_pedido_de_exclusao(uuid)'), ('privado.excluir_conta(uuid)'),
               ('privado.registrar_falha_execucao(text,text,jsonb)'), ('privado.meus_dados(uuid)'),
               ('privado.verificar_sessao_dispositivo_online(uuid,uuid)')) v(f);
-- A exclusão apaga o login por SQL, na mesma transação (não mais pela API de administração): o papel da
-- conexão das funções precisa poder apagar em auth.users e não pode ser barrado por RLS.
select 'apaga_login', has_table_privilege('postgres', 'auth.users', 'DELETE'), rolbypassrls from pg_roles where rolname = 'postgres';
select 'papel_da_exclusao', r.rolname, sum(s.calls)
  from extensions.pg_stat_statements s join pg_roles r on r.oid = s.userid
 where s.query ilike '%registrar_pedido_de_exclusao(%' or s.query ilike '%privado.excluir_conta(%' group by 2;
select 'barra_a_exclusao', conrelid::regclass::text from pg_constraint
 where contype = 'f' and confrelid = 'auth.users'::regclass and confdeltype in ('a', 'r');
select 'gatilho_no_delete', t.tgname from pg_trigger t
 where t.tgrelid = 'auth.users'::regclass and not t.tgisinternal and (t.tgtype & 8) <> 0;
select 'exige_aparelho_verificado', privado.exigir_dispositivo_verificado_ativo();
select 'colunas', table_name, string_agg(column_name, ',' order by column_name)
  from information_schema.columns
 where table_schema = 'privado' and table_name in ('dispositivos_confiaveis', 'desafios_dispositivo')
   and column_name in ('plataforma','criado_em','ultimo_uso_em','expira_em','revogado_em','email_normalizado',
                       'tentativas','reenvios','ultimo_reenvio_em','usado_em','usuario_id')
 group by table_name;
select 'turnos_confirmados_a_frente', count(*)
  from public.posicao p join public.vaga v on v.id = p.vaga_id
 where p.estado = 'confirmada' and p.fim_em > now()
   and v.estabelecimento_id <> 'de000000-0000-4000-8000-000000000010';
select 'movimento_15min', count(*) from auth.sessions where coalesce(refreshed_at, created_at) > now() - interval '15 minutes';
select 'falhas_de_exclusao_24h', count(*) from privado.falha_execucao where criado_em > now() - interval '24 hours';
rollback;
