-- Contas de teste no real: conferência, antes e depois. Só leitura e só contagem.
-- Uso e variáveis: ROTEIRO.md. Rode na raiz do repositório.
\set ON_ERROR_STOP on
\pset footer off
\set regra `cat supabase/operacao/contas-de-teste/regra.sql`
\set lista `grep -v '^#' "${FRILA_CONTAS_DO_TIME:-/dev/null}" | tr '\n' ';'`

begin transaction isolation level repeatable read read only;

\echo '== lista do time lida (linhas) e contas já na lista da equipe'
select (select count(*) from string_to_table(:'lista', ';') x where btrim(x) <> '') as linhas_do_time,
       (select count(*) from privado.conta_equipe)                                  as na_lista_da_equipe;

\echo '== contas de teste pela regra: total e quantas ainda faltam marcar'
with regra as (
  :regra
)
select g.motivo, u.perfil, u.estado, count(*) as contas, count(*) filter (where ce.usuario_id is null) as faltam
  from regra g
  join public.usuario u on u.id = g.usuario_id
  left join privado.conta_equipe ce on ce.usuario_id = g.usuario_id
 group by g.motivo, u.perfil, u.estado
 order by g.motivo, u.perfil, u.estado;

with regra as (
  :regra
)
select count(*) as faltam_marcar
  from regra g
 where not exists (select 1 from privado.conta_equipe ce where ce.usuario_id = g.usuario_id);

\echo '== o que as visões mostram agora'
select vagas_publicadas, candidaturas, confirmacoes, checkins, avaliacoes,
       (select coalesce(sum(turnos_concluidos_com_presenca_verificada), 0) from metrica.north_star_semanal) as turnos_feitos,
       (select count(*) from metrica.funil_por_estabelecimento)                                             as casas
  from metrica.funil_geral;

\echo '== contas ativas de verdade: agora, e como ficam depois de marcar as que faltam'
with regra as (
  :regra
)
select u.perfil, count(*) as agora, count(*) filter (where g.usuario_id is null) as depois
  from public.usuario u
  left join regra g on g.usuario_id = u.id
 where u.estado = 'ativa' and not coalesce(u.demonstracao, false)
   and not exists (select 1 from privado.conta_equipe ce where ce.usuario_id = u.id)
 group by u.perfil order by u.perfil;

\echo '== vagas e turnos que sobram depois de marcar (as mesmas exclusões das visões)'
with regra as (
  :regra
),
fora as (
  select usuario_id from regra
  union select usuario_id from privado.conta_equipe
  union select id from public.usuario where coalesce(demonstracao, false)
)
select count(distinct v.id) as vagas,
       count(p.id) filter (where p.confirmado_em is not null
                             and pr.usuario_id not in (select usuario_id from fora)) as combinados
  from public.vaga v
  left join public.posicao p      on p.vaga_id = v.id
  left join public.profissional pr on pr.id = p.profissional_id
 where v.publicado_por not in (select usuario_id from fora);

\echo '== lotes já marcados (o marcado_em serve para o voltar.sql)'
select to_char(criado_em at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') as marcado_em, count(*) as contas
  from privado.conta_equipe group by criado_em order by criado_em;

rollback;
