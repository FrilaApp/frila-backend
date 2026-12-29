#!/usr/bin/env bash
# Ensaio da entrada da 20261225410000 sobre dados anteriores e com a rotina rodando ao mesmo tempo. Cada caso roda numa cópia
# descartável do banco de origem, criada e derrubada pelo ensaio; a origem só é lida.
#
# Uso: ./scripts/ensaio-entrada-aviso-contado.sh <container_do_banco> <banco_de_origem>
# A origem tem de estar ANTES desta migração: supabase db reset --local --version 20261225409000
# shellcheck disable=SC2154  # saida_a, saida_b e saida_c vêm de fecha()
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
ORIGEM="${2:?informe o banco de origem (antes da 20261225410000; só é lido)}"
MIGRACAO="${MIGRACAO:-supabase/migrations/20261225410000_aviso_contado_do_envio.sql}"
[ -f "$MIGRACAO" ] || { echo "✗ não achei $MIGRACAO" >&2; exit 1; }
. scripts/lib-ensaio-duas-sessoes.sh
ensaio_inicia

# A mesma conta que a verificação periódica faz, na mesma ordem.
ROTINA='select privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes();'

# Uma retirada sem data, que a rotina pede agora, e outra com a data que vinha do pedido.
monta() {
  banco_novo
  tem_a_410000 && { echo "✗ a origem já tem a 20261225410000" >&2; exit 1; }
  R1=$(retirada '3 days' '0' null) || exit 1
  R2=$(retirada '3 days' '0' "now() - interval '1 day'") || exit 1
}
# A troca inteira numa transação só, como na publicação.
troca() { manda b 'begin;'; cat "$MIGRACAO" >&4; manda b "select 'feito';"; }
rotina() {
  manda a 'begin;'; manda a "$ROTINA"
  manda a "select 'gravou=' || count(*) from privado.conteudo_escondido where id = '$R1' and aviso_de_apagamento_em is not null;"
  manda a "select 'feito';"
}
datas() { psql1 -c "select count(*) from privado.conteudo_escondido where id in ('$R1', '$R2') and aviso_de_apagamento_em is not null"; }
pedidos() { psql1 -c "select count(*) from privado.alerta_emitido where codigo = 'apagamento_em_7_dias_' || replace('$R1', '-', '')"; }

# 1. A rotina já gravou e não terminou.
monta
abre a; rotina; espera a 1
abre b; troca; parou_em b 1; t=$TRAVA
manda a 'commit;'; fecha a
espera b 1; manda b 'commit;'; fecha b
nome='rotina em andamento que já gravou'
if [ "$t" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] && grep -q '^gravou=1$' "$T/a.out" && [ "$(datas)" = 0 ]
then ok "$nome"; else ruim "$nome" "trava=${t:-nenhuma} saídas=$saida_a,$saida_b datas=$(datas)"; fi

# 2. A rotina começou e ainda não chegou no registro: fica parada antes dele.
monta
abre c; manda c 'begin;'; manda c 'lock table privado.contestacao_da_retirada in access exclusive mode;'; manda c "select 'feito';"; espera c 1
abre a; rotina; parou_em a 1; ta=$TRAVA
abre b; troca; parou_em b 1; t=$TRAVA
manda c 'commit;'; fecha c
espera a 1; manda a 'commit;'; fecha a
espera b 1; manda b 'commit;'; fecha b
nome='rotina que começou antes e ainda não chegou no registro'
if [ "$ta" = privado.contestacao_da_retirada ] && [ "$t" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] &&
   [ "$saida_c" = 0 ] && grep -q '^gravou=1$' "$T/a.out" && [ "$(datas)" = 0 ]
then ok "$nome"; else ruim "$nome" "travas=${ta:-nenhuma}/${t:-nenhuma} saídas=$saida_a,$saida_b datas=$(datas)"; fi

# 3. Ordem inversa: a troca presa primeiro; a rotina espera e, liberada depois do commit, já roda o código novo.
monta
abre b; troca; espera b 1
abre a; rotina; parou_em a 1; ta=$TRAVA
manda b 'commit;'; fecha b
espera a 1; manda a 'commit;'; fecha a
nome='rotina que chega durante a troca'
if [ "$ta" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] && grep -q '^gravou=0$' "$T/a.out" &&
   [ "$(datas)" = 0 ] && [ "$(pedidos)" = 1 ]
then ok "$nome"; else ruim "$nome" "trava=${ta:-nenhuma} saídas=$saida_a,$saida_b datas=$(datas) pedidos=$(pedidos)"; fi

exit "$falha"
