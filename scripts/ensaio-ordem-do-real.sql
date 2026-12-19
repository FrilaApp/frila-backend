-- O que o `desvio.sql` não olha e a ordem de aplicação pode mudar: a lista completa de permissões
-- (todos os papéis, inclusive PUBLIC), donos, comentários, ordem das colunas, políticas e gatilhos
-- fora dos nossos schemas, filas, baldes e as linhas que as migrações e a semente gravam.
-- Só o `scripts/ensaio-ordem-do-real.sh` usa, sempre no banco local.
with esquemas(nome) as (
  values ('public'), ('privado'), ('metrica'), ('requisicao')
),
funcoes as (
  select p.*, format('%s.%s(%s)', n.nspname, p.proname, pg_get_function_identity_arguments(p.oid)) as assinatura
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in (select nome from esquemas)
),
relacoes as (
  select c.*, format('%s.%s', n.nspname, c.relname) as nome
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname in (select nome from esquemas) and c.relkind in ('r', 'p', 'v', 'm', 'S')
),
colunas as (
  select r.nome as relacao, r.oid as rel, a.attnum, a.attname, a.atttypid, a.attacl,
         row_number() over (partition by r.oid order by a.attnum) as posicao
    from relacoes r join pg_attribute a on a.attrelid = r.oid
   where r.relkind <> 'S' and a.attnum > 0 and not a.attisdropped
),
linhas(linha) as (
  select format('dono funcao %s %s', f.assinatura, pg_get_userbyid(f.proowner)) from funcoes f
  union all
  select format('dono relacao %s %s', r.nome, pg_get_userbyid(r.relowner)) from relacoes r
  union all
  select format('acl funcao %s %s %s', f.assinatura,
                coalesce(nullif(pg_get_userbyid(a.grantee), 'unknown (OID=0)'), 'PUBLIC'), a.privilege_type)
    from funcoes f, lateral aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) a
  union all
  select format('acl relacao %s %s %s', r.nome,
                coalesce(nullif(pg_get_userbyid(a.grantee), 'unknown (OID=0)'), 'PUBLIC'), a.privilege_type)
    from relacoes r, lateral aclexplode(r.relacl) a
  union all
  select format('acl coluna %s.%s %s %s', c.relacao, c.attname,
                coalesce(nullif(pg_get_userbyid(a.grantee), 'unknown (OID=0)'), 'PUBLIC'), a.privilege_type)
    from colunas c, lateral aclexplode(c.attacl) a
  union all
  select format('acl schema %s %s %s', n.nspname,
                coalesce(nullif(pg_get_userbyid(a.grantee), 'unknown (OID=0)'), 'PUBLIC'), a.privilege_type)
    from pg_namespace n, lateral aclexplode(n.nspacl) a
   where n.nspname in (select nome from esquemas)
  union all
  select format('acl padrao dono=%s schema=%s tipo=%s %s %s', pg_get_userbyid(d.defaclrole),
                d.defaclnamespace::regnamespace, d.defaclobjtype,
                coalesce(nullif(pg_get_userbyid(a.grantee), 'unknown (OID=0)'), 'PUBLIC'), a.privilege_type)
    from pg_default_acl d, lateral aclexplode(d.defaclacl) a
  union all
  select format('posicao %s.%s %s', c.relacao, c.attname, c.posicao) from colunas c
  union all
  select format('comentario funcao %s md5=%s', f.assinatura, md5(obj_description(f.oid, 'pg_proc')))
    from funcoes f where obj_description(f.oid, 'pg_proc') is not null
  union all
  select format('comentario relacao %s md5=%s', r.nome, md5(obj_description(r.oid, 'pg_class')))
    from relacoes r where obj_description(r.oid, 'pg_class') is not null
  union all
  select format('comentario coluna %s.%s md5=%s', c.relacao, c.attname, md5(col_description(c.rel, c.attnum)))
    from colunas c where col_description(c.rel, c.attnum) is not null
  union all
  select format('politica %s.%s %s cmd=%s permissiva=%s papeis=%s using=%s check=%s',
                schemaname, tablename, policyname, cmd, permissive, array_to_string(roles, ','),
                coalesce(md5(qual), '-'), coalesce(md5(with_check), '-'))
    from pg_policies where schemaname not in (select nome from esquemas)
  union all
  select format('gatilho em %s: %s', c.relnamespace::regnamespace, pg_get_triggerdef(t.oid))
    from pg_trigger t join pg_class c on c.oid = t.tgrelid
   where not t.tgisinternal and c.relnamespace::regnamespace::text in ('auth', 'storage')
  union all
  select format('tipo %s.%s %s', n.nspname, t.typname, string_agg(e.enumlabel, ',' order by e.enumsortorder))
    from pg_type t join pg_namespace n on n.oid = t.typnamespace join pg_enum e on e.enumtypid = t.oid
   where n.nspname in (select nome from esquemas)
   group by n.nspname, t.typname
  union all
  select format('publicacao %s %s.%s', pubname, schemaname, tablename) from pg_publication_tables
  union all
  select format('fila %s', queue_name) from pgmq.meta
  union all
  select format('balde %s publico=%s limite=%s tipos=%s', id, public, file_size_limit, allowed_mime_types)
    from storage.buckets
  union all
  -- Conteúdo de cada tabela. Ficam de fora as colunas de instante, uuid e bytea (chaves sorteadas),
  -- que mudam a cada reset.
  select format('dados %s %s', r.nome, coalesce(
           (xpath('/row/d/text()', query_to_xml(format(
              'select count(*) || %L || coalesce(md5(string_agg(l, %L order by l)), %L) as d
                 from (select (to_jsonb(t) - %L::text[])::text as l from %s t) x',
              ' linhas md5=', '|', '-',
              coalesce((select array_agg(c.attname::text) from colunas c
                         where c.rel = r.oid
                           and c.atttypid in ('timestamptz'::regtype, 'timestamp'::regtype, 'uuid'::regtype, 'bytea'::regtype)),
                       '{}'::text[]),
              r.oid::regclass), false, true, '')))[1]::text, '?'))
    from relacoes r where r.relkind in ('r', 'p')
)
select linha from linhas order by 1;
