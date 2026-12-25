#!/usr/bin/env bash
# Corridas de duas pessoas da equipe sobre a mesma foto (20261225180000), com duas conexões de verdade, só no banco local.
#   A. As duas abrem ao mesmo tempo: uma assume, a outra lê `em_analise_por_outra_pessoa`, e fica um registro e uma abertura.
#   B. As duas registram o mesmo e-mail ao mesmo tempo: um pedido só, e as duas recebem o mesmo número.
#   C. A mesma decisão duas vezes ao mesmo tempo: uma decide, a outra lê que já estava decidida, e a foto é mandada publicar uma vez.
#   D. Decisão × troca da foto pelo dono, nas duas ordens. Ou a decisão vem antes e a troca tira a foto decidida, que não é
#      publicada, ou a troca vem antes e a decisão lê `foto_trocada`.
# Uso: [DB_CONTAINER=…] [RODADAS=10] ./scripts/corrida-foto-pela-pessoa.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
TMP=$(mktemp -d)
RUN=$(( (RANDOM % 90000) + 10000 ))
DONO="f0$(printf %06d "$RUN")-0000-4000-8000-000000000001"
UMA="f0$(printf %06d "$RUN")-0000-4000-8000-000000000002"
OUTRA="f0$(printf %06d "$RUN")-0000-4000-8000-000000000003"
falhas=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falhas=$((falhas + 1)); }
recurso=$(psql -c "select foto_de_perfil from privado.configuracao_app limit 1" </dev/null) || { echo "sem banco local em $DB" >&2; exit 2; }

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table fotos on commit drop as select id, storage_path from privado.midia where dono_usuario_id = '$DONO';
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_foto_pessoa where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' in (select id::text from fotos);
delete from storage.objects where bucket_id = 'midia-perfil' and name in (select storage_path from fotos);
delete from privado.midia_link_leitura where midia_id in (select id from fotos);
delete from privado.revisao_de_foto_abertura where revisao_id in (select id from privado.revisao_de_foto where usuario_id = '$DONO');
delete from privado.revisao_de_foto where usuario_id = '$DONO';
delete from privado.midia where id in (select id from fotos);
delete from privado.conta_equipe where usuario_id in ('$UMA', '$OUTRA');
delete from public.profissional where usuario_id = '$DONO';
delete from public.usuario where id in ('$DONO', '$UMA', '$OUTRA');
update privado.configuracao_app set foto_de_perfil = '${recurso:-f}';
commit;
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 2; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$DONO', 'profissional', 'Conta Sintética', 'corrida-pessoa-$RUN@frila.test', '1990-01-01', '2026-11-13', now()),
       ('$UMA', 'profissional', 'Equipe Sintética', 'corrida-pessoa-b-$RUN@frila.test', '1990-01-01', '2026-11-13', now()),
       ('$OUTRA', 'profissional', 'Equipe Sintética', 'corrida-pessoa-c-$RUN@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$DONO', '$DONO', 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values ('$UMA'), ('$OUTRA');
update privado.configuracao_app set foto_de_perfil = true;
SQL

COMO="select set_config('request.jwt.claims', '{\"sub\":\"$DONO\",\"role\":\"authenticated\"}', true); set local role authenticated;"
# Cada rodada começa sem foto viva e sem pedido.
zerar() {
  psql >/dev/null <<SQL
update privado.midia set estado = 'removida' where dono_usuario_id = '$DONO' and estado <> 'removida';
delete from privado.revisao_de_foto where usuario_id = '$DONO';
delete from pgmq.q_foto_pessoa where message ->> 'midia_id' in (select id::text from privado.midia where dono_usuario_id = '$DONO');
SQL
}
# Uma foto em `enviando` com o arquivo no bucket; devolve a id.
enviando() {
  local id
  id=$(psql -c "select gen_random_uuid()" </dev/null)
  psql >/dev/null <<SQL
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado, upload_token_hash, upload_expira_em)
values ('$id', '$DONO', 'profissional', 'foto_perfil', 'perfil/$id.jpg', 'image/jpeg', 1000, 'enviando', encode(sha256(convert_to('$id', 'UTF8')), 'hex'), now() + interval '15 minutes');
insert into storage.objects (bucket_id, name) values ('midia-perfil', 'perfil/$id.jpg');
SQL
  echo "$id"
}
esperando() { # a nova análise que saiu da fila automática: espera uma pessoa
  local id
  id=$(enviando)
  psql -c "update privado.midia set estado = 'em_analise', nova_analise_pedida_em = now() where id = '$id'" </dev/null >/dev/null
  echo "$id"
}
abrir() { echo "begin; select 'abriu' from privado.operacao_abrir_foto('$1', '$2'); select pg_sleep($3); commit;"; }
decidir() { echo "begin; select privado.operacao_decidir_foto('$1', 'aprovar', null, null, '$UMA') ->> 'ja_estava_decidida'; select pg_sleep($2); commit;"; }
registrar() { echo "begin; select privado.operacao_registrar_pedido_de_foto('$DONO', now() - interval '1 minute', '$1') ->> 'pedido_id'; select pg_sleep(0.3); commit;"; }
confirmar() { echo "begin; $COMO select public.confirmar_upload_midia('$1') ->> 'estado'; reset role; select pg_sleep($2); commit;"; }
um() { psql -c "$1" </dev/null; }
publicar_na_fila() { um "select count(*) from pgmq.q_foto_pessoa where message ->> 'midia_id' = '$1' and message ->> 'acao' = 'publicar'"; }

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  zerar
  foto=$(esperando)
  abrir "$foto" "$UMA" 0.3 | psql > "$TMP/um" 2>&1 &
  abrir "$foto" "$OUTRA" 0.3 | psql > "$TMP/dois" 2>&1 &
  wait
  abriram=$(cat "$TMP/um" "$TMP/dois" | grep -c '^abriu')
  recusas=$(cat "$TMP/um" "$TMP/dois" | grep -c '^ERROR.*em_analise_por_outra_pessoa')
  fim="$abriram $recusas $(um "select count(*) from privado.revisao_de_foto where midia_id = '$foto'") $(um "select count(*) from privado.revisao_de_foto_abertura a join privado.revisao_de_foto r on r.id = a.revisao_id where r.midia_id = '$foto'")"
  [ "$fim" = "1 1 1 1" ] || { falhou "duas abrindo, rodada $rodada: $fim, esperava 1 1 1 1"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falhas" = "$antes" ] && echo "✓ duas pessoas abrindo: em $RODADAS disputas, uma assumiu e a outra leu em_analise_por_outra_pessoa"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  zerar
  foto=$(enviando)
  psql -c "update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada' where id = '$foto'" </dev/null >/dev/null
  psql -c "update privado.midia set recusada_em = now() - interval '1 hour' where id = '$foto'" </dev/null >/dev/null
  registrar "$UMA" | psql > "$TMP/um" 2>&1 &
  registrar "$OUTRA" | psql > "$TMP/dois" 2>&1 &
  wait
  numeros=$(cat "$TMP/um" "$TMP/dois" | grep -E '^[0-9a-f-]{36}$' | sort -u | wc -l | tr -d ' ')
  recebidos=$(cat "$TMP/um" "$TMP/dois" | grep -cE '^[0-9a-f-]{36}$')
  fim="$numeros $recebidos $(um "select count(*) from privado.revisao_de_foto where midia_id = '$foto'") $(um "select count(*) from pgmq.q_foto_pessoa where message ->> 'midia_id' = '$foto'")"
  [ "$fim" = "1 2 1 1" ] || { falhou "dois registros, rodada $rodada: $fim, esperava 1 2 1 1"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falhas" = "$antes" ] && echo "✓ dois registros do mesmo e-mail: em $RODADAS disputas, um pedido só"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  zerar
  foto=$(esperando)
  abrir "$foto" "$UMA" 0 | psql > /dev/null 2>&1
  decidir "$foto" 0.3 | psql > "$TMP/um" 2>&1 &
  decidir "$foto" 0.3 | psql > "$TMP/dois" 2>&1 &
  wait
  fim="$(cat "$TMP/um" "$TMP/dois" | grep -E '^(true|false)$' | sort | tr '\n' ' ')$(publicar_na_fila "$foto")"
  [ "$fim" = "false true 1" ] || { falhou "a mesma decisão duas vezes, rodada $rodada: $fim, esperava false true 1"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falhas" = "$antes" ] && echo "✓ a mesma decisão duas vezes: em $RODADAS disputas, uma decidiu e a foto foi mandada publicar uma vez"

antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  zerar
  velha=$(esperando) nova=$(enviando)
  abrir "$velha" "$UMA" 0 | psql > /dev/null 2>&1
  if (( rodada % 2 )); then
    decidir "$velha" 0.6 | psql > "$TMP/um" 2>&1 & sleep 0.2; confirmar "$nova" 0 | psql > "$TMP/dois" 2>&1 &
    wait
    resposta=$(grep -E '^(true|false)$' "$TMP/um")
    esperado="false removida em_analise mudou"
  else
    confirmar "$nova" 0.6 | psql > "$TMP/dois" 2>&1 & sleep 0.2; decidir "$velha" 0 | psql > "$TMP/um" 2>&1 &
    wait
    resposta=$(grep -o 'foto_trocada' "$TMP/um" | head -1)
    esperado="foto_trocada removida em_analise mudou"
  fi
  fim="$resposta $(um "select estado from privado.midia where id = '$velha'") $(um "select estado from privado.midia where id = '$nova'") $(um "select privado.publicar_foto_decidida('$velha')")"
  [ "$fim" = "$esperado" ] || { falhou "decisão × troca, rodada $rodada: $fim, esperava $esperado"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falhas" = "$antes" ] && echo "✓ decisão × troca: em $RODADAS disputas, a foto trocada nunca foi publicada"
exit $((falhas > 0))
