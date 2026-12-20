#!/usr/bin/env bash
# Corrida da privado.verificar_saude com auth.users travada (20261220120000). O pgTAP roda numa sessão só e não espera a
# própria trava: aqui uma conexão segura a tabela como um `alter table` numa atualização do Auth, e a outra roda a saúde
# no meio. O item 12 desiste em 2 s e avisa que não conferiu; os alertas dos itens anteriores da mesma rodada saem.
# Também registra o limite: o `statement_timeout` do comando inteiro ainda derruba a rodada.
# Só no banco local. Tudo o que a saúde escreve é desfeito com rollback.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A "$@"; }

SEGURA_S=25
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado "%s", veio "%s"\n' "$3" "$2" "$1" >&2; falha=1; fi
}
soltar() {  # encerra só a conexão que este script abriu para segurar a trava
  psql -c "select pg_terminate_backend(pid) from pg_stat_activity where application_name = 'corrida-saude-auth'" >/dev/null 2>&1
}
trap soltar EXIT

psql -v ON_ERROR_STOP=1 >/dev/null 2>&1 <<SQL &
set application_name = 'corrida-saude-auth';
begin;
lock table auth.users in access exclusive mode;
select pg_sleep($SEGURA_S);
commit;
SQL
outra=$!

travada=0
for _ in $(seq 1 50); do
  travada=$(psql -c "select count(*) from pg_locks where relation = 'auth.users'::regclass and mode = 'AccessExclusiveLock' and granted")
  [ "$travada" = 1 ] && break
  sleep 0.1
done
[ "$travada" = 1 ] || { echo "✗ não medi: a trava em auth.users não apareceu" >&2; exit 2; }

# Uma rodada da saúde com um alerta armado no item 1, outro no 6 e outro no 10, o último antes dos novos.
rodada() {  # rodada <statement_timeout>
  psql 2>&1 <<SQL
set statement_timeout = '$1';
set lock_timeout = '0';  -- como o pg_cron: sem limite de espera
begin;
delete from privado.alerta_emitido;
select cron.unschedule('reprocessar_despacho') \gset
insert into privado.falha_execucao (origem, codigo, detalhes, criada_em)
values ('corrida', 'corrida_saude', '{}', privado.agora());
insert into public.entrada_demonstracao (email, aceita, em)
select 'corrida@test.invalid', false, privado.agora() from generate_series(1, 10);
select clock_timestamp() as inicio \gset
select privado.verificar_saude() \gset
select 'segundos=' || (extract(epoch from clock_timestamp() - :'inicio'::timestamptz) < 6)::text;
select 'codigos=' || coalesce(string_agg(codigo, ',' order by codigo), '') from privado.alerta_emitido
 where codigo in ('job_despacho_parado', 'falha_execucao_edge_function', 'demonstracao_sob_ataque',
                  'nome_foto_monitor_indisponivel');
select 'lock_timeout=' || current_setting('lock_timeout');
rollback;
SQL
}
campo() { sed -n "s/^$1=//p" <<<"$saida"; }

saida=$(rodada 15s)
exigir "$(campo segundos)" true "com auth.users travada, a saúde voltou em menos de 6 s"
exigir "$(campo codigos)" "demonstracao_sob_ataque,falha_execucao_edge_function,job_despacho_parado,nome_foto_monitor_indisponivel" \
  "os alertas dos itens 1, 6 e 10 saíram, e o item 12 avisou que não conferiu"
exigir "$(campo lock_timeout)" 0 "o lock_timeout de quem chamou voltou ao que era"
[ "$falha" = 0 ] || grep -E 'ERROR' <<<"$saida" >&2

# O limite do conserto: se o tempo total do comando estourar antes dos 2 s, a rodada inteira cai (o `when others` não
# pega o cancelamento). Fica registrado para o comentário da função não prometer mais do que isso.
saida=$(rodada 1s)
grep -q 'canceling statement due to statement timeout' <<<"$saida" && [ -z "$(campo codigos)" ]
exigir "$?" 0 "com statement_timeout menor que a espera, a rodada inteira é cancelada"

soltar
wait "$outra" 2>/dev/null

[ "$falha" = 0 ] && echo "✓ corrida da saúde com o Auth travado" || echo "✗ a corrida falhou" >&2
exit "$falha"
