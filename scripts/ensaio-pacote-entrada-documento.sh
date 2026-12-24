#!/usr/bin/env bash
# Ensaia o pacote da entrada com CPF ou CNPJ numa pilha local SÓ SUA. Nunca conecta a servidor remoto.
# Método do ensaio do João Paulo (scripts/ensaio-pacote-20261223.sh, #773). Zera o banco da pilha várias vezes.
#
# Prova: o banco como o real aceita o pacote; a 2ª rodada é recusada; a volta devolve o catálogo de antes; o pacote funciona
# só com o que o real tem, sem o resto da develop; a chave liga, desliga e religa; o que falta da develop, aplicado por cima,
# termina igual à develop do zero, e os testes do banco passam nesse estado. Saída 0: tudo certo. 1: alguma prova falhou.
# 2: não mediu.
#
# Uso: ./scripts/ensaio-pacote-entrada-documento.sh <pasta da pilha>
#   A pasta tem supabase/ com um config.toml de project_id e portas próprios (nunca o "frila-backend").
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
nao_medi() { echo "✗ não medi: $1" >&2; exit 2; }
PILHA="${1:-}"
[ -f "$PILHA/supabase/config.toml" ] || nao_medi "diga a pasta da pilha própria"
PROJETO=$(sed -n 's/^project_id = "\(.*\)"$/\1/p' "$PILHA/supabase/config.toml")
[ -n "$PROJETO" ] && [ "$PROJETO" != "frila-backend" ] || nao_medi "use outro project_id: a pilha frila-backend é de todos"
DB="supabase_db_$PROJETO"
P=supabase/operacao/pacote-entrada-com-documento
TMP=$(mktemp -d) || exit 2
trap 'rm -rf "$PILHA/real" "$PILHA/supabase/tests"; [ "$ruim" = 0 ] && rm -rf "$TMP"' EXIT
ruim=0
ok() { echo "  ✓ $1"; }
falhou() { echo "  ✗ $1" >&2; ruim=1; }
psql_local() { docker exec -i -e PGPASSWORD=postgres "$DB" psql -U postgres -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
sql() { psql_local -c "$1" || nao_medi "consulta falhou: $1"; }
entra() { if psql_local < "$1" > "$TMP/saida.log" 2>&1; then ok "$2"; else falhou "$2"; tail -5 "$TMP/saida.log" >&2; fi; }
recusa() {
  if psql_local < "$1" > "$TMP/saida.log" 2>&1; then falhou "$2: deveria recusar"
  elif grep -q recusado "$TMP/saida.log"; then ok "$2: $(grep -o 'recusado.*' "$TMP/saida.log" | head -1)"
  else falhou "$2: falhou por outro motivo"; tail -5 "$TMP/saida.log" >&2; fi
}
docker exec "$DB" true 2>/dev/null || nao_medi "a pilha $PROJETO não está de pé"
./scripts/gerar-pacote-entrada-documento.py --conferir || nao_medi "os .sql diferem do gerado"
retrato() {
  : > "$1.tmp"
  for c in desvio.sql ensaio-ordem-do-real.sql; do psql_local < "scripts/$c" >> "$1.tmp" || nao_medi "$c falhou"; done
  [ "$(wc -l < "$1.tmp")" -ge 4000 ] || nao_medi "retrato curto demais"
  LC_ALL=C sort "$1.tmp" | grep -v '^dados ' > "$1"
}
igual() { if diff "$1" "$2" > "$TMP/dif"; then ok "$3"; else falhou "$3"; head -20 "$TMP/dif" >&2; fi; }
funcoes() { psql_local < "$P/conferir.sql" | grep -E '^(1|2|3)\|'; }

mkdir -p "$PILHA/real/supabase/migrations" "$PILHA/supabase/migrations"
cp "$PILHA/supabase/config.toml" supabase/seed.sql supabase/cenarios.sql "$PILHA/real/supabase/" && cp -R supabase/templates "$PILHA/real/supabase/" || nao_medi "cópia"
JA=$(sed -n 's/^JA_NO_REAL = \[\(.*\)\]$/\1/p' scripts/gerar-pacote-entrada-documento.py | tr -d '",')
for f in $(git ls-tree --name-only origin/main supabase/migrations/); do git show "origin/main:$f" > "$PILHA/real/$f" || nao_medi "$f"; done
for v in $JA; do cp supabase/migrations/"$v"_*.sql "$PILHA/real/supabase/migrations/" || nao_medi "$v"; done
zerar_real() { supabase db reset --local --workdir "$PILHA/real" > "$TMP/reset.log" 2>&1 || nao_medi "reset como o real ($(tail -1 "$TMP/reset.log"))"; }

echo "▸ 1. develop do zero"
supabase db reset --local --workdir "$PILHA" > "$TMP/reset.log" 2>&1 || nao_medi "reset da develop"
[ "$(sql "select count(*) from supabase_migrations.schema_migrations")" = "$(git ls-tree --name-only origin/develop supabase/migrations/ | wc -l | tr -d ' ')" ] || nao_medi "a pilha não tem as migrações da develop"
retrato "$TMP/develop"
echo "▸ 2. banco como o real"
zerar_real; retrato "$TMP/real"; funcoes
echo "▸ 3. aplicar, recusar e voltar"
recusa "$P/voltar.sql" "voltar o que não entrou"
entra "$P/aplicar.sql" "aplicou"; funcoes
[ "$(sql "select privado.resolver_login_por_documento('52998224725', repeat('a', 64)) ->> 'status'")" = 503 ] && ok "sem a chave, a entrada por documento responde 503" || falhou "sem a chave deveria ser 503"
recusa "$P/aplicar.sql" "aplicar de novo"
entra "$P/voltar.sql" "voltou"; retrato "$TMP/voltou"; igual "$TMP/real" "$TMP/voltou" "catálogo igual ao de antes"
entra "$P/aplicar.sql" "aplicou outra vez"
echo "▸ 4. só com o que o real tem, sem o resto da develop"
if supabase db lint --local --workdir "$PILHA/real" --level warning --schema public,privado > "$TMP/lint.log" 2>&1 \
   && grep -q 'No schema errors found' "$TMP/lint.log"; then ok "nenhuma função aponta para o que não existe"
else falhou "lint do pacote sobre o real"; head -30 "$TMP/lint.log" >&2; fi
mkdir -p "$PILHA/real/supabase/tests"
for t in 932_cnpj_alfanumerico 933_documento_conta 934_login_por_documento 979_documento_limite_e_retirada; do
  cp "supabase/tests/$t.sql" "$PILHA/real/supabase/tests/" || nao_medi "$t"
done
supabase test db --local --workdir "$PILHA/real" > "$TMP/pgtap-real.log" 2>&1
if grep -q '^Result: PASS' "$TMP/pgtap-real.log"; then ok "testes do documento: $(grep -oE 'Tests=[0-9]+' "$TMP/pgtap-real.log")"
else falhou "testes do documento sobre o real"; grep -E '^#|ERROR' "$TMP/pgtap-real.log" | head -20 >&2; fi
echo "▸ 5. a chave: liga, desliga sem perder o índice e liga de novo"
sql "select vault.create_secret('chave-inventada-do-ensaio', 'documento_pepper')" > /dev/null
[ "$(sql "select privado.reindexar_documentos_estabelecimento()")" = t ] && ok "índice das casas refeito" || falhou "reindexar"
situacao() { sql "select privado.resolver_login_por_documento('52998224725', repeat('$1', 64)) ->> 'status'"; }
[ "$(situacao b)" = 200 ] && ok "com a chave: responde" || falhou "com a chave"
entra "$P/desligar.sql" "desligar.sql"; [ "$(situacao c)" = 503 ] && ok "desligada: 503" || falhou "desligar"
entra "$P/religar.sql" "religar.sql"; [ "$(situacao d)" = 200 ] && ok "religada: responde" || falhou "religar"
echo "▸ 6. o pacote e o que falta da develop, em ordem: igual à develop do zero"
zerar_real
entra "$P/aplicar.sql" "aplicou"
faltam=0
for f in supabase/migrations/*.sql; do
  v=$(basename "$f" | cut -d_ -f1)
  [ "$(sql "select count(*) from supabase_migrations.schema_migrations where version = '$v'")" = 0 ] || continue
  # O texto vai para o histórico, como a ferramenta grava: o teste 943 o lê.
  { echo "begin;"; cat "$f"; echo; echo "insert into supabase_migrations.schema_migrations (version, name, statements) values ('$v', 'ensaio', array[convert_from(decode('$(base64 < "$f" | tr -d '\n')', 'base64'), 'UTF8')]); commit;"; } > "$TMP/uma.sql"
  psql_local < "$TMP/uma.sql" > "$TMP/saida.log" 2>&1 || { falhou "$f"; tail -5 "$TMP/saida.log" >&2; }
  faltam=$((faltam + 1))
done
ok "$faltam migrações por cima"
# A ordem das colunas de `vaga` já é outra no real, com ou sem este pacote: ele recebeu a 20261224246000 antes da 20261224100000.
sem_ordem_da_vaga() { grep -v '^posicao public\.vaga\.' "$1" > "$1.comparar"; echo "$1.comparar"; }
retrato "$TMP/final"; igual "$(sem_ordem_da_vaga "$TMP/develop")" "$(sem_ordem_da_vaga "$TMP/final")" "catálogo igual ao da develop do zero, fora a ordem das colunas de vaga"
recusa "$P/voltar.sql" "voltar depois do apagamento da casa com CPF"
echo "▸ 7. testes do banco nesse estado"
rm -rf "$PILHA/supabase/tests"; cp -R supabase/tests "$PILHA/supabase/tests"
supabase test db --local --workdir "$PILHA" > "$TMP/pgtap.log" 2>&1
grep -E '^(Files=|Result:)' "$TMP/pgtap.log"
if grep -q '^Result: PASS' "$TMP/pgtap.log"; then ok "todos"
else falhou "testes do banco (veja $TMP/pgtap.log)"; grep -E '^# Failed' "$TMP/pgtap.log" | head -20 >&2; fi
[ "$ruim" = 0 ] && echo "TUDO CERTO" || echo "HÁ FALHA; relatórios em $TMP"
exit "$ruim"
