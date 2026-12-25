-- CONFERIR antes e depois. Só leitura: contagens e resumos, nenhum dado de pessoa.
-- Gerado por scripts/gerar-pacote-entrada-documento.py; não edite à mão. Leia o ROTEIRO.md antes.
begin read only;
set local search_path = '';
set local TimeZone = 'UTC';
set local DateStyle = 'ISO, MDY';
set local IntervalStyle = 'postgres';
set local quote_all_identifiers = 'off';
set local standard_conforming_strings = 'on';
select 0, 'retrato', (with esquema as (select oid, nspname, nspowner, nspacl from pg_namespace where nspname in ('public', 'privado')),
    de_extensao as (select classid, objid from pg_depend where deptype = 'e'),
    rel as (select c.* from pg_class c join esquema e on e.oid = c.relnamespace
             where not exists (select 1 from de_extensao x where x.classid = 'pg_class'::regclass and x.objid = c.oid)),
    fn as (select f.* from pg_proc f join esquema e on e.oid = f.pronamespace
            where not exists (select 1 from de_extensao x where x.classid = 'pg_proc'::regclass and x.objid = f.oid)),
    tipo as (select t.* from pg_type t join esquema e on e.oid = t.typnamespace
              where t.typtype in ('e', 'd', 'r') or (t.typtype = 'c' and t.typrelid in (select oid from rel where relkind = 'c'))),
    linha (grupo, t) as (
      select 'tabelas', concat_ws('|', r.oid::regclass, r.relkind, r.relpersistence, r.relrowsecurity, r.relforcerowsecurity, r.reloptions,
             case when r.relkind in ('v', 'm') then pg_get_viewdef(r.oid) end) from rel r where r.relkind not in ('i', 'I')
      union all
      select 'colunas', concat_ws('|', r.oid::regclass, a.attname, format_type(a.atttypid, a.atttypmod), a.attnotnull, a.attidentity, a.attgenerated,
             a.attcollation, pg_get_expr(d.adbin, d.adrelid))
        from rel r join pg_attribute a on a.attrelid = r.oid and a.attnum > 0 and not a.attisdropped
        left join pg_attrdef d on d.adrelid = r.oid and d.adnum = a.attnum where r.relkind not in ('i', 'I')
      union all
      select 'sequencias', concat_ws('|', r.oid::regclass, q.seqstart, q.seqincrement, q.seqmin, q.seqmax, q.seqcache, q.seqcycle)
        from rel r join pg_sequence q on q.seqrelid = r.oid
      union all
      select 'restricoes', concat_ws('|', c.conrelid::regclass, c.contypid::regtype, c.conname, pg_get_constraintdef(c.oid), c.convalidated)
        from pg_constraint c join esquema e on e.oid = c.connamespace
      union all
      select 'indices', concat_ws('|', pg_get_indexdef(i.indexrelid), i.indisvalid) from pg_index i join rel r on r.oid = i.indrelid
      union all
      select 'gatilhos', concat_ws('|', pg_get_triggerdef(g.oid), g.tgenabled) from pg_trigger g join rel r on r.oid = g.tgrelid
       where not g.tgisinternal
      union all
      select 'funcoes', case when f.prokind = 'a' then f.oid::regprocedure::text else pg_get_functiondef(f.oid) end from fn f
      union all
      select 'politicas', concat_ws('|', o.polrelid::regclass, o.polname, o.polcmd, o.polpermissive, o.polroles::regrole[],
             pg_get_expr(o.polqual, o.polrelid), pg_get_expr(o.polwithcheck, o.polrelid)) from pg_policy o join rel r on r.oid = o.polrelid
      union all
      select 'tipos', concat_ws('|', t.oid::regtype, t.typtype, format_type(t.typbasetype, t.typtypmod), t.typnotnull, t.typdefault,
             (select string_agg(enumlabel, ',' order by enumsortorder) from pg_enum where enumtypid = t.oid)) from tipo t
      union all
      select 'donos', concat_ws('|', e.nspname, pg_get_userbyid(e.nspowner)) from esquema e
      union all
      select 'donos', concat_ws('|', r.oid::regclass, pg_get_userbyid(r.relowner)) from rel r
      union all
      select 'donos', concat_ws('|', f.oid::regprocedure, pg_get_userbyid(f.proowner)) from fn f
      union all
      select 'donos', concat_ws('|', t.oid::regtype, pg_get_userbyid(t.typowner)) from tipo t
      union all
      select 'permissoes', concat_ws('|', e.nspname, coalesce((select string_agg(a, ',' order by a) from unnest(e.nspacl::text[]) a), 'padrao')) from esquema e
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, coalesce((select string_agg(a, ',' order by a) from unnest(r.relacl::text[]) a), 'padrao')) from rel r
      union all
      select 'permissoes', concat_ws('|', r.oid::regclass, a.attname, coalesce((select string_agg(a, ',' order by a) from unnest(a.attacl::text[]) a), 'padrao'))
        from rel r join pg_attribute a on a.attrelid = r.oid where a.attacl is not null and not a.attisdropped
      union all
      select 'permissoes', concat_ws('|', f.oid::regprocedure, coalesce((select string_agg(a, ',' order by a) from unnest(f.proacl::text[]) a), 'padrao')) from fn f
      union all
      select 'permissoes', concat_ws('|', t.oid::regtype, coalesce((select string_agg(a, ',' order by a) from unnest(t.typacl::text[]) a), 'padrao')) from tipo t
      union all
      select 'permissoes', concat_ws('|', pg_get_userbyid(d.defaclrole), d.defaclnamespace::regnamespace, d.defaclobjtype, coalesce((select string_agg(a, ',' order by a) from unnest(d.defaclacl::text[]) a), 'padrao'))
        from pg_default_acl d join esquema e on e.oid = d.defaclnamespace
      union all
      select 'comentarios', concat_ws('|', pg_describe_object(d.classoid, d.objoid, d.objsubid), d.description) from pg_description d
       where (d.classoid = 'pg_namespace'::regclass and d.objoid in (select oid from esquema))
          or (d.classoid = 'pg_class'::regclass and d.objoid in (select oid from rel))
          or (d.classoid = 'pg_proc'::regclass and d.objoid in (select oid from fn))
          or (d.classoid = 'pg_type'::regclass and d.objoid in (select oid from tipo))
          or (d.classoid = 'pg_constraint'::regclass and d.objoid in (select c.oid from pg_constraint c join esquema e on e.oid = c.connamespace))
          or (d.classoid = 'pg_trigger'::regclass and d.objoid in (select g.oid from pg_trigger g join rel r on r.oid = g.tgrelid))
          or (d.classoid = 'pg_policy'::regclass and d.objoid in (select o.oid from pg_policy o join rel r on r.oid = o.polrelid))
      union all
      select 'configuracao', to_jsonb(x)::text from privado.config_auth x
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso x where x.chave = 'documento_profissional_obrigatorio'
      union all
      select 'configuracao', to_jsonb(x)::text from privado.recurso_versao_minima x where x.recurso = 'documento_profissional_obrigatorio'
    )
    select string_agg(g.grupo || ':' || g.resumo, ';' order by g.grupo)
      from (select n.grupo, md5(coalesce(string_agg(l.t, E'\n' order by l.t collate "C"), '')) as resumo
              from unnest(array['tabelas', 'colunas', 'sequencias', 'restricoes', 'indices', 'gatilhos', 'funcoes', 'politicas', 'tipos', 'donos', 'permissoes', 'comentarios', 'configuracao']) n(grupo) left join linha l on l.grupo = n.grupo
             group by n.grupo) g);
with f(nome, antes, depois) as (values
    ('privado.acionar_sincronizacao_documento_casa', 'ausente', 'b0340f3a4128c00839bb76509f07ebd2'),
    ('privado.conta_do_documento', 'ausente', 'b35dd460f1a97d1769d2c6e2d671a509'),
    ('privado.documento_em_mascara', 'ausente', '02c38bd45eb2a0c13e58934c59ce5cae'),
    ('privado.documento_valido', '7282c2be7c5327dbe901d1b4e815bce8', 'c8d8d274bc9248bc33558e83c8fd3f2a'),
    ('privado.exigir_resposta_inteira', 'ausente', '390582ad6dad39f95e96e7fdd4476ca2'),
    ('privado.limite_de_documento_excedido', 'ausente', '54c0321c541dd16e91f2d0ced5abecf1'),
    ('privado.limpar_documentos_conta_anonimizada', 'ausente', '2195b9461784c0718caf75d7c5dad2e3'),
    ('privado.meus_dados', '3be23a6c1f2616d207f5ae9aa9c7805f', 'c9ff261e951e1ae9424bf2badea16772'),
    ('privado.normalizar_documento', 'ausente', 'acb9e5a7f4350b8e99af31b5724de79b'),
    ('privado.recusar_sem_desfazer', 'ausente', '6f13a23408f3e4f881b150c741c1e4e8'),
    ('privado.rede_da_requisicao', 'ausente', 'e971404a2c2b339dcde81bd36775db5b'),
    ('privado.reindexar_documentos_estabelecimento', 'ausente', '99f2b0e8521941dd99e7b9d78c3ba848'),
    ('privado.reservar_reenvio_desafio', '84c75e70a294c4d52008d335e41be7cb', 'd0f7d913dc44d6ef5a54a74a2c28e760'),
    ('privado.resolver_login_por_documento', 'ausente', '4057d8b21f8503fd9f792bac99d68f5f'),
    ('privado.retirar_documento_da_conta', 'ausente', 'e044d54068c316d054a92476e054a00a'),
    ('privado.sincronizar_documentos_da_casa', 'ausente', '43d658ef1e9a0b68ae82afbb939911d5'),
    ('public.cadastrar_estabelecimento', '4e81ac18af5c5e2b71c2371381ba8cbd', '0ecfcff2f47895707b5400c6874297a2'),
    ('public.configuracao_do_app', '6d756ff4c2adc12a1171b9250532dd29', 'd658521873ed97e9a1f70e104dd5dec7'),
    ('public.conta_em_json', 'f739a8cafe27bdcfdb00e75c5ab8829f', '42e02352a21be0f027ac7b68ba3bfeba'),
    ('public.criar_conta', '14f177f36fc6aa529fdb4c2e08da65bc', '11b506e6e437b8e6f91beae0ad803688'),
    ('public.informar_documento', 'ausente', 'fca4a69e8d732e12fa2c451f5f155eb9'),
    ('public.vaga_publica', '71561af3cdd64de50c37a4f5d4ecad47', '54d0d2ef980d72e126ad7921eb9d15fb'),
    ('privado.verificar_saude', '7d319cc5b5f98cc6a81afea5a448d793', '860a50e41d21fcda7514d11c55321137'),
    ('public.estabelecimento.estabelecimento_documento_check', 'da7527d8a95b856f16503b9178d44bae', '77940defdbbb8cb13e05c98bb7aec465'),
    ('privado.recurso_versao_minima.recurso_versao_minima_recurso', '99c5d8ebf3c46f8473349887ba834eeb', 'fb0963b4d1723243ef2416d0fce251f0'),
    ('privado.identificador_documento', 'ausente', '1f746c26b54ea4cf0b1f737771e775dc'),
    ('privado.documento_reindexamento', 'ausente', '6770693ef557ea68ee6ae549a24e16df')
), atual as (
  select f.*, case f.nome
      when 'privado.acionar_sincronizacao_documento_casa' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'acionar_sincronizacao_documento_casa')
      when 'privado.conta_do_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'conta_do_documento')
      when 'privado.documento_em_mascara' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_em_mascara')
      when 'privado.documento_valido' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'documento_valido')
      when 'privado.exigir_resposta_inteira' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'exigir_resposta_inteira')
      when 'privado.limite_de_documento_excedido' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limite_de_documento_excedido')
      when 'privado.limpar_documentos_conta_anonimizada' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'limpar_documentos_conta_anonimizada')
      when 'privado.meus_dados' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'meus_dados')
      when 'privado.normalizar_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'normalizar_documento')
      when 'privado.recusar_sem_desfazer' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'recusar_sem_desfazer')
      when 'privado.rede_da_requisicao' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'rede_da_requisicao')
      when 'privado.reindexar_documentos_estabelecimento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reindexar_documentos_estabelecimento')
      when 'privado.reservar_reenvio_desafio' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'reservar_reenvio_desafio')
      when 'privado.resolver_login_por_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'resolver_login_por_documento')
      when 'privado.retirar_documento_da_conta' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'retirar_documento_da_conta')
      when 'privado.sincronizar_documentos_da_casa' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'sincronizar_documentos_da_casa')
      when 'public.cadastrar_estabelecimento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'cadastrar_estabelecimento')
      when 'public.configuracao_do_app' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'configuracao_do_app')
      when 'public.conta_em_json' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'conta_em_json')
      when 'public.criar_conta' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'criar_conta')
      when 'public.informar_documento' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'informar_documento')
      when 'public.vaga_publica' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'vaga_publica')
      when 'privado.verificar_saude' then (select coalesce(string_agg(md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao')), ',' order by md5(pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner)
      || ' comentario=' || coalesce(obj_description(p.oid, 'pg_proc'), '')
      || ' permissoes=' || coalesce((select string_agg(a, ',' order by a) from unnest(p.proacl::text[]) a), 'padrao'))), 'ausente') from pg_proc p
      where p.pronamespace = 'privado'::regnamespace and p.proname = 'verificar_saude')
      when 'public.estabelecimento.estabelecimento_documento_check' then (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'public.estabelecimento'::regclass and conname = 'estabelecimento_documento_check')
      when 'privado.recurso_versao_minima.recurso_versao_minima_recurso' then (select coalesce(md5(string_agg(pg_get_constraintdef(oid), ',')), 'ausente') from pg_constraint
      where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso')
      when 'privado.identificador_documento' then (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.identificador_documento')), 'ausente'))
      when 'privado.documento_reindexamento' then (select coalesce((select md5(concat_ws(' | ', pg_get_userbyid(c.relowner), c.relrowsecurity, c.relforcerowsecurity,
      obj_description(c.oid, 'pg_class'), (select string_agg(a, ',' order by a) from unnest(c.relacl::text[]) a),
      (select string_agg(concat_ws(':', t.attname, format_type(t.atttypid, t.atttypmod), t.attnotnull, t.attidentity, t.attgenerated,
              pg_get_expr(d.adbin, d.adrelid), col_description(c.oid, t.attnum), (select string_agg(a, ',' order by a) from unnest(t.attacl::text[]) a)), ';' order by t.attname)
         from pg_attribute t left join pg_attrdef d on d.adrelid = t.attrelid and d.adnum = t.attnum
        where t.attrelid = c.oid and t.attnum > 0 and not t.attisdropped),
      (select string_agg(conname || ' ' || pg_get_constraintdef(oid), ';' order by conname) from pg_constraint where conrelid = c.oid),
      (select string_agg(pg_get_indexdef(indexrelid), ';' order by pg_get_indexdef(indexrelid)) from pg_index where indrelid = c.oid),
      (select string_agg(pg_get_triggerdef(oid), ';' order by tgname) from pg_trigger where tgrelid = c.oid and not tgisinternal),
      (select string_agg(concat_ws(':', polname, polcmd, pg_get_expr(polqual, polrelid), pg_get_expr(polwithcheck, polrelid), polroles::regrole[]), ';' order by polname)
         from pg_policy where polrelid = c.oid)))
    from pg_class c where c.oid = to_regclass('privado.documento_reindexamento')), 'ausente'))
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
