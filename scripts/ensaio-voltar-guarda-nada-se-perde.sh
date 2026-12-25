#!/usr/bin/env bash
# Ensaio da volta da 20261224255000 (cartão 36, guarda-nada-se-perde).
#
# Parte do banco COMPLETO (todas as migrações aplicadas), faz a volta e a ida de novo e compara o banco inteiro com o começo:
# definições, atributos, permissões, comentários e o conteúdo das tabelas. O que veio depois e mexe no mesmo lugar é voltado
# antes e reaplicado no fim. Tudo numa transação DESFEITA: o banco sai como entrou.
#
# Rode quando qualquer migração mexer nas funções que a 255000 toca: se a volta não couber mais, ela PARA, e o ensaio mostra onde.
#
# Uso: ./scripts/ensaio-voltar-guarda-nada-se-perde.sh <container_do_banco> <banco>
# Exemplo (banco de apoio local): ./scripts/ensaio-voltar-guarda-nada-se-perde.sh supabase_db_frila-backend ce1
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
DB="${2:?informe o banco (com todas as migrações aplicadas)}"
IDA="supabase/migrations/20261224255000_guarda_nada_se_perde.sql"
VOLTA="supabase/operacao/voltar-guarda-nada-se-perde.sql"

# O que veio depois da 255000 e a volta dela não pode atropelar: "ida|volta", na ordem em que se aplica. Cada par só entra se a
# migração está neste repositório. Migração nova que mexa nas mesmas funções entra aqui, com a volta dela.
DEPOIS=(
  "supabase/migrations/20261225120000_ordem_sobre_a_vaga_prende_a_ocorrencia.sql|supabase/operacao/voltar-ordem-sobre-a-vaga-prende-a-ocorrencia.sql"
  "supabase/migrations/20261225130000_guarda_corte_e_conferencia_atrasada.sql|supabase/operacao/voltar-guarda-corte-e-conferencia-atrasada.sql"
)
pares=()
for par in "${DEPOIS[@]}"; do
  [ -f "${par%%|*}" ] && pares+=("$par")
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Um arquivo com BEGIN, COMMIT ou ROLLBACK solto sairia da transação do ensaio e gravaria no banco.
arquivos=("$IDA" "$VOLTA")
for par in ${pares[@]+"${pares[@]}"}; do arquivos+=("${par%%|*}" "${par##*|}"); done
if grep -inE '^[[:space:]]*(begin|commit|rollback|end)([[:space:]]+(transaction|work))?[[:space:]]*;' "${arquivos[@]}" >"$TMP/transacao.txt"; then
  # `end;` dentro de um corpo PL/pgSQL é o fim de um bloco, e não da transação.
  if grep -vE ':[[:space:]]*end[[:space:]]*;' "$TMP/transacao.txt"; then
    echo "✗ há comando de transação num arquivo do ensaio. Nada foi rodado."
    exit 1
  fi
fi

# O retrato do banco: uma linha por objeto. Criado como visão temporária, é lido de novo a cada momento.
retrato_sql() {
  cat <<'SQL'
create temp view retrato as
with esquema as (select oid, nspname from pg_namespace where nspname in ('public', 'privado', 'metrica', 'requisicao'))
select 'funcao ' || e.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as objeto,
       pg_get_functiondef(p.oid) || ' dono=' || pg_get_userbyid(p.proowner) || ' acesso=' || coalesce(p.proacl::text, '-')
       || ' nota=' || coalesce(obj_description(p.oid, 'pg_proc'), '-') as definicao
  from pg_proc p join esquema e on e.oid = p.pronamespace where p.prokind in ('f', 'p')
union all
select 'relacao ' || e.nspname || '.' || c.relname,
       c.relkind::text || ' rls=' || c.relrowsecurity || '/' || c.relforcerowsecurity || ' dono=' || pg_get_userbyid(c.relowner)
       || ' acesso=' || coalesce(c.relacl::text, '-') || ' nota=' || coalesce(obj_description(c.oid, 'pg_class'), '-')
       || coalesce(' visao=' || case when c.relkind in ('v', 'm') then pg_get_viewdef(c.oid) end, '')
  from pg_class c join esquema e on e.oid = c.relnamespace where c.relkind in ('r', 'p', 'v', 'm', 'S', 'f')
union all
select 'coluna ' || e.nspname || '.' || c.relname || '.' || a.attname,
       format_type(a.atttypid, a.atttypmod) || ' notnull=' || a.attnotnull || ' padrao=' || coalesce(pg_get_expr(d.adbin, d.adrelid), '-')
       || ' identidade=' || a.attidentity::text || ' gerada=' || a.attgenerated::text || ' acesso=' || coalesce(a.attacl::text, '-')
       || ' nota=' || coalesce(col_description(c.oid, a.attnum), '-')
  from pg_attribute a join pg_class c on c.oid = a.attrelid join esquema e on e.oid = c.relnamespace
  left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
 where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v', 'm', 'f')
union all
select 'restricao ' || e.nspname || '.' || coalesce(c.relname, '-') || '.' || k.conname, pg_get_constraintdef(k.oid) || ' validada=' || k.convalidated
  from pg_constraint k join esquema e on e.oid = k.connamespace left join pg_class c on c.oid = k.conrelid
union all
select 'indice ' || e.nspname || '.' || i.relname, pg_get_indexdef(i.oid)
  from pg_index x join pg_class i on i.oid = x.indexrelid join esquema e on e.oid = i.relnamespace
union all
select 'gatilho ' || e.nspname || '.' || c.relname || '.' || t.tgname, pg_get_triggerdef(t.oid) || ' ligado=' || t.tgenabled::text
  from pg_trigger t join pg_class c on c.oid = t.tgrelid join esquema e on e.oid = c.relnamespace where not t.tgisinternal
union all
select 'politica ' || schemaname || '.' || tablename || '.' || policyname, concat_ws(' ', permissive, roles::text, cmd, qual, with_check)
  from pg_policies where schemaname in (select nspname from esquema)
union all
select 'tipo ' || e.nspname || '.' || t.typname,
       coalesce((select string_agg(l.enumlabel, ',' order by l.enumsortorder) from pg_enum l where l.enumtypid = t.oid), t.typtype::text)
  from pg_type t join esquema e on e.oid = t.typnamespace where t.typtype in ('e', 'd')
union all
select 'dados ' || e.nspname || '.' || c.relname,
       query_to_xml(format('select count(*) as linhas, md5(coalesce(string_agg(to_jsonb(t)::text, chr(10) order by to_jsonb(t)::text), %L)) as resumo from %s t',
                           '', c.oid::regclass), false, true, '')::text
  from pg_class c join esquema e on e.oid = c.relnamespace where c.relkind = 'r';
SQL
}

momento() { # nome -> guarda o retrato de agora
  printf "create temp table retrato_%s as select * from retrato;\n" "$1"
}

arquivo() { # o arquivo, sem o create extension pg_cron (bancos de apoio usam stub), e um aviso de onde se está
  printf '\\echo PASSO %s\n' "$1"
  sed -E 's/^[[:space:]]*create extension (if not exists )?"?pg_cron"?[^;]*;//I' "$1"
  printf '\n'
}

{
  echo "begin;"
  retrato_sql
  momento antes
  for ((i = ${#pares[@]} - 1; i >= 0; i--)); do arquivo "${pares[$i]##*|}"; done
  arquivo "$VOLTA"
  momento voltado
  cat <<'SQL'
do $confere$
begin
  if to_regclass('privado.guarda_pendente') is not null then
    raise exception 'a volta parou no meio do caminho (há pendência ou cópia que a segura): o ensaio pede um banco sem elas';
  end if;
end $confere$;
SQL
  arquivo "$IDA"
  for par in ${pares[@]+"${pares[@]}"}; do arquivo "${par%%|*}"; done
  momento depois
  cat <<'SQL'
select 'MUDOU_NA_VOLTA ' || count(*) from (select * from retrato_antes except select * from retrato_voltado) x;
select 'OBJETOS ' || count(*) from retrato_antes;
select 'ANTES ' || objeto || ' :: ' || replace(definicao, chr(10), '\n') from retrato_antes order by objeto, definicao;
select 'DEPOIS ' || objeto || ' :: ' || replace(definicao, chr(10), '\n') from retrato_depois order by objeto, definicao;
rollback;
SQL
} >"$TMP/ensaio.sql"

echo "1/3  ida e volta no banco completo (${#pares[@]} migração(ões) posterior(es) voltada(s) e reaplicada(s)), em transação desfeita"
if ! docker exec -i "$C" psql -U postgres -d "$DB" -X -q -At -v ON_ERROR_STOP=1 <"$TMP/ensaio.sql" >"$TMP/saida.txt" 2>"$TMP/erro.txt"; then
  echo "✗ PAROU em: $(grep '^PASSO' "$TMP/saida.txt" | tail -1 | cut -c7-)"
  grep -v '^psql:<stdin>:[0-9]*: \(NOTICE\|WARNING\)' "$TMP/erro.txt" | head -8
  exit 1
fi

echo "2/3  a volta mudou o banco?"
mudou=$(sed -n 's/^MUDOU_NA_VOLTA //p' "$TMP/saida.txt")
objetos=$(sed -n 's/^OBJETOS //p' "$TMP/saida.txt")
if [ "${mudou:-0}" -eq 0 ] || [ "${objetos:-0}" -lt 500 ]; then
  echo "✗ o ensaio não mediu: a volta mudou ${mudou:-nada} objetos de ${objetos:-nenhum} no retrato."
  exit 1
fi
echo "     sim: $mudou objetos diferentes depois dela, de $objetos no retrato"

echo "3/3  depois da ida, o banco é o do começo?"
sed -n 's/^ANTES //p' "$TMP/saida.txt" >"$TMP/antes.txt"
sed -n 's/^DEPOIS //p' "$TMP/saida.txt" >"$TMP/depois.txt"
if diff "$TMP/antes.txt" "$TMP/depois.txt" >"$TMP/diff.txt"; then
  echo "✓ volta + ida devolveu o banco inteiro ao começo ($objetos objetos idênticos). Nada foi gravado."
else
  echo "✗ o banco NÃO voltou ao começo. Diferenças (< antes, > depois):"
  grep '^[<>]' "$TMP/diff.txt" | cut -c1-240
  exit 1
fi
