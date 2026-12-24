-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
begin read only;
with f(nome, antes, depois) as (values
    ('privado.acionar_sincronizacao_documento_casa', 'ausente', '06f65bf77f9ab0b1218031dde4740ef5'),
    ('privado.conta_do_documento', 'ausente', '379b84e2ecc6295f139ed185caf9b113'),
    ('privado.documento_em_mascara', 'ausente', 'cb83b2d048ee1a1bb728513b61ec440e'),
    ('privado.documento_valido', 'd2bd497fd6d4c97db4e8564ff6fa5cf1', '164c69cf20da6e232539b78d0f9feba9'),
    ('privado.exigir_resposta_inteira', 'ausente', '11d84371177ad157a5c01e73d06aaa44'),
    ('privado.limite_de_documento_excedido', 'ausente', '7f51c289d9ca7d0958082c6d3457b501'),
    ('privado.limpar_documentos_conta_anonimizada', 'ausente', 'a90aa90aa05bd04134ff73f877ffbe3c'),
    ('privado.meus_dados', '49f266143660f89538930d041381dc94', '08c47cad293b2589f5d73fbc1e86e122'),
    ('privado.normalizar_documento', 'ausente', '5d26697ffd54cb8c04bc8c9e2a8be08d'),
    ('privado.recusar_sem_desfazer', 'ausente', '49c49b23daf82e9015c2da31315bd5b7'),
    ('privado.rede_da_requisicao', 'ausente', 'e2a3178bef1e8821aa7aff2fa1cbdbf3'),
    ('privado.reindexar_documentos_estabelecimento', 'ausente', '80a9d456c033734a53b4c82a61222e49'),
    ('privado.reservar_reenvio_desafio', '88d55e19b14509ecfe97b856257b48a9', '6726b805280bd58058744eed45c3ad16'),
    ('privado.resolver_login_por_documento', 'ausente', 'e6a4efdafc5c07eed1b4c345f2db4674'),
    ('privado.retirar_documento_da_conta', 'ausente', '053530fb5a80a8932c51ef22f57e41f0'),
    ('privado.sincronizar_documentos_da_casa', 'ausente', '225fb515e1b31c5ec2004165c29f21f9'),
    ('public.cadastrar_estabelecimento', '33a5df68a0f528ca913c1bdf9d20ed1c', 'b8cccba79494d07053b20ef8e239eb1c'),
    ('public.configuracao_do_app', '33ac89edd7bf7467d1b35dab5c9efb74', 'bea93ee75262524150f1324f87afc850'),
    ('public.conta_em_json', '59dc0d104c4fda1f470023c6a1707cee', '7eb8b6fad755de7e3e331612d22cc8b4'),
    ('public.criar_conta', 'bf642262b7f2c49bbce09c62ad677ebb', 'fc6c24a54d5b1e0b4e8fd818b8eb2884'),
    ('public.informar_documento', 'ausente', '6eead8b0438301def91d139b3cac498b'),
    ('public.vaga_publica', 'bf9e46d67d73d88583546c10f4eca7f3', 'c1f74bd04aca0a8e0ce5d1659ec43349')
), atual as (
  select f.*, coalesce((select string_agg(md5(p.prosrc), ',' order by md5(p.prosrc)) from pg_proc p
                         where p.pronamespace = split_part(f.nome, '.', 1)::regnamespace
                           and p.proname = split_part(f.nome, '.', 2)), 'ausente') as agora
    from f
), julgada as (
  select nome, case agora when depois then 'depois' when antes then 'antes' else 'DIFERENTE' end as situacao from atual
)
select 1, 'historico do pacote', count(*) || ' de 6' from supabase_migrations.schema_migrations where version in ('20261127041000','20261127051000','20261216120000','20261216153000','20261216170000','20261224280000')
union all
select 2, 'funcoes do pacote', count(*) filter (where situacao = 'antes') || ' antes, '
       || count(*) filter (where situacao = 'depois') || ' depois, ' || count(*) filter (where situacao = 'DIFERENTE') || ' DIFERENTES'
  from julgada
union all
select 3, 'funcao DIFERENTE', nome from julgada where situacao = 'DIFERENTE'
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
