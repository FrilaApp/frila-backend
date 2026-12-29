#!/usr/bin/env bash
# Ensaio das duas corridas da confirmação à mão (20261225417000): duas pessoas ao mesmo tempo, e a pessoa contra o e-mail.
# Só se registra quem gravou. Cada caso roda numa cópia descartável do banco de origem, criada e derrubada pelo ensaio; a
# origem só é lida.
#
# Uso: ./scripts/ensaio-confirmar-aviso.sh <container_do_banco> <banco_de_origem>
# A origem tem de estar com as migrações todas: supabase db reset --local
# shellcheck disable=SC2154  # saida_a e saida_b vêm de fecha()
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

C="${1:?informe o container do Postgres}"
ORIGEM="${2:?informe o banco de origem (só é lido)}"
. scripts/lib-ensaio-duas-sessoes.sh
ensaio_inicia

# Uma conta sintética da equipe, sem relação com nada.
operador() {
  local id
  id=$(psql1 -c 'select gen_random_uuid()')
  psql1 >/dev/null <<SQL || return 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$id', 'authenticated', 'authenticated', 'op$1@ensaio.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$id', 'contratante', 'Conta Sintética', 'op$1@ensaio.invalid', '+556199900000$1', '1990-01-01', '2026-11-13', now());
insert into privado.conta_equipe (usuario_id) values ('$id');
SQL
  printf '%s' "$id"
}

# Uma retirada pedida há 8 dias e ainda sem a confirmação.
monta() {
  banco_novo
  [ "$(psql1 -c "select to_regprocedure('privado.operacao_confirmar_aviso_a_mao(text,text,uuid)') is not null")" = t ] ||
    { echo "✗ a origem não tem a 20261225417000" >&2; exit 1; }
  OP1=$(operador 1) || exit 1
  OP2=$(operador 2) || exit 1
  R=$(retirada '3 days' '0' null) || exit 1
  psql1 -c "select privado.emitir_alerta('apagamento_em_7_dias_' || replace('$R', '-', ''), jsonb_build_object('valor', 1))" >/dev/null
  psql1 -c "update privado.aviso_pedido set desde = now() - interval '8 days' where pendencia like 'retirada:$R:%'" >/dev/null
  [ "$(psql1 -c "select count(*) from privado.avisos_sem_confirmacao() where protocolo = '$R' and pedido_desde < now() - interval '7 days'")" = 1 ] ||
    { echo "✗ a pendência do ensaio não ficou montada" >&2; exit 1; }
}
pessoa() { manda "$1" "select 'r=' || (privado.operacao_confirmar_aviso_a_mao('$R', 'Conferido com a equipe no ensaio', '$2') ->> 'protocolo' = '$R');"; }
email() { manda "$1" "select privado.confirmar_aviso_de_apagamento('apagamento_em_7_dias_' || replace('$R', '-', ''));"; }
registros() {
  psql1 -c "select coalesce(string_agg(usuario_id::text, ',' order by id), '-') from privado.equipe_registro
             where ocorrencia_id = '$R' and acao = 'confirmar_aviso_a_mao'"
}
# A primeira sessão grava e não termina; a segunda chega, para na trava e só responde depois.
corrida() { # $1 e $2: os comandos da primeira e da segunda
  abre a; manda a 'begin;'; eval "$1"; manda a "select 'feito';"; espera a 1
  abre b; manda b 'begin;'; eval "$2"; manda b "select 'feito';"; parou_em b 1; t=$TRAVA
  manda a 'commit;'; fecha a
  espera b 1 && manda b 'commit;'
  fecha b
}

monta
corrida "pessoa a $OP1" "pessoa b $OP2"
nome='duas pessoas: só a primeira registra, e a segunda ouve que já está confirmado'
if [ -n "$t" ] && [ "$saida_a" = 0 ] && grep -q '^r=true$' "$T/a.out" && [ "$saida_b" != 0 ] && grep -q ja_confirmado "$T/b.out" &&
   [ "$(registros)" = "$OP1" ]
then ok "$nome"; else ruim "$nome" "trava=${t:-nenhuma} saídas=$saida_a,$saida_b registros=$(registros)"; fi

monta
corrida 'email a' "pessoa b $OP2"
nome='o e-mail chega antes da pessoa: ela ouve que já está confirmado e nada é registrado'
if [ -n "$t" ] && [ "$saida_a" = 0 ] && [ "$saida_b" != 0 ] && grep -q ja_confirmado "$T/b.out" && [ "$(registros)" = - ]
then ok "$nome"; else ruim "$nome" "trava=${t:-nenhuma} saídas=$saida_a,$saida_b registros=$(registros)"; fi

monta
corrida "pessoa a $OP1" 'email b'
nome='a pessoa chega antes do e-mail: a data e o registro são os dela'
data_dela=$(psql1 -c "select e.aviso_de_apagamento_em = r.em from privado.conteudo_escondido e
                        join privado.equipe_registro r on r.ocorrencia_id = e.id and r.acao = 'confirmar_aviso_a_mao' where e.id = '$R'")
if [ -n "$t" ] && [ "$saida_a" = 0 ] && [ "$saida_b" = 0 ] && [ "$(registros)" = "$OP1" ] && [ "$data_dela" = t ]
then ok "$nome"; else ruim "$nome" "trava=${t:-nenhuma} saídas=$saida_a,$saida_b registros=$(registros) data=${data_dela:-nenhuma}"; fi

exit "$falha"
