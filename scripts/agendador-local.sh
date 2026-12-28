#!/usr/bin/env bash
# Para ou religa o disparo dos agendamentos do pg_cron no banco LOCAL (o do contêiner).
#
# Vários testes pgTAP trocam o padrão de uma coluna de `vaga` e de `ocorrencia`, e isso trava a tabela inteira até o fim do
# teste. Se um agendamento dispara no meio, um espera o outro e o Postgres derruba um dos dois. Em 24/12/2026, às 19:00:00
# UTC, `fechar_turnos_e_vagas` (a cada 5 minutos) derrubou assim o teste 968 na CI.
#
# `parar` só desliga o disparo: os agendamentos continuam cadastrados e ativos, e os testes que os conferem não mudam.
#
# Uso:  ./scripts/agendador-local.sh parar|ligar
# Saída: 0 feito e conferido; 1 não consegui; 2 uso errado.
set -euo pipefail

DB="${DB_CONTAINER:-supabase_db_frila-backend}"
case "${1:-}" in
  parar) valor=off ;;
  ligar) valor=on ;;
  *) echo "uso: $0 parar|ligar" >&2; exit 2 ;;
esac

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
