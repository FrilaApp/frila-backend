#!/usr/bin/env bash
# Desligar e vigiar a denúncia urgente com outra sessão no caminho (20261225388000 e 20261225388500), em conexões de verdade:
#   1. alguém publica e não termina: desligar não espera por ele, nem com a sessão de 1 segundo;
#   2. alguém publica e outro espera para ligar: desligar também não espera, e quem ia ligar não desfaz o desligar;
#   3. a linha da chave está ocupada por 0,5 s: desligar tenta de novo e consegue;
#   4. a limpeza está presa: a chave desliga, o pedido fica, e a limpeza roda depois;
#   5. uma migração segura a lista da equipe: a conferência termina, registra a falha, e o vigia de saúde manda os alertas dele.
# Uso: [DB_CONTAINER=…] ./scripts/corrida-desligar-denuncia-urgente.sh   (só banco local)
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
um() { psql -c "$1" </dev/null; }
falhas=0
certo() { if [ "$2" = "$3" ]; then echo "✓ $1"; else echo "✗ $1: $2 (queria $3)" >&2; falhas=$((falhas + 1)); fi; }
AMBIENTE=$(um "select count(*) from privado.ambiente")
antes=$(um "select ligada from privado.denuncia_urgente_chave") || { echo "sem banco local em $DB" >&2; exit 2; }
MIDIA=$(um "select gen_random_uuid()")
limpar() {
  wait
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou" >&2
delete from privado.foto_em_espera where midia_id = '$MIDIA';
delete from privado.midia where id = '$MIDIA';
delete from public.usuario where id = '$MIDIA';
delete from privado.falha_execucao where origem = 'condicoes_da_denuncia';
update privado.denuncia_urgente_chave set ligada = '$antes', limpeza_pedida_em = null;
SQL
  [ "$AMBIENTE" = 1 ] || um "delete from privado.ambiente" >/dev/null
}
trap limpar EXIT
ligada() { um "select ligada from privado.denuncia_urgente_chave"; }
preparar() { um "update privado.denuncia_urgente_chave set ligada = true, limpeza_pedida_em = null" >/dev/null; }
publicar() { um "begin; select privado.reenvio_ligado_travado(); select pg_sleep($1); commit" >/dev/null 2>&1 & sleep 0.5; }
desligar() { um "set statement_timeout = '$1'; select privado.mudar_denuncia_urgente(false, 'corrida de desligar')" 2>&1; }

preparar; publicar 6; QUEM=$!
saida=$(desligar 1s)
certo "com uma publicação em curso, desliga na hora" "$saida,$(ligada)" "f,f"
certo "e a publicação ainda não tinha terminado" "$(kill -0 "$QUEM" 2>/dev/null && echo sim)" sim
certo "a limpeza espera por ela, e o pedido fica" "$(um 'select privado.limpar_depois_de_desligar()' 2>&1 | grep -c 'lock timeout')$(um 'select limpeza_pedida_em is not null from privado.denuncia_urgente_chave')" 1t
wait

# A conferência é trocada e devolvida na mesma transação: aqui interessa a ordem das travas de quem liga.
ligar() { # [comando antes]
  { echo "${1:-}"; cat <<'SQL'; } | psql 2>&1
begin;
set local lock_timeout = '10s';
do $ligar$
declare v_def text := pg_get_functiondef('privado.falta_para_ligar_denuncia_urgente()'::regprocedure);
begin
  create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable as $f$ select '{}'::text[] $f$;
  perform privado.mudar_denuncia_urgente(true, 'corrida de ligar');
  execute v_def;
end $ligar$;
commit;
SQL
}
SAIDA=$(mktemp)
um "insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do nothing" >/dev/null
FIXO="set frila.agora = '2027-03-01 12:00:00+00';"
COMANDO="select privado.mudar_denuncia_urgente(false, 'corrida de desligar')"
DIRETO="update privado.denuncia_urgente_chave set ligada = false, mudada_em = privado.agora(), limpeza_pedida_em = privado.agora() where unica returning ligada"
no_meio() { # <nome> <relógio> <como desliga>
  um "$2 update privado.denuncia_urgente_chave set ligada = true, mudada_em = privado.agora(), limpeza_pedida_em = null" >/dev/null
  publicar 4
  ligar "$2" > "$SAIDA" & sleep 0.7
  certo "$1: quem espera para ligar está na fila" "$(um "select count(*) from pg_locks where locktype = 'advisory' and not granted")" 1
  certo "$1: com alguém publicando e outro esperando para ligar, desliga na hora" "$(um "$2 set statement_timeout = '1s'; $3" 2>&1),$(ligada)" "f,f"
  wait
  certo "$1: quem esperava é recusado, a chave fica desligada e o pedido de limpeza também fica" \
    "$(grep -c chave_mudou "$SAIDA"),$(um 'select ligada, limpeza_pedida_em is not null from privado.denuncia_urgente_chave')" "1,f|t"
}
no_meio "relógio andando" "" "$COMANDO"
no_meio "relógio parado" "$FIXO" "$COMANDO"
no_meio "relógio parado, saída de emergência" "$FIXO" "$DIRETO"
publicar 1.5; ligar > "$SAIDA"
certo "sem ninguém desligar no meio, quem esperou liga" "$(grep -c ERROR "$SAIDA"),$(ligada)" "0,t"
wait; rm -f "$SAIDA"

preparar
um "begin; update privado.denuncia_urgente_chave set motivo = motivo; select pg_sleep(1); commit" >/dev/null 2>&1 & sleep 0.5
saida=$(desligar 5s)
certo "com a linha da chave ocupada por meio segundo, tenta de novo e consegue" "$(grep -c '^f$' <<<"$saida")$(grep -q 'tentativa 1 de 5' <<<"$saida" && echo repetiu),$(ligada)" "1repetiu,f"
wait

# A foto que esperava está presa por outra sessão, com a tabela inteira: é nela que a limpeza para.
um "insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
    values ('$MIDIA', 'profissional', 'Conta Sintética', '$MIDIA@frila.test', '1990-01-01', '2026-11-13', now());
    insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
    values ('$MIDIA', '$MIDIA', 'profissional', 'foto_perfil', 'perfil/$MIDIA.jpg', 'image/jpeg', 1000, 'aprovada');
    insert into privado.foto_em_espera (midia_id) values ('$MIDIA')" >/dev/null || falhas=$((falhas + 1))
preparar
um "begin; lock table privado.foto_em_espera in access exclusive mode; select pg_sleep(5); commit" >/dev/null 2>&1 & sleep 0.5
saida=$(desligar 500ms)
certo "com a limpeza presa e a sessão de meio segundo, desliga" "$saida,$(ligada)" "f,f"
um "select privado.limpar_depois_de_desligar()" >/dev/null 2>&1
certo "a limpeza que não consegue deixa o pedido" "$(um 'select limpeza_pedida_em is not null from privado.denuncia_urgente_chave')" t
wait
certo "e na vez seguinte limpa" "$(um 'select privado.limpar_depois_de_desligar()')$(um "select count(*) from privado.foto_em_espera where midia_id = '$MIDIA'")$(um 'select limpeza_pedida_em is null from privado.denuncia_urgente_chave')" t0t

preparar
um "delete from privado.falha_execucao where origem = 'condicoes_da_denuncia'" >/dev/null
um "begin; lock table privado.conta_equipe in access exclusive mode; select pg_sleep(9); commit" >/dev/null 2>&1 & sleep 0.5; QUEM=$!
saida=$(um "set statement_timeout = '3s'; select privado.vigiar_denuncia_urgente() is not null" 2>&1)
certo "com a lista da equipe presa, a conferência termina dentro do prazo" "$saida" t
certo "e a falha fica registrada" "$(um "select count(*) from privado.falha_execucao where origem = 'condicoes_da_denuncia'")" 1
# O vigia de saúde manda um alerta de teste dele (o agendamento do despacho parado) enquanto a trava dura. Nada fica gravado.
saida=$(psql 2>&1 <<'SQL'
begin;
set local statement_timeout = '4s';
delete from privado.alerta_emitido where codigo = 'job_despacho_parado';
select cron.alter_job((select jobid from cron.job where jobname = 'reprocessar_despacho'), active := false);
select privado.verificar_saude() > 0;
select 'alerta ' || count(*) from privado.alerta_emitido where codigo = 'job_despacho_parado';
rollback;
SQL
)
certo "o vigia de saúde faz a rodada inteira e manda os alertas dele" "$(grep -c '^alerta 1$' <<<"$saida")" 1
certo "e a trava ainda durava" "$(kill -0 "$QUEM" 2>/dev/null && echo sim)" sim
exit $((falhas > 0))
