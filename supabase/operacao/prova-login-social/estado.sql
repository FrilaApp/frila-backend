-- O que o banco guarda das entradas pela Apple e pelo Google e das entradas não terminadas. Só leitura, e só
-- contagens, nomes de chave e datas: nenhum e-mail, nome, foto, identificador ou chave de acesso é mostrado.
-- Roda antes e depois das migrações 20261220110000 e 20261220110500, no teste e no real.
\set ON_ERROR_STOP on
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
