-- 1007_permissoes_de_objeto_novo.sql
--
-- As permissões de objeto novo ficam escritas e testadas (20261225240000).
begin;
select plan(16);

-- ── A. Visão legível pelos apps tem de ser `security_invoker` ─────────────────
create function pg_temp.visoes_abertas() returns text language sql as $$
  select coalesce(string_agg(c.relname, ', ' order by c.relname), '')
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('v', 'm')
     and (has_any_column_privilege('authenticated', c.oid, 'select') or has_any_column_privilege('anon', c.oid, 'select'))
     and not (c.relkind = 'v' and coalesce((select o.option_value::boolean from pg_options_to_table(c.reloptions) o
                                             where o.option_name = 'security_invoker'), false))
$$;

select is(pg_temp.visoes_abertas(), '', 'A1 nenhuma visão de public legível pelos apps sem security_invoker');

-- Cada forma de abrir é criada aqui e tem de aparecer.
create view public.v1007_aberta as select 1 as a;
grant select on public.v1007_aberta to authenticated;
select is(pg_temp.visoes_abertas(), 'v1007_aberta', 'A2 pega a visão aberta a authenticated');
create view public.v1007_do_leitor with (security_invoker = true) as select 1 as a;
grant select on public.v1007_do_leitor to authenticated, anon;
select is(pg_temp.visoes_abertas(), 'v1007_aberta', 'A3 com security_invoker passa');
drop view public.v1007_aberta, public.v1007_do_leitor;
create view public.v1007_coluna as select 1 as a, 2 as b;
grant select (b) on public.v1007_coluna to authenticated;
create view public.v1007_anon with (security_invoker = false) as select 1 as a;
grant select on public.v1007_anon to anon;
create materialized view public.v1007_guardada as select 1 as a;
grant select on public.v1007_guardada to authenticated;
select is(pg_temp.visoes_abertas(), 'v1007_anon, v1007_coluna, v1007_guardada',
          'A4 pega a de uma coluna só, a aberta a anon com security_invoker desligado e a materializada');
drop view public.v1007_coluna, public.v1007_anon;
drop materialized view public.v1007_guardada;

-- ── B. O padrão esperado ──────────────────────────────────────────────────────
-- Do `postgres`, fora o que ele concede a si mesmo.
select is(
  (select string_agg(l.linha, E'\n' order by l.linha collate "C")
     from (select format('%s %s %s %s', coalesce(n.nspname::text, '(global)'), d.defaclobjtype,
                         coalesce(nullif(pg_get_userbyid(x.grantee)::text, 'unknown (OID=0)'), 'PUBLIC'),
                         string_agg(x.privilege_type, ',' order by x.privilege_type)) as linha
             from pg_default_acl d
             left join pg_namespace n on n.oid = d.defaclnamespace
             cross join lateral aclexplode(d.defaclacl) x
            where d.defaclrole = 'postgres'::regrole and x.grantee <> d.defaclrole
              and (d.defaclnamespace = 0 or n.nspname in ('public', 'privado', 'metrica', 'requisicao'))
            group by n.nspname, d.defaclobjtype, x.grantee) l),
  concat_ws(E'\n',
    'metrica r service_role SELECT',
    'public S service_role SELECT,UPDATE,USAGE',
    'public f service_role EXECUTE',
    'public r service_role DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  'B1 o padrão de permissões é o esperado');

select is((select count(*)::int from pg_default_acl d where d.defaclrole = 'postgres'::regrole and d.defaclnamespace = 0 and d.defaclobjtype = 'f'),
          1, 'B2 o padrão global de funções do postgres está escrito');

-- B3 avisa quem escapa do padrão: ele vale por dono, e objeto de public que não seja do `postgres`
-- nasce com o padrão do outro dono. A falha lista cada um com o dono.
select is(
  (select coalesce(string_agg(format('%s (%s)', o.nome, pg_get_userbyid(o.dono)), ', ' order by o.nome), '')
     from (select c.relname::text as nome, c.relowner as dono, c.oid, 'pg_class'::regclass as classe
             from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')
           union all
           select p.proname::text, p.proowner, p.oid, 'pg_proc'::regclass from pg_proc p where p.pronamespace = 'public'::regnamespace) o
    where o.dono <> 'postgres'::regrole
      and not exists (select 1 from pg_depend d where d.classid = o.classe and d.objid = o.oid and d.deptype = 'e')),
  '', 'B3 em public não há objeto de outro dono (os listados escapam do padrão)');

-- ── C. O que nasce depois ─────────────────────────────────────────────────────
-- Criado como `postgres`, o dono de quem o padrão e a migração tratam, seja quem for que rode o teste.
set local role postgres;
create table public.t1007 (id bigint generated always as identity, a int);
create sequence public.s1007;
create view public.v1007 as select 1 as a;
create function public.f1007() returns int language sql as 'select 1';
reset role;

create function pg_temp.na_tabela(papel text, rel text) returns text language sql as $$
  select coalesce(string_agg(p, ',' order by p), '') from unnest(array['delete', 'insert', 'maintain', 'references', 'select', 'trigger', 'truncate', 'update']) p
   where has_table_privilege(papel, rel::regclass, p)
$$;
create function pg_temp.na_sequencia(papel text, rel text) returns text language sql as $$
  select coalesce(string_agg(p, ',' order by p), '') from unnest(array['select', 'update', 'usage']) p where has_sequence_privilege(papel, rel::regclass, p)
$$;
create function pg_temp.fechado(papel text) returns text language sql as $$
  select concat_ws(' | ',
    'tabela=' || pg_temp.na_tabela(papel, 'public.t1007'),
    'coluna=' || has_any_column_privilege(papel, 'public.t1007'::regclass, 'select,insert,update,references')::text,
    'visão=' || pg_temp.na_tabela(papel, 'public.v1007'),
    'identity=' || pg_temp.na_sequencia(papel, 'public.t1007_id_seq'),
    'sequência=' || pg_temp.na_sequencia(papel, 'public.s1007'),
    'função=' || has_function_privilege(papel, 'public.f1007()', 'execute')::text)
$$;

select is(pg_temp.fechado('anon'), 'tabela= | coluna=false | visão= | identity= | sequência= | função=false', 'C1 anon não recebe nada do que nasce depois');
select is(pg_temp.fechado('authenticated'), 'tabela= | coluna=false | visão= | identity= | sequência= | função=false', 'C2 authenticated também não');
select is(pg_temp.na_tabela('service_role', 'public.t1007'), 'delete,insert,maintain,references,select,trigger,truncate,update', 'C3 service_role recebe a tabela inteira');
select is(pg_temp.na_tabela('service_role', 'public.v1007'), 'delete,insert,maintain,references,select,trigger,truncate,update', 'C4 e a visão');
select is(pg_temp.na_sequencia('service_role', 'public.t1007_id_seq'), 'select,update,usage', 'C5 e a sequência da identity');
select is(pg_temp.na_sequencia('service_role', 'public.s1007'), 'select,update,usage', 'C6 e a sequência solta');
select ok(has_function_privilege('service_role', 'public.f1007()', 'execute'), 'C7 e executa a função');
select is((select count(*)::int from pg_proc p, lateral aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x
            where p.oid = 'public.f1007()'::regprocedure and x.grantee = 0), 0, 'C8 a função não nasce para PUBLIC');

grant select on public.t1007 to authenticated;
select is(pg_temp.na_tabela('authenticated', 'public.t1007'), 'select', 'C9 o grant escrito dá o que diz, e só');

select * from finish();
rollback;
