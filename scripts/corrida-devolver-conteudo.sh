#!/usr/bin/env bash
# Corrida de duas pessoas da equipe devolvendo o mesmo conteúdo (20261225414000). O pgTAP roda numa sessão só.
# A primeira confirma e demora a fechar a transação: a segunda espera e é recusada, e saem só os e-mails de uma devolução.
# Grava dado sintético no banco LOCAL, que fica lá: rode num banco que será recriado.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

novo() { uuidgen | tr '[:upper:]' '[:lower:]'; }
U=$(novo) P=$(novo) R=$(novo) O=$(novo) D=$(novo) A=$(novo) Q=$(novo)
# Telefone e e-mail próprios de cada execução: o registro da área da equipe não se apaga, e o que ele cita fica.
N=$(printf '%05d' $((RANDOM % 100000)))
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
primeira=$(mktemp) segunda=$(mktemp)
# Só os pedidos de e-mail da corrida saem da fila.
limpar() {
  psql >/dev/null <<SQL
select pgmq.delete('email', q.msg_id) from pgmq.q_email q
  join privado.aviso_da_reanalise_desfeita a on a.id::text = q.message ->> 'aviso_id' where a.escondido_id = '$R';
SQL
  rm -f "$primeira" "$segunda"
}
trap limpar EXIT

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x.id::uuid, 'authenticated', 'authenticated', x.email, now(), now(), false, false
  from (values ('$U', 'prof$N@corrida1064.invalid'), ('$O', 'decide$N@corrida1064.invalid'), ('$A', 'autor$N@corrida1064.invalid'),
               ('$Q', 'devolve$N@corrida1064.invalid')) x (id, email);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select u.id, 'profissional', 'Conta Sintética', u.email, '+55619' || '$N' || lpad(row_number() over (order by u.email)::text, 3, '0'),
       '1990-01-01', '2026-11-13', now()
  from auth.users u where u.id in ('$U', '$O', '$A', '$Q');
insert into public.profissional (id, usuario_id, ponto_base) values ('$P', '$U', 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values ('$O'), ('$Q');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
values ('$D', 'denuncia', '$A', '$U', 'assedio', 'app', now(), 'Encerrada na corrida');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por)
values ('$R', 'texto_perfil', '$P', '{"apresentacao": "Texto sintetico da corrida"}', now(), 'retirar', 'ofensa', 'Motivo sintético da decisão', now(), '$O');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em) values ('$D', 'texto_perfil', '$R', now());
select privado.operacao_marcar_contestacao('$D', 'em_analise', 'contestação sintética da corrida', '$O');
SQL

devolver() { echo "privado.operacao_devolver_conteudo('$D', 'As regras permitem este conteúdo', '$Q'$1)"; }
codigo=$(psql -c "select $(devolver '') ->> 'confirmacao'" </dev/null)
[ -n "$codigo" ] || { echo "sem código de confirmação" >&2; exit 1; }
psql >"$primeira" 2>&1 <<SQL &
begin;
select $(devolver ", '$codigo'") ->> 'confirmada';
select pg_sleep(3);
commit;
SQL
um=$!
for _ in $(seq 1 100); do
  [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" </dev/null)" != 0 ] && break
  sleep 0.05
done
psql -c "select $(devolver ", '$codigo'") ->> 'confirmada'" >"$segunda" 2>&1 </dev/null
wait "$um"

exigir "$(grep -c '^true$' "$primeira")" 1 "a primeira devolve"
exigir "$(grep -q 'sem_retirada_para_devolver' "$segunda" && echo sim)" sim "a segunda espera e é recusada"
exigir "$(psql -c "select apresentacao from public.profissional where id = '$P'" </dev/null)" "Texto sintetico da corrida" "o texto voltou"
exigir "$(psql -c "select count(*) from privado.aviso_da_reanalise_desfeita where escondido_id = '$R'" </dev/null)" 2 "um aviso para cada lado, uma vez só"
exit "$falha"
