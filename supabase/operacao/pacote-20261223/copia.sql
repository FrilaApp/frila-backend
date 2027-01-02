-- CÓPIA das casas CPF sem ninguém, antes do aplicar.sql. Fica DENTRO do banco (nenhum dado sai do Prod), num esquema
-- que a API não expõe. Tem CPF e endereço: apagar com apagar-copia.sql antes do dia 15 depois da aplicação.
begin;
create schema copia_pacote_20261223;
revoke all on schema copia_pacote_20261223 from public, anon, authenticated;
create table copia_pacote_20261223.estabelecimento as
  select e.* from public.estabelecimento e
   where e.documento ~ '^[0-9]{11}$'
     and not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id);
create table copia_pacote_20261223.convite_membro as
  select c.* from privado.convite_membro c where c.estabelecimento_id in (select id from copia_pacote_20261223.estabelecimento);
create table copia_pacote_20261223.midia as
  select m.* from privado.midia m where m.estabelecimento_id in (select id from copia_pacote_20261223.estabelecimento);
create table copia_pacote_20261223.vaga as
  select v.* from public.vaga v where v.estabelecimento_id in (select id from copia_pacote_20261223.estabelecimento);
create table copia_pacote_20261223.posicao as
  select p.* from public.posicao p where p.vaga_id in (select id from copia_pacote_20261223.vaga);
create table copia_pacote_20261223.turno as
  select t.* from public.turno t where t.posicao_id in (select id from copia_pacote_20261223.posicao);
select 'estabelecimento' as tabela, count(*) from copia_pacote_20261223.estabelecimento
union all select 'convite_membro', count(*) from copia_pacote_20261223.convite_membro
union all select 'midia', count(*) from copia_pacote_20261223.midia
union all select 'vaga', count(*) from copia_pacote_20261223.vaga
union all select 'posicao', count(*) from copia_pacote_20261223.posicao
union all select 'turno', count(*) from copia_pacote_20261223.turno;
commit;
