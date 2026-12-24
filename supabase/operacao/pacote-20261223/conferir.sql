-- CONFERIR antes e depois do pacote de 23/12/2026. Só leitura; contagens e hashes: nenhum dado de pessoa.
-- Gerado por scripts/gerar-pacote-20261223.py; não edite à mão. Uma consulta só, para o editor do painel mostrar tudo.
with f(nome, antes, depois) as (values
    ('privado.acionar_sincronizacao_documento_casa', 'ausente', '06f65bf77f9ab0b1218031dde4740ef5'),
    ('privado.criar_desafio_dispositivo', 'fb8f5445b3967b1443f02bac30d6e0c4', '3c4166ced0d11fe33b875dd7db26a139'),
    ('privado.documento_em_mascara', 'ausente', 'cb83b2d048ee1a1bb728513b61ec440e'),
    ('privado.documento_valido', 'd2bd497fd6d4c97db4e8564ff6fa5cf1', '164c69cf20da6e232539b78d0f9feba9'),
    ('privado.excluir_conta', '08ef93fba5ea64184f06e67f25d7f056', 'fbe714710aeddfe726a462bf4e409d8b'),
    ('privado.limpar_casas_pf_sem_membros', 'ausente', 'd67154a910c4079d9590403dd516653b'),
    ('privado.limpar_contas_anonimizadas', '4badbaf62ac5a259f82474e3a302c073', 'd6de948a18ae33fb1a5d191228bd1235'),
    ('privado.limpar_documentos_conta_anonimizada', 'ausente', 'a90aa90aa05bd04134ff73f877ffbe3c'),
    ('privado.marcar_casas_pf_orfas_anteriores', 'ausente', '4aeae8ae19b56d63b252874efd087bb4'),
    ('privado.meus_dados', '49f266143660f89538930d041381dc94', '08c47cad293b2589f5d73fbc1e86e122'),
    ('privado.midia_em_json', '1188433c7b8550cacb1dd8c6b3ca9f72', '106c37fa9f8e3fc19a3ad30f7668bbe9'),
    ('privado.normalizar_documento', 'ausente', '5d26697ffd54cb8c04bc8c9e2a8be08d'),
    ('privado.reindexar_documentos_estabelecimento', 'ausente', '80a9d456c033734a53b4c82a61222e49'),
    ('privado.reservar_reenvio_desafio', '88d55e19b14509ecfe97b856257b48a9', '6726b805280bd58058744eed45c3ad16'),
    ('privado.resolver_login_por_documento', 'ausente', 'e6a4efdafc5c07eed1b4c345f2db4674'),
    ('privado.sincronizar_documentos_da_casa', 'ausente', '5c242cde30bf017d47f11b6b80eafd2c'),
    ('privado.turno_em_json', 'ce206b01a604bfad8132ca03f8823766', 'ce206b01a604bfad8132ca03f8823766'),
    ('public.aceitar_convite_membro', '35dafaf2f51818a78b1d7430840c1086', '57e37dc1592bbaf6ebf543e34e786846'),
    ('public.cadastrar_estabelecimento', '33a5df68a0f528ca913c1bdf9d20ed1c', 'b8cccba79494d07053b20ef8e239eb1c'),
    ('public.configuracao_do_app', '33ac89edd7bf7467d1b35dab5c9efb74', 'bea93ee75262524150f1324f87afc850'),
    ('public.conta_em_json', '59dc0d104c4fda1f470023c6a1707cee', '7eb8b6fad755de7e3e331612d22cc8b4'),
    ('public.criar_conta', 'bf642262b7f2c49bbce09c62ad677ebb', '8309398213aade5233ddaed49d778b3b'),
    ('public.detalhe_vaga', '397aeec5807fce225dce79b3e2fed297', '5416c75d73bb55fc11b874b568878eca'),
    ('public.informar_documento', 'ausente', 'd6e1a00d93ec45b9b1238e69963d3d6d'),
    ('public.painel_estabelecimento', '0d885a9db98233e963ef27bdcea724ad', '4405d075c05df41450a5ae6dc316de14'),
    ('public.publicar_vaga', 'a34a5845fabcfdb57154b67f27050bf1', 'c107012c09c4e1116b9c50bae1c6b0e0'),
    ('public.solicitar_upload_midia_v2', 'ausente', '939ced7ade78d6d8cebeb4853270975d'),
    ('public.vaga_publica', 'bf9e46d67d73d88583546c10f4eca7f3', 'c1f74bd04aca0a8e0ce5d1659ec43349')
), atual as (
  -- Com a 20261220180000 já aplicada à parte, o "antes" da excluir_conta é o corpo dela (a mesma regra do aplicar.sql).
  select f.nome,
         case when f.nome = 'privado.excluir_conta' and exists (select 1 from supabase_migrations.schema_migrations where version = '20261220180000'
                 and statements = array['aplicada pelo pacote da 20261220180000, sozinha'])
              then '8ed71b7dc02355d66aade43a21e53c67' else f.antes end as antes,
         f.depois,
         coalesce((select string_agg(md5(p.prosrc), ',' order by md5(p.prosrc)) from pg_proc p
                    where p.pronamespace = split_part(f.nome, '.', 1)::regnamespace
                      and p.proname = split_part(f.nome, '.', 2)), 'ausente') as agora
    from f
)
select 1 as ordem, 'historico' as o_que,
       max(version) || ' | ' || count(*) || ' | do pacote: ' || count(*) filter (where version in ('20261126120000','20261127041000','20261127050000','20261127051000','20261127060000','20261127070000','20261127071000','20261127072000','20261127100000','20261127110000','20261202140000','20261216120000','20261216153000','20261216170000','20261219230000','20261220180000','20261223050000','20261223060000')) as valor
  from supabase_migrations.schema_migrations
union all
select 2, 'funcoes', count(*) filter (where agora = antes) || ' antes, ' || count(*) filter (where agora = depois) || ' depois, '
       || count(*) filter (where agora not in (antes, depois)) || ' DIFERENTES' from atual
union all
select 3, 'funcao diferente', nome from atual where agora not in (antes, depois)
union all
select 4, 'casas sem ninguem (cpf | cnpj)',
       count(*) filter (where length(documento) = 11) || ' | ' || count(*) filter (where length(documento) = 14)
  from public.estabelecimento e
 where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 5, 'dependentes das casas cpf sem ninguem (vagas | turnos)',
       count(distinct v.id) || ' | ' || count(distinct t.id)
  from public.estabelecimento e
  join public.vaga v on v.estabelecimento_id = e.id
  left join public.posicao p on p.vaga_id = v.id
  left join public.turno t on t.posicao_id = p.id
 where e.documento ~ '^[0-9]{11}$'
   and not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
union all
select 5, 'fotos das casas cpf sem ninguem', count(*)::text from privado.midia m
  join public.estabelecimento e on e.id = m.estabelecimento_id
 where e.documento ~ '^[0-9]{11}$'
   and not exists (select 1 from public.membro_estabelecimento x where x.estabelecimento_id = e.id)
union all
select 6, 'documento_pepper no vault', count(*)::text from vault.secrets where name = 'documento_pepper'
union all
select 7, 'jobs do cron (total | ativos)', count(*) || ' | ' || count(*) filter (where active) from cron.job
union all
select 8, 'contas e sessoes', (select count(*) from auth.users) || ' | ' || (select count(*) from auth.sessions)
union all
select 9, 'sessoes renovadas em 15 min', count(*)::text from auth.sessions
 where coalesce(updated_at, created_at) > now() - interval '15 minutes'
order by 1, 3;
