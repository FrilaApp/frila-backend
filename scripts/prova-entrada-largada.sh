#!/usr/bin/env bash
# Prova, no ambiente de TESTE, de que a entrada largada no meio com chave de acesso some na rodada seguinte da rotina,
# e de que a recente fica. Roteiro: supabase/operacao/prova-login-social/ROTEIRO.md.
# Recusa qualquer banco que não seja o local ou o frila-dev. A conexão vai em FRILA_DEV_DB_URL (só no ambiente) e a
# senha não aparece na linha de comando.
#
# Uso: ./scripts/prova-entrada-largada.sh antes|ver|rodar|limpar|estado
#   antes   escreve as duas linhas fictícias e mostra    ver     mostra as linhas e as rodadas
#   rodar   chama a rotina agora, sem esperar o horário  limpar  tira o que sobrou
#   estado  contagens das duas condições (só leitura)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
# shellcheck source=scripts/pg-sem-senha.sh
source scripts/pg-sem-senha.sh

DEV_REF=jcobftbhbqdikratzizz  # identificador público do frila-dev (docs/ESTADO.md)
URL=${FRILA_DEV_DB_URL:-}
[ -n "$URL" ] || { echo "defina FRILA_DEV_DB_URL com a conexão do frila-dev" >&2; exit 2; }
separar_senha_da_url "$URL" || exit 2
case "$PG_URL_SEM_SENHA" in
  *"postgres.$DEV_REF@"*|*"@db.$DEV_REF.supabase.co"*|*@127.0.0.1:*|*@localhost:*) ;;
  *) echo "recusado: a conexão não é a do frila-dev nem a do banco local (a URL não é mostrada)" >&2; exit 2 ;;
esac

PASTA=supabase/operacao/prova-login-social
q() { psql_url "$URL" -X -v ON_ERROR_STOP=1 -P pager=off "$@"; }

case "${1:-}" in
  antes)  q -q -f "$PASTA/largada-antes.sql"; q -f "$PASTA/largada-ver.sql" ;;
  ver)    q -f "$PASTA/largada-ver.sql" ;;
  rodar)  q -c 'select privado.apagar_entradas_nao_terminadas();'; q -f "$PASTA/largada-ver.sql" ;;
  limpar) q -f "$PASTA/largada-limpar.sql" ;;
  estado) q -f "$PASTA/estado.sql" ;;
  *) echo "uso: $0 antes|ver|rodar|limpar|estado" >&2; exit 2 ;;
esac
