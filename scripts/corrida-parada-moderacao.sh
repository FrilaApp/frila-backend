#!/usr/bin/env bash
# Prova de concorrência da parada da moderação de fotos (20261223100000). O pgTAP usa uma sessão e não enxerga corrida.
#   1. Duas conexões registram juntas a falha de fotos diferentes, no limite: as duas terminam bem, a moderação para e só uma
#      recebe `avisar`, com um único e-mail na fila. Repete em 20 rodadas.
#   2. A para e segura a transação; B tenta reservar no meio: B espera A e recebe `parada`, sem gastar reserva.
#   3. A e B pedem juntas para baixar fotos diferentes, sem resposta boa recente do provedor: só A recebe `testar`, B espera A
#      e recebe `em_espera`, e a cota do mês perde uma chamada só.
#
# Mexe na chave real do banco local e a devolve como estava. Nunca aponte para um banco publicado.
#
# Uso:  ./scripts/corrida-parada-moderacao.sh
# DB_CONTAINER, DB_NAME e DB_USER trocam o alvo (o padrão é o banco local do Supabase).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
DB_NAME=${DB_NAME:-postgres}
DB_USER=${DB_USER:-postgres}
psql() { docker exec -i "$DB" psql -U "$DB_USER" -d "$DB_NAME" -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

RODADAS=20
CODIGO=moderacao_parada_falhas_do_provedor
TMP=$(mktemp -d)
falha=0

ANTES=$(psql -c "select to_jsonb(c) from privado.moderacao_controle c where unica") && [ -n "$ANTES" ] \
  || { echo "✗ não leu a chave da moderação: a migração 20261223100000 está aplicada?" >&2; rm -rf "$TMP"; exit 1; }

limpar() {
  psql -v antes="$ANTES" >/dev/null <<SQL || echo "  aviso: a chave da moderação não voltou ao que era" >&2
delete from pgmq.q_email where message->>'codigo' = '$CODIGO';
delete from privado.alerta_emitido where codigo = '$CODIGO';
delete from privado.moderacao_chamada where provedor = 'corrida-parada';
delete from privado.moderacao_controle;
insert into privado.moderacao_controle
select * from jsonb_populate_record(null::privado.moderacao_controle, :'antes'::jsonb);
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

preparar() { # deixa ligada, a uma falha do limite, sem aviso anterior
  psql >/dev/null <<SQL
delete from pgmq.q_email where message->>'codigo' = '$CODIGO';
delete from privado.alerta_emitido where codigo = '$CODIGO';
update privado.moderacao_controle
   set parada = false, falhas_seguidas = 2, fotos_com_falha = array[gen_random_uuid(), gen_random_uuid()], teste_ok_em = null;
SQL
}

falhar() { # falhar <arquivo>: registra a falha e segura a transação por um instante
  psql >"$1" 2>"$1.err" <<'SQL'
begin;
select parada || '|' || avisar from privado.registrar_falha_da_foto(gen_random_uuid(), 0, false, 'provedor');
select pg_sleep(0.2);
commit;
SQL
  echo $? >"$1.status"
}

echo "▸ 1. $RODADAS rodadas, duas conexões registrando juntas a falha que para a moderação"
ruins=0
for i in $(seq 1 "$RODADAS"); do
  preparar || { falhou "não montou a rodada $i"; break; }
  falhar "$TMP/$i-x" & falhar "$TMP/$i-y" & wait
  situacao=$(cat "$TMP/$i-x.status" "$TMP/$i-y.status" | tr -d '\n')
  saidas=$(cat "$TMP/$i-x" "$TMP/$i-y" | grep '|' | sort | tr '\n' ' ')
  emails=$(psql -c "select count(*) from pgmq.q_email where message->>'codigo' = '$CODIGO'")
  marca=$(psql -c "select parada from privado.moderacao_controle")
  if [ "$situacao" != 00 ] || [ "$saidas" != "true|false true|true " ] || [ "$emails" != 1 ] || [ "$marca" != t ]; then
    ruins=$((ruins + 1))
    printf '    rodada %s: status %s, saídas "%s", e-mails %s, parada %s\n' "$i" "$situacao" "$saidas" "$emails" "$marca"
  fi
done
[ "$falha$ruins" = 00 ] && ok "em todas, parou com um aviso só" || falhou "$ruins de $RODADAS rodadas fora do esperado"

echo "▸ 2. A para e segura a transação; B tenta reservar no meio"
preparar || falhou "não montou o cenário"
(psql >/dev/null 2>"$TMP/a.err" <<'SQL'
begin;
select privado.parar_moderacao('manual');
select pg_sleep(2);
commit;
SQL
echo $? >"$TMP/a.status") &
sleep 0.7
inicio=$(date +%s)
# A mídia não existe: se a chave deixasse passar, a reserva quebraria na chave estrangeira em vez de gastar cota.
b=$(psql -c "select resultado from privado.reservar_envio_da_foto(gen_random_uuid(), false, 'corrida-parada', '2099-01', 10, 80)" 2>&1)
espera=$(($(date +%s) - inicio))
wait
[ "$(cat "$TMP/a.status")" = 0 ] || falhou "A terminou com erro: $(cat "$TMP/a.err")"
[ "$b" = parada ] && ok "B recebeu parada, sem reservar" || falhou "B deveria receber parada (veio '$b')"
[ "$espera" -ge 1 ] && ok "B esperou a parada de A ($espera s)" || falhou "B não esperou A: a corrida não aconteceu"

echo "▸ 3. $RODADAS rodadas, duas conexões pedindo juntas para baixar fotos diferentes"
liberar() { # liberar <arquivo>: pede a liberação e segura a transação por um instante
  psql >"$1" 2>&1 <<'SQL'
begin;
select resultado from privado.liberar_analise_da_foto(gen_random_uuid(), false, 'corrida-parada', '2099-01', 1000, 80);
select pg_sleep(0.1);
commit;
SQL
}
ruins=0
for i in $(seq 1 "$RODADAS"); do
  psql >/dev/null <<'SQL' || { falhou "não montou a rodada $i"; break; }
delete from privado.moderacao_chamada where provedor = 'corrida-parada';
update privado.moderacao_controle set parada = false, servico_ok_em = null, espera_ate = null, sonda_em = null;
SQL
  liberar "$TMP/$i-l" & liberar "$TMP/$i-m" & wait
  saidas=$(cat "$TMP/$i-l" "$TMP/$i-m" | grep . | sort | tr '\n' ' ')
  gastas=$(psql -c "select count(*) from privado.moderacao_chamada where provedor = 'corrida-parada'")
  if [ "$saidas" != "em_espera testar " ] || [ "$gastas" != 1 ]; then
    ruins=$((ruins + 1))
    printf '    rodada %s: saídas "%s", chamadas %s\n' "$i" "$saidas" "$gastas"
  fi
done
[ "$ruins" = 0 ] && ok "em todas, um teste só" || falhou "$ruins de $RODADAS rodadas fora do esperado"

exit "$falha"
