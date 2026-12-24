#!/usr/bin/env bash
# Corrida da limpeza dos registros de aparelho (20261219234000). O pgTAP roda numa sessão só e não enxerga duas
# transações abertas ao mesmo tempo. Uma conexão grava a marca de uma sessão VIVA para um aparelho vencido e segura
# a transação; a outra roda a limpeza no meio. O aparelho tem de ficar e a sessão tem de seguir não verificada:
# sem a trava das linhas, o DELETE esperaria a FK, apagaria o aparelho e o `set null` deixaria a sessão verificada.
# Só no banco local.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

USUARIO=c0e1de00-0000-4000-8000-000000000001
APARELHO=c0e1de00-0000-4000-8000-000000000002
SESSAO=c0e1de00-0000-4000-8000-000000000003
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
limpar() { psql -c "delete from auth.users where id = '$USUARIO';" >/dev/null; }
trap limpar EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 2
insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$USUARIO', 'authenticated', 'authenticated', 'corrida-aparelhos@teste.invalid',
        '{}', '{}', now(), now(), false, false);
insert into auth.sessions (id, user_id, created_at, updated_at) values ('$SESSAO', '$USUARIO', now(), now());
insert into privado.dispositivos_confiaveis (id, usuario_id, token_hash, plataforma, criado_em, expira_em)
values ('$APARELHO', '$USUARIO', 'corrida-aparelhos', 'ios', now() - interval '90 days', now() - interval '40 days');
SQL

# A grava a marca e segura a transação por 4 s.
psql >/dev/null <<SQL &
begin;
insert into privado.sessoes_verificadas (session_id, usuario_id, dispositivo_id) values ('$SESSAO', '$USUARIO', '$APARELHO');
select pg_sleep(4);
commit;
SQL
outra=$!

# Só segue quando A já gravou e está dormindo, com a trava da FK na linha do aparelho.
for _ in $(seq 1 50); do
  [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep' and query like '%pg_sleep(4)%'")" -ge 1 ] && break
  sleep 0.1
done

psql -c "select privado.apagar_registros_de_aparelho_vencidos();" >/dev/null || falha=1
wait "$outra" || falha=1

exigir "$(psql -c "select count(*) from privado.dispositivos_confiaveis where id = '$APARELHO'")" 1 "o aparelho com a marca em voo não saiu"
exigir "$(psql -c "select dispositivo_id from privado.sessoes_verificadas where session_id = '$SESSAO'")" "$APARELHO" "a marca segue ligada ao aparelho"
exigir "$(psql -c "select privado.sessao_tem_dispositivo_verificado('$SESSAO', '$USUARIO')")" f "a sessão segue não verificada"

psql -c "select privado.apagar_registros_de_aparelho_vencidos();" >/dev/null || falha=1
exigir "$(psql -c "select count(*) from privado.dispositivos_confiaveis where id = '$APARELHO'")" 1 "com a marca já gravada, a rodada seguinte também mantém"

psql -c "delete from auth.sessions where id = '$SESSAO';" >/dev/null || falha=1
psql -c "select privado.apagar_registros_de_aparelho_vencidos();" >/dev/null || falha=1
exigir "$(psql -c "select count(*) from privado.dispositivos_confiaveis where id = '$APARELHO'")" 0 "sem a sessão, o aparelho sai"

[ "$falha" = 0 ] && echo "✓ corrida da limpeza de aparelhos" || echo "✗ a corrida falhou" >&2
exit "$falha"
