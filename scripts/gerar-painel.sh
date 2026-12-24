#!/usr/bin/env bash
# scripts/gerar-painel.sh
# Gera a página semanal de números de uso do Frila: um HTML só, sem JavaScript e só com totais.
# Nenhum nome, e-mail ou identificador de pessoa, casa, vaga ou turno entra na página.
#
# Lê as 7 visões metrica.* e as tabelas (scripts/gerar-painel.sql), numa transação só de leitura. Antes de
# gerar, confere as colunas das 7 visões e os totais delas contra uma contagem à parte, feita direto nas
# tabelas: se não baterem, sai com erro e não gera a página.
#
# Uso (docs/PainelDeNumeros.md):
#   ./scripts/gerar-painel.sh                    # banco local ou DATABASE_URL; HTML na saída padrão
#   ./scripts/gerar-painel.sh -o painel.html     # salva em arquivo
#   ./scripts/gerar-painel.sh --teste            # só confere colunas, totais e geração
#   ./scripts/gerar-painel.sh --real -o PASTA/   # servidor real; numa pasta, o nome sai da semana lida
#
# Ambiente:
#   DATABASE_URL             banco a ler (sem --real)
#   FRILA_PROD_DB_URL_FILE   arquivo com a conexão do real (padrão: ~/.config/frila/prod-db-url)
#   FRILA_CONTAS_DO_TIME     arquivo com as contas do time, para deixá-las fora da página
set -euo pipefail

ORIGEM="$PWD"
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# A senha da DATABASE_URL vai só no ambiente do psql, nunca na linha de comando (B-027.j).
# shellcheck source=/dev/null
. scripts/pg-sem-senha.sh

DB_CONTAINER="${DB_CONTAINER:-supabase_db_frila-backend}"
ARQUIVO_SAIDA=""
MODO_TESTE=0
REAL=0

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--saida)
      [ -n "${2:-}" ] || { echo "Falta o caminho depois de $1" >&2; exit 1; }
      ARQUIVO_SAIDA="$2"
      shift 2
      ;;
    --teste|--validar-colunas)
      MODO_TESTE=1
      shift
      ;;
    --real)
      REAL=1
      shift
      ;;
    -h|--ajuda|--help)
      echo "Uso: $0 [--real] [-o ARQUIVO|PASTA/] [--teste]"
      echo ""
      echo "Opções:"
      echo "  -o, --saida CAMINHO   Arquivo HTML; se for uma pasta, o nome sai da semana lida"
      echo "  --real                Lê o servidor real, só leitura (exige -o fora do git)"
      echo "  --teste               Confere as colunas das visões, os totais e a geração"
      echo "  -h, --ajuda           Exibe esta mensagem de ajuda"
      exit 0
      ;;
    *)
      echo "Opção inválida: $1" >&2
      exit 1
      ;;
  esac
done

case "$ARQUIVO_SAIDA" in ''|/*) ;; *) ARQUIVO_SAIDA="$ORIGEM/$ARQUIVO_SAIDA" ;; esac

if [ "$REAL" -eq 1 ]; then
  [ -n "$ARQUIVO_SAIDA" ] || { echo "--real precisa de -o: a página do real não vai para a tela." >&2; exit 1; }
  # Este repositório é público: a página do real nunca pode cair onde o git a enxergue.
  pasta="$ARQUIVO_SAIDA"
  [ -d "$pasta" ] || pasta=$(dirname "$pasta")
  [ -d "$pasta" ] || { echo "A pasta de saída não existe: $pasta" >&2; exit 1; }
  if git -C "$pasta" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
     && ! git -C "$pasta" check-ignore -q "$pasta/numeros-da-semana.html"; then
    echo "Recusado: $pasta está dentro de um repositório e não é ignorada pelo git." >&2
    exit 1
  fi
  URL_ARQUIVO="${FRILA_PROD_DB_URL_FILE:-$HOME/.config/frila/prod-db-url}"
  [ -r "$URL_ARQUIVO" ] || { echo "Não achei a conexão do real em $URL_ARQUIVO" >&2; exit 1; }
  DATABASE_URL=$(cat "$URL_ARQUIVO")
fi

LISTA=""
if [ -n "${FRILA_CONTAS_DO_TIME:-}" ]; then
  [ -r "$FRILA_CONTAS_DO_TIME" ] || { echo "Não consigo ler FRILA_CONTAS_DO_TIME" >&2; exit 1; }
  # Aspa e barra sairiam do texto entre aspas do \set, e não existem em e-mail nem em nome da lista.
  LISTA=$(grep -v '^#' "$FRILA_CONTAS_DO_TIME" | tr -d "'\\\\" | tr '\n' ';' || true)
fi

# A consulta entra por stdin, e não por -c: a lista de contas do time não pode aparecer no ps.
exec_psql() {
  if [ -n "${DATABASE_URL:-}" ]; then
    psql_url "$DATABASE_URL" -X -q -t -A -v ON_ERROR_STOP=1 -f -
  elif grep -qx "$DB_CONTAINER" <<<"$(docker ps --format '{{.Names}}' 2>/dev/null)"; then
    docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 -f -
  else
    psql -h localhost -p 54322 -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 -f -
  fi
}

# 1. As colunas que as visões têm hoje
COLUNAS_JSON=$(exec_psql <<'SQL'
begin transaction read only;
select json_object_agg(table_name, colunas)
from (
  select table_name, json_agg(column_name order by ordinal_position) as colunas
  from information_schema.columns
  where table_schema = 'metrica'
  group by table_name
) s;
rollback;
SQL
)

# 2. Validação das colunas, antes de consultar: coluna que mudou de nome sai com o nome dela no erro
python3 - "$COLUNAS_JSON" <<'PY'
import json
import sys

try:
    schema_atual = json.loads(sys.argv[1])
except ValueError as e:
    sys.exit(f"Erro ao ler as colunas das visões metrica.*: {e}")

# As colunas que a página e quem lê as visões esperam
COLUNAS_ESPERADAS = {
    "north_star_semanal": [
        "semana_inicio",
        "turnos_concluidos_com_presenca_verificada"
    ],
    "funil_geral": [
        "vagas_publicadas",
        "notificacoes_enviadas",
        "candidaturas",
        "confirmacoes",
        "checkins",
        "avaliacoes",
        "tempo_mediano_confirmacao",
        "tempo_mediano_confirmacao_segundos"
    ],
    "funil_por_dia": [
        "dia",
        "vagas_publicadas",
        "notificacoes_enviadas",
        "candidaturas",
        "confirmacoes",
        "checkins",
        "avaliacoes",
        "tempo_mediano_confirmacao",
        "tempo_mediano_confirmacao_segundos"
    ],
    "funil_por_estabelecimento": [
        "estabelecimento_id",
        "estabelecimento_nome",
        "vagas_publicadas",
        "notificacoes_enviadas",
        "candidaturas",
        "confirmacoes",
        "checkins",
        "avaliacoes",
        "tempo_mediano_confirmacao",
        "tempo_mediano_confirmacao_segundos"
    ],
    "funil_por_vaga": [
        "vaga_id",
        "estabelecimento_id",
        "estabelecimento_nome",
        "dia",
        "publicado_em",
        "posicoes_ofertadas",
        "notificacoes_enviadas",
        "candidaturas",
        "confirmacoes",
        "checkins",
        "avaliacoes"
    ],
    "funil_confirmacoes": [
        "posicao_id",
        "vaga_id",
        "estabelecimento_id",
        "dia",
        "publicado_em",
        "confirmado_em",
        "duracao_confirmacao_segundos"
    ],
    "eventos_app_por_dia": [
        "dia",
        "evento",
        "total"
    ]
}

erros = []
for visao, esperadas in COLUNAS_ESPERADAS.items():
    if visao not in schema_atual:
        erros.append(f"visão metrica.{visao} não existe")
        continue
    faltantes = [c for c in esperadas if c not in schema_atual[visao]]
    if faltantes:
        erros.append(f"visão metrica.{visao} sem as colunas {faltantes}")
if erros:
    sys.exit("✗ As visões mudaram:\n" + "\n".join(f"  - {e}" for e in erros))
print("✓ Colunas das 7 visões metrica.* conferidas", file=sys.stderr)
PY

# 3. Os números, numa foto só do banco
DADOS_JSON=$({
  printf "\\\\set lista '%s'\n" "$LISTA"
  # Aspa simples dobrada: é como o \set do psql lê uma aspa dentro de aspas.
  printf "\\\\set regra '%s'\n" "$(grep -v '^ *--' supabase/operacao/contas-de-teste/regra.sql | tr '\n' ' ' | sed "s/'/''/g")"
  cat scripts/gerar-painel.sql
} | exec_psql)

# 4. Conferência dos totais e página
ROTULO="banco local ou de teste"
[ "$REAL" -eq 0 ] || ROTULO="servidor real"
HTML_GERADO=$(python3 scripts/gerar_painel.py "$DADOS_JSON" "$ROTULO")

case "$ARQUIVO_SAIDA" in
  '') ;;
  *)
    if [ -d "$ARQUIVO_SAIDA" ]; then
      semana=$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["semana_de"])' "$DADOS_JSON")
      ARQUIVO_SAIDA="${ARQUIVO_SAIDA%/}/numeros-da-semana-$semana.html"
    fi
    mkdir -p "$(dirname "$ARQUIVO_SAIDA")"
    ( umask 077; printf '%s\n' "$HTML_GERADO" > "$ARQUIVO_SAIDA" )
    echo "✓ Página gerada em: $ARQUIVO_SAIDA" >&2 ;;
esac
if [ -z "$ARQUIVO_SAIDA" ]; then
  if [ "$MODO_TESTE" -eq 1 ]; then echo "✓ Teste do gerador concluído: página gerada e totais conferidos." >&2
  else printf '%s\n' "$HTML_GERADO"; fi
fi
