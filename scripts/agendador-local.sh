#!/usr/bin/env bash
# Para ou religa o disparo dos agendamentos do pg_cron no banco LOCAL (o do contêiner).
#
# Vários testes pgTAP trocam o padrão de uma coluna de `vaga` e de `ocorrencia`, e isso trava a tabela inteira até o fim do
# teste. Se um agendamento dispara no meio, um espera o outro e o Postgres derruba um dos dois. Em 24/12/2026, às 19:00:00
# UTC, `fechar_turnos_e_vagas` (a cada 5 minutos) derrubou assim o teste 968 na CI.
#
# `parar` só desliga o disparo: os agendamentos continuam cadastrados e ativos, e os testes que os conferem não mudam.
#
# Quem para religa ao sair (EXIT, INT e TERM). Se o processo cair sem isso, o disparo fica desligado: rode `ligar`.
# Fora do GitHub Actions, o banco é dito em DB_CONTAINER e o Docker tem de ser deste computador. No GitHub Actions
# (GITHUB_ACTIONS=true) o banco é o da execução, e o nome padrão vale sem a variável.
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
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "Banco: $DB" >&2
  . "$(dirname "${BASH_SOURCE[0]}")/lib-banco-local.sh"
  banco_local || exit 1
fi

sql() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -v ON_ERROR_STOP=1 "$@"; }

sql -c "alter system set cron.launch_active_jobs = $valor" -c "select pg_reload_conf()" >/dev/null

# A chave vale quando o servidor relê a configuração. Ao parar, espera também o que já tinha disparado.
# Entre `starting` e `running` o pg_cron ainda grava `connecting` e `sending`: os quatro são execução em andamento.
# Os 2 s dão tempo de o agendador assimilar a chave antes de contar o que está em andamento.
[ "$valor" = on ] || sleep 2
for _ in $(seq 1 60); do
  if [ "$(sql -c 'show cron.launch_active_jobs')" = "$valor" ] &&
     { [ "$valor" = on ] || [ "$(sql -c "select count(*) from cron.job_run_details where status in ('starting', 'connecting', 'sending', 'running')")" = 0 ]; }; then
    echo "Agendador local: disparo $valor"
    exit 0
  fi
  sleep 1
done
echo "✗ o disparo não ficou $valor em 60 s, ou um agendamento não terminou" >&2
exit 1
