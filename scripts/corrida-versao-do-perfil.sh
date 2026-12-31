#!/usr/bin/env bash
# Versão dos serviços e das regiões (20261225438000) com duas sessões: as duas leem, as duas gravam, a segunda espera a primeira.
# Grava dado sintético no banco LOCAL; rode num banco recriado.
set -uo pipefail
DB=${DB_CONTAINER:-supabase_db_frila-backend}
SESSAO=(docker exec -i -e PGOPTIONS='-c lock_timeout=10s -c statement_timeout=45s' "$DB" psql -U postgres -d postgres -X -q -t -A -v ON_ERROR_STOP=1)
psql() { "${SESSAO[@]}" "$@"; }
falha=0
exigir() {  # exigir <obtido> <esperado> <o quê>
  if [ "$1" = "$2" ]; then printf '  ✓ %s\n' "$3"; else printf '  ✗ %s: esperado %s, veio %s\n' "$3" "$2" "$1" >&2; falha=1; fi
}
u() { printf 'c0e1a438-0000-4000-8000-%012d' "$1"; }
como() { printf "select set_config('request.jwt.claims', json_build_object('sub', '%s', 'role', 'authenticated')::text, false) \\\\g /dev/null\nset role authenticated;\n" "$(u 1)"; }

psql >/dev/null <<SQL || exit 1
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', '$(u 1)', 'authenticated', 'authenticated', 'p1@corrida438.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values ('$(u 1)', 'profissional', 'Conta Sintética', 'p1@corrida438.invalid', '+5561999438001', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values ('$(u 101)', '$(u 1)', 'POINT(-47.88 -15.78)');
insert into public.profissional_funcao (profissional_id, funcao_id) select '$(u 101)', id from public.funcao where nome = 'garçom';
SQL
ligado=$(psql -c "select ligado from privado.recurso where chave = 'perfil_rico'")
trap 'psql -c "update privado.recurso set ligado = '"'"'$ligado'"'"' where chave = '"'"'perfil_rico'"'"'" >/dev/null' EXIT
psql -c "update privado.recurso set ligado = true where chave = 'perfil_rico'" >/dev/null || exit 1
funcao=$(psql -c "select id from public.funcao where nome = 'garçom'")
lista() { printf '[{"funcao_id":"%s","unidade":"diaria","valor_centavos":%s,"horas_incluidas":8}]' "$funcao" "$1"; }
versao() { psql <<SQL
$(como)
select public.meu_perfil_detalhado() ->> '$1';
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

# corre <chamada da primeira> <chamada da segunda>: a primeira só confirma quando a segunda está esperando por ela.
# Imprime o que a segunda respondeu: ok, ou o código e o detalhe.
corre() {
  local nome_a="c438-a-$$-$RANDOM" nome_b="c438-b-$$-$RANDOM" saida primeira segunda pronta=
  saida=$(mktemp) || return 1
  "${SESSAO[@]}" >/dev/null <<SQL &
set application_name = '$nome_a';
begin;
$(como)
select $1;
reset role;
do \$\$
begin
  for i in 1..600 loop
    perform pg_stat_clear_snapshot();
    if exists (select 1 from pg_stat_activity a where a.application_name = '$nome_b' and pg_backend_pid() = any (pg_blocking_pids(a.pid))) then
      return;
    end if;
    perform pg_sleep(0.05);
  end loop;
  raise exception 'E1';
end \$\$;
commit;
SQL
  primeira=$!
  for _ in $(seq 200); do
    "${SESSAO[@]}" -c "select count(*) from pg_stat_activity where application_name = '$nome_a' and query like 'do %'" >"$saida" &
    esperar "$!" 10 || break
    [ "$(cat "$saida")" = 1 ] && { pronta=1; break; }
    kill -0 "$primeira" 2>/dev/null || break
    sleep 0.05
  done
  if [ -z "$pronta" ]; then
    esperar "$primeira" 1
    rm -f "$saida"
    return 1
  fi
  "${SESSAO[@]}" >"$saida" 2>&1 <<SQL &
set application_name = '$nome_b';
$(como)
select $2 \\g /dev/null
SQL
  segunda=$!
  esperar "$segunda" 60
  local r=$?
  esperar "$primeira" 60 || { rm -f "$saida"; return 1; }
  if [ "$r" = 0 ]; then
    echo ok
  else
    sed -n 's/.*"code" : "\([a-z_]*\)".*"details" : "\([a-z_]*\)".*/\1 \2/p' "$saida" | head -1
  fi
  rm -f "$saida"
}

v=$(versao versao_dos_servicos)
exigir "$(corre "public.definir_servicos('$(lista 21000)', '$v')" "public.definir_servicos('$(lista 22000)', '$v')")" 'perfil_mudou servicos' "serviços: a segunda é recusada"
exigir "$(psql -c "select valor_centavos from public.profissional_servico where profissional_id = '$(u 101)'")" 21000 "serviços: fica a primeira"
r=$(psql -c "select string_agg(id::text, ',' order by id) from (select id from public.regiao_administrativa where ativo order by id limit 2) x")
v=$(versao versao_das_regioes)
exigir "$(corre "public.definir_regioes_atendidas(array[${r%,*}], false, '$v')" "public.definir_regioes_atendidas(array[${r#*,}], false, '$v')")" 'perfil_mudou regioes' "regiões: a segunda é recusada"
exigir "$(psql -c "select string_agg(regiao_id::text, ',') from public.profissional_regiao where profissional_id = '$(u 101)'")" "${r%,*}" "regiões: fica a primeira"

[ "$falha" = 0 ] && echo "corrida da versão do perfil: ok" || exit 1
