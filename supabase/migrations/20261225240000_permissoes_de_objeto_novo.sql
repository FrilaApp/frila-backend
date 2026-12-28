-- 20261225240000_permissoes_de_objeto_novo.sql
--
-- As permissões de objeto novo ficam escritas e testadas.
--
-- Volta: supabase/operacao/voltar-permissoes-de-objeto-novo.sql.

alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on functions from anon, authenticated;
alter default privileges for role postgres revoke execute on functions from public;

alter default privileges for role postgres in schema public grant all on tables to service_role;
alter default privileges for role postgres in schema public grant all on sequences to service_role;
alter default privileges for role postgres in schema public grant execute on functions to service_role;
