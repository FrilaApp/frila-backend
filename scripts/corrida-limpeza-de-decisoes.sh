#!/usr/bin/env bash
# Corrida da limpeza de 5 anos (20261225409000). O pgTAP roda numa sessão só.
# A equipe marca uma contestação segurando o conteúdo enquanto a rotina, que ainda não a vê, escolhe o registro e espera a
# vez. Quando a marca entra, a rotina confere as guardas de novo e deixa o registro. Grava dado sintético no banco LOCAL e
# apaga no fim.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a059-0000-4000-8000-000000000001
P=c0e1a059-0000-4000-8000-000000000002
R=c0e1a059-0000-4000-8000-000000000003
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
saida=$(mktemp)
limpar() {
  psql >/dev/null <<SQL
delete from privado.conteudo_escondido where id = '$R';
delete from public.profissional where id = '$P';
delete from public.usuario where id = '$U';
delete from auth.users where id = '$U';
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
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, decisao_motivo, decidido_em, decidido_por, devolvido_em)
values ('$R', 'texto_perfil', '$P', '{}', now() - interval '6 years', 'manter', 'Motivo sintético da decisão', now() - interval '6 years',
        '$U', now() - interval '6 years');
SQL
resta() { psql -c "select count(*) from privado.conteudo_escondido where id = '$R'" </dev/null; }

# A equipe: trava o conteúdo, marca a contestação e demora a fechar.
psql >/dev/null <<SQL &
begin;
select privado.travar_conteudo('texto_perfil', '$P');
insert into privado.contestacao_da_retirada (escondido_id, ate, marcada_em, marcada_por, motivo)
values ('$R', now() + interval '30 days', now(), '$U', 'Contestação sintética');
select pg_sleep(1.5);
commit;
SQL
pid=$!
sleep 0.5
t0=$(date +%s)
psql -c "select privado.apagar_decisoes_vencidas()" </dev/null >"$saida" 2>&1
t1=$(date +%s)
wait "$pid"
exigir "$(cat "$saida")" 0 "a rotina não apaga nada"
exigir "$([ $((t1 - t0)) -ge 1 ] && echo sim || echo não)" sim "e esperou quem marcava a contestação"
exigir "$(resta)" 1 "o registro continua"
psql -c "update privado.contestacao_da_retirada set respondida_em = now(), respondida_por = '$U' where escondido_id = '$R'" </dev/null >/dev/null
exigir "$(psql -c "select privado.apagar_decisoes_vencidas()" </dev/null)" 1 "respondida a contestação, sai"
exigir "$(resta)" 0 "e o registro já não está"

[ "$falha" = 0 ] && echo "corrida da limpeza: ok" || echo "corrida da limpeza: FALHOU" >&2
exit "$falha"
