#!/usr/bin/env bash
# `cadastrar_estabelecimento` com pedidos no ar ao mesmo tempo.
#
# O pgTAP roda numa sessão só e não enxerga corrida. Aqui são conexões de verdade: a sessão A faz a parte dela e segura o commit
# com `pg_sleep`; a sessão B dispara enquanto isso.
#
#   mesmo dono        B espera A e recebe o estabelecimento que A criou
#   outra conta       B espera A e recebe 409 documento_ja_cadastrado, sem virar membro de nada
#   sem ninguém       duas contas pedem o documento de um estabelecimento sem equipe: um novo só, e a outra recebe 409
#   exclusão          o cadastro chega com a exclusão do único dono ainda sem commit: 409, e depois passa
#   convite antes     o convite é aceito e o cadastro chega antes do commit: o número não sai
#   cadastro antes    o número sai e o aceite chega antes do commit: o convite é recusado
#   limite            20 pedidos ao mesmo tempo da mesma conta: 5 recusas por documento, o resto 429
#
# Defesa contra passar por motivo errado: nos cenários em que B tem de esperar, o script confere em `pg_stat_activity` que ela
# ficou de fato esperando lock enquanto A segurava o commit. Se não esperou, a corrida não aconteceu e nada se prova.
#
# O documento é o CNPJ reservado de noves, que não passa na validação e por isso não é de ninguém. A linha que o libera e o que o
# script cria saem ao final.
#
# Uso:  ./scripts/corrida-cadastrar-estabelecimento.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
SEGURA=${SEGURA:-4}   # segundos que A segura o commit
DOC=99999999999902

psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

ok()    { printf '  ✓ %s\n' "$1"; }
falhou(){ printf '  ✗ %s\n' "$1" >&2; falha=1; }

TMP=$(mktemp -d)
falha=0
CONTAS=()

uuid() { python3 -c 'import uuid; print(uuid.uuid4())'; }

# Os estabelecimentos das contas deste script, com o número ou sem ele.
apagar_casas() {
  local lista
  lista=$(printf "'%s'," "${CONTAS[@]}"); lista=${lista%,}
  psql >/dev/null <<SQL
create temp table minhas as
  select id from public.estabelecimento where documento = '$DOC'
  union select estabelecimento_id from privado.casa_saida where usuario_id in ($lista)
  union select estabelecimento_id from public.membro_estabelecimento where usuario_id in ($lista);
delete from privado.convite_membro where estabelecimento_id in (select id from minhas);
delete from public.membro_estabelecimento where estabelecimento_id in (select id from minhas);
delete from public.estabelecimento where id in (select id from minhas);
delete from privado.recusa_de_cadastro where usuario_id in ($lista);
SQL
}

limpar() {
  local c
  if [ ${#CONTAS[@]} -gt 0 ]; then
    apagar_casas || echo "  aviso: a limpeza falhou; sobrou dado das contas deste script" >&2
    for c in "${CONTAS[@]}"; do
      # A conta que excluiu ou aceitou convite pode estar presa a uma linha de auditoria: fica anonimizada.
      psql >/dev/null 2>&1 <<SQL || true
delete from public.usuario where id = '$c';
delete from auth.users where id = '$c';
SQL
    done
  fi
  psql >/dev/null <<SQL || echo "  aviso: a linha do documento de teste ficou na tabela" >&2
delete from privado.documento_de_teste where documento = '$DOC';
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

n=$(psql -tAc "select count(*) from public.estabelecimento where documento = '$DOC'")
[ "$n" = "0" ] || { echo "já há um estabelecimento com o documento de teste neste banco; apague-o antes" >&2; exit 1; }
psql -c "insert into privado.documento_de_teste (documento) values ('$DOC') on conflict do nothing" >/dev/null || exit 1

# As contas de contratante, criadas pela RPC, como o app cria. A conta criada sai em NOVA.
criar() {
  NOVA=$(uuid)
  CONTAS+=("$NOVA")
  psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, email_confirmed_at,
                        raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
                        is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$NOVA', 'authenticated', 'authenticated',
        'corrida-$NOVA@frila.test', now(), '{"provider":"email"}', '{}', now(), now(), false, false);
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"$NOVA","role":"authenticated"}', true);
select public.criar_conta('contratante', 'Corrida', null, '1980-01-01', '2026-09-22');
commit;
SQL
}

cadastro="select public.cadastrar_estabelecimento('Bar da Corrida', '$DOC', 'food_service',
            'SCLN 405, Asa Norte', '{\"latitude\":-15.7942,\"longitude\":-47.8822}')"

# sessão <nome> <uuid> <segurar?> <comando> — a saída é a resposta e, na última linha, o status.
sessao() {
  local espera=""
  [ "$3" = sim ] && espera="select pg_sleep($SEGURA) \\g /dev/null"
  psql -tA <<SQL
set application_name = 'corrida_$1';
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"$2","role":"authenticated"}', true) \\g /dev/null
$4;
select 'status=' || coalesce(nullif(current_setting('response.status', true), ''), '200');
$espera
commit;
SQL
}

campo() { python3 -c "import json,sys; print(json.loads(sys.stdin.readline())['$1'])" 2>/dev/null; }
status() { sed -n 's/^status=//p' "$1"; }

esperar_estado() { # application_name condição
  for _ in $(seq 1 50); do
    n=$(psql -tAc "select count(*) from pg_stat_activity where application_name = '$1' and $2")
    [ "$n" = "1" ] && return 0
    sleep 0.1
  done
  return 1
}

# rodada <rótulo> <quem em A> <comando de A> <quem em B> <comando de B> <B espera? sim|nao>
rodada() {
  echo "▸ $1"
  sessao a "$2" sim "$3" >"$TMP/a.out" 2>"$TMP/a.err" &
  local pa=$!
  esperar_estado corrida_a "query like '%pg_sleep%'" \
    || { falhou "a sessão A não chegou a segurar o commit: $(tr '\n' ' ' <"$TMP/a.err")"; wait $pa; return 1; }
  sessao b "$4" nao "$5" >"$TMP/b.out" 2>"$TMP/b.err" &
  local pb=$!
  if [ "$6" = sim ]; then
    if esperar_estado corrida_b "wait_event_type = 'Lock'"; then
      ok "B ficou esperando o lock de A — a corrida aconteceu"
    else
      falhou "B não esperou A; a corrida não aconteceu e o resultado não prova nada"
    fi
  fi
  wait $pb
  if [ "$6" != sim ]; then
    n=$(psql -tAc "select count(*) from pg_stat_activity where application_name = 'corrida_a' and query like '%pg_sleep%'")
    [ "$n" = "1" ] && ok "B respondeu com o commit de A ainda pendente" || falhou "A já tinha terminado: a corrida não aconteceu"
  fi
  wait $pa || { falhou "a sessão A falhou: $(tr '\n' ' ' <"$TMP/a.err")"; return 1; }
}

sem_numero_e_sem_equipe() { # id da casa antiga
  [ "$(psql -tAc "select (documento is null and documento_liberado_em is not null)::text || ' ' ||
                        (select count(*) from public.membro_estabelecimento where estabelecimento_id = e.id)
                   from public.estabelecimento e where id = '$1'")" = "true 0" ]
}
vinculos() { psql -tAc "select count(*) from public.membro_estabelecimento where usuario_id = '$1'"; }
casas_com_numero() { psql -tAc "select count(*) from public.estabelecimento where documento = '$DOC'"; }
excluir() { psql -c "select privado.excluir_conta('$1')" >/dev/null; }

criar; DONO=$NOVA
criar; OUTRO=$NOVA

# ── Mesmo dono, dois pedidos ao mesmo tempo ────────────────────────────────────
rodada "mesmo dono, dois pedidos ao mesmo tempo" "$DONO" "$cadastro" "$DONO" "$cadastro" sim
id_a=$(campo id <"$TMP/a.out"); id_b=$(campo id <"$TMP/b.out")
[ -n "$id_a" ] && [ "$id_a" = "$id_b" ] && ok "os dois receberam o mesmo estabelecimento" \
  || falhou "A recebeu '$id_a' e B '$id_b': $(tr '\n' ' ' <"$TMP/b.err")"
[ "$(campo papel <"$TMP/b.out")" = "administrador" ] && ok "e B como administrador" || falhou "B sem o papel"
[ "$(casas_com_numero)" = "1" ] && ok "uma linha só" || falhou "$(casas_com_numero) linhas para o documento"
[ "$(vinculos "$DONO")" = "1" ] && ok "um vínculo só" || falhou "$(vinculos "$DONO") vínculos"
apagar_casas

# ── Outra conta, ao mesmo tempo ────────────────────────────────────────────────
rodada "outra conta com o mesmo documento, ao mesmo tempo" "$DONO" "$cadastro" "$OUTRO" "$cadastro" sim
if [ "$(status "$TMP/b.out")" = "409" ] && [ "$(campo code <"$TMP/b.out")" = "documento_ja_cadastrado" ]; then
  ok "B recebeu 409 documento_ja_cadastrado"
else
  falhou "B deveria receber 409; recebeu: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
fi
[ "$(vinculos "$OUTRO")" = "0" ] && ok "e não virou membro de nada" || falhou "a outra conta tem vínculo"
ANTIGA=$(campo id <"$TMP/a.out")

# ── Estabelecimento sem ninguém: duas contas ao mesmo tempo ────────────────────
excluir "$DONO"
criar; TERCEIRO=$NOVA
rodada "sem ninguém na equipe, duas contas ao mesmo tempo" "$OUTRO" "$cadastro" "$TERCEIRO" "$cadastro" sim
NOVA_CASA=$(campo id <"$TMP/a.out")
[ -n "$NOVA_CASA" ] && [ "$NOVA_CASA" != "$ANTIGA" ] && ok "A recebeu um estabelecimento novo" || falhou "A recebeu '$NOVA_CASA'"
[ "$(status "$TMP/b.out")" = "409" ] && ok "B recebeu 409" || falhou "B: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
[ "$(casas_com_numero)" = "1" ] && ok "um estabelecimento só com o número" || falhou "$(casas_com_numero) com o número"
sem_numero_e_sem_equipe "$ANTIGA" && ok "a antiga ficou sem o número e sem equipe" || falhou "a antiga não ficou como devia"
apagar_casas

# ── A exclusão do único dono ainda sem commit ──────────────────────────────────
criar; DONO=$NOVA
criar; OUTRO=$NOVA
ANTIGA=$(sessao a "$DONO" nao "$cadastro" | campo id)
echo "▸ cadastro com a exclusão do único dono ainda sem commit"
psql >/dev/null 2>"$TMP/a.err" <<SQL &
set application_name = 'corrida_a';
begin;
select privado.excluir_conta('$DONO');
select pg_sleep($SEGURA);
commit;
SQL
pa=$!
esperar_estado corrida_a "query like '%pg_sleep%'" || falhou "a exclusão não chegou a segurar o commit: $(cat "$TMP/a.err")"
sessao b "$OUTRO" nao "$cadastro" >"$TMP/b.out" 2>"$TMP/b.err"
[ "$(status "$TMP/b.out")" = "409" ] && ok "antes do commit: 409" || falhou "B: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
wait $pa || falhou "a exclusão falhou: $(cat "$TMP/a.err")"
sessao b "$OUTRO" nao "$cadastro" >"$TMP/b.out" 2>"$TMP/b.err"
[ "$(status "$TMP/b.out")" = "200" ] && sem_numero_e_sem_equipe "$ANTIGA" && ok "depois do commit, passa" \
  || falhou "depois do commit: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
apagar_casas

# ── Convite aceito contra cadastro, nas duas ordens ────────────────────────────
# Um estabelecimento antigo, com um convite que ainda vale, e de onde o único membro saiu. A saída é a de verdade: o vínculo
# apagado, e o gatilho grava o que o banco precisa saber.
convidado_e_casa_antiga() {
  criar; CONVIDADO=$NOVA
  criar; OUTRO=$NOVA
  criar; ANTERIOR=$NOVA
  ANTIGA=$(sessao a "$ANTERIOR" nao "$cadastro" | campo id)
  [ -n "$ANTIGA" ] || { echo "o estabelecimento antigo não foi criado" >&2; exit 1; }
  TOKEN="corrida-$ANTIGA"
  psql >/dev/null <<SQL || exit 1
insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em)
values ('$ANTIGA', 'corrida-$CONVIDADO@frila.test', 'administrador', '$ANTERIOR',
        encode(sha256(convert_to('$TOKEN', 'UTF8')), 'hex'), privado.agora() + interval '1 day');
delete from public.membro_estabelecimento where estabelecimento_id = '$ANTIGA';
SQL
  aceite="select public.aceitar_convite_membro('$TOKEN')"
}

convidado_e_casa_antiga
rodada "convite aceito, e o cadastro chega antes do commit" "$CONVIDADO" "$aceite" "$OUTRO" "$cadastro" sim
[ "$(status "$TMP/b.out")" = "409" ] && ok "o cadastro recebeu 409" || falhou "B: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
[ "$(psql -tAc "select documento from public.estabelecimento where id = '$ANTIGA'")" = "$DOC" ] \
  && ok "e o número ficou: há gente na equipe" || falhou "o número saiu de um estabelecimento com equipe"
apagar_casas

convidado_e_casa_antiga
rodada "o número sai, e o aceite chega antes do commit" "$OUTRO" "$cadastro" "$CONVIDADO" "$aceite" sim
grep -q 'convite_invalido' "$TMP/b.err" && ok "o convite foi recusado" || falhou "B: $(cat "$TMP/b.out" "$TMP/b.err" | tr '\n' ' ')"
sem_numero_e_sem_equipe "$ANTIGA" && ok "a antiga ficou sem o número e sem equipe" || falhou "a antiga não ficou como devia"
apagar_casas

# ── O limite com pedidos ao mesmo tempo ────────────────────────────────────────
echo "▸ 20 pedidos ao mesmo tempo da mesma conta, contra um documento em uso"
criar; DONO=$NOVA
criar; OUTRO=$NOVA
sessao a "$DONO" nao "$cadastro" >/dev/null
for i in $(seq 1 20); do
  psql -tA >"$TMP/l$i.out" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"$OUTRO","role":"authenticated"}', true) \\g /dev/null
$cadastro;
select 'status=' || coalesce(nullif(current_setting('response.status', true), ''), '200');
select pg_sleep(0.3) \\g /dev/null
commit;
SQL
done
wait
n409=$(grep -l '^status=409' "$TMP"/l*.out | wc -l | tr -d ' ')
n429=$(grep -l 'limite_excedido' "$TMP"/l*.out | wc -l | tr -d ' ')
gravadas=$(psql -tAc "select count(*) from privado.recusa_de_cadastro where usuario_id = '$OUTRO'")
[ "$n409" = "5" ] && ok "5 receberam 409" || falhou "$n409 receberam 409"
[ "$n429" = "15" ] && ok "15 receberam 429" || falhou "$n429 receberam 429"
[ "$gravadas" = "5" ] && ok "5 recusas gravadas" || falhou "$gravadas recusas gravadas"

echo
if [ $falha -ne 0 ]; then
  echo "Corrida no cadastro: FALHOU"
  exit 1
fi
echo "Corrida no cadastro: ok"
