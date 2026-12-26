#!/usr/bin/env bash
# Ensaia o pacote de 23/12/2026 só no banco local (nunca conecta ao remoto). Supabase local já de pé.
# Prova: main + aplicar.sql = develop do zero; recusa a 2ª rodada; voltar.sql devolve a main; aplica de novo;
# casas CPF sem ninguém são marcadas, anonimizadas aos 15 dias e restauradas pela cópia; pgTAP da develop no banco
# aplicado. Saída 0: tudo certo. 1: alguma prova falhou. 2: não mediu.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
DB=supabase_db_frila-backend
P=supabase/operacao/pacote-20261223
TMP=$(mktemp -d) || exit 2
ruim=0
ok() { echo "  ✓ $1"; }
falhou() { echo "  ✗ $1" >&2; ruim=1; }
nao_medi() { echo "✗ não medi: $1" >&2; exit 2; }
psql_local() { docker exec -i -e PGPASSWORD=postgres "$DB" psql -U postgres -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
sql() { psql_local -c "$1" || nao_medi "consulta falhou: $1"; }
docker exec "$DB" true 2>/dev/null || nao_medi "o banco local não está de pé"
./scripts/gerar-pacote-20261223.py --conferir || nao_medi "os .sql diferem do gerado"

retrato() {  # retrato <destino>
  : > "$1.tmp"
  for c in desvio.sql ensaio-ordem-do-real.sql; do psql_local < "scripts/$c" >> "$1.tmp" || nao_medi "$c falhou"; done
  [ "$(wc -l < "$1.tmp")" -ge 4000 ] || nao_medi "retrato curto demais"
  LC_ALL=C sort "$1.tmp" > "$1"
  grep -v '^dados ' "$1" > "$1.catalogo"
}
igual() { if diff "$1" "$2" > "$3"; then ok "$4"; else falhou "$4 (ver $3)"; head -30 "$3" >&2; fi; }

mkdir -p "$TMP/real/supabase/migrations"
cp supabase/config.toml supabase/seed.sql supabase/cenarios.sql "$TMP/real/supabase/" && cp -R supabase/templates "$TMP/real/supabase/" || nao_medi "cópia"
for f in $(git ls-tree --name-only origin/main supabase/migrations/); do git show "origin/main:$f" > "$TMP/real/$f" || nao_medi "$f"; done

echo "▸ 1. develop do zero (referência)"
supabase db reset --local >"$TMP/reset-develop.log" 2>&1 || nao_medi "reset develop"
retrato "$TMP/develop.txt"
echo "▸ 2. banco como o real"
supabase db reset --local --workdir "$TMP/real" >"$TMP/reset-real.log" 2>&1 || nao_medi "reset real"
retrato "$TMP/real.txt"
echo "▸ 2b. só a semente: aplicar e voltar comparando também os dados"
psql_local < "$P/aplicar.sql" >/dev/null && ok "aplicou na semente" || nao_medi "aplicar.sql falhou"
retrato "$TMP/semente-aplicado.txt"
diff "$TMP/develop.txt" "$TMP/semente-aplicado.txt" > "$TMP/semente.diff"
echo "  diferenças de DADOS contra a develop do zero (ler):"; grep '^[<>] dados ' "$TMP/semente.diff" | sed 's/ md5=.*//' | sort -k4 | head -30
psql_local < "$P/voltar.sql" >/dev/null && ok "voltou na semente" || falhou "voltar.sql falhou"
retrato "$TMP/semente-voltado.txt"
echo "  diferenças de DADOS depois de voltar (ler):"; diff "$TMP/real.txt" "$TMP/semente-voltado.txt" | grep '^[<>] dados ' | sed 's/ md5=.*//' | head -20
psql_local < "$P/ensaio-casas.sql" >/dev/null || nao_medi "casas de teste"
echo "▸ 3. conferir, copiar, aplicar"
psql_local < "$P/conferir.sql" | tee "$TMP/conferir-antes.txt"
psql_local < "$P/copia.sql" || nao_medi "copia.sql"
psql_local < "$P/aplicar.sql" >/dev/null && ok "aplicou" || nao_medi "aplicar.sql falhou"
if psql_local < "$P/aplicar.sql" >"$TMP/2a.log" 2>&1; then falhou "a 2ª rodada deveria recusar"; else ok "2ª rodada recusada"; fi
psql_local < "$P/conferir.sql" | tee "$TMP/conferir-depois.txt"
sql "drop schema copia_pacote_20261223 cascade" >/dev/null  # fora do retrato; recriada no passo 5
retrato "$TMP/aplicado.txt"
igual "$TMP/develop.txt.catalogo" "$TMP/aplicado.txt.catalogo" "$TMP/aplicado.diff" "catálogo aplicado = develop do zero"
echo "▸ 4. voltar e aplicar de novo"
psql_local < "$P/voltar.sql" >/dev/null && ok "voltou" || falhou "voltar.sql falhou"
retrato "$TMP/voltado.txt"
igual "$TMP/real.txt.catalogo" "$TMP/voltado.txt.catalogo" "$TMP/voltado.diff" "catálogo voltado = main"
psql_local < "$P/copia.sql" >/dev/null || nao_medi "copia.sql de novo"
psql_local < "$P/aplicar.sql" >/dev/null && ok "aplicou de novo" || falhou "não aplicou de novo"
echo "▸ 5. 15 dias depois: anonimiza e restaura"
sql "select set_config('frila.agora', (now() + interval '16 days')::text, false); select privado.limpar_contas_anonimizadas(15)" >/dev/null
[ "$(sql "select count(*) from public.estabelecimento where anonimizado_em is not null")" = 5 ] && ok "5 anonimizadas" || falhou "não anonimizou as 5"
psql_local < "$P/restaurar-casas.sql" >/dev/null && ok "restaurou" || falhou "restaurar-casas.sql falhou"
[ "$(sql "select count(*) from public.estabelecimento e join copia_pacote_20261223.estabelecimento c using (id) where (e.nome, e.documento, e.endereco) is not distinct from (c.nome, c.documento, c.endereco) and e.sem_membros_em is null")" = 5 ] && ok "5 iguais à cópia" || falhou "restauração incompleta"
echo "▸ 5b. a 20261220180000 sozinha, e o pacote das 18 por cima dela"
E1=supabase/operacao/pacote-20261220180000
supabase db reset --local --workdir "$TMP/real" >"$TMP/reset-real2.log" 2>&1 || nao_medi "reset real"
psql_local < "$P/ensaio-casas.sql" >/dev/null || nao_medi "casas de teste"
psql_local < "$E1/conferir.sql"
psql_local < "$E1/aplicar.sql" >/dev/null && ok "sozinha aplicou" || falhou "sozinha não aplicou"
if psql_local < "$E1/aplicar.sql" >"$TMP/2b.log" 2>&1; then falhou "a 2ª rodada da sozinha deveria recusar"; else ok "2ª rodada da sozinha recusada"; fi
psql_local < "$E1/conferir.sql"
# O conferir das 18 tem de reconhecer a sozinha como estado esperado, antes de aplicar e depois de voltar.
sem_diferenca() {
  local s; s=$(psql_local < "$P/conferir.sql") || nao_medi "conferir das 18"
  echo "$s" | grep '^2|funcoes'
  echo "$s" | grep -q ' 0 DIFERENTES' && ok "$1" || falhou "$1"
}
sem_diferenca "conferir das 18 sobre a sozinha: 0 diferentes"
retrato "$TMP/sozinha.txt"
psql_local < "$E1/voltar.sql" >/dev/null && ok "sozinha voltou" || falhou "voltar da sozinha falhou"
retrato "$TMP/sozinha-voltada.txt"
igual "$TMP/real.txt.catalogo" "$TMP/sozinha-voltada.txt.catalogo" "$TMP/sozinha.diff" "catálogo voltado da sozinha = main"
psql_local < "$E1/aplicar.sql" >/dev/null || nao_medi "sozinha de novo"
psql_local < "$P/copia.sql" >/dev/null || nao_medi "copia.sql"
psql_local < "$P/aplicar.sql" >/dev/null && ok "as 18 aplicaram por cima da sozinha" || falhou "as 18 recusaram a sozinha"
sql "drop schema copia_pacote_20261223 cascade" >/dev/null
retrato "$TMP/aplicado2.txt"
igual "$TMP/develop.txt.catalogo" "$TMP/aplicado2.txt.catalogo" "$TMP/aplicado2.diff" "catálogo (sozinha + 18) = develop do zero"
psql_local < "$P/voltar.sql" >/dev/null && ok "18 voltaram" || falhou "voltar.sql falhou"
sem_diferenca "conferir das 18 depois de voltar com a sozinha: 0 diferentes"
retrato "$TMP/voltado2.txt"
igual "$TMP/sozinha.txt.catalogo" "$TMP/voltado2.txt.catalogo" "$TMP/voltado2.diff" "voltar das 18 preserva a sozinha"
[ "$(sql "select count(*) from supabase_migrations.schema_migrations where version = '20261220180000'")" = 1 ] && ok "histórico da sozinha preservado" || falhou "perdeu o histórico da sozinha"
psql_local < "$P/copia.sql" >/dev/null || nao_medi "copia.sql"
psql_local < "$P/aplicar.sql" >/dev/null || nao_medi "as 18 de novo"
sql "drop schema copia_pacote_20261223 cascade" >/dev/null
echo "▸ 6. pgTAP da develop num banco da main com o pacote aplicado"
supabase db reset --local --workdir "$TMP/real" >"$TMP/reset-real3.log" 2>&1 || nao_medi "reset real"
psql_local < "$P/aplicar.sql" >/dev/null || nao_medi "aplicar.sql"
# Uma falha é esperada: o teste 3 do 943 lê no histórico o SQL que a CLI grava; o pacote grava um rótulo. A marcação
# é provada no passo 5 (as 5 casas anonimizadas).
supabase test db >"$TMP/pgtap.log" 2>&1
falhas=$(grep -c '^# Failed test' "$TMP/pgtap.log")
if grep -q '^Result: PASS' "$TMP/pgtap.log"; then ok "pgTAP"
elif [ "$falhas" = 1 ] && grep -q '^# Failed test 3: "3. a migração 20261223060000' "$TMP/pgtap.log"; then ok "pgTAP (só a falha esperada do 943)"
else falhou "pgTAP"; grep -E '^# Failed' "$TMP/pgtap.log" | head -30 >&2; fi
tail -4 "$TMP/pgtap.log"
echo "relatórios em $TMP"
exit $ruim
