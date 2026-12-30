#!/usr/bin/env bash
# Testa os matadores e o fallback da mutação (Mudança 2 da otimização de CI).
#
# Roda sem Postgres, com o supabase e o psql dublados.
#
# Casos cobertos (briefing trovão):
#   1. Mapa apontando para arquivo que não mata (cai na suíte inteira e ainda acerta).
#   2. Alvo fora do mapa (cai na suíte inteira e ainda acerta).
#   3. Arquivo do mapa que não existe (ignorado, cai na suíte inteira e acerta).
#   4. Candidato que falha sozinho na linha de base (descartado, cai na suíte inteira).
#   5. Alvo sem cobertura continua reprovando (exit 1).
#   6. Candidato que mata o alvo direto (não cai na suíte inteira).
#   7. Contraexemplo de Cauê: candidatos avaliados individualmente nos dois lados.
#   8. Modo completo avisa quando mapa de matadores está desatualizado.
#   9. Decisor com saída inesperada (!= 0 e != 10, ex: exit 1 de erro bash) emite aviso e roda por segurança.
#  10. Decisor com código 10 (pode pular) encerra a mutação sem executar suíte.
#
#   ./scripts/teste-mutacao-matadores.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
# O `docker` daqui é de mentira: o nome do contêiner só precisa estar dito.
export DB_CONTAINER=supabase_db_frila-backend

PORTAO="$PWD/scripts/mutacao.sh"
# A cópia leva a conferência do banco local; o `docker` de mentira responde pelo contexto e pela porta.
banco_de_mentira() {  # banco_de_mentira <dir>
  mkdir -p "$1/scripts" "$1/supabase"
  cp "$(dirname "$PORTAO")/lib-banco-local.sh" "$1/scripts/"
  cp "$(dirname "$PORTAO")/../supabase/config.toml" "$1/supabase/"
  mkdir -p "$1/bin"
  printf '%s\n' '#!/usr/bin/env bash' 'case "$1 ${2:-}" in' '  "context inspect") echo "unix:///docker-de-mentira.sock" ;;' \
    '  "port "*) echo "0.0.0.0:54322" ;;' 'esac' >"$1/bin/docker"
  chmod +x "$1/bin/docker"
}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

falhas=0
casos=0

executar_caso() {
  local nome="$1"
  local config_mapa="$2"         # Linha do mapa (ou vazio)
  local cria_arquivo_cand="$3"   # 1 cria supabase/tests/<cand>.sql, 0 não cria
  local cand_baseline_ok="$4"    # 1 se o candidato passa na linha de base individual
  local cand_mata_mutante="$5"   # 1 se o candidato falha quando mutado (mata o mutante)
  local suite_mata_mutante="$6"  # 1 se a suíte inteira falha quando mutada
  local codigo_esperado="$7"
  local texto_esperado="$8"
  local texto_proibido="${9:-}"
  local falha_simulada="${10:-}"
  local estado_esperado="${11:-0}"

  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests" "$dir/temporarios"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  if [ -n "$config_mapa" ]; then
    printf '%s\n' "$config_mapa" > "$dir/scripts/mutacao-matadores.tsv"
  fi

  if [ "$cria_arquivo_cand" -eq 1 ]; then
    touch "$dir/supabase/tests/cand_teste.sql"
  fi

  # Cria o estado do teste para o dublê de supabase
  cat > "$dir/estado.env" <<EOF
MUTANTE_DERRUBADO=0
CAND_BASELINE_OK=$cand_baseline_ok
CAND_MATA_MUTANTE=$cand_mata_mutante
SUITE_MATA_MUTANTE=$suite_mata_mutante
EOF

  # Dublê do psql: devolve alvo_teste e os alvos estruturais declarados
  cat > "$dir/bin/psql" <<'EOF'
#!/usr/bin/env bash
args="$*"
if [[ "$args" == *"contype in ('c','x')"* ]]; then
  echo "restrição|alvo_teste|alter table t drop constraint c|alter table t add constraint c check (true)"
  if [ "$FALHA_SIMULADA" = catalogo ]; then
    echo "conexão perdida após saída parcial" >&2
    exit 42
  fi
  echo "restrição|usuario_id_perfil|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|avaliacao_turno_id_autor_id_key|alter table t drop constraint c|alter table t add constraint c check (true)"
  exit 0
fi
if [[ "$args" == *"select "* ]]; then
  exit 0
fi
# DDLs drop e restore
exit 0
EOF
  chmod +x "$dir/bin/psql"

  # Dublê do supabase:
  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
set -e
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
source "$DIR_ESTADO/estado.env"

if [ "$MUTANTE_DERRUBADO" -eq 1 ]; then
  case "$FALHA_SIMULADA" in
    processo|parcial|conexao|timeout|term)
      # A primeira falha chegou, mas o relatório pode estar incompleto.
      echo "/app/supabase/tests/999_suite_inteira.sql .. Dubious, test returned 3"
      case "$FALHA_SIMULADA" in
        processo) echo 'Result: FAIL'; exit 42 ;;
        parcial) exit 1 ;;
        conexao) echo 'psql: error: connection refused' >&2; echo 'Result: FAIL'; exit 1 ;;
        timeout) trap '' TERM; exec sleep 30 ;;
        term) kill -TERM "$PORTAO_TESTE_PID"; exec sleep 30 ;;
      esac
      ;;
  esac
fi

# Chamada com argumento de arquivo(s): candidato
if [ $# -gt 2 ] && [ "$1" = "test" ] && [ "$2" = "db" ] && [ -n "${3:-}" ]; then
  if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
    # Linha de base individual do candidato
    if [ "$CAND_BASELINE_OK" -eq 1 ]; then
      echo "supabase/tests/cand_teste.sql .. ok"
      exit 0
    else
      echo "/app/supabase/tests/cand_teste.sql .. Dubious"
      echo "Failed 1/1 subtests"
      echo "Result: FAIL"
      exit 1
    fi
  else
    # Candidato rodando contra o mutante
    if [ "$CAND_MATA_MUTANTE" -eq 1 ]; then
      echo "/app/supabase/tests/cand_teste.sql .. Dubious, test returned 3"
      echo "Failed 1/1 subtests"
      echo "Result: FAIL"
      exit 1
    else
      echo "/app/supabase/tests/cand_teste.sql .. ok"
      echo "All tests successful."
      exit 0
    fi
  fi
fi

# Chamada sem arquivos: linha de base inicial ou suíte inteira
if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
  # Linha de base inicial do portão: sempre verde neste suite
  echo "All tests successful."
  exit 0
else
  # Suíte inteira rodando contra o mutante
  if [ "$SUITE_MATA_MUTANTE" -eq 1 ]; then
    echo "/app/supabase/tests/999_suite_inteira.sql .. Dubious, test returned 3"
    echo "Failed 1/1 subtests"
    echo "Result: FAIL"
    exit 1
  else
    echo "All tests successful."
    exit 0
  fi
fi
EOF
  chmod +x "$dir/bin/supabase"

  # Dublê de docker para interceptar queda do mutante e atualizar estado
  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
args="$*"
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$args" == *"-q -c "* && "$args" == *"drop constraint"* ]]; then
  if [ "$FALHA_SIMULADA" = recusa_sql ]; then
    echo 'ERROR:  restrição com dependência' >&2
    exit 1
  fi
  sed -i '' 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env"
  if [ "$FALHA_SIMULADA" = drop_sem_resposta ]; then
    echo 'Docker perdeu a resposta após o DROP' >&2
    exit 42
  fi
elif [[ "$args" == *"-q -c "* && "$args" == *"add constraint"* ]]; then
  if [ "$FALHA_SIMULADA" = restauracao ]; then
    echo 'não foi possível restaurar o objeto' >&2
    exit 43
  fi
  if [ "$FALHA_SIMULADA" = term_restauracao ]; then
    kill -TERM "$PORTAO_TESTE_PID"
    sleep 0.2
  fi
  sed -i '' 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env"
fi
exec psql "$@"
EOF
  chmod +x "$dir/bin/docker"

  local saida
  local codigo=0
  local limite_suite=10
  [ "$falha_simulada" != timeout ] || limite_suite=1
  saida=$(
    cd "$dir"
    FALHA_SIMULADA="$falha_simulada" TMPDIR="$dir/temporarios" MUTACAO_TIMEOUT_SUITE="$limite_suite" \
      PATH="$dir/bin:$PATH" bash -c 'export PORTAO_TESTE_PID=$$; exec ./scripts/mutacao.sh --forcar alvo_teste' 2>&1
  ) || codigo=$?

  local contem=1
  if [ -n "$texto_esperado" ] && ! grep -qF "$texto_esperado" <<< "$saida"; then
    contem=0
  fi

  local proibido_ok=1
  if [ -n "$texto_proibido" ] && grep -qF "$texto_proibido" <<< "$saida"; then
    proibido_ok=0
  fi

  if [ "$codigo" -eq "$codigo_esperado" ] && [ "$contem" -eq 1 ] && [ "$proibido_ok" -eq 1 ] &&
     grep -qx "MUTANTE_DERRUBADO=$estado_esperado" "$dir/estado.env" &&
     [ -z "$(ls -A "$dir/temporarios")" ]; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado exit $codigo_esperado contendo '$texto_esperado', veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}

echo "▸ Matadores da mutação: candidatos e fallback para a suíte inteira"

# 1. Candidato que não mata: cai na suíte inteira e acerta
executar_caso \
  "candidato não mata o mutante -> cai na suíte inteira e acerta" \
  "restrição	alvo_teste	cand_teste" \
  1 1 0 1 \
  0 "morreu ✓  (999_suite_inteira)"

# 2. Alvo fora do mapa: cai na suíte inteira e acerta
executar_caso \
  "alvo fora do mapa -> cai na suíte inteira e acerta" \
  "" \
  0 1 0 1 \
  0 "morreu ✓  (999_suite_inteira)"

# 3. Arquivo do mapa que não existe: cai na suíte inteira e acerta
executar_caso \
  "arquivo do candidato não existe no disco -> cai na suíte inteira e acerta" \
  "restrição	alvo_teste	cand_teste" \
  0 1 0 1 \
  0 "morreu ✓  (999_suite_inteira)"

# 4. Candidato que já falha na linha de base individual: descartado
executar_caso \
  "candidato falha sozinho na linha de base -> é descartado e cai na suíte inteira" \
  "restrição	alvo_teste	cand_teste" \
  1 0 1 1 \
  0 "morreu ✓  (999_suite_inteira)"

# 5. Alvo sem cobertura continua reprovando (exit 1)
executar_caso \
  "alvo sem cobertura -> sobrevive e reprova o portão (exit 1)" \
  "restrição	alvo_teste	cand_teste" \
  1 1 0 0 \
  1 "SOBREVIVEU — nenhum teste reclamou"

# 6. Candidato que mata o mutante: morre direto sem cair na suíte inteira
executar_caso \
  "candidato mata direto -> morreu sem cair na suíte inteira" \
  "restrição	alvo_teste	cand_teste" \
  1 1 1 0 \
  0 "morreu ✓  (cand_teste)" \
  "Alvos que caíram na suíte inteira"

echo "▸ Falhas de execução em etapas da mutação"

executar_caso "processo falho mesmo com relatório: devolve o alvo" "" 0 1 0 1 \
  42 "etapa=suíte completa alvo=alvo_teste status=falha código=42" "morreu ✓" processo
executar_caso "processo falho no candidato: inclui o arquivo e devolve o alvo" \
  "restrição	alvo_teste	cand_teste" 1 1 0 1 \
  42 "etapa=candidato alvo=alvo_teste (supabase/tests/cand_teste.sql) status=falha código=42" "morreu ✓" processo
executar_caso "saída pgTAP parcial com exit 1: devolve o alvo" "" 0 1 0 1 \
  1 "etapa=suíte completa alvo=alvo_teste status=falha código=1" "morreu ✓" parcial
executar_caso "conexão perdida mesmo com relatório: devolve o alvo" "" 0 1 0 1 \
  1 "etapa=suíte completa alvo=alvo_teste status=falha código=1" "morreu ✓" conexao
executar_caso "processo que ignora TERM: expira e devolve o alvo" "" 0 1 0 1 \
  137 "etapa=suíte completa alvo=alvo_teste status=timeout código=137 limite=1s" "morreu ✓" timeout
executar_caso "TERM no portão durante a suíte: devolve o alvo" "" 0 1 0 1 \
  143 "etapa=suíte completa alvo=alvo_teste status=interrompida código=143" "morreu ✓" term
executar_caso "TERM durante a restauração: deixa a devolução concluir" "" 0 1 0 1 \
  143 "etapa=restauração alvo=alvo_teste status=interrompida código=143" "morreu ✓" term_restauracao
executar_caso "catálogo falho mesmo com alvo parcial: aborta" "" 0 1 0 1 \
  42 "etapa=catálogo (restrições) status=falha código=42" "Alvos montados" catalogo
executar_caso "recusa SQL do DROP: permanece não medido" "" 0 1 0 1 \
  1 "não medidas: 1" "morreu ✓" recusa_sql
executar_caso "resposta perdida após o DROP: tenta devolver o alvo" "" 0 1 0 1 \
  42 "etapa=mutação alvo=alvo_teste status=falha código=42" "morreu ✓" drop_sem_resposta
executar_caso "restauração falha: não pontua e mantém código" "" 0 1 0 1 \
  43 "etapa=restauração alvo=alvo_teste status=falha código=43" "morreu ✓" restauracao 1

# 7. Contraexemplo do Cauê: candidatos avaliados individualmente nos dois lados
testar_contraexemplo_caue() {
  local nome="contraexemplo do Cauê: 2 candidatos verdes sozinhos que falhariam juntos são avaliados individualmente (exit 1 SOBREVIVEU)"
  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  printf 'restrição\talvo_teste\tcand_a cand_b\n' > "$dir/scripts/mutacao-matadores.tsv"
  touch "$dir/supabase/tests/cand_a.sql" "$dir/supabase/tests/cand_b.sql"

  cat > "$dir/estado.env" <<EOF
MUTANTE_DERRUBADO=0
EOF

  cat > "$dir/bin/psql" <<'EOF'
#!/usr/bin/env bash
args="$*"
if [[ "$args" == *"contype in ('c','x')"* ]]; then
  echo "restrição|alvo_teste|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|usuario_id_perfil|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|avaliacao_turno_id_autor_id_key|alter table t drop constraint c|alter table t add constraint c check (true)"
  exit 0
fi
exit 0
EOF
  chmod +x "$dir/bin/psql"

  # Dublê de supabase: se receber múltiplos arquivos juntos (comportamento antigo com bug), falha.
  # Sozinho, cada candidato passa (não mata o mutante).
  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
set -e
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$DIR_ESTADO/estado.env"

if [ $# -gt 2 ] && [ "$1" = "test" ] && [ "$2" = "db" ] && [ -n "${3:-}" ]; then
  if [ $# -gt 3 ]; then
    # Se múltiplos arquivos forem passados juntos (regressão), simula o contraexemplo:
    # a execução conjunta acusa falha atribuída a cand_a (o que faria o alvo parecer morto)
    echo "supabase/tests/cand_a.sql .. Dubious"
    echo "Failed 1/1 subtests"
    echo "Result: FAIL"
    exit 1
  fi
  echo "$3 .. ok"
  exit 0
fi

if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
  echo "All tests successful."
  exit 0
else
  # Suíte inteira também não mata o mutante neste teste
  echo "All tests successful."
  exit 0
fi
EOF
  chmod +x "$dir/bin/supabase"

  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
args="$*"
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$args" == *"-q -c "* && "$args" == *"drop constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env"
elif [[ "$args" == *"-q -c "* && "$args" == *"add constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env"
fi
exec psql "$@"
EOF
  chmod +x "$dir/bin/docker"

  local saida
  local codigo=0
  saida=$(
    cd "$dir"
    PATH="$dir/bin:$PATH" ./scripts/mutacao.sh --forcar alvo_teste 2>&1
  ) || codigo=$?

  if [ "$codigo" -eq 1 ] && printf '%s\n' "$saida" | grep -qF "SOBREVIVEU — nenhum teste reclamou" && ! printf '%s\n' "$saida" | grep -qF "morreu ✓  (cand_a)"; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado exit 1 contendo 'SOBREVIVEU', veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}
testar_contraexemplo_caue

# 8. Modo completo avisa quando mapa de matadores está desatualizado
testar_aviso_mapa_desatualizado_completo() {
  local nome="modo completo avisa quando mapa de matadores está desatualizado"
  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  printf 'restrição\talvo_teste\tcand_antigo\n' > "$dir/scripts/mutacao-matadores.tsv"
  touch "$dir/supabase/tests/cand_antigo.sql"

  cat > "$dir/estado.env" <<EOF
MUTANTE_DERRUBADO=0
EOF

  cat > "$dir/bin/psql" <<'EOF'
#!/usr/bin/env bash
args="$*"
if [[ "$args" == *"contype in ('c','x')"* ]]; then
  echo "restrição|alvo_teste|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|usuario_id_perfil|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|avaliacao_turno_id_autor_id_key|alter table t drop constraint c|alter table t add constraint c check (true)"
  exit 0
fi
exit 0
EOF
  chmod +x "$dir/bin/psql"

  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
set -e
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$DIR_ESTADO/estado.env"

if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
  echo "All tests successful."
  exit 0
else
  echo "/app/supabase/tests/999_novo_matador.sql .. Dubious, test returned 3"
  echo "Failed 1/1 subtests"
  echo "Result: FAIL"
  exit 1
fi
EOF
  chmod +x "$dir/bin/supabase"

  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
args="$*"
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$args" == *"-q -c "* && "$args" == *"drop constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env"
elif [[ "$args" == *"-q -c "* && "$args" == *"add constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env"
fi
exec psql "$@"
EOF
  chmod +x "$dir/bin/docker"

  local saida
  local codigo=0
  saida=$(
    cd "$dir"
    PATH="$dir/bin:$PATH" ./scripts/mutacao.sh --completo --forcar alvo_teste 2>&1
  ) || codigo=$?

  if [ "$codigo" -eq 0 ] && printf '%s\n' "$saida" | grep -qF "AVISO: O mapa de matadores" && printf '%s\n' "$saida" | grep -qF "gravado (cand_antigo), mas morreu por (999_novo_matador)"; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado aviso de mapa desatualizado, veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}
testar_aviso_mapa_desatualizado_completo

# 9. Decisor com saída inesperada (!= 0 e != 10, inclusive exit 1 de erro do bash) emite aviso e roda por segurança
testar_decisor_codigo_erro_roda_mutacao() {
  local nome="decisor com saída inesperada (exit 1 de erro do bash) emite aviso e roda mutação por segurança"
  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  cat > "$dir/scripts/deve-rodar-mutacao.sh" <<'EOF'
#!/usr/bin/env bash
echo "erro simulado no decisor (ex: set -u)" >&2
exit 1
EOF
  chmod +x "$dir/scripts/deve-rodar-mutacao.sh"

  cat > "$dir/estado.env" <<EOF
MUTANTE_DERRUBADO=0
EOF

  cat > "$dir/bin/psql" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$dir/bin/psql"

  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
set -e
echo "All tests successful."
exit 0
EOF
  chmod +x "$dir/bin/supabase"

  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
exec psql "$@"
EOF
  chmod +x "$dir/bin/docker"

  local saida
  local codigo=0
  saida=$(
    cd "$dir"
    PATH="$dir/bin:$PATH" ./scripts/mutacao.sh 2>&1
  ) || codigo=$?

  if printf '%s\n' "$saida" | grep -qF "Aviso: decisor de mutação retornou código inesperado (1). Rodando mutação por segurança."; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado aviso de código inesperado, veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}
testar_decisor_codigo_erro_roda_mutacao

# 10. Decisor com saída 10 (pode pular) encerra a mutação imediatamente sem rodar
testar_decisor_codigo_10_pula_mutacao() {
  local nome="decisor com código 10 (pode pular) encerra a mutação sem executar suíte"
  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  cat > "$dir/scripts/deve-rodar-mutacao.sh" <<'EOF'
#!/usr/bin/env bash
echo "Mutação pulada: PR não altera arquivos relevantes para o banco ou para a mutação."
exit 10
EOF
  chmod +x "$dir/scripts/deve-rodar-mutacao.sh"

  # Se tentar chamar supabase ou docker/psql, falha alto
  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
echo "ERRO: supabase não deveria ser chamado quando o decisor pula!" >&2
exit 99
EOF
  chmod +x "$dir/bin/supabase"

  local saida
  local codigo=0
  saida=$(
    cd "$dir"
    PATH="$dir/bin:$PATH" ./scripts/mutacao.sh 2>&1
  ) || codigo=$?

  if [ "$codigo" -eq 0 ] && ! printf '%s\n' "$saida" | grep -qF "ERRO: supabase não deveria ser chamado" && ! printf '%s\n' "$saida" | grep -qF "Aviso: decisor"; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado exit 0 sem chamar supabase nem aviso, veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}
testar_decisor_codigo_10_pula_mutacao

# 11-21. Alvo novo do PR fora do mapa de matadores (B-132)
executar_caso_pr() {
  local nome="$1"
  local evento="$2"              # ex.: pull_request | push
  local com_merge="$3"           # 1 cria merge commit (HEAD^2), 0 commit linear
  local config_mapa="$4"         # Linha do mapa (ou vazio)
  local suite_mata="$5"          # 1 se a suíte inteira mata o mutante, 0 sobrevive
  local extra_flags="$6"         # ex.: "--completo" ou ""
  local filtro_alvo="$7"         # ex.: alvo_teste
  local linhas_psql="$8"         # linhas extras retornadas por psql
  local setup_base="$9"          # comandos git/arquivo no commit base (em $dir)
  local setup_pr="${10}"         # comandos git/arquivo no commit do PR (em $dir)
  local codigo_esperado="${11}"
  local texto_esperado="${12}"
  local texto_esperado_2="${13:-}"
  local texto_proibido="${14:-}"
  local texto_proibido_2="${15:-}"

  casos=$((casos + 1))
  local dir="$TMP/caso$casos"
  mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests" "$dir/supabase/migrations"
  cp "$PORTAO" "$dir/scripts/mutacao.sh"
  banco_de_mentira "$dir"

  if [ -n "$config_mapa" ]; then
    printf '%s\n' "$config_mapa" > "$dir/scripts/mutacao-matadores.tsv"
  fi

  touch "$dir/supabase/tests/cand_teste.sql"
  printf 'MUTANTE_DERRUBADO=0\nCAND_BASELINE_OK=1\nCAND_MATA_MUTANTE=1\nSUITE_MATA_MUTANTE=%s\n' "$suite_mata" > "$dir/estado.env"

  cat > "$dir/bin/psql" <<EOF
#!/usr/bin/env bash
args="\$*"
if [[ "\$args" == *"contype in ('c','x')"* ]]; then
  printf '%s\n' "$linhas_psql" | grep '^restrição|' || true
  echo "restrição|usuario_id_perfil|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|avaliacao_turno_id_autor_id_key|alter table t drop constraint c|alter table t add constraint c check (true)"
  exit 0
fi
if [[ "\$args" == *"contype in ('u'::char)"* ]]; then
  printf '%s\n' "$linhas_psql" | grep '^unicidade|' || true
  exit 0
fi
exit 0
EOF
  chmod +x "$dir/bin/psql"

  cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
set -e
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$DIR_ESTADO/estado.env"

if [ $# -gt 2 ] && [ "$1" = "test" ] && [ "$2" = "db" ] && [ -n "${3:-}" ]; then
  if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
    echo "supabase/tests/cand_teste.sql .. ok"
    exit 0
  fi
  echo "/app/supabase/tests/cand_teste.sql .. Dubious, test returned 3"
  echo "Failed 1/1 subtests"
  echo "Result: FAIL"
  exit 1
fi

if [ "$MUTANTE_DERRUBADO" -eq 0 ]; then
  echo "All tests successful."
  exit 0
fi
if [ "$SUITE_MATA_MUTANTE" -eq 1 ]; then
  echo "/app/supabase/tests/999_suite_inteira.sql .. Dubious, test returned 3"
  echo "Failed 1/1 subtests"
  echo "Result: FAIL"
  exit 1
fi
echo "All tests successful."
exit 0
EOF
  chmod +x "$dir/bin/supabase"

  cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
args="$*"
DIR_ESTADO="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$args" == *"-q -c "* && "$args" == *"drop constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=0/MUTANTE_DERRUBADO=1/' "$DIR_ESTADO/estado.env"
elif [[ "$args" == *"-q -c "* && "$args" == *"add constraint"* ]]; then
  sed -i '' 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env" 2>/dev/null || \
  sed -i 's/MUTANTE_DERRUBADO=1/MUTANTE_DERRUBADO=0/' "$DIR_ESTADO/estado.env"
fi
exec psql "$@"
EOF
  chmod +x "$dir/bin/docker"

  (
    cd "$dir" || exit 1
    git init --quiet -b develop
    echo "-- init" > supabase/migrations/001_init.sql
    eval "$setup_base"
    git add -A
    git -c user.name=teste -c user.email=teste@frila.test commit --quiet -m "base"
    if [ "$com_merge" -eq 1 ]; then
      git checkout --quiet -b pr
      eval "$setup_pr"
      git add -A
      git -c user.name=teste -c user.email=teste@frila.test commit --quiet -m "pr"
      git checkout --quiet develop
      git -c user.name=teste -c user.email=teste@frila.test merge --quiet --no-ff pr -m "Merge pr"
    else
      eval "$setup_pr"
      git add -A
      git -c user.name=teste -c user.email=teste@frila.test commit --quiet -m "commit linear"
    fi
  )

  local saida
  local codigo=0
  local -a cmd=(./scripts/mutacao.sh --forcar)
  [ -n "$extra_flags" ] && cmd+=("$extra_flags")
  [ -n "$filtro_alvo" ] && cmd+=("$filtro_alvo")
  saida=$(
    cd "$dir"
    GITHUB_EVENT_NAME="$evento" PATH="$dir/bin:$PATH" "${cmd[@]}" 2>&1
  ) || codigo=$?

  local ok=1
  if [ "$codigo" -ne "$codigo_esperado" ]; then
    ok=0
  fi
  if [ -n "$texto_esperado" ] && ! printf '%s\n' "$saida" | grep -qF "$texto_esperado"; then
    ok=0
  fi
  if [ -n "$texto_esperado_2" ] && ! printf '%s\n' "$saida" | grep -qF "$texto_esperado_2"; then
    ok=0
  fi
  if [ -n "$texto_proibido" ] && printf '%s\n' "$saida" | grep -qF "$texto_proibido"; then
    ok=0
  fi
  if [ -n "$texto_proibido_2" ] && printf '%s\n' "$saida" | grep -qF "$texto_proibido_2"; then
    ok=0
  fi

  if [ "$ok" -eq 1 ]; then
    echo "  ✓ $nome"
  else
    echo "  ✗ $nome — esperado exit $codigo_esperado (com '$texto_esperado' '${texto_esperado_2}', sem '$texto_proibido'), veio exit $codigo:"
    printf '%s\n' "$saida" | sed 's/^/      /'
    falhas=$((falhas + 1))
  fi
}

echo
echo "▸ Alvo novo do PR fora do mapa de matadores"

# 11. Nome literal na migração: avisa com ::warning e linha exata pronta para colar
executar_caso_pr \
  "alvo novo com nome literal na migração -> emite ::warning e linha exata" \
  "pull_request" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_novo.sql" \
  0 "::warning file=scripts/mutacao-matadores.tsv::" \
  "$(printf 'restrição\talvo_teste\t999_suite_inteira')"

# 12. Nome gerado pelo Postgres (tabela criada/alterada na migração): avisa com ::warning e linha exata
executar_caso_pr \
  "alvo novo com nome gerado e tabela criada na migração -> emite ::warning e linha exata" \
  "pull_request" 1 "" 1 "" "tabela_nova_valor_check" \
  "restrição|tabela_nova_valor_check|alter table tabela_nova drop constraint tabela_nova_valor_check|alter table tabela_nova add constraint tabela_nova_valor_check check (true)" \
  ":" \
  "printf 'create table public.tabela_nova (id int, valor int check (valor > 0));\n' > supabase/migrations/002_tabela.sql" \
  0 "::warning file=scripts/mutacao-matadores.tsv::" \
  "$(printf 'restrição\ttabela_nova_valor_check\t999_suite_inteira')"

# 13. Nome gerado para unicidade com tabela alterada na migração: avisa com ::warning e linha exata
executar_caso_pr \
  "unicidade nova com nome gerado e tabela alterada na migração -> emite ::warning e linha exata" \
  "pull_request" 1 "" 1 "" "tabela_alt_codigo_key" \
  "unicidade|tabela_alt_codigo_key|alter table tabela_alt drop constraint tabela_alt_codigo_key|begin; alter table tabela_alt add constraint tabela_alt_codigo_key unique (codigo); commit;" \
  ":" \
  "printf 'alter table public.tabela_alt add column codigo text unique;\n' > supabase/migrations/002_alt.sql" \
  0 "::warning file=scripts/mutacao-matadores.tsv::" \
  "$(printf 'unicidade\ttabela_alt_codigo_key\t999_suite_inteira')"

# 14. Migração que não toca o alvo nem a tabela (inclusive prefixo parcial alvo_teste_2)
executar_caso_pr \
  "migração que não toca o alvo nem a tabela -> não emite ::warning" \
  "pull_request" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.outra_tabela add constraint alvo_teste_2 check (true);\n' > supabase/migrations/002_outro.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 15. PR sem migração (toca só teste)
executar_caso_pr \
  "PR sem migração -> não emite ::warning" \
  "pull_request" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf '%s\n' '-- alvo_teste' > supabase/tests/999_suite_inteira.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 16. Nome só em linha removida na migração
executar_caso_pr \
  "nome só em linha removida da migração -> não emite ::warning" \
  "pull_request" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/001_init.sql" \
  "printf '%s\n' '-- limpeza' > supabase/migrations/001_init.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 17. Nome e tabela só em comentário -- na migração
executar_caso_pr \
  "nome e tabela só em comentário -- da migração -> não emite ::warning" \
  "pull_request" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf '  -- alter table public.t add constraint alvo_teste check (true);\nselect 1; -- alvo_teste\n' > supabase/migrations/002_comentario.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 18. Alvo que já está no mapa
executar_caso_pr \
  "alvo já presente no mapa -> não emite ::warning mesmo tocado na migração" \
  "pull_request" 1 "$(printf 'restrição\talvo_teste\tcand_teste')" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_no_mapa.sql" \
  0 "morreu ✓  (cand_teste)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 19. Fora de pull_request (evento push)
executar_caso_pr \
  "fora de pull_request (evento push) -> não emite ::warning" \
  "push" 1 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_push.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 20. Sem commit de merge (HEAD^2 ausente)
executar_caso_pr \
  "sem commit de merge (HEAD^2 ausente) -> não emite ::warning" \
  "pull_request" 0 "" 1 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_linear.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 21. Sobrevivente novo: sai 1, sem ::warning e sem linha sugerida
executar_caso_pr \
  "sobrevivente novo na migração -> sai 1, sem ::warning e sem linha sugerida" \
  "pull_request" 1 "" 0 "" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_vivo.sql" \
  1 "SOBREVIVEU — nenhum teste reclamou" "" "::warning file=scripts/mutacao-matadores.tsv::" "$(printf 'restrição\talvo_teste\t')"

# 22. Modo completo em pull_request: só avisa no modo rápido
executar_caso_pr \
  "modo completo em pull_request -> não emite ::warning" \
  "pull_request" 1 "" 1 "--completo" "alvo_teste" \
  "restrição|alvo_teste|alter table t drop constraint alvo_teste|alter table t add constraint alvo_teste check (true)" \
  ":" \
  "printf 'alter table public.t add constraint alvo_teste check (true);\n' > supabase/migrations/002_completo.sql" \
  0 "morreu ✓  (999_suite_inteira)" "" "::warning file=scripts/mutacao-matadores.tsv::"

# 23. Política cuja expressão o banco devolve em várias linhas: a restauração chega inteira.
casos=$((casos + 1))
dir="$TMP/caso$casos"
mkdir -p "$dir/scripts" "$dir/bin" "$dir/supabase/tests" "$dir/temporarios"
cp "$PORTAO" "$dir/scripts/mutacao.sh"
banco_de_mentira "$dir"
echo 0 > "$dir/derrubado"
# Como o psql de verdade: a quebra da expressão sai como quebra, a não ser que a consulta a troque.
cat > "$dir/bin/psql" <<'EOF'
#!/usr/bin/env bash
args="$*"
if [[ "$args" == *"contype in ('c','x')"* ]]; then
  echo "restrição|usuario_id_perfil|alter table t drop constraint c|alter table t add constraint c check (true)"
  echo "restrição|avaliacao_turno_id_autor_id_key|alter table t drop constraint c|alter table t add constraint c check (true)"
elif [[ "$args" == *"'frouxa|'"* ]]; then
  quebra=$'\n'
  [[ "$args" != *"chr(31)"* ]] || quebra=$'\x1f'
  printf '%s\n' "frouxa|politica_teste|alter policy politica_teste on public.t using (true)|alter policy politica_teste on public.t using (a and (exists (${quebra}   select 1)))"
fi
exit 0
EOF
cat > "$dir/bin/supabase" <<'EOF'
#!/usr/bin/env bash
if [ "$(cat "$(dirname "$0")/../derrubado")" = 1 ]; then
  echo "/app/supabase/tests/999_suite_inteira.sql .. Dubious, test returned 3"; echo "Failed 1/1 subtests"; echo "Result: FAIL"; exit 1
fi
echo "All tests successful."
EOF
cat > "$dir/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1 ${2:-}" in
  "context inspect") echo "unix:///docker-de-mentira.sock"; exit 0 ;;
  "port "*) echo "0.0.0.0:54322"; exit 0 ;;
esac
raiz="$(cd "$(dirname "$0")/.." && pwd)"
ultimo="${@: -1}"
case "$ultimo" in
  "alter policy politica_teste"*"using (true)") echo 1 > "$raiz/derrubado" ;;
  "alter policy politica_teste"*) printf '%s' "$ultimo" > "$raiz/restaurado.sql"; echo 0 > "$raiz/derrubado" ;;
esac
exec psql "$@"
EOF
chmod +x "$dir/bin/psql" "$dir/bin/supabase" "$dir/bin/docker"
codigo=0
saida=$(cd "$dir" && TMPDIR="$dir/temporarios" PATH="$dir/bin:$PATH" ./scripts/mutacao.sh --forcar politica_teste 2>&1) || codigo=$?
esperado=$'alter policy politica_teste on public.t using (a and (exists (\n   select 1)))'
if [ "$codigo" -eq 0 ] && grep -qF "morreu ✓" <<<"$saida" && [ "$(cat "$dir/restaurado.sql" 2>/dev/null)" = "$esperado" ] &&
   [ "$(cat "$dir/derrubado")" = 0 ]; then
  echo "  ✓ política de várias linhas: derrubada e restaurada com o texto inteiro"
else
  echo "  ✗ política de várias linhas — exit $codigo, restauração '$(cat "$dir/restaurado.sql" 2>/dev/null)':"
  printf '%s\n' "$saida" | sed 's/^/      /'
  falhas=$((falhas + 1))
fi

echo
if [ "$falhas" -ne 0 ]; then
  echo "$falhas de $casos casos falharam."
  exit 1
fi
echo "Os $casos casos passaram."
