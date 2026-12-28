# shellcheck shell=bash disable=SC2154 # `tmp` vem de quem dá o source
# Comum a restauracao-real.sh e restaurar-em-destino.sh. Para dar `source`; não roda sozinho. Quem chama define `tmp` (pasta
# 0700) e as funções rc_restore [args do pg_restore] e rc_sql <sql>, as duas com o erro em $tmp/erro, e rc_esquema (o SQL de
# estrutura da cópia). O texto de erro pode trazer linhas da cópia: nunca é mostrado, só a classe.
classe_do_erro() {
  local par
  for par in 'violates check constraint|uma linha não passa numa trava check' 'violates foreign key constraint|chave estrangeira sem a linha apontada' \
             'violates unique constraint|valor repetido numa chave única' 'violates not-null constraint|campo obrigatório vazio' \
             'permission denied|falta permissão no destino' 'already exists|o destino já tem o objeto (não está vazio)' \
             'does not exist|falta um objeto ou um papel no destino' 'No space left|sem espaço em disco' 'connection to server|não conectei ao destino'; do
    if grep -qF "${par%%|*}" "$1"; then echo "${par#*|}"; return; fi
  done
  echo "erro não classificado"
}
sem_o_texto() { echo "ERRO: $1: $(classe_do_erro "$tmp/erro"). O texto do erro não é mostrado, porque pode trazer dados da cópia." >&2; }

# esquema.tabela da tabela chamada $1 que tem a trava check $2 (as duas juntas); nada se não houver exatamente uma.
tabela_da_trava() {
  rc_esquema | awk -v t="$1" -v c="$2" '
    /^CREATE (UNLOGGED )?TABLE [^ ]+ \($/ { atual = $(NF-1) } /^ALTER TABLE / { atual = $NF } /^\)/ { atual = "" }
    ($1 == "CONSTRAINT" && $2 == c && $3 == "CHECK") || ($1 == "ADD" && $2 == "CONSTRAINT" && $3 == c && $4 == "CHECK") {
      nome = atual; gsub(/"/, "", nome); split(nome, p, "."); if (p[2] == t && !(nome in visto)) { visto[nome] = 1; n++; ultimo = nome } }
    END { if (n == 1) print ultimo }'
}
restaurar_copia() {
  local linha tabela trava alvo
  rc_restore "$@" && return 0
  sem_o_texto "pg_restore falhou"
  # Só nomes, tirados da linha de erro do próprio pg_restore e conferidos contra a estrutura da cópia.
  linha=$(grep -m1 -E '^pg_restore: error: COPY failed for table "[a-z_0-9]+": ERROR:  new row for relation "[a-z_0-9]+" violates check constraint "[a-z_0-9]+"$' "$tmp/erro") || exit 1
  tabela=$(cut -d'"' -f4 <<<"$linha"); trava=$(cut -d'"' -f6 <<<"$linha")
  alvo=$(tabela_da_trava "$tabela" "$trava")
  if [ -n "$alvo" ]; then
    echo "Uma linha da cópia não passa na trava $trava, da tabela $alvo. Leia docs/BackupDoProd.md." >&2
    if [ -z "${escrito:-}" ]; then
      echo "Nada foi restaurado. Se for o caso, rode de novo com SEM_TRAVA=\"$alvo:$trava\"" >&2
    else
      echo "A estrutura já foi gravada: DESCARTE este destino, crie outro e, se for o caso, rode com SEM_TRAVA=\"$SEM_TRAVA $alvo:$trava\"" >&2
    fi
  elif [ -n "${escrito:-}" ]; then
    echo "A estrutura já foi gravada: descarte este destino antes de tentar de novo." >&2
  fi
  exit 1
}
# Uma transação só; com SEM_TRAVA="esquema.tabela:trava …", três seções, sem essas travas enquanto os dados entram.
restaurar_com_travas() {
  local item tabela trava alvo definicao recriar="" travas
  if [ -z "${SEM_TRAVA:-}" ]; then restaurar_copia; return; fi
  restaurar_copia --section=pre-data
  escrito=1   # daqui em diante o destino tem a estrutura: qualquer falha pede outro destino
  read -r -a travas <<<"$SEM_TRAVA"   # separa por espaço, sem expandir * nem ?
  for item in "${travas[@]}"; do
    tabela=${item%%:*}; trava=${item#*:}
    [[ "$tabela" =~ ^[a-z_0-9]+\.[a-z_0-9]+$ && "$trava" =~ ^[a-z_0-9]+$ ]] || { echo "ERRO: SEM_TRAVA pede esquema.tabela:trava" >&2; exit 2; }
    alvo="\"${tabela%%.*}\".\"${tabela#*.}\""
    definicao=$(rc_sql "select pg_get_constraintdef(oid) from pg_constraint where contype = 'c' and conrelid = to_regclass('$alvo') and conname = '$trava'") \
      || { sem_o_texto "não li a trava"; exit 1; }
    [ -n "$definicao" ] || { echo "ERRO: não há a trava check $trava em $tabela" >&2; exit 1; }
    rc_sql "alter table $alvo drop constraint \"$trava\"" >/dev/null || { sem_o_texto "não tirei a trava"; exit 1; }
    recriar+="alter table $alvo add constraint \"$trava\" ${definicao% NOT VALID} not valid;"
  done
  restaurar_copia --section=data
  restaurar_copia --section=post-data
  rc_sql "$recriar" >/dev/null || { sem_o_texto "não recriei a trava"; exit 1; }
  echo "travas recriadas sem conferir as linhas que já vieram (not valid): $SEM_TRAVA"
}
