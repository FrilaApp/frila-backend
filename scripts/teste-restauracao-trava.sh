#!/usr/bin/env bash
# Prova o contorno de `SEM_TRAVA` do restauracao-real.sh com um pacote sintético: uma linha que venceu numa trava presa à
# data. Sem a variável a restauração tem de falhar inteira e dizer o nome da trava; com ela, restaurar tudo.
# Precisa de Docker, age e pg_restore 17 ou mais novo. Não usa banco de ninguém. Uso: ./scripts/teste-restauracao-trava.sh
set -Eeuo pipefail
umask 077
cd "$(dirname "$0")/.."
export IMAGEM="${IMAGEM:-public.ecr.aws/supabase/postgres:17.6.1.075}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/frila-teste-trava.XXXXXX"); C="frila-teste-trava-$$"
# shellcheck disable=SC2329 # chamada pelo trap (mais abaixo é redefinida para os dois contêineres)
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
SQL
docker exec "$C" pg_dump -h localhost -U supabase_admin -d origem --format=custom > "$tmp/comum.dump"
P -d origem >/dev/null <<'SQL'
-- o dia passou: a trava continua igual e validada no catálogo, e a linha ficou para trás
alter table public.agenda_de_teste drop constraint agenda_de_teste_ate_check;
-- o campo tem a palavra ERROR de propósito: nem assim a linha pode aparecer na saída
insert into public.agenda_de_teste values (1, 'ERROR campo-inventado-9f3', current_date - 1);
alter table public.agenda_de_teste add constraint agenda_de_teste_ate_check check (ate is null or ate >= current_date) not valid;
update pg_constraint set convalidated = true where conname = 'agenda_de_teste_ate_check';
SQL
docker exec "$C" pg_dump -h localhost -U supabase_admin -d origem --format=custom > "$tmp/banco.dump"
# uma segunda trava vencida, para o caso de ela só aparecer depois de a estrutura já estar no destino
P -d origem >/dev/null <<'SQL'
create table public.zz_de_teste (id int primary key, ate date);
insert into public.zz_de_teste values (1, current_date - 1);
alter table public.zz_de_teste add constraint zz_de_teste_ate_check check (ate >= current_date) not valid;
update pg_constraint set convalidated = true where conname = 'zz_de_teste_ate_check';
SQL
docker exec "$C" pg_dump -h localhost -U supabase_admin -d origem --format=custom > "$tmp/duas.dump"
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

# A trava só é sugerida se for da própria tabela do erro.
rc_esquema() { printf 'CREATE TABLE public.a (\n    CONSTRAINT t_check CHECK (true)\n);\nCREATE TABLE public.b (\n    x int\n);\n'; }
# shellcheck source=/dev/null
. scripts/restauracao-comum.sh
[ "$(tabela_da_trava a t_check)" = public.a ] && [ -z "$(tabela_da_trava b t_check)" ] || falhar "sugeriu trava de outra tabela"
echo "ok: só sugere a trava da própria tabela"

# restaurar-em-destino.sh, contra um Postgres em contêiner com a porta só em 127.0.0.1.
D="frila-teste-destino-$$"; PW=$(openssl rand -hex 24); mkdir "$tmp/abertas"
limpar() { docker rm -f "$C" "$D" >/dev/null 2>&1 || true; rm -rf -- "${tmp:?}"; }
empacotar() { local n=$1; cp "$2" "$tmp/banco.dump"; echo "$3" > "$tmp/extensoes.sql"
  tar -cf "$tmp/$n.tar" -C "$tmp" formato.txt banco.dump extensoes.sql; age -r "$destinatario" -o "$tmp/$n.tar.age" "$tmp/$n.tar"; }
cp "$tmp/banco.dump" "$tmp/trava.dump"
CAB="SET DateStyle = 'ISO'; SET IntervalStyle = 'postgres'; SET client_encoding = 'UTF8';"   # a 1ª linha do backup-logico.sh
limpa_e_copia() { printf '%s\nTRUNCATE ONLY %s; COPY %s (%s) FROM stdin;\n%s\n\\.\n' "$CAB" "$1" "$1" "$2" "$3"; }
empacotar comum "$tmp/comum.dump" "$CAB"; empacotar trava "$tmp/trava.dump" "$CAB"; empacotar duas "$tmp/duas.dump" "$CAB"
empacotar suplemento "$tmp/comum.dump" "$(limpa_e_copia public.nao_existe x 1)"
empacotar fila "$tmp/comum.dump" "$(limpa_e_copia pgmq.meta queue_name fila_de_teste)"
empacotar solto "$tmp/comum.dump" "$CAB
drop table public.agenda_de_teste;"
docker run -d --name "$D" -p 127.0.0.1::5432 -e POSTGRES_PASSWORD="$PW" "$IMAGEM" >/dev/null
until grep -q 'init process complete' < <(docker logs "$D" 2>&1); do sleep 1; done
until docker exec "$D" pg_isready -q -h localhost -U supabase_admin; do sleep 1; done
porta=$(docker port "$D" 5432 | head -1); porta=${porta##*:}
for b in d1 d2 d3 d4 d5 d6; do docker exec "$D" psql -X -q -h localhost -U supabase_admin -d postgres -c "create database $b template template0" >/dev/null; done
destino() { # $1 pacote, $2 banco, $3 código esperado (0 ou outro), $4 trecho que tem de aparecer
  local codigo=0
  DESTINO_DESCARTAVEL="${DESCARTAVEL-local}" RESTORE_DB_URL="postgresql://supabase_admin:${PW}@127.0.0.1:${porta}/$2" ARQUIVO_CIFRADO="$tmp/$1.tar.age" CHAVE_PRIVADA="$tmp/chave" \
    TMPDIR="$tmp/abertas" ./scripts/restaurar-em-destino.sh > "$tmp/destino.log" 2>&1 || codigo=$?
  { [ "$3" = 0 ] && [ "$codigo" = 0 ]; } || { [ "$3" != 0 ] && [ "$codigo" != 0 ] && ! grep -q '^OK: restaurado' "$tmp/destino.log"; } \
    || { cat "$tmp/destino.log"; falhar "$1 em $2: saiu $codigo"; }
  grep -qF -- "$4" "$tmp/destino.log" || { cat "$tmp/destino.log"; falhar "$1 em $2: faltou '$4'"; }
  ! grep -qE "campo-inventado|$PW" "$tmp/destino.log" || falhar "$1 em $2: mostrou dado ou senha"
  [ -z "$(ls -A "$tmp/abertas")" ] || falhar "$1 em $2: sobrou cópia aberta"
  echo "ok: destino, $1 em $2: saída $codigo, $(grep -m1 -E '^OK|ERRO' "$tmp/destino.log" | cut -c1-110)"
}
destino comum d1 0 'OK: restaurado'
destino trava d2 1 'SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check"'
SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check" destino trava d2 0 'OK: restaurado'
destino suplemento d3 1 'o suplemento falhou'
destino comum d1 1 'o destino não está vazio'
SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check" destino duas d4 1 \
  'SEM_TRAVA="public.agenda_de_teste:agenda_de_teste_ate_check public.zz_de_teste:zz_de_teste_ate_check"'
grep -q 'DESCARTE este destino' "$tmp/destino.log" || falhar "a segunda trava não mandou descartar o destino"
DESCARTAVEL='' destino comum d5 1 'DESTINO_DESCARTAVEL'
DESCARTAVEL=abcdefghijklmnopqrst destino comum d5 1 'não bate com a referência'
destino solto d5 1 'não tem o formato'
# extensão ligada e vazia é destino novo; uma linha só em pgmq.meta (nada em public nem em conta) já não é
ligar_pgmq() { docker exec "$D" psql -X -q -h localhost -U supabase_admin -d "$1" -v ON_ERROR_STOP=1 -c 'create extension pgmq cascade' >/dev/null; }
ligar_pgmq d6; destino comum d6 0 'OK: restaurado'
ligar_pgmq d5
docker exec "$D" psql -X -q -h localhost -U supabase_admin -d d5 -v ON_ERROR_STOP=1 -c "insert into pgmq.meta (queue_name, is_partitioned, is_unlogged) values ('fila_de_teste', false, false)" >/dev/null
destino fila d5 1 'há linha em pgmq.meta'
[ "$(docker exec "$D" psql -X -qAt -h localhost -U supabase_admin -d d5 -c "select count(*) from pgmq.meta")" = 1 ] || falhar "o destino recusado foi mexido"
for ref in jcobftbhbqdikratzizz hbjkkcenbudiezmamiak; do
  saida=$(DESTINO_DESCARTAVEL="$ref" RESTORE_DB_URL="postgresql://postgres.$ref:x@127.0.0.1:1/postgres" ARQUIVO_CIFRADO="$tmp/comum.tar.age" CHAVE_PRIVADA="$tmp/chave" ./scripts/restaurar-em-destino.sh 2>&1) && falhar "aceitou o projeto $ref"
  grep -q 'projeto do time ou o de produção' <<<"$saida" || falhar "recusou o projeto por outro motivo"
done
echo "ok: recusa o projeto do time e o de produção antes de conectar"
