#!/usr/bin/env bash
# Corridas da troca da foto que espera uma nova análise (20261225170000), com duas conexões de verdade, só no banco local.
#   A. Troca no meio da análise antiga: o moderador aprova a pendente enquanto a pessoa manda outra, nas duas ordens. Ou a
#      antiga é aprovada antes de sair, ou sai e a aprovação não a alcança. Nunca as duas, e nunca uma foto em análise a mais.
#   B. Duas trocas ao mesmo tempo: uma entra, a outra lê `limite_atingido`, e sobra uma foto em análise.
#   C. Denúncia × validador do expurgo, sobre a foto removida: a denúncia que chega primeiro é esperada e a segura; a que chega com o
#      validador no meio espera a resposta dele, e a conferência seguinte já a vê.
# Uso: [DB_CONTAINER=…] [RODADAS=10] ./scripts/corrida-troca-de-foto.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
TMP=$(mktemp -d)
RUN=$(( (RANDOM % 90000) + 10000 ))
DONO="df$(printf %06d "$RUN")-0000-4000-8000-000000000001"
OUTRA="df$(printf %06d "$RUN")-0000-4000-8000-000000000002"
falha=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }
recurso=$(psql -c "select foto_de_perfil from privado.configuracao_app limit 1" </dev/null) || { echo "sem banco local em $DB" >&2; exit 2; }

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table fotos on commit drop as select id, storage_path from privado.midia where dono_usuario_id = '$DONO';
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' in (select id::text from fotos);
delete from storage.objects where bucket_id = 'midia-perfil' and name in (select storage_path from fotos);
delete from public.ocorrencia where autor_id = '$OUTRA';
delete from privado.midia where id in (select id from fotos);
delete from public.profissional where usuario_id = '$DONO';
delete from public.usuario where id in ('$DONO', '$OUTRA');
update privado.configuracao_app set foto_de_perfil = '${recurso:-f}';
commit;
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 2; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$DONO', 'profissional', 'Pessoa Sintética', 'corrida-troca-$RUN@frila.test', '1990-01-01', '2026-11-13', now()),
       ('$OUTRA', 'profissional', 'Outra Sintética', 'corrida-troca-b-$RUN@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$DONO', '$DONO', 'POINT(-47.8822 -15.7852)');
update privado.configuracao_app set foto_de_perfil = true;
SQL

COMO="select set_config('request.jwt.claims', '{\"sub\":\"$DONO\",\"role\":\"authenticated\"}', true); set local role authenticated;"
zerar() { psql -c "update privado.midia set estado = 'removida' where dono_usuario_id = '$DONO' and estado <> 'removida'" </dev/null >/dev/null; }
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
pendente() { # a foto que espera uma nova análise
  local id
  id=$(enviando)
  psql -c "update privado.midia set estado = 'em_analise', nova_analise_pedida_em = now() where id = '$id'" </dev/null >/dev/null
  echo "$id"
}
confirmar() { echo "begin; $COMO select public.confirmar_upload_midia('$1') ->> 'estado'; reset role; select pg_sleep($2); commit;"; }
aprovar() { echo "begin; select 1 from privado.midia where id = '$1' and estado = 'em_analise' for update; select pg_sleep($2); update privado.midia set estado = 'aprovada' where id = '$1' and estado = 'em_analise' returning 'aprovou'; commit;"; }
estado() { psql -c "select estado from privado.midia where id = '$1'" </dev/null; }
em_analise() { psql -c "select count(*) from privado.midia where dono_usuario_id = '$DONO' and estado = 'em_analise'" </dev/null; }

for rodada in $(seq 1 "$RODADAS"); do
  zerar
  velha=$(pendente) nova=$(enviando)
  if (( rodada % 2 )); then
    aprovar "$velha" 0.6 | psql > "$TMP/um" 2>&1 & sleep 0.2; confirmar "$nova" 0 | psql > "$TMP/dois" 2>&1 &
    esperado="aprovada em_analise 1"
  else
    confirmar "$nova" 0.6 | psql > "$TMP/dois" 2>&1 & sleep 0.2; aprovar "$velha" 0 | psql > "$TMP/um" 2>&1 &
    esperado="removida em_analise 1"
  fi
  wait
  fim="$(estado "$velha") $(estado "$nova") $(em_analise)"
  [ "$fim" = "$esperado" ] || { falhou "troca no meio da análise, rodada $rodada: $fim, esperava $esperado"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falha" = 0 ] && echo "✓ troca no meio da análise antiga: em $RODADAS disputas, quem chegou primeiro valeu"

for rodada in $(seq 1 "$RODADAS"); do
  zerar
  velha=$(pendente) b=$(enviando) c=$(enviando)
  confirmar "$b" 0.3 | psql > "$TMP/um" 2>&1 &
  confirmar "$c" 0.3 | psql > "$TMP/dois" 2>&1 &
  wait
  recusas=$(cat "$TMP/um" "$TMP/dois" | grep -c '^ERROR.*limite_atingido')
  fim="$(estado "$velha") $(em_analise) $recusas"
  [ "$fim" = "removida 1 1" ] || { falhou "duas trocas, rodada $rodada: $fim, esperava removida 1 1"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falha" = 0 ] && echo "✓ duas trocas ao mesmo tempo: em $RODADAS disputas, uma entrou e a outra leu limite_atingido"

denunciar() { echo "begin; insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo) values ('denuncia', '$OUTRA', '$DONO', '$1', 'outro'); select pg_sleep($2); commit;"; }
validar() { echo "begin; select 'apaga=' || privado.validar_expurgo_midia_perfil('$1', 'midia-perfil'); select pg_sleep($2); commit;"; }
antes_c=$falha
for rodada in $(seq 1 "$RODADAS"); do
  zerar
  foto=$(enviando)
  psql -c "update privado.midia set estado = 'removida' where id = '$foto'" </dev/null >/dev/null
  if (( rodada % 2 )); then
    denunciar "$foto" 0.6 | psql > "$TMP/um" 2>&1 & sleep 0.2; validar "$foto" 0 | psql > "$TMP/dois" 2>&1 &
    esperado="apaga=false"
  else
    validar "$foto" 0.6 | psql > "$TMP/dois" 2>&1 & sleep 0.2; denunciar "$foto" 0 | psql > "$TMP/um" 2>&1 &
    esperado="apaga=true"
  fi
  wait
  primeira=$(grep -o 'apaga=[a-z]*' "$TMP/dois")
  depois=$(psql -c "select 'apaga=' || privado.validar_expurgo_midia_perfil('$foto', 'midia-perfil')" </dev/null)
  [ "$primeira $depois" = "$esperado apaga=false" ] || { falhou "denúncia × validador, rodada $rodada: $primeira $depois, esperava $esperado apaga=false"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falha" = "$antes_c" ] && echo "✓ denúncia × validador: em $RODADAS disputas, a denúncia que veio antes segurou o arquivo"
exit "$falha"
