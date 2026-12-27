#!/usr/bin/env bash
# Corrida do aviso sem conta (20261225362000). O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# 1. Dois avisos ao mesmo tempo no ÚLTIMO lugar do limite de uma origem, de conteúdos diferentes: um sai do ar, o outro não. Sem a
#    fila entre os dois, os dois contariam zero e os dois sairiam.
# 2. A linha de um conteúdo travada por outra transação: o aviso dele entra assim mesmo, como `falhou`, com alerta, e o aviso de
#    outro conteúdo, que chega junto, não fica preso.
# 3. A própria fila travada: o aviso entra assim mesmo, como `falhou`, com alerta.
# 4. Dois avisos ao mesmo tempo no último alerta próprio da hora, com a chave desligada: um tem alerta próprio, o outro vai no junto.
#
# Grava o limite que precisa e liga a chave no banco LOCAL, e deixa os dois como estavam, com tudo o que criou apagado.
#
# Uso: ./scripts/corrida-aviso-sem-conta.sh        BANCO=aviso RODADAS=4 ./scripts/corrida-aviso-sem-conta.sh
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1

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
limite_antes=$(psql -c "select to_jsonb(l) from privado.aviso_sem_conta_limite l" </dev/null)

limpar() {
  psql >/dev/null <<SQL || echo "  aviso: a limpeza falhou; sobraram dados da marca $RUN" >&2
begin;
set local session_replication_role = 'replica';
create temp table avisos on commit drop as select a.ocorrencia_id as id from privado.aviso_sem_conta a where a.email like 'corrida-$RUN-%';
create temp table fotos on commit drop as select id from privado.midia where dono_usuario_id::text like '$MARCA-%';
delete from pgmq.q_email where message ->> 'ocorrencia_id' in (select id::text from avisos);
delete from pgmq.q_email where message ->> 'codigo' in (select x || left(replace(id::text, '-', ''), 8) from avisos, unnest(array['aviso_segue_no_ar_', 'aviso_um_perfil_', 'aviso_fato_novo_', 'denuncia_urgente_']) x);
delete from privado.alerta_emitido where codigo in (select x || left(replace(id::text, '-', ''), 8) from avisos, unnest(array['aviso_segue_no_ar_', 'aviso_um_perfil_', 'aviso_fato_novo_', 'denuncia_urgente_']) x);
delete from privado.denuncia_detalhe where ocorrencia_id in (select id from avisos);
delete from privado.aviso_vez where ocorrencia_id in (select id from avisos);
delete from privado.aviso_sem_conta where ocorrencia_id in (select id from avisos);
delete from privado.conteudo_escondido where referencia in (select id from fotos);
delete from public.ocorrencia where id in (select id from avisos);
delete from privado.midia where id in (select id from fotos);
delete from public.profissional where usuario_id::text like '$MARCA-%';
delete from public.usuario where id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}';
delete from privado.aviso_sem_conta_limite;
delete from privado.aviso_sem_conta_limite_historico where valores ->> 'motivo' = 'corrida local $RUN';
insert into privado.aviso_sem_conta_limite
select (jsonb_populate_record(null::privado.aviso_sem_conta_limite, nullif('$limite_antes', '')::jsonb)).* where '$limite_antes' <> '';
delete from privado.conta_equipe where usuario_id::text like '$MARCA-%';
commit;
SQL
}
trap limpar EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('$MARCA-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'profissional', 'Corrida' || n || ' Sintetico $RUN',
       'corrida-$RUN-p' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from generate_series(1, $((RODADAS * 2 + 5))) n;
insert into public.profissional (id, usuario_id, ponto_base)
select u.id, u.id, 'POINT(-47.8822 -15.7852)' from public.usuario u where u.id::text like '$MARCA-%';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select u.id, u.id, 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-' || u.id || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from public.usuario u where u.id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = true;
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
# $1 = comando que trava algo; fica segurando em segundo plano.
segurar() {
  psql >/dev/null <<SQL
begin;
$1
select pg_sleep(7);
commit;
SQL
}

preso=$((RODADAS * 2 + 1)); livre=$((RODADAS * 2 + 2)); fila=$((RODADAS * 2 + 3))
segurar "select 1 from privado.midia where id = '$(id "$preso")' for update;" & trava=$!
sleep 0.5
inicio=$SECONDS
avisar "$preso" "189.251.1.1" 0 & primeiro=$!
sleep 0.7
avisar "$livre" "189.251.2.2" 0 || falhou "conteúdo travado: o aviso de outro conteúdo deu erro"
wait "$primeiro" || falhou "conteúdo travado: o aviso se perdeu"
[ $((SECONDS - inicio)) -lt 6 ] || falhou "conteúdo travado: os avisos esperaram a trava acabar"
wait "$trava"
[ "$(resultado "$preso")" = "falhou true" ] || falhou "conteúdo travado: esperava 'falhou' com alerta, veio '$(resultado "$preso")'"
[ "$(resultado "$livre")" = "escondeu false" ] || falhou "conteúdo travado: o outro aviso devia sair do ar, veio '$(resultado "$livre")'"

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
avisar "$um" "189.251.4.4" 1.5 & primeiro=$!
sleep 0.5
avisar "$outro" "189.251.5.5" 0 || falhou "teto por hora: o segundo aviso deu erro"
wait "$primeiro" || falhou "teto por hora: o primeiro aviso deu erro"
juntos=$(psql -c "select string_agg(juntado::text, ' ' order by juntado) from privado.aviso_sem_conta
                   where email in ('corrida-$RUN-$um@aviso.invalid', 'corrida-$RUN-$outro@aviso.invalid')" </dev/null)
[ "$juntos" = "false true" ] || falhou "teto por hora: esperava um próprio e um junto, veio '$juntos'"

if [ "$falha" -eq 0 ]; then
  echo "✓ $RODADAS rodadas: no último lugar de um limite só um passa; trava demorada não perde aviso nem segura os outros"
else
  exit 1
fi
