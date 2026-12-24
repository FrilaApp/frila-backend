#!/usr/bin/env bash
# O aviso por e-mail não derruba o pipeline, e não deixa passar uso errado.
#
# Roda sem rede e sem credencial, de propósito: todo caso força `SMTP_HOST` vazio no
# ambiente do filho. Um teste que achasse credencial no `.env` da máquina mandaria
# e-mail de verdade para os três sócios a cada rodada, e uma suíte que manda e-mail é
# uma suíte que ninguém roda duas vezes.
#
#   ./scripts/teste-notificar-equipe.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

ALVO=scripts/notificar_equipe.py

falhas=0
ok()    { printf '  ✓ %s\n' "$1"; }
falha() { printf '  ✗ %s\n' "$1" >&2; falhas=$((falhas+1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAKE_HOME="$TMP/home"
mkdir -p "$FAKE_HOME"

# Chama o `.py` direto, e não o invólucro: o invólucro carrega o `.env` da máquina, e o
# teste precisa controlar o ambiente inteiro para não tocar em SMTP nenhum. Também fixa
# `HOME` numa pasta temporária para nunca ler o arquivo real de `$HOME/.config/frila`.
rodar() {
  local saida_arquivo="$TMP/saida"
  env -u SMTP_USER -u SMTP_PASS -u SMTP_TLS -u NOTIFICAR_EQUIPE_PARA_EXTRA \
    HOME="$FAKE_HOME" SMTP_HOST="" SMTP_SENDER="verificacao@frilabr.com" \
    python3 "$ALVO" "$@" >"$saida_arquivo" 2>&1
  codigo=$?
  saida="$(cat "$saida_arquivo")"
  return 0
}

rodar_com_extra() {
  local extra="$1"
  shift
  local saida_arquivo="$TMP/saida"
  env -u SMTP_USER -u SMTP_PASS -u SMTP_TLS \
    HOME="$FAKE_HOME" NOTIFICAR_EQUIPE_PARA_EXTRA="$extra" \
    SMTP_HOST="" SMTP_SENDER="verificacao@frilabr.com" \
    python3 "$ALVO" "$@" >"$saida_arquivo" 2>&1
  codigo=$?
  saida="$(cat "$saida_arquivo")"
  return 0
}

echo "=== Testes do aviso por e-mail para a equipe ==="

# ── 1. Ensaio: sai 0 e lista os destinatários padrão ──────────────────────────
echo "▸ 1. --dry-run sai 0 e lista os destinatários"
rodar --assunto "Entrega no frila-dev" --corpo "develop em c293dfc" --dry-run
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
for esperado in cauecarneiroc@gmail.com joaopauloalbuquerque606@gmail.com fbtostadev@gmail.com; do
  case "$saida" in
    *"$esperado"*) ok "lista $esperado" ;;
    *) falha "não listou $esperado" ;;
  esac
done
case "$saida" in
  *"nada foi enviado"*) ok "diz que nada foi enviado" ;;
  *) falha "não avisou que o ensaio não envia" ;;
esac
case "$saida" in
  *"Destinatários extra: nenhum"*) ok "diz que não há destinatários extra" ;;
  *) falha "não informou que não há destinatários extra" ;;
esac

# ── 2. Uso errado: sai 1 com a linha de uso ──────────────────────────────────
echo "▸ 2. sem assunto e sem corpo sai 1 com mensagem de uso"
rodar --corpo "só o corpo"
[ "$codigo" -eq 1 ] && ok "sem --assunto: código 1" || falha "sem --assunto: esperava 1, veio $codigo"
case "$saida" in
  *"uso: notificar-equipe.sh"*) ok "sem --assunto: imprime o uso" ;;
  *) falha "sem --assunto: não imprimiu o uso" ;;
esac

rodar --assunto "só o assunto"
[ "$codigo" -eq 1 ] && ok "sem --corpo: código 1" || falha "sem --corpo: esperava 1, veio $codigo"
case "$saida" in
  *"uso: notificar-equipe.sh"*) ok "sem --corpo: imprime o uso" ;;
  *) falha "sem --corpo: não imprimiu o uso" ;;
esac

rodar
[ "$codigo" -eq 1 ] && ok "sem argumento nenhum: código 1" || falha "sem argumento: esperava 1, veio $codigo"

# ── 3. Sem credencial, envio real sai 0 ──────────────────────────────────────
# É o caso que protege o pipeline: a máquina de quem não configurou o `.env` não pode
# reprovar a entrega por não ter conseguido anunciá-la.
echo "▸ 3. sem SMTP configurado, o envio real sai 0 sem enviar"
rodar --assunto "Entrega" --corpo "corpo qualquer"
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
case "$saida" in
  *"SMTP não configurado"*) ok "explica que falta credencial" ;;
  *) falha "não explicou a falta de credencial" ;;
esac

# ── 4. --para substitui o padrão, por vírgula e por repetição ────────────────
echo "▸ 4. --para substitui os destinatários padrão"
rodar --assunto "A" --corpo "B" --para "um@exemplo.com,dois@exemplo.com" --dry-run
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
case "$saida" in
  *um@exemplo.com*dois@exemplo.com*) ok "aceita lista por vírgula" ;;
  *) falha "não aceitou lista por vírgula" ;;
esac
case "$saida" in
  *cauecarneiroc@gmail.com*) falha "manteve o destinatário padrão depois de --para" ;;
  *) ok "não manda para o padrão quando --para foi dado" ;;
esac

# ── 5. Injeção de cabeçalho é recusada ───────────────────────────────────────
# Quem controla o texto do destinatário controlaria o `Bcc` se o `\n` passasse.
echo "▸ 5. quebra de linha no destinatário e no assunto é recusada"
rodar --assunto "A" --corpo "B" --para "$(printf 'x@y.com\nBcc: z@w.com')" --dry-run
[ "$codigo" -eq 1 ] && ok "destinatário com \\n: código 1" || falha "destinatário com \\n: esperava 1, veio $codigo"
# Esta carga passa pela contagem de `@` e só morre na recusa explícita de `\n`: sem ela,
# o endereço `x@dominio.com\nsegundo` seria aceito e viraria cabeçalho `To` extra. Medido:
# com a recusa de `\n` removida, o caso acima continuava verde e este fica vermelho.
rodar --assunto "A" --corpo "B" --para "$(printf 'x@dominio.com\nsegundo')" --dry-run
[ "$codigo" -eq 1 ] && ok "destinatário com \\n que tem um só @: código 1" || falha "destinatário com \\n que tem um só @: esperava 1, veio $codigo"
rodar --assunto "$(printf 'A\nBcc: z@w.com')" --corpo "B" --dry-run
[ "$codigo" -eq 1 ] && ok "assunto com \\n: código 1" || falha "assunto com \\n: esperava 1, veio $codigo"

# ── 6. Extra somado aos destinatários padrão ─────────────────────────────────
echo "▸ 6. NOTIFICAR_EQUIPE_PARA_EXTRA soma aos destinatários padrão"
rodar_com_extra "matheus-teste@frila.test,extra2@frila.test" --assunto "A" --corpo "B" --dry-run
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
for esperado in cauecarneiroc@gmail.com joaopauloalbuquerque606@gmail.com fbtostadev@gmail.com matheus-teste@frila.test extra2@frila.test; do
  case "$saida" in
    *"$esperado"*) ok "lista $esperado" ;;
    *) falha "não listou $esperado" ;;
  esac
done
case "$saida" in
  *"Destinatários extra: nenhum"*) falha "disse que não há extra quando havia" ;;
  *) ok "não afirma ausência de extra" ;;
esac

# ── 7. Repetido não duplica ──────────────────────────────────────────────────
echo "▸ 7. destinatário repetido em NOTIFICAR_EQUIPE_PARA_EXTRA não duplica"
rodar_com_extra "cauecarneiroc@gmail.com,matheus-teste@frila.test,matheus-teste@frila.test,MATHEUS-TESTE@frila.test" \
  --assunto "A" --corpo "B" --dry-run
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
qtd_caue="$(printf '%s\n' "$saida" | grep -c "Destinatário: cauecarneiroc@gmail.com" || true)"
qtd_matheus="$(printf '%s\n' "$saida" | grep -ci "Destinatário: matheus-teste@frila.test" || true)"
qtd_total="$(printf '%s\n' "$saida" | grep -c "^  Destinatário: " || true)"
[ "$qtd_caue" -eq 1 ] && ok "padrão repetido aparece 1 vez" || falha "padrão repetido apareceu $qtd_caue vez(es)"
[ "$qtd_matheus" -eq 1 ] && ok "extra repetido aparece 1 vez" || falha "extra repetido apareceu $qtd_matheus vez(es)"
[ "$qtd_total" -eq 4 ] && ok "total de destinatários é 4" || falha "esperava 4 destinatários, veio $qtd_total"

# ── 8. Extra inválido recusa ─────────────────────────────────────────────────
echo "▸ 8. NOTIFICAR_EQUIPE_PARA_EXTRA inválido é recusado"
rodar_com_extra "invalido-sem-arroba" --assunto "A" --corpo "B" --dry-run
[ "$codigo" -eq 1 ] && ok "extra sem @: código 1" || falha "extra sem @: esperava 1, veio $codigo"
case "$saida" in
  *"destinatário inválido"*) ok "extra sem @: mensagem clara de erro" ;;
  *) falha "extra sem @: faltou mensagem clara de erro" ;;
esac
case "$saida" in
  *"uso: notificar-equipe.sh"*) ok "extra sem @: imprime o uso" ;;
  *) falha "extra sem @: não imprimiu o uso" ;;
esac
rodar_com_extra "$(printf 'x@frila.test\nBcc: y@frila.test')" --assunto "A" --corpo "B" --dry-run
[ "$codigo" -eq 1 ] && ok "extra com \\n: código 1" || falha "extra com \\n: esperava 1, veio $codigo"

# ── 9. Com --para, o extra não entra ─────────────────────────────────────────
echo "▸ 9. com --para, NOTIFICAR_EQUIPE_PARA_EXTRA não entra"
rodar_com_extra "matheus-teste@frila.test" --assunto "A" --corpo "B" --para "alvo@frila.test" --dry-run
[ "$codigo" -eq 0 ] && ok "código de saída 0" || falha "esperava 0, veio $codigo"
case "$saida" in
  *"alvo@frila.test"*) ok "lista --para informado" ;;
  *) falha "não listou --para informado" ;;
esac
case "$saida" in
  *"matheus-teste@frila.test"*|*"cauecarneiroc@gmail.com"*) falha "incluiu extra ou padrão apesar de --para" ;;
  *) ok "não inclui extra nem padrão quando --para é usado" ;;
esac

# ── 10. Invólucro .sh lê $HOME/.config/frila/notificar-equipe-extra em HOME isolado ──
echo "▸ 10. invólucro .sh carrega arquivo de HOME isolado e respeita precedência"
REPO_SH="$TMP/repo_sh"
mkdir -p "$REPO_SH/scripts" "$FAKE_HOME/.config/frila"
cp scripts/notificar-equipe.sh scripts/notificar_equipe.py "$REPO_SH/scripts/"
printf 'matheus-arquivo@frila.test\nsegunda-linha-ignorada@frila.test\n' > "$FAKE_HOME/.config/frila/notificar-equipe-extra"

saida_arquivo="$TMP/saida_sh"
env -u SMTP_USER -u SMTP_PASS -u SMTP_TLS -u NOTIFICAR_EQUIPE_PARA_EXTRA \
  HOME="$FAKE_HOME" SMTP_HOST="" SMTP_SENDER="verificacao@frilabr.com" \
  bash "$REPO_SH/scripts/notificar-equipe.sh" --assunto "A" --corpo "B" --dry-run >"$saida_arquivo" 2>&1
codigo=$?
saida="$(cat "$saida_arquivo")"
[ "$codigo" -eq 0 ] && ok "invólucro com arquivo de HOME: código 0" || falha "invólucro com arquivo de HOME: esperava 0, veio $codigo"
case "$saida" in
  *"matheus-arquivo@frila.test"*) ok "leu 1ª linha do arquivo em HOME" ;;
  *) falha "não leu 1ª linha do arquivo em HOME" ;;
esac
case "$saida" in
  *"segunda-linha-ignorada@frila.test"*) falha "leu além da 1ª linha do arquivo" ;;
  *) ok "ignorou 2ª linha do arquivo" ;;
esac

printf 'NOTIFICAR_EQUIPE_PARA_EXTRA=do-env@frila.test\n' > "$REPO_SH/.env"
env -u SMTP_USER -u SMTP_PASS -u SMTP_TLS -u NOTIFICAR_EQUIPE_PARA_EXTRA \
  HOME="$FAKE_HOME" SMTP_HOST="" SMTP_SENDER="verificacao@frilabr.com" \
  bash "$REPO_SH/scripts/notificar-equipe.sh" --assunto "A" --corpo "B" --dry-run >"$saida_arquivo" 2>&1
codigo=$?
saida="$(cat "$saida_arquivo")"
[ "$codigo" -eq 0 ] && ok "invólucro com .env: código 0" || falha "invólucro com .env: esperava 0, veio $codigo"
case "$saida" in
  *"do-env@frila.test"*) ok ".env tem precedência sobre arquivo em HOME" ;;
  *) falha ".env não sobrepôs arquivo em HOME" ;;
esac

printf 'NOTIFICAR_EQUIPE_PARA_EXTRA=\n' > "$REPO_SH/.env"
env -u SMTP_USER -u SMTP_PASS -u SMTP_TLS \
  HOME="$FAKE_HOME" NOTIFICAR_EQUIPE_PARA_EXTRA="do-ambiente@frila.test" \
  SMTP_HOST="" SMTP_SENDER="verificacao@frilabr.com" \
  bash "$REPO_SH/scripts/notificar-equipe.sh" --assunto "A" --corpo "B" --dry-run >"$saida_arquivo" 2>&1
codigo=$?
saida="$(cat "$saida_arquivo")"
[ "$codigo" -eq 0 ] && ok "invólucro com ambiente + .env vazio: código 0" || falha "invólucro com ambiente + .env vazio: esperava 0, veio $codigo"
case "$saida" in
  *"do-ambiente@frila.test"*) ok "ambiente vence .env vazio e arquivo em HOME" ;;
  *) falha "ambiente não venceu .env vazio" ;;
esac

echo
if [ "$falhas" -eq 0 ]; then
  echo "✓ todos os casos passaram"
  exit 0
fi
echo "✗ $falhas verificação(ões) falharam" >&2
exit 1
