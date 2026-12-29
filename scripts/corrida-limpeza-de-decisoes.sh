#!/usr/bin/env bash
# Corrida da limpeza de 5 anos (20261225409000 e 20261225415000). O pgTAP roda numa sessão só.
# A equipe grava uma guarda e demora a fechar a transação enquanto a rotina, que ainda não a vê, escolhe o registro:
# 1. uma contestação, que trava o conteúdo: a rotina não espera, deixa o registro para a próxima vez e o conta em
# `decisoes_para_depois`; 2. uma ordem de autoridade, que não toca nele: a rotina espera, confere de novo e o deixa.
# Grava dado sintético no banco LOCAL e apaga no fim.
# A ordem fica no banco, encerrada: rode num banco que será recriado.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a059-0000-4000-8000-000000000001
P=c0e1a059-0000-4000-8000-000000000002
R=c0e1a059-0000-4000-8000-000000000003
O=c0e1a059-0000-4000-8000-000000000004
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
saida=$(mktemp)
limpar() {
  psql >/dev/null <<SQL
delete from privado.conteudo_escondido where id = '$R';
delete from privado.ordem_de_autoridade where criada_por = '$O';
delete from privado.conta_equipe where usuario_id = '$O';
delete from public.profissional where id = '$P';
delete from public.usuario where id in ('$U', '$O');
delete from auth.users where id in ('$U', '$O');
SQL
}
trap 'limpar; rm -f "$saida"' EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$U', 'authenticated', 'authenticated', 'prof@corrida1059.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$U', 'profissional', 'Conta Sintética', 'prof@corrida1059.invalid', '+5561999005901', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$P', '$U', 'POINT(-47.8822 -15.7852)');
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$O', 'authenticated', 'authenticated', 'equipe@corrida1059.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$O', 'profissional', 'Conta Sintética', 'equipe@corrida1059.invalid', '+5561999005902', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('$O');
SQL
registro() {
  psql >/dev/null <<SQL
delete from privado.conteudo_escondido where id = '$R';
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
values ('$R', 'texto_perfil', '$P', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years',
        '$U', now() - interval '6 years');
SQL
}
resta() { psql -c "select count(*) from privado.conteudo_escondido where id = '$R'" </dev/null; }
# A rotina só parte depois de a equipe já ter gravado, sem ter fechado a transação.
esperar_a_equipe() {
  for _ in $(seq 1 100); do
    [ "$(psql -c "select count(*) from pg_stat_activity where wait_event = 'PgSleep'" </dev/null)" != 0 ] && return 0
    sleep 0.05
  done
  echo "a equipe não chegou a gravar" >&2; return 1
}
rotina() {  # rotina <o que a equipe gravou>: deixa o que ela apagou em $n, o que ficou para depois em $depois e quanto levou em $ms
  esperar_a_equipe || exit 1
  psql -c "begin; select privado.apagar_decisoes_vencidas(); select current_setting('frila.decisoes_para_depois');
           select (extract(epoch from clock_timestamp() - now()) * 1000)::int; commit" </dev/null >"$saida" 2>&1
  wait "$pid"
  { read -r n; read -r depois; read -r ms; } < "$saida"
  echo "$1:"
  exigir "$n" 0 "a rotina não apaga nada"
  exigir "$(resta)" 1 "o registro continua"
}
# A equipe segura a transação por 2 s: quem levou mais de 1 s esperou por ela.
esperou() { [ "${ms:-0}" -ge 1000 ] && echo sim || echo não; }

registro || exit 1

# A equipe: trava o conteúdo, marca a contestação e demora a fechar.
psql >/dev/null <<SQL &
begin;
select privado.travar_conteudo('texto_perfil', '$P');
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values ('$R', now() + interval '30 days', now(), '$U', 'Contestação sintética');
select pg_sleep(2);
commit;
SQL
pid=$!
rotina "contestação"
exigir "$(esperou)" não "e não esperou a equipe"
exigir "$depois" 1 "ficou contado em decisoes_para_depois"
# A resposta é antiga: resposta recente pode segurar o registro por conta própria.
psql -c "update privado.contestacao_da_retirada set respondida_em = now() - interval '5 years 1 day', respondida_por = '$U' where escondido_id = '$R'" </dev/null >/dev/null
exigir "$(psql -c "select privado.apagar_decisoes_vencidas()" </dev/null)" 1 "respondida a contestação, sai"
exigir "$(resta)" 0 "e o registro já não está"

registro || exit 1
psql >/dev/null <<SQL &
begin;
select privado.operacao_marcar_ordem('conta', '$U', 'oficio sintetico da corrida', null, '$O', array['vaga']);
select pg_sleep(2);
commit;
SQL
pid=$!
rotina "ordem de autoridade"
exigir "$(esperou)" sim "e esperou a equipe"
psql -c "update privado.ordem_de_autoridade set encerrada_em = now(), encerrada_por = '$O' where criada_por = '$O'" </dev/null >/dev/null
exigir "$(psql -c "select privado.apagar_decisoes_vencidas()" </dev/null)" 1 "encerrada a ordem, sai"

[ "$falha" = 0 ] && echo "corrida da limpeza: ok" || echo "corrida da limpeza: FALHOU" >&2
exit "$falha"
