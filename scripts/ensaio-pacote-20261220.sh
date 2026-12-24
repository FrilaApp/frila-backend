#!/usr/bin/env bash
# Gera e ensaia o pacote de 20/12/2026 para o real: só as três migrações da Política 1.8 (nome e foto do login social;
# entradas não terminadas; aviso à equipe), sem função Edge e sem configuração. Sempre no banco local; nunca conecta ao
# remoto.
#
# O que prova, nesta ordem:
#   1. o banco do real (só as migrações do ref, `origin/main` por padrão) e os arquivos do pacote, que têm de ser os que
#      saem das migrações (aplicar.sql, conferir.sql, voltar.sql, voltar-sem-drop.sql, o-que-muda.diff);
#   2. aplicar.sql muda exatamente o previsto, deixa o mesmo banco que a CLI deixaria e recusa a segunda rodada;
#   3. com dados como os do real (137 entradas antigas, conta com nome e foto) e json de auditoria que não vira jsonb:
#      o aplicar limpa o que existe, não apaga conta nem sessão, não muda senha, e a primeira rodada da rotina apaga as
#      137 e mantém a recente;
#   4. no banco do pacote, o pgTAP da `main` mais os testes das três mudanças passa e o lint não acha nada;
#   5. voltar.sql devolve o retrato de antes (os dados apagados não voltam), e o pacote aplica de novo;
#   6. quem entra durante o pacote espera e entra; com o Auth ocupado, o pacote desiste sem gravar; com o `drop trigger`
#      negado pela plataforma, o voltar-sem-drop.sql devolve a gravação de antes.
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
MIGRACOES=(20261220110000_login_social_sem_nome_nem_foto 20261220110500_apagar_entradas_nao_terminadas
  20261220120000_alerta_protecao_nome_e_foto)
FUNCOES=(
  'privado.ligacao_sem_nome_nem_foto(jsonb)'
  'privado.metadados_sem_nome_nem_foto(jsonb)'
  'privado.gatilho_ligacao_sem_nome_nem_foto()'
  'privado.gatilho_conta_sem_nome_nem_foto()'
  'privado.gatilho_auditoria_sem_nome()'
  'privado.apagar_entradas_nao_terminadas(integer)'
)
GATILHOS_FN=(gatilho_ligacao_sem_nome_nem_foto gatilho_conta_sem_nome_nem_foto gatilho_auditoria_sem_nome)
SAUDE='privado.verificar_saude()'  # já existe no real: o pacote a troca e a volta a devolve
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
mexi_no_drop=0
entradas_pid=""
limpar_tudo() {
  cd "$RAIZ" || return
  : > "$TMP/parar"
  [ -z "$entradas_pid" ] || wait "$entradas_pid" 2>/dev/null
  [ "$mexi_no_drop" = 0 ] || devolver_drop_trigger
  limpar_testes
}
trap limpar_tudo EXIT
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
TOPO_PACOTE=20261220120000
versoes_sql=$(printf "'%s'," "${MIGRACOES[@]%%_*}"); versoes_sql=${versoes_sql%,}
# A definição de verificar_saude que o real tem é a do último arquivo do ref que a cria.
ARQ_SAUDE=""
for arq in $no_real; do
  if grep -qi '^create or replace function privado\.verificar_saude()' "$TMP/real/$arq"; then ARQ_SAUDE=$arq; fi
done
[ -n "$ARQ_SAUDE" ] || nao_medi "não achei a verificar_saude no $REAL"
[ "$(grep -ci '^create .*function' "$TMP/real/$ARQ_SAUDE")" = 1 ] || nao_medi "$ARQ_SAUDE cria outras funções: a volta não pode aplicá-lo inteiro"

reset_real() { rodar "$SAIDA/reset-real.log" supabase db reset --local --workdir "$TMP/real"; }

echo "▸ 1. Banco como o real está: $N_REAL migrações ($REAL), topo $TOPO_REAL"
reset_real
retrato "$SAIDA/real-hoje.txt"
saude_antes=$(md5_de "$SAUDE") || exit 2
historico > "$SAIDA/historico-real.txt"

# A referência é o que a CLI deixa com as duas. Numa segunda cópia, para a primeira continuar só com o real.
mkdir -p "$TMP/cli/supabase" || nao_medi "não criei a cópia de referência"
cp -R "$TMP/real/supabase/." "$TMP/cli/supabase/" || nao_medi "não copiei o real"
for m in "${MIGRACOES[@]}"; do cp "supabase/migrations/$m.sql" "$TMP/cli/supabase/migrations/" || nao_medi "não copiei $m"; done
rodar "$SAIDA/cli-pacote.log" supabase migration up --local --include-all --workdir "$TMP/cli"
retrato "$SAIDA/cli-pacote.txt"
depois_md5=(); for f in "${FUNCOES[@]}"; do depois_md5+=("$(md5_de "$f")") || exit 2; done
saude_depois=$(md5_de "$SAUDE") || exit 2
[ "$saude_antes" != "$saude_depois" ] || nao_medi "a verificar_saude não mudou"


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
travar_o_auth() {  # travar_o_auth <modo>
  cat <<SQL
-- As três tabelas do Auth de uma vez, sem nunca esperar segurando parte delas: se uma estiver ocupada, solta todas e
-- tenta de novo, por até 5 s. Assim o pacote não entra em impasse com uma entrada em curso.
do \$trava\$
begin
  for tentativa in 1..50 loop
    begin
      lock table auth.users, auth.identities, auth.audit_log_entries in $1 mode nowait;
      return;
    exception when lock_not_available then
      perform pg_sleep(0.1);
    end;
  end loop;
  raise exception 'recusado: o Auth não liberou as tabelas em 5 segundos; nada foi gravado, rode de novo';
end \$trava\$;
SQL
}
# A limpeza converte o payload da auditoria (json) para jsonb, que não aceita tudo o que o json aceita. Uma linha
# assim derrubaria o pacote inteiro; ela é reescrita antes.
consertar_json_ilegivel() {
  cat <<'SQL'
-- ═══ json de auditoria que não vira jsonb (\u0000, meio par de surrogate, número fora de escala) ═══
do $ilegiveis$
declare
  r record;
  v jsonb;
  consertadas integer := 0;
  trocadas    integer := 0;
begin
  for r in select a.ctid as onde, a.payload::text as texto from auth.audit_log_entries a where a.payload is not null loop
    begin
      v := r.texto::jsonb;
      -- Uma string solta "actor_name" passa na conversão, mas não dá para tirar chave dela.
      if not (jsonb_typeof(v) = 'string' and v ? 'actor_name') then continue; end if;
      v := null;
    exception when others then
      begin
        v := regexp_replace(r.texto, '\\u(0000|[dD][89a-fA-F][0-9a-fA-F]{2})', '\\ufffd', 'g')::jsonb;
        if jsonb_typeof(v) = 'string' and v ? 'actor_name' then v := null; end if;
      exception when others then
        v := null;
      end;
    end;
    if v is null then trocadas := trocadas + 1; else consertadas := consertadas + 1; end if;
    update auth.audit_log_entries set payload = coalesce(v, '{"frila_ilegivel": true}'::jsonb)::json where ctid = r.onde;
  end loop;
  raise notice 'auditoria ilegível: % linha(s) consertada(s), % trocada(s) por uma marca', consertadas, trocadas;
end $ilegiveis$;
SQL
}
exigir_saude() {  # exigir_saude <md5>
  cat <<SQL
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('$SAUDE')) is distinct from '$1' then
    raise exception 'recusado: o corpo de $SAUDE não é o esperado';
  end if;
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
  travar_o_auth 'exclusive'
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  exigir_saude "$saude_antes"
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
  consertar_json_ilegivel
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
  exigir_saude "$saude_depois"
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
select 'saude' as o_que, case md5(prosrc) when '$saude_antes' then 'antes' when '$saude_depois' then 'depois' else 'DIFERENTE' end as estado
  from pg_proc where oid = to_regprocedure('$SAUDE');
-- Para escolher a hora: quantas sessões foram criadas ou renovadas nos últimos 15 minutos.
select 'movimento_15min' as o_que, count(*) from auth.sessions where coalesce(updated_at, created_at) > now() - interval '15 minutes';
select 'intocados' as o_que, (select count(*) from auth.users) as contas, (select count(*) from auth.identities) as ligacoes,
       (select count(*) from auth.sessions) as sessoes;

-- ═══ $ESTADO ═══
SQL
  sed '/^\\set ON_ERROR_STOP/d' "$ESTADO"
}

gerar_voltar() {
  local t f
  cat <<SQL
-- VOLTAR o pacote de 20/12/2026: tira os três gatilhos, o job e as funções, devolve a verificar_saude e tira as três
-- versões do histórico. Uma transação só; só roda no estado que o aplicar.sql deixou. NÃO DEVOLVE o nome e a foto apagados nem as entradas que a rotina já
-- apagou. Com a volta, o Auth volta a guardar nome e foto a cada entrada: o texto da Política 1.8 deixa de valer.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
SQL
  cabeca_transacao
  travar_o_auth 'access exclusive'
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_PACOTE" "$((N_REAL + ${#MIGRACOES[@]}))" "${#MIGRACOES[@]}"
  exigir_pacote_de_pe
  exigir_saude "$saude_depois"
  echo 'end $guarda$;'
  echo
  for t in "${TABELAS[@]}"; do echo "drop trigger $GATILHO on auth.$t;"; done
  echo "select cron.unschedule('$JOB');"
  for f in "${FUNCOES[@]}"; do echo "drop function $f;"; done
  printf '\n-- ═══ %s:%s (byte a byte) ═══\n' "$REAL" "$ARQ_SAUDE"
  cat "$TMP/real/$ARQ_SAUDE"
  printf '\n'
  cat <<SQL
delete from supabase_migrations.schema_migrations where version in ($versoes_sql);

do \$confere\$ begin
SQL
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  exigir_saude "$saude_antes"
  cat <<SQL
end \$confere\$;
commit;
SQL
}

gerar_voltar_sem_drop() {
  local i f lista
  cat <<SQL
-- VOLTAR SEM DROP TRIGGER: para quando o voltar.sql falha porque a plataforma nega a remoção do gatilho (ou não dá a
-- trava na tabela). As três funções de gatilho passam a só devolver a linha: o Auth grava como gravava antes. Não mexe
-- em tabela do Auth, não trava ninguém, não apaga nada e deixa o histórico como está. A rotina diária e o aviso à
-- equipe continuam: com a limpeza desligada, a verificar_saude vai avisar "nome_foto_guardado" até a correção, que
-- entra como migração nova.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock($TOPO_PACOTE);
do \$guarda\$ begin
SQL
  for i in "${!FUNCOES[@]}"; do
    case "${FUNCOES[$i]}" in
      *gatilho_*) cat <<SQL
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('${FUNCOES[$i]}')) is distinct from '${depois_md5[$i]}' then
    raise exception 'recusado: o corpo de ${FUNCOES[$i]} não é o esperado';
  end if;
SQL
    esac
  done
  printf 'end $guarda$;\n\n'
  for f in "${GATILHOS_FN[@]}"; do
    cat <<SQL
create or replace function privado.$f() returns trigger
language plpgsql security definer set search_path = '' as \$\$
begin
  return new;
end \$\$;
SQL
  done
  lista=$(printf "'%s'," "${GATILHOS_FN[@]}")
  cat <<SQL

do \$confere\$ begin
  if (select count(*) from pg_proc where pronamespace = 'privado'::regnamespace and proname in (${lista%,})
        and btrim(prosrc, E' \\n') = E'begin\\n  return new;\\nend') <> 3 then
    raise exception 'recusado: as três funções não ficaram só devolvendo a linha';
  end if;
end \$confere\$;
commit;
SQL
}

mkdir -p "$TMP/pacote"
gerar_aplicar > "$TMP/pacote/aplicar.sql" || nao_medi "não gerei o aplicar.sql"
gerar_conferir > "$TMP/pacote/conferir.sql" || nao_medi "não gerei o conferir.sql"
gerar_voltar > "$TMP/pacote/voltar.sql" || nao_medi "não gerei o voltar.sql"
gerar_voltar_sem_drop > "$TMP/pacote/voltar-sem-drop.sql" || nao_medi "não gerei o voltar-sem-drop.sql"
if [ "$GERAR" = 1 ]; then
  mkdir -p "$PACOTE" && cp "$TMP"/pacote/*.sql "$PACOTE/" || nao_medi "não escrevi em $PACOTE"
  ok "arquivos gerados em $PACOTE"
else
  for a in aplicar conferir voltar voltar-sem-drop; do
    iguais "$PACOTE/$a.sql" "$TMP/pacote/$a.sql" "$a.sql é o que sai das migrações e do $REAL" "$SAIDA/$a-velho.diff"
  done
fi
APLICAR="$PACOTE/aplicar.sql"; CONFERIR="$PACOTE/conferir.sql"; VOLTAR="$PACOTE/voltar.sql"
SEM_DROP="$PACOTE/voltar-sem-drop.sql"

echo "▸ 2. aplicar.sql sobre o banco do real"
reset_real
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-antes-vazio.txt" || nao_medi "o conferir.sql falhou antes"
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || { cat "$SAIDA/aplicar.log" >&2; nao_medi "o aplicar.sql falhou"; }
retrato "$SAIDA/com-pacote.txt"
iguais "$SAIDA/cli-pacote.txt" "$SAIDA/com-pacote.txt" "mesmo banco que a CLI deixa com as três migrações" "$SAIDA/cli-x-pacote.diff"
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
-- Json que a coluna aceita e o jsonb não: \u0000, meio par de surrogate, número fora de escala; e a string solta.
insert into auth.audit_log_entries (instance_id, id, payload, created_at, ip_address)
select '00000000-0000-0000-0000-000000000000', gen_random_uuid(), j::json, now() - interval '10 days', ''
  from unnest(array[
    '{"actor_name":"Nome\u0000Sintetico","marca":"nulo"}',
    '{"actor_name":"Nome \ud800","marca":"surrogate"}',
    '{"actor_name":"Nome Sintetico","n":1e1000000}',
    '"actor_name"',
    '["actor_name","fica"]']) j;
SQL
contar_audit() { sql "select count(*) || ' ' || count(*) filter (where payload::text like '%\"actor_name\"%') from auth.audit_log_entries"; }
audit_antes=$(contar_audit)

# O teste do contrário: sem o conserto, o mesmo pacote aborta e não grava nada.
sed '/^do \$ilegiveis\$/,/^end \$ilegiveis\$;/d' "$APLICAR" > "$TMP/sem-conserto.sql"
grep -q 'ilegiveis' <(grep '^do ' "$TMP/sem-conserto.sql") && nao_medi "não tirei o conserto da cópia"
if aplicar_arquivo "$TMP/sem-conserto.sql" > "$SAIDA/sem-conserto.log" 2>&1; then falhou "sem o conserto o pacote passou com json ilegível"
elif grep -qE 'unsupported Unicode|invalid input syntax for type json|out of range|cannot delete from scalar' "$SAIDA/sem-conserto.log" \
  && [ "$(sql "select count(*) from pg_trigger where tgname = '$GATILHO'")" = 0 ] && [ "$(contar_audit)" = "$audit_antes" ]; then
  ok "sem o conserto o pacote aborta nesses json e não grava nada"
else falhou "sem o conserto falhou por outro motivo ou gravou algo (veja sem-conserto.log)"; fi
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-antes.txt" || nao_medi "o conferir.sql falhou antes"
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-com-dados.log" 2>&1 || { cat "$SAIDA/aplicar-com-dados.log" >&2; nao_medi "o aplicar.sql falhou com dados"; }
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-depois.txt" || nao_medi "o conferir.sql falhou depois"
[ "$(contar_audit)" = "${audit_antes% *} 0" ] && ok "auditoria: mesmas linhas, nenhuma com actor_name (antes: $audit_antes)" \
  || falhou "auditoria depois: $(contar_audit), antes $audit_antes"
grep -o 'auditoria ilegível: .*' "$SAIDA/aplicar-com-dados.log" | sed 's/^/    /'
for f in antes depois; do grep -E '^(intocados|ligacoes|contas|auditoria|entradas_nao)' "$SAIDA/conferir-$f.txt" | sed "s/^/    $f /"; done
[ "$(grep '^intocados' "$SAIDA/conferir-antes.txt")" = "$(grep '^intocados' "$SAIDA/conferir-depois.txt")" ] \
  && ok "nenhuma conta, ligação ou sessão apagada" || falhou "contas, ligações ou sessões mudaram ao aplicar"
[ "$(sql "select encrypted_password || ' ' || (raw_user_meta_data ->> 'preferencia') || ' ' || (updated_at < now() - interval '9 days')::text from auth.users where id = 'c2000000-0000-4000-8000-000000000001'")" = "hash-sintetico fica true" ] \
  && ok "senha, o resto dos metadados e updated_at iguais" || falhou "senha, metadados ou updated_at mudaram"
rodada=$(sql "select privado.apagar_entradas_nao_terminadas()")
[ "$rodada" = '{"entradas_apagadas": 137, "entradas_vencidas_restantes": 0}' ] && ok "primeira rodada: $rodada" || falhou "primeira rodada: $rodada"
[ "$(sql "select string_agg(id::text, ',') from auth.flow_state")" = "c2000000-0000-4000-8000-000000000002" ] \
  && ok "a entrada recente ficou" || falhou "a entrada recente não ficou sozinha"

echo "▸ 4. Sem o resto da develop: pgTAP da $REAL mais os testes das três mudanças, e lint"
reset_real
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || nao_medi "o aplicar.sql falhou antes do pgTAP"
mkdir -p supabase/.ensaio-pacote-1220 || nao_medi "não criei a pasta de testes"
git archive "$REAL" supabase/tests | tar -x -C "$TMP" || nao_medi "não li os testes do $REAL"
find "$TMP/supabase/tests" -maxdepth 1 -name '*.sql' -exec cp {} supabase/.ensaio-pacote-1220/ \; || nao_medi "não copiei os testes"
cp supabase/tests/390_agendamentos_do_pg_cron.sql supabase/tests/938_login_social_sem_nome_nem_foto.sql \
  supabase/tests/939_apagar_entradas_nao_terminadas.sql supabase/tests/940_alerta_protecao_nome_e_foto.sql \
  supabase/.ensaio-pacote-1220/ || nao_medi "não copiei os testes do pacote"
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

echo "▸ 6. Quem entra na hora do pacote, Auth ocupado e drop trigger negado"
# O Auth de verdade, pela API local. As chaves ficam só em variável.
eval "$(supabase status -o env 2>/dev/null | grep -E '^(API_URL|SERVICE_ROLE_KEY|ANON_KEY)=')"
[ -n "${API_URL:-}" ] && [ -n "${SERVICE_ROLE_KEY:-}" ] || nao_medi "não li a URL e a chave do Auth local"
criar_conta_auth() {  # criar_conta_auth <email> → código HTTP
  printf 'header = "apikey: %s"\nheader = "Authorization: Bearer %s"\n' "$SERVICE_ROLE_KEY" "$SERVICE_ROLE_KEY" \
    | curl -s -m 30 -o /dev/null -w '%{http_code}' -K - -X POST "$API_URL/auth/v1/admin/users" \
        -H 'Content-Type: application/json' \
        -d "{\"email\":\"$1\",\"password\":\"senha-local-de-ensaio-1220\",\"email_confirm\":true,\"user_metadata\":{\"full_name\":\"Nome Sintetico\"}}"
}
com_nome() { sql "select count(*) from auth.users where raw_user_meta_data ? 'full_name'"; }
esperar_auth() {
  local n
  for n in $(seq 1 60); do curl -s -m 2 -o /dev/null -f -H "apikey: $ANON_KEY" "$API_URL/auth/v1/health" && return 0; sleep 1; done
  nao_medi "o Auth local não voltou depois do reset"
}

reset_real; esperar_auth
rm -f "$TMP/parar"; : > "$TMP/entradas.txt"
( n=0; while [ ! -e "$TMP/parar" ] && [ "$n" -lt 400 ]; do n=$((n + 1)); echo "$(criar_conta_auth "ensaio1220-$n@test.invalid")" >> "$TMP/entradas.txt"; done ) &
entradas_pid=$!
while [ "$(wc -l < "$TMP/entradas.txt")" -lt 5 ]; do sleep 0.2; done
antes_do_pacote=$(wc -l < "$TMP/entradas.txt" | tr -d ' ')
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-em-uso.log" 2>&1; rc=$?
depois_do_pacote=$(wc -l < "$TMP/entradas.txt" | tr -d ' ')
sleep 1
: > "$TMP/parar"; wait "$entradas_pid"; entradas_pid=""
total=$(wc -l < "$TMP/entradas.txt" | tr -d ' '); ruins=$(grep -vc '^200$' "$TMP/entradas.txt")
[ "$rc" = 0 ] && ok "pacote aplicado com o Auth criando contas sem parar ($antes_do_pacote antes, $depois_do_pacote ao terminar)" \
  || { falhou "o pacote falhou com o Auth em uso"; tail -5 "$SAIDA/aplicar-em-uso.log" >&2; }
[ "$ruins" = 0 ] && [ "$total" -gt "$depois_do_pacote" ] && ok "todas as $total contas criadas com 200, antes, durante e depois" \
  || falhou "$ruins de $total criações falharam"
[ "$(com_nome)" = 0 ] && ok "nenhuma ficou com o nome" || falhou "$(com_nome) contas ficaram com o nome"

# Quem grava enquanto o pacote segura as tabelas espera; quem só lê, não. A cópia segura 3 s antes do commit.
reset_real
sed 's/^commit;$/select pg_sleep(3);\
commit;/' "$APLICAR" > "$TMP/aplicar-lento.sql"
aplicar_arquivo "$TMP/aplicar-lento.sql" > "$SAIDA/aplicar-lento.log" 2>&1 &
lento=$!
for n in $(seq 1 100); do
  [ "$(sql "select count(*) from pg_stat_activity where wait_event = 'PgSleep' and query like 'select pg_sleep(3)%'")" != 0 ] && break
  sleep 0.1
done
# Pela entrada padrão: cada comando na própria transação, como o Auth faz.
gravacao=$(psql_local <<'SQL' | tail -1
set statement_timeout = '20s';
create temp table t0 as select clock_timestamp() as em;
create temp table lida as select count(*) from auth.users;
create temp table t1 as select clock_timestamp() as em;
insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', 'c2000000-0000-4000-8000-000000000003', 'authenticated', 'authenticated',
        'durante1220@test.invalid', '{"full_name":"Nome Sintetico"}', now(), now(), false, false);
select (extract(epoch from t1.em - t0.em) < 0.5)::text || ' ' || (extract(epoch from clock_timestamp() - t1.em) > 1)::text
       || ' ' || (select (not raw_user_meta_data ? 'full_name')::text from auth.users where id = 'c2000000-0000-4000-8000-000000000003')
  from t0, t1;
SQL
)
wait "$lento" || falhou "o pacote lento falhou"
[ "$gravacao" = "true true true" ] && ok "durante o pacote: a leitura segue, a gravação espera o commit e já sai sem o nome" \
  || falhou "leitura livre, gravação esperou, sem nome = $gravacao"

# Auth ocupado: com uma entrada de 1,5 s em curso o pacote espera; com uma de 9 s, desiste sem gravar.
ocupar() {  # ocupar <segundos>
  psql_local -c "begin; lock table auth.users in row exclusive mode; select pg_sleep($1); commit" >/dev/null &
  ocupante=$!
  for n in $(seq 1 100); do
    [ "$(sql "select count(*) from pg_stat_activity where wait_event = 'PgSleep' and query like 'begin; lock table auth.users%'")" != 0 ] && return 0
    sleep 0.1
  done
  nao_medi "a transação que ocupa o Auth não apareceu"
}
reset_real; ocupar 1.5
if aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-ocupado-curto.log" 2>&1; then ok "entrada de 1,5 s em curso: o pacote esperou e aplicou"
else falhou "o pacote não esperou uma entrada curta"; fi
wait "$ocupante"
reset_real; ocupar 9
if aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-ocupado.log" 2>&1; then falhou "o pacote passou com o Auth ocupado"
else grep -q 'recusado: o Auth não liberou' "$SAIDA/aplicar-ocupado.log" && ok "Auth ocupado por 9 s: o pacote desistiu" \
  || falhou "falhou por outro motivo (veja aplicar-ocupado.log)"; fi
wait "$ocupante"
retrato "$SAIDA/depois-de-desistir.txt"
iguais "$SAIDA/real-hoje.txt" "$SAIDA/depois-de-desistir.txt" "quem desistiu não gravou nada" "$SAIDA/desistir.diff"

# A plataforma nega o drop trigger: tira-se a liberação do supautils, só neste ensaio.
reset_real
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || nao_medi "o aplicar.sql falhou antes da volta sem drop"
retrato "$SAIDA/antes-do-sem-drop.txt"
devolver_drop_trigger() {
  docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -X -q \
    -c 'alter system reset supautils.drop_trigger_grants' -c 'select pg_reload_conf()' >/dev/null && mexi_no_drop=0
}
liberacao=$(sql "show supautils.drop_trigger_grants")
mexi_no_drop=1
docker exec -e PGPASSWORD=postgres "$DB" psql -U supabase_admin -d postgres -X -q -v ON_ERROR_STOP=1 \
  -c "alter system set supautils.drop_trigger_grants = '{}'" -c 'select pg_reload_conf()' >/dev/null || nao_medi "não tirei a liberação"
sleep 1
if aplicar_arquivo "$VOLTAR" > "$SAIDA/voltar-negado.log" 2>&1; then falhou "o voltar.sql passou: a remoção não foi negada"
else grep -q 'must be owner' "$SAIDA/voltar-negado.log" && ok "drop trigger negado: o voltar.sql falha" \
  || falhou "o voltar.sql falhou por outro motivo (veja voltar-negado.log)"; fi
retrato "$SAIDA/depois-do-negado.txt"
iguais "$SAIDA/antes-do-sem-drop.txt" "$SAIDA/depois-do-negado.txt" "e não grava nada" "$SAIDA/negado.diff"
if aplicar_arquivo "$SEM_DROP" > "$SAIDA/voltar-sem-drop.log" 2>&1; then ok "voltar-sem-drop.sql aplicado sem a liberação"
else falhou "o voltar-sem-drop.sql falhou"; tail -5 "$SAIDA/voltar-sem-drop.log" >&2; fi
esperar_auth
http=$(criar_conta_auth "semdrop1220@test.invalid")
[ "$http" = 200 ] && [ "$(com_nome)" = 1 ] && ok "o Auth grava como antes (a conta nova entrou com o nome)" \
  || falhou "depois do voltar-sem-drop: HTTP $http, $(com_nome) conta(s) com nome"
aviso=$(sql "begin; delete from privado.alerta_emitido; select privado.verificar_saude();
  select count(*) from privado.alerta_emitido where codigo = 'nome_foto_guardado'; rollback;" | tail -1)
[ "$aviso" = 1 ] && ok "e a verificar_saude avisa que há nome guardado" || falhou "a verificar_saude não avisou ($aviso)"
if aplicar_arquivo "$SEM_DROP" > "$SAIDA/voltar-sem-drop-de-novo.log" 2>&1; then falhou "a segunda volta sem drop passou"
else ok "segunda rodada recusada pela guarda"; fi
devolver_drop_trigger
sleep 1
[ "$(sql "show supautils.drop_trigger_grants")" = "$liberacao" ] && ok "liberação do supautils devolvida" \
  || falhou "a liberação do drop trigger do banco local NÃO voltou ao que era"

# Quanto tempo as tabelas ficam presas, com volume muito acima do esperado.
reset_real
psql_local > /dev/null <<'SQL' || nao_medi "não gravei o volume sintético"
insert into auth.users (instance_id, id, aud, role, email, raw_user_meta_data, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', gen_random_uuid(), 'authenticated', 'authenticated',
       'volume1220-' || n || '@test.invalid', '{"full_name":"Nome Sintetico"}', now(), now(), false, false
  from generate_series(1, 5000) n;
insert into auth.audit_log_entries (instance_id, id, payload, created_at, ip_address)
select '00000000-0000-0000-0000-000000000000', gen_random_uuid(), '{"action":"login","actor_name":"Nome Sintetico"}', now(), ''
  from generate_series(1, 100000) n;
SQL
inicio=$(python3 -c 'import time; print(time.time())')
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-volume.log" 2>&1 || falhou "o pacote falhou com volume"
python3 -c 'import sys,time; print("    com 5 mil contas e 100 mil linhas de auditoria, o pacote inteiro levou %.1f s" % (time.time()-float(sys.argv[1])))' "$inicio"

rodar "$SAIDA/reset-final.log" supabase db reset --local
echo "  relatórios em $SAIDA"
if [ "$reprovou" = 0 ]; then echo "✓ pacote ensaiado"; else echo "✗ o ensaio reprovou" >&2; fi
exit "$reprovou"
