#!/usr/bin/env bash
# Ensaio da volta da 20261225410000, com a rotina rodando ao mesmo tempo. Cada caso roda numa cópia descartável do banco de
# origem, criada e derrubada pelo ensaio; a origem só é lida.
#
# Uso: ./scripts/ensaio-voltar-aviso-contado.sh <container_do_banco> <banco_de_origem>
# A origem tem de estar com todas as migrações e sem retirada de verdade.
# shellcheck disable=SC2154  # saida_a, saida_b e saida_c vêm de fecha()
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
ORIGEM="${2:?informe o banco de origem (com todas as migrações; só é lido)}"
VOLTA="${VOLTA:-supabase/operacao/voltar-aviso-contado-do-envio.sql}"
[ -f "$VOLTA" ] || { echo "✗ não achei $VOLTA" >&2; exit 1; }
. scripts/lib-ensaio-duas-sessoes.sh
ensaio_inicia

ROTINA='select privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_contestacoes();'

# $1 e $2: vence em no máximo $1 e a mais de $2. $3: a data do envio confirmado, ou null.
monta() {
  banco_novo
  tem_a_410000 || { echo "✗ a origem não tem a 20261225410000" >&2; exit 1; }
  retirada "$1" "$2" "$3" >/dev/null || exit 1
}
# O roteiro inteiro menos o commit, que o ensaio dá quando quiser.
troca() { sed -e '/^commit;$/d' "$VOLTA" >&4; manda b "select 'feito';"; }
rotina() { manda a 'begin;'; manda a "$ROTINA"; manda a "select 'feito';"; }
voltou() {
  [ "$(psql1 -c "select pg_get_functiondef('privado.vigiar_contestacoes()'::regprocedure) like '%set aviso_de_apagamento_em = v_agora%'")" = t ]
}

# 1 e 2. Retirada esperando a confirmação, perto de vencer ou a um dia da janela: recusa e nada muda.
for faixa in '3 days/0' '7 days 18 hours/7 days'; do
  prazo=${faixa%/*}
  monta "$prazo" "${faixa#*/}" null
  abre b; troca; espera b 1
  if vivo b; then manda b 'rollback;'; fi
  fecha b
  nome="esperando a confirmação, faltando $prazo, recusa"
  if [ "$saida_b" != 0 ] && grep -q 'esperando a confirmação' "$T/b.out" && ! voltou
  then ok "$nome"; else ruim "$nome" "saída=$saida_b"; fi
done

# 3. Confirmada: volta.
monta '3 days' '0' 'now()'
abre b; troca; espera b 1; manda b 'commit;'; fecha b
nome='sem retirada esperando, volta'
if [ "$saida_b" = 0 ] && voltou; then ok "$nome"; else ruim "$nome" "saída=$saida_b"; fi

# 4. A rotina em andamento: a volta espera ela terminar.
monta '3 days' '0' 'now()'
abre a; rotina; espera a 1
abre b; troca; parou_em b 1; t=$TRAVA
manda a 'commit;'; fecha a
espera b 1; manda b 'commit;'; fecha b
nome='espera a rotina em andamento'
if [ "$t" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] && voltou
then ok "$nome"; else ruim "$nome" "trava=${t:-nenhuma} saídas=$saida_a,$saida_b"; fi

# 5. A rotina começou e ainda não chegou no registro.
monta '3 days' '0' 'now()'
abre c; manda c 'begin;'; manda c 'lock table privado.contestacao_da_retirada in access exclusive mode;'; manda c "select 'feito';"; espera c 1
abre a; rotina; parou_em a 1; ta=$TRAVA
abre b; troca; parou_em b 1; t=$TRAVA
manda c 'commit;'; fecha c
espera a 1; manda a 'commit;'; fecha a
espera b 1; manda b 'commit;'; fecha b
nome='espera a rotina que ainda não chegou no registro'
if [ "$ta" = privado.contestacao_da_retirada ] && [ "$t" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] &&
   [ "$saida_c" = 0 ] && voltou
then ok "$nome"; else ruim "$nome" "travas=${ta:-nenhuma}/${t:-nenhuma} saídas=$saida_a,$saida_b"; fi

# 6. Ordem inversa: a volta presa primeiro; a rotina espera e segue depois do commit.
monta '3 days' '0' 'now()'
abre b; troca; espera b 1
abre a; rotina; parou_em a 1; ta=$TRAVA
manda b 'commit;'; fecha b
espera a 1; manda a 'commit;'; fecha a
nome='rotina que chega durante a volta'
if [ "$ta" = privado.guarda_menor ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] && voltou
then ok "$nome"; else ruim "$nome" "trava=${ta:-nenhuma} saídas=$saida_a,$saida_b"; fi

exit "$falha"
