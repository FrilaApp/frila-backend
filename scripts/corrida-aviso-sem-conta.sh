#!/usr/bin/env bash
# Corrida do aviso sem conta (20261225362000). O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# 1. Dois avisos ao mesmo tempo no ÚLTIMO lugar do limite de uma origem, de conteúdos diferentes: um sai do ar, o outro não. Sem a
#    fila entre os dois, os dois contariam zero e os dois sairiam.
# 2. Uma linha que o aviso aponta travada por outra transação (a foto, a vaga, a casa, a conta): o aviso entra assim mesmo, como
#    `falhou`, com alerta, e o aviso de outro conteúdo, que chega junto, não fica preso.
# 3. A própria fila travada: o aviso entra assim mesmo, como `falhou`, com alerta.
# 4. Dois avisos no último alerta próprio da hora, com a chave desligada, o primeiro demorando mais do que o segundo espera pela fila:
#    o segundo entra e vai no junto, sem disputar o lugar.
# 5. O texto do perfil trocado enquanto o aviso dele espera: o automático não esconde o texto novo, e há alerta.
# 6. Recibos ao mesmo tempo no último lugar do teto do endereço (escrito de dois jeitos) e do total por hora: passa um só.
# 7. Aviso de criança que perde a fila dos alertas: vai no junto, contado como de criança.
# 8. O limite diário dos e-mails (20261225388600): duas rodadas no último lugar do dia, dois avisos no último lugar, e dois e-mails juntos ao
#    mesmo tempo. Passa um só, e a conta não anda a mais. E a rotina que ainda não tem o que mandar não tira o lugar do aviso que chega.
# 9. O e-mail que sai de qualquer jeito, com a conta do dia presa em outra gravação (20261225395000): é contado à parte, e a conferência soma.
#
# Para o disparo dos agendamentos enquanto roda: o vigia de saúde, a cada 5 minutos, também manda alerta e gasta do mesmo dia.
# Grava o limite que precisa e liga a chave no banco LOCAL, e deixa os dois como estavam, com tudo o que criou apagado.
#
# Uso: DB_CONTAINER=<contêiner> ./scripts/corrida-aviso-sem-conta.sh        DB_CONTAINER=<contêiner> BANCO=aviso RODADAS=4 ./scripts/corrida-aviso-sem-conta.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

# Fora do GitHub Actions, o banco é dito por nome e conferido antes do primeiro acesso. Na CI vale o banco da execução.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  [ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
  . scripts/lib-banco-local.sh
  banco_local || exit 2
fi
DB=${DB_CONTAINER:-supabase_db_frila-backend}
BANCO=${BANCO:-postgres}
RODADAS=${RODADAS:-3}
psql() { docker exec -i "$DB" psql -U postgres -d "$BANCO" -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

falha=0
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução: reexecutar não colide com a anterior
id() { printf 'af%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
MARCA="af$(printf %06d "$RUN")"

chave_antes=$(psql -c "select ligada from privado.denuncia_urgente_chave" </dev/null) || { echo "sem banco local em $DB/$BANCO" >&2; exit 1; }
gasto_antes=$(psql -c "select coalesce(jsonb_agg(g), '[]') from privado.aviso_sem_conta_gasto g" </dev/null)
parte_antes=$(psql -c "select coalesce(max(id), 0) from privado.aviso_sem_conta_gasto_a_parte" </dev/null)
disparo() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -c 'show cron.launch_active_jobs'; }
agendador_antes=$(disparo)
case "$agendador_antes" in on | off) ;; *) echo "não sei se os agendamentos disparam ('$agendador_antes')" >&2; exit 1 ;; esac
religar() { [ "$agendador_antes" != on ] || DB_CONTAINER="$DB" ./scripts/agendador-local.sh ligar >/dev/null; }
trap religar EXIT
trap 'exit 130' INT TERM HUP   # interrompida, passa pela limpeza e religa do mesmo jeito
if ! DB_CONTAINER="$DB" ./scripts/agendador-local.sh parar >/dev/null || [ "$(disparo)" != off ]; then echo "não parei os agendamentos" >&2; exit 1; fi
# Os alertas que não levam o número do caso: ficam como estavam.
COMUNS="('avisos_sem_conta', 'avisos_de_vitimas', 'aviso_recibos_no_teto', 'denuncias_urgentes_em_volume', 'aviso_possivel_defeito_na_pagina')"
comuns_antes=$(psql -c "select coalesce(jsonb_agg(a), '[]') from privado.alerta_emitido a where a.codigo in $COMUNS" </dev/null)
fila_antes=$(psql -c "select coalesce(max(msg_id), 0) from pgmq.q_email" </dev/null)
limite_antes=$(psql -c "select to_jsonb(l) from privado.aviso_sem_conta_limite l" </dev/null)

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table avisos on commit drop as select a.ocorrencia_id as id from privado.aviso_sem_conta a where a.email like 'corrida-$RUN-%';
create temp table fotos on commit drop as select id from privado.midia where dono_usuario_id::text like '$MARCA-%';
-- O que os gatilhos gravam por conta, foto, vaga e ocorrência criadas aqui.
delete from privado.auditoria_ciclo where entidade_id in (select id from avisos) or entidade_id::text like '$MARCA-%' or autor_id::text like '$MARCA-%';
delete from privado.termos_aceite where usuario_id::text like '$MARCA-%';
delete from pgmq.q_codigo_de_foto where message ->> 'midia_id' like '$MARCA-%';
delete from pgmq.q_email where message ->> 'ocorrencia_id' in (select id::text from avisos);
delete from pgmq.q_email where message ->> 'codigo' in (select x || left(replace(id::text, '-', ''), 8) from avisos, unnest(array['aviso_segue_no_ar_', 'aviso_um_perfil_', 'aviso_fato_novo_', 'denuncia_urgente_']) x);
delete from privado.alerta_emitido where codigo in (select x || left(replace(id::text, '-', ''), 8) from avisos, unnest(array['aviso_segue_no_ar_', 'aviso_um_perfil_', 'aviso_fato_novo_', 'denuncia_urgente_']) x);
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from avisos);
delete from privado.aviso_vez where ocorrencia_id in (select id from avisos);
delete from privado.aviso_sem_conta where ocorrencia_id in (select id from avisos);
delete from pgmq.q_email where message ->> 'escondido_id' in (select e.id::text from privado.conteudo_escondido e
                                               where e.referencia in (select id from fotos) or e.referencia::text like '$MARCA-%'
                                                  or e.referencia in (select id from public.profissional where usuario_id::text like '$MARCA-%'));
delete from privado.conteudo_escondido where referencia in (select id from public.profissional where usuario_id::text like '$MARCA-%');
delete from privado.conteudo_escondido where referencia in (select id from fotos);
delete from public.ocorrencia where id in (select id from avisos);
delete from privado.midia where id in (select id from fotos);
delete from privado.texto_da_vaga_ocultado where vaga_id::text like '$MARCA-%';
delete from privado.conteudo_escondido where referencia::text like '$MARCA-%';
delete from public.posicao where vaga_id::text like '$MARCA-%';
delete from public.vaga where id::text like '$MARCA-%';
delete from public.membro_estabelecimento where estabelecimento_id::text like '$MARCA-%';
delete from public.estabelecimento where id::text like '$MARCA-%';
delete from public.profissional where usuario_id::text like '$MARCA-%';
delete from public.usuario where id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}';
delete from privado.aviso_sem_conta_limite;
delete from privado.aviso_sem_conta_limite_historico where valores ->> 'motivo' = 'corrida local $RUN';
insert into privado.aviso_sem_conta_limite
select (jsonb_populate_record(null::privado.aviso_sem_conta_limite, nullif('$limite_antes', '')::jsonb)).* where '$limite_antes' <> '';
delete from privado.conta_equipe where usuario_id::text like '$MARCA-%';
delete from privado.aviso_sem_conta_gasto;
delete from privado.aviso_sem_conta_gasto_a_parte where id > ${parte_antes:-0};
insert into privado.aviso_sem_conta_gasto select * from jsonb_populate_recordset(null::privado.aviso_sem_conta_gasto, '${gasto_antes:-[]}');
delete from pgmq.q_email where msg_id > ${fila_antes:-0} and message ->> 'codigo' in $COMUNS;
delete from privado.alerta_emitido where codigo in $COMUNS;
insert into privado.alerta_emitido select * from jsonb_populate_recordset(null::privado.alerta_emitido, '${comuns_antes:-[]}');
commit;
SQL
}
SAIDA=$(mktemp)
trap 'limpar; religar; rm -f "$SAIDA"' EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('$MARCA-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'profissional', 'Corrida' || n || ' Sintetico $RUN',
       'corrida-$RUN-p' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from generate_series(1, $((RODADAS * 2 + 10))) n;
insert into public.profissional (id, usuario_id, ponto_base)
select u.id, u.id, 'POINT(-47.8822 -15.7852)' from public.usuario u where u.id::text like '$MARCA-%';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select u.id, u.id, 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-' || u.id || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from public.usuario u where u.id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = true;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values ('$(id 91)', 'contratante', 'Dona Corrida $RUN', 'corrida-$RUN-dona@frila.test', '1990-01-01', '2026-11-13', now());
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values ('$(id 90)', 'Bar Corrida $RUN', '99$(printf %012d "$RUN")', 'food_service', 'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values ('$(id 91)', '$(id 90)', 'administrador');
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos,
                         posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, observacoes, modo,
                         chave_cliente, publicado_por, publicado_em, estado)
select v, '$(id 90)', (select id from public.funcao where nome = 'garçom'), now() + interval '3 days', now() + interval '3 days 5 hours',
       'Rua Sintética', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe Sintético',
       'Observação ' || v, 'urgencia', gen_random_uuid(), '$(id 91)', now(), 'publicada'
  from unnest(array['$(id 92)'::uuid, '$(id 93)'::uuid]) v;
insert into privado.conta_equipe (usuario_id) values ('$(id 1)');
select privado.mudar_limite_do_aviso(1, 100000, 100000, 100000, 100000, 100000, 100000, '$(id 1)', 'corrida local $RUN');
SQL

# $1 = profissional, $2 = endereço de origem, $3 = segundos segurando a transação depois do aviso
avisar() {
  psql >/dev/null <<SQL
begin;
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-$1@aviso.invalid',
  'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'foto_perfil', 'relato', 'Relato sintético da corrida',
  'chave', gen_random_uuid(), 'perfil_nome', 'Corrida$1 Sintetico $RUN'), '$2');
select pg_sleep($3);
commit;
SQL
}

for ((r = 1; r <= RODADAS; r++)); do
  a=$((r * 2 - 1)); b=$((r * 2)); ip="189.$((RUN % 250)).$r.9"
  avisar "$a" "$ip" 2 & primeiro=$!
  sleep 0.7
  avisar "$b" "$ip" 0 || falhou "rodada $r: o segundo aviso deu erro"
  wait "$primeiro" || falhou "rodada $r: o primeiro aviso deu erro"
  fez=$(psql -c "select string_agg(d.automatico, ' ' order by d.automatico) from privado.denuncia_detalhe d
                   join privado.aviso_sem_conta s on s.ocorrencia_id = d.ocorrencia_id
                  where s.email in ('corrida-$RUN-$a@aviso.invalid', 'corrida-$RUN-$b@aviso.invalid')" </dev/null)
  [ "$fez" = "escondeu limite" ] || falhou "rodada $r: esperava um fora do ar e um no limite, veio '$fez'"
done

# O que aconteceu com o aviso do profissional $1: o que o automático fez e se houve alerta de conteúdo no ar.
resultado() {
  psql -c "select d.automatico || ' ' || (exists (select 1 from privado.alerta_emitido e
                    where e.codigo = 'aviso_segue_no_ar_' || left(replace(d.ocorrencia_id::text, '-', ''), 8)))::text
             from privado.denuncia_detalhe d join privado.aviso_sem_conta s on s.ocorrencia_id = d.ocorrencia_id
            where s.email = 'corrida-$RUN-$1@aviso.invalid'" </dev/null
}
# $1 = comando que trava algo, $2 = por quantos segundos (7 se não disser).
segurar() {
  psql >/dev/null <<SQL
begin;
$1
select pg_sleep(${2:-7});
commit;
SQL
}

livre=$((RODADAS * 2 + 2)); fila=$((RODADAS * 2 + 3))

# O aviso do texto da vaga $1, pelo link dela.
avisar_vaga() {
  psql >/dev/null <<SQL
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-$1@aviso.invalid',
  'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'texto_vaga', 'relato', 'Relato sintético da corrida',
  'chave', gen_random_uuid(), 'link', 'https://frilabr.com/app/v/$(id "$1")'), '189.251.$1.1');
SQL
}

# $1 = o que está travado, $2 = a trava, $3 = como avisar, $4 = apelido do aviso, $5 = profissional livre para o aviso vizinho
travado() {
  segurar "$2" & trava=$!
  sleep 0.5
  local inicio=$SECONDS
  $3 & local primeiro=$!
  sleep 0.7
  avisar "$5" "189.252.$4.2" 0 || falhou "$1: o aviso de outro conteúdo deu erro"
  wait "$primeiro" || falhou "$1: o aviso se perdeu"
  [ $((SECONDS - inicio)) -lt 6 ] || falhou "$1: os avisos esperaram a trava acabar"
  wait "$trava"
  [ "$(resultado "$4")" = "falhou true" ] || falhou "$1: esperava 'falhou' com alerta, veio '$(resultado "$4")'"
  [ "$(resultado "$5")" = "escondeu false" ] || falhou "$1: o outro aviso devia sair do ar, veio '$(resultado "$5")'"
}

preso=$((RODADAS * 2 + 1))
travado "foto travada" "select 1 from privado.midia where id = '$(id "$preso")' for update;" \
  "avisar $preso 189.251.1.1 0" "$preso" "$livre"
travado "vaga travada" "select 1 from public.vaga where id = '$(id 92)' for update;" \
  "avisar_vaga 92" 92 $((RODADAS * 2 + 6))
travado "casa travada" "select 1 from public.estabelecimento where id = '$(id 90)' for update;" \
  "avisar_vaga 93" 93 $((RODADAS * 2 + 7))
conta=$((RODADAS * 2 + 8))
travado "conta travada" "select 1 from public.usuario where id = '$(id "$conta")' for update;" \
  "avisar $conta 189.251.8.1 0" "$conta" $((RODADAS * 2 + 9))

segurar "select pg_advisory_xact_lock(hashtextextended('aviso sem conta: limite', 0));" & trava=$!
sleep 0.5
inicio=$SECONDS
avisar "$fila" "189.251.3.3" 0 || falhou "fila travada: o aviso se perdeu"
[ $((SECONDS - inicio)) -lt 6 ] || falhou "fila travada: o aviso esperou a trava acabar"
wait "$trava"
[ "$(resultado "$fila")" = "falhou true" ] || falhou "fila travada: esperava 'falhou' com alerta, veio '$(resultado "$fila")'"

um=$((RODADAS * 2 + 4)); outro=$((RODADAS * 2 + 5))
# Cabe exatamente um alerta próprio a mais na última hora.
psql >/dev/null <<SQL
update privado.denuncia_urgente_chave set ligada = false;
update privado.aviso_sem_conta_limite set proprios_por_hora = 1 +
  (select count(*) from privado.aviso_sem_conta s where s.proprio and not s.vitima_propria and s.criado_em > privado.agora() - interval '1 hour');
SQL
avisar "$um" "189.251.4.4" 3 & primeiro=$!
sleep 0.5
avisar "$outro" "189.251.5.5" 0 || falhou "teto por hora: o segundo aviso deu erro"
wait "$primeiro" || falhou "teto por hora: o primeiro aviso deu erro"
juntos=$(psql -c "select string_agg(juntado::text, ' ' order by juntado) from privado.aviso_sem_conta
                   where email in ('corrida-$RUN-$um@aviso.invalid', 'corrida-$RUN-$outro@aviso.invalid')" </dev/null)
[ "$juntos" = "false true" ] || falhou "teto por hora: esperava um próprio e um junto, veio '$juntos'"

# O texto muda com o aviso na fila do limite: quando ele a consegue, o que há para esconder já é outro.
troca=$((RODADAS * 2 + 10))
psql >/dev/null <<SQL
update privado.denuncia_urgente_chave set ligada = true;
-- O teto de alertas volta a ter folga: o cenário de cima o encheu.
update privado.aviso_sem_conta_limite set por_origem = 100000, proprios_por_hora = 100000;
update public.profissional set apresentacao = 'Texto sintético de antes' where usuario_id = '$(id "$troca")';
SQL
segurar "select pg_advisory_xact_lock(hashtextextended('aviso sem conta: limite', 0));" 1.4 & trava=$!
sleep 0.3
psql >/dev/null <<SQL & primeiro=$!
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-$troca@aviso.invalid',
  'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'texto_perfil', 'relato', 'Relato sintético da corrida',
  'chave', gen_random_uuid(), 'perfil_nome', 'Corrida$troca Sintetico $RUN'), '189.251.6.6');
SQL
sleep 0.4
psql -c "update public.profissional set apresentacao = 'Texto sintético de depois' where usuario_id = '$(id "$troca")'" >/dev/null </dev/null
wait "$primeiro" || falhou "texto trocado: o aviso deu erro"
wait "$trava"
[ "$(resultado "$troca")" = "falhou true" ] || falhou "texto trocado: esperava 'falhou' com alerta, veio '$(resultado "$troca")'"
[ "$(psql -c "select apresentacao from public.profissional where usuario_id = '$(id "$troca")'" </dev/null)" = "Texto sintético de depois" ] ||
  falhou "texto trocado: o texto novo saiu do ar sozinho"

# Recibos: com origem assinada, o teto do endereço em três e folga na origem e na hora.
psql -c "select privado.mudar_limite_do_recibo(3, 100000, 100000, '$(id 1)', 'corrida local $RUN')" >/dev/null </dev/null || falhou "recibo: não gravei os tetos"
# $1 = e-mail (antes do @), $2 = endereço de origem, $3 = segundos segurando a transação
recibo() {
  psql >/dev/null <<SQL
begin;
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-$1@aviso.invalid',
  'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'nao_sei', 'relato', 'Relato sintético da corrida',
  'chave', gen_random_uuid()), '$2');
select pg_sleep($3);
commit;
SQL
}
# Dois recibos já saíram para este endereço; sobra um, e dois avisos chegam juntos, um deles com o endereço escrito de outro jeito.
for _ in 1 2; do recibo recibo 189.251.9.1 0 || falhou "recibo: os primeiros avisos deram erro"; done
recibo recibo 189.251.9.2 3 & primeiro=$!
sleep 0.5
recibo recibo+outra 189.251.9.3 0 || falhou "recibo: o segundo aviso deu erro"
wait "$primeiro" || falhou "recibo: o primeiro aviso deu erro"
recibos=$(psql -c "select count(*) filter (where recibo) || ' de ' || count(*) from privado.aviso_sem_conta
                    where email like 'corrida-$RUN-recibo%@aviso.invalid'" </dev/null)
[ "$recibos" = "3 de 4" ] || falhou "recibo por endereço: esperava 3 de 4, veio '$recibos'"

# Cabe um recibo a mais na hora, e chegam dois de endereços e origens diferentes.
psql >/dev/null <<SQL
update privado.aviso_sem_conta_limite set recibos_por_hora = 1 +
  (select count(*) from privado.aviso_sem_conta s where s.recibo and s.criado_em > privado.agora() - interval '1 hour');
SQL
recibo hora-um 189.251.10.1 1.5 & primeiro=$!
sleep 0.5
recibo hora-dois 189.251.10.2 0 || falhou "recibo por hora: o segundo aviso deu erro"
wait "$primeiro" || falhou "recibo por hora: o primeiro aviso deu erro"
recibos=$(psql -c "select count(*) filter (where recibo) || ' de ' || count(*) from privado.aviso_sem_conta
                    where email like 'corrida-$RUN-hora-%@aviso.invalid'" </dev/null)
[ "$recibos" = "1 de 2" ] || falhou "recibo por hora: esperava 1 de 2, veio '$recibos'"

segurar "select pg_advisory_xact_lock(hashtextextended('aviso sem conta: alerta', 0));" 3 & trava=$!
sleep 0.3
psql >/dev/null <<SQL || falhou "criança sem fila: o aviso se perdeu"
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-crianca@aviso.invalid',
  'papel', 'outra_pessoa', 'motivo', 'conteudo_intimo', 'conteudo', 'nao_sei', 'relato', 'Relato sintético da corrida',
  'parece_menor', 'sim', 'chave', gen_random_uuid()), '189.251.7.7');
SQL
wait "$trava"
[ "$(psql -c "select juntado from privado.aviso_sem_conta where email = 'corrida-$RUN-crianca@aviso.invalid'" </dev/null)" = "t" ] ||
  falhou "criança sem fila: esperava o aviso no junto"
# O junto é calculado numa transação desfeita: não deixa alerta nem e-mail.
criancas=$(psql <<SQL
begin;
delete from privado.alerta_emitido where codigo = 'avisos_sem_conta';
\o /dev/null
select privado.vigiar_avisos_sem_conta();
\o
select coalesce((select message #>> '{detalhes,criancas}' from pgmq.q_email
                  where message ->> 'codigo' = 'avisos_sem_conta' order by msg_id desc limit 1), 'sem');
rollback;
SQL
)
[ "$criancas" != "sem" ] && [ "$criancas" -ge 1 ] || falhou "criança sem fila: o junto não a conta como de criança ('$criancas')"

# O limite do dia. Perto da virada a conta anda em dois dias: vale o maior.
gasto() { psql -c "select coalesce(max(emails), 0) from privado.aviso_sem_conta_gasto where dia >= (now() at time zone 'UTC')::date" </dev/null; }
# $1 = o que se chama, $2 = segundos segurando a transação
numa_transacao() { psql <<SQL
begin;
select $1;
\o /dev/null
select pg_sleep($2);
commit;
SQL
}
for ((r = 1; r <= RODADAS; r++)); do
  antes=$(gasto)
  numa_transacao "privado.gastar_email_do_aviso(2, $((antes + 3)))" 0.6 > "$SAIDA" & primeiro=$!
  sleep 0.3
  segundo=$(numa_transacao "privado.gastar_email_do_aviso(2, $((antes + 3)))" 0)
  wait "$primeiro" || falhou "limite do dia, rodada $r: a primeira deu erro"
  [ "$(cat "$SAIDA")$segundo,$(gasto)" = "tf,$((antes + 2))" ] || falhou "limite do dia, rodada $r: esperava uma só no último lugar, veio '$(cat "$SAIDA")$segundo', de $antes para $(gasto)"
done

# Dois avisos de verdade, de conteúdos diferentes, com lugar para o alerta próprio de um.
antes=$(gasto)
psql >/dev/null <<SQL
update privado.denuncia_urgente_chave set ligada = false;
update privado.aviso_sem_conta_limite set proprios_por_hora = 100000, recibos_por_hora = 100000, emails_recibo = 1, emails_comum = $((antes + 3)), emails_vitima = $((antes + 3)), emails_horas = 24;
SQL
# $1 = apelido, $2 = origem, $3 = segundos segurando a transação
do_dia() { psql >/dev/null <<SQL
begin;
select privado.notificar_conteudo(jsonb_build_object('nome', 'Quiteria Avisante', 'email', 'corrida-$RUN-dia-$1@aviso.invalid',
  'papel', 'vitima', 'motivo', 'conteudo_intimo', 'conteudo', 'nao_sei', 'perfil_nome', 'Ninguém $1 $RUN', 'relato', 'Relato sintético da corrida',
  'chave', gen_random_uuid()), '$2');
select pg_sleep($3);
commit;
SQL
}
do_dia um 189.251.11.1 1 & primeiro=$!
sleep 0.4
do_dia dois 189.251.11.2 0 || falhou "limite do dia: o segundo aviso deu erro"
wait "$primeiro" || falhou "limite do dia: o primeiro aviso deu erro"
proprios=$(psql -c "select count(*) filter (where proprio) || ' de ' || count(*) from privado.aviso_sem_conta where email like 'corrida-$RUN-dia-%@aviso.invalid'" </dev/null)
[ "$proprios,$(gasto)" = "1 de 2,$((antes + 2))" ] || falhou "limite do dia: esperava 1 de 2 com alerta próprio, veio '$proprios', de $antes para $(gasto)"

# Dois e-mails juntos ao mesmo tempo: um por intervalo.
psql -c "delete from privado.alerta_emitido where codigo = 'avisos_sem_conta'" >/dev/null </dev/null
antes=$(gasto)
junto="privado.alertar_da_reserva('avisos_sem_conta', '{}')"
numa_transacao "$junto" 0.6 > "$SAIDA" & primeiro=$!
sleep 0.3
segundo=$(numa_transacao "$junto" 0)
wait "$primeiro"
[ "$(cat "$SAIDA")$segundo,$(gasto)" = "tf,$((antes + 1))" ] || falhou "e-mail junto: esperava um só, veio '$(cat "$SAIDA")$segundo', de $antes para $(gasto)"

# A rotina passa pelo e-mail junto fora da hora e continua aberta. O aviso que chega nesse meio tem lugar: sai com alerta próprio e recibo.
antes=$(gasto)
psql -c "update privado.aviso_sem_conta_limite set emails_recibo = $((antes + 100)), emails_comum = $((antes + 100)), emails_vitima = $((antes + 100))" >/dev/null </dev/null
numa_transacao "$junto" 3 > "$SAIDA" & rotina=$!
sleep 0.4
inicio=$SECONDS
do_dia na-rotina 189.251.11.3 0 || falhou "rotina aberta: o aviso deu erro"
[ $((SECONDS - inicio)) -lt 2 ] || falhou "rotina aberta: o aviso esperou por ela"
kill -0 "$rotina" 2>/dev/null || falhou "rotina aberta: ela terminou antes do aviso, e a cena não prova nada"
wait "$rotina"
[ "$(cat "$SAIDA")" = f ] || falhou "rotina aberta: o e-mail junto não era para sair"
saiu=$(psql -c "select proprio || ' ' || recibo from privado.aviso_sem_conta where email = 'corrida-$RUN-dia-na-rotina@aviso.invalid'" </dev/null)
[ "$saiu,$(gasto)" = "true true,$((antes + 3))" ] || falhou "rotina aberta: esperava alerta próprio e recibo, veio '$saiu', de $antes para $(gasto)"

# A conta do dia presa em outra gravação: o e-mail que sai de qualquer jeito vai à conta à parte, e o último lugar já o enxerga.
parte() { psql -c "select coalesce(sum(emails), 0) from privado.aviso_sem_conta_gasto_a_parte where dia = (now() at time zone 'UTC')::date" </dev/null; }
antes=$(gasto); fora=$(parte)
numa_transacao "pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0))" 3 >/dev/null & dona=$!
sleep 0.4
psql -c "select privado.gastar_email_do_aviso(1, null)" >/dev/null </dev/null || falhou "conta presa: a gravação deu erro"
wait "$dona"
[ "$(gasto),$(parte)" = "$antes,$((fora + 1))" ] || falhou "conta presa: esperava $antes e $((fora + 1)) à parte, veio $(gasto) e $(parte)"
cabe=$(psql -c "select privado.gastar_email_do_aviso(1, $((antes + fora + 1)))" </dev/null)
[ "$cabe" = f ] || falhou "conta presa: o que foi contado à parte não entrou na conferência"

if [ "$falha" -eq 0 ]; then
  echo "✓ $RODADAS rodadas: no último lugar de um limite só um passa; trava demorada não perde aviso, não segura os outros nem fura teto; conteúdo trocado não sai; o recibo não passa dos tetos, nem os e-mails do limite do dia; a rotina aberta não tira o lugar de quem avisa"
else
  exit 1
fi
