#!/usr/bin/env bash
# Corrida da área da equipe: o que só duas conexões ao mesmo tempo mostram. O pgTAP roda numa sessão só.
#   1. duas pessoas assumem o mesmo caso: uma fica com ele, a outra recebe a recusa;
#   2. o mesmo envio repetido ao mesmo tempo (mesma chave): as duas respostas são a mesma, e a ação acontece uma vez;
#   3. dois pedidos de código ao mesmo tempo: sai um código só;
#   4. quem abre o caso enquanto outra pessoa o toma recebe todos os campos do mesmo instante;
#   5. o encerramento da equipe e a ação na área não se atravessam: assumir, passar e mostrar quem denunciou;
#   6. ocultar: o mesmo envio repetido, outra pessoa tomando o caso no mesmo instante, e o comando de operação na mesma vaga.
# As cenas 4 e 5 abrem a janela da corrida de propósito: uma função de leitura ganha uma pausa, ligada só na conexão que sofre a
# corrida, e volta ao que era no fim.
#
# Uso:  ./scripts/corrida-area-da-equipe.sh
# DB_CONTAINER, DB_NAME e DB_USER trocam o alvo (o padrão é o banco local do Supabase). Só dados sintéticos, apagados no fim.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

DB=${DB_CONTAINER:-supabase_db_frila-backend}
DB_NAME=${DB_NAME:-postgres}
DB_USER=${DB_USER:-postgres}
psql() { docker exec -i "$DB" psql -U "$DB_USER" -d "$DB_NAME" -X -q -t -A -v ON_ERROR_STOP=1; }

ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

TMP=$(mktemp -d)
falha=0
RODADAS=10
A=e1013900-0000-4000-8000-000000000001
B=e1013900-0000-4000-8000-000000000002
C=e1013900-0000-4000-8000-000000000003
OP=e1013900-0000-4000-8000-000000000004
D=e1013900-0000-4000-8000-000000000005
CASA=e1013900-0000-4000-8000-000000000101
SA=e1013900-0000-4000-9000-000000000001
SB=e1013900-0000-4000-9000-000000000002
CASO=e1013900-0000-4000-8000-000000000401
DA_CORRIDA="ocorrencia_id::text like 'e1013900-%'"

# Tira a pausa e devolve a função de antes. Sem pausa posta, não faz nada.
despausar() {
  psql >/dev/null <<'SQL'
do $$
begin
  if to_regprocedure('privado.equipe_linha_sem_pausa(uuid,uuid)') is not null then
    drop function privado.equipe_linha(uuid, uuid);
    alter function privado.equipe_linha_sem_pausa(uuid, uuid) rename to equipe_linha;
  end if;
  if to_regprocedure('privado.equipe_versao_sem_pausa(uuid)') is not null then
    drop function privado.equipe_versao(uuid);
    alter function privado.equipe_versao_sem_pausa(uuid) rename to equipe_versao;
  end if;
end $$;
SQL
}

limpar() {
  despausar
  psql >/dev/null 2>"$TMP/limpeza" <<SQL || { echo "  aviso: a limpeza falhou: $(grep -m2 ERROR "$TMP/limpeza")" >&2; }
begin;
-- A denúncia e o registro não se apagam fora da retenção: é a regra. Só aqui, no banco local, a limpeza se declara retenção.
set local privado.retencao = 'on';
delete from privado.equipe_caso where $DA_CORRIDA;
delete from privado.equipe_acao where $DA_CORRIDA;
delete from privado.equipe_passagem where $DA_CORRIDA;
delete from privado.equipe_area where usuario_id in ('$A', '$B');
delete from privado.equipe_sessao where usuario_id in ('$A', '$B');
delete from privado.equipe_codigo where usuario_id in ('$A', '$B');
delete from privado.equipe_termo_aceite where usuario_id in ('$A', '$B');
alter table privado.equipe_registro disable trigger equipe_registro_so_vence;
delete from privado.equipe_registro where $DA_CORRIDA;
alter table privado.equipe_registro enable trigger equipe_registro_so_vence;
delete from public.ocorrencia where tipo = 'suporte' and motivo like 'Encerramento da denúncia e1013900-%';
delete from privado.vaga_ocultada where vaga_id::text like 'e1013900-%';
delete from public.ocorrencia where tipo = 'suporte' and usuario_id = '$D';
delete from public.ocorrencia where id::text like 'e1013900-%';
delete from public.vaga where id::text like 'e1013900-%';
delete from public.membro_estabelecimento where usuario_id = '$D';
delete from public.estabelecimento where id::text like 'e1013900-%';
delete from privado.sessoes_verificadas where usuario_id in ('$A', '$B');
delete from privado.conta_equipe where usuario_id = '$OP';
delete from public.usuario where id in ('$A', '$B', '$C', '$OP', '$D');
delete from auth.users where id in ('$A', '$B', '$C', '$OP', '$D');
commit;
SQL
  rm -rf "$TMP"
}
trap limpar EXIT

echo "▸ Montando o cenário"
psql >/dev/null <<SQL || { echo "✗ não montou o cenário" >&2; exit 1; }
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do nothing;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', c.id::uuid, 'authenticated', 'authenticated', c.email, now(), now(), false, false
  from (values ('$A', 'ca1@corrida.invalid'), ('$B', 'ca2@corrida.invalid'), ('$C', 'ca3@corrida.invalid'),
               ('$OP', 'ca4@corrida.invalid')) c (id, email);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select c.id::uuid, 'profissional', c.nome, c.email, c.tel, '1990-01-01', '2026-09-22', now()
  from (values ('$A', 'Um Corrida', 'ca1@corrida.invalid', '+5561988880131'), ('$B', 'Dois Corrida', 'ca2@corrida.invalid', '+5561988880132'),
               ('$C', 'Tres Corrida', 'ca3@corrida.invalid', '+5561988880133'),
               ('$OP', 'Quatro Corrida', 'ca4@corrida.invalid', '+5561988880134')) c (id, nome, email, tel);
insert into privado.conta_equipe (usuario_id) values ('$OP') on conflict do nothing;
-- A sessão aberta no Auth e o aparelho confirmado, que a porta da área confere.
insert into auth.sessions (id, user_id, created_at, updated_at) values ('$SA', '$A', now(), now()), ('$SB', '$B', now(), now());
insert into privado.sessoes_verificadas (session_id, usuario_id, verificada_em) values ('$SA', '$A', now()), ('$SB', '$B', now());
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato) values ('$CASO', 'denuncia', '$C', 'risco_seguranca', 'Relato de prova da corrida.');
select privado.equipe_por('$A', '$C', 'corrida');
select privado.equipe_por('$B', '$C', 'corrida');
insert into privado.equipe_termo_aceite (usuario_id, versao)
select c, privado.equipe_termo_versao() from unnest(array['$A', '$B']::uuid[]) c;
SQL

zerar() {
  psql >/dev/null <<SQL
${1:+set frila.agora = '$1';}
delete from privado.equipe_caso where $DA_CORRIDA;
delete from privado.equipe_acao where $DA_CORRIDA;
insert into privado.equipe_sessao (usuario_id, sessao_id, confirmada_em, ultima_em)
values ('$A', '$SA', privado.agora(), privado.agora()), ('$B', '$SB', privado.agora(), privado.agora())
on conflict (usuario_id, sessao_id) do update set confirmada_em = excluded.confirmada_em, ultima_em = excluded.ultima_em;
delete from privado.equipe_codigo where usuario_id in ('$A', '$B');
SQL
}

versao() { psql <<<"select privado.equipe_versao('$CASO');"; }

# em_paralelo <nome> <sql 1> <sql 2>: cada comando numa conexão, que segura a transação 0,3 s antes de gravar.
em_paralelo() {
  local nome=$1
  printf 'begin;\n%s\nselect pg_sleep(0.3);\ncommit;\n' "$2" | psql >"$TMP/$nome.1" 2>&1 &
  local p1=$!
  sleep 0.05
  printf 'begin;\n%s\nselect pg_sleep(0.3);\ncommit;\n' "$3" | psql >"$TMP/$nome.2" 2>&1 &
  local p2=$!
  wait "$p1" || falhou "$nome: a primeira conexão falhou: $(head -2 "$TMP/$nome.1")"
  wait "$p2" || falhou "$nome: a segunda conexão falhou: $(head -2 "$TMP/$nome.2")"
}

echo "▸ Duas pessoas assumem o mesmo caso ($RODADAS rodadas)"
ganhou=0 recusou=0
for r in $(seq 1 "$RODADAS"); do
  zerar
  v=$(versao)
  em_paralelo "assumir$r" \
    "select r ->> 'status' || ' ' || coalesce(r ->> 'code', 'ok') from privado.equipe_assumir('$A', '$SA', jsonb_build_object('id', '$CASO', 'versao', '$v', 'chave', gen_random_uuid())) r;" \
    "select r ->> 'status' || ' ' || coalesce(r ->> 'code', 'ok') from privado.equipe_assumir('$B', '$SB', jsonb_build_object('id', '$CASO', 'versao', '$v', 'chave', gen_random_uuid())) r;"
  juntos=$(cat "$TMP/assumir$r.1" "$TMP/assumir$r.2" | grep -E '^[0-9]{3} ' | sort | tr '\n' ';')
  case "$juntos" in
    "200 ok;409 caso_ja_assumido;") ganhou=$((ganhou + 1)); recusou=$((recusou + 1)) ;;
    *) falhou "rodada $r: $juntos" ;;
  esac
done
[ "$ganhou" = "$RODADAS" ] && [ "$recusou" = "$RODADAS" ] && ok "em cada rodada, uma pessoa ficou com o caso e a outra foi recusada"

echo "▸ O mesmo envio duas vezes ao mesmo tempo"
zerar
v=$(versao)
envio="select r ->> 'status' || ' ' || coalesce(r ->> 'code', 'ok') from privado.equipe_assumir('$A', '$SA', jsonb_build_object('id', '$CASO', 'versao', '$v', 'chave', 'e1013900-0000-4000-8000-000000000777')) r;"
em_paralelo repetido "$envio" "$envio"
juntos=$(cat "$TMP/repetido.1" "$TMP/repetido.2" | grep -E '^[0-9]{3} ' | tr '\n' ';')
vezes=$(psql <<<"select contador from privado.equipe_caso where ocorrencia_id = '$CASO';")
[ "$juntos" = "200 ok;200 ok;" ] && [ "$vezes" = 1 ] && ok "as duas respostas deram certo e a ação aconteceu uma vez" \
  || falhou "respostas $juntos, ações $vezes"

echo "▸ Dois pedidos de código ao mesmo tempo"
zerar
pedido="select coalesce((r ? 'codigo')::text, 'false') from privado.equipe_pedir_codigo('$A', '$SA', '{}') r;"
em_paralelo codigo "$pedido" "$pedido"
sairam=$(cat "$TMP/codigo.1" "$TMP/codigo.2" | grep -c '^true$')
[ "$sairam" = 1 ] && ok "saiu um código só" || falhou "saíram $sairam códigos"

# ── Corridas com a janela aberta de propósito ─────────────────────────────────

# novo_caso <n>: uma denúncia só desta cena, e o número dela.
novo_caso() {
  local id=e1013900-0000-4000-8000-00000000040$1
  psql >/dev/null <<<"insert into public.ocorrencia (id, tipo, autor_id, motivo, relato) values ('$id', 'denuncia', '$C', 'risco_seguranca', 'Relato de prova da corrida.');"
  echo "$id"
}
# Um caso que já passou por alguém tem linha na área. É o que importa aqui: ao criar a linha, a chave estrangeira já trava a
# ocorrência por conta própria, e um caso virgem esconderia a corrida.
ja_teve_dono() {
  # Sem a linha, a cena passa mesmo sem a trava que ela prova: não preparar é reprovar.
  psql >/dev/null <<<"insert into privado.equipe_caso (ocorrencia_id) values ('$1') on conflict (ocorrencia_id) do nothing;" &&
    [ "$(psql <<<"select count(*) from privado.equipe_caso where ocorrencia_id = '$1';")" = 1 ] ||
    falhou "não deu para preparar o caso que já teve dono"
}
# Espera alguma conexão entrar na pausa.
dormindo() {
  for _ in $(seq 1 60); do
    [ "$(psql <<<"select count(*) from pg_stat_activity where datname = current_database() and wait_event = 'PgSleep';")" != 0 ] && return 0
    sleep 0.05
  done
  falhou "nenhuma conexão chegou à pausa"
  return 1
}
# acao <conta> <sessão> <função> <corpo em SQL>: status, motivo e situação.
acao() {
  printf "select r ->> 'status' || ' ' || coalesce(r ->> 'code', 'ok') || ' ' || coalesce(r #>> '{corpo,situacao}', '-') from privado.%s('%s', '%s', %s) r;" \
    "$3" "$1" "$2" "$4"
}
assumir_de() { acao "$1" "$2" equipe_assumir "jsonb_build_object('id', '$3', 'versao', '$4', 'chave', gen_random_uuid())"; }
versao_de() { psql <<<"select privado.equipe_versao('$1');"; }
encerrar() { printf "select privado.operacao_encerrar_denuncia('%s', 'Prova da corrida: encerrando.', '%s') is not null;" "$1" "$OP"; }

echo "▸ Abrir o caso enquanto outra pessoa o toma, na última hora"
caso=$(novo_caso 2)
T=$(psql <<<"select decidir_ate - interval '30 minutes' from privado.equipe_dados_do_caso('$caso');")
NA="set frila.agora = '$T';"
[ "$(psql <<<"$NA select privado.agora() = timestamptz '$T';")" = t ] || falhou "o relógio de prova não vale neste banco"
zerar "$T"
psql >/dev/null <<<"$NA $(assumir_de "$A" "$SA" "$caso" "$(psql <<<"$NA select privado.equipe_versao('$caso');")")"
antes=$(psql <<<"$NA select privado.equipe_versao('$caso');")
psql >/dev/null <<SQL
alter function privado.equipe_linha(uuid, uuid) rename to equipe_linha_sem_pausa;
create function privado.equipe_linha(p_oc uuid, p_conta uuid) returns jsonb language plpgsql stable security definer set search_path to '' as \$f\$
declare r jsonb;
begin
  r := privado.equipe_linha_sem_pausa(p_oc, p_conta);
  if current_setting('corrida.pausa', true) = 'sim' then perform pg_sleep(1.5); end if;
  return r;
end \$f\$;
SQL
psql >"$TMP/abrir" 2>&1 <<SQL &
$NA set corrida.pausa = 'sim';
select (r #>> '{corpo,situacao}') || ' ' || (r #>> '{corpo,com_voce}') || ' ' || (r #>> '{corpo,versao}')
  from privado.equipe_caso_abrir('$A', '$SA', jsonb_build_object('id', '$caso')) r;
SQL
p=$!
dormindo
tomou=$(psql <<<"$NA $(acao "$B" "$SB" equipe_assumir "jsonb_build_object('id', '$caso', 'versao', privado.equipe_versao('$caso'), 'chave', gen_random_uuid())")")
wait "$p" || falhou "abrir: $(head -2 "$TMP/abrir")"
despausar
viu=$(grep -E '^(comigo|antes_de_assumir) ' "$TMP/abrir")
[ "$tomou" = "200 ok comigo" ] || falhou "a outra pessoa não tomou o caso: $tomou"
[ "$viu" = "comigo true $antes" ] && ok "situação, dono e versão são do mesmo instante" \
  || falhou "campos de instantes diferentes: ${viu:-nada} (antes: comigo true $antes)"

echo "▸ Assumir com o encerramento em andamento"
caso=$(novo_caso 3); zerar; ja_teve_dono "$caso"; v=$(versao_de "$caso")
printf 'begin;\n%s\nselect pg_sleep(1.5);\ncommit;\n' "$(encerrar "$caso")" | psql >"$TMP/enc" 2>&1 &
p=$!
dormindo
r=$(psql <<<"$(assumir_de "$A" "$SA" "$caso" "$v")")
wait "$p" || falhou "encerrar: $(head -2 "$TMP/enc")"
[ "$r" = "409 caso_encerrado -" ] && ok "quem assume espera o encerramento e recebe a recusa" || falhou "assumir respondeu: $r"

echo "▸ O encerramento chegando no meio de um assumir"
caso=$(novo_caso 4); zerar; ja_teve_dono "$caso"; v=$(versao_de "$caso")
psql >/dev/null <<SQL
alter function privado.equipe_versao(uuid) rename to equipe_versao_sem_pausa;
create function privado.equipe_versao(p_oc uuid) returns text language plpgsql stable security definer set search_path to '' as \$f\$
declare r text;
begin
  r := privado.equipe_versao_sem_pausa(p_oc);
  if current_setting('corrida.pausa', true) = 'sim' then perform pg_sleep(1); end if;
  return r;
end \$f\$;
SQL
printf "set corrida.pausa = 'sim';\n%s\n" "$(assumir_de "$A" "$SA" "$caso" "$v")" | psql >"$TMP/meio" 2>&1 &
p=$!
dormindo
psql >"$TMP/enc" 2>&1 <<<"$(encerrar "$caso")" || falhou "encerrar: $(head -2 "$TMP/enc")"
wait "$p" || falhou "assumir: $(head -2 "$TMP/meio")"
despausar
r=$(grep -E '^[0-9]{3} ' "$TMP/meio")
fechado=$(psql <<<"select resolvido_em is not null from public.ocorrencia where id = '$caso';")
[ "$r" = "200 ok comigo" ] && [ "$fechado" = t ] && ok "o assumir termina com o caso, e o encerramento vem depois" \
  || falhou "assumir respondeu: ${r:-nada}; encerrado: $fechado"

echo "▸ Passar e mostrar quem denunciou com o encerramento em andamento"
for cena in 5 6; do
  caso=$(novo_caso "$cena"); zerar
  psql >/dev/null <<<"$(assumir_de "$A" "$SA" "$caso" "$(versao_de "$caso")")"
  v=$(versao_de "$caso")
  if [ "$cena" = 5 ]; then
    envio=$(acao "$A" "$SA" equipe_passar "jsonb_build_object('id', '$caso', 'versao', '$v', 'chave', gen_random_uuid(), 'por_que', 'sem_tempo')")
  else
    envio=$(acao "$A" "$SA" equipe_mostrar_quem_denunciou "jsonb_build_object('id', '$caso', 'motivo', 'entender_relato')")
  fi
  printf 'begin;\n%s\nselect pg_sleep(1.5);\ncommit;\n' "$(encerrar "$caso")" | psql >"$TMP/enc" 2>&1 &
  p=$!
  dormindo
  r=$(psql <<<"$envio")
  wait "$p" || falhou "encerrar: $(head -2 "$TMP/enc")"
  feito=$(psql <<<"select (select count(*) from privado.equipe_passagem where ocorrencia_id = '$caso')
                        + (select count(*) from privado.equipe_registro where ocorrencia_id = '$caso' and acao = 'mostrar_quem_denunciou');")
  [ "$r" = "409 caso_encerrado -" ] && [ "$feito" = 0 ] \
    && ok "$([ "$cena" = 5 ] && echo passar || echo 'mostrar quem denunciou') em caso que se encerra: recusado, e nada é feito" \
    || falhou "cena $cena respondeu: $r; feito: $feito"
done

echo "▸ Ocultar: chave repetida, outra pessoa no mesmo instante e o comando de operação"
psql >/dev/null <<SQL || { echo "✗ não montou a casa da cena de ocultar" >&2; exit 1; }
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$D', 'authenticated', 'authenticated', 'ca5@corrida.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$D', 'contratante', 'Cinco Corrida', 'ca5@corrida.invalid', '+5561988880135', '1990-01-01', '2026-09-22', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$CASA', 'Casa da Corrida', '99999999999900', 'food_service', 'Quadra Inventada 13',
        'POINT(-47.8822 -15.7942)'::extensions.geography, 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$D', '$CASA', 'administrador');
SQL

# novo_ocultar <n>: uma vaga publicada e uma denúncia do texto dela, já com Ana. Deixa em `caso`, `vaga` e `corpo` o pedido conferido.
novo_ocultar() {
  caso=$(printf 'e1013900-0000-4000-8000-000000000%03d' "$((500 + $1))")
  vaga=$(printf 'e1013900-0000-4000-8000-000000000%03d' "$((300 + $1))")
  psql >/dev/null <<SQL || { echo "✗ não montou a cena $1 de ocultar" >&2; exit 1; }
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes, inclui_refeicao,
                         inclui_transporte, exige_material_proprio, responsavel_local, estado, modo, publicado_em, chave_cliente, publicado_por)
values ('$vaga', '$CASA', (select id from public.funcao where nome = 'garçom'), now() + interval '3 days', now() + interval '3 days 5 hours',
        'Quadra Inventada 13', 'POINT(-47.8822 -15.7942)'::extensions.geography, 15000, 1, true, false, false, 'Carlos', 'publicada',
        'urgencia', now(), gen_random_uuid(), '$D');
insert into public.ocorrencia (id, tipo, estabelecimento_id, autor_id, motivo, relato)
values ('$caso', 'denuncia', '$CASA', '$C', 'discriminacao', 'Relato de prova da corrida.');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id) values ('$caso', 'texto_vaga', '$vaga');
SQL
  zerar
  psql >/dev/null <<<"$(assumir_de "$A" "$SA" "$caso" "$(versao_de "$caso")")"
  local versao_lida pedido confirmacao
  versao_lida=$(versao_de "$caso")
  pedido="jsonb_build_object('id', '$caso', 'versao', '$versao_lida', 'o_que', 'vaga', 'regra', 'discriminacao', 'frase', 'o texto pede so homens de ate trinta anos')"
  confirmacao=$(psql <<<"select privado.equipe_ocultar_conferir('$A', '$SA', $pedido) #>> '{corpo,confirmacao}';")
  [ -n "$confirmacao" ] || { echo "✗ a cena $1 não conferiu" >&2; exit 1; }
  corpo="$pedido || jsonb_build_object('chave', gen_random_uuid(), 'confirmacao', '$confirmacao')"
}
retiradas() { psql <<<"select count(*) from public.ocorrencia where tipo = 'suporte' and usuario_id = '$D' and motivo like 'Moderação Diretriz 1.2%' and motivo not like '%(texto)%' and criada_em >= '$1' and criada_em < '$1'::timestamptz + interval '1 hour';"; }

novo_ocultar 1
desde=$(psql <<<"select privado.agora();")
chave_fixa="'e1013900-0000-4000-8000-000000000778'"
envio=$(acao "$A" "$SA" equipe_ocultar "${corpo/gen_random_uuid()/$chave_fixa}")
em_paralelo ocultar "$envio" "$envio"
juntos=$(cat "$TMP/ocultar.1" "$TMP/ocultar.2" | grep -E '^[0-9]{3} ' | tr '\n' ';')
[ "$juntos" = "200 ok -;200 ok -;" ] && [ "$(retiradas "$desde")" = 1 ] && ok "o mesmo envio duas vezes: as duas respostas dão certo e sai uma retirada só" \
  || falhou "ocultar repetido: $juntos, retiradas $(retiradas "$desde")"

# Na última hora, Bruno pode tomar o caso: ou ele toma e Ana é recusada, ou Ana oculta e o pedido dele chega velho.
novo_ocultar 2
psql >/dev/null <<<"update privado.equipe_caso set parado_desde = privado.agora() where ocorrencia_id = '$caso';"
ultima=$(psql <<<"select decidir_ate - interval '30 minutes' from privado.equipe_dados_do_caso('$caso');")
psql >/dev/null <<<"set frila.agora = '$ultima'; update privado.equipe_sessao set confirmada_em = privado.agora(), ultima_em = privado.agora() where usuario_id in ('$A', '$B'); update privado.equipe_caso set assumido_em = privado.agora(), parado_desde = privado.agora() where ocorrencia_id = '$caso';"
v=$(psql <<<"set frila.agora = '$ultima'; select privado.equipe_versao('$caso');")
pedido="jsonb_build_object('id', '$caso', 'versao', '$v', 'o_que', 'vaga', 'regra', 'discriminacao', 'frase', 'o texto pede so homens de ate trinta anos')"
confirmacao=$(psql <<<"set frila.agora = '$ultima'; select privado.equipe_ocultar_conferir('$A', '$SA', $pedido) #>> '{corpo,confirmacao}';")
desde=$ultima
em_paralelo duas \
  "set local frila.agora = '$ultima';$(acao "$A" "$SA" equipe_ocultar "$pedido || jsonb_build_object('chave', gen_random_uuid(), 'confirmacao', '$confirmacao')")" \
  "set local frila.agora = '$ultima';$(assumir_de "$B" "$SB" "$caso" "$v")"
a=$(grep -E '^[0-9]{3} ' "$TMP/duas.1"); b=$(grep -E '^[0-9]{3} ' "$TMP/duas.2")
feitas=$(retiradas "$desde")
case "$a|$b|$feitas" in
  "200 ok -|409 caso_mudou -|1" | "409 caso_nao_esta_com_voce -|200 ok comigo|0") ok "duas pessoas no mesmo instante: só uma age sobre o caso" ;;
  *) falhou "duas pessoas: ocultar «${a}», assumir «${b}», retiradas ${feitas}" ;;
esac

# O comando de operação oculta a mesma vaga enquanto a área confere e age: nunca saem duas retiradas, nem há impasse.
novo_ocultar 3
desde=$(psql <<<"select privado.agora();")
em_paralelo comando \
  "select privado.operacao_moderar_conteudo('$vaga', 'ocultar', 'Prova da corrida pelo comando.', '$OP') ->> 'oculta';" \
  "$(acao "$A" "$SA" equipe_ocultar "$corpo")"
a=$(grep -E '^[0-9]{3} ' "$TMP/comando.2")
case "$a|$(retiradas "$desde")" in
  "409 ja_oculto -|1" | "409 caso_mudou -|1") ok "o comando de operação chega primeiro: a área é recusada e fica uma retirada só" ;;
  *) falhou "comando e área: «${a}», retiradas $(retiradas "$desde")" ;;
esac

[ "$falha" = 0 ] && echo "✓ corrida da área da equipe" || { echo "✗ corrida da área da equipe" >&2; exit 1; }
