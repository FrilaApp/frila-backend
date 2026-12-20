#!/usr/bin/env bash
# Gera e ensaia o pacote de 20/12/2026 para o real: só as duas migrações da Política 1.8 (nome e foto do login social;
# entradas não terminadas), sem função Edge e sem configuração. Sempre no banco local; nunca conecta ao remoto.
#
# O que prova, nesta ordem:
#   1. o banco do real (só as migrações do ref, `origin/main` por padrão) e os arquivos do pacote, que têm de ser os que
#      saem das migrações (aplicar.sql, conferir.sql, voltar.sql, o-que-muda.diff);
#   2. aplicar.sql muda exatamente o previsto, deixa o mesmo banco que a CLI deixaria e recusa a segunda rodada;
#   3. com dados como os do real (137 entradas antigas, conta com nome e foto): o aplicar limpa o que existe, não apaga
#      conta nem sessão, não muda senha, e a primeira rodada da rotina apaga as 137 e mantém a recente;
#   4. no banco do pacote, o pgTAP da `main` mais os testes das duas mudanças passa e o lint não acha nada;
#   5. voltar.sql devolve o retrato de antes (os dados apagados não voltam), e o pacote aplica de novo.
# Saída 0: tudo certo. 1: alguma prova falhou. 2: não mediu.
#
# Uso:  ./scripts/ensaio-pacote-20261220.sh [--gerar] [ref-com-o-que-o-real-tem] [pasta-para-os-relatorios]
#   --gerar  reescreve os arquivos do pacote. Sem ele, só confere.
# A pasta temporária (cópia do real e relatórios) fica em $TMPDIR, que o macOS limpa sozinho.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

GERAR=0
if [ "${1:-}" = "--gerar" ]; then GERAR=1; shift; fi
REAL="${1:-origin/main}"
DB="supabase_db_frila-backend"
RAIZ="$PWD"
PACOTE="supabase/operacao/pacote-20261220"
ESTADO="supabase/operacao/prova-login-social/estado.sql"
MIGRACOES=(20261220110000_login_social_sem_nome_nem_foto 20261220110500_apagar_entradas_nao_terminadas)
FUNCOES=(
  'privado.ligacao_sem_nome_nem_foto(jsonb)'
  'privado.metadados_sem_nome_nem_foto(jsonb)'
  'privado.gatilho_ligacao_sem_nome_nem_foto()'
  'privado.gatilho_conta_sem_nome_nem_foto()'
  'privado.gatilho_auditoria_sem_nome()'
  'privado.apagar_entradas_nao_terminadas(integer)'
)
JOB='apagar_entradas_nao_terminadas'
GATILHO='frila_sem_nome_nem_foto'
TABELAS=(identities users audit_log_entries)

TMP=$(mktemp -d) || exit 2
# O pgTAP roda num contêiner, que só enxerga pasta do projeto: os testes do pacote vão para dentro dele. A limpeza usa o
# nome literal da pasta e apaga só os .sql que este script copiou.
limpar_testes() {
  rm -f supabase/.ensaio-pacote-1220/*.sql
  if [ -d supabase/.ensaio-pacote-1220 ]; then rmdir supabase/.ensaio-pacote-1220; fi
}
trap 'cd "$RAIZ" && limpar_testes' EXIT
SAIDA="${2:-$TMP/saida}"
mkdir -p "$SAIDA" || exit 2

nao_medi() { echo "✗ não medi: $1" >&2; exit 2; }
reprovou=0
ok() { echo "  ✓ $1"; }
falhou() { echo "  ✗ $1" >&2; reprovou=1; }

docker exec "$DB" true 2>/dev/null || nao_medi "o banco local ($DB) não está de pé"
git rev-parse --verify --quiet "$REAL^{commit}" >/dev/null || nao_medi "ref desconhecido: $REAL"

psql_local() { docker exec -i -e PGPASSWORD=postgres "$DB" psql -U postgres -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
sql() { psql_local -c "$1" || nao_medi "a consulta falhou: $1"; }
rodar() { local log="$1"; shift; "$@" > "$log" 2>&1 || { tail -30 "$log" >&2; nao_medi "falhou: $*"; }; }
aplicar_arquivo() { psql_local < "$1"; }

retrato() {  # retrato <destino>
  local consulta
  : > "$1.tmp"
  for consulta in desvio.sql ensaio-ordem-do-real.sql; do
    psql_local < "$RAIZ/scripts/$consulta" > "$1.parte" || nao_medi "a consulta $consulta falhou"
    [ "$(wc -l < "$1.parte")" -ge 2000 ] || nao_medi "$consulta devolveu linhas de menos"
    cat "$1.parte" >> "$1.tmp" || nao_medi "não escrevi em $1.tmp"
  done
  LC_ALL=C sort "$1.tmp" > "$1" || nao_medi "o sort de $1 falhou"
  [ "$(wc -l < "$1")" = "$(wc -l < "$1.tmp")" ] || nao_medi "o sort de $1 perdeu linhas"
}
historico() { sql "select coalesce(string_agg(version || ' ' || coalesce(name, ''), E'\n' order by version), '') from supabase_migrations.schema_migrations"; }
iguais() {  # iguais <a> <b> <o quê> <relatório>
  local rc=0
  diff "$1" "$2" > "$4" || rc=$?
  [ "$rc" -le 1 ] || nao_medi "o diff de $1 e $2 falhou"
  if [ "$rc" = 0 ]; then ok "$3"; else falhou "$3 (veja $4)"; head -40 "$4" >&2; fi
}
md5_de() { sql "select md5(prosrc) from pg_proc where oid = to_regprocedure('$1')"; }

# ── A cópia do real ───────────────────────────────────────────────────────────
mkdir -p "$TMP/real/supabase/migrations"
cp supabase/config.toml supabase/seed.sql "$TMP/real/supabase/" || nao_medi "sem config ou semente"
cp -R supabase/templates "$TMP/real/supabase/" || nao_medi "sem os modelos de e-mail"
no_real=$(git ls-tree -r --name-only "$REAL" supabase/migrations | grep '\.sql$') || nao_medi "o ref não tem migração"
for arq in $no_real; do
  git show "$REAL:$arq" > "$TMP/real/$arq" || nao_medi "não li $arq em $REAL"
  cmp -s "$arq" "$TMP/real/$arq" || nao_medi "$arq mudou em relação ao real: migração aplicada não se edita"
done
for m in "${MIGRACOES[@]}"; do
  [ -f "supabase/migrations/$m.sql" ] || nao_medi "falta a migração $m"
  [ ! -f "$TMP/real/supabase/migrations/$m.sql" ] || nao_medi "o real ($REAL) já tem $m: o pacote já foi publicado"
done
N_REAL=$(printf '%s\n' "$no_real" | wc -l | tr -d ' ')
TOPO_REAL=$(printf '%s\n' "$no_real" | sed 's#.*/##; s/_.*//' | sort | tail -1)
TOPO_PACOTE=20261220110500
versoes_sql=$(printf "'%s'," "${MIGRACOES[@]%%_*}"); versoes_sql=${versoes_sql%,}

reset_real() { rodar "$SAIDA/reset-real.log" supabase db reset --local --workdir "$TMP/real"; }

echo "▸ 1. Banco como o real está: $N_REAL migrações ($REAL), topo $TOPO_REAL"
reset_real
retrato "$SAIDA/real-hoje.txt"
historico > "$SAIDA/historico-real.txt"

# A referência é o que a CLI deixa com as duas. Numa segunda cópia, para a primeira continuar só com o real.
mkdir -p "$TMP/cli/supabase" || nao_medi "não criei a cópia de referência"
cp -R "$TMP/real/supabase/." "$TMP/cli/supabase/" || nao_medi "não copiei o real"
for m in "${MIGRACOES[@]}"; do cp "supabase/migrations/$m.sql" "$TMP/cli/supabase/migrations/" || nao_medi "não copiei $m"; done
rodar "$SAIDA/cli-pacote.log" supabase migration up --local --include-all --workdir "$TMP/cli"
retrato "$SAIDA/cli-pacote.txt"
depois_md5=(); for f in "${FUNCOES[@]}"; do depois_md5+=("$(md5_de "$f")") || exit 2; done

# ── Os arquivos do pacote ─────────────────────────────────────────────────────
cabeca_transacao() {
  cat <<SQL
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock($TOPO_PACOTE);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
SQL
}
exigir_historico() {  # exigir_historico <topo> <total> <quantas do pacote>
  cat <<SQL
  if (select max(version) from supabase_migrations.schema_migrations) <> '$1'
     or (select count(*) from supabase_migrations.schema_migrations) <> $2
     or (select count(*) from supabase_migrations.schema_migrations where version in ($versoes_sql)) <> $3 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo $1, $2 versões, $3 do pacote)';
  end if;
SQL
}
exigir_pacote_de_pe() {
  local i
  for i in "${!FUNCOES[@]}"; do
    cat <<SQL
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('${FUNCOES[$i]}')) is distinct from '${depois_md5[$i]}' then
    raise exception 'recusado: o corpo de ${FUNCOES[$i]} não é o esperado';
  end if;
SQL
  done
  cat <<SQL
  if (select count(*) from pg_trigger where tgname = '$GATILHO' and tgenabled = 'O') <> 3 then
    raise exception 'recusado: os três gatilhos não estão ligados';
  end if;
  if (select count(*) from cron.job where jobname = '$JOB' and active) <> 1 then
    raise exception 'recusado: o job da limpeza não está agendado';
  end if;
SQL
}

gerar_aplicar() {
  local i m f
  cat <<SQL
-- APLICAR o pacote de 20/12/2026 no real: uma transação só. Gerado por scripts/ensaio-pacote-20261220.sh --gerar;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa (sem escrever nada) se o banco não for o da \`main\`.
-- APAGA SEM VOLTA o nome e a foto já guardados nas ligações, nas contas e na auditoria do Auth.
\\set ON_ERROR_STOP on
SQL
  cabeca_transacao
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  for f in "${FUNCOES[@]}"; do
    cat <<SQL
  if to_regprocedure('$f') is not null then
    raise exception 'recusado: $f já existe';
  end if;
SQL
  done
  cat <<SQL
  if exists (select 1 from pg_trigger where tgname = '$GATILHO') then
    raise exception 'recusado: o gatilho $GATILHO já existe';
  end if;
end \$guarda\$;
SQL
  for m in "${MIGRACOES[@]}"; do
    printf '\n-- ═══ supabase/migrations/%s.sql (byte a byte) ═══\n' "$m"
    cat "supabase/migrations/$m.sql"
  done
  printf '\n-- ═══ histórico ═══\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n'
  for i in "${!MIGRACOES[@]}"; do
    m=${MIGRACOES[$i]}
    printf "  ('%s', '%s', array['aplicada pelo pacote de 20/12/2026'])%s\n" "${m%%_*}" "${m#*_}" \
      "$([ "$i" = $((${#MIGRACOES[@]} - 1)) ] && echo ';' || echo ',')"
  done
  printf '\n-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.\ndo $confere$ begin\n'
  exigir_historico "$TOPO_PACOTE" "$((N_REAL + ${#MIGRACOES[@]}))" "${#MIGRACOES[@]}"
  exigir_pacote_de_pe
  cat <<SQL
  if exists (select 1 from auth.identities where provider not in ('email', 'phone')
              and identity_data is distinct from privado.ligacao_sem_nome_nem_foto(identity_data))
     or exists (select 1 from auth.users
                 where raw_user_meta_data is distinct from privado.metadados_sem_nome_nem_foto(raw_user_meta_data))
     or exists (select 1 from auth.audit_log_entries where payload::jsonb ? 'actor_name') then
    raise exception 'recusado: sobrou nome ou foto depois da limpeza';
  end if;
end \$confere\$;
commit;
SQL
}

gerar_conferir() {
  local i
  cat <<SQL
-- CONFERIR antes e depois do pacote de 20/12/2026. Só leitura; contagens, nomes de chave e hashes: nenhum dado de pessoa.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
select 'historico' as o_que, max(version), count(*), count(*) filter (where version in ($versoes_sql)) as do_pacote
  from supabase_migrations.schema_migrations;
select 'funcao' as o_que, f.nome,
       case when p.oid is null then 'ausente' when md5(p.prosrc) = f.depois then 'depois' else 'DIFERENTE' end as estado
  from (values
SQL
  for i in "${!FUNCOES[@]}"; do
    printf "    ('%s', '%s')%s\n" "${FUNCOES[$i]}" "${depois_md5[$i]}" "$([ "$i" = $((${#FUNCOES[@]} - 1)) ] || echo ',')"
  done
  cat <<SQL
  ) f(nome, depois)
  left join pg_proc p on p.oid = to_regprocedure(f.nome)
 order by f.nome;
select 'intocados' as o_que, (select count(*) from auth.users) as contas, (select count(*) from auth.identities) as ligacoes,
       (select count(*) from auth.sessions) as sessoes;

-- ═══ $ESTADO ═══
SQL
  sed '/^\\set ON_ERROR_STOP/d' "$ESTADO"
}

gerar_voltar() {
  local t f
  cat <<SQL
-- VOLTAR o pacote de 20/12/2026: tira os três gatilhos, o job, as funções e as duas versões do histórico. Uma transação
-- só; só roda no estado que o aplicar.sql deixou. NÃO DEVOLVE o nome e a foto apagados nem as entradas que a rotina já
-- apagou. Com a volta, o Auth volta a guardar nome e foto a cada entrada: o texto da Política 1.8 deixa de valer.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
SQL
  cabeca_transacao
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_PACOTE" "$((N_REAL + ${#MIGRACOES[@]}))" "${#MIGRACOES[@]}"
  exigir_pacote_de_pe
  echo 'end $guarda$;'
  echo
  for t in "${TABELAS[@]}"; do echo "drop trigger $GATILHO on auth.$t;"; done
  echo "select cron.unschedule('$JOB');"
  for f in "${FUNCOES[@]}"; do echo "drop function $f;"; done
  cat <<SQL
delete from supabase_migrations.schema_migrations where version in ($versoes_sql);

do \$confere\$ begin
SQL
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  cat <<SQL
end \$confere\$;
commit;
SQL
}

mkdir -p "$TMP/pacote"
gerar_aplicar > "$TMP/pacote/aplicar.sql" || nao_medi "não gerei o aplicar.sql"
gerar_conferir > "$TMP/pacote/conferir.sql" || nao_medi "não gerei o conferir.sql"
gerar_voltar > "$TMP/pacote/voltar.sql" || nao_medi "não gerei o voltar.sql"
if [ "$GERAR" = 1 ]; then
  mkdir -p "$PACOTE" && cp "$TMP"/pacote/*.sql "$PACOTE/" || nao_medi "não escrevi em $PACOTE"
  ok "arquivos gerados em $PACOTE"
else
  for a in aplicar conferir voltar; do
    iguais "$PACOTE/$a.sql" "$TMP/pacote/$a.sql" "$a.sql é o que sai das migrações e do $REAL" "$SAIDA/$a-velho.diff"
  done
fi
APLICAR="$PACOTE/aplicar.sql"; CONFERIR="$PACOTE/conferir.sql"; VOLTAR="$PACOTE/voltar.sql"

echo "▸ 2. aplicar.sql sobre o banco do real"
reset_real
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-antes-vazio.txt" || nao_medi "o conferir.sql falhou antes"
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || { cat "$SAIDA/aplicar.log" >&2; nao_medi "o aplicar.sql falhou"; }
retrato "$SAIDA/com-pacote.txt"
iguais "$SAIDA/cli-pacote.txt" "$SAIDA/com-pacote.txt" "mesmo banco que a CLI deixa com as duas migrações" "$SAIDA/cli-x-pacote.diff"
diff "$SAIDA/real-hoje.txt" "$SAIDA/com-pacote.txt" | grep '^[<>]' > "$SAIDA/o-que-muda.diff"
if [ "$GERAR" = 1 ]; then cp "$SAIDA/o-que-muda.diff" "$PACOTE/o-que-muda.diff" || nao_medi "não escrevi o diff"; fi
iguais "$PACOTE/o-que-muda.diff" "$SAIDA/o-que-muda.diff" \
  "muda só o previsto: $(grep -c '^>' "$SAIDA/o-que-muda.diff") linhas entram, $(grep -c '^<' "$SAIDA/o-que-muda.diff") saem" "$SAIDA/mudanca-inesperada.diff"
if aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-de-novo.log" 2>&1; then falhou "a segunda rodada do aplicar.sql passou"
else grep -q 'recusado: o histórico' "$SAIDA/aplicar-de-novo.log" && ok "segunda rodada recusada pela guarda" || falhou "a segunda rodada falhou por outro motivo"; fi

echo "▸ 3. Com dados como os do real: limpeza do que existe e primeira rodada"
reset_real
psql_local > /dev/null <<'SQL' || nao_medi "não gravei os dados sintéticos"
insert into auth.users (instance_id, id, aud, role, email, encrypted_password, raw_app_meta_data, raw_user_meta_data,
                        created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', 'c2000000-0000-4000-8000-000000000001', 'authenticated', 'authenticated',
        'pacote1220@test.invalid', 'hash-sintetico', '{}',
        '{"iss":"https://accounts.google.com","sub":"x","name":"Nome Sintetico","picture":"https://x.invalid/f.jpg","preferencia":"fica"}',
        now() - interval '10 days', now() - interval '10 days', false, false);
insert into auth.identities (user_id, provider_id, identity_data, provider, created_at, updated_at)
values ('c2000000-0000-4000-8000-000000000001', 'g1220',
        '{"sub":"x","email":"pacote1220@test.invalid","full_name":"Nome Sintetico","avatar_url":"https://x.invalid/f.jpg"}',
        'google', now() - interval '10 days', now() - interval '10 days');
insert into auth.audit_log_entries (instance_id, id, payload, created_at, ip_address)
values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(),
        '{"action":"login","actor_name":"Nome Sintetico"}', now() - interval '10 days', '');
insert into auth.flow_state (id, provider_type, authentication_method, created_at, updated_at)
select gen_random_uuid(), 'google', 'oauth', now() - interval '52 days' + (n * interval '8 hours'), now()
  from generate_series(0, 136) n;
insert into auth.flow_state (id, provider_type, authentication_method, created_at, updated_at)
values ('c2000000-0000-4000-8000-000000000002', 'google', 'oauth', now(), now());
SQL
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-antes.txt" || nao_medi "o conferir.sql falhou antes"
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-com-dados.log" 2>&1 || { cat "$SAIDA/aplicar-com-dados.log" >&2; nao_medi "o aplicar.sql falhou com dados"; }
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-depois.txt" || nao_medi "o conferir.sql falhou depois"
for f in antes depois; do grep -E '^(intocados|ligacoes|contas|auditoria|entradas_nao)' "$SAIDA/conferir-$f.txt" | sed "s/^/    $f /"; done
[ "$(grep '^intocados' "$SAIDA/conferir-antes.txt")" = "$(grep '^intocados' "$SAIDA/conferir-depois.txt")" ] \
  && ok "nenhuma conta, ligação ou sessão apagada" || falhou "contas, ligações ou sessões mudaram ao aplicar"
[ "$(sql "select encrypted_password || ' ' || (raw_user_meta_data ->> 'preferencia') || ' ' || (updated_at < now() - interval '9 days')::text from auth.users where id = 'c2000000-0000-4000-8000-000000000001'")" = "hash-sintetico fica true" ] \
  && ok "senha, o resto dos metadados e updated_at iguais" || falhou "senha, metadados ou updated_at mudaram"
rodada=$(sql "select privado.apagar_entradas_nao_terminadas()")
[ "$rodada" = '{"entradas_apagadas": 137, "entradas_vencidas_restantes": 0}' ] && ok "primeira rodada: $rodada" || falhou "primeira rodada: $rodada"
[ "$(sql "select string_agg(id::text, ',') from auth.flow_state")" = "c2000000-0000-4000-8000-000000000002" ] \
  && ok "a entrada recente ficou" || falhou "a entrada recente não ficou sozinha"

echo "▸ 4. Sem o resto da develop: pgTAP da $REAL mais os testes das duas mudanças, e lint"
reset_real
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || nao_medi "o aplicar.sql falhou antes do pgTAP"
mkdir -p supabase/.ensaio-pacote-1220 || nao_medi "não criei a pasta de testes"
git archive "$REAL" supabase/tests | tar -x -C "$TMP" || nao_medi "não li os testes do $REAL"
find "$TMP/supabase/tests" -maxdepth 1 -name '*.sql' -exec cp {} supabase/.ensaio-pacote-1220/ \; || nao_medi "não copiei os testes"
cp supabase/tests/390_agendamentos_do_pg_cron.sql supabase/tests/938_login_social_sem_nome_nem_foto.sql \
  supabase/tests/939_apagar_entradas_nao_terminadas.sql supabase/.ensaio-pacote-1220/ || nao_medi "não copiei os testes do pacote"
git show "$REAL:supabase/cenarios.sql" > "$TMP/cenarios-real.sql" || nao_medi "o ref não tem cenarios.sql"
rodar "$SAIDA/cenarios.log" aplicar_arquivo "$TMP/cenarios-real.sql"
if supabase test db supabase/.ensaio-pacote-1220 > "$SAIDA/pgtap-pacote.log" 2>&1 && grep -q '^Result: PASS' "$SAIDA/pgtap-pacote.log"; then
  ok "pgTAP no banco do pacote: $(grep -E '^Files=' "$SAIDA/pgtap-pacote.log" | cut -d, -f1,2)"
else
  falhou "pgTAP no banco do pacote (veja pgtap-pacote.log)"; grep -E 'not ok|Failed|Result' "$SAIDA/pgtap-pacote.log" | head -30 >&2
fi
if ./scripts/lint-conhecido.sh > "$SAIDA/lint-pacote.log" 2>&1; then ok "lint do plpgsql sem achado no banco do pacote"
else falhou "lint no banco do pacote (veja lint-pacote.log)"; tail -20 "$SAIDA/lint-pacote.log" >&2; fi

echo "▸ 5. voltar.sql"
reset_real
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || nao_medi "o aplicar.sql falhou antes da volta"
aplicar_arquivo "$VOLTAR" > "$SAIDA/voltar.log" 2>&1 || { cat "$SAIDA/voltar.log" >&2; nao_medi "o voltar.sql falhou"; }
retrato "$SAIDA/depois-da-volta.txt"
iguais "$SAIDA/real-hoje.txt" "$SAIDA/depois-da-volta.txt" "a volta devolve o retrato de antes" "$SAIDA/volta.diff"
historico > "$SAIDA/historico-volta.txt"
iguais "$SAIDA/historico-real.txt" "$SAIDA/historico-volta.txt" "a volta devolve o histórico de antes" "$SAIDA/volta-historico.diff"
if aplicar_arquivo "$VOLTAR" > "$SAIDA/voltar-de-novo.log" 2>&1; then falhou "a segunda volta passou"; else ok "segunda volta recusada pela guarda"; fi
aplicar_arquivo "$APLICAR" > "$SAIDA/reaplicar.log" 2>&1 || nao_medi "não reapliquei depois da volta"
retrato "$SAIDA/reaplicado.txt"
iguais "$SAIDA/com-pacote.txt" "$SAIDA/reaplicado.txt" "o pacote aplica de novo depois da volta" "$SAIDA/reaplicar.diff"

rodar "$SAIDA/reset-final.log" supabase db reset --local
echo "  relatórios em $SAIDA"
if [ "$reprovou" = 0 ]; then echo "✓ pacote ensaiado"; else echo "✗ o ensaio reprovou" >&2; fi
exit "$reprovou"
