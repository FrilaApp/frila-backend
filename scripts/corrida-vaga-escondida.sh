#!/usr/bin/env bash
# Corridas da vaga inteira escondida (20261225404000) e do texto escondido à mão (20261225405000). O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# V. A volta da migração com uma contestação entrando: a volta espera a marca e recusa. Se ela passar, a migração saiu do banco
#    local: `supabase db reset`.
# A. Pedido de autoridade entrando na hora do apagamento, na própria vaga e numa vaga republicada a partir dela: a rotina espera
#    o pedido e não apaga. Vale também para o texto escondido.
# B. A rotina primeiro: o pedido de autoridade espera a rotina acabar.
# C. A vaga reexibida e escondida de novo enquanto a rotina está no meio da fila: a retirada nova não é apagada.
#
# Só no banco LOCAL. Para os agendamentos, e apaga no fim o que criou.
#
# Uso: DB_CONTAINER=<contêiner> ./scripts/corrida-vaga-escondida.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
banco_local || exit 2
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TMP=$(mktemp -d)
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado "%s", veio "%s"\n' "$3" "$2" "$1" >&2; falha=1; fi
}

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução
id() { printf 'dc%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
DONO=$(id 1) EQUIPE=$(id 2) CASA=$(id 3)
V1=$(id 11) V2=$(id 12) COPIA=$(id 13) V3=$(id 14) V4=$(id 15) V5=$(id 16) T1=$(id 17) T2=$(id 18) T3=$(id 19) V6=$(id 20)
VAGAS="'$V1', '$V2', '$COPIA', '$V3', '$V4', '$V5', '$T1', '$T2', '$T3', '$V6'"
TRAVA=$RUN

disparo() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -c 'show cron.launch_active_jobs'; }
agendador_antes=$(disparo) || { echo "sem banco local em $DB" >&2; exit 1; }
case "$agendador_antes" in on | off) ;; *) echo "não sei se os agendamentos disparam ('$agendador_antes')" >&2; exit 1 ;; esac
# shellcheck disable=SC2329  # chamada pelo trap
religar() { [ "$agendador_antes" != on ] || DB_CONTAINER="$DB" ./scripts/agendador-local.sh ligar >/dev/null; }
trap religar EXIT
trap 'exit 130' INT TERM HUP
if ! DB_CONTAINER="$DB" ./scripts/agendador-local.sh parar >/dev/null || [ "$(disparo)" != off ]; then echo "não parei os agendamentos" >&2; exit 1; fi

# shellcheck disable=SC2329  # chamada pelo trap
limpar() {
  wait 2>/dev/null
  psql >/dev/null <<SQL || { echo "  ✗ a limpeza falhou; sobraram dados da marca $RUN" >&2; return 1; }
drop trigger if exists corrida_vaga_escondida_$RUN on public.vaga;
drop trigger if exists corrida_texto_escondido_$RUN on privado.texto_da_vaga_ocultado;
drop function if exists privado.corrida_vaga_escondida_$RUN();
begin;
set local session_replication_role = 'replica';  -- sem as travas de registro, e sem as cascatas: cada filha sai à mão
create temp table casos on commit drop as select id from public.ocorrencia where estabelecimento_id = '$CASA';
delete from pgmq.q_email where message ->> 'codigo' in
  (select 'apagamento_em_7_dias_' || replace(id::text, '-', '') from casos);
delete from privado.equipe_registro where ocorrencia_id in (select id from casos);
do \$\$
declare t record;
begin
  for t in select n.nspname, c.relname from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
            where a.attname = 'vaga_id' and c.relkind = 'r' and not a.attisdropped and n.nspname in ('public', 'privado') loop
    execute format('delete from %I.%I where vaga_id in ($(printf '%s' "$VAGAS" | sed "s/'/''/g"))', t.nspname, t.relname);
  end loop;
end \$\$;
delete from privado.auditoria_ciclo where entidade_id in ($VAGAS) or entidade_id in (select id from casos);
delete from public.vaga where id in ($VAGAS);
delete from public.ocorrencia where id in (select id from casos);
delete from privado.ordem_de_autoridade where alvo_id in ($VAGAS);
delete from public.membro_estabelecimento where estabelecimento_id = '$CASA';
delete from public.estabelecimento where id = '$CASA';
delete from privado.conta_equipe where usuario_id = '$EQUIPE';
delete from public.usuario where id in ('$DONO', '$EQUIPE');
commit;
SQL
}
# Limpeza que falha não devolve sucesso; o agendador volta nos dois casos.
# shellcheck disable=SC2329  # chamada pelo trap
sair() {
  local code=$?
  limpar || { [ "$code" -ne 0 ] || code=1; }
  religar
  rm -rf "$TMP"
  exit "$code"
}
trap sair EXIT

# Cada vaga nasce escondida há 7 meses, já avisada há 8 dias: a próxima rotina a apaga.
psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select x.id::uuid, 'contratante', 'Pessoa Sintética', 'corrida-vaga-$RUN-' || x.n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (values ('$DONO', 1), ('$EQUIPE', 2)) x (id, n);
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE');
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$CASA', 'Casa Sintética', '99999999999900', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$DONO', '$CASA', 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, republicada_de, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
  posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado, chave_cliente, publicado_por, publicado_em)
select x.id::uuid, '$CASA', (select id from public.funcao order by nome limit 1), x.origem::uuid, now() - interval '8 months', now() - interval '8 months' + interval '4 hours',
       'Local sintético', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, false, false, false, 'Recebe sintético', 'urgencia', 'publicada',
       gen_random_uuid(), '$DONO', now() - interval '9 months'
  from (values ('$V1', null), ('$V2', null), ('$COPIA', '$V2'), ('$V3', null), ('$V4', null), ('$V5', null), ('$T1', null), ('$T2', null), ('$T3', null), ('$V6', null)) x (id, origem);
SQL
esconder() {  # esconder <vaga>
  psql >/dev/null <<SQL
select privado.operacao_moderar_conteudo('$1', 'ocultar', 'Motivo sintético da corrida', '$EQUIPE');
update privado.vaga_ocultada set oculta_em = now() - interval '7 months', aviso_de_apagamento_em = now() - interval '8 days' where vaga_id = '$1';
SQL
}
guardado() { psql -c "select responsavel_local from public.vaga where id = '$1'" </dev/null; }
rotina() { psql -c "select privado.apagar_vaga_escondida_vencida()" </dev/null; }
ordem_lenta() {  # ordem_lenta <vaga>: marca o pedido e só confirma 2 segundos depois
  psql >/dev/null <<SQL
begin;
select privado.operacao_marcar_ordem('vaga', '$1', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga']);
select pg_sleep(2);
commit;
SQL
}

volta() {  # volta <arquivo>: o que o psql disser
  docker exec -i "$DB" psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 <"supabase/operacao/$1" 2>&1
}
marca_lenta() {  # marca_lenta <protocolo>: marca a contestação e só confirma 3 segundos depois
  psql >/dev/null <<SQL
begin;
select privado.operacao_marcar_contestacao('$1', 'em_analise', 'Contestação sintética da corrida', '$EQUIPE');
select pg_sleep(3);
commit;
SQL
}

echo "V. A volta com uma contestação entrando"
esconder "$V6" || exit 1
oc=$(psql -c "select ocorrencia_id from privado.vaga_ocultada where vaga_id = '$V6'" </dev/null)
marca_lenta "$oc" & marcando=$!
sleep 1
saida=$(volta voltar-vaga-escondida-vence.sql)
wait "$marcando"
exigir "$(grep -c 'contestação aberta' <<<"$saida")" 1 "a volta recusa a contestação que estava entrando"
exigir "$(psql -c "select count(*) from privado.contestacao_da_vaga_escondida where vaga_id = '$V6' and respondida_em is null" </dev/null 2>/dev/null)" 1 "e a marca continua lá"
reexibe="select privado.operacao_moderar_conteudo('$V6', 'reexibir', 'Motivo sintético da corrida', '$EQUIPE')"
psql -c "$reexibe" </dev/null >/dev/null 2>&1

# A mesma coisa na volta do texto escondido.
psql -c "select privado.operacao_moderar_texto('$V6', 'ocultar', 'Motivo sintético da corrida', '$EQUIPE')" </dev/null >/dev/null || exit 1
oc=$(psql -c "select ocorrencia_id from privado.texto_da_vaga_ocultado where vaga_id = '$V6'" </dev/null)
marca_lenta "$oc" & marcando=$!
sleep 1
saida=$(volta voltar-texto-escondido-vence.sql)
wait "$marcando"
exigir "$(grep -c 'contestação aberta' <<<"$saida")" 1 "a volta do texto recusa a contestação que estava entrando"
exigir "$(psql -c "select count(*) from privado.contestacao_do_texto_escondido where vaga_id = '$V6' and respondida_em is null" </dev/null 2>/dev/null)" 1 "e a marca continua lá"
reexibe="select privado.operacao_moderar_texto('$V6', 'reexibir', 'Motivo sintético da corrida', '$EQUIPE')"
psql -c "$reexibe" </dev/null >/dev/null 2>&1

echo "A. Pedido de autoridade entrando na hora do apagamento"
for par in "$V1 $V1 na própria vaga" "$V2 $COPIA numa vaga republicada"; do
  read -r vaga alvo como <<<"$par"
  esconder "$vaga" || exit 1
  ordem_lenta "$alvo" & marcando=$!
  sleep 0.7
  rotina >"$TMP/rotina" 2>"$TMP/erro"; exigir "$?" 0 "a rotina termina ($como)"
  wait "$marcando"; exigir "$?" 0 "o pedido entra ($como)"
  exigir "$(guardado "$vaga")" "Recebe sintético" "o texto fica ($como)"
done

echo "B. A rotina primeiro: o pedido espera"
esconder "$V3" || exit 1
psql >/dev/null <<SQL & apagando=$!
begin;
select privado.apagar_vaga_escondida_vencida();
select pg_sleep(3);
commit;
SQL
sleep 0.7
saida=$(psql -c "set lock_timeout = '800ms'" -c "select privado.operacao_marcar_ordem('vaga', '$V3', 'oficio sintetico $RUN', null, '$EQUIPE', array['vaga'])" 2>&1)
exigir "$(grep -c 'lock timeout' <<<"$saida")" 1 "o pedido não passa na frente da rotina em curso"
wait "$apagando"
exigir "$(guardado "$V3")" "Texto não disponível" "e a rotina apagou o que ninguém segurava"

echo "C. Reexibida e escondida de novo no meio da fila"
esconder "$V4" || exit 1
esconder "$V5" || exit 1
# A rotina para na primeira vaga até a outra sessão soltar a trava.
psql >/dev/null <<SQL || exit 1
create function privado.corrida_vaga_escondida_$RUN() returns trigger language plpgsql security definer set search_path to '' as \$\$
begin
  perform pg_advisory_xact_lock($TRAVA);
  return null;
end \$\$;
create trigger corrida_vaga_escondida_$RUN after update on public.vaga for each row when (old.id = '$V4') execute function privado.corrida_vaga_escondida_$RUN();
SQL
psql >/dev/null <<SQL & outra=$!
select pg_advisory_lock($TRAVA);
select pg_sleep(2);
select privado.operacao_moderar_conteudo('$V5', 'reexibir', 'Motivo sintético da corrida', '$EQUIPE');
select privado.operacao_moderar_conteudo('$V5', 'ocultar', 'Motivo sintético da corrida', '$EQUIPE');
select pg_advisory_unlock($TRAVA);
SQL
sleep 0.7
rotina >"$TMP/rotina" 2>"$TMP/erro"; exigir "$?" 0 "a rotina termina"
wait "$outra"; exigir "$?" 0 "a reexibição e a nova retirada entram"
exigir "$(guardado "$V4")" "Texto não disponível" "a primeira da fila sai"
exigir "$(guardado "$V5")" "Recebe sintético" "a retirada nova não herda o aviso da antiga"

echo "D. Texto escondido à mão"
esconder_texto() {  # esconder_texto <vaga>
  psql >/dev/null <<SQL
select privado.operacao_moderar_texto('$1', 'ocultar', 'Motivo sintético da corrida', '$EQUIPE');
update privado.texto_da_vaga_ocultado set oculto_em = now() - interval '7 months', aviso_de_apagamento_em = now() - interval '8 days' where vaga_id = '$1';
SQL
}
do_texto() { psql -c "select responsavel_local from privado.texto_da_vaga_ocultado where vaga_id = '$1'" </dev/null; }
rotina_do_texto() { psql -c "select privado.apagar_texto_escondido_vencido()" </dev/null; }
esconder_texto "$T1" || exit 1
ordem_lenta "$T1" & marcando=$!
sleep 0.7
rotina_do_texto >"$TMP/rotina" 2>"$TMP/erro"; exigir "$?" 0 "a rotina do texto termina"
wait "$marcando"
exigir "$(do_texto "$T1")" "Recebe sintético" "com o pedido entrando, o texto fica"
esconder_texto "$T2" || exit 1
esconder_texto "$T3" || exit 1
psql >/dev/null <<SQL || exit 1
create trigger corrida_texto_escondido_$RUN after update on privado.texto_da_vaga_ocultado for each row when (old.vaga_id = '$T2')
  execute function privado.corrida_vaga_escondida_$RUN();
SQL
psql >/dev/null <<SQL & outra=$!
select pg_advisory_lock($TRAVA);
select pg_sleep(2);
select privado.operacao_moderar_texto('$T3', 'reexibir', 'Motivo sintético da corrida', '$EQUIPE');
select privado.operacao_moderar_texto('$T3', 'ocultar', 'Motivo sintético da corrida', '$EQUIPE');
select pg_advisory_unlock($TRAVA);
SQL
sleep 0.7
rotina_do_texto >"$TMP/rotina" 2>"$TMP/erro"; exigir "$?" 0 "a rotina do texto termina no meio da fila"
wait "$outra"
exigir "$(do_texto "$T2")" "Texto não disponível" "o primeiro texto da fila sai"
exigir "$(do_texto "$T3")" "Recebe sintético" "o texto escondido de novo não herda o aviso"

[ "$falha" = 0 ] && echo "corridas da vaga escondida: ok" || echo "corridas da vaga escondida: FALHOU" >&2
exit "$falha"
