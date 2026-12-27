#!/usr/bin/env bash
# Desligar a denúncia urgente com alguém segurando a chave ou a limpeza (20261225388000). Cada caso usa conexões de verdade:
#   1. quem publica solta a chave em 2,5 s: desligar tenta de novo e consegue;
#   2. ninguém solta: desligar desiste em poucos segundos, com `chave_ocupada`, e não fica pendurado;
#   3. a limpeza está presa e a sessão tem 1,5 s: a chave desliga e fica gravada, e a limpeza roda depois.
# Uso: [DB_CONTAINER=…] ./scripts/corrida-desligar-denuncia-urgente.sh   (só banco local)
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
um() { psql -c "$1" </dev/null; }
falhas=0
certo() { if [ "$2" = "$3" ]; then echo "✓ $1"; else echo "✗ $1: $2 (queria $3)" >&2; falhas=$((falhas + 1)); fi; }
antes=$(um "select ligada from privado.denuncia_urgente_chave") || { echo "sem banco local em $DB" >&2; exit 2; }
MIDIA=$(um "select gen_random_uuid()")
limpar() {
  wait
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou" >&2
delete from privado.foto_em_espera where midia_id = '$MIDIA';
delete from privado.midia where id = '$MIDIA';
delete from public.usuario where id = '$MIDIA';
delete from privado.denuncia_urgente_limpeza;
update privado.denuncia_urgente_chave set ligada = '$antes';
SQL
}
trap limpar EXIT
ligada() { um "select ligada from privado.denuncia_urgente_chave"; }
ligar() { um "update privado.denuncia_urgente_chave set ligada = true; delete from privado.denuncia_urgente_limpeza" >/dev/null; }
segurar() { um "begin; select privado.reenvio_ligado_travado(); select pg_sleep($1); commit" >/dev/null 2>&1 & sleep 0.5; }
desligar() { um "$1 select privado.mudar_denuncia_urgente(false, 'corrida de desligar')" 2>&1; }

ligar; segurar 3
desligar "" >/dev/null
certo "a chave se solta no meio: desliga na nova tentativa" "$(ligada)" f
wait

ligar; segurar 12
inicio=$SECONDS
saida=$(desligar "set statement_timeout = '10s';")
certo "ninguém solta: responde chave_ocupada" "$(grep -c chave_ocupada <<<"$saida")" 1
certo "e responde em menos de 9 segundos" "$((SECONDS - inicio < 9))" 1
certo "e diz a verdade: continua ligada" "$(ligada)" t
wait

# A foto que esperava está presa por outra sessão: é nela que a limpeza para.
um "insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values ('$MIDIA', 'profissional', 'Conta Sintética', '$MIDIA@frila.test', '1990-01-01', '2026-11-13', now());
    insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
    values ('$MIDIA', '$MIDIA', 'profissional', 'foto_perfil', 'perfil/$MIDIA.jpg', 'image/jpeg', 1000, 'aprovada');
    insert into privado.foto_em_espera (midia_id) values ('$MIDIA')" >/dev/null || falhas=$((falhas + 1))
ligar
um "begin; select 1 from privado.foto_em_espera where midia_id = '$MIDIA' for update; select pg_sleep(6); commit" >/dev/null 2>&1 & sleep 0.5
saida=$(desligar "set statement_timeout = '1500ms';")
certo "limpeza presa e sessão curta: desliga sem erro" "$(grep -c ERROR <<<"$saida")" 0
certo "e fica gravado" "$(ligada)" f
um "select privado.limpar_depois_de_desligar()" >/dev/null 2>&1
certo "a limpeza que não consegue deixa o pedido" "$(um 'select count(*) from privado.denuncia_urgente_limpeza')" 1
wait
certo "e na vez seguinte limpa" "$(um 'select privado.limpar_depois_de_desligar()')$(um "select count(*) from privado.foto_em_espera where midia_id = '$MIDIA'")" t0
exit $((falhas > 0))
