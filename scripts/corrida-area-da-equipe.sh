#!/usr/bin/env bash
# Corrida da área da equipe: o que só duas conexões ao mesmo tempo mostram. O pgTAP roda numa sessão só.
#   1. duas pessoas assumem o mesmo caso: uma fica com ele, a outra recebe a recusa;
#   2. o mesmo envio repetido ao mesmo tempo (mesma chave): as duas respostas são a mesma, e a ação acontece uma vez;
#   3. dois pedidos de código ao mesmo tempo: sai um código só.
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
SA=e1013900-0000-4000-9000-000000000001
SB=e1013900-0000-4000-9000-000000000002
CASO=e1013900-0000-4000-8000-000000000401

limpar() {
  psql >/dev/null 2>"$TMP/limpeza" <<SQL || { echo "  aviso: a limpeza falhou: $(grep -m2 ERROR "$TMP/limpeza")" >&2; }
begin;
-- A denúncia e o registro não se apagam fora da retenção: é a regra. Só aqui, no banco local, a limpeza se declara retenção.
set local privado.retencao = 'on';
delete from privado.equipe_caso where ocorrencia_id = '$CASO';
delete from privado.equipe_acao where ocorrencia_id = '$CASO';
delete from privado.equipe_area where usuario_id in ('$A', '$B');
delete from privado.equipe_sessao where usuario_id in ('$A', '$B');
delete from privado.equipe_codigo where usuario_id in ('$A', '$B');
delete from privado.equipe_termo_aceite where usuario_id in ('$A', '$B');
alter table privado.equipe_registro disable trigger equipe_registro_so_vence;
delete from privado.equipe_registro where ocorrencia_id = '$CASO';
alter table privado.equipe_registro enable trigger equipe_registro_so_vence;
delete from public.ocorrencia where id = '$CASO';
delete from public.usuario where id in ('$A', '$B', '$C');
delete from auth.users where id in ('$A', '$B', '$C');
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
  from (values ('$A', 'ca1@corrida.invalid'), ('$B', 'ca2@corrida.invalid'), ('$C', 'ca3@corrida.invalid')) c (id, email);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select c.id::uuid, 'profissional', c.nome, c.email, c.tel, '1990-01-01', '2026-09-22', now()
  from (values ('$A', 'Um Corrida', 'ca1@corrida.invalid', '+5561988880131'), ('$B', 'Dois Corrida', 'ca2@corrida.invalid', '+5561988880132'),
               ('$C', 'Tres Corrida', 'ca3@corrida.invalid', '+5561988880133')) c (id, nome, email, tel);
insert into public.ocorrencia (id, tipo, autor_id, motivo, relato) values ('$CASO', 'denuncia', '$C', 'risco_seguranca', 'Relato de prova da corrida.');
select privado.equipe_por('$A', '$C', 'corrida');
select privado.equipe_por('$B', '$C', 'corrida');
insert into privado.equipe_termo_aceite (usuario_id, versao)
select c, privado.equipe_termo_versao() from unnest(array['$A', '$B']::uuid[]) c;
SQL

zerar() {
  psql >/dev/null <<SQL
delete from privado.equipe_caso where ocorrencia_id = '$CASO';
delete from privado.equipe_acao where ocorrencia_id = '$CASO';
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

[ "$falha" = 0 ] && echo "✓ corrida da área da equipe" || { echo "✗ corrida da área da equipe" >&2; exit 1; }
