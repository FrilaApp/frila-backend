#!/usr/bin/env bash
# Corrida de duas pessoas da equipe devolvendo o mesmo conteúdo (20261225414000). O pgTAP roda numa sessão só.
# 1. A primeira confirma e demora a fechar a transação: a segunda espera e é recusada, e saem só os e-mails de uma devolução.
# 2. A volta da migração chega com uma devolução em curso: espera, confere depois e recusa.
# Cada sessão tem nome próprio, e a corrida reprova se a espera não aparecer.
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
  join privado.aviso_da_reanalise_desfeita a on a.id::text = q.message ->> 'aviso_id'
  join privado.conteudo_escondido e on e.id = a.escondido_id where e.referencia = '$P';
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
# espera_de <sessão> <condição em pg_stat_activity>: até 5 s; falha se não aparecer.
espera_de() {
  for _ in $(seq 1 100); do
    [ "$(psql -c "select count(*) from pg_stat_activity where application_name = '$1' and $2" </dev/null)" = 1 ] && return 0
    sleep 0.05
  done
  return 1
}
# Confirma numa sessão com nome, e segura a transação aberta por 3 s.
devolver_devagar() {
  psql >"$primeira" 2>&1 <<SQL &
set application_name = '$1';
begin;
select $(devolver ", '$2'") ->> 'confirmada';
select pg_sleep(3);
commit;
SQL
  um=$!
  espera_de "$1" "wait_event = 'PgSleep'" && return 0
  echo "  ✗ a primeira não chegou à espera: $(cat "$primeira")" >&2; falha=1; return 1
}

codigo=$(psql -c "select $(devolver '') ->> 'confirmacao'" </dev/null)
[ -n "$codigo" ] || { echo "sem código de confirmação" >&2; exit 1; }
devolver_devagar "corrida-a$N" "$codigo" || exit 1
psql >"$segunda" 2>&1 <<SQL &
set application_name = 'corrida-b$N';
select $(devolver ", '$codigo'") ->> 'confirmada';
SQL
dois=$!
esperou=nao; espera_de "corrida-b$N" "wait_event_type = 'Lock'" && esperou=sim
wait "$um"; um_saiu=$?
wait "$dois"; dois_saiu=$?

exigir "$um_saiu" 0 "a primeira termina sem erro"
exigir "$dois_saiu" 3 "a segunda termina com a recusa do banco"
exigir "$esperou" sim "a segunda espera a primeira"
exigir "$(grep -c '^true$' "$primeira")" 1 "a primeira devolve"
exigir "$(grep -q 'sem_retirada_para_devolver' "$segunda" && echo sim)" sim "e a segunda é recusada"
exigir "$(psql -c "select apresentacao from public.profissional where id = '$P'" </dev/null)" "Texto sintetico da corrida" "o texto voltou"
exigir "$(psql -c "select count(*) from privado.aviso_da_reanalise_desfeita where escondido_id = '$R'" </dev/null)" 2 "um aviso para cada lado, uma vez só"

# ── A volta com uma devolução em curso ───────────────────────────────────────
# Sem aviso por enviar de antes: a recusa tem de vir da devolução que ainda não fechou.
# Só os avisos do registro da corrida saem da fila. Com aviso de outro ensaio por enviar, a recusa viria dele.
psql -c "update privado.aviso_da_reanalise_desfeita set enviado_em = now() where escondido_id = '$R' and enviado_em is null" </dev/null >/dev/null || exit 1
outros=$(psql -c "select count(*) from privado.aviso_da_reanalise_desfeita where devolvido is not null and enviado_em is null" </dev/null) || exit 1
[ "$outros" = 0 ] || { echo "há aviso de devolução por enviar que não é desta corrida: rode num banco recriado" >&2; exit 1; }
D=$(novo) R=$(novo)
psql >/dev/null <<SQL || exit 1
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
values ('$D', 'denuncia', '$A', '$U', 'assedio', 'app', now(), 'Encerrada na corrida');
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por)
values ('$R', 'texto_perfil', '$P', '{"onde_trabalhei": "Lugar sintetico da corrida"}', now(), 'retirar', 'ofensa', 'Motivo sintético da decisão', now(), '$O');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em) values ('$D', 'texto_perfil', '$R', now());
select privado.operacao_marcar_contestacao('$D', 'em_analise', 'contestação sintética da corrida', '$O');
SQL
codigo=$(psql -c "select $(devolver '') ->> 'confirmacao'" </dev/null)
devolver_devagar "corrida-c$N" "$codigo" || exit 1
docker exec -i -e PGAPPNAME="corrida-v$N" "$DB" psql -U postgres -d postgres -X -q -1 -v ON_ERROR_STOP=1 -f - \
  < supabase/operacao/voltar-devolver-conteudo.sql >"$segunda" 2>&1 &
dois=$!
esperou=nao; espera_de "corrida-v$N" "wait_event_type = 'Lock'" && esperou=sim
wait "$um"; um_saiu=$?
wait "$dois"; dois_saiu=$?

exigir "$um_saiu" 0 "a devolução em curso termina sem erro"
exigir "$dois_saiu" 3 "a volta termina com a recusa"
exigir "$esperou" sim "a volta espera a devolução em curso"
exigir "$(grep -q 'aviso de devolução por enviar' "$segunda" && echo sim)" sim "e, conferindo depois, recusa"
exigir "$(psql -c "select to_regprocedure('privado.operacao_devolver_conteudo(uuid,text,uuid,text,text)') is not null" </dev/null)" t "nada foi desfeito"
exit "$falha"
