#!/usr/bin/env bash
# Prova as contas de teste fora dos números: supabase/operacao/contas-de-teste/*.sql e scripts/gerar-painel.sh.
#
# Cria contas fictícias, confere a regra, aplica, gera a página, desfaz e compara com o começo. Mexe em
# privado.conta_equipe do banco: só roda em banco local. Precisa do psql na máquina (o cat dos arquivos .sql
# acontece nela, não no contêiner). Chamado pelo scripts/teste-operacao-sql.sh, que a CI roda.
#
# Uso: ./scripts/teste-contas-de-teste.sh
#      DB_CONTAINER=supabase_db_outro ./scripts/teste-contas-de-teste.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DB=${DB_CONTAINER:-supabase_db_frila-backend}
PORTA=$(docker port "$DB" 5432/tcp | head -n 1 | sed 's/.*://')
[[ "$PORTA" =~ ^[0-9]+$ ]] || { echo "✗ não achei a porta do banco local $DB" >&2; exit 1; }
# Sempre 127.0.0.1: este teste grava, e nunca pode apontar para fora da máquina.
export DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:$PORTA/postgres"
# shellcheck source=/dev/null
. scripts/pg-sem-senha.sh
P=supabase/operacao/contas-de-teste
TMP=$(mktemp -d)

falha() { echo "  ✗ $1" >&2; exit 1; }
ok() { echo "  ✓ $1"; }
sql() { psql_url "$DATABASE_URL" -X -q -tA -v ON_ERROR_STOP=1 "$@"; }
igual() { [ "$2" = "$3" ] || falha "$1: esperado '$3', veio '$2'"; ok "$1"; }

FIM=$(python3 -c 'import secrets; print(secrets.token_hex(5))')
limpar() {
  local codigo=$?
  trap - EXIT
  rm -rf "$TMP"
  # Se o teste morrer no meio, o lote inteiro sai da lista, e não só as contas fictícias.
  if [ -n "${marcado_em:-}" ]; then
    sql -c "delete from privado.conta_equipe where criado_em = '$marcado_em'::timestamptz;" >/dev/null || codigo=1
  fi
  sql -c "
    begin;
    set local privado.retencao = 'on';
    delete from public.despacho where vaga_id in (select id from public.vaga where local = 'Local $FIM');
    delete from public.posicao where vaga_id in (select id from public.vaga where local = 'Local $FIM');
    delete from public.vaga where local = 'Local $FIM';
    delete from public.usuario where email::text like '%$FIM%';
    commit;" >/dev/null || codigo=1
  exit "$codigo"
}
trap limpar EXIT

# Uma conta fictícia por caminho da regra, e três de verdade que não podem ser pegas.
sql -c "
  insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em)
  select gen_random_uuid(), p::public.perfil_conta, n, e, '1990-01-01', '2026-09-22', now(), c
    from (values
      ('profissional', 'Antiga Fixa',            'antiga-$FIM@frila.test',    timestamptz '2026-11-01 12:00-03'),
      ('profissional', 'Lista Email',            'Lis.ta+x$FIM@gmail.com',    now()),
      ('profissional', 'Lísta Nome $FIM Silva',  'nome-$FIM@frila.test',      now()),
      ('contratante',  'Casa Antiga',            'casa-antiga-$FIM@frila.test', now()),
      ('profissional', 'Pessoa Verdadeira',      'verdade-$FIM@frila.test',   now()),
      ('profissional', 'Lista Outra Pessoa',     'listax$FIM@gmail.com',      now()),
      ('contratante',  'Casa Verdadeira',        'casa-verdade-$FIM@frila.test', now())
    ) f(p, n, e, c);
  insert into public.vaga (estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, valor_centavos, posicoes,
                           inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo,
                           estado, chave_cliente, publicado_por, publicado_em)
  select (select id from public.estabelecimento order by id limit 1), (select id from public.funcao order by id limit 1),
         now() + interval '2 days', now() + interval '2 days 6 hours', 'Local $FIM',
         'POINT(-47.8825 -15.7942)'::extensions.geography, 15000, 1, true, false, false, 'Gerente', 'urgencia',
         'cancelada', gen_random_uuid(), u.id,
         case when u.nome = 'Casa Antiga' then timestamptz '2026-12-16 23:59-03' else timestamptz '2026-12-17 00:01-03' end
    from public.usuario u where u.email::text like 'casa-%$FIM%';" >/dev/null
printf '# comentário\nlista@gmail.com\nnome: Lista Nome %s\n' "$FIM" > "$TMP/time.txt"
export FRILA_CONTAS_DO_TIME="$TMP/time.txt"

echo "▸ 1. conferir.sql"
psql_url "$DATABASE_URL" -X -f $P/conferir.sql > "$TMP/antes"
faltam=$(grep -A 2 'faltam_marcar' "$TMP/antes" | tail -n 1 | tr -d ' ')
[[ "$faltam" =~ ^[0-9]+$ ]] || falha "conferir.sql não disse quantas faltam"
ok "conferir.sql achou $faltam conta(s) por marcar"
! grep -q "$FIM" "$TMP/antes" || falha "conferir.sql mostrou dado de conta"
ok "conferir.sql não mostra dado de conta"

echo "▸ 2. aplicar.sql recusa sem gravar"
lista_antes=$(sql -c "select md5(coalesce(string_agg(usuario_id::text || criado_em::text, ',' order by usuario_id), '')) from privado.conta_equipe")
recusa() { # recusa <nome> <pedaço do erro> <comando...>
  local nome=$1 erro=$2
  shift 2
  if "$@" > "$TMP/saida" 2>&1; then falha "$nome: devia ter recusado"; fi
  grep -q "$erro" "$TMP/saida" || falha "$nome: erro diferente do esperado: $(head -c 300 "$TMP/saida")"
  igual "$nome" "$(sql -c "select md5(coalesce(string_agg(usuario_id::text || criado_em::text, ',' order by usuario_id), '')) from privado.conta_equipe")" "$lista_antes"
}
recusa "número errado" "a regra achou" psql_url "$DATABASE_URL" -X -v esperadas=$((faltam + 1)) -f $P/aplicar.sql
recusa "sem o número" "passe -v esperadas" psql_url "$DATABASE_URL" -X -f $P/aplicar.sql
sem_lista() { FRILA_CONTAS_DO_TIME='' psql_url "$DATABASE_URL" -X -v esperadas="$faltam" -f $P/aplicar.sql; }
recusa "sem a lista do time" "não aponta para a lista" sem_lista

echo "▸ 3. a página antes de marcar"
./scripts/gerar-painel.sh -o "$TMP/antes.html" 2> "$TMP/conf"
grep -q "Contas de teste que faltam marcar: $faltam\$" "$TMP/conf" || falha "a página não conta as mesmas $faltam pendentes"
grep -q 'ainda fora da lista da equipe' "$TMP/antes.html" || falha "a página não avisa das pendentes"
ok "a página avisa das $faltam pendentes"

echo "▸ 4. aplicar.sql marca só o que a regra achou"
psql_url "$DATABASE_URL" -X -v esperadas="$faltam" -f $P/aplicar.sql > "$TMP/aplicado"
marcado_em=$(grep -Eo '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z' "$TMP/aplicado" | tail -n 1)
[ -n "$marcado_em" ] || falha "aplicar.sql não mostrou o marcado_em"
igual "marcadas: a antiga, a casa antiga e as duas da lista; as três de verdade não" \
  "$(sql -c "select string_agg(replace(u.nome, ' $FIM', ''), '|' order by u.nome collate \"C\") from public.usuario u join privado.conta_equipe ce on ce.usuario_id = u.id where u.email::text like '%$FIM%'")" \
  "Antiga Fixa|Casa Antiga|Lista Email|Lísta Nome Silva"
psql_url "$DATABASE_URL" -X -f $P/conferir.sql > "$TMP/depois"
igual "conferir.sql: não falta nenhuma" "$(grep -A 2 'faltam_marcar' "$TMP/depois" | tail -n 1 | tr -d ' ')" 0

echo "▸ 5. a página depois de marcar"
./scripts/gerar-painel.sh -o "$TMP/depois.html" 2> "$TMP/conf"
grep -q 'Contas de teste que faltam marcar: 0$' "$TMP/conf" || falha "a página ainda vê conta pendente"
if grep -q 'ainda fora da lista da equipe' "$TMP/depois.html"; then falha "a página ainda avisa de pendentes"; fi
ok "a página não avisa mais"
cartao() { grep -Eo "<b>[0-9]+</b><span>$2" "$1" | grep -Eo '[0-9]+' | head -n 1; }
igual "marcar não muda o número de profissionais de verdade" \
  "$(cartao "$TMP/depois.html" 'profissionais de verdade')" "$(cartao "$TMP/antes.html" 'profissionais de verdade')"
grep -q 'Dados lidos do banco local ou de teste em <b>[0-9/]* às [0-9:]*</b>' "$TMP/depois.html" || falha "sem a data dos dados no topo"
ok "a data dos dados está no topo"
if grep -qi 'piloto' "$TMP/depois.html"; then falha "o rótulo antigo voltou"; fi
ok "sem o rótulo antigo"
if grep -Eq "$FIM|@[a-z]+[.]|[0-9a-f]{8}-[0-9a-f]{4}-" "$TMP/depois.html"; then falha "a página tem dado de conta"; fi
sql -c "select nome from public.estabelecimento" > "$TMP/casas"
if grep -F -q -f "$TMP/casas" "$TMP/depois.html"; then falha "a página tem nome de casa"; fi
ok "a página não tem nome, e-mail nem identificador"

echo "▸ 6. a conferência derruba a página quando a visão diverge"
sql -c "begin;
  create or replace view metrica.eventos_app_por_dia as
    select current_date as dia, 'app_aberto'::text as evento, 987654321::bigint as total;
  commit;"
devolver_visao() {
  awk '/^create or replace view metrica.eventos_app_por_dia/,/;$/' supabase/migrations/20260930180000_telemetria_evento_app.sql \
    | psql_url "$DATABASE_URL" -X -q -v ON_ERROR_STOP=1 -f - >/dev/null
}
if ./scripts/gerar-painel.sh -o "$TMP/errada.html" 2> "$TMP/conf"; then devolver_visao; falha "gerou com a visão errada"; fi
devolver_visao
[ ! -e "$TMP/errada.html" ] || falha "deixou uma página errada no disco"
grep -q '✗ Passos de uso' "$TMP/conf" || falha "não disse qual total divergiu"
ok "visão divergente: erro, e nenhuma página"
./scripts/gerar-painel.sh --teste 2>/dev/null || falha "a visão não voltou"
ok "visão devolvida"

echo "▸ 7. --real não grava onde o git enxerga"
printf 'postgresql://ninguem@127.0.0.1:1/nada\n' > "$TMP/url"
if FRILA_PROD_DB_URL_FILE="$TMP/url" ./scripts/gerar-painel.sh --real -o docs/ > "$TMP/saida" 2>&1; then falha "aceitou docs/"; fi
grep -q 'não é ignorada pelo git' "$TMP/saida" || falha "recusou docs/ por outro motivo"
if FRILA_PROD_DB_URL_FILE="$TMP/url" ./scripts/gerar-painel.sh --real > "$TMP/saida" 2>&1; then falha "aceitou sem -o"; fi
grep -q 'precisa de -o' "$TMP/saida" || falha "recusou a falta do -o por outro motivo"
ok "recusa pasta do repositório e recusa a tela"

echo "▸ 8. voltar.sql"
if psql_url "$DATABASE_URL" -X -v marcado_em="$marcado_em" -v esperadas=$((faltam + 1)) -f $P/voltar.sql > "$TMP/saida" 2>&1
then falha "voltar.sql aceitou número errado"; fi
grep -q 'o lote tem' "$TMP/saida" || falha "voltar.sql recusou por outro motivo"
psql_url "$DATABASE_URL" -X -v marcado_em="$marcado_em" -v esperadas="$faltam" -f $P/voltar.sql >/dev/null
igual "a lista da equipe voltou a ser a de antes" \
  "$(sql -c "select md5(coalesce(string_agg(usuario_id::text || criado_em::text, ',' order by usuario_id), '')) from privado.conta_equipe")" "$lista_antes"

echo "✓ Contas de teste e página semanal: tudo passou."
