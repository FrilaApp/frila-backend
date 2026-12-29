#!/usr/bin/env bash
# Autoteste da conferência do banco local (lib-banco-local.sh) e do estado guardado pelo agendador-local.sh, com um `docker`
# de mentira: não toca em banco nenhum e roda sem Docker. RAIZ aponta outra cópia do repositório, para provar que os casos caem.
#
# Uso: ./scripts/teste-banco-local.sh      Saída: 0 todos passaram; 1 algum falhou.
set -uo pipefail

RAIZ=${RAIZ:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
TMP=$(mktemp -d "${TMPDIR:-/tmp}/frila-banco-local.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat >"$TMP/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FALSO/chamadas"
case "$1 ${2:-}" in
  "context inspect") echo "$FALSO_ENDERECO"; exit 0 ;;
  "port "*) echo "0.0.0.0:$FALSO_PORTA"; exit 0 ;;
  "inspect --format") cat "$FALSO/id"; exit 0 ;;
esac
linha="$*"
case "$linha" in
  *"alter system set cron.launch_active_jobs = "*) v=${linha#*launch_active_jobs = }; printf '%s\n' "${v%% *}" >"$FALSO/jobs" ;;
  *"show cron.launch_active_jobs"*) cat "$FALSO/jobs" ;;
  *"job_run_details"*) echo 0 ;;
esac
EOF
chmod +x "$TMP/bin/docker"

export PATH="$TMP/bin:$PATH" FALSO="$TMP/falso" FRILA_TRAVAS="$TMP/travas" FALSO_PORTA=54322
DB=supabase_db_frila-backend
unset GITHUB_ACTIONS DOCKER_HOST

falhas=0 casos=0
confere() {  # confere <descrição> <comando…>
  casos=$((casos + 1))
  local nome=$1
  shift
  if "$@"; then printf '  ✓ %s\n' "$nome"; else printf '  ✗ %s\n' "$nome"; falhas=$((falhas + 1)); [ ! -f "$TMP/saida" ] || sed 's/^/      /' "$TMP/saida" | tail -4; fi
}
zerar() {
  rm -rf "$FALSO" "$FRILA_TRAVAS"
  mkdir -p "$FALSO"
  echo on >"$FALSO/jobs"
  echo conteiner-a >"$FALSO/id"
  : >"$FALSO/chamadas"
  export FALSO_ENDERECO=unix:///falso.sock
}
jobs_estao() { [ "$(cat "$FALSO/jobs")" = "$1" ]; }
sem_exec() { ! grep -q '^exec' "$FALSO/chamadas"; }
# Cada chamada vem de um processo próprio, que acaba: é o dono que caiu.
agendador() { (cd "$RAIZ" && DB_CONTAINER=$DB bash -c './scripts/agendador-local.sh "$0"; s=$?; exit $s' "$1") >"$TMP/saida" 2>&1; }
# Um dono que segue vivo depois de parar, até a gente escrever no fifo.
dono_vivo() {
  rm -f "$TMP/solta" "$TMP/parou" && mkfifo "$TMP/solta"
  (cd "$RAIZ" && DB_CONTAINER=$DB exec bash -c './scripts/agendador-local.sh parar; : >"$0/parou"; read -r _ <"$0/solta"' "$TMP") >/dev/null 2>&1 &
  vivo=$!
  for _ in $(seq 1 200); do [ -f "$TMP/parou" ] && return 0; sleep 0.1; done
  return 1
}
acabar_dono() { echo >"$TMP/solta"; wait "$vivo" 2>/dev/null; }

echo "▸ agendador"
zerar
confere "parar desliga" agendador parar
confere "  e o disparo fica off" jobs_estao off
confere "ligar, depois de o dono cair, recupera" agendador ligar
confere "  e diz que recuperou" grep -q 'é recuperado' "$TMP/saida"
confere "  e o disparo volta a on" jobs_estao on

zerar; echo off >"$FALSO/jobs"
agendador parar
confere "parar sobre um banco já desligado: ligar devolve o estado de antes (off)" agendador ligar
confere "  e o disparo continua off" jobs_estao off

zerar
agendador parar
confere "segundo parar, com o primeiro dono caído, guarda o estado de antes dele" agendador parar
agendador ligar
confere "  e ligar devolve on, não o off da primeira parada" jobs_estao on

zerar
dono_vivo
confere "com o dono vivo, ligar de outro é recusado" bash -c '! "$@"' _ env -C "$RAIZ" DB_CONTAINER=$DB ./scripts/agendador-local.sh ligar
confere "  e o disparo continua off" jobs_estao off
confere "com o dono vivo, parar de outro é recusado" bash -c '! "$@"' _ env -C "$RAIZ" DB_CONTAINER=$DB ./scripts/agendador-local.sh parar
acabar_dono

# Quem parou chama um roteiro que também para (as corridas fazem isso): ele usa a parada, sem tomar a guarda.
zerar
(cd "$RAIZ" && DB_CONTAINER=$DB bash -c '
  ./scripts/agendador-local.sh parar
  antes=$(cat "$0")
  bash -c "./scripts/agendador-local.sh parar; s=\$?; exit \$s" && : >"$1/parou-dentro"
  bash -c "./scripts/agendador-local.sh ligar; s=\$?; exit \$s" || : >"$1/recusado-dentro"
  [ "$(cat "$0")" = "$antes" ] && : >"$1/guarda-igual"
  ./scripts/agendador-local.sh ligar; s=$?; exit $s
' "$FRILA_TRAVAS/$DB.agendador" "$FALSO") >"$TMP/saida" 2>&1
confere "quem descende do dono também para" [ -f "$FALSO/parou-dentro" ]
confere "  sem tomar a guarda dele" [ -f "$FALSO/guarda-igual" ]
confere "  e não religa o que o dono parou" [ -f "$FALSO/recusado-dentro" ]
confere "  e o dono religa no fim" jobs_estao on

zerar; echo off >"$FALSO/jobs"
agendador parar
echo conteiner-b >"$FALSO/id"
agendador ligar
confere "outro contêiner com o mesmo nome não herda o estado guardado: ligar liga" jobs_estao on

zerar
export FALSO_ENDERECO=tcp://10.0.0.1:2375
confere "contexto remoto: o agendador recusa" bash -c '! "$@"' _ env -C "$RAIZ" DB_CONTAINER=$DB ./scripts/agendador-local.sh parar
confere "  sem executar nada no contêiner" sem_exec
zerar
confere "DOCKER_HOST remoto: o agendador recusa" bash -c '! "$@"' _ env -C "$RAIZ" DB_CONTAINER=$DB DOCKER_HOST=ssh://alguem@exemplo.invalid ./scripts/agendador-local.sh parar
confere "  sem executar nada no contêiner" sem_exec

echo "▸ corridas"
for c in corrida-limpeza-de-decisoes corrida-denuncia-urgente; do
  zerar
  (cd "$RAIZ" && env -u DB_CONTAINER bash "scripts/$c.sh") >"$TMP/saida" 2>&1
  confere "$c sem DB_CONTAINER sai com 2" [ $? = 2 ]
  export FALSO_ENDERECO=tcp://10.0.0.1:2375
  (cd "$RAIZ" && DB_CONTAINER=$DB bash "scripts/$c.sh") >"$TMP/saida" 2>&1
  confere "$c com contexto remoto recusa" [ $? != 0 ]
  confere "  sem executar nada no contêiner" sem_exec
done

echo "▸ banco da suíte e uso único"
zerar
lib() { (cd "$RAIZ" && . scripts/lib-banco-local.sh && "$@") >"$TMP/saida" 2>&1; }
confere "o contêiner do projeto, na porta dele, é aceito" lib banco_da_suite "$DB"
confere "outro nome é recusado" bash -c '! "$@"' _ env -C "$RAIZ" bash -c '. scripts/lib-banco-local.sh && banco_da_suite supabase_db_outro 2>/dev/null'
FALSO_PORTA=55555
confere "o mesmo nome em outra porta é recusado" bash -c '! "$@"' _ env -C "$RAIZ" bash -c '. scripts/lib-banco-local.sh && banco_da_suite supabase_db_frila-backend 2>/dev/null'
FALSO_PORTA=54322
segundo() { env -C "$RAIZ" bash -c '. scripts/lib-banco-local.sh && travar_uso "$0"' "$DB" >"$TMP/saida" 2>&1; }
mkdir -p "$FRILA_TRAVAS/$DB.uso" && echo $$ >"$FRILA_TRAVAS/$DB.uso/pid"
confere "com outra prova viva usando o banco, a segunda é recusada" bash -c '! "$@"' _ env -C "$RAIZ" bash -c '. scripts/lib-banco-local.sh && travar_uso supabase_db_frila-backend 2>/dev/null'
(exit 0) & morto=$!
wait "$morto"
echo "$morto" >"$FRILA_TRAVAS/$DB.uso/pid"
confere "a trava de um processo que já não existe é tomada" segundo
confere "soltar devolve a própria trava" lib eval "travar_uso $DB && soltar_uso && [ ! -d '$FRILA_TRAVAS/$DB.uso' ]"
mkdir -p "$FRILA_TRAVAS/$DB.uso" && echo $$ >"$FRILA_TRAVAS/$DB.uso/pid"
lib soltar_uso
confere "quem não travou não solta a trava de outro" [ -d "$FRILA_TRAVAS/$DB.uso" ]

echo "▸ sessões das corridas"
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
