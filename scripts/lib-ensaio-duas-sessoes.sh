# shellcheck shell=bash
# Apoio dos ensaios de duas sessões: um banco descartável por caso, cópia do banco de origem (que só é lido), e sessões que
# ficam abertas e recebem comandos. Nada é apagado linha a linha: cada caso nasce num banco novo, que sai no fim.
#
# Quem inclui define C (contêiner) e ORIGEM, e chama ensaio_inicia.

# shellcheck disable=SC2034  # lida por quem inclui
falha=0
BANCOS=()

ensaio_inicia() {
  [[ "$C" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || { echo "✗ nome de contêiner inválido" >&2; exit 1; }
  [[ "$ORIGEM" =~ ^[a-z_][a-z0-9_]*$ ]] || { echo "✗ nome de banco inválido" >&2; exit 1; }
  T=$(mktemp -d)
  MARCA="$$_$((RANDOM))"
  N=0
  trap '' PIPE   # escrever numa sessão que caiu não derruba o ensaio: o código de saída dela é conferido
  trap ensaio_fim EXIT
}

admin() { docker exec -i -e PGPASSWORD=postgres "$C" psql -X -q -At -U supabase_admin -v ON_ERROR_STOP=1 "$@"; }
# Todo comando do ensaio vai para o banco do caso, e para nenhum outro.
psql1() { docker exec -i "$C" psql -X -q -At -U postgres -d "$BANCO" -v ON_ERROR_STOP=1 "$@"; }

# Um banco novo, de nome único, com o estado do banco de origem. Só se escreve nele depois de conferido.
banco_novo() {
  N=$((N + 1))
  BANCO="ensaio_aviso_${MARCA}_$N"
  [ "$(admin -d postgres -c "select count(*) from pg_database where datname = '$BANCO'")" = 0 ] ||
    { echo "✗ o banco $BANCO já existe: nada foi feito" >&2; exit 1; }
  admin -d postgres -c "create database $BANCO template template0" >/dev/null || { echo "✗ não criei $BANCO" >&2; exit 1; }
  BANCOS+=("$BANCO")
  # O pg_cron só existe no banco principal: os erros dele na cópia são esperados, e o que o ensaio usa é conferido abaixo.
  docker exec -e PGPASSWORD=postgres "$C" sh -c \
    "pg_dump -h localhost -U supabase_admin -Fc -d $ORIGEM | pg_restore -h localhost -U supabase_admin -d $BANCO" \
    >"$T/restauro.log" 2>&1 || true
  [ "$(psql1 -c 'select current_database()')" = "$BANCO" ] || { echo "✗ não é o banco do ensaio" >&2; exit 1; }
  [ "$(psql1 -c "select to_regclass('privado.conteudo_escondido') is not null and to_regclass('privado.guarda_menor') is not null
          and to_regclass('privado.alerta_emitido') is not null and to_regprocedure('privado.vigiar_contestacoes()') is not null
          and to_regprocedure('privado.conferir_original_apagado()') is not null")" = t ] ||
    { echo "✗ a cópia ficou incompleta: $(grep -m3 'error:' "$T/restauro.log")" >&2; exit 1; }
  [ "$(psql1 -c "select to_regclass('pgmq.q_email') is not null")" = t ] || psql1 -c "select pgmq.create('email')" >/dev/null
}

tem_a_410000() {
  [ "$(psql1 -c "select col_description('privado.conteudo_escondido'::regclass, a.attnum) is not null from pg_attribute a
        where a.attrelid = 'privado.conteudo_escondido'::regclass and a.attname = 'aviso_de_apagamento_em'")" = t ]
}

ensaio_fim() {
  { exec 3>&- 4>&- 5>&-; } 2>/dev/null
  local b
  # Sessão parada numa trava não lê o fim da entrada: é encerrada antes de esperar por ela.
  for b in ${BANCOS[@]+"${BANCOS[@]}"}; do
    admin -d postgres -c "select pg_terminate_backend(pid) from pg_stat_activity where datname = '$b'" >/dev/null 2>&1
  done
  wait 2>/dev/null
  for b in ${BANCOS[@]+"${BANCOS[@]}"}; do
    admin -d postgres -c "drop database $b with (force)" >/dev/null 2>&1 || echo "ficou o banco descartável $b" >&2
  done
  rm -rf "$T"
}

# Uma retirada com texto guardado no banco do caso. Vence daqui a no máximo $1 e a mais de $2. $3: a data já gravada do
# aviso, ou null. Devolve o id. A conta de meses encurta o prazo no fim do mês: o vencimento produzido é conferido antes.
retirada() {
  local id dentro
  id=$(psql1 -c 'select gen_random_uuid()')
  [ "$(psql1 -c "select count(*) from privado.conteudo_escondido where id = '$id'")" = 0 ] ||
    { echo "✗ o id sorteado já existe" >&2; return 1; }
  psql1 >/dev/null <<SQL || return 1
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em,
  regra_aplicada, aviso_de_apagamento_em)
values ('$id', 'recado_chamada', gen_random_uuid(), '{"recado": "Texto sintético do ensaio"}', now() - interval '8 months', 'retirar',
  'Motivo sintético da decisão', now() + interval '$1' - interval '6 months', 'ofensa', $3);
SQL
  dentro=$(psql1 -c "select privado.vence_o_original(decisao, decidido_em) - now() > interval '$2'
                       and privado.vence_o_original(decisao, decidido_em) - now() <= interval '$1'
                       from privado.conteudo_escondido where id = '$id'")
  [ "$dentro" = t ] || { echo "✗ o vencimento produzido ficou fora da faixa ($2 a $1): rode em outro dia do mês" >&2; return 1; }
  printf '%s' "$id"
}

# Sessões que ficam abertas e recebem comandos: a (rotina), b (troca), c (quem segura a rotina antes do registro).
abre() {
  mkfifo "$T/$N.$1.in"
  psql1 <"$T/$N.$1.in" >"$T/$1.out" 2>&1 3>&- 4>&- 5>&- &
  eval "pid_$1=\$!"
  case "$1" in a) exec 3>"$T/$N.a.in" ;; b) exec 4>"$T/$N.b.in" ;; c) exec 5>"$T/$N.c.in" ;; esac
  manda "$1" "set application_name = 'ensaio_$1';"
}
manda() { case "$1" in a) printf '%s\n' "$2" >&3 ;; b) printf '%s\n' "$2" >&4 ;; c) printf '%s\n' "$2" >&5 ;; esac; }
# Fecha a sessão e guarda o código de saída dela.
fecha() {
  case "$1" in a) exec 3>&- ;; b) exec 4>&- ;; c) exec 5>&- ;; esac
  eval "wait \$pid_$1"
  eval "saida_$1=\$?"
}
vivo() { eval "kill -0 \$pid_$1" 2>/dev/null; }
feitos() { grep -c '^feito$' "$T/$1.out"; }
# Em que trava a sessão $1 está parada; vazio se em nenhuma.
trava() {
  psql1 -c "select string_agg(distinct coalesce(l.relation::regclass::text, l.locktype), ',') from pg_locks l
              join pg_stat_activity s on s.pid = l.pid where s.datname = current_database() and s.application_name = 'ensaio_$1'
               and not l.granted"
}
# Espera que passa do tempo reprova o ensaio e para: seguir em frente mediria outra coisa.
ESPERA_S="${ESPERA_S:-60}"
estourou() { echo "✗ espera esgotada: $1 $(erro a) $(erro b)" >&2; exit 1; }
# Espera a sessão $1 chegar a $2 marcas de "feito". Volta 1 se a sessão caiu antes.
espera() {
  local fim=$((SECONDS + ESPERA_S))
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(feitos "$1")" -lt "$2" ] || return 0
    vivo "$1" || return 1
    sleep 0.05
  done
  estourou "a sessão $1 não chegou à marca $2"
}
# Espera a sessão $1 parar numa trava antes da marca $2. Deixa em TRAVA a tabela, ou nada se ela passou direto ou caiu.
parou_em() {
  local fim=$((SECONDS + ESPERA_S))
  TRAVA=""
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(feitos "$1")" -lt "$2" ] || return 0
    TRAVA=$(trava "$1")
    [ -z "$TRAVA" ] || return 0
    vivo "$1" || return 0
    sleep 0.05
  done
  estourou "a sessão $1 não parou nem chegou à marca $2"
}
erro() { grep -m1 'ERROR' "$T/$1.out" | cut -c1-200; }
ok() { echo "✓ $1"; }
ruim() { echo "✗ $1: $2 $(erro a) $(erro b)" >&2; falha=1; }
