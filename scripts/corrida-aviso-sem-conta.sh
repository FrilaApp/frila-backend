#!/usr/bin/env bash
# Corrida do aviso sem conta (20261225362000). O pgTAP roda numa sessão só e não vê uma transação esperar pela outra.
#
# Dois avisos ao mesmo tempo no ÚLTIMO lugar do limite de uma origem, de conteúdos diferentes: um sai do ar, o outro não. Sem a fila
# entre os dois, os dois contariam zero e os dois sairiam.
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
limite_antes=$(psql -c "select coalesce((select format('%s,%s,%s,%s,%L', por_origem, total_intimo, total_violencia, sem_origem_seguidos, motivo)
                                          from privado.aviso_sem_conta_limite), '')" </dev/null)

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
delete from privado.aviso_sem_conta where ocorrencia_id in (select id from avisos);
delete from privado.conteudo_escondido where referencia in (select id from fotos);
delete from public.ocorrencia where id in (select id from avisos);
delete from privado.midia where id in (select id from fotos);
delete from public.profissional where usuario_id::text like '$MARCA-%';
delete from public.usuario where id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = '${chave_antes:-f}';
delete from privado.aviso_sem_conta_limite;
commit;
SQL
  if [ -n "$limite_antes" ]; then
    psql -c "select privado.mudar_limite_do_aviso($limite_antes)" >/dev/null </dev/null || echo "  aviso: não devolvi o limite" >&2
  fi
}
trap limpar EXIT

psql >/dev/null <<SQL || { echo "não montei o cenário" >&2; exit 1; }
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('$MARCA-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'profissional', 'Corrida' || n || ' Sintetico $RUN',
       'corrida-$RUN-p' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from generate_series(1, $((RODADAS * 2))) n;
insert into public.profissional (id, usuario_id, ponto_base)
select u.id, u.id, 'POINT(-47.8822 -15.7852)' from public.usuario u where u.id::text like '$MARCA-%';
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select u.id, u.id, 'profissional', 'foto_perfil', 'perfil/corrida-$RUN-' || u.id || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from public.usuario u where u.id::text like '$MARCA-%';
update privado.denuncia_urgente_chave set ligada = true;
select privado.mudar_limite_do_aviso(1, 100000, 100000, 100000, 'corrida local');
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

if [ "$falha" -eq 0 ]; then
  echo "✓ $RODADAS rodadas: no último lugar do limite, só um sai do ar"
else
  exit 1
fi
