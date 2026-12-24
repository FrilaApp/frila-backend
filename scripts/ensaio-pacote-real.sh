#!/usr/bin/env bash
# Gera e ensaia o pacote de 19/12/2026 para o real: só cinco migrações, sem função Edge e sem configuração.
# Sempre no banco local; nunca conecta ao remoto.
#
# O que prova, nesta ordem:
#   1. o banco do real (só as migrações do ref, `origin/main` por padrão) e os arquivos do pacote, que têm de ser
#      os que saem das migrações (aplicar.sql, conferir.sql, voltar.sql);
#   2. aplicar.sql muda exatamente o que está em o-que-muda.diff, deixa o mesmo banco que a CLI deixaria com as
#      cinco migrações, e recusa a segunda rodada sem mexer em nada;
#   3. o corpo de cada função do pacote é o mesmo do banco do zero da cópia (não leva texto antigo);
#   4. no banco com o pacote, o pgTAP da `main` mais os testes das cinco mudanças passa e o lint não acha nada
#      (nenhuma depende de migração que ficou de fora);
#   5. voltar.sql devolve o retrato de antes, e o pacote aplica de novo depois da volta;
#   6. o resto da cópia, aplicado por cima do pacote, termina igual ao banco do zero e passa o pgTAP inteiro,
#      também partindo de um banco do real com os dados sintéticos.
# Saída 0: tudo certo. 1: alguma prova falhou. 2: não mediu.
#
# Uso:  ./scripts/ensaio-pacote-real.sh [--gerar] [ref-com-o-que-o-real-tem] [pasta-para-os-relatorios]
#   --gerar  reescreve aplicar.sql, conferir.sql, voltar.sql e o-que-muda.diff. Sem ele, só confere.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2

GERAR=0
if [ "${1:-}" = "--gerar" ]; then GERAR=1; shift; fi
REAL="${1:-origin/main}"
DB="supabase_db_frila-backend"
RAIZ="$PWD"
PACOTE="supabase/operacao/pacote-20261219"
MIGRACOES=(
  20261127080000_preferencia_chamadas_aceita_chamadas_no_perfil
  20261127090000_detalhe_chamada_turno_id
  20261127130000_sair_da_equipe_exige_conta_ativa
  20261219192500_minhas_chamadas_cursor_do_ultimo_devolvido
  20261219234000_apagar_registros_de_aparelho_vencidos
)
FUNCOES=(
  'privado.perfil_com_servicos(public.profissional)'
  'public.detalhe_chamada(uuid)'
  'public.sair_da_equipe(uuid)'
  'public.minhas_chamadas(text,text,integer)'
)
NOVA='privado.apagar_registros_de_aparelho_vencidos(integer)'
JOB='apagar_registros_de_aparelho_vencidos'
TESTES_DO_PACOTE=(390_agendamentos_do_pg_cron 842_equipe_confianca_expurgo_e_sair 911_perfil_detalhado_preferencia_chamadas
  912_detalhe_chamada_turno_id 935_minhas_chamadas_paginacao 937_apagar_registros_de_aparelho)

TMP=$(mktemp -d) || exit 2
# O pgTAP roda num contêiner, que só enxerga pasta do projeto: os testes do pacote vão para dentro dele.
TESTES="supabase/.ensaio-pacote-tests"
trap 'rm -rf "$TMP" "$RAIZ/$TESTES"' EXIT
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
    # Mesmo piso do ensaio-ordem-do-real.sh: retrato truncado não pode sair como "igual".
    [ "$(wc -l < "$1.parte")" -ge 2000 ] || nao_medi "$consulta devolveu linhas de menos"
    cat "$1.parte" >> "$1.tmp" || nao_medi "não escrevi em $1.tmp"
  done
  LC_ALL=C sort "$1.tmp" > "$1" || nao_medi "o sort de $1 falhou"
  [ "$(wc -l < "$1")" = "$(wc -l < "$1.tmp")" ] || nao_medi "o sort de $1 perdeu linhas"
  rm -f "$1.tmp" "$1.parte"
}
historico() { sql "select coalesce(string_agg(version || ' ' || coalesce(name, ''), E'\n' order by version), '') from supabase_migrations.schema_migrations"; }
iguais() {  # iguais <a> <b> <o quê> <relatório>
  local rc=0
  diff "$1" "$2" > "$4" || rc=$?
  [ "$rc" -le 1 ] || nao_medi "o diff de $1 e $2 falhou"
  if [ "$rc" = 0 ]; then ok "$3"; else falhou "$3 (veja $4)"; head -40 "$4" >&2; fi
}

md5_de() { sql "select md5(prosrc) from pg_proc where oid = to_regprocedure('$1')"; }
definicao() { sql "set search_path = ''; select pg_get_functiondef('$1'::regprocedure)"; }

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
TOPO_PACOTE=20261219234000
versoes_sql=$(printf "'%s'," "${MIGRACOES[@]%%_*}"); versoes_sql=${versoes_sql%,}

reset_real() { rodar "$SAIDA/reset-real.log" supabase db reset --local --workdir "$TMP/real"; }
copiar_pacote() { local m; for m in "${MIGRACOES[@]}"; do cp "supabase/migrations/$m.sql" "$TMP/real/supabase/migrations/" || nao_medi "não copiei $m"; done; }
tirar_pendentes() {  # deixa na cópia só o que o real tem
  local f
  for f in "$TMP"/real/supabase/migrations/*.sql; do
    grep -qx "supabase/migrations/$(basename "$f")" <<< "$no_real" || rm "$f" || nao_medi "não tirei $f"
  done
}

echo "▸ 1. Banco como o real está: $N_REAL migrações ($REAL), topo $TOPO_REAL"
reset_real
retrato "$SAIDA/real-hoje.txt"
historico > "$SAIDA/historico-real.txt"
antes_md5=(); antes_def=(); antes_coment=()
for f in "${FUNCOES[@]}"; do
  antes_md5+=("$(md5_de "$f")") || exit 2
  antes_def+=("$(definicao "$f")") || exit 2
  antes_coment+=("$(sql "set search_path = ''; select coalesce(quote_literal(obj_description('$f'::regprocedure, 'pg_proc')), 'null')")") || exit 2
done
coment_disp=$(sql "select coalesce(quote_literal(obj_description('privado.dispositivos_confiaveis'::regclass, 'pg_class')), 'null')") || exit 2
coment_pedido=$(sql "select coalesce(quote_literal(obj_description('privado.desafios_dispositivo'::regclass, 'pg_class')), 'null')") || exit 2

# O que a CLI deixaria com as cinco: é a referência do aplicar.sql.
copiar_pacote
rodar "$SAIDA/cli-pacote.log" supabase migration up --local --include-all --workdir "$TMP/real"
retrato "$SAIDA/cli-pacote.txt"
depois_md5=(); for f in "${FUNCOES[@]}"; do depois_md5+=("$(md5_de "$f")") || exit 2; done
nova_md5=$(md5_de "$NOVA") || exit 2
tirar_pendentes

# ── Os três arquivos do pacote ────────────────────────────────────────────────
cabeca_transacao() {
  cat <<EOF
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock($TOPO_PACOTE);
lock table supabase_migrations.schema_migrations in share row exclusive mode;
EOF
}
exigir_historico() {  # exigir_historico <topo> <total> <quantas do pacote>
  cat <<EOF
  if (select max(version) from supabase_migrations.schema_migrations) <> '$1'
     or (select count(*) from supabase_migrations.schema_migrations) <> $2
     or (select count(*) from supabase_migrations.schema_migrations where version in ($versoes_sql)) <> $3 then
    raise exception 'recusado: o histórico de migrações não está como esperado (topo $1, $2 versões, $3 do pacote)';
  end if;
EOF
}
exigir_funcao() {  # exigir_funcao <assinatura> <md5 do corpo>
  cat <<EOF
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('$1')) is distinct from '$2' then
    raise exception 'recusado: o corpo de $1 não é o esperado';
  end if;
EOF
}

gerar_aplicar() {
  local i m
  cat <<EOF
-- APLICAR o pacote de 19/12/2026 no real: uma transação só. Gerado por scripts/ensaio-pacote-real.sh --gerar;
-- não edite à mão. Leia ROTEIRO.md antes. Recusa (sem escrever nada) se o banco não for o da \`main\`.
\\set ON_ERROR_STOP on
EOF
  cabeca_transacao
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  for i in "${!FUNCOES[@]}"; do exigir_funcao "${FUNCOES[$i]}" "${antes_md5[$i]}"; done
  cat <<EOF
  if to_regprocedure('$NOVA') is not null then
    raise exception 'recusado: a limpeza dos aparelhos já existe';
  end if;
end \$guarda\$;
EOF
  for m in "${MIGRACOES[@]}"; do
    printf '\n-- ═══ supabase/migrations/%s.sql (byte a byte) ═══\n' "$m"
    cat "supabase/migrations/$m.sql"
  done
  printf '\n-- ═══ histórico ═══\ninsert into supabase_migrations.schema_migrations (version, name, statements) values\n'
  for i in "${!MIGRACOES[@]}"; do
    m=${MIGRACOES[$i]}
    printf "  ('%s', '%s', array['aplicada pelo pacote de 19/12/2026'])%s\n" "${m%%_*}" "${m#*_}" \
      "$([ "$i" = $((${#MIGRACOES[@]} - 1)) ] && echo ';' || echo ',')"
  done
  printf '\n-- Conferência dentro da transação: se algo não ficou como no ensaio, nada entra.\ndo $confere$ begin\n'
  exigir_historico "$TOPO_PACOTE" "$((N_REAL + ${#MIGRACOES[@]}))" "${#MIGRACOES[@]}"
  for i in "${!FUNCOES[@]}"; do exigir_funcao "${FUNCOES[$i]}" "${depois_md5[$i]}"; done
  exigir_funcao "$NOVA" "$nova_md5"
  cat <<EOF
  if (select count(*) from cron.job where jobname = '$JOB' and active) <> 1 then
    raise exception 'recusado: o job da limpeza não ficou agendado';
  end if;
end \$confere\$;
notify pgrst, 'reload schema';
commit;
EOF
}

gerar_conferir() {
  local i f
  cat <<EOF
-- CONFERIR antes e depois do pacote de 19/12/2026. Só leitura e só contagens, nomes e hashes: nenhum dado de pessoa.
-- Gerado por scripts/ensaio-pacote-real.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
begin transaction read only;
set local statement_timeout = '30s';
select 'historico', max(version), count(*), count(*) filter (where version in ($versoes_sql)) as do_pacote
  from supabase_migrations.schema_migrations;
select 'funcao', f.nome,
       case when p.oid is null then 'ausente' when md5(p.prosrc) = f.antes then 'antes' when md5(p.prosrc) = f.depois then 'depois' else 'DIFERENTE' end,
       md5(p.prosrc), p.prosecdef, array_to_string(p.proconfig, ','),
       (select string_agg(a::text, ' ' order by a::text) from unnest(p.proacl) a)
  from (values
EOF
  for i in "${!FUNCOES[@]}"; do
    f=${FUNCOES[$i]}
    printf "    ('%s', '%s', '%s'),\n" "$f" "${antes_md5[$i]}" "${depois_md5[$i]}"
  done
  cat <<EOF
    ('$NOVA', '-', '$nova_md5')
  ) f(nome, antes, depois)
  left join pg_proc p on p.oid = to_regprocedure(f.nome)
 order by f.nome;
select 'job', count(*) as agendados, count(*) filter (where jobname = '$JOB' and active) as limpeza_aparelhos from cron.job;
-- Contagens: o pacote não apaga nem altera linha; a limpeza só roda no horário dela (05:53 UTC).
select 'aparelhos', count(*) as total,
       count(*) filter (where least(expira_em, revogado_em) <= privado.agora() - interval '30 days') as vencidos_ha_30_dias,
       count(*) filter (where least(expira_em, revogado_em) <= privado.agora() - interval '30 days'
                          and exists (select 1 from privado.sessoes_verificadas sv join auth.sessions s on s.id = sv.session_id
                                       where sv.dispositivo_id = d.id)) as desses_com_sessao_viva
  from privado.dispositivos_confiaveis d;
select 'pedidos', count(*) as total,
       count(*) filter (where least(expira_em, usado_em) <= privado.agora() - interval '30 days') as vencidos_ha_30_dias
  from privado.desafios_dispositivo;
select 'intocados', (select count(*) from auth.users) as contas, (select count(*) from auth.sessions) as sessoes,
       (select count(*) from privado.sessoes_verificadas) as marcas, (select count(*) from public.usuario) as usuarios;
rollback;
EOF
}

gerar_voltar() {
  local i f
  cat <<EOF
-- VOLTAR o pacote de 19/12/2026: devolve as quatro funções ao corpo da \`main\`, tira a limpeza dos aparelhos e as cinco
-- versões do histórico. Uma transação só; só roda no estado que o aplicar.sql deixou. Registro que a limpeza já
-- apagou não volta. Gerado por scripts/ensaio-pacote-real.sh --gerar; não edite à mão.
\\set ON_ERROR_STOP on
EOF
  cabeca_transacao
  echo 'do $guarda$ begin'
  exigir_historico "$TOPO_PACOTE" "$((N_REAL + ${#MIGRACOES[@]}))" "${#MIGRACOES[@]}"
  for i in "${!FUNCOES[@]}"; do exigir_funcao "${FUNCOES[$i]}" "${depois_md5[$i]}"; done
  exigir_funcao "$NOVA" "$nova_md5"
  echo 'end $guarda$;'
  for i in "${!FUNCOES[@]}"; do
    f=${FUNCOES[$i]}
    printf '\n-- ═══ %s ═══\n%s;\ncomment on function %s is %s;\n' "$f" "${antes_def[$i]}" "$f" "${antes_coment[$i]}"
  done
  cat <<EOF

-- ═══ limpeza dos aparelhos ═══
select cron.unschedule('$JOB') where exists (select 1 from cron.job where jobname = '$JOB');
drop function $NOVA;
comment on table privado.dispositivos_confiaveis is $coment_disp;
comment on table privado.desafios_dispositivo is $coment_pedido;
delete from supabase_migrations.schema_migrations where version in ($versoes_sql);

do \$confere\$ begin
EOF
  exigir_historico "$TOPO_REAL" "$N_REAL" 0
  for i in "${!FUNCOES[@]}"; do exigir_funcao "${FUNCOES[$i]}" "${antes_md5[$i]}"; done
  cat <<EOF
end \$confere\$;
notify pgrst, 'reload schema';
commit;
EOF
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
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-antes.txt" || nao_medi "o conferir.sql falhou antes"
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar.log" 2>&1 || { cat "$SAIDA/aplicar.log" >&2; nao_medi "o aplicar.sql falhou"; }
aplicar_arquivo "$CONFERIR" > "$SAIDA/conferir-depois.txt" || nao_medi "o conferir.sql falhou depois"
retrato "$SAIDA/com-pacote.txt"
iguais "$SAIDA/cli-pacote.txt" "$SAIDA/com-pacote.txt" "mesmo banco que a CLI deixa com as cinco migrações" "$SAIDA/cli-x-pacote.diff"
diff "$SAIDA/real-hoje.txt" "$SAIDA/com-pacote.txt" | grep '^[<>]' > "$SAIDA/o-que-muda.diff"
if [ "$GERAR" = 1 ]; then cp "$SAIDA/o-que-muda.diff" "$PACOTE/o-que-muda.diff" || nao_medi "não escrevi o diff"; fi
iguais "$PACOTE/o-que-muda.diff" "$SAIDA/o-que-muda.diff" \
  "muda só o previsto: $(grep -c '^>' "$SAIDA/o-que-muda.diff") linhas entram, $(grep -c '^<' "$SAIDA/o-que-muda.diff") saem" "$SAIDA/mudanca-inesperada.diff"
grep -E '^(historico|funcao|job|aparelhos|pedidos|intocados)' "$SAIDA/conferir-antes.txt" | sed 's/^/    antes  /'
grep -E '^(historico|funcao|job|aparelhos|pedidos|intocados)' "$SAIDA/conferir-depois.txt" | sed 's/^/    depois /'
for t in aparelhos pedidos intocados; do
  [ "$(grep "^$t" "$SAIDA/conferir-antes.txt")" = "$(grep "^$t" "$SAIDA/conferir-depois.txt")" ] || falhou "contagem de $t mudou ao aplicar"
done

if aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-de-novo.log" 2>&1; then falhou "a segunda rodada do aplicar.sql passou"
else grep -q 'recusado: o histórico' "$SAIDA/aplicar-de-novo.log" && ok "segunda rodada recusada pela guarda" || falhou "a segunda rodada falhou por outro motivo"; fi
retrato "$SAIDA/depois-da-recusa.txt"
iguais "$SAIDA/com-pacote.txt" "$SAIDA/depois-da-recusa.txt" "a rodada recusada não mexeu em nada" "$SAIDA/recusa.diff"

echo "▸ 3. Corpo de cada função: o que muda em relação ao real"
for i in "${!FUNCOES[@]}"; do
  f=${FUNCOES[$i]}
  printf '%s\n' "${antes_def[$i]}" > "$TMP/antes.sql"
  printf '%s\n' "$(definicao "$f")" > "$TMP/depois.sql"
  echo "=== $f" >> "$SAIDA/corpos.diff"
  diff -u "$TMP/antes.sql" "$TMP/depois.sql" | tail -n +3 >> "$SAIDA/corpos.diff"
  echo "    $f: $(diff "$TMP/antes.sql" "$TMP/depois.sql" | grep -c '^>') linhas entram, $(diff "$TMP/antes.sql" "$TMP/depois.sql" | grep -c '^<') saem"
done

echo "▸ 4. Sem o resto da develop: pgTAP da $REAL mais os testes das cinco mudanças, e lint"
mkdir -p "$TESTES" || nao_medi "não criei $TESTES"
git archive "$REAL" supabase/tests | tar -x -C "$TMP" || nao_medi "não li os testes do $REAL"
find "$TMP/supabase/tests" -maxdepth 1 -name '*.sql' -exec cp {} "$TESTES/" \; || nao_medi "não copiei os testes"
for t in "${TESTES_DO_PACOTE[@]}"; do cp "supabase/tests/$t.sql" "$TESTES/" || nao_medi "não copiei o teste $t"; done
git show "$REAL:supabase/cenarios.sql" > "$TMP/cenarios-real.sql" || nao_medi "o ref não tem cenarios.sql"
rodar "$SAIDA/cenarios.log" aplicar_arquivo "$TMP/cenarios-real.sql"
if supabase test db "$TESTES" > "$SAIDA/pgtap-pacote.log" 2>&1 && grep -q '^Result: PASS' "$SAIDA/pgtap-pacote.log"; then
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

echo "▸ 6. O resto da develop por cima do pacote"
resto() { for f in supabase/migrations/*.sql; do cp "$f" "$TMP/real/supabase/migrations/" || nao_medi "não copiei $f"; done
  rodar "$SAIDA/$1" supabase migration up --local --include-all --workdir "$TMP/real"; }
resto resto.log
rodar "$SAIDA/semente.log" aplicar_arquivo supabase/seed.sql
retrato "$SAIDA/pacote-e-resto.txt"
rodar "$SAIDA/cenarios-fim.log" aplicar_arquivo supabase/cenarios.sql
if supabase test db > "$SAIDA/pgtap-resto.log" 2>&1 && grep -q '^Result: PASS' "$SAIDA/pgtap-resto.log"; then
  ok "pgTAP inteiro: $(grep -E '^Files=' "$SAIDA/pgtap-resto.log" | cut -d, -f1,2)"
else
  falhou "pgTAP depois do resto (veja pgtap-resto.log)"; grep -E 'not ok|Failed|Result' "$SAIDA/pgtap-resto.log" | head -30 >&2
fi

# Do zero, na mesma cópia de trabalho (todas as migrações, semente e sem cenários).
rodar "$SAIDA/reset-zero.log" supabase db reset --local --workdir "$TMP/real"
retrato "$SAIDA/do-zero.txt"
iguais "$SAIDA/do-zero.txt" "$SAIDA/pacote-e-resto.txt" "pacote + resto = banco do zero ($(wc -l < "$SAIDA/do-zero.txt" | tr -d ' ') linhas)" "$SAIDA/resto-x-zero.diff"
for i in "${!FUNCOES[@]}"; do
  f=${FUNCOES[$i]}
  [ "$(md5_de "$f")" = "${depois_md5[$i]}" ] || falhou "$f do pacote não é o corpo do banco do zero"
done
ok "corpos conferidos contra o banco do zero"

# Com dados: o banco do real com os cenários, o pacote e o resto por cima.
tirar_pendentes
cp "$TMP/cenarios-real.sql" "$TMP/real/supabase/cenarios.sql" || nao_medi "não copiei os cenários"
reset_real
aplicar_arquivo "$APLICAR" > "$SAIDA/aplicar-com-dados.log" 2>&1 || { cat "$SAIDA/aplicar-com-dados.log" >&2; nao_medi "o aplicar.sql falhou com dados"; }
resto resto-com-dados.log
ok "com os dados sintéticos, o pacote e o resto aplicam"

rodar "$SAIDA/reset-final.log" supabase db reset --local
if [ "$reprovou" = 0 ]; then echo "✓ pacote ensaiado"; else echo "✗ o ensaio reprovou" >&2; fi
exit "$reprovou"
