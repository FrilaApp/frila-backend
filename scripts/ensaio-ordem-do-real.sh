#!/usr/bin/env bash
# Ensaia a publicação: o banco montado na ordem em que o real recebe as migrações tem de ser
# igual ao montado do zero.
#
# O real não aplica as migrações na ordem do nome. Um hotfix publicado antes fica no banco, e uma
# migração mais antiga, publicada depois, reescreve por cima dele. O `db reset` e a CI aplicam
# tudo pela ordem do nome e não enxergam isso. Foi assim que 20261126120000 e 20261127072000
# trariam de volta o `contato_visivel_ate` que 20261204210000 já tinha anulado no real.
#
# O que roda, sempre no banco local (nunca no remoto):
#   1. só as migrações que o real tem (as do ref dado; `origin/main` por padrão);
#   2. por cima, as que faltam, como `scripts/aplicar-remoto.sh` faz, e a semente de novo;
#   3. o pgTAP inteiro nesse banco, que é o que o real vai ter;
#   4. do zero, com todas as migrações desta cópia, e compara com 2
#      (`desvio.sql` + `ensaio-ordem-do-real.sql`);
#   5. as pendentes por cima do banco do real já com os dados sintéticos de `cenarios.sql`,
#      porque migração que passa em tabela vazia pode falhar em tabela com linha.
# Saída 0: tudo certo. 1: os bancos diferem ou o pgTAP falhou. 2: não mediu (inclui migração
# que não aplica). O banco local é recriado várias vezes e volta ao `db reset` normal no fim.
#
# Uso:  ./scripts/ensaio-ordem-do-real.sh [ref-com-o-que-o-real-tem] [pasta-para-os-relatorios]
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

REAL="${1:-origin/main}"
DB="supabase_db_frila-backend"
RAIZ="$PWD"
TMP=$(mktemp -d) || exit 2
trap 'rm -rf "$TMP"' EXIT
SAIDA="${2:-}"
if [ -n "$SAIDA" ]; then mkdir -p "$SAIDA" || exit 2; else SAIDA="$TMP"; fi

nao_medi() { echo "✗ não medi: $1" >&2; exit 2; }

# Piso de cada consulta do retrato. Em 19/12/2026 o `desvio.sql` devolveu 3139 linhas e o
# `ensaio-ordem-do-real.sql`, 3997 (banco local, todas as migrações). Abaixo disto a consulta não
# mediu, e dois retratos vazios não podem sair como "iguais".
MINIMO_DESVIO=2000
MINIMO_COMPLEMENTO=2000

docker exec "$DB" true 2>/dev/null || nao_medi "o banco local ($DB) não está de pé"
git rev-parse --verify --quiet "$REAL^{commit}" >/dev/null || nao_medi "ref desconhecido: $REAL"

# A cópia com o que o real tem.
mkdir -p "$TMP/real/supabase/migrations"
cp "$RAIZ/supabase/config.toml" "$RAIZ/supabase/seed.sql" "$TMP/real/supabase/" || nao_medi "sem config ou semente"
cp -R "$RAIZ/supabase/templates" "$TMP/real/supabase/" || nao_medi "sem os modelos de e-mail"
no_real=$(git ls-tree -r --name-only "$REAL" supabase/migrations | grep '\.sql$') || nao_medi "o ref não tem migração"
for arq in $no_real; do
  [ -f "$arq" ] || nao_medi "o real tem $arq e esta cópia não"
  git show "$REAL:$arq" > "$TMP/real/$arq" || nao_medi "não li $arq em $REAL"
  cmp -s "$arq" "$TMP/real/$arq" || nao_medi "$arq mudou em relação ao real: migração aplicada não se edita"
done

pendentes=""
for arq in supabase/migrations/*.sql; do
  [ -f "$TMP/real/$arq" ] || pendentes="$pendentes $arq"
done
echo "▸ $(printf '%s\n' "$no_real" | wc -l | tr -d ' ') migrações no real ($REAL), $(echo "$pendentes" | wc -w | tr -d ' ') pendentes"

psql_local() {  # roda o SQL do arquivo dado
  docker exec -i -e PGPASSWORD=postgres "$DB" psql -U postgres -d postgres -At -v ON_ERROR_STOP=1 < "$1"
}

contar() { local n; n=$(wc -l < "$1") || nao_medi "não li $1"; echo $((n)); }

medir() {  # medir <consulta> <mínimo de linhas> <destino>: acrescenta o resultado ao destino
  local n
  psql_local "$RAIZ/scripts/$1" > "$3.parte" || nao_medi "a consulta $1 falhou"
  n=$(contar "$3.parte") || exit 2
  [ "$n" -ge "$2" ] || nao_medi "$1 devolveu $n linhas, menos que o mínimo de $2"
  cat "$3.parte" >> "$3" || nao_medi "não escrevi em $3"
}

retrato() {
  local antes depois
  : > "$1.tmp" || nao_medi "não escrevi em $1.tmp"
  medir desvio.sql "$MINIMO_DESVIO" "$1.tmp"
  medir ensaio-ordem-do-real.sql "$MINIMO_COMPLEMENTO" "$1.tmp"
  LC_ALL=C sort "$1.tmp" > "$1" || nao_medi "o sort de $1 falhou"
  antes=$(contar "$1.tmp") || exit 2
  depois=$(contar "$1") || exit 2
  [ "$antes" = "$depois" ] || nao_medi "o sort de $1 devolveu $depois de $antes linhas"
  rm -f "$1.tmp" "$1.tmp.parte"
}

comparar() {  # comparar <a> <b> <relatório>: 0 iguais, 1 diferentes; erro do diff não é resposta
  local rc=0
  : > "$3" || nao_medi "não escrevi em $3"
  diff "$1" "$2" > "$3" || rc=$?
  [ "$rc" -le 1 ] || nao_medi "o diff de $1 e $2 falhou"
  return "$rc"
}

rodar() {  # rodar <log> <comando...>: só mostra a saída quando falha
  local log="$1"; shift
  "$@" > "$log" 2>&1 || { tail -30 "$log" >&2; nao_medi "falhou: $*"; }
}

aplicar_pendentes() {
  for arq in $pendentes; do cp "$arq" "$TMP/real/$arq" || nao_medi "não copiei $arq"; done
  rodar "$SAIDA/$1" supabase migration up --local --include-all --workdir "$TMP/real"
}

echo "▸ 1. Banco como o real está (sem cenários)"
rodar "$SAIDA/reset-real.log" supabase db reset --local --workdir "$TMP/real"
retrato "$SAIDA/real-hoje.txt"

echo "▸ 2. Pendentes por cima, na ordem do nome"
aplicar_pendentes pendentes.log
rodar "$SAIDA/semente.log" psql_local supabase/seed.sql
retrato "$SAIDA/real-depois.txt"

echo "▸ 3. pgTAP no banco que o real vai ter"
rodar "$SAIDA/cenarios.log" psql_local supabase/cenarios.sql
pgtap=0
supabase test db > "$SAIDA/pgtap-ordem-do-real.log" 2>&1 || pgtap=1
grep -E '^(Files=|Result:)' "$SAIDA/pgtap-ordem-do-real.log"
# Sem arquivo de teste (pasta que o Docker não enxerga), o pg_prove sai 0 com "Result: NOTESTS".
[ "$pgtap" = 1 ] || grep -q '^Result: PASS' "$SAIDA/pgtap-ordem-do-real.log" \
  || nao_medi "o pgTAP saiu 0 sem 'Result: PASS'"

echo "▸ 4. Banco do zero (sem cenários)"
rodar "$SAIDA/reset-zero.log" supabase db reset --local --workdir "$TMP/real"
retrato "$SAIDA/do-zero.txt"

echo "▸ 5. Pendentes por cima do banco do real com dados sintéticos"
for arq in $pendentes; do rm "$TMP/real/$arq" || nao_medi "não tirei $arq da cópia do real"; done
git show "$REAL:supabase/cenarios.sql" > "$TMP/real/supabase/cenarios.sql" || nao_medi "o ref não tem cenarios.sql"
rodar "$SAIDA/reset-com-dados.log" supabase db reset --local --workdir "$TMP/real"
aplicar_pendentes pendentes-com-dados.log
echo "  ✓ aplicaram"

rodar "$SAIDA/reset-final.log" supabase db reset --local

comparar "$SAIDA/real-hoje.txt" "$SAIDA/real-depois.txt" "$SAIDA/o-que-muda-no-real.diff"
echo "▸ O que a publicação muda no real: $(grep -c '^>' "$SAIDA/o-que-muda-no-real.diff") linhas entram, $(grep -c '^<' "$SAIDA/o-que-muda-no-real.diff") saem"

iguais=0
if comparar "$SAIDA/real-depois.txt" "$SAIDA/do-zero.txt" "$SAIDA/divergencia.diff"; then
  echo "✓ ordem do real = do zero: $(wc -l < "$SAIDA/do-zero.txt" | tr -d ' ') linhas iguais (corpos, permissões, políticas, comentários e dados)"
else
  iguais=1
  echo "✗ DIVERGEM (< ordem do real, > do zero):"
  cat "$SAIDA/divergencia.diff"
fi
[ "$pgtap" = 0 ] || echo "✗ o pgTAP falhou no banco da ordem do real (veja pgtap-ordem-do-real.log)"
[ "$iguais" = 0 ] && [ "$pgtap" = 0 ]
