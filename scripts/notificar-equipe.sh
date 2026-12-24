#!/usr/bin/env bash
# Aviso por e-mail para os sócios, para um passo de pipeline não depender de ninguém
# estar olhando o terminal.
#
#   ./scripts/notificar-equipe.sh --assunto "Entrega no frila-dev" --corpo "develop em 3f3ec40"
#   ./scripts/notificar-equipe.sh --assunto "Teste" --corpo "oi" --dry-run
#   ./scripts/notificar-equipe.sh --assunto "Só para um" --corpo "oi" --para cauecarneiroc@gmail.com
#
# Destinatários: Cauê, Matheus, JP e Fabrício (padrão público + NOTIFICAR_EQUIPE_PARA_EXTRA).
# `--para` aceita repetição e lista separada por vírgula, substituindo todos.
#
# A lógica mora em `notificar_equipe.py`: shell para achar as coisas, Python para falar o
# protocolo.
#
# O que este invólucro faz, e o `.py` não: achar a raiz do repositório, carregar o `.env`,
# carregar a 1ª linha de `$HOME/.config/frila/notificar-equipe-extra` quando
# `NOTIFICAR_EQUIPE_PARA_EXTRA` não vem do ambiente nem do `.env`, e dizer alto quando o
# `.env` não existe — sem derrubar o pipeline por causa disso, porque um aviso que não
# sai não pode reprovar a entrega que ele ia anunciar.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

extra_ambiente="${NOTIFICAR_EQUIPE_PARA_EXTRA:-}"

if [ -f .env ]; then
  # `set -a` exporta o que o `.env` declarar; o `.py` lê do ambiente, nunca do arquivo.
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
else
  printf '  ⚠ .env ausente: sem credencial de SMTP, o aviso não sai.\n' >&2
  printf '    Copie o .env.example e preencha SMTP_HOST, SMTP_USER, SMTP_PASS e SMTP_SENDER.\n' >&2
fi

if [ -n "$extra_ambiente" ]; then
  export NOTIFICAR_EQUIPE_PARA_EXTRA="$extra_ambiente"
fi

if [ -z "${NOTIFICAR_EQUIPE_PARA_EXTRA:-}" ] && [ -n "${HOME:-}" ]; then
  arquivo_extra="$HOME/.config/frila/notificar-equipe-extra"
  if [ -f "$arquivo_extra" ] && [ -r "$arquivo_extra" ]; then
    primeira_linha=""
    IFS= read -r primeira_linha < "$arquivo_extra" || true
    primeira_linha="${primeira_linha%$'\r'}"
    if [ -n "$primeira_linha" ]; then
      export NOTIFICAR_EQUIPE_PARA_EXTRA="$primeira_linha"
    fi
  fi
fi

exec python3 scripts/notificar_equipe.py "$@"
