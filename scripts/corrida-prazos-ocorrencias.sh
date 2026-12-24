#!/usr/bin/env bash
# Corridas da rotina que apaga as ocorrências vencidas (20261224291000), com duas conexões.
#
#   1. Outra conexão segura uma ocorrência vencida: a rotina pula essa linha, apaga as outras e não espera.
#   2. Um caso se abre depois que a rotina fez a lista: ela confere de novo com a linha travada, e a ocorrência fica.
#
# As ocorrências são sintéticas, com data de 2019, e saem no fim. Sem a guarda da apuração no banco, o script cria as duas funções
# dela, vazias, e as apaga no fim.
#
# Uso: DB_CONTAINER=<contêiner do banco local> ./scripts/corrida-prazos-ocorrencias.sh
set -uo pipefail

DB=${DB_CONTAINER:-supabase_db_frila-backend}
psql() { docker exec -i "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }
ok()     { printf '  ✓ %s\n' "$1"; }
falhou() { printf '  ✗ %s\n' "$1" >&2; falha=1; }
falha=0
CHAVE=982982
id() { printf '98200001-0000-4000-8000-%012d' "$1"; }
CRIOU=nao

# shellcheck disable=SC2329 # chamada pelo trap EXIT
limpar() {
  psql <<SQL >/dev/null || echo "  aviso: a limpeza falhou; sobraram linhas 98200001-…" >&2
drop trigger if exists corrida_pausa on public.ocorrencia;
drop function if exists privado.corrida_pausa();
set session_replication_role = 'replica';
delete from privado.auditoria_ciclo where entidade_id::text like '98200001-%';
delete from public.ocorrencia where id::text like '98200001-%';
delete from public.usuario where id::text like '98200001-%';
SQL
  [ "$CRIOU" = sim ] && psql -c 'drop function if exists privado.casos_que_prendem(text, uuid), privado.ordens_que_prendem(text, uuid)' >/dev/null
}
trap limpar EXIT

if [ "$(psql -c "select to_regprocedure('privado.casos_que_prendem(text,uuid)') is null")" = t ]; then
  CRIOU=sim
  psql <<'SQL' >/dev/null || exit 1
create function privado.casos_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select '{}'::uuid[] $$;
create function privado.ordens_que_prendem(p_origem text, p_id uuid) returns uuid[] language sql stable as $$ select '{}'::uuid[] $$;
SQL
fi

montar() {
  psql <<SQL >/dev/null || exit 1
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select ('98200001-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'contratante', 'Pessoa Sintética ' || n, 'corrida-982-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from generate_series(1, 3) n on conflict do nothing;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo, criada_em, resolvido_em) values
  ('$(id "$1")', 'denuncia', '$(id 1)', '$(id 2)', 'outro', '2019-01-01', '2019-01-02'),
  ('$(id "$2")', 'denuncia', '$(id 1)', '$(id 3)', 'outro', '2019-01-02', '2019-01-03');
SQL
}
existe() { psql -c "select count(*) from public.ocorrencia where id = '$1'"; }

echo "▸ 1. Outra conexão segura uma ocorrência vencida"
montar 11 12
( psql <<SQL >/dev/null
begin;
select 1 from public.ocorrencia where id = '$(id 11)' for update;
select pg_advisory_lock($CHAVE);
select pg_sleep(4);
rollback;
SQL
) &
segura=$!
for _ in $(seq 1 40); do [ "$(psql -c "select count(*) from pg_locks where locktype = 'advisory' and objid = $CHAVE and granted")" = 1 ] && break; sleep 0.1; done
if psql -c "set lock_timeout = '1s'" -c "select privado.apagar_ocorrencias_vencidas()" >/dev/null 2>&1; then ok "a rotina não esperou pela linha"; else falhou "a rotina parou na linha que outra conexão segura"; fi
if [ "$(existe "$(id 11)")" = 1 ] && [ "$(existe "$(id 12)")" = 0 ]; then ok "a linha presa ficou, e a outra saiu"; else falhou "esperava a 11 no banco e a 12 fora"; fi
wait "$segura"
psql -c "select privado.apagar_ocorrencias_vencidas()" >/dev/null
if [ "$(existe "$(id 11)")" = 0 ]; then ok "solta, ela sai na rodada seguinte"; else falhou "a linha solta não saiu"; fi

echo "▸ 2. Um caso se abre depois da lista"
montar 21 22
# A rotina para no meio: ao apagar a primeira linha, espera a chave que a outra conexão segura.
psql <<SQL >/dev/null || exit 1
create function privado.corrida_pausa() returns trigger language plpgsql as \$f\$ begin perform pg_advisory_xact_lock_shared($CHAVE); return old; end \$f\$;
create trigger corrida_pausa before delete on public.ocorrencia for each row when (old.id = '$(id 21)') execute function privado.corrida_pausa();
SQL
( psql <<SQL >/dev/null
select pg_advisory_lock($CHAVE);
do \$\$ begin
  for i in 1 .. 200 loop
    exit when exists (select 1 from pg_locks where locktype = 'advisory' and objid = $CHAVE and not granted);
    perform pg_sleep(0.05);
  end loop;
end \$\$;
insert into public.ocorrencia (id, tipo, autor_id, usuario_id, motivo) values ('$(id 23)', 'contestacao', '$(id 3)', '$(id 3)', 'Contestação de suspensão');
select pg_advisory_unlock($CHAVE);
SQL
) &
abre=$!
for _ in $(seq 1 40); do [ "$(psql -c "select count(*) from pg_locks where locktype = 'advisory' and objid = $CHAVE and granted")" = 1 ] && break; sleep 0.1; done
psql -c "select privado.apagar_ocorrencias_vencidas()" >/dev/null || falhou "a rotina falhou"
wait "$abre"
if [ "$(existe "$(id 21)")" = 0 ]; then ok "a primeira saiu"; else falhou "a primeira tinha de sair"; fi
if [ "$(existe "$(id 22)")" = 1 ]; then ok "a que ganhou um caso aberto no meio ficou"; else falhou "a que ganhou um caso aberto no meio foi apagada"; fi

[ "$falha" = 0 ] && echo "✓ As duas corridas da rotina de prazos passaram."
exit "$falha"
