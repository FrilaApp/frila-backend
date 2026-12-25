-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
begin read only;
set local search_path = '';
with f(nome, antes, depois) as (values
    ('privado.acionar_sincronizacao_documento_casa', 'ausente', '8f208aaf1d66480f6a41e500eb59832e'),
    ('privado.conta_do_documento', 'ausente', '7f04d940b2a51bd4c630fe1e354fb04c'),
    ('privado.documento_em_mascara', 'ausente', '323f7dcc8760fdaa258513c9d6b6cc5a'),
    ('privado.documento_valido', 'b8b1443c344f8526db06db76d6d8ce8b', '3927a2ac04f4e5946c54858d17abf06d'),
    ('privado.exigir_resposta_inteira', 'ausente', '0893766cc538a5f98a8b0aef67d0befe'),
    ('privado.limite_de_documento_excedido', 'ausente', 'ecb39ff5ac0206a0b5761df50c3b17e8'),
    ('privado.limpar_documentos_conta_anonimizada', 'ausente', 'e791bbabd73fe9685a4970d821d74934'),
    ('privado.meus_dados', '27d86f9d403e4c0db12caa9e87faaa55', 'e74f806d4bbb23febd6ebf78f0c6d92f'),
    ('privado.normalizar_documento', 'ausente', 'f53307040d182d511668085de0557be2'),
    ('privado.recusar_sem_desfazer', 'ausente', '9ce964443c3a42cc61876ffe3cc7d27c'),
    ('privado.rede_da_requisicao', 'ausente', '84e8aaab2008891ab53c40834602a992'),
    ('privado.reindexar_documentos_estabelecimento', 'ausente', '06721c5882a48415f40634e60fccf398'),
    ('privado.reservar_reenvio_desafio', '29b5416e5bb2b1df3b39f5591df8f7db', 'a97ec42647047e6d04d2d5b98fd2dc36'),
    ('privado.resolver_login_por_documento', 'ausente', '9499f6a69d89fb12e1c4054cb2884465'),
    ('privado.retirar_documento_da_conta', 'ausente', '575b909cf3ae5909d1d6a9ca95997621'),
    ('privado.sincronizar_documentos_da_casa', 'ausente', '2a4c9786565f3e6b8b81afe8777abdcb'),
    ('public.cadastrar_estabelecimento', '77b6c4da6e1b3742a5fba29baa50da82', 'c9e8c3235ffb549fa0c76bade312de13'),
    ('public.configuracao_do_app', 'bbdb5f7190ee605171117c42f83f034b', 'fc2967c64e48f9b18a2ee2a82d4d664e'),
    ('public.conta_em_json', '92432bacd60b8e4a63339c662b51f258', '319e9f4207f389678907c5d701b1909c'),
    ('public.criar_conta', 'b2e9b6d03d484a2d84b749fcca56d4d7', 'd743a944fce07fde82aed03c8b371fc3'),
    ('public.informar_documento', 'ausente', '9b5bc751219c776ff09b05d329cf4b94'),
    ('public.vaga_publica', '30bef801202cbbc0758eeddd43ef0fb5', '02ba96a42c4c5b33ed3ec5893bb4304b'),
    ('privado.verificar_saude', 'bf8c323b1d5608415c5ce9406725cfae', 'a09c2026f686fbd966d326d3bc39c66a'),
    ('public.estabelecimento.estabelecimento_documento_check', 'da7527d8a95b856f16503b9178d44bae', '77940defdbbb8cb13e05c98bb7aec465'),
    ('privado.recurso_versao_minima.recurso_versao_minima_recurso', '99c5d8ebf3c46f8473349887ba834eeb', 'fb0963b4d1723243ef2416d0fce251f0')
), atual as (
  select f.*, case f.nome
      when 'privado.acionar_sincronizacao_documento_casa' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'acionar_sincronizacao_documento_casa')
      when 'privado.conta_do_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'conta_do_documento')
      when 'privado.documento_em_mascara' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_em_mascara')
      when 'privado.documento_valido' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_valido')
      when 'privado.exigir_resposta_inteira' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'exigir_resposta_inteira')
      when 'privado.limite_de_documento_excedido' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limite_de_documento_excedido')
      when 'privado.limpar_documentos_conta_anonimizada' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limpar_documentos_conta_anonimizada')
      when 'privado.meus_dados' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'meus_dados')
      when 'privado.normalizar_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'normalizar_documento')
      when 'privado.recusar_sem_desfazer' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'recusar_sem_desfazer')
      when 'privado.rede_da_requisicao' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'rede_da_requisicao')
      when 'privado.reindexar_documentos_estabelecimento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reindexar_documentos_estabelecimento')
      when 'privado.reservar_reenvio_desafio' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reservar_reenvio_desafio')
      when 'privado.resolver_login_por_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'resolver_login_por_documento')
      when 'privado.retirar_documento_da_conta' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'retirar_documento_da_conta')
      when 'privado.sincronizar_documentos_da_casa' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'sincronizar_documentos_da_casa')
      when 'public.cadastrar_estabelecimento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'cadastrar_estabelecimento')
      when 'public.configuracao_do_app' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'configuracao_do_app')
      when 'public.conta_em_json' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'conta_em_json')
      when 'public.criar_conta' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'criar_conta')
      when 'public.informar_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'informar_documento')
      when 'public.vaga_publica' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'vaga_publica')
      when 'privado.verificar_saude' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'verificar_saude')
      when 'public.estabelecimento.estabelecimento_documento_check' then (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'public.estabelecimento'::regclass and conname = 'estabelecimento_documento_check')
      when 'privado.recurso_versao_minima.recurso_versao_minima_recurso' then (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso')
    end as agora
    from f
), julgada as (
  select nome, case agora when depois then 'depois' when antes then 'antes' else 'DIFERENTE' end as situacao from atual
)
select 1, 'historico do pacote', count(*) || ' de 8' from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000','20261225140000','20261225150000')
union all
select 2, 'objetos do pacote', count(*) filter (where situacao = 'antes') || ' antes, '
       || count(*) filter (where situacao = 'depois') || ' depois, ' || count(*) filter (where situacao = 'DIFERENTE') || ' DIFERENTES'
  from julgada
union all
select 3, 'objeto DIFERENTE', nome from julgada where situacao = 'DIFERENTE'
union all
select 4, 'chave da entrada por documento no cofre', count(*)::text from vault.secrets where name = 'documento_pepper'
union all
select 5, 'chaves de envio de documento no cofre (tem de ser 0)', count(*)::text from vault.secrets where name in ('storage_url', 'storage_jwt_secret')
union all
select 6, 'pedidos de verificacao de identidade (tem de ser 0)', count(*)::text from privado.verificacao_identidade
union all
select 7, 'casas (cpf | cnpj | outras)', count(*) filter (where length(documento) = 11) || ' | '
       || count(*) filter (where length(documento) = 14) || ' | ' || count(*) filter (where documento is null) from public.estabelecimento
union all
select 8, 'casas sem ninguem (cpf | cnpj)', count(*) filter (where length(documento) = 11) || ' | ' || count(*) filter (where length(documento) = 14)
  from public.estabelecimento e where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 9, 'maior numero de contas numa casa', coalesce(max(n), 0)::text from (select count(*) as n from public.membro_estabelecimento group by estabelecimento_id) c
union all
select 10, 'contas e sessoes', (select count(*) from auth.users) || ' | ' || (select count(*) from auth.sessions)
union all
select 11, 'sessoes renovadas em 15 min', count(*)::text from auth.sessions where coalesce(refreshed_at::timestamptz, created_at) > now() - interval '15 minutes'
union all
-- O prazo das RPCs tem de ser menor que o do registro de comando lento.
select 13, 'prazo por comando: ' || rolname, coalesce((select c from unnest(rolconfig) c where c like 'statement_timeout=%'), 'SEM PRAZO')
  from pg_roles where rolname in ('authenticated', 'authenticator')
union all
-- Se o banco registrar comando com os valores, o documento digitado pode ficar no registro (ver ROTEIRO.md).
select 12, 'registro do banco: ' || name, setting from pg_settings
 where name in ('log_statement', 'log_min_duration_statement', 'log_min_duration_sample', 'log_parameter_max_length_on_error',
                'auto_explain.log_min_duration', 'auto_explain.log_nested_statements', 'pgaudit.log', 'pgaudit.log_parameter')
order by 1, 2, 3;
rollback;
