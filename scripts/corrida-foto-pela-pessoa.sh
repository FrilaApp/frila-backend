#!/usr/bin/env bash
# Corridas de duas pessoas da equipe sobre a mesma foto (20261225180000), com duas conexões de verdade, só no banco local.
#   A. As duas abrem ao mesmo tempo: uma assume, a outra lê `em_analise_por_outra_pessoa`, e fica um registro e uma abertura.
#   B. As duas registram o mesmo e-mail ao mesmo tempo: um pedido só, e as duas recebem o mesmo número.
#   C. A mesma decisão duas vezes ao mesmo tempo: uma decide, a outra lê que já estava decidida, e a foto é mandada publicar uma vez.
#   C2. Dois registros sobre a recusa cujo arquivo já saiu: uma marca de reenvio, e nenhuma outra depois de usada.
#   D. Decisão × troca da foto pelo dono, nas duas ordens. Ou a decisão vem antes e a troca tira a foto decidida, que não é
#      publicada, ou a troca vem antes e a decisão lê `foto_trocada`.
#   E a H. Exclusão da conta × aprovar, publicar, abrir e registrar o pedido, nas duas ordens. Quem chega depois da exclusão lê
#      `conta_excluida` (a publicação, `mudou`), nada é publicado para conta excluída, o pedido não fica aberto e nada trava.
#   I. Pedido pelo app × exclusão de quem pede, numa casa que continua: a foto nunca fica apontando para a conta excluída.
#   J. Registro pelo suporte × exclusão da pessoa do e-mail, e × a saída dela da casa: quem sai primeiro não ganha registro.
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
create temp table gente on commit drop as select id from public.usuario where id::text like 'f0$(printf %06d "$RUN")-%';
create temp table fotos on commit drop as select id, storage_path from privado.midia where dono_usuario_id in (select id from gente);
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_foto_pessoa where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' in (select id::text from fotos);
delete from storage.objects where bucket_id = 'midia-perfil' and name in (select storage_path from fotos);
delete from privado.midia_link_leitura where midia_id in (select id from fotos);
delete from privado.revisao_de_foto_abertura where revisao_id in (select id from privado.revisao_de_foto where usuario_id in (select id from gente));
delete from privado.revisao_de_foto where usuario_id in (select id from gente);
delete from privado.revisao_de_foto where estabelecimento_id::text like 'f0$(printf %06d "$RUN")-%';
delete from privado.midia where id in (select id from fotos);
delete from public.membro_estabelecimento where estabelecimento_id::text like 'f0$(printf %06d "$RUN")-%';
delete from public.estabelecimento where id::text like 'f0$(printf %06d "$RUN")-%';
delete from privado.conta_equipe where usuario_id in ('$UMA', '$OUTRA');
delete from public.notificacao where usuario_id in (select id from gente);
delete from public.profissional where usuario_id in (select id from gente);
delete from public.usuario where id in (select id from gente);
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

excluir() { echo "begin; select 'excluiu' from privado.excluir_conta('$1'); select pg_sleep($2); commit;"; }
aprovar() { echo "begin; select 'ok=' || (privado.operacao_decidir_foto('$1', 'aprovar', null, null, '$UMA') ->> 'decisao'); select pg_sleep($2); commit;"; }
publicar() { echo "begin; select 'ok=' || privado.publicar_foto_decidida('$1'); select pg_sleep($2); commit;"; }
abrindo() { echo "begin; select 'ok=abriu' from privado.operacao_abrir_foto('$1', '$UMA'); select pg_sleep($2); commit;"; }
pedindo() { echo "begin; select 'ok=' || (privado.operacao_registrar_pedido_de_foto('$DONO', now() - interval '1 minute', '$UMA') ->> 'resultado'); select pg_sleep($2); commit;"; }
# Uma conta nova por rodada: a exclusão não tem volta.
conta_nova() {
  SEQ=$((SEQ + 1))
  DONO="f0$(printf %06d "$RUN")-0000-4000-8000-1$(printf %011d "$SEQ")"
  psql >/dev/null <<SQL
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$DONO', 'profissional', 'Conta Sintética', 'corrida-pessoa-$RUN-$SEQ@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$DONO', '$DONO', 'POINT(-47.8822 -15.7852)');
SQL
}
SEQ=0

# <nome> <preparo> <operação> <resposta quando a operação chega antes> <resposta quando a exclusão chega antes>
com_exclusao() {
  local nome="$1" preparo="$2" operacao="$3" antes_ok="$4" depois="$5" antes=$falhas rodada foto resposta esperado aberto publicada
  for rodada in $(seq 1 "$RODADAS"); do
    conta_nova
    "$preparo"
    foto=$FOTO
    if (( rodada % 2 )); then
      "$operacao" "$foto" 0.5 | psql > "$TMP/um" 2>&1 & sleep 0.2; excluir "$DONO" 0 | psql > "$TMP/dois" 2>&1 &
      esperado=$antes_ok
    else
      excluir "$DONO" 0.5 | psql > "$TMP/dois" 2>&1 & sleep 0.2; "$operacao" "$foto" 0 | psql > "$TMP/um" 2>&1 &
      esperado=$depois
    fi
    wait
    resposta=$(grep -oE 'ok=[a-z_]+|conta_excluida' "$TMP/um" | head -1)
    # Depois de excluída a conta, a publicação que sobrou na fila não publica.
    publicada=$(um "select estado from privado.midia where id = '$foto'")
    if [ "$publicada" != aprovada ]; then um "select privado.publicar_foto_decidida('$foto')" >/dev/null; publicada=$(um "select estado from privado.midia where id = '$foto'"); fi
    aberto=$(um "select count(*) from privado.revisao_de_foto where usuario_id = '$DONO' and encerrada_em is null and (decisao is null or (decisao = 'aprovada' and publicada_em is null))")
    if grep -q 'deadlock' "$TMP/um" "$TMP/dois" || ! grep -q '^excluiu' "$TMP/dois"; then falhou "$nome, rodada $rodada: travou ou não excluiu"; cat "$TMP/um" "$TMP/dois" >&2; continue; fi
    [ "$resposta" = "$esperado" ] || { falhou "$nome, rodada $rodada: respondeu $resposta, esperava $esperado"; cat "$TMP/um" >&2; }
    [ "$aberto" = 0 ] || falhou "$nome, rodada $rodada: o pedido ficou aberto"
    # Só a publicação que terminou antes da exclusão deixa a foto publicada.
    [ "$publicada" != aprovada ] || [ "$resposta" = ok=publicada ] || falhou "$nome, rodada $rodada: publicada para conta excluída"
  done
  [ "$falhas" = "$antes" ] && echo "✓ exclusão × $nome: $RODADAS disputas, nada publicado para conta excluída, nada aberto e sem travamento"
}
na_fila() { FOTO=$(esperando); }
aberta() { FOTO=$(esperando); abrir "$FOTO" "$UMA" 0 | psql >/dev/null 2>&1; }
aprovada_na_fila() { aberta; um "select privado.operacao_decidir_foto('$FOTO', 'aprovar', null, null, '$UMA')" >/dev/null; }
recusada() {
  FOTO=$(enviando)
  um "update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada' where id = '$FOTO'" >/dev/null
  um "update privado.midia set recusada_em = now() - interval '1 hour' where id = '$FOTO'" >/dev/null
}

# Com o arquivo já apagado, a recusa dá a marca uma vez, mesmo com dois registros ao mesmo tempo.
respondendo() { echo "begin; select r ->> 'resultado', coalesce(r ->> 'pedido_id', '-') from (select privado.operacao_registrar_pedido_de_foto('$DONO', now() - interval '1 minute', '$1') as r) x; select pg_sleep(0.3); commit;"; }
antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  conta_nova
  recusada
  um "update privado.midia set estado = 'expurgada' where id = '$FOTO'" >/dev/null
  respondendo "$UMA" | psql > "$TMP/um" 2>&1 &
  respondendo "$OUTRA" | psql > "$TMP/dois" 2>&1 &
  wait
  numeros=$(cat "$TMP/um" "$TMP/dois" | grep '^arquivo_ja_apagado|' | sort -u | wc -l | tr -d ' ')
  fim="$numeros $(um "select count(*) from privado.revisao_de_foto where usuario_id = '$DONO'")"
  [ "$fim" = "1 1" ] || { falhou "dois registros sem o arquivo, rodada $rodada: $fim, esperava 1 1"; cat "$TMP/um" "$TMP/dois" >&2; }
  # Usada ou vencida a marca, o mesmo e-mail não dá outra.
  um "update privado.revisao_de_foto set encerrada_em = now() where usuario_id = '$DONO'" >/dev/null
  respondendo "$UMA" | psql > "$TMP/um" 2>&1 &
  respondendo "$OUTRA" | psql > "$TMP/dois" 2>&1 &
  wait
  fim="$(cat "$TMP/um" "$TMP/dois" | grep -c '^reenvio_ja_concedido|-') $(um "select count(*) from privado.revisao_de_foto where usuario_id = '$DONO'")"
  [ "$fim" = "2 1" ] || { falhou "registro repetido da mesma recusa, rodada $rodada: $fim, esperava 2 1"; cat "$TMP/um" "$TMP/dois" >&2; }
done
[ "$falhas" = "$antes" ] && echo "✓ a mesma recusa registrada duas vezes ao mesmo tempo: em $RODADAS disputas, uma marca só, antes e depois de usada"

com_exclusao "aprovação" aberta aprovar ok=aprovada conta_excluida
com_exclusao "publicação" aprovada_na_fila publicar ok=publicada ok=mudou
com_exclusao "abertura pela equipe" na_fila abrindo ok=abriu conta_excluida
com_exclusao "registro do pedido" recusada pedindo ok=na_fila_da_equipe conta_excluida
# I. Uma casa com quem administra, que enviou a foto, e a cada rodada um membro novo que pede.
CASA="f0$(printf %06d "$RUN")-0000-4000-8000-000000000030"
ADM="f0$(printf %06d "$RUN")-0000-4000-8000-000000000031"
psql >/dev/null <<SQL || { falhou "não montei a casa"; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$ADM', 'contratante', 'Casa Sintética', 'corrida-pessoa-$RUN-adm@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$CASA', 'Casa Sintética', '99999999999902', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$ADM', '$CASA', 'administrador');
SQL
antes=$falhas
for rodada in $(seq 1 "$RODADAS"); do
  SEQ=$((SEQ + 1))
  quem="f0$(printf %06d "$RUN")-0000-4000-8000-2$(printf %011d "$SEQ")"
  foto=$(um "select gen_random_uuid()")
  psql >/dev/null <<SQL
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$quem', 'contratante', 'Conta Sintética', 'corrida-pessoa-$RUN-$SEQ@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$quem', '$CASA', 'operador');
update privado.midia set estado = 'removida' where estabelecimento_id = '$CASA' and estado <> 'removida';
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values ('$foto', '$ADM', '$CASA', 'estabelecimento', 'foto_perfil', 'perfil/$foto.jpg', 'image/jpeg', 1000, 'em_analise');
update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = now() where id = '$foto';
SQL
  pedir="begin; select set_config('request.jwt.claims', '{\"sub\":\"$quem\",\"role\":\"authenticated\"}', true); set local role authenticated; select 'ok=' || (public.pedir_nova_analise_midia('$foto') ->> 'estado'); reset role;"
  if (( rodada % 2 )); then
    echo "$pedir select pg_sleep(0.5); commit;" | psql > "$TMP/um" 2>&1 & sleep 0.2; excluir "$quem" 0 | psql > "$TMP/dois" 2>&1 &
  else
    excluir "$quem" 0.5 | psql > "$TMP/dois" 2>&1 & sleep 0.2; echo "$pedir commit;" | psql > "$TMP/um" 2>&1 &
  fi
  wait
  if grep -q 'deadlock' "$TMP/um" "$TMP/dois" || ! grep -q '^excluiu' "$TMP/dois"; then falhou "exclusão × pedido pelo app, rodada $rodada: travou ou não excluiu"; cat "$TMP/um" "$TMP/dois" >&2; continue; fi
  fim=$(um "select estado || ' ' || (nova_analise_pedida_por is null) from privado.midia where id = '$foto'")
  if (( rodada % 2 )); then quer="em_analise true"; else quer="recusada true"; fi
  [ "$fim" = "$quer" ] || falhou "exclusão × pedido pelo app, rodada $rodada: $fim (queria $quer)"
done
[ "$falhas" = "$antes" ] && echo "✓ exclusão × pedido pelo app: $RODADAS disputas, a foto nunca aponta para a conta excluída"

# J. O mesmo membro novo por rodada, agora quem escreve ao suporte sobre a recusa, com quem administra continuando na casa.
remover() { echo "begin; select set_config('request.jwt.claims', '{\"sub\":\"$ADM\",\"role\":\"authenticated\"}', true); set local role authenticated; select 'saiu' || ((public.remover_membro('$CASA', '$1') ->> 'removido')); reset role; select pg_sleep($2); commit;"; }
suporte_contra() { # <nome> <saida: excluir|remover> <resposta quando a saída chega antes>
  local nome="$1" saida="$2" recusa="$3" antes=$falhas rodada quem foto quer registros
  for rodada in $(seq 1 "$RODADAS"); do
    SEQ=$((SEQ + 1))
    quem="f0$(printf %06d "$RUN")-0000-4000-8000-3$(printf %011d "$SEQ")"
    foto=$(um "select gen_random_uuid()")
    psql >/dev/null <<SQL
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$quem', 'contratante', 'Conta Sintética', 'corrida-pessoa-$RUN-$SEQ@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$quem', '$CASA', 'operador');
update privado.midia set estado = 'removida' where estabelecimento_id = '$CASA' and estado <> 'removida';
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values ('$foto', '$ADM', '$CASA', 'estabelecimento', 'foto_perfil', 'perfil/$foto.jpg', 'image/jpeg', 1000, 'em_analise');
update privado.midia set estado = 'recusada', motivo_recusa = 'foto_inadequada', atualizado_em = now() where id = '$foto';
update privado.midia set recusada_em = now() - interval '1 hour' where id = '$foto';
SQL
    registro="begin; select 'ok=' || (privado.operacao_registrar_pedido_de_foto('$quem', now() - interval '1 minute', '$UMA', '$CASA') ->> 'resultado');"
    if (( rodada % 2 )); then
      echo "$registro select pg_sleep(0.5); commit;" | psql > "$TMP/um" 2>&1 & sleep 0.2; "$saida" "$quem" 0 | psql > "$TMP/dois" 2>&1 &
    else
      "$saida" "$quem" 0.5 | psql > "$TMP/dois" 2>&1 & sleep 0.2; echo "$registro commit;" | psql > "$TMP/um" 2>&1 &
    fi
    wait
    if grep -q 'deadlock' "$TMP/um" "$TMP/dois" || ! grep -qE '^(excluiu|saiu)' "$TMP/dois"; then falhou "$nome, rodada $rodada: travou ou não saiu"; cat "$TMP/um" "$TMP/dois" >&2; continue; fi
    registros=$(um "select count(*) from privado.revisao_de_foto where midia_id = '$foto' and usuario_id = '$quem'")
    if (( rodada % 2 )); then
      grep -q 'ok=na_fila_da_equipe' "$TMP/um" || falhou "$nome, rodada $rodada: o registro que chegou antes não entrou"
      quer=1
    else
      grep -qE "$recusa" "$TMP/um" || { falhou "$nome, rodada $rodada: não recusou como quem saiu"; cat "$TMP/um" >&2; }
      quer=0
    fi
    [ "$registros" = "$quer" ] || falhou "$nome, rodada $rodada: $registros registro(s) no nome de quem saiu (queria $quer)"
  done
  [ "$falhas" = "$antes" ] && echo "✓ suporte × $nome: $RODADAS disputas, quem sai primeiro não ganha registro"
}
suporte_contra "exclusão da conta" excluir 'conta_excluida|nao_encontrado'
suporte_contra "saída da casa" remover 'nao_encontrado'
exit $((falhas > 0))
