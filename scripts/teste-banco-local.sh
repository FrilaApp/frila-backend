#!/usr/bin/env bash
# Autoteste do que vale fora da CI antes de tocar no banco local (lib-banco-local.sh e quem a usa), com um `docker` e um
# `supabase` de mentira: não toca em banco nenhum e roda sem Docker. RAIZ aponta outra cópia do repositório, para provar que os
# casos caem.
#
# Uso: ./scripts/teste-banco-local.sh      Saída: 0 todos passaram; 1 algum falhou.
set -uo pipefail

RAIZ=${RAIZ:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/frila-banco-local.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

# Cada chamada é anotada com a conexão que valia nela.
cat >"$TMP/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "${DOCKER_HOST:--}" "${DOCKER_CONTEXT:--}" "$*" >>"$FALSO/chamadas"
case "$1 ${2:-}" in
  "context inspect") if [ -n "${DOCKER_CONTEXT:-}" ]; then echo "$FALSO_DO_CONTEXTO"; else echo "$FALSO_ENDERECO"; fi; exit 0 ;;
  "port "*) echo "0.0.0.0:$FALSO_PORTA"; exit 0 ;;
esac
linha="$*"
case "$linha" in
  *"alter system set cron.launch_active_jobs = "*) v=${linha#*launch_active_jobs = }; printf '%s\n' "${v%% *}" >"$FALSO/jobs" ;;
  *"show cron.launch_active_jobs"*) cat "$FALSO/jobs" ;;
  *"job_run_details"*) echo 0 ;;
esac
EOF
# A suíte de mentira anota a conexão com que foi chamada e sai vermelha: o `mutacao.sh` para na linha de base.
cat >"$TMP/bin/supabase" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "${DOCKER_HOST:--}" "${DOCKER_CONTEXT:--}" "$*" >>"$FALSO/suite"
exit 1
EOF
chmod +x "$TMP/bin/docker" "$TMP/bin/supabase"
# O `mutacao.sh` pede o `timeout` do GNU, que o macOS não traz.
command -v timeout >/dev/null || { command -v gtimeout >/dev/null && ln -s "$(command -v gtimeout)" "$TMP/bin/timeout"; }

export PATH="$TMP/bin:$PATH" FALSO="$TMP/falso"
DB=supabase_db_frila-backend
unset GITHUB_ACTIONS DOCKER_HOST DOCKER_CONTEXT DB_CONTAINER

falhas=0 casos=0
confere() {  # confere <descrição> <comando…>
  casos=$((casos + 1))
  local nome=$1
  shift
  if "$@"; then
    printf '  ✓ %s\n' "$nome"
  else
    printf '  ✗ %s\n' "$nome"
    falhas=$((falhas + 1))
    [ ! -f "$TMP/saida" ] || sed 's/^/      /' "$TMP/saida" | tail -4
  fi
}
zerar() {
  rm -rf "$FALSO"
  mkdir -p "$FALSO"
  echo on >"$FALSO/jobs"
  : >"$FALSO/chamadas"
  : >"$FALSO/suite"
  export FALSO_ENDERECO=unix:///falso.sock FALSO_DO_CONTEXTO=unix:///do-contexto.sock FALSO_PORTA=54322
}
# roda <código esperado> <VAR=valor…> <comando…>, na raiz; a saída fica em $TMP/saida.
roda() {
  local quer=$1 s
  shift
  (cd "$RAIZ" && env "$@") >"$TMP/saida" 2>&1
  s=$?
  [ "$s" = "$quer" ]
}
sem_acesso() { ! grep -qE '\|(exec|port) ' "$FALSO/chamadas" && [ ! -s "$FALSO/suite" ]; }
conexao_nas_chamadas() {  # conexao_nas_chamadas <endereço>: todo `exec` foi com ele, sem contexto
  awk -F'|' -v h="$1" '$3 ~ /^exec / { n++; if ($1 != h || $2 != "-") outra = 1 } END { exit !(n && !outra) }' "$FALSO/chamadas"
}
# shellcheck disable=SC2016  # expande no bash de dentro
mostra='. scripts/lib-banco-local.sh && banco_local && echo "${DOCKER_HOST}|${DOCKER_CONTEXT-sem}"'
disse() { grep -qxF "$1" "$TMP/saida"; }

echo "▸ a conexão"
zerar
confere "o contexto ativo, deste computador, é aceito" roda 0 bash -c "$mostra"
confere "  e vira a conexão fixa" disse 'unix:///falso.sock|sem'
zerar
confere "DOCKER_CONTEXT deste computador: aceito" roda 0 DOCKER_CONTEXT=outro bash -c "$mostra"
confere "  e a conexão fixa é a dele" disse 'unix:///do-contexto.sock|sem'
zerar; export FALSO_DO_CONTEXTO=tcp://10.0.0.1:2375
confere "DOCKER_CONTEXT remoto: recusado" roda 1 DOCKER_CONTEXT=longe bash -c "$mostra"
zerar; export FALSO_ENDERECO=ssh://alguem@exemplo.invalid
confere "contexto ativo remoto: recusado" roda 1 bash -c "$mostra"
zerar
confere "DOCKER_HOST remoto: recusado" roda 1 DOCKER_HOST=tcp://10.0.0.1:2375 bash -c "$mostra"
zerar; export FALSO_DO_CONTEXTO=tcp://10.0.0.1:2375
confere "DOCKER_HOST deste computador com DOCKER_CONTEXT remoto: recusado" roda 1 DOCKER_HOST=unix:///a.sock DOCKER_CONTEXT=longe bash -c "$mostra"
zerar
confere "os dois definidos, mesmo os dois deste computador: recusado" roda 1 DOCKER_HOST=unix:///a.sock DOCKER_CONTEXT=outro bash -c "$mostra"

echo "▸ mutacao.sh, antes da suíte de base"
zerar
confere "sem DB_CONTAINER sai com 2" roda 2 ./scripts/mutacao.sh --forcar
confere "  sem tocar no banco nem rodar a suíte" sem_acesso
zerar; export FALSO_ENDERECO=tcp://10.0.0.1:2375
confere "destino remoto sai com 2" roda 2 DB_CONTAINER=$DB ./scripts/mutacao.sh --forcar
confere "  sem tocar no banco nem rodar a suíte" sem_acesso
zerar; export FALSO_DO_CONTEXTO=tcp://10.0.0.1:2375
confere "os dois definidos saem com 2" roda 2 DB_CONTAINER=$DB DOCKER_HOST=unix:///a.sock DOCKER_CONTEXT=longe ./scripts/mutacao.sh --forcar
confere "  sem tocar no banco nem rodar a suíte" sem_acesso
zerar
confere "contêiner que não é o da suíte sai com 2" roda 2 DB_CONTAINER=supabase_db_outro ./scripts/mutacao.sh --forcar
confere "  sem rodar a suíte" [ ! -s "$FALSO/suite" ]
zerar; export FALSO_PORTA=55555
confere "o mesmo nome em outra porta sai com 2" roda 2 DB_CONTAINER=$DB ./scripts/mutacao.sh --forcar
confere "  sem rodar a suíte" [ ! -s "$FALSO/suite" ]
zerar
roda 1 DB_CONTAINER=$DB DOCKER_CONTEXT=outro ./scripts/mutacao.sh --forcar
confere "conferido, a suíte de base roda" grep -q '|test db' "$FALSO/suite"
confere "  com a conexão fixada, sem contexto" grep -q '^unix:///do-contexto.sock|-|test db' "$FALSO/suite"

echo "▸ agendador"
zerar
confere "sem DB_CONTAINER sai com 2" roda 2 ./scripts/agendador-local.sh parar
confere "  sem tocar no banco" sem_acesso
zerar; export FALSO_ENDERECO=tcp://10.0.0.1:2375
confere "destino remoto é recusado" roda 1 DB_CONTAINER=$DB ./scripts/agendador-local.sh parar
confere "  sem tocar no banco" sem_acesso
zerar; export FALSO_DO_CONTEXTO=tcp://10.0.0.1:2375
confere "os dois definidos são recusados" roda 1 DB_CONTAINER=$DB DOCKER_HOST=unix:///a.sock DOCKER_CONTEXT=longe ./scripts/agendador-local.sh parar
confere "  sem tocar no banco" sem_acesso
zerar
confere "o banco compartilhado, dito por nome, é parado" roda 0 DB_CONTAINER=$DB DOCKER_CONTEXT=outro ./scripts/agendador-local.sh parar
confere "  e o disparo fica off" grep -qx off "$FALSO/jobs"
confere "  tudo pela conexão conferida" conexao_nas_chamadas unix:///do-contexto.sock
confere "ligar religa" roda 0 DB_CONTAINER=$DB ./scripts/agendador-local.sh ligar
confere "  e o disparo volta a on" grep -qx on "$FALSO/jobs"
zerar; export FALSO_ENDERECO=tcp://10.0.0.1:2375
confere "no GitHub Actions vale o nome padrão, sem conferir o contexto" roda 0 GITHUB_ACTIONS=true ./scripts/agendador-local.sh parar
confere "  sem perguntar o contexto" bash -c '! grep -q "context inspect" "$1"' _ "$FALSO/chamadas"

echo "▸ corridas"
for c in corrida-limpeza-de-decisoes corrida-denuncia-urgente corrida-travas corrida-email-junto corrida-nome-contestacao \
         corrida-vaga-escondida corrida-aviso-sem-conta corrida-aviso-cota-moderacao; do
  zerar
  confere "$c sem DB_CONTAINER sai com 2" roda 2 bash "scripts/$c.sh"
  confere "  sem tocar no banco" sem_acesso
  export FALSO_ENDERECO=tcp://10.0.0.1:2375
  confere "$c com destino remoto sai com 2" roda 2 DB_CONTAINER=$DB bash "scripts/$c.sh"
  confere "  sem tocar no banco" sem_acesso
done

# A CI roda o aviso sem conta por dentro da corrida do aviso de cota, sem DB_CONTAINER. O disparo de mentira em "x" faz o
# roteiro parar logo depois da conferência: chegar ali prova que passou por ela.
zerar; echo x >"$FALSO/jobs"
roda 1 GITHUB_ACTIONS=true timeout 120 bash scripts/corrida-aviso-cota-moderacao.sh
confere "no GitHub Actions, a corrida do aviso de cota chega ao aviso sem conta sem DB_CONTAINER" \
  grep -q 'não sei se os agendamentos disparam' "$TMP/saida"
confere "  sem perguntar o contexto" bash -c '! grep -q "context inspect" "$1"' _ "$FALSO/chamadas"

# Uma sessão que não termina (a outra a segura, e quem a soltaria espera por ela) tem de reprovar, não travar o roteiro.
cat >"$TMP/presa.sh" <<'EOF'
set -uo pipefail
TMP=$1; ESPERA_S=2
psql() { if [ "${1:-}" = -c ]; then echo "$2" >>"$TMP/pedidos"; return 0; fi; echo pid:41; exec sleep 8; }
. "$2/scripts/lib-corrida-sessoes.sh"
sessao_abre a
sessao_fecha a
echo "passou direto com $SAIDA"
EOF
zerar; : >"$TMP/pedidos"
SECONDS=0
bash "$TMP/presa.sh" "$TMP" "$RAIZ" >"$TMP/saida" 2>&1; s=$?
confere "fechar uma sessão que não termina reprova" [ "$s" = 1 ]
confere "  dentro do prazo" [ "$SECONDS" -lt 6 ]
confere "  e encerra a sessão dela no banco" grep -q 'pg_terminate_backend(41)' "$TMP/pedidos"

if [ "$falhas" = 0 ]; then echo "✓ banco local: $casos casos"; else echo "✗ banco local: $falhas de $casos falharam"; exit 1; fi
