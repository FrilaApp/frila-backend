#!/usr/bin/env bash
# Autoteste do `ensaio-ordem-do-real.sh`: ensaio que passa sem ter medido publica migração errada.
#
#   1. Cada falha do caminho, injetada com `docker`, `supabase`, `sort` e `diff` falsos, sai 2
#      (não mediu), e nunca 0. Não toca o banco.
#   2. Um `WITH GRANT OPTION` a mais e um concedente diferente mudam o retrato. Precisa do banco
#      local de pé, numa transação desfeita.
#
# Uso:  ./scripts/teste-ensaio-ordem-do-real.sh
# `ENSAIO_SH` e `ENSAIO_SQL` trocam os arquivos julgados (o `ENSAIO_SH` tem de estar em scripts/).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

ENSAIO_SH="${ENSAIO_SH:-scripts/ensaio-ordem-do-real.sh}"
ENSAIO_SQL="${ENSAIO_SQL:-scripts/ensaio-ordem-do-real.sql}"
DB="supabase_db_frila-backend"
TMP=$(mktemp -d) || exit 2
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/bin" || exit 2

cat > "$TMP/bin/docker" <<'FIM'
#!/usr/bin/env bash
case " $* " in *" psql "*) ;; *) exit 0 ;; esac
entrada=$(cat)
case "$entrada" in
  *"A impressão digital do banco"*) nome=desvio; n=${FALSO_DESVIO:-2500} ;;
  *'O que o `desvio.sql` não olha'*) nome=complemento; n=${FALSO_COMPLEMENTO:-2500} ;;
  *) exit 0 ;;
esac
[ "$n" = 0 ] || seq -f "$nome %g" "$n"
FIM
cat > "$TMP/bin/supabase" <<'FIM'
#!/usr/bin/env bash
[ "$1 $2" != "test db" ] || echo "Result: ${FALSO_PGTAP:-PASS}"
FIM
cat > "$TMP/bin/sort" <<FIM
#!/usr/bin/env bash
case "\${FALSO_SORT:-}" in
  erro) exit 2 ;;
  vazio) exit 0 ;;
esac
exec $(command -v sort) "\$@"
FIM
cat > "$TMP/bin/diff" <<FIM
#!/usr/bin/env bash
[ -z "\${FALSO_DIFF:-}" ] || exit 2
exec $(command -v diff) "\$@"
FIM
chmod +x "$TMP"/bin/*

falhas=0
ok() { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falhas=$((falhas + 1)); }

caso() {  # caso <saída esperada> <descrição> [VAR=valor...]
  local esperado="$1" nome="$2" rc=0; shift 2
  env PATH="$TMP/bin:$PATH" "$@" "$ENSAIO_SH" HEAD > "$TMP/saida.log" 2>&1 || rc=$?
  if [ "$rc" = "$esperado" ]; then
    ok "$nome: saiu $rc"
  else
    falhou "$nome: saiu $rc, esperado $esperado"
    grep -E '^(✓|✗)' "$TMP/saida.log" >&2
  fi
}

echo "▸ 1. Erros do caminho"
caso 0 "retratos inteiros e iguais"
caso 2 "relatório vazio" FALSO_DESVIO=0 FALSO_COMPLEMENTO=0
caso 2 "uma das consultas vazia" FALSO_DESVIO=0
caso 2 "relatório de uma linha por consulta" FALSO_DESVIO=1 FALSO_COMPLEMENTO=1
caso 2 "sort falha" FALSO_SORT=erro
caso 2 "sort sai 0 sem escrever" FALSO_SORT=vazio
caso 2 "diff falha" FALSO_DIFF=1
caso 2 "pgTAP sem nenhum teste" FALSO_PGTAP=NOTESTS

echo "▸ 2. Permissão completa (banco local, transação desfeita)"
docker exec "$DB" true 2>/dev/null || { echo "✗ não medi: o banco local ($DB) não está de pé" >&2; exit 2; }

retratar() {  # retratar <sql que muda a permissão>: imprime só o que a mudança acrescenta ou tira
  { echo 'begin;'
    cat "$ENSAIO_SQL"
    printf '%s\n' '\echo ----' "$1"
    cat "$ENSAIO_SQL"
    echo 'rollback;'
  } | docker exec -i -e PGPASSWORD=postgres "$DB" \
        psql -U postgres -d postgres -At -q -v ON_ERROR_STOP=1 > "$TMP/retratos" || return 2
  awk '$0 == "----" { depois = 1; next } !depois { print > a; next } { print > d }' \
    a="$TMP/antes" d="$TMP/depois" "$TMP/retratos"
  [ -s "$TMP/antes" ] && [ -s "$TMP/depois" ] || return 2
  diff <(LC_ALL=C sort "$TMP/antes") <(LC_ALL=C sort "$TMP/depois") | grep '^[<>]'
}

aparece() {  # aparece <descrição> <sql>
  local mudou rc=0
  mudou=$(retratar "$2") || rc=$?
  [ "$rc" != 2 ] || { falhou "$1: a consulta falhou"; return; }
  if [ -n "$mudou" ]; then
    ok "$1:"; printf '%s\n' "$mudou" | sed 's/^/      /'
  else
    falhou "$1: o retrato não mudou"
  fi
}

# `authenticated` já executa esta função: só o direito de repassar é novo.
FUNCAO='public.minhas_chamadas(text, text, int)'
aparece "WITH GRANT OPTION a mais" \
  "grant execute on function $FUNCAO to authenticated with grant option;"

# Mesmo papel, mesmo privilégio e mesmo repasse; muda só quem concedeu.
rc=0
por_dono=$(retratar "grant execute on function $FUNCAO to service_role with grant option;
  grant execute on function $FUNCAO to anon;") || rc=$?
por_outro=$(retratar "grant execute on function $FUNCAO to service_role with grant option;
  set local role service_role;
  grant execute on function $FUNCAO to anon;
  reset role;") || rc=$?
if [ "$rc" != 2 ] && [ "$por_dono" != "$por_outro" ]; then
  ok "concedente diferente muda o retrato"
else
  falhou "concedente diferente: o retrato é o mesmo"
fi

if [ "$falhas" = 0 ]; then echo "✓ autoteste do ensaio passou"; else echo "✗ $falhas caso(s) reprovaram" >&2; exit 1; fi
