#!/usr/bin/env bash
# Corrida entre privado.excluir_conta e public.aceitar_convite_membro (PR #769).
#
# Prova com duas sessões Postgres concorrentes que:
#   1. A ordem canônica de travas (estabelecimento FOR NO KEY UPDATE -> convite_membro)
#      impede deadlock 40P01 nos dois sentidos.
#   2. Nunca fica sem_membros_em preenchido em casa com membro ativo (nem casa sem membros
#      com convite aceito depois da exclusão).
#
# Cenários:
#   1. excluir_conta segura  · aceitar_convite_membro chega -> excluir ok, aceitar convite_invalido, 0 membros + sem_membros_em preenchido
#   2. aceitar (operador) segura · excluir_conta chega      -> aceitar ok, excluir administrador_unico, 2 membros + sem_membros_em nulo
#   3. aceitar (admin) segura    · excluir_conta chega      -> aceitar ok, excluir ok, 1 membro ativo + sem_membros_em nulo
#   4. disparo simultâneo (RODADAS vezes)                   -> zero 40P01 e invariante (sem_membros_em <-> 0 membros) sempre verdadeiro
#
# Uso: ./scripts/corrida-exclusao-casa-convite.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql_cmd() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

TMP=$(mktemp -d)
falha=0
RUN=$(( (RANDOM % 900) + 100 ))

id() { printf '%08x-0000-4000-8000-%012d' $(( 0xe7690000 + RUN * 100 + $1 )) "$2"; }
email() { printf 'corrida-769-%s-%s-%s@frila.test' "$RUN" "$1" "$2"; }
token() { printf 'corrida-769-tok-%s-%s' "$RUN" "$1"; }
cpf_unico() {
  # Gera CPF de 11 dígitos sintético (estabelecimento aceita ^[0-9]{11}$ no CHECK).
  printf '769%03d%05d' "$RUN" "$1"
}

MUNDOS=()

# shellcheck disable=SC2329
limpar() {
  if [ "${#MUNDOS[@]}" -gt 0 ]; then
    local m contas="" casas=""
    for m in "${MUNDOS[@]}"; do
      contas+="('$(id "$m" 1)'::uuid),('$(id "$m" 2)'::uuid),"
      casas+="('$(id "$m" 10)'::uuid),"
    done
    psql_cmd >/dev/null <<SQL || echo "  aviso: limpeza falhou para RUN=$RUN" >&2
set session_replication_role = 'replica';
create temp table contas as select * from (values ${contas%,}) v(id);
create temp table casas as select * from (values ${casas%,}) v(id);
delete from privado.identificador_documento where estabelecimento_id in (select id from casas) or usuario_id in (select id from contas);
delete from privado.convite_membro where estabelecimento_id in (select id from casas);
delete from public.membro_estabelecimento where estabelecimento_id in (select id from casas) or usuario_id in (select id from contas);
delete from public.estabelecimento where id in (select id from casas);
delete from public.usuario where id in (select id from contas);
delete from auth.users where id in (select id from contas);
set session_replication_role = 'origin';
SQL
  fi
  rm -rf "$TMP"
}
trap limpar EXIT

montar_mundo() {
  local m="$1" papel="$2"
  MUNDOS+=("$m")
  local u_admin u_conv e_casa em_admin em_conv tok doc
  u_admin=$(id "$m" 1)
  u_conv=$(id "$m" 2)
  e_casa=$(id "$m" 10)
  em_admin=$(email "$m" 1)
  em_conv=$(email "$m" 2)
  tok=$(token "$m")
  doc=$(cpf_unico "$m")

  psql_cmd >/dev/null <<SQL
insert into auth.users (id, email, email_confirmed_at, aud, role) values
  ('$u_admin', '$em_admin', now(), 'authenticated', 'authenticated'),
  ('$u_conv',  '$em_conv',  now(), 'authenticated', 'authenticated');

insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao) values
  ('$u_admin', 'contratante', 'Admin Corrida $m',     '$em_admin', '1990-01-01', now(), '2026-11-16'),
  ('$u_conv',  'contratante', 'Convidado Corrida $m', '$em_conv',  '1990-01-01', now(), '2026-11-16');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  ('$e_casa', 'Casa PF Corrida $m', '$doc', 'servico_domestico', 'SQN 100 Bloco A',
   extensions.ST_SetSRID(extensions.ST_MakePoint(-47.8825, -15.7942), 4326)::extensions.geography,
   'Plano Piloto');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values
  ('$u_admin', '$e_casa', 'administrador');

insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em) values
  ('$e_casa', '$em_conv', '$papel', '$u_admin',
   encode(sha256(convert_to('$tok', 'UTF8')), 'hex'),
   now() + interval '7 days');
SQL
}

AUX=$(cat <<'SQL'
create function pg_temp.tentar(conta uuid, q text) returns text language plpgsql as $f$
declare m text;
begin
  if conta is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', conta, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
  end if;
  execute q;
  if conta is not null then
    execute 'reset role';
  end if;
  return 'ok';
exception when others then
  get stacked diagnostics m = message_text;
  return case when m ~ '^\s*\{' then coalesce(m::jsonb->>'code', 'sem_code') else 'sqlstate:' || sqlstate end;
end $f$;
SQL
)

esperar_lock_ou_fim() {
  local app_b="$1" pid_b="$2"
  local i=0
  while [ "$i" -lt 80 ]; do
    if ! kill -0 "$pid_b" 2>/dev/null; then
      echo "terminou"
      return 0
    fi
    local wait_t
    wait_t=$(psql_cmd -c "select coalesce((select wait_event_type from pg_stat_activity where application_name = '$app_b' limit 1), '');")
    if [ "$wait_t" = "Lock" ]; then
      echo "travou"
      return 0
    fi
    sleep 0.05
    i=$((i + 1))
  done
  echo "timeout"
}

rodar_deterministico() {
  local m="$1" papel="$2" primeiro="$3" esp_ex="$4" esp_ac="$5" esp_membros="$6" esp_sem_membros="$7" desc="$8"
  montar_mundo "$m" "$papel"

  local u_admin u_conv e_casa tok app_a app_b fifo_a out_a out_b
  u_admin=$(id "$m" 1)
  u_conv=$(id "$m" 2)
  e_casa=$(id "$m" 10)
  tok=$(token "$m")
  app_a="c769_${RUN}_${m}_a"
  app_b="c769_${RUN}_${m}_b"
  fifo_a="$TMP/fifo_${m}"
  out_a="$TMP/out_${m}_a"
  out_b="$TMP/out_${m}_b"
  mkfifo "$fifo_a"

  local sql_ex="select privado.excluir_conta('$u_admin'::uuid)"
  local sql_ac="select public.aceitar_convite_membro('$tok')"

  if [ "$primeiro" = "excluir" ]; then
    (
      docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 < "$fifo_a" > "$out_a" 2>&1
    ) &
    local pid_a=$!
    exec 3>"$fifo_a"
    cat >&3 <<SQL
set application_name = '$app_a';
$AUX
begin;
select 'A:' || pg_temp.tentar(null, \$\$ $sql_ex \$\$);
SQL
    # Aguarda a sessão A concluir o statement e estar 'idle in transaction'
    local w=0
    while [ "$w" -lt 80 ]; do
      local st
      st=$(psql_cmd -c "select coalesce((select state from pg_stat_activity where application_name = '$app_a' limit 1), '');")
      [ "$st" = "idle in transaction" ] && break
      sleep 0.05
      w=$((w + 1))
    done

    (
      docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 <<SQL > "$out_b" 2>&1
set application_name = '$app_b';
$AUX
select 'B:' || pg_temp.tentar('$u_conv'::uuid, \$\$ $sql_ac \$\$);
SQL
    ) &
    local pid_b=$!

    local est_b
    est_b=$(esperar_lock_ou_fim "$app_b" "$pid_b")
    echo "commit;" >&3
    exec 3>&-
    wait "$pid_a" "$pid_b"

    local res_ex res_ac
    res_ex=$(grep '^A:' "$out_a" | tail -n 1 | sed 's/^A://')
    res_ac=$(grep '^B:' "$out_b" | tail -n 1 | sed 's/^B://')
  else
    (
      docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 < "$fifo_a" > "$out_a" 2>&1
    ) &
    local pid_a=$!
    exec 3>"$fifo_a"
    cat >&3 <<SQL
set application_name = '$app_a';
$AUX
begin;
select 'A:' || pg_temp.tentar('$u_conv'::uuid, \$\$ $sql_ac \$\$);
SQL
    local w=0
    while [ "$w" -lt 80 ]; do
      local st
      st=$(psql_cmd -c "select coalesce((select state from pg_stat_activity where application_name = '$app_a' limit 1), '');")
      [ "$st" = "idle in transaction" ] && break
      sleep 0.05
      w=$((w + 1))
    done

    (
      docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 <<SQL > "$out_b" 2>&1
set application_name = '$app_b';
$AUX
select 'B:' || pg_temp.tentar(null, \$\$ $sql_ex \$\$);
SQL
    ) &
    local pid_b=$!

    local est_b
    est_b=$(esperar_lock_ou_fim "$app_b" "$pid_b")
    echo "commit;" >&3
    exec 3>&-
    wait "$pid_a" "$pid_b"

    local res_ac res_ex
    res_ac=$(grep '^A:' "$out_a" | tail -n 1 | sed 's/^A://')
    res_ex=$(grep '^B:' "$out_b" | tail -n 1 | sed 's/^B://')
  fi

  local estado
  estado=$(psql_cmd -c "select (select count(*) from public.membro_estabelecimento where estabelecimento_id = '$e_casa') || '|' || (select case when sem_membros_em is null then 'null' else 'set' end from public.estabelecimento where id = '$e_casa');")
  local got_membros="${estado%|*}"
  local got_sem="${estado#*|}"

  if [ "$est_b" != "travou" ]; then
    falhou "$desc: sessão B não ficou presa em trava (estado=$est_b; excluir=$res_ex, aceitar=$res_ac)"
  elif [ "$res_ex" != "$esp_ex" ] || [ "$res_ac" != "$esp_ac" ]; then
    falhou "$desc: esperado excluir=$esp_ex aceitar=$esp_ac, obtido excluir=$res_ex aceitar=$res_ac"
  elif [ "$got_membros" != "$esp_membros" ] || [ "$got_sem" != "$esp_sem_membros" ]; then
    falhou "$desc: estado esperado membros=$esp_membros sem_membros_em=$esp_sem_membros, obtido membros=$got_membros sem_membros_em=$got_sem"
  else
    ok "$desc (B travou em Lock; excluir=$res_ex, aceitar=$res_ac, membros=$got_membros, sem_membros_em=$got_sem)"
  fi
}

echo "Corrida excluir_conta x aceitar_convite_membro (RUN=$RUN, RODADAS=$RODADAS)"

# 1. excluir_conta segura -> aceitar_convite_membro chega
rodar_deterministico 1 "operador" "excluir" "ok" "convite_invalido" "0" "set" \
  "1. excluir_conta segura, aceitar_convite_membro chega"

# 2. aceitar_convite_membro (operador) segura -> excluir_conta chega
rodar_deterministico 2 "operador" "aceitar" "administrador_unico" "ok" "2" "null" \
  "2. aceitar_convite_membro (operador) segura, excluir_conta chega"

# 3. aceitar_convite_membro (administrador) segura -> excluir_conta chega
rodar_deterministico 3 "administrador" "aceitar" "ok" "ok" "1" "null" \
  "3. aceitar_convite_membro (administrador) segura, excluir_conta chega"

# 4. Disparo simultâneo em paralelo (RODADAS rodadas, alternando operador e administrador)
deadlocks=0
invariante_quebrado=0
for r in $(seq 1 "$RODADAS"); do
  m=$((10 + r))
  papel="operador"
  [ $((r % 2)) -eq 0 ] && papel="administrador"
  montar_mundo "$m" "$papel"
  u_admin=$(id "$m" 1)
  u_conv=$(id "$m" 2)
  e_casa=$(id "$m" 10)
  tok=$(token "$m")
  out_ex="$TMP/sim_${m}_ex"
  out_ac="$TMP/sim_${m}_ac"

  (
    docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 <<SQL > "$out_ex" 2>&1
$AUX
select pg_temp.tentar(null, \$\$ select privado.excluir_conta('$u_admin'::uuid) \$\$);
SQL
  ) &
  pid1=$!
  (
    docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 <<SQL > "$out_ac" 2>&1
$AUX
select pg_temp.tentar('$u_conv'::uuid, \$\$ select public.aceitar_convite_membro('$tok') \$\$);
SQL
  ) &
  pid2=$!
  wait "$pid1" "$pid2"

  rx=$(tail -n 1 "$out_ex")
  ra=$(tail -n 1 "$out_ac")
  if [ "$rx" = "sqlstate:40P01" ] || [ "$ra" = "sqlstate:40P01" ]; then
    deadlocks=$((deadlocks + 1))
  fi
  if [[ "$rx" == sqlstate:* ]] || [[ "$ra" == sqlstate:* ]]; then
    invariante_quebrado=$((invariante_quebrado + 1))
    echo "    rodada $r erro inesperado: papel=$papel excluir=$rx aceitar=$ra" >&2
  fi

  inv=$(psql_cmd -c "select ((select count(*) from public.membro_estabelecimento where estabelecimento_id = '$e_casa') = 0) = ((select sem_membros_em is not null from public.estabelecimento where id = '$e_casa'));")
  if [ "$inv" != "t" ]; then
    invariante_quebrado=$((invariante_quebrado + 1))
    echo "    rodada $r falhou invariante: papel=$papel excluir=$rx aceitar=$ra" >&2
  fi
done

if [ "$deadlocks" -gt 0 ] || [ "$invariante_quebrado" -gt 0 ]; then
  falhou "4. disparo simultâneo ($RODADAS rodadas): deadlocks=$deadlocks, invariante_quebrado=$invariante_quebrado"
else
  ok "4. disparo simultâneo ($RODADAS rodadas): 0 deadlocks (40P01), invariante (sem_membros_em <-> 0 membros) mantido em todas"
fi

# Cancelar o convite x aceitar: entra na CI junto deste roteiro, sem passo novo.
./scripts/corrida-cancelar-convite.sh || falha=1

exit "$falha"
