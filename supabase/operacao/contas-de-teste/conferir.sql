-- Contas de teste: quantas a regra acha e o que sobra sem elas. Só leitura e só contagem.
-- Uso e variáveis: LEIA-ME.md. Rode na raiz do repositório.
\set ON_ERROR_STOP on
\pset footer off
\set regra `cat supabase/operacao/contas-de-teste/regra.sql`
\set lista `grep -v '^#' "${FRILA_CONTAS_DO_TIME:-/dev/null}" | tr '\n' ';'`

begin transaction isolation level repeatable read read only;

\echo '== linhas lidas da lista do time'
select count(*) as linhas_do_time from string_to_table(:'lista', ';') x where btrim(x) <> '';

\echo '== contas de teste pela regra'
with regra as (
  :regra
)
select g.motivo, u.perfil, u.estado, count(*) as contas
  from regra g join public.usuario u on u.id = g.usuario_id
 group by g.motivo, u.perfil, u.estado
 order by g.motivo, u.perfil, u.estado;

\echo '== contas ativas, da soma toda até as de verdade'
with regra as (
  :regra
)
select u.perfil, count(*) as ativas,
       count(*) filter (where u.demonstracao)                                                    as demonstracao,
       count(*) filter (where not u.demonstracao and ce.usuario_id is not null)                  as na_lista_da_equipe,
       count(*) filter (where not u.demonstracao and ce.usuario_id is null and g.usuario_id is not null) as pela_regra,
       count(*) filter (where not u.demonstracao and ce.usuario_id is null and g.usuario_id is null)     as de_verdade
  from public.usuario u
  left join regra g                 on g.usuario_id = u.id
  left join privado.conta_equipe ce on ce.usuario_id = u.id
 where u.estado = 'ativa'
 group by u.perfil order by u.perfil;

\echo '== vagas (com chamadas diretas) e turnos combinados: tudo, nas visões, e de verdade'
with regra as (
  :regra
),
fora as (
  select usuario_id from regra
  union select usuario_id from privado.conta_equipe
  union select id from public.usuario where demonstracao
)
select (select count(*) from public.vaga)                                                   as vagas,
       (select vagas_publicadas from metrica.funil_geral)                                   as vagas_nas_visoes,
       (select count(*) from public.vaga v
         where v.publicado_por not in (select usuario_id from fora))                        as vagas_de_verdade,
       (select count(*) from public.posicao p where p.confirmado_em is not null)            as combinados,
       (select confirmacoes from metrica.funil_geral)                                       as combinados_nas_visoes,
       (select count(*) from public.posicao p
          join public.vaga v          on v.id = p.vaga_id
          join public.profissional pr on pr.id = p.profissional_id
         where p.confirmado_em is not null
           and v.publicado_por not in (select usuario_id from fora)
           and pr.usuario_id   not in (select usuario_id from fora))                        as combinados_de_verdade;

rollback;
