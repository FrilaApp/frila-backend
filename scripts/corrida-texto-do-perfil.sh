#!/usr/bin/env bash
# Texto do perfil (20261225431000) com duas sessões: duas pessoas marcam ao mesmo tempo dois casos separados do mesmo perfil, nas duas
# ordens. O pgTAP roda numa só. Grava dado sintético no banco LOCAL; rode num banco recriado.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

DB=${DB_CONTAINER:-supabase_db_frila-backend}
SESSAO=(docker exec -i -e PGOPTIONS='-c lock_timeout=10s -c statement_timeout=45s' "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1)
psql() { "${SESSAO[@]}" "$@"; }
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
u() { printf 'c0e1a431-0000-4000-8000-%012d' "$1"; }

psql >/dev/null <<SQL || exit 1
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', ('c0e1a431-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'authenticated', 'authenticated',
       'p' || n || '@corrida431.invalid', now(), now(), false, false from unnest(array[1, 2, 11, 12, 21, 22, 23, 24]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select id, 'profissional', 'Conta Sintética', email, '+55619994310' || right(id::text, 2), '1990-01-01', '2026-11-13', now()
  from auth.users where email like '%@corrida431.invalid';
insert into privado.conta_equipe (usuario_id) values ('$(u 1)'), ('$(u 2)');
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
select ('c0e1a431-0000-4000-8000-0000000001' || right(x.id::text, 2))::uuid, x.id, 'POINT(-47.88 -15.78)', 'Texto antigo sintético'
  from public.usuario x where x.id in ('$(u 11)', '$(u 12)');
SQL
chave=$(psql -c "select ligada from privado.denuncia_urgente_chave where unica")
trap 'psql -c "update privado.denuncia_urgente_chave set ligada = '"'"'$chave'"'"' where unica" >/dev/null' EXIT

# caso <denunciante> <conta denunciada> <profissional>: denuncia o texto e separa o caso; imprime a denúncia.
caso() {
  psql <<SQL
update privado.denuncia_urgente_chave set ligada = true where unica;
begin;
select set_config('request.jwt.claims', json_build_object('sub', '$(u "$1")', 'role', 'authenticated')::text, true) \g /dev/null
set local role authenticated;
select public.denunciar(alvo_tipo => 'profissional', alvo_id => '$3', motivo => 'assedio', relato => 'Relato sintético da corrida',
  chave => gen_random_uuid(), conteudo => 'texto_perfil', parece_menor => 'nao') ->> 'ocorrencia_id' as oc \gset
reset role;
select privado.operacao_separar_denuncia(:'oc', 'Separação sintética da corrida', '$(u 1)', true) \g /dev/null
commit;
\echo :oc
SQL
}
marcar() { echo "select privado.operacao_marcar_menor('$1', 'nao_menor', 'Não é criança nem adolescente', '$(u "$2")');"; }

for rodada in "11 21 22 um dois" "12 23 24 dois um"; do
  read -r conta d1 d2 primeiro segundo <<<"$rodada"
  P="c0e1a431-0000-4000-8000-0000000001$conta"
  um=$(caso "$d1" "$conta" "$P") || exit 1
  psql -c "update public.profissional set apresentacao = 'Texto escrito depois' where id = '$P'" >/dev/null
  dois=$(caso "$d2" "$conta" "$P") || exit 1
  psql -c "update privado.denuncia_urgente_chave set ligada = false where unica" >/dev/null
  a=${!primeiro} b=${!segundo}
  ( psql >/dev/null <<SQL
begin;
$(marcar "$a" 1)
do \$\$
begin
  for i in 1..100 loop
    perform pg_stat_clear_snapshot();
    if exists (select 1 from pg_stat_activity x where pg_backend_pid() = any (pg_blocking_pids(x.pid))) then
      return;
    end if;
    perform pg_sleep(0.2);
  end loop;
  raise exception 'a segunda sessão não ficou esperando pela primeira';
end \$\$;
commit;
SQL
  ) &
  sessao=$!
  sleep 1
  psql -c "$(marcar "$b" 2)" >/dev/null; exigir $? 0 "ordem $primeiro, $segundo: a segunda marca entra"
  wait "$sessao"; exigir $? 0 "a primeira marca entra"
  exigir "$(psql -c "select count(*) from privado.guarda_menor where ocorrencia_id in ('$um', '$dois') and marca = 'nao_menor'")" 2 "as duas marcas ficam"
  exigir "$(psql -c "select count(*) from privado.conteudo_escondido where referencia = '$P' and devolvido_em is null")" 0 "nenhum texto fica esperando"
  exigir "$(psql -c "select apresentacao from public.profissional where id = '$P'")" 'Texto escrito depois' "vale o texto mais novo"
done
# A volta, com texto ainda guardado, recusa e diz quantos.
psql -c "insert into privado.conteudo_escondido (conteudo, referencia, original, devolvido_em, nao_voltou)
  values ('texto_perfil', '$(u 999)', '{}', now(), '{\"antes\": {\"ate\": \"2099-01-01T00:00:00Z\", \"texto\": {}}}')" >/dev/null || falha=1
recusa=$(docker exec -i "$DB" psql -U postgres -d postgres -X -q -1 -v ON_ERROR_STOP=1 < supabase/operacao/voltar-texto-do-perfil-se-decide.sql 2>&1)
exigir "$(grep -c 'há [0-9][0-9]* registro(s) com texto guardado por vencer' <<<"$recusa")" 1 "a volta recusa e diz quantos"
psql -c "delete from privado.conteudo_escondido where referencia = '$(u 999)'" >/dev/null
# A pessoa edita o perfil enquanto a lista é montada: as linhas e a versão saem do mesmo texto, também quando ele fica vazio.
# A conferência de relação, que roda no meio da montagem, espera aqui uma tranca que a outra sessão segura.
psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', ('c0e1a431-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, 'authenticated', 'authenticated',
       'p' || n || '@corrida431.invalid', now(), now(), false, false from unnest(array[13, 14, 25, 26]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select id, 'profissional', 'Conta Sintética', email, '+55619994310' || right(id::text, 2), '1990-01-01', '2026-11-13', now()
  from auth.users where id in ('$(u 13)', '$(u 14)', '$(u 25)', '$(u 26)');
insert into public.profissional (id, usuario_id, ponto_base, apresentacao)
values ('$(u 113)', '$(u 13)', 'POINT(-47.88 -15.78)', 'Texto A sintético'), ('$(u 114)', '$(u 14)', 'POINT(-47.88 -15.78)', null);
SQL
original=$(psql -c "select pg_get_functiondef('privado.exigir_equipe_sem_relacao(uuid,uuid)'::regprocedure)")
repor() { psql -c "$original" >/dev/null; }
trap 'repor; psql -c "update privado.denuncia_urgente_chave set ligada = '"'"'$chave'"'"' where unica" >/dev/null' EXIT
psql -c "$(awk '!f && /^begin$/ {print; print "  perform pg_advisory_xact_lock(431);"; f=1; next} {print}' <<<"$original")" >/dev/null
exigir "$(psql -c "select count(*) from pg_proc where prosrc like '%pg_advisory_xact_lock(431)%'")" 1 "a pausa no meio da montagem está posta"

# denunciar <denunciante> <profissional>: imprime a denúncia do texto, sem separar.
denunciar() {
  psql <<SQL
update privado.denuncia_urgente_chave set ligada = true where unica;
begin;
select set_config('request.jwt.claims', json_build_object('sub', '$(u "$1")', 'role', 'authenticated')::text, true) \g /dev/null
set local role authenticated;
select public.denunciar(alvo_tipo => 'profissional', alvo_id => '$(u "$2")', motivo => 'assedio', relato => 'Relato sintético da corrida',
  chave => gen_random_uuid(), conteudo => 'texto_perfil', parece_menor => 'nao') ->> 'ocorrencia_id';
commit;
SQL
}
esperar() {  # esperar <pid aberto aqui> <segundos>
  local i
  for ((i = 0; i < $2 * 10; i++)); do
    kill -0 "$1" 2>/dev/null || { wait "$1"; return; }
    sleep 0.1
  done
  kill "$1" 2>/dev/null
  for ((i = 0; i < 20; i++)); do
    kill -0 "$1" 2>/dev/null || break
    sleep 0.1
  done
  kill -0 "$1" 2>/dev/null && kill -KILL "$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 124
}
# montar <denúncia> <texto durante a montagem>: imprime o número de linhas, se o texto A aparece e se a versão é a do texto de antes.
montar() {
  local prof=$2 meio=$3 antes saida escritora leitora pronta= falhou=0 sonda=0
  local nome_e="c431-e-$$-$RANDOM" nome_l="c431-l-$$-$RANDOM"
  antes=$(psql -c "select privado.versao_do_texto_do_perfil('$1')") || return 1
  saida=$(mktemp) || return 1
  "${SESSAO[@]}" >/dev/null <<SQL &
set application_name = '$nome_e';
begin;
select pg_advisory_xact_lock(431);
do \$\$
declare
  v_linhas integer;
begin
  for i in 1..600 loop
    perform pg_stat_clear_snapshot();
    if exists (select 1 from pg_locks l join pg_stat_activity a on a.pid = l.pid
                where a.application_name = '$nome_l' and l.locktype = 'advisory' and l.objid = 431 and not l.granted
                  and pg_backend_pid() = any (pg_blocking_pids(l.pid))) then
      update public.profissional set apresentacao = $meio where id = '$(u "$prof")';
      get diagnostics v_linhas = row_count;
      if v_linhas <> 1 then
        raise exception 'E2';
      end if;
      return;
    end if;
    perform pg_sleep(0.05);
  end loop;
  raise exception 'E1';
end \$\$;
commit;
SQL
  escritora=$!
  for _ in $(seq 200); do
    "${SESSAO[@]}" -c "select count(*) from pg_locks l join pg_stat_activity a on a.pid = l.pid
                      where a.application_name = '$nome_e' and l.locktype = 'advisory' and l.objid = 431 and l.granted" >"$saida" &
    sonda=0
    esperar "$!" 10 || sonda=$?
    [ "$sonda" = 124 ] && break
    [ "$(cat "$saida")" = 1 ] && { pronta=1; break; }
    kill -0 "$escritora" 2>/dev/null || break
    sleep 0.05
  done
  if [ -z "$pronta" ]; then
    { [ "$sonda" = 124 ] || kill -0 "$escritora" 2>/dev/null; } && echo "  prazo: T1" >&2
    esperar "$escritora" 1
    rm -f "$saida"
    return 1
  fi
  "${SESSAO[@]}" -F'|' >"$saida" <<SQL &
set application_name = '$nome_l';
select count(*), count(*) filter (where linha like '%Texto A sintético%') from privado.operacao_ver_texto_do_perfil('$1', '$(u 1)');
select current_setting('frila.versao_lida', true) = '$antes';
SQL
  leitora=$!
  esperar "$leitora" 60 || { [ $? = 124 ] && echo "  prazo: T2" >&2; falhou=1; }
  esperar "$escritora" 60 || { [ $? = 124 ] && echo "  prazo: T3" >&2; falhou=1; }
  [ "$falhou" = 1 ] || tr '\n' '|' <"$saida"
  rm -f "$saida"
  return "$falhou"
}
oa=$(denunciar 25 113) || exit 1
exigir "$(montar "$oa" 113 null)" '1|1|t|' "o texto some no meio: a lista mostra o que foi lido, e a versão é a dele"
psql -c "update public.profissional set apresentacao = 'Texto A sintético' where id = '$(u 113)'" >/dev/null
exigir "$(montar "$oa" 113 "'Texto B sintético'")" '1|1|t|' "o texto muda no meio: a lista mostra o que foi lido"
ob=$(denunciar 26 114) || exit 1
exigir "$(montar "$ob" 114 "'Texto A sintético'")" '0|0|t|' "o texto aparece no meio: a lista vazia vale a versão do vazio"
repor

[ "$falha" = 0 ] && echo "corrida do texto do perfil: ok" || exit 1
