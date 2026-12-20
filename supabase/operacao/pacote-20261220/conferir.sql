-- CONFERIR antes e depois do pacote de 20/12/2026. Só leitura; contagens, nomes de chave e hashes: nenhum dado de pessoa.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\set ON_ERROR_STOP on
select 'historico' as o_que, max(version), count(*), count(*) filter (where version in ('20261220110000','20261220110500','20261220120000')) as do_pacote
  from supabase_migrations.schema_migrations;
select 'funcao' as o_que, f.nome,
       case when p.oid is null then 'ausente' when md5(p.prosrc) = f.depois then 'depois' else 'DIFERENTE' end as estado
  from (values
    ('privado.ligacao_sem_nome_nem_foto(jsonb)', '7d2e9bb66e57a820f010f775b624ecb9'),
    ('privado.metadados_sem_nome_nem_foto(jsonb)', '78a74fae4fddb32d5a80dc9811ab9b1d'),
    ('privado.gatilho_ligacao_sem_nome_nem_foto()', 'a86d24cf27f3cb27f6a510e106355e4a'),
    ('privado.gatilho_conta_sem_nome_nem_foto()', '4ab62354600c52d38266f65687e0a0c7'),
    ('privado.gatilho_auditoria_sem_nome()', '696ca5ef76157095131185839838b7a7'),
    ('privado.apagar_entradas_nao_terminadas(integer)', '53535527ed67b0df7ef3027cfbdd1edd')
  ) f(nome, depois)
  left join pg_proc p on p.oid = to_regprocedure(f.nome)
 order by f.nome;
select 'saude' as o_que, case md5(prosrc) when '18d8080a64255fc84616ae9a18a487a4' then 'antes' when '6b0eb4598bd09374f21f976025de12f8' then 'depois' else 'DIFERENTE' end as estado
  from pg_proc where oid = to_regprocedure('privado.verificar_saude()');
-- Para escolher a hora: quantas sessões foram criadas ou renovadas nos últimos 15 minutos.
select 'movimento_15min' as o_que, count(*) from auth.sessions where coalesce(updated_at, created_at) > now() - interval '15 minutes';
select 'intocados' as o_que, (select count(*) from auth.users) as contas, (select count(*) from auth.identities) as ligacoes,
       (select count(*) from auth.sessions) as sessoes;

-- ═══ supabase/operacao/prova-login-social/estado.sql ═══
-- O que o banco guarda das entradas pela Apple e pelo Google e das entradas não terminadas. Só leitura, e só
-- contagens, nomes de chave e datas: nenhum e-mail, nome, foto, identificador ou chave de acesso é mostrado.
-- Roda antes e depois das migrações 20261220110000 e 20261220110500, no teste e no real.
begin transaction read only;
set local statement_timeout = '30s';

select 'gatilhos_ligados' as o_que, count(*) from pg_trigger where tgname = 'frila_sem_nome_nem_foto' and tgenabled = 'O';

-- Ligações sociais: quantas têm algum campo além do permitido, e os nomes das chaves que existem.
with l as (
  select i.provider, i.identity_data as d,
         (i.identity_data - array['sub','iss','provider_id','email','email_verified','phone_verified','custom_claims']) <> '{}'
         or (coalesce(i.identity_data -> 'custom_claims', '{}') - 'is_private_email') <> '{}' as a_mais
    from auth.identities i where i.provider not in ('email', 'phone')
)
select 'ligacoes' as o_que, provider, count(*) as total, count(*) filter (where a_mais) as com_campo_a_mais,
       (select string_agg(distinct k, ',' order by k) from l o, jsonb_object_keys(o.d) k where o.provider = l.provider) as chaves
  from l group by provider order by provider;

select 'contas' as o_que, count(*) as total,
       count(*) filter (where raw_user_meta_data ?| array['name','full_name','given_name','family_name','middle_name',
         'first_name','last_name','nickname','preferred_username','user_name','username','display_name','slug','profile',
         'website','picture','avatar_url','avatar','photo','photo_url']) as com_nome_ou_foto
  from auth.users;

-- Pelo texto, não por jsonb: um json que o jsonb recusa derrubaria a conferência.
select 'auditoria' as o_que, count(*) as total, count(*) filter (where payload::text like '%"actor_name"%') as com_nome
  from auth.audit_log_entries;

-- Uma linha por ligação social usada nas últimas 24 h (as entradas de prova). `entrou_de_novo`: a 2ª entrada chegou.
select 'entrada_recente' as o_que, row_number() over (order by i.created_at) as n, i.provider,
       i.last_sign_in_at > i.created_at + interval '1 second' as entrou_de_novo,
       (select string_agg(k, ',' order by k) from jsonb_object_keys(i.identity_data) k) as chaves_da_ligacao,
       (select string_agg(k, ',' order by k) from jsonb_object_keys(coalesce(u.raw_user_meta_data, '{}')) k) as chaves_da_conta,
       i.identity_data #>> '{custom_claims,is_private_email}' as email_oculto
  from auth.identities i join auth.users u on u.id = i.user_id
 where i.provider not in ('email', 'phone') and i.last_sign_in_at > now() - interval '24 hours';

select 'entradas_nao_terminadas' as o_que, count(*) as total,
       count(*) filter (where created_at <= now() - interval '1 day') as com_mais_de_1_dia,
       count(*) filter (where created_at <= now() - interval '2 days') as com_mais_de_2_dias,
       count(*) filter (where coalesce(provider_access_token, '') <> '' or coalesce(provider_refresh_token, '') <> '') as com_chave,
       min(created_at)::date as mais_antiga
  from auth.flow_state;

select 'job' as o_que, jobname, schedule, active from cron.job where jobname = 'apagar_entradas_nao_terminadas';
select 'rodada' as o_que, d.status, d.return_message, d.start_time
  from cron.job_run_details d join cron.job j using (jobid)
 where j.jobname = 'apagar_entradas_nao_terminadas'
 order by d.start_time desc limit 3;

rollback;
