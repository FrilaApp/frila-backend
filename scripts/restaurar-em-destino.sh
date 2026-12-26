#!/usr/bin/env bash
# Restaura um pacote v2 (.tar.age) num destino descartável remoto. Só escreve "OK: restaurado" no fim; qualquer falha, também
# no suplemento, sai com erro, com a classe e nunca o texto dele, e apaga a cópia aberta. A conexão vem SÓ do ambiente:
#   read -rsp 'Conexão do destino: ' RESTORE_DB_URL; export RESTORE_DB_URL
#   DESTINO_DESCARTAVEL=<referência do projeto, ou local> ARQUIVO_CIFRADO=… CHAVE_PRIVADA=… [SEM_TRAVA="esquema.tabela:trava …"] ./scripts/restaurar-em-destino.sh
# Antes de escrever, confere que a referência informada é a da conexão e que o destino não tem nada de usuário.
set +x
set -Eeuo pipefail
umask 077
falhar() { echo "ERRO: $1" >&2; exit "${2:-1}"; }
[ $# = 0 ] || falhar "nada na linha de comando: tudo vem do ambiente" 2
: "${DESTINO_DESCARTAVEL:?defina DESTINO_DESCARTAVEL com a referência do projeto de destino (ou local)}" "${ARQUIVO_CIFRADO:?defina ARQUIVO_CIFRADO (.tar.age)}" "${CHAVE_PRIVADA:?defina CHAVE_PRIVADA}" "${RESTORE_DB_URL:?defina RESTORE_DB_URL no ambiente}"
case "$ARQUIVO_CIFRADO" in *.tar.age) ;; *) falhar "só pacote v2 .tar.age" 2 ;; esac
for cmd in age pg_restore psql tar; do command -v "$cmd" >/dev/null || falhar "falta $cmd no PATH" 2; done
versao=$(pg_restore --version | awk '{ print $3 }'); [ "${versao%%.*}" -ge 17 ] || falhar "pg_restore $versao; use o 17 ou mais novo" 2
for v in $(compgen -e); do case "$v" in PG*) unset "$v" ;; esac; done   # nada herdado decide o destino
# shellcheck source=/dev/null
. "$(dirname -- "${BASH_SOURCE[0]}")/pg-sem-senha.sh"
formato='^postgres(ql)?://([A-Za-z0-9._-]+):([^@/?#]+)@([A-Za-z0-9._-]+):([0-9]+)/([A-Za-z0-9_-]+)(\?sslmode=([a-z-]+))?$'
[[ "$RESTORE_DB_URL" =~ $formato ]] || falhar "RESTORE_DB_URL pede postgresql://usuario:senha@host:porta/banco[?sslmode=…] (não é mostrada)" 2
usuario=${BASH_REMATCH[2]}; senha=${BASH_REMATCH[3]}; host=${BASH_REMATCH[4]}; porta=${BASH_REMATCH[5]}; banco=${BASH_REMATCH[6]}; ssl=${BASH_REMATCH[8]}
unset RESTORE_DB_URL
# O projeto do time e o de produção nunca são destino (a referência aparece no host ou no usuário da conexão).
case "$(printf '%s %s' "$usuario" "$host" | tr '[:upper:]' '[:lower:]')" in
  *jcobftbhbqdikratzizz*|*hbjkkcenbudiezmamiak*) falhar "este destino é o projeto do time ou o de produção" 2 ;;
esac
# Identidade positiva: a referência tem de sair da própria conexão (usuário do pooler ou host direto) e ser a informada.
de_usuario=""; de_host=""
[[ "$usuario" =~ \.([a-z]{20})$ ]] && de_usuario=${BASH_REMATCH[1]}
[[ "$host" =~ ^db\.([a-z]{20})\.supabase\.co$ ]] && de_host=${BASH_REMATCH[1]}
[ -z "$de_usuario" ] || [ -z "$de_host" ] || [ "$de_usuario" = "$de_host" ] || falhar "a conexão aponta para duas referências" 2
ref=${de_usuario:-$de_host}
[ -n "$ref" ] || case "$host" in 127.0.0.1|localhost) ref=local ;; *) falhar "não dá para saber de que projeto é esta conexão" 2 ;; esac
[ "$DESTINO_DESCARTAVEL" = "$ref" ] || falhar "DESTINO_DESCARTAVEL não bate com a referência da conexão" 2
[ -n "$ssl" ] || { case "$host" in 127.0.0.1|localhost) ssl=prefer ;; *) ssl=require ;; esac; }
_pg_decodificar "$senha" || falhar "a senha da conexão tem um % inválido" 2

tmp=$(mktemp -d "${TMPDIR:-/tmp}/frila-destino.XXXXXX")
trap 'rm -rf -- "${tmp:?}"' EXIT
trap 'exit 130' INT TERM
# A conexão vai num arquivo de serviço 0600, e não em argumento: o `ps` só mostra "service=destino".
printf '[destino]\nhost=%s\nport=%s\nuser=%s\npassword=%s\ndbname=%s\nsslmode=%s\n' \
  "$host" "$porta" "$usuario" "$_PG_DECODIFICADA" "$banco" "$ssl" > "$tmp/servico"
export PGSERVICEFILE="$tmp/servico" PGSYSCONFDIR=/dev/null
unset senha _PG_DECODIFICADA
# shellcheck source=/dev/null
. "$(dirname -- "${BASH_SOURCE[0]}")/restauracao-comum.sh"
rc_restore() { pg_restore --exit-on-error --single-transaction --no-owner --dbname service=destino "$@" "$tmp/banco.dump" >/dev/null 2>"$tmp/erro"; }
rc_sql() { psql -X -qAt -v ON_ERROR_STOP=1 -d service=destino -c "$1" 2>"$tmp/erro"; }
rc_esquema() { pg_restore --schema-only -f - "$tmp/banco.dump" 2>/dev/null; }
# As tabelas que o suplemento vai limpar, lidas dele mesmo. Linha fora do formato do backup-logico.sh: sai 1.
tabelas_do_suplemento() {
  awk -v q="'" '
    dados { if ($0 == "\\.") dados = 0; next }
    NR == 1 { if ($0 != "SET DateStyle = " q "ISO" q "; SET IntervalStyle = " q "postgres" q "; SET client_encoding = " q "UTF8" q ";") ruim = 1; next }
    /^TRUNCATE ONLY [^;]+; COPY [^;]+ \(.*\) FROM stdin;$/ {
      t = substr($0, 15, index($0, ";") - 15)
      if (t !~ /^("([^"]|"")+"|[a-z_0-9]+)\.("([^"]|"")+"|[a-z_0-9]+)$/ || index($0, "; COPY " t " (") != 15 + length(t)) ruim = 1
      else { print t; dados = 1 }
      next }
    { ruim = 1 }
    END { exit (NR == 0 || ruim || dados) }' "$1"
}

age --decrypt --identity "$CHAVE_PRIVADA" --output "$tmp/pacote" "$ARQUIVO_CIFRADO" >/dev/null 2>&1 || falhar "age não decifrou (chave errada ou arquivo adulterado)"
tar -xf "$tmp/pacote" -C "$tmp" formato.txt banco.dump extensoes.sql 2>/dev/null || falhar "o pacote não tem os três arquivos do formato v2"
[ "$(cat "$tmp/formato.txt")" = frila-backup-v2 ] || falhar "o formato do pacote não é frila-backup-v2"
rm -f -- "$tmp/pacote"
# Nada de usuário além do que um projeto novo traz: só os esquemas da plataforma e os de extensão, sem tabela, visão,
# sequência ou função própria fora dos esquemas da plataforma, e sem linha nas tabelas de dado dela nem em nenhuma que o
# suplemento vá limpar. Na dúvida, recusa.
limpar_tabelas=$(tabelas_do_suplemento "$tmp/extensoes.sql") || falhar "o suplemento não tem o formato do backup-logico.sh"
alheio=$(rc_sql "with da_plataforma as (select unnest(string_to_array('information_schema,auth,storage,realtime,_realtime,graphql,graphql_public,vault,pgsodium,pgsodium_masks,pgbouncer,net,supabase_functions,_analytics,_supavisor', ',')) as nome),
  meus as (select oid, nspname from pg_namespace where nspname !~ '^pg_' and nspname not in (select nome from da_plataforma))
  select string_agg(o, ', ') from (
    select 'o esquema ' || n.nspname as o from meus n
     where n.nspname not in ('public', 'extensions')
       and not exists (select 1 from pg_extension e where e.extnamespace = n.oid)
       and not exists (select 1 from pg_depend d where d.classid = 'pg_namespace'::regclass and d.objid = n.oid and d.deptype = 'e')
    union all select n.nspname || '.' || c.relname from pg_class c join meus n on n.oid = c.relnamespace
     where c.relkind in ('r', 'p', 'v', 'm', 'f', 'S')
       and not exists (select 1 from pg_depend d where d.classid = 'pg_class'::regclass and d.objid = c.oid and d.deptype in ('e', 'a', 'i'))
    union all select 'a função ' || n.nspname || '.' || p.proname from pg_proc p join meus n on n.oid = p.pronamespace
     where not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  ) x") || { sem_o_texto "não li o destino"; exit 1; }
[ -z "$alheio" ] || falhar "o destino não está vazio (há $(cut -c1-120 <<<"$alheio")); use um destino novo"
while IFS= read -r t; do
  [ -n "$t" ] || continue
  lit=${t//\'/\'\'}
  existe=$(rc_sql "select to_regclass('$lit') is not null") || { sem_o_texto "não li o destino"; exit 1; }
  [ "$existe" = t ] || continue
  tem=$(rc_sql "select exists (select 1 from $t)") || { sem_o_texto "não li o destino"; exit 1; }
  [ "$tem" = f ] || falhar "o destino não está vazio (há linha em $t); use um destino novo"
done <<<"auth.users
storage.buckets
storage.objects
vault.secrets
cron.job
$limpar_tabelas"
restaurar_com_travas
psql -X -qAt -v ON_ERROR_STOP=1 --single-transaction -d service=destino -f "$tmp/extensoes.sql" >/dev/null 2>"$tmp/erro" \
  || { sem_o_texto "o suplemento falhou e o destino ficou incompleto (descarte-o)"; exit 1; }
echo "OK: restaurado"
