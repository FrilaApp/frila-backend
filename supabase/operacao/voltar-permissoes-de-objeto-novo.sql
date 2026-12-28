-- Volta de 20261225240000 (permissões de objeto novo). Independe das outras voltas.
--
-- ANTES DE APLICAR A IDA, rode a consulta abaixo e guarde a saída no roteiro da publicação:
--
--   select d.defaclobjtype as tipo, pg_get_userbyid(x.grantee) as papel,
--          string_agg(x.privilege_type, ',' order by x.privilege_type) as privilegios
--     from pg_default_acl d cross join lateral aclexplode(d.defaclacl) x
--    where d.defaclrole = 'postgres'::regrole and d.defaclnamespace = 'public'::regnamespace
--      and x.grantee in ('anon'::regrole, 'authenticated'::regrole)
--    group by 1, 2 order by 1, 2;
--
-- Cada `grant` abaixo só se repõe se a linha dele estava na saída guardada: apague o que não estava.
-- Se a saída guardada tiver outra linha, ou menos privilégios numa linha, escreva o `grant` como ela mostra.
--
--   tipo | papel         | privilegios          (linha que cada `grant` repõe, na ordem deles)
--   r    | authenticated | SELECT
--   f    | authenticated | EXECUTE
--   S    | anon          | SELECT,UPDATE,USAGE
--   S    | authenticated | SELECT,UPDATE,USAGE
--
--   psql -X -v padrao_conferido=sim -f supabase/operacao/voltar-permissoes-de-objeto-novo.sql
--
-- Só devolve o padrão. O que nasceu entre a ida e a volta fica como nasceu: se faltar acesso, escreva o `grant`.
\set ON_ERROR_STOP on
\if :{?padrao_conferido}
\else
  \set padrao_conferido nao
\endif
select :'padrao_conferido' = 'sim' as conferido \gset
\if :conferido
\else
  \echo 'RECUSADO, nada mudou. Compare os grants deste arquivo com a saída guardada antes da ida (ver o cabeçalho),'
  \echo 'apague os que não estavam nela e rode de novo com -v padrao_conferido=sim.'
  \echo 'Sem a saída guardada, não rode este arquivo: escreva só o grant que faltar.'
  do $$ begin raise exception 'padrão antigo não conferido'; end $$;
\endif
begin;
alter default privileges for role postgres in schema public grant select on tables to authenticated;
alter default privileges for role postgres in schema public grant execute on functions to authenticated;
alter default privileges for role postgres in schema public grant all on sequences to anon;
alter default privileges for role postgres in schema public grant all on sequences to authenticated;
commit;
