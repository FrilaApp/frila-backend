#!/usr/bin/env bash
# Ensaia o pacote da entrada com CPF ou CNPJ numa pilha local SÓ SUA. Nunca conecta a servidor remoto.
# Método do ensaio de scripts/ensaio-pacote-20261223.sh (#773). Zera o banco da pilha várias vezes.
#
# Prova: o banco montado como a base de destino aceita o pacote; o que já existe lá (função diferente, coluna, recurso) faz
# recusar; a 2ª rodada é recusada; a volta devolve o catálogo de antes; o pacote funciona só com o que a base de destino tem,
# sem o resto da develop; a chave liga, desliga e religa; o que falta da develop, aplicado por cima, termina igual à develop
# do zero, e os testes do banco passam nesse estado. Saída 0: tudo certo. 1: alguma prova falhou. 2: não mediu.
#
# Nenhum CPF ou CNPJ entra neste ensaio. A entrada por documento é exercitada com um texto obviamente falso e a validação
# SIMULADA, dentro de uma transação desfeita, só aqui: o pacote não leva essa troca, e o gerador recusa um arquivo que a leve.
# Fica sem prova: a validação de verdade do número no caminho com a chave (ela é dos testes do banco, não deste ensaio).
#
# Com PACOTE_MEDIR=1, mede os resumos, grava resumos.tsv e refaz os .sql antes de seguir.
#
# Uso: ./scripts/ensaio-pacote-entrada-documento.sh <pasta da pilha>
#   A pasta é DESCARTÁVEL: o ensaio zera o banco dela e apaga real/ e supabase/tests. Ela tem supabase/ com um config.toml de
#   project_id e portas próprios (nunca o "frila-backend") e o arquivo-marca .pilha-descartavel, criado para isto
#   (`touch <pasta>/.pilha-descartavel`). O ensaio recusa uma pasta sem a marca ou dentro de um repositório git.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 2
nao_medi() { echo "✗ não medi: $1" >&2; exit 2; }
PILHA="${1:-}"
[ -f "$PILHA/supabase/config.toml" ] || nao_medi "diga a pasta da pilha própria"
[ "$(git -C "$PILHA" rev-parse --is-inside-work-tree 2>/dev/null)" != true ] || nao_medi "a pasta está dentro de um repositório git: o ensaio apaga arquivos nela; use uma pasta descartável"
[ -f "$PILHA/.pilha-descartavel" ] || nao_medi "falta a marca $PILHA/.pilha-descartavel: o ensaio apaga real/ e supabase/tests desta pasta"
PROJETO=$(sed -n 's/^project_id = "\(.*\)"$/\1/p' "$PILHA/supabase/config.toml")
[ -n "$PROJETO" ] && [ "$PROJETO" != "frila-backend" ] || nao_medi "use outro project_id: a pilha frila-backend é de todos"
DB="supabase_db_$PROJETO"
P=supabase/operacao/pacote-entrada-com-documento
TMP=$(mktemp -d) || exit 2
trap 'rm -rf "$PILHA/real" "$PILHA/supabase/tests"; [ "$ruim" = 0 ] && rm -rf "$TMP"' EXIT
ruim=0
ok() { echo "  ✓ $1"; }
falhou() { echo "  ✗ $1" >&2; ruim=1; }
psql_local() { docker exec -i -e PGPASSWORD=postgres "$DB" psql -U postgres -d postgres -X -q -At -v ON_ERROR_STOP=1 "$@"; }
sql() { psql_local -c "$1" || nao_medi "consulta falhou: $1"; }
entra() { if psql_local "${@:3}" < "$1" > "$TMP/saida.log" 2>&1; then ok "$2"; else falhou "$2"; tail -5 "$TMP/saida.log" >&2; fi; }
recusa() {
  if psql_local "${@:3}" < "$1" > "$TMP/saida.log" 2>&1; then falhou "$2: deveria recusar"
  elif grep -q recusado "$TMP/saida.log"; then ok "$2: $(grep -o 'recusado.*' "$TMP/saida.log" | head -1)"
  else falhou "$2: falhou por outro motivo"; tail -5 "$TMP/saida.log" >&2; fi
}
docker exec "$DB" true 2>/dev/null || nao_medi "a pilha $PROJETO não está de pé"
retrato() {
  : > "$1.tmp"
  for c in desvio.sql ensaio-ordem-do-real.sql; do psql_local < "scripts/$c" >> "$1.tmp" || nao_medi "$c falhou"; done
  [ "$(wc -l < "$1.tmp")" -ge 4000 ] || nao_medi "retrato curto demais"
  LC_ALL=C sort "$1.tmp" | grep -v '^dados ' > "$1"
}
igual() { if diff "$1" "$2" > "$TMP/dif"; then ok "$3"; else falhou "$3"; head -20 "$TMP/dif" >&2; fi; }
# O retrato que o aplicar imprime na própria transação, e que a volta exige.
RETRATO=""
guardar_retrato() {
  RETRATO=$(sed -n 's/^RETRATO[^:]*: //p' "$TMP/saida.log")
  [ -n "$RETRATO" ] || falhou "o aplicar não imprimiu o retrato"
}
aplicar() { entra "$P/aplicar.sql" "$1"; guardar_retrato; }
voltar() { entra "$P/voltar.sql" "$1" -v retrato="$RETRATO"; }
recusa_voltar() { recusa "$P/voltar.sql" "$1" -v retrato="$RETRATO"; }
funcoes() { psql_local < "$P/conferir.sql" | grep -E '^(1|2|3)\|'; }
# A entrada por documento com a validação SIMULADA, só neste banco e numa transação desfeita.
situacao() {
  psql_local <<SQL | grep -oE '^[0-9]{3}$' || nao_medi "situação da entrada por documento"
begin;
create or replace function privado.documento_valido(doc text) returns boolean language sql immutable set search_path = '' as 'select true /* SIMULADA-DO-ENSAIO */';
select privado.resolver_login_por_documento('NUMERO-FALSO-DO-ENSAIO', repeat('$1', 64)) ->> 'status';
rollback;
SQL
}
# $1: o que se planta na base de destino; $2: o que aplicar.sql tem de dizer; $3: o nome da prova.
recusa_preexistente() {
  zerar_real; sql "$1" > /dev/null
  if psql_local < "$P/aplicar.sql" > "$TMP/saida.log" 2>&1; then falhou "$3: deveria recusar"
  elif grep -q "$2" "$TMP/saida.log"; then ok "$3: recusado"
  else falhou "$3: falhou por outro motivo"; tail -3 "$TMP/saida.log" >&2; fi
}

mkdir -p "$PILHA/real/supabase/migrations" "$PILHA/supabase/migrations"
cp "$PILHA/supabase/config.toml" supabase/cenarios.sql "$PILHA/real/supabase/" && cp -R supabase/templates "$PILHA/real/supabase/" || nao_medi "cópia"
# A semente da base de destino é a da `main`: a da develop já cita tabelas que ela ainda não tem.
git show origin/main:supabase/seed.sql > "$PILHA/real/supabase/seed.sql" || nao_medi "semente da main"
lista() { sed -n "s/^$1 = \[\(.*\)\]$/\1/p" scripts/gerar-pacote-entrada-documento.py | tr -d '",'; }
JA=$(lista JA_NO_DESTINO); ENTRAM=$(lista ENTRAM)
[ -n "$JA" ] && [ -n "$ENTRAM" ] || nao_medi "listas do gerador"
for f in $(git ls-tree --name-only origin/main supabase/migrations/); do git show "origin/main:$f" > "$PILHA/real/$f" || nao_medi "$f"; done
for v in $JA; do cp supabase/migrations/"$v"_*.sql "$PILHA/real/supabase/migrations/" || nao_medi "$v"; done
zerar_real() { supabase db reset --local --workdir "$PILHA/real" > "$TMP/reset.log" 2>&1 || nao_medi "reset como a base de destino ($(tail -1 "$TMP/reset.log"))"; }

echo "▸ 1. develop do zero"
supabase db reset --local --workdir "$PILHA" > "$TMP/reset.log" 2>&1 || nao_medi "reset da develop"
[ "$(sql "select count(*) from supabase_migrations.schema_migrations")" = "$(git ls-tree --name-only origin/develop supabase/migrations/ | wc -l | tr -d ' ')" ] || nao_medi "a pilha não tem as migrações da develop"
retrato "$TMP/develop"
echo "▸ 2. banco como a base de destino, e os resumos do pacote"
resumo() { ./scripts/gerar-pacote-entrada-documento.py --consulta | psql_local | LC_ALL=C sort > "$1" || nao_medi "resumos"; }
zerar_real; resumo "$TMP/antes"
# Arquivo que falta não pode passar por migração aplicada: a medida sairia sem ela.
for v in $ENTRAM; do ls supabase/migrations/"$v"_*.sql > /dev/null || nao_medi "falta a migração $v"; done
for v in $ENTRAM; do { echo "begin;"; cat supabase/migrations/"$v"_*.sql; echo; echo "commit;"; } | psql_local > "$TMP/saida.log" 2>&1 || nao_medi "migração $v"; done
resumo "$TMP/depois"
{ echo "# objeto	antes	depois — medido por scripts/ensaio-pacote-entrada-documento.sh; não edite à mão."
  join -t'|' "$TMP/antes" "$TMP/depois" | tr '|' '\t'; } > "$TMP/resumos.tsv"
[ "$(grep -vc '^#' "$TMP/resumos.tsv")" -ge 10 ] || nao_medi "resumos curtos demais"
if [ "${PACOTE_MEDIR:-}" = 1 ]; then
  cp "$TMP/resumos.tsv" "$P/resumos.tsv" && ./scripts/gerar-pacote-entrada-documento.py > "$TMP/gerador.log" 2>&1 || nao_medi "gravar o pacote"
  ok "resumos medidos e pacote refeito"
else
  igual "$P/resumos.tsv" "$TMP/resumos.tsv" "resumos.tsv é o que o banco mede"
fi
./scripts/gerar-pacote-entrada-documento.py --conferir || nao_medi "os .sql diferem do gerado"
cp "$P/aplicar.sql" "$TMP/aplicar.original"
echo "create or replace function privado.documento_valido(doc text) returns boolean language sql as 'select true /* SIMULADA-DO-ENSAIO */';" >> "$P/aplicar.sql"
if ./scripts/gerar-pacote-entrada-documento.py --conferir > "$TMP/gerador.log" 2>&1; then falhou "o --conferir deveria reprovar o pacote com a validação simulada"
else ok "o --conferir reprova o pacote com a validação simulada"; fi
cp "$TMP/aplicar.original" "$P/aplicar.sql"
./scripts/gerar-pacote-entrada-documento.py --conferir || nao_medi "o pacote não voltou ao gerado"
# Troca por trecho que o gerador não declare reprova, em vez de sumir da guarda e da volta.
for sem in 's/^TROCA_VIGIA = .*/TROCA_VIGIA = ""/' 's/^TROCA_TRECHOS = .*/TROCA_TRECHOS = {}/'; do
  sed "$sem" scripts/gerar-pacote-entrada-documento.py > "$TMP/gerador-sem.py"
  if python3 "$TMP/gerador-sem.py" --conferir > "$TMP/gerador.log" 2>&1; then falhou "sem a declaração, o gerador deveria reprovar"
  elif grep -q 'declare a troca' "$TMP/gerador.log"; then ok "troca não declarada reprova: $(head -c 60 "$TMP/gerador.log")..."
  else falhou "sem a declaração, falhou por outro motivo"; tail -3 "$TMP/gerador.log" >&2; fi
done
zerar_real; retrato "$TMP/real"; funcoes
echo "▸ 3. aplicar, recusar e voltar"
recusa_preexistente "alter table privado.config_auth add column cooldown_reenvio_otp_segundos integer" "cooldown_reenvio_otp_segundos já existe" "coluna que já existe"
recusa_preexistente "insert into privado.recurso(chave, ligado) values ('documento_profissional_obrigatorio', false)" "documento_profissional_obrigatorio já existe" "recurso que já existe"
recusa_preexistente "alter function public.criar_conta(public.perfil_conta, text, text, date, text, text) set statement_timeout = '7s'" "public.criar_conta não está como esperado" "função com atributo diferente"
recusa_preexistente "alter function privado.verificar_saude() set statement_timeout = '7s'" "privado.verificar_saude não está como esperado" "vigia diferente"
recusa_preexistente "comment on function public.criar_conta(public.perfil_conta, text, text, date, text, text) is 'comentário de outro trabalho'" "public.criar_conta não está como esperado" "função com comentário diferente"
recusa_preexistente "revoke execute on function public.criar_conta(public.perfil_conta, text, text, date, text, text) from authenticated" "public.criar_conta não está como esperado" "função com permissão diferente"
recusa_preexistente "select vault.create_secret('chave-inventada-de-antes', 'documento_pepper')" "já há chave da entrada por documento" "chave já no cofre"
recusa_preexistente "select vault.create_secret('chave-inventada-de-envio', 'storage_url')" "há chave de envio de documento" "chave de envio no cofre"
zerar_real
recusa "$P/voltar.sql" "voltar o que não entrou" -v retrato="tabelas:0"
aplicar "aplicou"; funcoes
[ "$(situacao a)" = 503 ] && ok "sem a chave, a entrada por documento responde 503" || falhou "sem a chave deveria ser 503"
recusa "$P/aplicar.sql" "aplicar de novo"
# O retrato não varia entre leituras, nem com outro fuso e outro formato de data na sessão; é o mesmo do aplicar.
lido() { { echo "set timezone = '$1'; set datestyle = '$2';"; cat "$P/conferir.sql"; } | psql_local | sed -n 's/^0|retrato|//p'; }
um=$(lido UTC 'ISO, MDY'); dois=$(lido America/Sao_Paulo 'SQL, DMY')
[ -n "$um" ] && [ "$um" = "$dois" ] && [ "$um" = "$RETRATO" ] && ok "retrato igual em duas leituras e no aplicar" || falhou "o retrato varia entre leituras"
recusa "$P/voltar.sql" "voltar sem o retrato"
recusa "$P/voltar.sql" "voltar com um retrato de outra coisa" -v retrato="tabelas:00"
voltar "voltou"; retrato "$TMP/voltou"; igual "$TMP/real" "$TMP/voltou" "catálogo igual ao de antes"
resumo "$TMP/voltou-resumos"; igual "$TMP/antes" "$TMP/voltou-resumos" "definição, dono, comentário e permissões iguais aos de antes"
# Uma mudança de cada tipo depois de aplicar: a volta recusa e aponta o grupo; desfeita a mudança, o retrato é o mesmo e a volta passa.
# $1 a mudança, $2 o grupo que a volta tem de apontar, $3 como se desfaz (vazio: não se desfaz), $4 o nome.
recusa_da_volta() {
  zerar_real; aplicar "aplicou ($4)"
  sql "$1" > /dev/null
  if psql_local -v retrato="$RETRATO" < "$P/voltar.sql" > "$TMP/saida.log" 2>&1; then falhou "$4: a volta deveria recusar"
  elif grep -q "mudou desde o retrato, em: .*$2" "$TMP/saida.log"; then ok "$4: recusa em $(sed -n 's/.*retrato, em: \([^.]*\)\..*/\1/p' "$TMP/saida.log" | head -1)"
  else falhou "$4: falhou por outro motivo"; tail -3 "$TMP/saida.log" >&2; fi
  [ -z "$3" ] || { sql "$3" > /dev/null; voltar "$4: desfeito, a volta passa"; }
}
recusa_da_volta "create index zz_indice on privado.config_auth (cooldown_reenvio_otp_segundos); update privado.config_auth set cooldown_reenvio_otp_segundos = 30" \
  indices "" "índice posto depois na coluna do pacote, com o valor mudado"
recusa_da_volta "create index zz_indice on privado.identificador_documento (perfil)" indices "drop index privado.zz_indice" "índice"
recusa_da_volta "alter table privado.identificador_documento add column zz_coluna text" colunas "alter table privado.identificador_documento drop column zz_coluna" "coluna"
recusa_da_volta "create trigger zz_gatilho before update on public.estabelecimento for each row execute function privado.acionar_sincronizacao_documento_casa()" \
  gatilhos "drop trigger zz_gatilho on public.estabelecimento" "gatilho em tabela antiga"
recusa_da_volta "alter table privado.config_auth alter column cooldown_reenvio_otp_segundos set default 90" \
  colunas "alter table privado.config_auth alter column cooldown_reenvio_otp_segundos set default 60" "padrão de coluna"
recusa_da_volta "update privado.config_auth set cooldown_reenvio_otp_segundos = 30" configuracao \
  "update privado.config_auth set cooldown_reenvio_otp_segundos = 60" "valor da configuração"
recusa_da_volta "comment on trigger documento_conta_sync_membro on public.membro_estabelecimento is 'de outro trabalho'" \
  comentarios "comment on trigger documento_conta_sync_membro on public.membro_estabelecimento is null" "comentário"
recusa_da_volta "revoke execute on function public.informar_documento(text) from authenticated" \
  permissoes "grant execute on function public.informar_documento(text) to authenticated" "permissão"
recusa_da_volta "create function public.zz_funcao() returns integer language sql as 'select 1'" funcoes "drop function public.zz_funcao()" "função"
recusa_da_volta "create policy zz_politica on public.usuario for select using (false)" politicas "drop policy zz_politica on public.usuario" "política"
recusa_da_volta "insert into privado.recurso_versao_minima(recurso, plataforma, versao_minima) values ('documento_profissional_obrigatorio', 'ios', '2.0')" \
  configuracao "delete from privado.recurso_versao_minima where recurso = 'documento_profissional_obrigatorio'" "versão mínima posta depois"
recusa_da_volta "update privado.recurso set ligado = true where chave = 'documento_profissional_obrigatorio'" \
  configuracao "update privado.recurso set ligado = false where chave = 'documento_profissional_obrigatorio'" "recurso ligado"
recusa_da_volta "alter function privado.verificar_saude() set statement_timeout = '7s'" funcoes "alter function privado.verificar_saude() reset statement_timeout" "vigia mexido em outro ponto"
recusa_da_volta "comment on function public.criar_conta(public.perfil_conta, text, text, date, text, text, text, text, text) is 'comentário de outro trabalho'" \
  comentarios "" "comentário de função posto depois"
# O que o retrato não vê, o pg_depend vê: objeto de fora do pacote preso ao que a volta derruba. $1 a mudança, $2 como a volta o
# chama, $3 como se desfaz, $4 o nome.
recusa_por_dependente() {
  zerar_real; aplicar "aplicou ($4)"
  sql "$1" > /dev/null
  [ "$(psql_local < "$P/conferir.sql" | sed -n 's/^0|retrato|//p')" = "$RETRATO" ] || falhou "$4: esperava que o retrato não visse"
  if psql_local -v retrato="$RETRATO" < "$P/voltar.sql" > "$TMP/saida.log" 2>&1; then falhou "$4: a volta deveria recusar"
  elif grep -q "depende do que a volta derruba: $2\." "$TMP/saida.log"; then ok "$4: recusa, com o nome ($2)"
  else falhou "$4: falhou por outro motivo"; tail -3 "$TMP/saida.log" >&2; fi
  sql "$3" > /dev/null; voltar "$4: desfeito, a volta passa"
}
recusa_por_dependente "create schema zz_outro; create statistics zz_outro.zz_estatistica on origem, perfil from privado.identificador_documento" \
  "statistics object zz_outro.zz_estatistica" "drop schema zz_outro cascade" "estatística estendida em outro esquema"
recusa_por_dependente "create rule zz_regra as on delete to privado.identificador_documento do instead nothing" \
  "rule zz_regra on table privado.identificador_documento" "drop rule zz_regra on privado.identificador_documento" "regra na tabela nova"
# Dado, e não catálogo: a entrada ligada prende a volta, e desligada ela passa.
zerar_real; aplicar "aplicou (entrada ligada)"
sql "select vault.create_secret('chave-inventada-de-depois', 'documento_pepper')" > /dev/null
if psql_local -v retrato="$RETRATO" < "$P/voltar.sql" > "$TMP/saida.log" 2>&1; then falhou "entrada ligada: a volta deveria recusar"
elif grep -q "a entrada por documento está ligada" "$TMP/saida.log"; then ok "entrada ligada: a volta recusa"
else falhou "entrada ligada: falhou por outro motivo"; tail -3 "$TMP/saida.log" >&2; fi
entra "$P/desligar.sql" "desligar.sql"; voltar "desligada, a volta passa"
echo "▸ 4. só com o que a base de destino tem, sem o resto da develop"
zerar_real; aplicar "aplicou"
if supabase db lint --local --workdir "$PILHA/real" --level warning --schema public,privado > "$TMP/lint.log" 2>&1 \
   && grep -q 'No schema errors found' "$TMP/lint.log"; then ok "nenhuma função aponta para o que não existe"
else falhou "lint do pacote sobre a base de destino"; head -30 "$TMP/lint.log" >&2; fi
mkdir -p "$PILHA/real/supabase/tests"
for t in 932_cnpj_alfanumerico 933_documento_conta 934_login_por_documento 979_documento_limite_e_retirada 979_alerta_do_limite_de_documento; do
  cp "supabase/tests/$t.sql" "$PILHA/real/supabase/tests/" || nao_medi "$t"
done
supabase test db --local --workdir "$PILHA/real" > "$TMP/pgtap-real.log" 2>&1
if grep -q '^Result: PASS' "$TMP/pgtap-real.log"; then ok "testes do documento: $(grep -oE 'Tests=[0-9]+' "$TMP/pgtap-real.log")"
else falhou "testes do documento sobre a base de destino"; grep -E '^#|ERROR' "$TMP/pgtap-real.log" | head -20 >&2; fi
echo "▸ 5. a chave: liga, desliga sem perder o índice e liga de novo"
sql "select vault.create_secret('chave-inventada-do-ensaio', 'documento_pepper')" > /dev/null
[ "$(sql "select privado.reindexar_documentos_estabelecimento()")" = t ] && ok "índice das casas refeito" || falhou "reindexar"
[ "$(situacao b)" = 200 ] && ok "com a chave: responde" || falhou "com a chave"
entra "$P/desligar.sql" "desligar.sql"; [ "$(situacao c)" = 503 ] && ok "desligada: 503" || falhou "desligar"
entra "$P/religar.sql" "religar.sql"; [ "$(situacao d)" = 200 ] && ok "religada: responde" || falhou "religar"
[ "$(sql "select privado.documento_valido('NUMEROFALSODOENSAIO')")" = f ] && ok "a validação de verdade está no banco" || falhou "a validação simulada ficou no banco"
echo "▸ 6. o pacote e o que falta da develop, em ordem: igual à develop do zero"
zerar_real
entra "$P/aplicar.sql" "aplicou"
faltam=0
for f in supabase/migrations/*.sql; do
  v=$(basename "$f" | cut -d_ -f1)
  [ "$(sql "select count(*) from supabase_migrations.schema_migrations where version = '$v'")" = 0 ] || continue
  # O texto vai para o histórico, como a ferramenta grava: o teste 943 o lê.
  { echo "begin;"; cat "$f"; echo; echo "insert into supabase_migrations.schema_migrations (version, name, statements) values ('$v', 'ensaio', array[convert_from(decode('$(base64 < "$f" | tr -d '\n')', 'base64'), 'UTF8')]); commit;"; } > "$TMP/uma.sql"
  psql_local < "$TMP/uma.sql" > "$TMP/saida.log" 2>&1 || { falhou "$f"; tail -5 "$TMP/saida.log" >&2; }
  faltam=$((faltam + 1))
done
ok "$faltam migrações por cima"
# Como na entrega: a semente do catálogo vai depois das migrações.
psql_local < supabase/seed.sql > "$TMP/saida.log" 2>&1 || { falhou "semente da develop por cima"; tail -5 "$TMP/saida.log" >&2; }
# A ordem das colunas de `vaga` já é outra na base de destino, com ou sem este pacote: ela recebeu a 20261224246000 antes da 20261224100000.
sem_ordem_da_vaga() { grep -v '^posicao public\.vaga\.' "$1" > "$1.comparar"; echo "$1.comparar"; }
retrato "$TMP/final"; igual "$(sem_ordem_da_vaga "$TMP/develop")" "$(sem_ordem_da_vaga "$TMP/final")" "catálogo igual ao da develop do zero, fora a ordem das colunas de vaga"
recusa_voltar "voltar depois do apagamento da casa com CPF"
echo "▸ 7. testes do banco nesse estado"
rm -rf "$PILHA/supabase/tests"; cp -R supabase/tests "$PILHA/supabase/tests"
supabase test db --local --workdir "$PILHA" > "$TMP/pgtap.log" 2>&1
grep -E '^(Files=|Result:)' "$TMP/pgtap.log"
if grep -q '^Result: PASS' "$TMP/pgtap.log"; then ok "todos"
else falhou "testes do banco (veja $TMP/pgtap.log)"; grep -E '^# Failed' "$TMP/pgtap.log" | head -20 >&2; fi
[ "$ruim" = 0 ] && echo "TUDO CERTO" || echo "HÁ FALHA; relatórios em $TMP"
exit "$ruim"
