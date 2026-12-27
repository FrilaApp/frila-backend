#!/usr/bin/env bash
# Corrida entre public.cancelar_convite_membro e public.aceitar_convite_membro (20261225392000).
#
# Com duas sessões Postgres: ou a pessoa entrou na equipe, ou o convite foi cancelado, nunca os dois, e sem deadlock.
#   1. o cancelamento segura, o aceite chega  -> cancelar ok, aceitar convite_invalido, ninguém entra
#   2. o aceite segura, o cancelamento chega  -> aceitar ok, cancelar convite_ja_aceito, a pessoa entra
#   3. disparo simultâneo (RODADAS vezes)     -> um dos dois desfechos acima, sempre
#   4. o aceite começa antes e espera, e a linha não sai na hora -> aceitar convite_invalido, ninguém entra
# Só dados sintéticos, apagados no fim. Uso: ./scripts/corrida-cancelar-convite.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql_cmd() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

falha=0
ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

TMP=$(mktemp -d)
RUN=$(( (RANDOM % 900) + 100 ))
MUNDOS=()

id()    { printf '%08x-0000-4000-8000-%012d' $(( 0xe0c10000 + RUN * 64 + $1 )) "$2"; }
email() { printf 'corrida-convite-%s-%s-%s@frila.test' "$RUN" "$1" "$2"; }
token() { printf 'corrida-convite-tok-%s-%s' "$RUN" "$1"; }

# shellcheck disable=SC2329
limpar() {
  local m
  for m in "${MUNDOS[@]+"${MUNDOS[@]}"}"; do
    psql_cmd >/dev/null <<SQL || echo "  aviso: limpeza falhou (mundo $m, RUN=$RUN)" >&2
set session_replication_role = 'replica';
delete from privado.guarda_pendente where origem = 'convite' and origem_id = '$(id "$m" 20)';
delete from privado.convite_membro where estabelecimento_id = '$(id "$m" 10)';
delete from public.membro_estabelecimento where estabelecimento_id = '$(id "$m" 10)';
delete from public.estabelecimento where id = '$(id "$m" 10)';
-- Com os gatilhos desligados não há cascata: o aceite dos termos sai à mão, antes da conta.
delete from privado.termos_aceite where usuario_id in ('$(id "$m" 1)', '$(id "$m" 2)');
delete from public.usuario where id in ('$(id "$m" 1)', '$(id "$m" 2)');
delete from auth.users where id in ('$(id "$m" 1)', '$(id "$m" 2)');
SQL
  done
  rm -rf "$TMP"
}
trap limpar EXIT

montar_mundo() {
  local m="$1"
  MUNDOS+=("$m")
  psql_cmd >/dev/null <<SQL
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('$(id "$m" 1)', '$(email "$m" 1)', now(), 'authenticated', 'authenticated'),
  ('$(id "$m" 2)', '$(email "$m" 2)', now(), 'authenticated', 'authenticated');
insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao) values
  ('$(id "$m" 1)', 'contratante', 'Admin Corrida $m', '$(email "$m" 1)', '1990-01-01', now(), '2026-11-16'),
  ('$(id "$m" 2)', 'contratante', 'Convidado Corrida $m', '$(email "$m" 2)', '1990-01-01', now(), '2026-11-16');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  ('$(id "$m" 10)', 'Casa Corrida $m', '$(printf '71%03d%09d' "$RUN" "$m")', 'food_service', 'Rua Sintética',
   extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography, 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  ('$(id "$m" 1)', '$(id "$m" 10)', 'administrador');
insert into privado.convite_membro (id, estabelecimento_id, email, papel, convidado_por, token_hash, expira_em) values
  ('$(id "$m" 20)', '$(id "$m" 10)', '$(email "$m" 2)', 'operador', '$(id "$m" 1)',
   encode(sha256(convert_to('$(token "$m")', 'UTF8')), 'hex'), now() + interval '7 days');
SQL
}

# Chama como a conta e devolve 'ok' ou o código da recusa.
AUX=$(cat <<'SQL'
create function pg_temp.tentar(conta uuid, q text) returns text language plpgsql as $f$
declare m text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', conta, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute q;
  execute 'reset role';
  return 'ok';
exception when others then
  get stacked diagnostics m = message_text;
  return case when m ~ '^\s*\{' then coalesce(m::jsonb->>'code', 'sem_code') else 'sqlstate:' || sqlstate end;
end $f$;
SQL
)

cancelar() { printf "select pg_temp.tentar('%s', \$q\$ select public.cancelar_convite_membro('%s') \$q\$);" "$(id "$1" 1)" "$(id "$1" 20)"; }
aceitar()  { printf "select pg_temp.tentar('%s', \$q\$ select public.aceitar_convite_membro('%s') \$q\$);" "$(id "$1" 2)" "$(token "$1")"; }

# Desfecho do mundo: se a pessoa entrou e se o convite ainda existe.
entrou()  { psql_cmd -c "select count(*) from public.membro_estabelecimento where estabelecimento_id = '$(id "$1" 10)' and usuario_id = '$(id "$1" 2)';"; }
convite() { psql_cmd -c "select count(*) from privado.convite_membro where id = '$(id "$1" 20)';"; }

# A primeira sessão executa e segura a transação; a segunda chega, espera na trava e só então a primeira grava.
segurando() {
  local m="$1" primeira="$2" segunda="$3" fifo pid_a pid_b app_a app_b
  fifo="$TMP/fifo_$m"; app_a="convite_${RUN}_${m}_a"; app_b="convite_${RUN}_${m}_b"
  mkfifo "$fifo"
  psql_cmd < "$fifo" > "$TMP/a_$m" 2>&1 & pid_a=$!
  exec 3>"$fifo"
  printf "set application_name = '%s';\n%s\nbegin;\n%s\n" "$app_a" "$AUX" "$primeira" >&3
  for _ in $(seq 1 100); do
    [ "$(psql_cmd -c "select count(*) from pg_stat_activity where application_name = '$app_a' and state = 'idle in transaction';")" = 1 ] && break
    sleep 0.05
  done
  printf "set application_name = '%s';\n%s\n%s\n" "$app_b" "$AUX" "$segunda" | psql_cmd > "$TMP/b_$m" 2>&1 & pid_b=$!
  ESPEROU=nao
  for _ in $(seq 1 100); do
    [ "$(psql_cmd -c "select count(*) from pg_stat_activity where application_name = '$app_b' and wait_event_type = 'Lock';")" = 1 ] && { ESPEROU=sim; break; }
    sleep 0.05
  done
  echo "commit;" >&3
  exec 3>&-
  wait "$pid_a" "$pid_b"
  RES_A=$(tail -n 1 "$TMP/a_$m")
  RES_B=$(tail -n 1 "$TMP/b_$m")
}

montar_mundo 1
segurando 1 "$(cancelar 1)" "$(aceitar 1)"
if [ "$ESPEROU $RES_A $RES_B $(entrou 1) $(convite 1)" = "sim ok convite_invalido 0 0" ]; then
  ok "1. cancelamento segurando: o aceite espera e não entra"
else
  falhou "1. cancelamento segurando: esperou=$ESPEROU cancelar=$RES_A aceitar=$RES_B entrou=$(entrou 1) convite=$(convite 1)"
fi

montar_mundo 2
segurando 2 "$(aceitar 2)" "$(cancelar 2)"
if [ "$ESPEROU $RES_A $RES_B $(entrou 2) $(convite 2)" = "sim ok convite_ja_aceito 1 1" ]; then
  ok "2. aceite segurando: o cancelamento espera e é recusado"
else
  falhou "2. aceite segurando: esperou=$ESPEROU aceitar=$RES_A cancelar=$RES_B entrou=$(entrou 2) convite=$(convite 2)"
fi

ruins=0
for r in $(seq 1 "$RODADAS"); do
  m=$((2 + r))
  montar_mundo "$m"
  printf '%s\n%s\n' "$AUX" "$(cancelar "$m")" | psql_cmd > "$TMP/c_$m" 2>&1 & pid_c=$!
  printf '%s\n%s\n' "$AUX" "$(aceitar "$m")"  | psql_cmd > "$TMP/d_$m" 2>&1 & pid_d=$!
  wait "$pid_c" "$pid_d"
  desfecho="$(tail -n 1 "$TMP/c_$m") $(tail -n 1 "$TMP/d_$m") $(entrou "$m")"
  case "$desfecho" in
    "ok convite_invalido 0" | "convite_ja_aceito ok 1") ;;
    *) ruins=$((ruins + 1)); echo "    rodada $r: cancelar/aceitar/entrou = $desfecho" >&2 ;;
  esac
done
if [ "$ruins" = 0 ]; then
  ok "3. disparo simultâneo ($RODADAS rodadas): sempre um desfecho só, sem deadlock"
else
  falhou "3. disparo simultâneo: $ruins de $RODADAS rodadas fora do esperado"
fi

# 4. O aceite já tinha começado (a hora dele é anterior) quando o cancelamento passa na frente, e a linha não sai na hora:
#    um registro pendente de guarda segura o apagamento. O aceite espera na trava da casa e, ao seguir, o código não abre.
esperar_sessao() { # <application_name> <condição em pg_stat_activity>
  for _ in $(seq 1 100); do
    [ "$(psql_cmd -c "select count(*) from pg_stat_activity where application_name = '$1' and $2;")" = 1 ] && return 0
    sleep 0.05
  done
  return 1
}
m=90; montar_mundo "$m"
app_a="convite_${RUN}_4_a"; app_c="convite_${RUN}_4_c"
mkfifo "$TMP/fifo_4a" "$TMP/fifo_4c"
psql_cmd < "$TMP/fifo_4a" > "$TMP/a4" 2>&1 & pid_a=$!
exec 4>"$TMP/fifo_4a"
printf "set application_name = '%s';\n%s\nbegin;\nselect now();\n" "$app_a" "$AUX" >&4
esperar_sessao "$app_a" "state = 'idle in transaction'"
psql_cmd < "$TMP/fifo_4c" > "$TMP/c4" 2>&1 & pid_c=$!
exec 5>"$TMP/fifo_4c"
printf "%s\nbegin;\ninsert into privado.guarda_pendente (origem, origem_id, dados, nunca_antes_de) values ('convite', '%s', '{}', now());\n%s\nset application_name = '%s';\n" \
  "$AUX" "$(id "$m" 20)" "$(cancelar "$m")" "$app_c" >&5
esperar_sessao "$app_c" "state = 'idle in transaction'"
printf '%s\ncommit;\n' "$(aceitar "$m")" >&4
ESPEROU=nao; esperar_sessao "$app_a" "wait_event_type = 'Lock'" && ESPEROU=sim
echo "commit;" >&5
exec 5>&-
exec 4>&-
wait "$pid_a" "$pid_c"
RES_A=$(tail -n 1 "$TMP/a4"); RES_C=$(tail -n 1 "$TMP/c4")
if [ "$ESPEROU $RES_C $RES_A $(entrou "$m") $(convite "$m")" = "sim ok convite_invalido 0 1" ]; then
  ok "4. o aceite que começou antes não abre o convite cancelado, mesmo com a linha ainda lá"
else
  falhou "4. aceite que começou antes: esperou=$ESPEROU cancelar=$RES_C aceitar=$RES_A entrou=$(entrou "$m") convite=$(convite "$m")"
fi

exit "$falha"
