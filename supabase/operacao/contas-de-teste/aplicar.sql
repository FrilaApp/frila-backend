-- Põe na lista da equipe (privado.conta_equipe) as contas de teste achadas pela regra.sql.
-- Uma transação só. Recusa, sem gravar nada, se o número de contas não for o que a conferência mostrou.
-- Uso: ROTEIRO.md. Volta: voltar.sql, com o marcado_em que este arquivo imprime.
\set ON_ERROR_STOP on
\pset footer off
\if :{?esperadas}
\else
  \set esperadas ''
\endif
\set regra `cat supabase/operacao/contas-de-teste/regra.sql`
\set lista `grep -v '^#' "${FRILA_CONTAS_DO_TIME:-/dev/null}" | tr '\n' ';'`

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
lock table privado.conta_equipe in share row exclusive mode;

select set_config('contas_de_teste.esperadas', :'esperadas', true) as esperadas,
       set_config('contas_de_teste.lista', (btrim(:'lista', '; ') <> '')::text, true) as lista_do_time_lida;

with regra as (
  :regra
)
insert into privado.conta_equipe (usuario_id)
select g.usuario_id from regra g
 where not exists (select 1 from privado.conta_equipe ce where ce.usuario_id = g.usuario_id);

do $$
declare
  v_esperadas text := current_setting('contas_de_teste.esperadas');
  v_marcadas  bigint;
begin
  if v_esperadas !~ '^[0-9]+$' then
    raise exception 'recusado: passe -v esperadas=<faltam_marcar do conferir.sql>';
  end if;
  if current_setting('contas_de_teste.lista') <> 'true' then
    raise exception 'recusado: FRILA_CONTAS_DO_TIME não aponta para a lista de contas do time';
  end if;
  -- now() é a hora da transação: só as linhas deste comando têm este criado_em.
  select count(*) into v_marcadas from privado.conta_equipe where criado_em = now();
  if v_marcadas <> v_esperadas::bigint then
    raise exception 'recusado: a regra achou % contas e a conferência mostrou %; confira de novo', v_marcadas, v_esperadas;
  end if;
end $$;

select to_char(now() at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') as marcado_em,
       count(*) as contas_marcadas
  from privado.conta_equipe where criado_em = now();

commit;
