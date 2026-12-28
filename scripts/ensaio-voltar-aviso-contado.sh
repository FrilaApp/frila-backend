#!/usr/bin/env bash
# Ensaio da volta da 20261225410000, com a rotina rodando ao mesmo tempo. A volta roda numa transação DESFEITA; a rotina grava
# de verdade, só em linhas sintéticas que o ensaio cria e apaga.
#
# Uso: ./scripts/ensaio-voltar-aviso-contado.sh <container_do_banco> <banco>
# O banco tem de estar com todas as migrações e sem retirada de verdade.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
DB="${2:?informe o banco (com todas as migrações aplicadas)}"
[[ "$DB" =~ ^[a-z_][a-z0-9_]*$ ]] || { echo "✗ nome de banco inválido" >&2; exit 1; }
VOLTA="${VOLTA:-supabase/operacao/voltar-aviso-contado-do-envio.sql}"
[ -f "$VOLTA" ] || { echo "✗ não achei $VOLTA" >&2; exit 1; }
# Sem o begin e o commit do roteiro, que sairiam da transação do ensaio.
volta() { sed -e '/^begin;$/d' -e '/^commit;$/d' "$VOLTA"; }
if volta | grep -inE '^[[:space:]]*(begin|commit|rollback)([[:space:]]+(transaction|work))?[[:space:]]*;'; then
  echo "✗ há comando de transação no roteiro. Nada foi rodado."
  exit 1
fi

psql1() { docker exec -i "$C" psql -X -q -At -U postgres -d "$DB" -v ON_ERROR_STOP=1 "$@"; }
ROTINA='select privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes();'
APAGA="delete from privado.alerta_emitido where codigo like 'apagamento_em_7_dias_dd42%';
set session_replication_role = 'replica';
delete from privado.conteudo_escondido where id::text like 'dd42%';"

# Uma retirada com texto guardado. $1: quanto falta para vencer. $2: a data do envio confirmado, ou null.
prepara() {
  psql1 >/dev/null <<SQL
$APAGA
reset session_replication_role;
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em,
  regra_aplicada, aviso_de_apagamento_em)
values ('dd420001-4200-4000-8000-000000000001', 'recado_chamada', gen_random_uuid(), '{"recado": "Texto sintético do ensaio"}',
  now() - interval '8 months', 'retirar', 'Motivo sintético da decisão', now() + interval '$1' - interval '6 months', 'ofensa', $2);
SQL
}

T=$(mktemp -d)
trap '' PIPE   # escrever numa sessão que caiu não derruba o ensaio: o erro dela é lido no fim
limpa() {
  { exec 3>&- 4>&- 5>&-; } 2>/dev/null
  wait 2>/dev/null
  psql1 -c "$APAGA" >/dev/null
  rm -rf "$T"
}
trap limpa EXIT

# Sessões que ficam abertas e recebem comandos: a (rotina), b (volta), c (quem segura a rotina antes do registro).
abre() {
  rm -f "$T/$1.in"; mkfifo "$T/$1.in"
  psql1 <"$T/$1.in" >"$T/$1.out" 2>&1 3>&- 4>&- 5>&- &
  eval "pid_$1=\$!"
  case "$1" in a) exec 3>"$T/a.in" ;; b) exec 4>"$T/b.in" ;; c) exec 5>"$T/c.in" ;; esac
  manda "$1" "set application_name = 'ensaio_$1';"
}
manda() { case "$1" in a) printf '%s\n' "$2" >&3 ;; b) printf '%s\n' "$2" >&4 ;; c) printf '%s\n' "$2" >&5 ;; esac; }
fecha() { case "$1" in a) exec 3>&- ;; b) exec 4>&- ;; c) exec 5>&- ;; esac; eval "wait \$pid_$1" 2>/dev/null; }
vivo() { eval "kill -0 \$pid_$1" 2>/dev/null; }
feitos() { grep -c '^feito$' "$T/$1.out"; }
presa() {
  [ "$(psql1 -c "select exists (select 1 from pg_locks l join pg_stat_activity s on s.pid = l.pid
                 where s.application_name = 'ensaio_$1' and not l.granted)")" = t ]
}
# Espera a sessão $1 chegar a $2 marcas de "feito".
espera() {
  local fim=$((SECONDS + 30))
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(feitos "$1")" -lt "$2" ] || return 0
    vivo "$1" || return 1
    sleep 0.05
  done
  return 1
}
# Espera a sessão $1 chegar a $2 marcas de "feito", ficar presa numa trava ou cair.
ate() {
  local fim=$((SECONDS + 30))
  while [ "$SECONDS" -lt "$fim" ]; do
    [ "$(feitos "$1")" -lt "$2" ] || return 0
    presa "$1" && return 0
    vivo "$1" || return 1
    sleep 0.05
  done
  return 1
}
erro() { grep -m1 'ERROR' "$T/$1.out" | cut -c1-200; }

falha=0
ok() { echo "✓ $1"; }
ruim() { echo "✗ $1: $(erro a) $(erro b)" >&2; falha=1; }
voltando() { manda b 'begin;'; volta >&4; manda b "select 'feito';"; }
# A volta para com a mensagem $1, sem chegar ao fim.
recusa() {
  local fim=$((SECONDS + 30))
  while [ "$SECONDS" -lt "$fim" ]; do
    grep -q "$1" "$T/b.out" && return 0
    [ "$(feitos b)" -lt 1 ] || return 1
    sleep 0.05
  done
  return 1
}

# 1. Retirada perto de vencer esperando a confirmação: recusa.
prepara '3 days' null || exit 1
abre b; voltando
if recusa 'esperando a confirmação'; then ok "esperando a confirmação, recusa"; else ruim "devia recusar"; fi
fecha b

# 2. A um dia da janela: recusa também.
prepara '7 days 12 hours' null || exit 1
abre b; voltando
if recusa 'esperando a confirmação'; then ok "a um dia da janela, recusa"; else ruim "a um dia da janela, devia recusar"; fi
fecha b

# 3. Confirmada: volta, e a rotina torna a marcar no pedido.
prepara '3 days' 'now()' || exit 1
abre b; voltando
manda b "select 'marca=' || (pg_get_functiondef('privado.vigiar_contestacoes()'::regprocedure) like '%set aviso_de_apagamento_em = v_agora%');"
manda b "select 'feito';"
if espera b 2 && grep -q '^marca=true$' "$T/b.out"; then ok "sem retirada esperando, volta"; else ruim "devia voltar"; fi
manda b 'rollback;'; fecha b

# 4 e 5. A rotina em andamento: a volta espera ela terminar.
prepara '3 days' 'now()' || exit 1
abre a; manda a 'begin;'; manda a "$ROTINA"; manda a "select 'feito';"; espera a 1
abre b; voltando
if ate b 1 && presa b; then ok "espera a rotina em andamento"; else ruim "não esperou a rotina em andamento"; fi
manda a 'commit;'; fecha a
espera b 1; manda b 'rollback;'; fecha b

prepara '3 days' 'now()' || exit 1
abre c; manda c 'begin;'; manda c 'lock table privado.contestacao_da_retirada in access exclusive mode;'; manda c "select 'feito';"; espera c 1
abre a; manda a 'begin;'; manda a "$ROTINA"; manda a "select 'feito';"; ate a 1
abre b; voltando
if ate b 1 && presa b; then ok "espera a rotina que ainda não chegou no registro"; else ruim "não esperou a rotina que ainda não chegou no registro"; fi
manda c 'commit;'; fecha c
espera a 1; manda a 'commit;'; fecha a
espera b 1; manda b 'rollback;'; fecha b

exit "$falha"
