#!/usr/bin/env bash
# Corrida do e-mail que junta as denúncias de uma conta à equipe (20261225403000). O pgTAP roda numa sessão só.
# 1. Duas rodadas juntas da rotina pedem um e-mail só.
# 2. A volta com pendentes devolve cada denúncia à fila, uma a uma, tira o pedido junto e a rotina; a migração se reaplica.
#
# Para o disparo dos agendamentos enquanto roda, para a rotina não entrar no meio. Grava o valor no banco LOCAL e deixa como estava, com
# tudo o que criou apagado. Só no banco local.
#
# Uso: DB_CONTAINER=<contêiner> ./scripts/corrida-email-junto.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
banco_local || exit 2
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
disparo() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -c 'show cron.launch_active_jobs'; }
MIGRACAO=supabase/migrations/20261225403000_emails_a_equipe_juntos_por_conta.sql
VOLTA=supabase/operacao/voltar-emails-a-equipe-juntos.sql

OPERADOR=c0e1a056-0000-4000-8000-000000000001
CONTA=c0e1a056-0000-4000-8000-000000000002
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}

agendador_antes=$(disparo) || { echo "sem banco local em $DB" >&2; exit 1; }
case "$agendador_antes" in on | off) ;; *) echo "não sei se os agendamentos disparam ('$agendador_antes')" >&2; exit 1 ;; esac
religar() { [ "$agendador_antes" != on ] || DB_CONTAINER="$DB" ./scripts/agendador-local.sh ligar >/dev/null; }
trap religar EXIT
trap 'exit 130' INT TERM HUP
if ! DB_CONTAINER="$DB" ./scripts/agendador-local.sh parar >/dev/null || [ "$(disparo)" != off ]; then echo "não parei os agendamentos" >&2; exit 1; fi

valor_antes=$(psql -c "select coalesce(to_jsonb(e)::text, '') from privado.equipe_junto e" </dev/null) || exit 1
historico_antes=$(psql -c "select coalesce(max(id), 0) from privado.equipe_junto_historico" </dev/null) || exit 1
fila_antes=$(psql -c "select coalesce(max(msg_id), 0) from pgmq.q_email" </dev/null) || exit 1

limpar() {
  # A volta apaga as tabelas: se o roteiro parou entre ela e a reaplicação, a migração volta antes da limpeza.
  [ "$(psql -c "select to_regclass('privado.denuncia_no_junto') is not null" </dev/null)" = t ] || psql -1 -f - <"$MIGRACAO" >/dev/null
  psql >/dev/null <<SQL
delete from pgmq.q_email where msg_id > ${fila_antes:-0};
delete from privado.denuncia_no_junto where conta_id = '$CONTA';
delete from public.ocorrencia where autor_id = '$CONTA';
delete from privado.equipe_junto;
insert into privado.equipe_junto select (jsonb_populate_record(null::privado.equipe_junto, nullif('$valor_antes', '')::jsonb)).* where '$valor_antes' <> '';
delete from privado.equipe_junto_historico where id > ${historico_antes:-0};
delete from privado.conta_equipe where usuario_id = '$OPERADOR';
delete from public.usuario where id in ('$OPERADOR', '$CONTA');
SQL
}
trap 'limpar; religar' EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 2
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$OPERADOR', 'profissional', 'Pessoa Sintética', 'corrida-junto-equipe@teste.invalid', '1990-01-01', '2026-11-13', now()),
       ('$CONTA', 'profissional', 'Pessoa Sintética', 'corrida-junto@teste.invalid', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('$OPERADOR');
select privado.mudar_email_junto_da_equipe(0, 60, '$OPERADOR', 'corrida');
insert into public.ocorrencia (tipo, autor_id, usuario_id, motivo, relato, chave_cliente)
select 'denuncia', '$CONTA', '$OPERADOR', 'outro', 'Relato sintético', gen_random_uuid() from generate_series(1, 3);
select privado.deixar_para_o_junto(id) from public.ocorrencia where autor_id = '$CONTA';
update privado.denuncia_no_junto set incluida_em = now() - interval '2 hours' where conta_id = '$CONTA';
SQL
pedidos() { psql -c "select count(*) from pgmq.q_email where message ->> 'tipo' = 'denuncias_juntas' and message ->> 'conta_id' = '$CONTA'" </dev/null; }
exigir "$(psql -c "select count(*) from privado.denuncia_no_junto where conta_id = '$CONTA' and enviado_em is null" </dev/null)" 3 "três denúncias esperam o junto"

# 1. A primeira rodada pede e segura a transação; a segunda entra no meio.
psql >/dev/null <<SQL &
begin;
select privado.pedir_emails_juntos();
select pg_sleep(3);
commit;
SQL
primeira=$!
for _ in $(seq 1 50); do
  [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep' and query like '%pg_sleep(3)%'" </dev/null)" -ge 1 ] && break
  sleep 0.1
done
exigir "$(psql -c "select privado.pedir_emails_juntos()" </dev/null)" 0 "a segunda rodada não pede"
wait "$primeira" || falha=1
exigir "$(pedidos)" 1 "um pedido só na fila"

# 2. A volta com os três pendentes e o pedido na fila.
psql -1 -f - <"$VOLTA" >/dev/null || falha=1
exigir "$(psql -c "select count(*) from pgmq.q_email q join public.ocorrencia o on o.id::text = q.message ->> 'ocorrencia_id' where o.autor_id = '$CONTA' and q.message ->> 'tipo' = 'denuncia'" </dev/null)" 3 "cada pendente volta à fila, uma a uma"
exigir "$(pedidos)" 0 "o pedido junto sai da fila"
exigir "$(psql -c "select count(*) from cron.job where jobname = 'pedir_emails_juntos'" </dev/null)" 0 "a rotina sai"
psql -1 -f - <"$MIGRACAO" >/dev/null || falha=1
exigir "$(psql -c "select count(*) from cron.job where jobname = 'pedir_emails_juntos'" </dev/null)" 1 "a migração se reaplica"

[ "$falha" = 0 ] && echo "✓ corrida do e-mail junto" || echo "✗ a corrida falhou" >&2
exit "$falha"
