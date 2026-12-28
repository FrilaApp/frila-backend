#!/usr/bin/env bash
# Corrida do reenvio da chegada e da saída (20261225408000). O pgTAP roda numa sessão só.
# Dois envios iguais ao mesmo tempo: o primeiro grava no prazo e demora a fechar a transação; o segundo chega depois do prazo,
# espera a trava do turno e responde o que o primeiro gravou. Grava dado sintético no banco LOCAL e apaga no fim.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a058-0000-4000-8000-000000000001
C=c0e1a058-0000-4000-8000-000000000002
E=c0e1a058-0000-4000-8000-000000000003
V=c0e1a058-0000-4000-8000-000000000004
P=c0e1a058-0000-4000-8000-000000000005
T=c0e1a058-0000-4000-8000-000000000006
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}

marca_antes=$(psql -c "select coalesce((select eh_teste::text from privado.ambiente), 'sem linha')" </dev/null) || exit 1
limpar() {
  psql >/dev/null <<SQL
set privado.retencao = 'on';
delete from public.notificacao where usuario_id in ('$U', '$C');
delete from public.turno where id = '$T';
delete from public.posicao where id = '$P';
delete from public.vaga where id = '$V';
delete from public.membro_estabelecimento where estabelecimento_id = '$E';
delete from public.estabelecimento where id = '$E';
delete from public.profissional where usuario_id = '$U';
delete from public.usuario where id in ('$U', '$C');
delete from auth.users where id in ('$U', '$C');
SQL
  if [ "$marca_antes" = "sem linha" ]; then psql -c "delete from privado.ambiente" </dev/null >/dev/null; else
    psql -c "update privado.ambiente set eh_teste = $marca_antes" </dev/null >/dev/null; fi
}
trap limpar EXIT
limpar || exit 2

# O turno começa às 18:00 e acaba às 23:00 de Brasília, em 10/01/2030; o relógio de cada sessão é o do produto.
psql >/dev/null <<SQL || exit 1
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x.id::uuid, 'authenticated', 'authenticated', x.email, now(), now(), false, false
  from (values ('$U', 'prof@corrida1058.invalid'), ('$C', 'casa@corrida1058.invalid')) x (id, email);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em) values
  ('$U', 'profissional', 'Conta Sintética', 'prof@corrida1058.invalid', '+5561999005801', '1990-01-01', '2026-11-13', now()),
  ('$C', 'contratante', 'Conta Sintética', 'casa@corrida1058.invalid', '+5561999005802', '1990-01-01', '2026-11-13', now());
insert into public.profissional (usuario_id, ponto_base) values ('$U', 'POINT(-47.8822 -15.7852)');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$E', 'Casa Sintética 1058', '99999999999900', 'food_service', 'Rua Sintética 1058', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$C', '$E', 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select '$V', '$E', (select id from public.funcao where nome = 'garçom'), '2030-01-10 21:00+00', '2030-01-11 02:00+00', 'Rua Sintética 1058',
       'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético', null, 'urgencia', 'publicada',
       gen_random_uuid(), '$C', '2030-01-09 12:00+00';
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, inicio_em, fim_em)
select '$P', '$V', 'confirmada', p.id, '2030-01-09 13:00+00', '2030-01-10 21:00+00', '2030-01-11 02:00+00'
  from public.profissional p where p.usuario_id = '$U';
insert into public.turno (id, posicao_id, valor_acordado_centavos) values ('$T', '$P', 15000);
SQL

chamada() {  # chamada <relógio> <rpc> <hora do toque> [pausa antes de fechar]
  printf "begin;\nset local frila.agora = '%s';\nset local request.jwt.claims = '{\"sub\":\"%s\",\"role\":\"authenticated\"}';\nset local role authenticated;\nselect public.%s('%s', 100, '%s')::text;\nselect pg_sleep(%s);\ncommit;\n" \
    "$1" "$U" "$2" "$T" "$3" "${4:-0}" | psql 2>&1 | grep -vE '^$|^WARNING:'
}

corrida() {  # corrida <rpc> <hora do toque> <relógio do primeiro> <relógio do segundo> <coluna>
  local a b pid t0 t1
  chamada "$3" "$1" "$2" 1.5 >/tmp/corrida1058.$$ &
  pid=$!
  sleep 0.5
  t0=$(date +%s)
  b=$(chamada "$4" "$1" "$2")
  t1=$(date +%s)
  wait "$pid"
  a=$(cat /tmp/corrida1058.$$); rm -f /tmp/corrida1058.$$
  echo "$1:"
  exigir "$(grep -c '"registrado_em"' <<<"$a")" 1 "o primeiro envio grava"
  exigir "$b" "$a" "o segundo, já depois do prazo, responde o mesmo"
  exigir "$([ $((t1 - t0)) -ge 1 ] && echo sim || echo não)" sim "e esperou a transação do primeiro"
  exigir "$(psql -c "select to_char($5 at time zone 'UTC', 'YYYY-MM-DD HH24:MI') from public.turno where id = '$T'" </dev/null)" \
    "$(psql -c "select to_char('$2'::timestamptz at time zone 'UTC', 'YYYY-MM-DD HH24:MI')" </dev/null)" "um registro só, com a hora do toque"
}

corrida fazer_checkin '2030-01-10 20:45+00' '2030-01-10 20:46+00' '2030-01-11 02:05+00' checkin_em
corrida fazer_checkout '2030-01-11 01:55+00' '2030-01-11 01:56+00' '2030-01-11 03:30+00' checkout_em

[ "$falha" = 0 ] && echo "corrida do reenvio: ok" || echo "corrida do reenvio: FALHOU" >&2
exit "$falha"
