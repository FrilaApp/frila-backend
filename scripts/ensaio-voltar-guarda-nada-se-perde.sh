#!/usr/bin/env bash
# Ensaio da volta da 20261224255000 (cartão 36, guarda-nada-se-perde).
#
# Prova que ida + volta devolve o banco EXATAMENTE ao estado da develop (sem o #831), inclusive a rotina
# diária com os passos de todos os PRs na mesma ordem. Rode quando QUALQUER PR mexer nas funções que a
# 255000 toca (executar_retencao_diaria, operacao_identificar_vaga/ler_guarda/marcar_ordem/encerrar_ordem,
# minhas_chamadas, detalhe_chamada, verificar_saude e as seis reescritas inteiras): se a âncora de uma
# substituição deixar de existir, a volta PARA, e este ensaio mostra isso.
#
# Uso: ./scripts/ensaio-voltar-guarda-nada-se-perde.sh <container_do_banco> <banco>
#   <banco> precisa estar com a develop aplicada e SEM a 20261224255000 (sem o #831).
# Exemplo (banco de apoio local): ./scripts/ensaio-voltar-guarda-nada-se-perde.sh supabase_db_frila-backend ce1
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
DB="${2:?informe o banco (com a develop aplicada, sem a 255000)}"
IDA="supabase/migrations/20261224255000_guarda_nada_se_perde.sql"
VOLTA="supabase/operacao/voltar-guarda-nada-se-perde.sql"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Retrato: a definição das 14 funções que a 255000 toca, mais os objetos que ela cria/altera.
snap() {
  docker exec -i "$C" psql -U postgres -d "$DB" -X -tA -f /dev/stdin > "$1" 2>&1 <<'SQL'
select pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where (n.nspname, p.proname) in
   (('privado','executar_retencao_diaria'),('privado','operacao_identificar_vaga'),('privado','operacao_ler_guarda'),
    ('privado','operacao_marcar_ordem'),('privado','operacao_encerrar_ordem'),('public','minhas_chamadas'),
    ('public','detalhe_chamada'),('privado','verificar_saude'),('privado','guardar_se_em_apuracao'),
    ('privado','guardar_foto_da_ordem'),('privado','casos_que_prendem'),('privado','ordens_que_prendem'),
    ('privado','operacao_casos_da_guarda'),('privado','operacao_conferir_guarda'))
 order by n.nspname, p.proname, pg_get_function_identity_arguments(p.oid);
select '# guarda_pendente: ' || (to_regclass('privado.guarda_pendente') is not null)::text;
select '# origem_check: ' || coalesce((select pg_get_constraintdef(oid) from pg_constraint where conname = 'guarda_da_apuracao_origem_check'), '(sem)');
select '# colunas_conferencia: ' || string_agg(attname, ',' order by attname)
  from pg_attribute where attrelid = 'privado.guarda_da_apuracao_conferencia'::regclass and attnum > 0 and not attisdropped;
SQL
}

aplica() { # arquivo -> aplica, tirando o create extension pg_cron (bancos de apoio usam stub)
  sed -E 's/^[[:space:]]*create extension (if not exists )?"?pg_cron"?[^;]*;//I' "$1" \
    | docker exec -i "$C" psql -U postgres -d "$DB" -X -q -v ON_ERROR_STOP=1
}

echo "1/4  retrato da develop (antes da ida)"
snap "$TMP/dev.txt"
echo "2/4  aplica a ida (20261224255000)"
aplica "$IDA" > "$TMP/ida.log" 2>&1 || { echo "FALHOU na ida:"; tail -5 "$TMP/ida.log"; exit 1; }
echo "3/4  aplica a volta"
aplica "$VOLTA" > "$TMP/volta.log" 2>&1 || { echo "FALHOU na volta:"; tail -8 "$TMP/volta.log"; exit 1; }
echo "4/4  retrato depois da volta e comparação"
snap "$TMP/volta.txt"

if diff -u "$TMP/dev.txt" "$TMP/volta.txt" > "$TMP/diff.txt"; then
  echo "✓ ida + volta devolveu o banco ao estado da develop (retrato idêntico)."
else
  echo "✗ a volta NÃO devolveu ao estado da develop. Diferença:"
  cat "$TMP/diff.txt"
  exit 1
fi
