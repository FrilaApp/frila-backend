#!/usr/bin/env bash
# Corridas do reenvio de foto (20261225190000), com duas conexões de verdade, só no banco local. A conclusão da foto nova corre contra o
# que mexe na anterior, nas duas ordens. Em nenhuma fica a anterior escondida com a nova publicada, nem duas no ar, nem há travamento.
#   A. × a denúncia que esconde   B. × a devolução   C. × a decisão de retirar   D. × a exclusão da conta: quem exclui antes não tem a foto publicada
#   E. ligar a chave × a publicação, pela automática e pela pessoa: depois de ligada, nada é publicado sem conferência
# Uso: [DB_CONTAINER=…] [RODADAS=10] ./scripts/corrida-reenvio-de-foto.sh
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
RODADAS=${RODADAS:-10}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
um() { psql -c "$1" </dev/null; }
TMP=$(mktemp -d)
MARCA="corrida-reenvio-$(( (RANDOM % 90000) + 10000 ))"
falhas=0
falhou() { printf '  ✗ %s\n' "$1"; falhas=$((falhas + 1)); }
antes_chave=$(um "select ligada from privado.denuncia_urgente_chave") || { echo "sem banco local em $DB" >&2; exit 2; }
antes_recurso=$(um "select foto_de_perfil from privado.configuracao_app limit 1")

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $MARCA" >&2
begin;
set local session_replication_role = 'replica';
create temp table gente on commit drop as select id from public.usuario where email like '$MARCA-%' or nome = '$MARCA';
create temp table fotos on commit drop as select id from privado.midia where dono_usuario_id in (select id from gente);
create temp table casos on commit drop as select id from public.ocorrencia where midia_id in (select id from fotos) or autor_id in (select id from gente);
delete from pgmq.q_moderacao_midia where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_foto_pessoa where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_codigo_de_foto where message ->> 'midia_id' in (select id::text from fotos);
delete from pgmq.q_expurgo_midia where message ->> 'verificacao_id' in (select id::text from fotos);
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from casos);
delete from privado.conteudo_escondido where referencia in (select id from fotos);
delete from privado.foto_conferida where midia_id in (select id from fotos);
delete from privado.foto_em_espera where midia_id in (select id from fotos);
delete from privado.revisao_de_foto where midia_id in (select id from fotos);
delete from public.ocorrencia where id in (select id from casos);
delete from privado.midia where id in (select id from fotos);
delete from privado.conta_equipe where usuario_id in (select id from gente);
delete from public.notificacao where usuario_id in (select id from gente);
delete from public.profissional where usuario_id in (select id from gente);
delete from public.usuario where id in (select id from gente);
update privado.denuncia_urgente_chave set ligada = '$antes_chave';
update privado.configuracao_app set foto_de_perfil = '${antes_recurso:-f}';
commit;
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

pessoa() { # cria uma conta e devolve a id
  um "with u as (insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
        values (gen_random_uuid(), 'profissional', 'Conta Sintética', '$MARCA-' || left(gen_random_uuid()::text, 8) || '@frila.test', '1990-01-01', '2026-11-13', now()) returning id),
      p as (insert into public.profissional (id, usuario_id, ponto_base) select id, id, 'POINT(-47.8822 -15.7852)' from u)
      select id from u"
}
EQUIPE=$(pessoa)
DENUNCIA=$(pessoa)
um "insert into privado.conta_equipe (usuario_id) values ('$EQUIPE')" >/dev/null
um "update privado.configuracao_app set foto_de_perfil = true" >/dev/null
um "update privado.denuncia_urgente_chave set ligada = true" >/dev/null
# Um caso separado sem código, de outra corrida ou do banco local, seguraria tudo: a conclusão leria sempre `espera`.
[ "$(um "select privado.ha_caso_separado_sem_codigo()")" = f ] || { echo "há caso separado sem código no banco: a corrida não diria nada" >&2; exit 2; }

foto() { # <dono> <estado>
  um "insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
      select g, '$1', 'profissional', 'foto_perfil', 'perfil/' || g || '.jpg', 'image/jpeg', 1000, '$2' from gen_random_uuid() g returning id"
}
denunciar() { # <foto> <espera> → esconde, como o denunciar
  cat <<SQL
begin;
insert into public.ocorrencia (tipo, autor_id, usuario_id, midia_id, motivo)
select 'denuncia', '$DENUNCIA', x.dono_usuario_id, x.id, 'conteudo_intimo' from privado.midia x where x.id = '$1';
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo) select id, 'foto_perfil' from public.ocorrencia where midia_id = '$1';
update privado.denuncia_detalhe d set escondido_id = privado.esconder_conteudo(d.ocorrencia_id)
 where d.ocorrencia_id in (select id from public.ocorrencia where midia_id = '$1');
select pg_sleep($2);
commit;
SQL
}
concluir() { echo "begin; select 'fim=' || privado.concluir_foto($2, '$1', true); select pg_sleep($3); commit;"; }
devolver() { echo "begin; select privado.devolver_conteudo(e.id) from privado.conteudo_escondido e where e.referencia = '$1'; select pg_sleep($2); commit;"; }
retirar() {
  echo "begin; select privado.aplicar_decisao(o.id, 'retirar', 'A foto mostra o que as regras proíbem', '$EQUIPE', '{}', false, 'ofensa') is not null from public.ocorrencia o where o.midia_id = '$1'; select pg_sleep($2); commit;"
}
excluir() { echo "begin; select privado.excluir_conta('$1') is not null; select pg_sleep($2); commit;"; }

# Cenário: a anterior (no ar, ou escondida por denúncia) e a nova em análise, com a mensagem na fila.
montar() { # <aprovada|escondida>
  DONO=$(pessoa)
  VELHA=$(foto "$DONO" aprovada)
  [ "$1" != escondida ] || denunciar "$VELHA" 0 | psql >/dev/null
  NOVA=$(foto "$DONO" em_analise)
  um "select privado.conferir_foto('$NOVA', array[repeat('c', 64)], null)" >/dev/null
  MSG=$(um "select * from pgmq.send('moderacao_midia', jsonb_build_object('midia_id', '$NOVA'))")
}
estado() { um "select estado from privado.midia where id = '$1'"; }
visivel() { um "select count(*) from pgmq.q_moderacao_midia where msg_id = $MSG and vt <= clock_timestamp() + interval '1 second'"; }

# <nome> <cenário> <função que escreve o outro lado> <alvo: velha|dono> <estados aceitos…>
corrida() {
  local nome="$1" cenario="$2" outro="$3" alvo="$4" antes=$falhas rodada a fim r
  shift 4
  for rodada in $(seq 1 "$RODADAS"); do
    montar "$cenario"
    a=$VELHA; [ "$alvo" = velha ] || a=$DONO
    if (( rodada % 2 )); then
      concluir "$NOVA" "$MSG" 0.5 | psql > "$TMP/um" 2>&1 & sleep 0.2; "$outro" "$a" 0 | psql > "$TMP/dois" 2>&1 &
    else
      "$outro" "$a" 0.5 | psql > "$TMP/dois" 2>&1 & sleep 0.2; concluir "$NOVA" "$MSG" 0 | psql > "$TMP/um" 2>&1 &
    fi
    wait
    fim="$(grep -o 'fim=[a-z]*' "$TMP/um"),$(estado "$VELHA"),$(estado "$NOVA")"
    if grep -q '^ERROR' "$TMP/um" "$TMP/dois"; then falhou "$nome, rodada $rodada: erro"; cat "$TMP/um" "$TMP/dois" >&2; continue; fi
    if [ "$alvo" = dono ]; then
      # Aqui a ordem decide: o primeiro estado é o de quando a conclusão chega antes (rodada ímpar), o segundo, o da exclusão antes.
      if (( rodada % 2 )); then r=$1; else r=$2; fi
    else
      for r in "$@"; do [ "$fim" = "$r" ] && break; done
    fi
    [ "$fim" = "$r" ] || falhou "$nome, rodada $rodada: $fim"
    [ "$alvo" != dono ] || [ "$(um "select estado from public.usuario where id = '$DONO'")" = anonimizada ] || falhou "$nome, rodada $rodada: a conta não foi excluída"
  done
  [ "$falhas" = "$antes" ] && echo "✓ $nome: $RODADAS disputas, como esperado e sem travamento"
}

# A denúncia que chega com a conclusão no meio não acha mais a anterior no ar: não há o que esconder.
corrida "conclusão × denúncia" aprovada denunciar velha "fim=publicada,removida,aprovada" "fim=espera,ocultada,em_analise"
corrida "conclusão × devolução" escondida devolver velha "fim=espera,aprovada,em_analise" "fim=publicada,removida,aprovada"
corrida "conclusão × retirada" escondida retirar velha "fim=espera,removida,em_analise" "fim=espera,ocultada,em_analise"
# Quem exclui a conta antes não tem a foto publicada. A que já estava no ar, a rotina diária apaga depois.
corrida "conclusão × exclusão da conta" aprovada excluir dono "fim=publicada,removida,aprovada" "fim=mudou,aprovada,em_analise"
# A foto entra com a chave desligada, sem conferência. Quem publica antes de ligar, publica; quem chega com a ligação em curso
# espera por ela, lê a chave ligada e não publica.
ligar() {
  # As condições para ligar têm teste próprio (1031): aqui a conferência é trocada e devolvida na mesma transação.
  cat <<SQL
begin;
do \$ligar\$
declare v_def text := pg_get_functiondef('privado.falta_para_ligar_denuncia_urgente()'::regprocedure);
begin
  create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable as \$f\$ select '{}'::text[] \$f\$;
  perform privado.mudar_denuncia_urgente(true, 'corrida do reenvio');
  execute v_def;
end \$ligar\$;
select pg_sleep($1);
commit;
SQL
}
ligar_contra() { # <nome> <auto|pessoa>
  local nome="$1" via="$2" antes=$falhas rodada fim quer
  for rodada in $(seq 1 "$RODADAS"); do
    um "update privado.denuncia_urgente_chave set ligada = false" >/dev/null
    DONO=$(pessoa)
    NOVA=$(foto "$DONO" em_analise)
    if [ "$via" = auto ]; then
      MSG=$(um "select * from pgmq.send('moderacao_midia', jsonb_build_object('midia_id', '$NOVA'))")
      publica="select 'fim=' || privado.concluir_foto($MSG, '$NOVA', true)"
    else
      um "insert into privado.revisao_de_foto (midia_id, usuario_id, origem, pedida_em, decisao, motivo, decidida_por, decidida_em)
          values ('$NOVA', '$DONO', 'nova_analise', now(), 'aprovada', 'sem_problema', '$EQUIPE', now())" >/dev/null
      publica="select 'fim=' || privado.publicar_foto_decidida('$NOVA')"
    fi
    if (( rodada % 2 )); then
      echo "begin; $publica; select pg_sleep(0.5); commit;" | psql > "$TMP/um" 2>&1 & sleep 0.2; ligar 0 | psql > "$TMP/dois" 2>&1 &
      quer="fim=publicada,aprovada,0"
    else
      ligar 0.5 | psql > "$TMP/dois" 2>&1 & sleep 0.2; echo "begin; $publica; commit;" | psql > "$TMP/um" 2>&1 &
      quer="fim=espera,em_analise,1"
    fi
    wait
    fim="$(grep -o 'fim=[a-z]*' "$TMP/um"),$(estado "$NOVA"),$(um "select least(count(*), 1) from pgmq.q_foto_pessoa where message ->> 'midia_id' = '$NOVA' and message ->> 'acao' = 'preparar'")"
    if grep -q '^ERROR' "$TMP/um" "$TMP/dois"; then falhou "$nome, rodada $rodada: erro"; cat "$TMP/um" "$TMP/dois" >&2; continue; fi
    [ "$fim" = "$quer" ] || falhou "$nome, rodada $rodada: $fim (queria $quer)"
  done
  [ "$falhas" = "$antes" ] && echo "✓ $nome: $RODADAS disputas, como esperado e sem travamento"
}
ligar_contra "ligar × publicação da automática" auto
ligar_contra "ligar × publicação da decidida" pessoa
exit $((falhas > 0))
