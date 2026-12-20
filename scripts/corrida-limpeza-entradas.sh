#!/usr/bin/env bash
# Corrida da limpeza das entradas não terminadas (20261220110500). O pgTAP roda numa sessão só: aqui uma conexão segura
# a trava de uma entrada antiga, como o Auth faz no retorno do provedor, e a outra roda a limpeza no meio. A limpeza
# não pode esperar (lock_timeout de 1 s estouraria), apaga as outras e deixa a travada para a rodada seguinte.
# Só no banco local; apaga apenas as linhas que cria e as entradas vencidas do banco local.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TRAVADA=c0e1de00-0000-4000-8000-000000000011
SOLTA=c0e1de00-0000-4000-8000-000000000012
NOVA=c0e1de00-0000-4000-8000-000000000013
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
quantas() { psql -c "select count(*) from auth.flow_state where id = '$1'"; }
limpar() { psql -c "delete from auth.flow_state where id in ('$TRAVADA', '$SOLTA', '$NOVA');" >/dev/null; }
trap limpar EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 2
insert into auth.flow_state (id, provider_type, authentication_method, created_at, updated_at)
values ('$TRAVADA', 'google', 'oauth', now() - interval '3 days', now()),
       ('$SOLTA', 'google', 'oauth', now() - interval '2 days', now()),
       ('$NOVA', 'google', 'oauth', now(), now());
SQL

psql >/dev/null <<SQL &
begin;
select id from auth.flow_state where id = '$TRAVADA' for update;
select pg_sleep(4);
commit;
SQL
outra=$!

for _ in $(seq 1 50); do
  [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep' and query like '%pg_sleep(4)%'")" -ge 1 ] && break
  sleep 0.1
done

psql >/dev/null <<SQL || falha=1
set lock_timeout = '1s';
select privado.apagar_entradas_nao_terminadas();
SQL
exigir "$(quantas "$SOLTA")" 0 "com outra travada, a limpeza não esperou e apagou a vencida solta"
exigir "$(quantas "$TRAVADA")" 1 "a travada ficou para depois"
wait "$outra" || falha=1

psql -c "select privado.apagar_entradas_nao_terminadas();" >/dev/null || falha=1
exigir "$(quantas "$TRAVADA")" 0 "a rodada seguinte apaga a que estava travada"
exigir "$(quantas "$NOVA")" 1 "a entrada recente fica"

[ "$falha" = 0 ] && echo "✓ corrida da limpeza de entradas" || echo "✗ a corrida falhou" >&2
exit "$falha"
