#!/usr/bin/env bash
# Para ou religa o disparo dos agendamentos do pg_cron no banco LOCAL (o do contêiner).
#
# Vários testes pgTAP trocam o padrão de uma coluna de `vaga` e de `ocorrencia`, e isso trava a tabela inteira até o fim do
# teste. Se um agendamento dispara no meio, um espera o outro e o Postgres derruba um dos dois. Em 24/12/2026, às 19:00:00
# UTC, `fechar_turnos_e_vagas` (a cada 5 minutos) derrubou assim o teste 968 na CI.
#
# `parar` só desliga o disparo: os agendamentos continuam cadastrados e ativos, e os testes que os conferem não mudam.
#
# Fora da CI, o Docker tem de ser deste computador. `parar` guarda o estado de antes e quem parou (o processo que chamou); enquanto
# ele existir, outro não para nem religa, salvo quem descende dele parar dentro da parada dele. Se ele caiu sem religar, o
# próximo `parar` ou `ligar` recupera o que estava guardado.
#
# Uso:  DB_CONTAINER=<contêiner> ./scripts/agendador-local.sh parar|ligar   (na CI, sem a variável)
# Saída: 0 feito e conferido; 1 não consegui; 2 uso errado.
set -euo pipefail

case "${1:-}" in
  parar) valor=off ;;
  ligar) valor=on ;;
  *) echo "uso: $0 parar|ligar" >&2; exit 2 ;;
esac
# Fora do GitHub Actions, quem roda diz o banco: o padrão é o contêiner que todas as cópias do repositório compartilham.
if [ -z "${DB_CONTAINER:-}" ] && [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "Sem DB_CONTAINER, este comando mexeria em supabase_db_frila-backend, o banco local compartilhado." >&2
  echo "Diga o banco: DB_CONTAINER=<contêiner> $0 $*" >&2
  exit 2
fi
DB="${DB_CONTAINER:-supabase_db_frila-backend}"
[ "${GITHUB_ACTIONS:-}" = true ] || echo "Banco: $DB" >&2
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
. scripts/lib-banco-local.sh

sql() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -v ON_ERROR_STOP=1 "$@"; }

# Quem chamou descende do processo dado.
descende_de() {  # descende_de <pid>
  local p=$PPID
  while [ -n "$p" ] && [ "$p" -gt 1 ]; do
    p=$(ps -o ppid= -p "$p" | tr -d ' ')
    [ "$p" != "$1" ] || return 0
  done
  return 1
}

# Na CI o banco é descartável e cada passo é um processo: não há o que guardar.
guardado="" id="" dentro=""
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  docker_local || exit 1
  mkdir -p "$TRAVAS" || exit 1
  guardado="$TRAVAS/$DB.agendador"
  id=$(docker inspect --format '{{.Id}}' "$DB") || { echo "✗ não achei o contêiner $DB" >&2; exit 1; }
  dono="" antes="" de=""
  [ ! -f "$guardado" ] || { read -r de dono antes <"$guardado"; }
  # Outro contêiner com o mesmo nome: o que estava guardado não é deste.
  [ "$de" = "$id" ] || { dono="" antes=""; }
  if [ -n "$dono" ] && [ "$dono" != "$PPID" ]; then
    if ! kill -0 "$dono" 2>/dev/null; then
      echo "▸ quem parou o agendador caiu sem religar: o estado de antes ($antes) é recuperado." >&2
    elif [ "$valor" = off ] && descende_de "$dono"; then
      dentro=1
    else
      echo "✗ o agendador deste banco está parado por outro uso (processo $dono). Nada foi feito." >&2
      exit 1
    fi
  fi
  if [ "$valor" = off ]; then
    [ -n "$antes" ] || antes=$(sql -c 'show cron.launch_active_jobs') || exit 1
    [ -n "$dentro" ] || printf '%s %s %s\n' "$id" "$PPID" "$antes" >"$guardado"
  elif [ -n "$antes" ]; then
    valor=$antes
  fi
fi

sql -c "alter system set cron.launch_active_jobs = $valor" -c "select pg_reload_conf()" >/dev/null

# A chave vale quando o servidor relê a configuração. Ao parar, espera também o que já tinha disparado.
# Entre `starting` e `running` o pg_cron ainda grava `connecting` e `sending`: os quatro são execução em andamento.
# Os 2 s dão tempo de o agendador assimilar a chave antes de contar o que está em andamento.
[ "$valor" = on ] || sleep 2
for _ in $(seq 1 60); do
  if [ "$(sql -c 'show cron.launch_active_jobs')" = "$valor" ] &&
     { [ "$valor" = on ] || [ "$(sql -c "select count(*) from cron.job_run_details where status in ('starting', 'connecting', 'sending', 'running')")" = 0 ]; }; then
    echo "Agendador local: disparo $valor"
    [ "$1" != ligar ] || [ -z "$guardado" ] || rm -f "$guardado"
    exit 0
  fi
  sleep 1
done
echo "✗ o disparo não ficou $valor em 60 s, ou um agendamento não terminou" >&2
exit 1
