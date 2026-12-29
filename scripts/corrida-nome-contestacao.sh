#!/usr/bin/env bash
# Corrida do nome que não voltou à tela (20261225389100): a limpeza diária contra a contestação de quem denunciou. O pgTAP roda
# numa sessão só e não vê uma transação esperar pela outra.
#
# A. A contestação entra primeiro e segura a linha: a limpeza não espera nem apaga, e o original fica.
# B. A limpeza entra primeiro: a contestação espera, é recusada (sem_retirada_para_contestar) e o original saiu.
#
# A limpeza é a do banco inteiro: só no banco LOCAL. Para o disparo dos agendamentos enquanto roda. No fim apaga o que criou, com as
# mensagens e os alertas dos casos criados, devolve a chave da denúncia urgente se ninguém a mudou e religa os agendamentos.
#
# Uso: DB_CONTAINER=<contêiner> ./scripts/corrida-nome-contestacao.sh        SEGURA_S=4
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

[ -n "${DB_CONTAINER:-}" ] || { echo "Diga o banco: DB_CONTAINER=<contêiner> $0" >&2; exit 2; }
DB=$DB_CONTAINER
. scripts/lib-banco-local.sh
banco_local || exit 2
SEGURA_S=${SEGURA_S:-4}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

TMP=$(mktemp -d)
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado "%s", veio "%s"\n' "$3" "$2" "$1" >&2; falha=1; fi
}

RUN=$(( (RANDOM % 90000) + 10000 ))   # marca desta execução
id() { printf 'df%06d-0000-4000-8000-%012d' "$RUN" "$1"; }
ALVO=$(id 1) QUEM=$(id 2) EQUIPE=$(id 3)
PESSOAS="'$ALVO', '$QUEM', '$EQUIPE'"

chave_antes=$(psql -c "select ligada from privado.denuncia_urgente_chave" </dev/null) || { echo "sem banco local em $DB" >&2; exit 1; }
disparo() { docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -XqAt -c 'show cron.launch_active_jobs'; }
agendador_antes=$(disparo)
case "$agendador_antes" in on | off) ;; *) echo "não sei se os agendamentos disparam ('$agendador_antes')" >&2; exit 1 ;; esac
# shellcheck disable=SC2329  # chamada pelo trap
religar() { [ "$agendador_antes" != on ] || DB_CONTAINER="$DB" ./scripts/agendador-local.sh ligar >/dev/null; }
trap religar EXIT
trap 'exit 130' INT TERM HUP   # interrompida, passa pela limpeza e religa do mesmo jeito
if ! DB_CONTAINER="$DB" ./scripts/agendador-local.sh parar >/dev/null || [ "$(disparo)" != off ]; then echo "não parei os agendamentos" >&2; exit 1; fi

# shellcheck disable=SC2329  # chamada pelo trap
limpar() {
  wait 2>/dev/null
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';  -- sem as travas de registro, e sem as cascatas: cada filha sai à mão
-- As da equipe são o registro do encerramento de cada caso.
create temp table casos on commit drop as select id from public.ocorrencia where autor_id in ('$QUEM', '$EQUIPE') or usuario_id = '$ALVO';
create temp table guardas on commit drop as select id from privado.conteudo_escondido where referencia = '$ALVO';
-- Só as mensagens e os alertas dos casos criados aqui, pelo protocolo ou pelo código.
create temp table codigos on commit drop as
  select x || left(replace(i.id::text, '-', ''), 8) as codigo from (select id from casos union all select id from guardas) i,
         unnest(array['denuncia_urgente_', 'caso_separado_', 'nome_sem_decisao_', 'contestacao_vencida_', 'apagamento_em_7_dias_']) x;
delete from pgmq.q_email where message ->> 'ocorrencia_id' in (select id::text from casos)
   or message ->> 'escondido_id' in (select id::text from guardas) or message ->> 'codigo' in (select codigo from codigos);
delete from privado.alerta_emitido where codigo in (select codigo from codigos);
delete from privado.contestacao_da_retirada where escondido_id in (select id from guardas);
delete from privado.troca_de_nome where escondido_id in (select id from guardas);
delete from privado.conteudo_escondido where id in (select id from guardas);
delete from privado.equipe_registro where ocorrencia_id in (select id from casos);
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from casos);
delete from public.ocorrencia where id in (select id from casos);
delete from privado.conta_equipe where usuario_id = '$EQUIPE';
delete from public.profissional where usuario_id in ($PESSOAS);
delete from privado.termos_aceite where usuario_id in ($PESSOAS);
delete from privado.auditoria_ciclo where entidade_id in (select id from casos);
delete from public.usuario where id in ($PESSOAS);
-- A chave só volta se ainda estiver como o roteiro a deixou.
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}' where ligada;
commit;
SQL
}
trap 'limpar; religar; rm -rf "$TMP"' EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select x.id::uuid, 'profissional', 'Pessoa Sintética', 'corrida-nome-$RUN-' || x.n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from (values ('$ALVO', 1), ('$QUEM', 2), ('$EQUIPE', 3)) x (id, n);
insert into public.profissional (id, usuario_id, ponto_base)
select id, id, 'POINT(-47.8822 -15.7852)' from public.usuario where id in ('$ALVO', '$QUEM');
insert into privado.conta_equipe (usuario_id) values ('$EQUIPE');
update privado.denuncia_urgente_chave set ligada = true;
select set_config('request.jwt.claims', '{"sub":"$QUEM","role":"authenticated"}', false) is null;
set role authenticated;
select public.denunciar(alvo_tipo => 'profissional', alvo_id => '$ALVO', motivo => 'violencia_mulher', relato => 'Relato sintético da corrida',
  chave => gen_random_uuid(), conteudo => 'nome', parece_menor => 'nao', papel => 'outra_pessoa');
SQL
caso=$(psql -c "select id from public.ocorrencia where autor_id = '$QUEM' and tipo = 'denuncia'" </dev/null)

# Nome trocado, nome novo gravado no meio e devolvido, com o prazo de contestar já vencido: o original fica na guarda, sem nada
# que o segure.
preparar() {
  psql >/dev/null <<SQL || { echo "não preparei a rodada" >&2; exit 1; }
delete from privado.contestacao_da_retirada where escondido_id in (select id from privado.conteudo_escondido where referencia = '$ALVO');
delete from privado.conteudo_escondido where referencia = '$ALVO';
update public.usuario set nome = 'Pessoa Sintética' where id = '$ALVO';
select privado.operacao_trocar_nome('$caso', '$EQUIPE', 'trocar', 'motivo sintético');
update public.usuario set nome = 'Nome Novo Sintético' where id = '$ALVO';
select privado.operacao_trocar_nome('$caso', '$EQUIPE', 'devolver', 'motivo sintético');
update privado.conteudo_escondido set decidido_em = decidido_em - interval '16 days' where referencia = '$ALVO';
SQL
}
CONTESTAR="select privado.operacao_marcar_contestacao('$caso', 'em_analise', 'contestação sintética', '$EQUIPE')"
LIMPAR="select privado.apagar_conteudo_retirado_vencido()"
original() { psql -c "select coalesce(original ->> 'nome', 'apagado') from privado.conteudo_escondido where referencia = '$ALVO'" </dev/null; }

# A primeira conexão faz o seu passo e segura a transação; a segunda só entra quando a primeira já está no pg_sleep.
corrida() {  # corrida <primeiro> <segundo>
  preparar
  psql > "$TMP/primeiro" 2>&1 <<SQL &
set application_name = 'corrida-nome-$RUN';
begin;
$1;
select pg_sleep($SEGURA_S);
commit;
SQL
  outra=$!
  dormindo=0
  for _ in $(seq 1 50); do
    dormindo=$(psql -c "select count(*) from pg_stat_activity where application_name = 'corrida-nome-$RUN' and wait_event = 'PgSleep'" </dev/null)
    [ "$dormindo" = 1 ] && break
    sleep 0.1
  done
  [ "$dormindo" = 1 ] || { echo "✗ não medi: a primeira conexão não chegou a segurar a linha" >&2; cat "$TMP/primeiro" >&2; exit 2; }
  segundo=$(psql -c "$2" </dev/null 2>&1)
  wait "$outra" || { echo "  ✗ a primeira conexão falhou" >&2; cat "$TMP/primeiro" >&2; falha=1; }
}

echo "▸ A. contestação primeiro"
corrida "$CONTESTAR" "$LIMPAR"
psql -c "$LIMPAR" </dev/null >/dev/null   # a rodada seguinte, já com a contestação à vista
exigir "$(original)" "Pessoa Sintética" "o original fica"

echo "▸ B. limpeza primeiro"
corrida "$LIMPAR" "$CONTESTAR"
grep -q 'sem_retirada_para_contestar' <<<"$segundo"
exigir "$?" 0 "a contestação é recusada"
exigir "$(original)" apagado "o original saiu"

# O mesmo com um texto trocado antes da decisão "não violou".
psql >/dev/null <<SQL || { echo "não montei o caso do texto" >&2; exit 1; }
delete from privado.contestacao_da_retirada where escondido_id in (select id from privado.conteudo_escondido where referencia = '$ALVO');
delete from privado.conteudo_escondido where referencia = '$ALVO';
update public.profissional set apresentacao = 'Texto sintético da corrida' where id = '$ALVO';
select set_config('request.jwt.claims', '{"sub":"$QUEM","role":"authenticated"}', false) is null;
set role authenticated;
select public.denunciar(alvo_tipo => 'profissional', alvo_id => '$ALVO', motivo => 'violencia_mulher', relato => 'Relato sintético do texto',
  chave => gen_random_uuid(), conteudo => 'texto_perfil', parece_menor => 'nao');
SQL
texto=$(psql -c "select o.id from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id where o.autor_id = '$QUEM' and d.conteudo = 'texto_perfil'" </dev/null)
preparar() {
  psql >/dev/null <<SQL || { echo "não preparei a rodada do texto" >&2; exit 1; }
delete from privado.contestacao_da_retirada where escondido_id in (select id from privado.conteudo_escondido where referencia = '$ALVO');
update privado.conteudo_escondido set nao_voltou = '{"apresentacao": "Texto sintético da corrida"}', decidido_em = privado.agora() - interval '16 days'
 where referencia = '$ALVO';
SQL
}
psql >/dev/null <<SQL || { echo "não decidi o caso do texto" >&2; exit 1; }
update public.profissional set apresentacao = 'Outro texto sintético' where id = '$ALVO';
select privado.aplicar_decisao('$texto', 'manter', 'O conteúdo está dentro das regras', '$EQUIPE', '{}', false, null);
SQL
CONTESTAR="select privado.operacao_marcar_contestacao('$texto', 'em_analise', 'contestação sintética', '$EQUIPE')"
original() { psql -c "select coalesce(nao_voltou ->> 'apresentacao', 'apagado') from privado.conteudo_escondido where referencia = '$ALVO'" </dev/null; }

echo "▸ C. texto: contestação primeiro"
corrida "$CONTESTAR" "$LIMPAR"
psql -c "$LIMPAR" </dev/null >/dev/null
exigir "$(original)" "Texto sintético da corrida" "o texto fica"

echo "▸ D. texto: limpeza primeiro"
corrida "$LIMPAR" "$CONTESTAR"
grep -q 'sem_retirada_para_contestar' <<<"$segundo"
exigir "$?" 0 "a contestação é recusada"
exigir "$(original)" apagado "o texto saiu"

[ "$falha" = 0 ] && echo "✓ corrida do nome e do texto: limpeza e contestação" || echo "✗ a corrida falhou" >&2
exit "$falha"
