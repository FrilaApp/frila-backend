# shellcheck shell=bash
# O banco local é um só para todas as cópias do repositório. Antes de tocar nele: o Docker tem de ser deste computador, o
# contêiner tem de ser o que a suíte usa, e só uma prova usa de cada vez.

TRAVAS=${FRILA_TRAVAS:-$HOME/.cache/frila-banco-local}

# Um contexto remoto com um contêiner de mesmo nome receberia as mudanças. O endereço não vai para a mensagem.
docker_local() {
  local alvo
  alvo=${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null)}
  case "$alvo" in
    unix://* | npipe://*) return 0 ;;
  esac
  echo "✗ o Docker ativo não é deste computador. Troque o contexto ou tire o DOCKER_HOST. Nada foi feito." >&2
  return 1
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

# Trava de uso único, por banco. A de um processo que já não existe é tomada.
TRAVA_USO=""
travar_uso() {  # travar_uso <contêiner>
  local d="$TRAVAS/$1.uso" dono
  mkdir -p "$TRAVAS" || return 1
  if ! mkdir "$d" 2>/dev/null; then
    dono=$(cat "$d/pid" 2>/dev/null)
    if [ -n "$dono" ] && kill -0 "$dono" 2>/dev/null; then
      echo "✗ outra prova está usando o banco $1 (processo $dono). Nada foi feito." >&2
      return 1
    fi
    rm -f "$d/pid"
    rmdir "$d" 2>/dev/null
    mkdir "$d" || return 1
  fi
  echo "$$" >"$d/pid"
  TRAVA_USO=$d
}
soltar_uso() {
  [ -n "$TRAVA_USO" ] || return 0
  rm -f "$TRAVA_USO/pid"
  rmdir "$TRAVA_USO" 2>/dev/null
  TRAVA_USO=""
}
