#!/usr/bin/env bash
# Ensaio da entrada da 20261225410000 sobre dados anteriores e com a rotina rodando ao mesmo tempo. A migração entra numa
# transação DESFEITA; a rotina grava de verdade, só em linhas sintéticas que o ensaio cria e apaga.
#
# Uso: ./scripts/ensaio-entrada-aviso-contado.sh <container_do_banco> <banco>
# O banco tem de estar ANTES desta migração: supabase db reset --local --version 20261225409000
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
DB="${2:?informe o banco (antes da 20261225410000)}"
[[ "$DB" =~ ^[a-z_][a-z0-9_]*$ ]] || { echo "✗ nome de banco inválido" >&2; exit 1; }
MIGRACAO="${MIGRACAO:-supabase/migrations/20261225410000_aviso_contado_do_envio.sql}"
[ -f "$MIGRACAO" ] || { echo "✗ não achei $MIGRACAO" >&2; exit 1; }

psql1() { docker exec -i "$C" psql -X -q -At -U postgres -d "$DB" -v ON_ERROR_STOP=1 "$@"; }
[ "$(psql1 -c "select col_description('privado.conteudo_escondido'::regclass, a.attnum) is null from pg_attribute a
      where a.attrelid = 'privado.conteudo_escondido'::regclass and a.attname = 'aviso_de_apagamento_em'")" = t ] ||
  { echo "✗ este banco já tem a 20261225410000" >&2; exit 1; }

# A mesma conta que a verificação periódica faz, na mesma ordem.
ROTINA='select privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes();'

prepara() {
  psql1 >/dev/null <<'SQL'
delete from privado.alerta_emitido where codigo like 'apagamento_em_7_dias_dd41%';
set session_replication_role = 'replica';
delete from privado.conteudo_escondido where id::text like 'dd41%';
reset session_replication_role;
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em,
  regra_aplicada, aviso_de_apagamento_em)
select x.id::uuid, 'recado_chamada', gen_random_uuid(), '{"recado": "Texto sintético do ensaio"}', now() - interval '8 months', 'retirar',
       'Motivo sintético da decisão', now() - interval '6 months' + interval '3 days', 'ofensa', x.aviso
  from (values ('dd410001-4100-4000-8000-000000000001', null::timestamptz),
               ('dd410002-4100-4000-8000-000000000002', now() - interval '1 day')) x (id, aviso);
SQL
}

T=$(mktemp -d)
trap '' PIPE   # escrever numa sessão que caiu não derruba o ensaio: o erro dela é lido no fim
limpa() {
  { exec 3>&- 4>&- 5>&-; } 2>/dev/null
  wait 2>/dev/null
  psql1 >/dev/null <<'SQL'
delete from privado.alerta_emitido where codigo like 'apagamento_em_7_dias_dd41%';
set session_replication_role = 'replica';
delete from privado.conteudo_escondido where id::text like 'dd41%';
SQL
  rm -rf "$T"
}
trap limpa EXIT

# Sessões que ficam abertas e recebem comandos: a (rotina), b (migração), c (quem segura a rotina antes do registro).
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
confere() {
  # Depois de a rotina terminar: nenhuma data gravada no pedido pode ter ficado.
  local sobrou
  manda b "select 'sobrou=' || count(*) from privado.conteudo_escondido where id::text like 'dd41%' and aviso_de_apagamento_em is not null;"
  manda b "select 'feito';"
  espera b 2 || true
  sobrou=$(grep -m1 -o 'sobrou=[0-9]*' "$T/b.out")
  manda b 'rollback;'
  if [ "$sobrou" = 'sobrou=0' ]; then
    echo "✓ $1"
  else
    echo "✗ $1: ${sobrou:-sem resposta} $(erro a) $(erro b)" >&2; falha=1
  fi
}
migra() { manda b 'begin;'; cat "$MIGRACAO" >&4; manda b "select 'feito';"; ate b 1; }

# 1. A rotina já gravou e não terminou.
prepara || exit 1
abre a; manda a 'begin;'; manda a "$ROTINA"; manda a "select 'feito';"; ate a 1
abre b; migra
manda a 'commit;'; manda a "select 'feito';"; espera a 2; fecha a
espera b 1
confere "rotina em andamento que já gravou"
fecha b

# 2. A rotina começou e ainda não chegou no registro: fica parada antes dele.
prepara || exit 1
abre c; manda c 'begin;'; manda c 'lock table privado.contestacao_da_retirada in access exclusive mode;'; manda c "select 'feito';"; ate c 1
abre a; manda a 'begin;'; manda a "$ROTINA"; manda a "select 'feito';"; ate a 1
abre b; migra
manda c 'commit;'; fecha c
espera a 1
manda a 'commit;'; manda a "select 'feito';"; espera a 2; fecha a
espera b 1
confere "rotina que começou antes e ainda não chegou no registro"
fecha b

exit "$falha"
