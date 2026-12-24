#!/usr/bin/env bash
# Prova a página semanal de números e a regra que deixa as contas de teste fora dela:
# supabase/operacao/contas-de-teste/*.sql, scripts/gerar-painel.sh, .sql e gerar_painel.py.
#
# As contas fictícias entram e saem na mesma transação, desfeita no fim: nada delas fica no banco. O passo 4 troca uma
# visão por alguns segundos e a devolve, por isso só roda em banco local. Precisa do psql na máquina (o cat dos
# arquivos .sql acontece nela, não no contêiner). Chamado pelo scripts/teste-operacao-sql.sh, que a CI roda.
#
# Uso: ./scripts/teste-contas-de-teste.sh
#      DB_CONTAINER=supabase_db_outro ./scripts/teste-contas-de-teste.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DB=${DB_CONTAINER:-supabase_db_frila-backend}
PORTA=$(docker port "$DB" 5432/tcp | sed -n '1s/.*://p')
[[ "$PORTA" =~ ^[0-9]+$ ]] || { echo "✗ não achei a porta do banco local $DB" >&2; exit 1; }
# Sempre 127.0.0.1: este teste mexe numa visão, e nunca pode apontar para fora da máquina.
export DATABASE_URL="postgresql://postgres:postgres@127.0.0.1:$PORTA/postgres"
# shellcheck source=/dev/null
. scripts/pg-sem-senha.sh
P=supabase/operacao/contas-de-teste
TMP=$(mktemp -d)
VISAO_TROCADA=0

falha() { echo "  ✗ $1" >&2; exit 1; }
ok() { echo "  ✓ $1"; }
sql() { psql_url "$DATABASE_URL" -X -q -tA -v ON_ERROR_STOP=1 "$@"; }
igual() { [ "$2" = "$3" ] || falha "$1: esperado '$3', veio '$2'"; ok "$1"; }

devolver_visao() {
  awk '/^create or replace view metrica.eventos_app_por_dia/,/;$/' \
    supabase/migrations/20260930180000_telemetria_evento_app.sql | sql -f - >/dev/null
  VISAO_TROCADA=0
}
limpar() {
  local codigo=$?
  trap - EXIT
  [ "$VISAO_TROCADA" -eq 0 ] || devolver_visao || codigo=1
  rm -rf "$TMP"
  exit "$codigo"
}
trap limpar EXIT

printf '# comentário\nlista@gmail.com\nnome: Lista Nome\nnome:\n' > "$TMP/time.txt"
export FRILA_CONTAS_DO_TIME="$TMP/time.txt"

echo "▸ 1. a regra pega as contas de teste e deixa as de verdade"
# Um par por limite: a conta do lado de dentro e a do lado de fora.
sql -f - > "$TMP/pegas" <<'SQL'
\set regra `cat supabase/operacao/contas-de-teste/regra.sql`
\set lista `grep -v '^#' "$FRILA_CONTAS_DO_TIME" | tr '\n' ';'`
begin;
set local session_replication_role = replica;
create temp table f on commit drop as
select *, gen_random_uuid() as id from (values
  ('sai: antes do corte',          'profissional', 'Fulana A',           'a@frila.test',        timestamptz '2026-11-03 23:59-03', null::interval),
  ('fica: depois do corte',        'profissional', 'Fulana B',           'b@frila.test',        timestamptz '2026-11-04 00:01-03', null),
  ('sai: vaga antes do corte',     'contratante',  'Fulana C',           'c@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('fica: vaga depois do corte',   'contratante',  'Fulana D',           'd@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('sai: casa antes do corte',     'contratante',  'Fulana E',           'e@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('fica: casa depois do corte',   'contratante',  'Fulana F',           'f@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('sai: e-mail da lista',         'profissional', 'Fulana G',           'Lis.ta+x@gmail.com',  timestamptz '2026-12-20 12:00-03', null),
  ('fica: e-mail parecido',        'profissional', 'Fulana H',           'listax@gmail.com',    timestamptz '2026-12-20 12:00-03', null),
  ('sai: nome da lista',           'profissional', 'Lísta da Nome',      'i@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('fica: só o primeiro nome',     'profissional', 'Lista Outra',        'j@frila.test',        timestamptz '2026-12-20 12:00-03', null),
  ('sai: excluída em 15 minutos',  'profissional', 'Fulana K',           'k@frila.test',        timestamptz '2026-12-20 12:00-03', interval '15 minutes'),
  ('fica: excluída em 16 minutos', 'profissional', 'Fulana L',           'l@frila.test',        timestamptz '2026-12-20 12:00-03', interval '16 minutes'),
  ('fica: candidata na vaga do time', 'profissional', 'Fulana M',        'm@frila.test',        timestamptz '2026-12-20 12:00-03', null)
) x(caso, perfil, nome, email, criada, durou);
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em, estado, anonimizado_em)
select id, perfil::public.perfil_conta, nome, email, '1990-01-01', '2026-09-22', criada, criada,
       (case when durou is null then 'ativa' else 'anonimizada' end)::public.estado_conta, criada + durou from f;
insert into public.membro_estabelecimento (id, estabelecimento_id, usuario_id, papel, criado_em)
select gen_random_uuid(), (select id from public.estabelecimento order by id limit 1), id, 'operador',
       case when caso like 'sai:%' then timestamptz '2026-12-16 23:59-03' else timestamptz '2026-12-17 00:01-03' end
  from f where caso like '%: casa %';
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, ponto_publico, mostra_endereco,
                         valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado,
                         chave_cliente, publicado_por, publicado_em)
select gen_random_uuid(), (select id from public.estabelecimento order by id limit 1),
       (select id from public.funcao order by id limit 1), now(), now() + interval '6 hours', 'Local da regra',
       'POINT(-47.8825 -15.7942)'::extensions.geography,
       'POINT(-47.8825 -15.7942)'::extensions.geography, true, 15000, 1, true, false, false, 'Gerente', 'urgencia',
       'encerrada', gen_random_uuid(), id,
       case when caso like 'sai:%' then timestamptz '2026-12-16 23:59-03' else timestamptz '2026-12-17 00:01-03' end
  from f where caso like '%: vaga %';
with prof as (
  insert into public.profissional (id, usuario_id) select gen_random_uuid(), id from f where caso like 'fica: candidata%'
  returning id
), pos as (
  insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, falta, inicio_em, fim_em)
  select gen_random_uuid(), v.id, 'cumprida', prof.id, now(), false, now(), now() + interval '6 hours'
    from prof cross join public.vaga v join f on f.id = v.publicado_por where f.caso = 'sai: vaga antes do corte'
  returning id, profissional_id
)
insert into public.candidatura (id, posicao_id, profissional_id, estado)
select gen_random_uuid(), id, profissional_id, 'aceita' from pos;
with regra as (:regra)
select caso || case when id in (select usuario_id from regra) then ' = saiu' else ' = ficou' end from f order by caso collate "C";
rollback;
SQL
[ "$(wc -l < "$TMP/pegas" | tr -d ' ')" = 13 ] || falha "esperava 13 casos: $(cat "$TMP/pegas")"
erradas=$(grep -v -E '^(sai: .* = saiu|fica: .* = ficou)$' "$TMP/pegas" || true)
[ -z "$erradas" ] || falha "a regra errou: $erradas"
while IFS= read -r linha; do ok "$linha"; done < "$TMP/pegas"

echo "▸ 2. cada pergunta num cenário de resultado conhecido"
{
  echo "\\set regra \`cat $P/regra.sql\`"
  echo "\\set lista 'cenario-time@frila.test'"
  echo "begin;"
  cat scripts/fixtures/cenario-numeros-da-semana.sql
  # O corpo do gerar-painel.sql, sem a transação dele: aqui quem abre e desfaz é o teste.
  sed -e '/^begin transaction/d' -e '/^rollback;/d' scripts/gerar-painel.sql
  echo "rollback;"
} | sql -f - > "$TMP/cenario.json"
python3 - "$TMP/cenario.json" <<'PY'
import json
import sys

d = json.load(open(sys.argv[1]))
ESPERADO = {
    "topo: profissionais, contratantes e casas de verdade": (
        [d["profissionais"], d["contratantes"], d["casas"]], [3, 2, 2]),
    "fora pela regra: a do time e a de 10 minutos": (d["marcas"]["pela_regra"], 2),
    "1. profissionais: ativas, chegaram, usaram, voltaram, excluíram": (
        [d["p1"]["profissional"][k] for k in ("ativas", "chegaram", "usaram", "voltaram", "excluiram")], [3, 1, 2, 2, 1]),
    "1. contratantes": (
        [d["p1"]["contratante"][k] for k in ("ativas", "chegaram", "usaram", "voltaram", "excluiram")], [2, 0, 1, 1, 0]),
    "2. prontos para receber vaga": (d["p2"], {
        "profissionais": 3, "com_perfil": 3, "com_ponto": 2, "com_funcao": 2, "com_horario": 1, "prontos": 1,
        "prontos_com_aparelho": 1, "aceitam_chamadas": 1}),
    "2. função com menos de 5 prontos não aparece": (d["p2_funcoes"], []),
    "3. onde o profissional para": (d["p3"], {"abriram": 2, "viram_vaga": 1, "abriram_detalhe": 1, "candidataram": 1}),
    "4. urgência": (d["p4"]["urgencia"], {
        "modo": "urgencia", "vagas": 1, "sem_candidato": 0, "com_confirmado": 1, "posicoes": 2, "preenchidas": 1,
        "horas": 2.0}),
    "4. seleção": (d["p4"]["selecao"], {
        "modo": "selecao", "vagas": 1, "sem_candidato": 1, "com_confirmado": 0, "posicoes": 1, "preenchidas": 0,
        "horas": None}),
    "5. da chamada ao turno": (d["p5"], {
        "chamadas": 3, "combinadas": 1, "recusadas": 1, "sem_resposta": 1, "feitas": 0, "trabalhos": 1,
        "trabalhos_com_aceite": 1}),
    "6. vaga publicada": (d["p6"]["publicacao"], {
        "origem": "publicacao", "combinados": 2, "feitos": 1, "sem_comprovacao": 0, "faltas": 1, "cancelados": 0}),
    "6. chamada direta": (d["p6"]["chamada_direta"], {
        "origem": "chamada_direta", "combinados": 1, "feitos": 0, "sem_comprovacao": 1, "faltas": 0, "cancelados": 0}),
    "7. casas que pedem e que voltam": (d["p7"], {
        "casas": 2, "ja_pediram": 1, "pediram_na_semana": 1, "tiveram_turno": 1, "voltaram": 1}),
    "7. respostas": (d["p7_respostas"], {"casa_total": 1, "casa_sim": 1, "prof_total": 1, "prof_sim": 0}),
    "passos de uso: pessoas e vezes": (
        {p["evento"]: [p["pessoas"], p["vezes"]] for p in d["passos"]},
        {"app_aberto": [2, 3], "vaga_vista": [1, 1], "vaga_detalhe_aberto": [1, 1], "candidatura_enviada": [1, 1],
         "cadastro_concluido": [1, 1]}),
    "desde o começo": (d["desde_o_comeco"], {"vagas_e_chamadas": 4, "candidaturas": 2, "combinados": 4, "feitos": 2}),
}
erros = 0
for nome, (veio, esperado) in ESPERADO.items():
    if veio == esperado:
        print(f"  ✓ {nome}")
    else:
        erros += 1
        print(f"  ✗ {nome}: esperado {esperado}, veio {veio}", file=sys.stderr)
sys.exit(1 if erros else 0)
PY
python3 scripts/gerar_painel.py "$(cat "$TMP/cenario.json")" "cenário" > "$TMP/cenario.html" 2>/dev/null \
  || falha "a conferência não bateu no cenário"
ok "os totais das visões batem no cenário"

echo "▸ 3. a página do banco local"
./scripts/gerar-painel.sh -o "$TMP/pagina.html" 2> "$TMP/conf"
psql_url "$DATABASE_URL" -X -f $P/conferir.sql > "$TMP/conferir"
topo=$(sed -n 's/.*<b>\([0-9]*\)<\/b><span>profissionais de verdade.*/\1/p' "$TMP/pagina.html")
igual "conferir.sql e a página dão o mesmo número de profissionais de verdade" \
  "$(awk -F'|' '$1 ~ /^ profissional/ && NF == 6 {gsub(/ /, "", $6); print $6}' "$TMP/conferir")" "$topo"
grep -q 'Dados lidos do banco local ou de teste em <b>[0-9/]* às [0-9:]*</b>' "$TMP/pagina.html" || falha "sem a data dos dados no topo"
ok "a data dos dados está no topo"
if grep -qi 'piloto' "$TMP/pagina.html"; then falha "o rótulo antigo voltou"; fi
ok "sem o rótulo antigo"
grep -q 'ficam fora desta página pela regra' "$TMP/pagina.html" || falha "não diz quantas contas ficam fora"
grep -q 'Inclui contas de teste. Os números de cima não passam por esta conferência.' "$TMP/pagina.html" \
  || falha "o quadro de conferência não avisa que inclui contas de teste"
ok "avisa das contas de teste no topo e na conferência"
# Nome vazio ou curto casaria com qualquer texto da página.
sql -c "select nome from public.estabelecimento where length(btrim(nome)) >= 5
        union select nome from public.usuario where length(btrim(nome)) >= 5 and estado <> 'anonimizada'" > "$TMP/nomes"
[ -s "$TMP/nomes" ] || falha "o banco local não tem nomes para procurar"
for arquivo in pagina.html conferir; do
  if grep -Eq '@[a-z]+[.]|[0-9a-f]{8}-[0-9a-f]{4}-' "$TMP/$arquivo"; then falha "$arquivo tem e-mail ou identificador"; fi
  if grep -F -q -f "$TMP/nomes" "$TMP/$arquivo"; then falha "$arquivo tem nome de pessoa ou de casa"; fi
done
ok "a página e o conferir.sql não têm nome, e-mail nem identificador"

echo "▸ 4. a conferência derruba a página quando a visão diverge"
VISAO_TROCADA=1
sql -c "create or replace view metrica.eventos_app_por_dia as
          select current_date as dia, 'app_aberto'::text as evento, 987654321::bigint as total;"
if ./scripts/gerar-painel.sh -o "$TMP/errada.html" 2> "$TMP/conf"; then falha "gerou com a visão errada"; fi
devolver_visao
[ ! -e "$TMP/errada.html" ] || falha "deixou uma página errada no disco"
grep -q '✗ Passos de uso' "$TMP/conf" || falha "não disse qual total divergiu"
ok "visão divergente: erro, e nenhuma página"
./scripts/gerar-painel.sh --teste 2>/dev/null || falha "a visão não voltou"
ok "visão devolvida"

echo "▸ 5. --real não grava onde o git enxerga"
printf 'postgresql://ninguem@127.0.0.1:1/nada\n' > "$TMP/url"
if FRILA_PROD_DB_URL_FILE="$TMP/url" ./scripts/gerar-painel.sh --real -o docs/ > "$TMP/saida" 2>&1; then falha "aceitou docs/"; fi
grep -q 'não é ignorada pelo git' "$TMP/saida" || falha "recusou docs/ por outro motivo"
if FRILA_PROD_DB_URL_FILE="$TMP/url" ./scripts/gerar-painel.sh --real > "$TMP/saida" 2>&1; then falha "aceitou sem -o"; fi
grep -q 'precisa de -o' "$TMP/saida" || falha "recusou a falta do -o por outro motivo"
ok "recusa pasta do repositório e recusa a tela"

echo "✓ Página semanal e contas de teste: tudo passou."
