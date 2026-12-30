#!/usr/bin/env bash
# Corrida da ordem de autoridade com a rotina diária (20261225413000). O pgTAP roda numa sessão só.
# Ordem de travas: as ordens primeiro. 1. A equipe marca uma ordem sobre a denúncia e demora a fechar: a rotina diária inteira
# espera e não apaga o conteúdo. 2. A rotina diária passa e demora a fechar: a marcação espera e entra depois, sem impasse.
# 3. Um passo do começo da rotina demora: a trava já está presa, e a marcação comum e a judicial, que chegam entre os passos,
# esperam sem impasse. 4. O mesmo quando só há decisão de 5 anos vencida. Para os dois, a higiene ganha uma pausa e depois volta.
# Grava dado sintético no banco LOCAL, roda a rotina diária dele e apaga no fim o que criou.
# As ordens ficam no banco, encerradas: rode num banco que será recriado.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a063-0000-4000-8000-000000000001
P=c0e1a063-0000-4000-8000-000000000002
R=c0e1a063-0000-4000-8000-000000000003
O=c0e1a063-0000-4000-8000-000000000004
D=c0e1a063-0000-4000-8000-000000000005
A=c0e1a063-0000-4000-8000-000000000006
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
saida=$(mktemp)
original=$(mktemp)
# A higiene volta como era.
sem_pausa() { [ ! -s "$original" ] || psql < "$original" >/dev/null; }
limpar() {
  psql >/dev/null <<SQL
begin;
set local privado.retencao = 'on';
delete from privado.denuncia_detalhe where ocorrencia_id = '$D';
delete from public.ocorrencia where id = '$D';
delete from privado.conteudo_escondido where id = '$R';
delete from privado.ordem_de_autoridade where criada_por = '$O';
delete from privado.conta_equipe where usuario_id = '$O';
delete from public.profissional where id = '$P';
delete from public.usuario where id in ('$U', '$O', '$A');
delete from auth.users where id in ('$U', '$O', '$A');
commit;
SQL
}
trap 'sem_pausa; limpar; rm -f "$saida" "$original"' EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$U', 'authenticated', 'authenticated', 'prof@corrida1063.invalid', now(), now(), false, false),
       ('00000000-0000-0000-0000-000000000000', '$O', 'authenticated', 'authenticated', 'equipe@corrida1063.invalid', now(), now(), false, false),
       ('00000000-0000-0000-0000-000000000000', '$A', 'authenticated', 'authenticated', 'autor@corrida1063.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$U', 'profissional', 'Conta Sintética', 'prof@corrida1063.invalid', '+5561999006301', '1990-01-01', '2026-11-13', now()),
       ('$O', 'profissional', 'Conta Sintética', 'equipe@corrida1063.invalid', '+5561999006302', '1990-01-01', '2026-11-13', now()),
       ('$A', 'profissional', 'Conta Sintética', 'autor@corrida1063.invalid', '+5561999006303', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$P', '$U', 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values ('$O');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
values ('$D', 'denuncia', '$A', '$U', 'assedio', 'app', now() - interval '7 months', 'Encerrada na corrida');
SQL
registro() {
  psql >/dev/null <<SQL
delete from privado.denuncia_detalhe where ocorrencia_id = '$D';
delete from privado.conteudo_escondido where id = '$R';
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por, aviso_de_apagamento_em)
values ('$R', 'texto_perfil', '$P', '{"apresentacao": "Texto sintetico da corrida"}', now() - interval '7 months', 'retirar', 'ofensa',
        'Motivo sintético da decisão', now() - interval '7 months', '$O', now() - interval '10 days');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id) values ('$D', 'texto_perfil', '$R');
SQL
}
texto() { psql -c "select coalesce(original ->> 'apresentacao', 'apagado') from privado.conteudo_escondido where id = '$R'" </dev/null; }
esperar_o_outro() {
  for _ in $(seq 1 100); do
    [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" </dev/null)" != 0 ] && return 0
    sleep 0.05
  done
  echo "o outro lado não chegou a gravar" >&2; return 1
}
# O segundo lado parte quando o primeiro já fez o seu e ainda não fechou a transação.
segundo() {  # segundo <comando>
  local t0 t1
  esperar_o_outro || exit 1
  t0=$(date +%s)
  psql -c "$1" </dev/null >"$saida" 2>&1; rc=$?
  t1=$(date +%s)
  wait "$pid"
  exigir "$rc" 0 "termina sem erro nem impasse"
  exigir "$([ $((t1 - t0)) -ge 1 ] && echo sim || echo não)" sim "e esperou o primeiro"
}
marcar="select privado.operacao_marcar_ordem('ocorrencia', '$D', 'oficio sintetico da corrida', null, '$O')"
encerrar() { psql -c "update privado.ordem_de_autoridade set encerrada_em = now(), encerrada_por = '$O' where criada_por = '$O' and encerrada_em is null" </dev/null >/dev/null; }

registro || exit 1
echo "marcação antes da rotina diária:"
psql >/dev/null <<SQL &
begin;
$marcar;
select pg_sleep(2);
commit;
SQL
pid=$!
segundo "select privado.executar_retencao_diaria()"
exigir "$(texto)" 'Texto sintetico da corrida' "o conteúdo fica"
encerrar

registro || exit 1
echo "rotina diária antes da marcação:"
psql >/dev/null <<SQL &
begin;
select privado.executar_retencao_diaria();
select pg_sleep(2);
commit;
SQL
pid=$!
segundo "$marcar"
exigir "$(texto)" 'apagado' "a rotina, que veio antes, apagou"
encerrar

psql -c "select pg_get_functiondef('privado.higienizar_tabelas()'::regprocedure)" </dev/null >"$original" || exit 1
psql >/dev/null <<'SQL' || exit 1
select replace(pg_get_functiondef('privado.higienizar_tabelas()'::regprocedure), E'\nbegin\n', E'\nbegin\n  perform pg_sleep(3);\n') \gexec
SQL
travada() {  # a trava das ordens, vista de fora no meio da rotina
  psql -c "select count(*) from pg_locks l join pg_class c on c.oid = l.relation
            where c.relname = 'ordem_de_autoridade' and l.mode = 'ShareLock' and l.granted" </dev/null
}
rotina_em_pausa() {
  psql -c "select privado.executar_retencao_diaria()" </dev/null >/dev/null 2>&1 &
  pid=$!
  esperar_o_outro || exit 1
  exigir "$(travada)" 1 "no meio da rotina, as ordens já estão travadas"
}

registro || exit 1
echo "marcação entre dois passos da rotina:"
ordem=$(psql -c "select id from privado.ordem_de_autoridade where criada_por = '$O' limit 1" </dev/null)
rotina_em_pausa
t0=$(date +%s)
psql -c "select privado.operacao_marcar_ordem_judicial('$ordem', '$O')" </dev/null >"$saida" 2>&1; rc=$?
exigir "$rc" 0 "a marcação judicial termina sem erro nem impasse"
psql -c "$marcar" </dev/null >"$saida" 2>&1; rc=$?
t1=$(date +%s)
wait "$pid"; exigir "$?" 0 "a rotina termina"
exigir "$rc" 0 "a marcação termina sem erro nem impasse"
exigir "$([ $((t1 - t0)) -ge 1 ] && echo sim || echo não)" sim "e as duas esperaram a rotina"
encerrar

psql >/dev/null <<SQL || exit 1
delete from privado.denuncia_detalhe where ocorrencia_id = '$D';
delete from privado.conteudo_escondido where id = '$R';
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
values ('$R', 'texto_perfil', '$P', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years',
        '$O', now() - interval '6 years');
SQL
echo "só com decisão de 5 anos vencida:"
rotina_em_pausa
wait "$pid"; exigir "$?" 0 "a rotina termina"
sem_pausa

[ "$falha" = 0 ] && echo "corrida da ordem na denúncia: ok" || echo "corrida da ordem na denúncia: FALHOU" >&2
exit "$falha"
