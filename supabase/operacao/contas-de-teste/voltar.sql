-- Desfaz um lote do aplicar.sql: tira da lista da equipe só as contas marcadas naquele instante.
-- Recusa, sem gravar nada, se o lote não tiver o número de contas informado. Uso: ROTEIRO.md.
\set ON_ERROR_STOP on
\pset footer off
\if :{?marcado_em}
\else
  \set marcado_em ''
\endif
\if :{?esperadas}
\else
  \set esperadas ''
\endif

begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';

select set_config('contas_de_teste.marcado_em', :'marcado_em', true) as marcado_em,
       set_config('contas_de_teste.esperadas', :'esperadas', true)   as esperadas;

do $$
declare
  v_marcado_em text := current_setting('contas_de_teste.marcado_em');
  v_esperadas  text := current_setting('contas_de_teste.esperadas');
  v_tiradas    bigint;
begin
  if v_marcado_em = '' or v_esperadas !~ '^[0-9]+$' then
    raise exception 'recusado: passe -v marcado_em=<do aplicar.sql> e -v esperadas=<contas_marcadas>';
  end if;
  delete from privado.conta_equipe where criado_em = v_marcado_em::timestamptz;
  get diagnostics v_tiradas = row_count;
  if v_tiradas <> v_esperadas::bigint then
    raise exception 'recusado: o lote tem % contas e foram informadas %', v_tiradas, v_esperadas;
  end if;
end $$;

commit;
\echo 'lote desfeito'
