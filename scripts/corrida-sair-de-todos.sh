#!/usr/bin/env bash
# Corrida entre "sair de todos os dispositivos" e o registro de um aparelho, nas duas ordens. O pgTAP roda numa sessão só.
#   1. o registro começa primeiro: a saída espera ele terminar e apaga a linha;
#   2. a saída começa primeiro: o registro espera ela terminar e é recusado.
# Nas duas, a conta termina sem aparelho.
#
# Uso:  ./scripts/corrida-sair-de-todos.sh
# DB_CONTAINER, DB_NAME e DB_USER trocam o alvo (o padrão é o banco local do Supabase). Só dados sintéticos, apagados no fim.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
DB_NAME=${DB_NAME:-postgres}
DB_USER=${DB_USER:-postgres}
psql() { docker exec -i "$DB" psql -U "$DB_USER" -d "$DB_NAME" -X -q -t -A -v ON_ERROR_STOP=1; }

ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

TMP=$(mktemp -d)
falha=0
A=e1014900-0000-4000-8000-000000000001
S=e1014900-0000-4000-9000-000000000001

limpar() {
  psql >/dev/null 2>"$TMP/limpeza" <<SQL || echo "  aviso: a limpeza falhou: $(grep -m2 ERROR "$TMP/limpeza")" >&2
delete from public.dispositivo where usuario_id = '$A';
delete from public.usuario where id = '$A';
delete from auth.users where id = '$A';
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

echo "▸ Montando o cenário"
psql >/dev/null <<SQL || { echo "✗ não montou o cenário" >&2; exit 1; }
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$A', 'authenticated', 'authenticated', 'sa1@corrida.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$A', 'profissional', 'Um Corrida', 'sa1@corrida.invalid', '+5561988880141', '1990-01-01', '2026-09-22', now());
SQL

zerar() {
  psql >/dev/null <<SQL
delete from public.dispositivo where usuario_id = '$A';
insert into auth.sessions (id, user_id, created_at, updated_at) values ('$S', '$A', now(), now()) on conflict (id) do nothing;
SQL
}
# O pedido do app, com o token da sessão $S.
registrar() {
  printf "set local role authenticated;\nset local request.jwt.claims = '{\"sub\": \"%s\", \"role\": \"authenticated\", \"session_id\": \"%s\"}';\n" "$A" "$S"
  printf "select 'registrou' from public.registrar_dispositivo('token-de-faz-de-conta-da-corrida', 'ios', '1.3.0');\n"
}
sair() { echo "select 'saiu' from privado.revogar_todos_dispositivos('$A');"; }
dormindo() {
  for _ in $(seq 1 60); do
    [ "$(psql <<<"select count(*) from pg_stat_activity where datname = current_database() and wait_event = 'PgSleep';")" != 0 ] && return 0
    sleep 0.05
  done
  falhou "nenhuma conexão chegou à pausa"
  return 1
}
aparelhos() { psql <<<"select count(*) from public.dispositivo where usuario_id = '$A';"; }

# cena <nome> <quem começa> <quem chega> : a primeira conexão segura a transação 1,5 s antes de gravar de vez.
cena() {
  zerar
  printf 'begin;\n%s\nselect pg_sleep(1.5);\ncommit;\n' "$2" | psql >"$TMP/1" 2>&1 &
  local p=$!
  dormindo
  printf 'begin;\n%s\ncommit;\n' "$3" | psql >"$TMP/2" 2>&1
  local rc=$?
  wait "$p" || falhou "$1: a primeira conexão falhou: $(head -2 "$TMP/1")"
  return "$rc"
}

echo "▸ O registro começa, e a saída chega no meio"
cena registro-primeiro "$(registrar)" "$(sair)" || falhou "a saída falhou: $(head -2 "$TMP/2")"
grep -q '^registrou$' "$TMP/1" && grep -q '^saiu$' "$TMP/2" && [ "$(aparelhos)" = 0 ] \
  && ok "a saída esperou o registro e apagou a linha" || falhou "sobraram $(aparelhos) aparelho(s)"

echo "▸ A saída começa, e o registro chega no meio"
cena saida-primeiro "$(sair)" "$(registrar)" && falhou "o registro passou depois da saída"
grep -q 'nao_autenticado' "$TMP/2" && [ "$(aparelhos)" = 0 ] \
  && ok "o registro esperou a saída e foi recusado" || falhou "registro: $(head -2 "$TMP/2"); sobraram $(aparelhos) aparelho(s)"

[ "$falha" = 0 ] && echo "✓ corrida do sair de todos" || { echo "✗ corrida do sair de todos" >&2; exit 1; }
