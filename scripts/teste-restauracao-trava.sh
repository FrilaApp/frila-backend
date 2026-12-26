#!/usr/bin/env bash
# Prova o contorno de `SEM_TRAVA` do restauracao-real.sh com um pacote sintético: uma linha que venceu numa trava presa à
# data. Sem a variável a restauração tem de falhar inteira e dizer o nome da trava; com ela, restaurar tudo.
# Precisa de Docker, age e pg_restore 17 ou mais novo. Não usa banco de ninguém. Uso: ./scripts/teste-restauracao-trava.sh
set -Eeuo pipefail
umask 077
cd "$(dirname "$0")/.."
export IMAGEM="${IMAGEM:-public.ecr.aws/supabase/postgres:17.6.1.075}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/frila-teste-trava.XXXXXX"); C="frila-teste-trava-$$"
limpar() { docker rm -f "$C" >/dev/null 2>&1 || true; rm -rf -- "${tmp:?}"; }
trap limpar EXIT
falhar() { echo "FALHOU: $*" >&2; exit 1; }

age-keygen -o "$tmp/chave" 2>/dev/null
destinatario=$(age-keygen -y "$tmp/chave")
docker run -d --name "$C" --network none -e POSTGRES_PASSWORD="$(openssl rand -hex 24)" "$IMAGEM" >/dev/null
until grep -q 'init process complete' < <(docker logs "$C" 2>&1); do sleep 1; done
until docker exec "$C" pg_isready -q -h localhost -U supabase_admin; do sleep 1; done
P() { docker exec -i "$C" psql -X -q -h localhost -U supabase_admin -v ON_ERROR_STOP=1 "$@"; }
P -d postgres -c 'create database origem template template0'
P -d origem >/dev/null <<'SQL'
create table public.agenda_de_teste (id int primary key, obs text, ate date constraint agenda_de_teste_ate_check check (ate is null or ate >= current_date));
create table public.outra_de_teste (id int primary key);
insert into public.outra_de_teste select generate_series(1, 5);
-- o dia passou: a trava continua igual e validada no catálogo, e a linha ficou para trás
alter table public.agenda_de_teste drop constraint agenda_de_teste_ate_check;
-- o campo tem a palavra ERROR de propósito: nem assim a linha pode aparecer na saída
insert into public.agenda_de_teste values (1, 'ERROR campo-inventado-9f3', current_date - 1);
alter table public.agenda_de_teste add constraint agenda_de_teste_ate_check check (ate is null or ate >= current_date) not valid;
update pg_constraint set convalidated = true where conname = 'agenda_de_teste_ate_check';
SQL
docker exec "$C" pg_dump -h localhost -U supabase_admin -d origem --format=custom > "$tmp/banco.dump"
: > "$tmp/extensoes.sql"
echo frila-backup-v2 > "$tmp/formato.txt"
tar -cf "$tmp/pacote.tar" -C "$tmp" formato.txt banco.dump extensoes.sql
age -r "$destinatario" -o "$tmp/pacote.tar.age" "$tmp/pacote.tar"
docker rm -f "$C" >/dev/null

SCRIPT="${SCRIPT:-./scripts/restauracao-real.sh}"
rodar() { ARQUIVO_CIFRADO="$tmp/pacote.tar.age" CHAVE_PRIVADA="$tmp/chave" SAIDA="$tmp/$1" "$SCRIPT" > "$tmp/$1.log" 2>&1; }

if SEM_TRAVA="" rodar sem; then falhar "sem SEM_TRAVA a restauração passou"; fi
grep -q 'SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check"' "$tmp/sem.log" || { cat "$tmp/sem.log"; falhar "não disse como rodar de novo"; }
echo "ok: sem SEM_TRAVA falha inteira e diz o nome da trava"
if grep -q 'campo-inventado' "$tmp/sem.log"; then falhar "a saída mostrou o conteúdo da linha recusada"; fi
echo "ok: a linha recusada não aparece na saída"

SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check" rodar com || { cat "$tmp/com.log"; falhar "com SEM_TRAVA não restaurou"; }
grep -q '^OK: restaurado igual ao pacote' "$tmp/com.log" || { cat "$tmp/com.log"; falhar "as contagens não bateram"; }
awk -F '\t' '$1 == "public.agenda_de_teste" && $3 == 1 { a = 1 } $1 == "public.outra_de_teste" && $3 == 5 { b = 1 } END { exit !(a && b) }' \
  "$tmp/com/comparacao.tsv" || falhar "faltou linha no restaurado"
echo "ok: com SEM_TRAVA restaura as duas tabelas, com a linha vencida"
