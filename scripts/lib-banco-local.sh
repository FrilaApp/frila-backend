# shellcheck shell=bash
# Fora da CI, antes de qualquer acesso ao banco local. Quem organiza o uso de um por vez fica fora do repositório.

# O Docker tem de ser deste computador, e a conexão conferida aqui é a que vale até o fim do roteiro. O endereço recusado não
# vai para a mensagem.
banco_local() {
  local alvo
  if [ -n "${DOCKER_HOST:-}" ] && [ -n "${DOCKER_CONTEXT:-}" ]; then
    echo "✗ DOCKER_HOST e DOCKER_CONTEXT estão definidos juntos: deixe um só. Nada foi feito." >&2
    return 1
  fi
  alvo=${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null)}
  case "$alvo" in
    unix://* | npipe://*) ;;
    *)
      echo "✗ o Docker ativo não é deste computador. Troque o contexto ou tire o DOCKER_HOST. Nada foi feito." >&2
      return 1
      ;;
  esac
  export DOCKER_HOST=$alvo
  unset DOCKER_CONTEXT
}

# A suíte (`supabase test db`) usa o banco do projeto desta cópia: o contêiner tem de ser esse, na porta dele.
banco_da_suite() {  # banco_da_suite <contêiner>
  local projeto porta
  projeto=$(sed -n 's/^project_id *= *"\([^"]*\)".*/\1/p' supabase/config.toml 2>/dev/null | head -1)
  porta=$(awk '/^\[/ { secao = $0 } secao == "[db]" && $1 == "port" { print $3; exit }' supabase/config.toml 2>/dev/null)
  if [ -z "$projeto" ] || [ -z "$porta" ] || [ "$1" != "supabase_db_$projeto" ] ||
     ! docker port "$1" 5432/tcp 2>/dev/null | grep -qE ":$porta\$"; then
    echo "✗ $1 não é o banco que a suíte desta cópia usa (supabase_db_$projeto, porta $porta). Nada foi feito." >&2
    return 1
  fi
}
