# shellcheck shell=bash
# shellcheck disable=SC2034  # PAROU e SAIDA são lidas por quem inclui
# Duas sessões abertas no banco, `a` e `b`, cada uma com o PID dela no servidor. Quem espera quem se prova por
# `pg_blocking_pids`, e não por relógio: quem segura a transação só a fecha depois de o outro aparecer parado nela, ou de
# terminar sem parar. Quem inclui define psql() (no banco da corrida) e TMP.

ESPERA_S=${ESPERA_S:-60}

sessao_abre() {  # sessao_abre a|b
  local n=$1
  rm -f "$TMP/$n.in" "$TMP/$n.out"
  mkfifo "$TMP/$n.in" || return 1
  psql <"$TMP/$n.in" >"$TMP/$n.out" 2>&1 6>&- 7>&- &
  eval "shell_$n=\$!"
  case $n in a) exec 6>"$TMP/$n.in" ;; b) exec 7>"$TMP/$n.in" ;; esac
  sessao_manda "$n" "select 'pid:' || pg_backend_pid();"
  sessao_ate "$n" '^pid:' || { echo "a sessão $n não abriu: $(cat "$TMP/$n.out")" >&2; return 1; }
  eval "pid_$n=\$(sed -n 's/^pid://p' \"\$TMP/$n.out\" | head -1)"
}
sessao_manda() { case $1 in a) printf '%s\n' "$2" >&6 ;; b) printf '%s\n' "$2" >&7 ;; esac; }
sessao_viva() { eval "kill -0 \$shell_$1" 2>/dev/null; }
sessao_pid() { eval "printf '%s' \"\$pid_$1\""; }
sessao_disse() { grep -qE "$2" "$TMP/$1.out"; }
sessao_saida() { cat "$TMP/$1.out"; }

# Espera a sessão dizer o que se pede. Volta 1 se ela cair antes; estoura se não disser nem cair.
sessao_ate() {
  local fim=$((SECONDS + ESPERA_S))
  while [ "$SECONDS" -lt "$fim" ]; do
    sessao_disse "$1" "$2" && return 0
    sessao_viva "$1" || { sessao_disse "$1" "$2"; return; }
    sleep 0.05
  done
  echo "espera esgotada: a sessão $1 não disse $2: $(sessao_saida "$1")" >&2
  exit 1
}

# Deixa em PAROU o que houve com a sessão $1, que a sessão $2 pode estar segurando: `parada` (o banco diz que $2 a segura),
# `passou` (disse $3 sem parar) ou `caiu`.
sessao_parou_em() {
  local fim=$((SECONDS + ESPERA_S)) quem outra
  quem=$(sessao_pid "$1") outra=$(sessao_pid "$2")
  while [ "$SECONDS" -lt "$fim" ]; do
    if sessao_disse "$1" "$3"; then PAROU=passou; return 0; fi
    if [ "$(psql -c "select $outra = any (pg_blocking_pids($quem))" </dev/null)" = t ]; then PAROU=parada; return 0; fi
    sessao_viva "$1" || { PAROU=caiu; return 0; }
    sleep 0.05
  done
  echo "espera esgotada: a sessão $1 não parou nem terminou" >&2
  exit 1
}
# A sessão está com a transação aberta, parada à espera do próximo comando.
sessao_aberta() {
  [ "$(psql -c "select state = 'idle in transaction' from pg_stat_activity where pid = $(sessao_pid "$1")" </dev/null)" = t ]
}
# Fecha a entrada e deixa em SAIDA o código com que o psql da sessão saiu. Sessão que não termina é encerrada no banco, e
# estoura: parada num comando que a outra segura, ela só sairia com a outra, que o roteiro ainda não soltou.
sessao_fecha() {
  case $1 in a) exec 6>&- ;; b) exec 7>&- ;; esac
  local fim=$((SECONDS + ESPERA_S))
  while sessao_viva "$1"; do
    if [ "$SECONDS" -ge "$fim" ]; then
      echo "espera esgotada: a sessão $1 não terminou: $(sessao_saida "$1")" >&2
      psql -c "select pg_terminate_backend($(sessao_pid "$1"))" </dev/null >/dev/null
      exit 1
    fi
    sleep 0.05
  done
  eval "wait \$shell_$1"
  SAIDA=$?
}
