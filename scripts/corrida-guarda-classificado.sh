#!/usr/bin/env bash
# Guarda do conteúdo classificado (20261225422000) com duas sessões. O pgTAP roda numa só.
# 1. a classificação demora a fechar enquanto a rotina diária passa; 2. a vigia demora a fechar enquanto a equipe grava;
# 3. a classificação demora a fechar enquanto a volta roda; 4 e 5. a limpeza de denúncias e a correção da classificação, nas
# duas ordens; 6. a limpeza e uma classificação gravada sem passar pela conferência da denúncia; 7 e 8. a limpeza e o comando
# `regra`, nas duas ordens; 9 a 11. a decisão de dois avisos do mesmo conteúdo ao mesmo tempo, as duas sem comunicar e
# uma comunicando, nas duas ordens; 12 e 13. o registro da comunicação e a confirmação da baixa, nas duas ordens
# (20261225424000); 14. cada comando que grava marca, retirada ou classificação trava o conteúdo antes; 15. o encerrar
# repetido recusa conteúdo diferente sem travar, e trava os dois casos em ordem de id (20261225429000). Grava dado sintético no
# banco LOCAL e apaga no fim.
# Rode num banco recriado: a volta não pode encontrar conteúdo de outro teste.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

U=c0e1a072-0000-4000-8000-000000000001
P=c0e1a072-0000-4000-8000-000000000002
R=c0e1a072-0000-4000-8000-000000000003
O=c0e1a072-0000-4000-8000-000000000004
D=c0e1a072-0000-4000-8000-000000000005
D2=c0e1a072-0000-4000-8000-000000000006
O2=c0e1a072-0000-4000-8000-000000000007
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
primeira=$(mktemp)
segunda=$(mktemp)
apagar_o_caso() {
  psql >/dev/null <<SQL
set privado.retencao = 'on';
delete from privado.proposta_de_correcao where alvo in ('$D', '$D2', '$R');
delete from public.ocorrencia where id in ('$D', '$D2');
delete from pgmq.q_email where message ->> 'escondido_id' = '$R' or message ->> 'ocorrencia_id' in ('$D', '$D2');
delete from privado.conteudo_escondido where id = '$R';
delete from privado.guarda_do_classificado where alvo = '$R';
delete from privado.pendencia_do_classificado where alvo = '$R';
SQL
}
limpar() {
  apagar_o_caso 2>/dev/null
  psql >/dev/null <<SQL
set privado.retencao = 'on';
delete from public.ocorrencia where autor_id in ('$U', '$O');
delete from public.ocorrencia where autor_id = '$O2';
delete from privado.conta_equipe where usuario_id in ('$O', '$O2');
delete from public.profissional where id = '$P';
delete from public.usuario where id in ('$U', '$O', '$O2');
delete from auth.users where id in ('$U', '$O', '$O2');
SQL
}
trap 'limpar; rm -f "$primeira" "$segunda"' EXIT
limpar || exit 2

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', x.id::uuid, 'authenticated', 'authenticated', x.email, now(), now(), false, false
  from (values ('$U', 'prof@corrida1072.invalid'), ('$O', 'equipe@corrida1072.invalid'), ('$O2', 'equipe2@corrida1072.invalid')) x (id, email);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$U', 'profissional', 'Conta Sintética', 'prof@corrida1072.invalid', '+5561999005901', '1990-01-01', '2026-11-13', now()),
       ('$O', 'profissional', 'Conta Sintética', 'equipe@corrida1072.invalid', '+5561999005902', '1990-01-01', '2026-11-13', now()),
       ('$O2', 'profissional', 'Conta Sintética', 'equipe2@corrida1072.invalid', '+5561999005903', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$P', '$U', 'POINT(-47.8822 -15.7852)');
insert into privado.conta_equipe (usuario_id) values ('$O'), ('$O2');
SQL
# Uma retirada vencida, com o aviso antigo, e uma denúncia liberada sobre ela.
caso() {  # caso [idade da denúncia]
  local idade=${1:-7 months}
  apagar_o_caso
  psql >/dev/null <<SQL
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por, aviso_de_apagamento_em)
values ('$R', 'texto_perfil', '$P', '{"apresentacao": "Texto sintético retirado"}', now() - interval '7 months', 'retirar', 'ofensa',
  'Motivo sintético da decisão', now() - interval '7 months', '$O', now() - interval '8 days');
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado, criada_em)
values ('$D', 'denuncia', '$U', '$U', 'assedio', 'app', now() - interval '$idade', 'Encerrada no teste', now() - interval '$idade');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, vista_em)
values ('$D', 'texto_perfil', '$R', now(), now());
SQL
}
inteiro() { psql -c "select count(*) from privado.conteudo_escondido where id = '$R' and original ? 'apresentacao'" </dev/null; }
na_guarda() { psql -c "select count(*) from privado.guarda_do_classificado where alvo = '$R' and desde is not null and solta_em is null" </dev/null; }
pid_de() { sed -n 's/^PID //p' "$1" | head -1; }
dormindo() {  # dormindo <pid>: sim enquanto a sessão está no meio da transação, parada no pg_sleep
  [ "$(psql -c "select count(*) from pg_stat_activity where pid = ${1:-0} and wait_event = 'PgSleep'" </dev/null)" = 1 ] && echo sim || echo não
}
# A segunda sessão só parte depois de a primeira já ter gravado, sem ter fechado a transação.
esperar_a_primeira() {
  for _ in $(seq 1 100); do
    um_pid=$(pid_de "$primeira")
    [ -n "$um_pid" ] && [ "$(dormindo "$um_pid")" = sim ] && return 0
    sleep 0.05
  done
  echo "a primeira sessão não chegou a gravar" >&2; cat "$primeira" >&2; return 1
}
quem_segura() {  # quem_segura <pid>: os PIDs de que ele depende
  psql -c "select array_to_string(pg_blocking_pids(${1:-0}), ',')" </dev/null
}
classificar() {  # classificar <segundos com a transação aberta>
  psql >"$primeira" 2>&1 <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.operacao_corrigir_classificacao(retirada => '$R', regra => 'crianca', operador_id => '$O', motivo => 'motivo sintético do ensaio');
select pg_sleep($1);
commit;
SQL
}
rotina() {
  cat <<SQL
select 'PID ' || pg_backend_pid();
select privado.apagar_conteudo_retirado_vencido();
select privado.vigiar_guarda_menor();
select privado.apagar_decisoes_vencidas();
SQL
}

echo "1. a classificação aberta e a rotina diária:"
caso || exit 1
: >"$primeira"; classificar 3 & um=$!
esperar_a_primeira || exit 1
rotina | psql >"$segunda" 2>&1
exigir "$?" 0 "a rotina termina, sem espera circular"
exigir "$(dormindo "$um_pid")" sim "e termina com a classificação (PID $um_pid) ainda aberta"
exigir "$(inteiro)" 1 "antes de ela fechar, o conteúdo está inteiro"
printf '  classificação no PID %s, rotina no PID %s\n' "$um_pid" "$(pid_de "$segunda")"
wait "$um"; exigir "$?" 0 "a classificação fecha"
rotina | psql >/dev/null 2>&1
exigir "$(inteiro)" 1 "o conteúdo continua inteiro"
exigir "$(na_guarda)" 1 "e está na guarda"

echo "2. a vigia aberta e a equipe gravando:"
psql >/dev/null <<SQL || exit 1
update privado.guarda_do_classificado set desde = now() - interval '13 hours', avisado_em = null where alvo = '$R';
delete from privado.alerta_emitido where codigo like 'classificado_sem_analise_%';
SQL
: >"$primeira"; psql >"$primeira" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
begin;
select privado.vigiar_guarda_menor();
select pg_sleep(3);
commit;
SQL
um=$!
esperar_a_primeira || exit 1
: >"$segunda"; psql >"$segunda" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
set frila.troca_de_classificacao = 'correcao';
update privado.conteudo_escondido set classificacao = 'termos' where id = '$R';
SQL
dois=$!
segura=
for _ in $(seq 1 40); do
  dois_pid=$(pid_de "$segunda")
  [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
  [ -n "$segura" ] && break
  sleep 0.05
done
exigir "$segura" "$um_pid" "o PID ${dois_pid:-?} espera só o PID $um_pid"
exigir "$(na_guarda)" 1 "antes de a vigia fechar, o conteúdo ainda está na guarda"
wait "$um"; exigir "$?" 0 "a vigia fecha"
wait "$dois"; exigir "$?" 0 "a equipe grava depois, sem espera circular"
exigir "$(na_guarda)" 0 "e o que ela gravou valeu"

echo "3. a classificação aberta e a volta:"
caso || exit 1
: >"$primeira"; classificar 3 & um=$!
esperar_a_primeira || exit 1
{ echo "select 'PID ' || pg_backend_pid();"; cat supabase/operacao/voltar-guarda-do-classificado.sql; } | psql -1 >"$segunda" 2>&1
saiu=$?
exigir "$([ $saiu -ne 0 ] && echo recusou || echo desfez)" recusou "a volta não passa com a classificação aberta"
exigir "$(grep -c 'could not obtain lock' "$segunda")" 1 "porque não conseguiu a trava, sem esperar"
exigir "$(dormindo "$um_pid")" sim "com a classificação (PID $um_pid) ainda aberta"
printf '  classificação no PID %s, volta no PID %s: %s\n' "$um_pid" "$(pid_de "$segunda")" "$(grep -m1 -o 'ERROR:.*' "$segunda")"
wait "$um"; exigir "$?" 0 "a classificação fecha"
exigir "$(na_guarda)" 1 "e a guarda ficou"
psql -1 <supabase/operacao/voltar-guarda-do-classificado.sql >"$segunda" 2>&1
exigir "$(grep -c 'há conteúdo na guarda' "$segunda")" 1 "depois, a volta recusa pelo conteúdo guardado"

# Uma denúncia vencida para a limpeza, liberada e sem marca.
vencida() { caso '7 years'; }
limpeza() {  # limpeza <segundos com a transação aberta>
  cat <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.apagar_ocorrencias_vencidas();
select pg_sleep($1);
commit;
SQL
}
denuncia() { psql -c "select count(*) from public.ocorrencia where id = '$D'" </dev/null; }
pendencia() { psql -c "select count(*) from privado.pendencia_do_classificado where ocorrencia_id = '$D'" </dev/null; }
classificada() { psql -c "select count(*) from privado.conteudo_escondido where id = '$R' and classificacao = 'crianca'" </dev/null; }

echo "4. a limpeza de denúncias aberta e a correção:"
vencida || exit 1
: >"$primeira"; limpeza 3 | psql >"$primeira" 2>&1 & um=$!
esperar_a_primeira || exit 1
: >"$segunda"; psql >"$segunda" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
select privado.operacao_corrigir_classificacao(retirada => '$R', regra => 'crianca', operador_id => '$O', motivo => 'motivo sintético do ensaio');
SQL
dois=$!
segura=
for _ in $(seq 1 40); do
  dois_pid=$(pid_de "$segunda")
  [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
  [ -n "$segura" ] && break
  sleep 0.05
done
exigir "$segura" "$um_pid" "a correção (PID ${dois_pid:-?}) espera a limpeza (PID $um_pid)"
wait "$um"
exigir "$?" 0 "a limpeza fecha"
wait "$dois"; exigir "$([ $? -ne 0 ] && echo recusou || echo gravou)" recusou "e a correção é recusada"
exigir "$(grep -c 'Sem denúncia liberada' "$segunda")" 1 "porque já não há denúncia"
exigir "$(denuncia)" 0 "a denúncia saiu"
exigir "$(pendencia)" 0 "sem pendência para ela"
exigir "$(classificada)" 0 "e a classificação não foi gravada"

echo "5. a correção aberta e a limpeza de denúncias:"
vencida || exit 1
: >"$primeira"; classificar 3 & um=$!
esperar_a_primeira || exit 1
limpeza 0 | psql >"$segunda" 2>&1
exigir "$?" 0 "a limpeza termina, sem espera circular"
exigir "$(dormindo "$um_pid")" sim "e termina com a correção (PID $um_pid) ainda aberta"
printf '  correção no PID %s, limpeza no PID %s\n' "$um_pid" "$(pid_de "$segunda")"
exigir "$(denuncia)" 1 "a denúncia ficou"
wait "$um"; exigir "$?" 0 "a correção fecha"
exigir "$(pendencia)" 1 "com a pendência"
limpeza 0 | psql >/dev/null 2>&1
exigir "$(denuncia)" 1 "e a limpeza seguinte não a apaga"
psql >"$segunda" 2>&1 <<SQL
select privado.operacao_separar_denuncia('$D', 'Separado de novo no ensaio', '$O', true);
select privado.operacao_marcar_menor('$D', 'indicio', 'Marca sintética do ensaio', '$O');
SQL
exigir "$?" 0 "a marca depois funciona"
exigir "$(pendencia)" 0 "e a pendência sai"

echo "6. a limpeza de denúncias aberta e a classificação gravada direto:"
vencida || exit 1
: >"$primeira"; limpeza 3 | psql >"$primeira" 2>&1 & um=$!
esperar_a_primeira || exit 1
: >"$segunda"; psql >"$segunda" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
set frila.troca_de_classificacao = 'correcao';
update privado.conteudo_escondido set classificacao = 'crianca', classificada_por = '$O' where id = '$R';
SQL
dois=$!
segura=
for _ in $(seq 1 40); do
  dois_pid=$(pid_de "$segunda")
  [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
  [ -n "$segura" ] && break
  sleep 0.05
done
exigir "$segura" "$um_pid" "a gravação (PID ${dois_pid:-?}) espera a limpeza (PID $um_pid)"
wait "$um"; exigir "$?" 0 "a limpeza fecha"
wait "$dois"; exigir "$?" 0 "a gravação fecha depois"
exigir "$(denuncia)" 0 "a denúncia saiu"
exigir "$(pendencia)" 0 "sem pendência para ela"
exigir "$(na_guarda)" 1 "e o conteúdo está na guarda"

# O comando `regra` sobre a denúncia vencida: a retirada espera classificação e a ligação dela já está gravada.
ligada() {
  vencida || return 1
  psql -c "set frila.troca_de_classificacao = 'correcao'" \
    -c "update privado.conteudo_escondido set classificacao = 'pendente' where id = '$R'" </dev/null >/dev/null || return 1
  [ "$(psql -c "select count(*) from privado.retirada_ligada_a_denuncia where ocorrencia_id = '$D' and retirada = '$R'" </dev/null)" = 1 ] \
    || psql -c "insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada) values ('$D', '$R')" </dev/null
}
regra() {  # regra <segundos com a transação aberta>
  cat <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.operacao_gravar_regra('$D', 'crianca', '$O');
select pg_sleep($1);
commit;
SQL
}

echo "7. a limpeza de denúncias aberta e o comando regra:"
ligada || exit 1
: >"$primeira"; limpeza 3 | psql >"$primeira" 2>&1 & um=$!
esperar_a_primeira || exit 1
: >"$segunda"; regra 0 | psql >"$segunda" 2>&1 & dois=$!
segura=
for _ in $(seq 1 40); do
  dois_pid=$(pid_de "$segunda")
  [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
  [ -n "$segura" ] && break
  sleep 0.05
done
exigir "$segura" "$um_pid" "a regra (PID ${dois_pid:-?}) espera a limpeza (PID $um_pid)"
wait "$um"; exigir "$?" 0 "a limpeza fecha"
wait "$dois"; exigir "$([ $? -ne 0 ] && echo recusou || echo gravou)" recusou "e a regra é recusada"
exigir "$(grep -m1 -c 'nao_encontrado' "$segunda")" 1 "porque a denúncia saiu"
exigir "$(denuncia)" 0 "a denúncia saiu"
exigir "$(pendencia)" 0 "sem pendência para ela"
exigir "$(classificada)" 0 "e a classificação não foi gravada"

echo "8. o comando regra aberto e a limpeza de denúncias:"
ligada || exit 1
: >"$primeira"; regra 3 | psql >"$primeira" 2>&1 & um=$!
esperar_a_primeira || exit 1
limpeza 0 | psql >"$segunda" 2>&1
exigir "$?" 0 "a limpeza termina, sem espera circular"
exigir "$(dormindo "$um_pid")" sim "e termina com a regra (PID $um_pid) ainda aberta"
printf '  regra no PID %s, limpeza no PID %s\n' "$um_pid" "$(pid_de "$segunda")"
exigir "$(denuncia)" 1 "a denúncia ficou"
wait "$um"; exigir "$?" 0 "a regra fecha"
exigir "$(classificada)" 1 "com a classificação"
exigir "$(pendencia)" 1 "e a pendência"
limpeza 0 | psql >/dev/null 2>&1
exigir "$(denuncia)" 1 "a limpeza seguinte não a apaga"

# Dois casos separados do mesmo texto retirado, cada um com o aviso "sem indício" esperando decisão.
dois_avisos() {
  apagar_o_caso
  psql >/dev/null <<SQL
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por, classificacao, classificada_por, email_decisao_em)
values ('$R', 'texto_perfil', '$P', '{"apresentacao": "Texto sintético retirado"}', now(), 'retirar', 'ofensa',
  'Motivo sintético da decisão', now(), '$O', 'crianca', '$O', now());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
select x.id::uuid, 'denuncia', '$U', '$U', 'assedio', 'app', now(), 'Encerrada no teste' from (values ('$D'), ('$D2')) x (id);
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
select x.id::uuid, 'texto_perfil', '$R', now(), now() from (values ('$D'), ('$D2')) x (id);
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
select x.id::uuid, 'sem_indicio', '$O', now(), 'Marca sintética do ensaio' from (values ('$D'), ('$D2')) x (id);
SQL
}
decidir() {  # decidir <denúncia> <nao_comunicar|comunicar> <segundos com a transação aberta>
  cat <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.operacao_decidir_aviso_menor('$1', '$2', 'Decisão sintética do ensaio', '$O');
select pg_sleep($3);
commit;
SQL
}
separados() { psql -c "select count(*) from privado.denuncia_detalhe where ocorrencia_id in ('$D', '$D2') and separada_em is not null" </dev/null; }
enviados() { psql -c "select count(*) from pgmq.q_email where message ->> 'ocorrencia_id' in ('$D', '$D2')" </dev/null; }
marcas() { psql -c "select string_agg(marca || ':' || coalesce(aviso_decisao, '-'), ' ' order by ocorrencia_id) from privado.guarda_menor where ocorrencia_id in ('$D', '$D2')" </dev/null; }
disputar() {  # disputar <denúncia> <decisão> <denúncia> <decisão>: a segunda parte com a primeira ainda aberta
  : >"$primeira"; decidir "$1" "$2" 3 | psql >"$primeira" 2>&1 & um=$!
  esperar_a_primeira || exit 1
  : >"$segunda"; decidir "$3" "$4" 0 | psql >"$segunda" 2>&1 & dois=$!
  segura=
  for _ in $(seq 1 40); do
    dois_pid=$(pid_de "$segunda")
    [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
    [ -n "$segura" ] && break
    sleep 0.05
  done
  exigir "$segura" "$um_pid" "a segunda decisão (PID ${dois_pid:-?}) espera a primeira (PID $um_pid)"
  wait "$um"; exigir "$?" 0 "a primeira fecha"
}

echo "9. dois avisos do mesmo conteúdo decididos ao mesmo tempo:"
dois_avisos || exit 1
disputar "$D" nao_comunicar "$D2" nao_comunicar
wait "$dois"; exigir "$?" 0 "a segunda fecha"
exigir "$(separados)" 0 "e o aviso dos dois foi solto"
exigir "$(enviados)" 2 "um e-mail para cada denúncia"

echo "10. comunicar aberto e não comunicar:"
dois_avisos || exit 1
disputar "$D" comunicar "$D2" nao_comunicar
wait "$dois"; exigir "$([ $? -ne 0 ] && echo recusou || echo gravou)" recusou "o não comunicar é recusado"
exigir "$(grep -m1 -c 'outro_caso_no_conteudo' "$segunda")" 1 "por haver outro caso no conteúdo"
exigir "$(marcas)" "indicio:comunicar sem_indicio:-" "um é indício e o outro segue esperando"
exigir "$(separados)" 2 "nada foi solto"
exigir "$(enviados)" 0 "e nenhum e-mail saiu"

echo "11. não comunicar aberto e comunicar:"
dois_avisos || exit 1
disputar "$D2" nao_comunicar "$D" comunicar
wait "$dois"; exigir "$?" 0 "o comunicar fecha depois"
exigir "$(marcas)" "indicio:comunicar sem_indicio:nao_comunicar" "um é indício e o outro fica decidido"
exigir "$(separados)" 2 "nada foi solto"
exigir "$(enviados)" 0 "e nenhum e-mail saiu"

# Um indício sobre conteúdo já retirado, com a baixa proposta por uma pessoa.
baixa_proposta() {
  apagar_o_caso
  psql >/dev/null <<SQL
insert into privado.conteudo_escondido (id, conteudo, referencia, original, escondido_em, decisao, regra_aplicada, decisao_motivo,
  decidido_em, decidido_por, email_decisao_em)
values ('$R', 'texto_perfil', '$P', '{"apresentacao": "Texto sintético retirado"}', now(), 'retirar', 'ofensa',
  'Motivo sintético da decisão', now(), '$O', now());
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem, resolvido_em, resultado)
values ('$D', 'denuncia', '$U', '$U', 'assedio', 'app', now(), 'Encerrada no teste');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, escondido_id, email_decisao_em, separada_em)
values ('$D', 'texto_perfil', '$R', now(), now());
insert into privado.guarda_menor (ocorrencia_id, marca, marcado_por, marcado_em, motivo)
values ('$D', 'indicio', '$O', now(), 'Marca sintética do ensaio');
select privado.operacao_marcar_menor('$D', 'nao_menor', 'Baixa sintética do ensaio', '$O');
SQL
}
comunicar() {  # comunicar <segundos com a transação aberta>
  cat <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.operacao_registrar_comunicacao('$D', (now() at time zone 'America/Sao_Paulo')::date, 'canal sintético', '$O');
select pg_sleep($1);
commit;
SQL
}
confirmar() {  # confirmar <segundos com a transação aberta>
  cat <<SQL
select 'PID ' || pg_backend_pid();
begin;
select privado.operacao_marcar_menor('$D', 'nao_menor', 'Confirmação sintética do ensaio', '$O2');
select pg_sleep($1);
commit;
SQL
}
no_fim() {  # no_fim: a marca, a comunicação, a separação e a proposta
  psql -c "select g.marca || ' ' || (g.comunicado_em is not null) || ' ' || (d.separada_em is not null) || ' '
             || (select count(*) from privado.proposta_de_correcao where alvo = '$D')
             from privado.guarda_menor g join privado.denuncia_detalhe d using (ocorrencia_id) where g.ocorrencia_id = '$D'" </dev/null
}
em_disputa() {  # em_disputa <primeira> <segunda>: a segunda parte com a primeira ainda aberta
  : >"$primeira"; "$1" 3 | psql >"$primeira" 2>&1 & um=$!
  esperar_a_primeira || exit 1
  : >"$segunda"; "$2" 0 | psql >"$segunda" 2>&1 & dois=$!
  segura=
  for _ in $(seq 1 40); do
    dois_pid=$(pid_de "$segunda")
    [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
    [ -n "$segura" ] && break
    sleep 0.05
  done
  exigir "$segura" "$um_pid" "o segundo comando (PID ${dois_pid:-?}) espera o primeiro (PID $um_pid)"
  wait "$um"; exigir "$?" 0 "o primeiro fecha"
}

echo "12. o registro da comunicação aberto e a confirmação da baixa:"
baixa_proposta || exit 1
em_disputa comunicar confirmar
wait "$dois"; exigir "$([ $? -ne 0 ] && echo recusou || echo gravou)" recusou "a confirmação é recusada"
exigir "$(grep -m1 -c 'conteudo_ja_decidido' "$segunda")" 1 "pelo caso já comunicado"
exigir "$(no_fim)" "indicio true true 0" "indício, comunicado, separado e sem proposta"

echo "13. a confirmação da baixa aberta e o registro da comunicação:"
baixa_proposta || exit 1
em_disputa confirmar comunicar
wait "$dois"; exigir "$?" 0 "a comunicação já feita é registrada, sem impasse"
exigir "$(no_fim)" "indicio true true 0" "indício, comunicado, separado e sem proposta"

echo "14. com o conteúdo preso por outra sessão, cada comando espera por ele:"
dois_avisos || exit 1
: >"$primeira"; psql >"$primeira" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
begin;
select privado.travar_conteudo_de('$D');
select pg_sleep(120);
rollback;
SQL
um=$!
esperar_a_primeira || exit 1
hoje="(now() at time zone 'America/Sao_Paulo')::date"
por_que="'Motivo sintético do ensaio'"
espera() {  # espera <comando do moderar.sh> <chamada>
  local saida
  saida=$(psql -c "set lock_timeout = '700ms'" -c "select $2" 2>&1 </dev/null)
  exigir "$(grep -m1 -c 'lock timeout' <<<"$saida")" 1 "$1"
}
espera marca                   "privado.operacao_marcar_menor('$D', 'indicio', $por_que, '$O')"
espera decidir-aviso           "privado.operacao_decidir_aviso_menor('$D', 'comunicar', $por_que, '$O')"
espera comunicado              "privado.operacao_registrar_comunicacao('$D', $hoje, 'canal sintético', '$O')"
espera corrigir-comunicado     "privado.operacao_corrigir_comunicacao('$D', $hoje, 'canal sintético', $por_que, '$O')"
espera validado                "privado.operacao_registrar_validacao('$D', $hoje, '$O')"
espera encerrar-repetido       "privado.operacao_encerrar_repetido('$D2', '$D', $por_que, '$O')"
espera corrigir-classificacao  "privado.operacao_corrigir_classificacao('$R', 'contato', $por_que, '$O')"
espera separar                 "privado.operacao_separar_denuncia('$D', $por_que, '$O', true)"
espera liberar                 "privado.operacao_liberar_com_regra('$D', $por_que, '$O', 'sem-retirada')"
espera regra                   "privado.operacao_gravar_regra('$D', 'contato', '$O')"
espera classificar             "privado.operacao_classificar_retirada('$R', 'contato', '$O')"
espera contestacao-aceita      "privado.operacao_aceitar_contestacao('$D', 'ofensa', $por_que, '$O')"
espera reanalise-desfeita      "privado.operacao_desfazer_reanalise('$D', $por_que, '$O')"
exigir "$(dormindo "$um_pid")" sim "e tudo isso com o conteúdo ainda preso (PID $um_pid)"
psql -c "select pg_cancel_backend($um_pid)" </dev/null >/dev/null
wait "$um" 2>/dev/null

echo "15. o encerrar repetido:"
dois_avisos || exit 1
# Outra denúncia, de outro conteúdo, e o conteúdo do caso preso: a recusa vem sem esperar.
D3=c0e1a072-0000-4000-8000-000000000008
psql >/dev/null <<SQL || exit 1
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, origem) values ('$D3', 'denuncia', '$U', '$U', 'ofensa', 'app');
insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, separada_em) values ('$D3', 'recado_chamada', now());
SQL
segurar() {  # segurar <sql que trava>
  : >"$primeira"; psql >"$primeira" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
begin;
$1;
select pg_sleep(60);
rollback;
SQL
  um=$!
  esperar_a_primeira || exit 1
}
segurar "select privado.travar_conteudo_de('$D')"
saida=$(psql -c "set lock_timeout = '700ms'" -c "select privado.operacao_encerrar_repetido('$D3', '$D', $por_que, '$O')" 2>&1 </dev/null)
exigir "$(grep -m1 -c 'conteudo_diferente' <<<"$saida")" 1 "conteúdo diferente é recusado com o conteúdo preso"
psql -c "select pg_cancel_backend($um_pid)" </dev/null >/dev/null; wait "$um" 2>/dev/null
# Preso o caso de id menor, o comando espera por ele sem ter prendido o de id maior.
segurar "select 1 from public.ocorrencia where id = '$D' for no key update"
: >"$segunda"; psql >"$segunda" 2>&1 <<SQL &
select 'PID ' || pg_backend_pid();
select privado.operacao_encerrar_repetido('$D', '$D2', $por_que, '$O');
SQL
dois=$!
segura=
for _ in $(seq 1 40); do
  dois_pid=$(pid_de "$segunda")
  [ -n "$dois_pid" ] && segura=$(quem_segura "$dois_pid")
  [ -n "$segura" ] && break
  sleep 0.05
done
exigir "$segura" "$um_pid" "o comando (PID ${dois_pid:-?}) espera o caso de id menor"
exigir "$(psql -c "select 'livre' from public.ocorrencia where id = '$D2' for no key update nowait" 2>&1 </dev/null | grep -m1 -c livre)" 1 "e o de id maior segue livre"
psql -c "select pg_cancel_backend($um_pid)" </dev/null >/dev/null; wait "$um" 2>/dev/null; wait "$dois" 2>/dev/null
psql -c "set privado.retencao = 'on'; delete from public.ocorrencia where id = '$D3'" </dev/null >/dev/null

exit $falha
