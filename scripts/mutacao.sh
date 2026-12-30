#!/usr/bin/env bash
# Prova que os testes cobrem as regras do banco, em vez de apenas rodarem ao lado delas.
#
# Uma suíte verde não diz nada sobre o que ela protege. Este script derruba cada
# `CHECK`, cada `EXCLUDE`, cada restrição de unicidade e cada trigger do esquema, um por
# vez, roda o pgTAP e exige que ele fique **vermelho**. Regra que sobrevive à própria
# remoção sem nenhum teste reclamar é regra que a próxima refatoração remove de graça.
#
# Escrito depois de uma revisão medir que 11 de 31 restrições estavam nessa situação.
#
# Quatro defesas contra o próprio script mentir, porque agora ele é um portão de CI e o
# time vai parar de conferir à mão:
#
#   1. **Linha de base.** A suíte tem que estar verde antes de mutar. Sem isso, uma
#      suíte quebrada por motivo alheio faz tudo parecer coberto.
#   2. **Identidade, não código de saída.** Não basta a suíte ficar vermelha: o
#      arquivo de teste que falha tem que ser diferente dos que já falhavam. Um
#      `exit 1` por qualquer motivo não conta como detecção. No modo rápido, o teste
#      candidato só é aceito se passar sozinho sem mutação (linha de base individual).
#   3. **Restauração obrigatória.** Se a regra não voltar, o script aborta em vez de
#      seguir mutando um banco já mutilado — modo de falha observado em revisão.
#   4. **Devolução no caminho interrompido.** Entre derrubar e restaurar há uma suíte
#      inteira, que leva minutos. `Ctrl-C`, `SIGTERM` ou timeout de CI nesse intervalo
#      deixavam o esquema sem o objeto, em silêncio e sem registro de qual era.
#
# O placar tem DOIS baldes de cobertura, e isso é deliberado: há alvo cuja única
# asserção possível é de catálogo, porque nenhum dado o viola. Contá-lo junto com os
# outros faria o número dizer "comportamento coberto" sobre regra que nenhuma asserção de
# comportamento vigia — o mesmo pecado, com um total por cima. A lista `estruturais`
# declara quais são, e cita onde o comportamento de cada regra é testado.
#
# E o total de alvos é impresso, por categoria, antes da primeira mutação. Até aqui o
# número não existia em nenhuma linha da saída: só a soma implícita de
# cobertas + sem cobertura + não medidas, no fim. Regra nova em categoria que ninguém
# varre só se denuncia por um total que não sobe, e um total que não se lê não denuncia
# nada.
#
# Fora do GitHub Actions, informe o banco em DB_CONTAINER e use o Docker deste computador; sem isso o script recusa antes de
# tocar no banco.
#
# Uso:  ./scripts/mutacao.sh                      modo rápido (mapa de matadores)
#       ./scripts/mutacao.sh --completo           modo completo (suíte inteira por alvo)
#       ./scripts/mutacao.sh --regravar-mapa      grava scripts/mutacao-matadores.tsv
#       ./scripts/mutacao.sh --forcar             roda mesmo se o decisor mandar pular
#       ./scripts/mutacao.sh checkin_no_raio      só o alvo cujo nome casa com o filtro
#       ./scripts/mutacao.sh --completo --fatia 3/16   só a fatia 3 de 16 (a CI roda as 16)
#
# FATIA. A rodada completa roda a suíte inteira por alvo (~5 min cada na CI, 263 alvos): em
# série leva ~21 h e nunca coube nas 6 h do job (24/11/2026: 68 alvos em 5h26, cancelado).
# `--fatia K/N` mede só os alvos de posição K, K+N, K+2N… da lista (revezamento, para que
# nenhuma fatia pegue só a categoria lenta). Cada fatia é um job da CI, com banco próprio.
# O que o portão afirma não muda: alvo vivo, não medido ou mapa envelhecido reprova a
# fatia onde está, e a lista `estruturais` é conferida contra a lista INTEIRA de alvos em
# toda fatia. `--fatia` não regrava o mapa: uma fatia só enxerga 1/N dele.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || {
  codigo=$?
  printf 'Mutação: etapa=preparação status=falha código=%s (diretório do repositório)\n' "$codigo" >&2
  exit "$codigo"
}

# Fora do GitHub Actions, quem roda diz o banco: o padrão é o contêiner que todas as cópias do repositório compartilham.
if [ -z "${DB_CONTAINER:-}" ] && [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "Sem DB_CONTAINER, este comando mexeria em supabase_db_frila-backend, o banco local compartilhado." >&2
  echo "Diga o banco: DB_CONTAINER=<contêiner> $0 $*" >&2
  exit 2
fi
DB=${DB_CONTAINER:-supabase_db_frila-backend}
[ "${GITHUB_ACTIONS:-}" = true ] || echo "Banco: $DB" >&2
. scripts/lib-banco-local.sh
# Antes de qualquer acesso, inclusive a suíte de base. No GitHub Actions o banco é o da execução.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  banco_local || exit 2
  banco_da_suite "$DB" || exit 2
fi
MAPA="$PWD/scripts/mutacao-matadores.tsv"

modo_completo=0
regravar_mapa=0
forcar_mutacao=0
filtro=""
fatia_k=0
fatia_n=0

while [ $# -gt 0 ]; do
  case "$1" in
    --fatia)
      if [ $# -lt 2 ] || ! [[ "$2" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] ||
         [ "${BASH_REMATCH[1]}" -gt "${BASH_REMATCH[2]}" ]; then
        echo "--fatia pede K/N com 1 <= K <= N (por exemplo 3/16); veio '${2:-}'." >&2
        exit 1
      fi
      fatia_k="${BASH_REMATCH[1]}"
      fatia_n="${BASH_REMATCH[2]}"
      shift 2
      ;;
    --completo)
      modo_completo=1
      shift
      ;;
    --regravar-mapa)
      regravar_mapa=1
      modo_completo=1
      shift
      ;;
    --forcar)
      forcar_mutacao=1
      shift
      ;;
    -*)
      echo "Opção desconhecida: $1" >&2
      exit 1
      ;;
    *)
      if [ -z "$filtro" ]; then
        filtro="$1"
      else
        echo "Argumento extra inesperado: $1" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

if [ "$fatia_n" -gt 0 ] && [ "$regravar_mapa" -eq 1 ]; then
  echo "--fatia não combina com --regravar-mapa: a fatia enxerga 1/$fatia_n dos alvos e" >&2
  echo "regravaria o mapa só com eles, apagando o resto." >&2
  exit 1
fi

# Suíte completa: ~300 s/alvo na CI e baseline local de 219 s (BE #737).
# Damos 2× a referência mais lenta à suíte e um orçamento de suíte a um candidato.
# Decisão/Git só leem metadados locais. Catálogo e DDL são operações SQL pontuais
# sobre o banco de teste. O limite no servidor também cobre um docker exec desconectado.
# Os MUTACAO_TIMEOUT_* são limites por chamada, em segundos inteiros positivos.
limite_suite=${MUTACAO_TIMEOUT_SUITE:-600}
limite_candidato=${MUTACAO_TIMEOUT_CANDIDATO:-300}
limite_metadados=${MUTACAO_TIMEOUT_METADADOS:-30}
limite_catalogo=${MUTACAO_TIMEOUT_CATALOGO:-60}
limite_ddl=${MUTACAO_TIMEOUT_DDL:-90}
for limite in "$limite_suite" "$limite_candidato" "$limite_metadados" "$limite_catalogo" "$limite_ddl"; do
  if ! [[ "$limite" =~ ^[1-9][0-9]*$ ]]; then
    printf 'Mutação: etapa=preparação status=falha código=2 (limite inválido: %s)\n' "$limite" >&2
    exit 2
  fi
done
if ! command -v timeout >/dev/null; then
  echo 'Mutação: etapa=preparação status=falha código=127 (comando timeout ausente)' >&2
  exit 127
fi
temporarios=$(mktemp -d) || {
  codigo=$?
  printf 'Mutação: etapa=preparação status=falha código=%s (mktemp)\n' "$codigo" >&2
  exit "$codigo"
}
saida_etapa="$temporarios/saida"
stderr_etapa="$temporarios/erro"
sinal=0
sinais_recebidos=0
pid_etapa=''
cancelamento_enviado=0
restaurar_pendente=''
restaurar_nome=''
mapa_temporario=''

rodar_etapa() {
  etapa="$1"
  prazo="$2"
  alvo_etapa="$3"
  shift 3
  codigo_etapa=0
  estado_etapa=falha

  # wait sobre filho assíncrono permite ao Bash tratar TERM sem aguardar toda a suíte.
  # A devolução tem seu próprio prazo e deve terminar mesmo se chegar outro sinal.
  if [ "$etapa" != restauração ] && [ "$sinal" -ne 0 ]; then
    # O DROP ainda não foi lançado nesta etapa.
    [ "$etapa" != mutação ] || restaurar_pendente=''
    relatar_interrupcao
    exit "$sinal"
  fi
  cancelamento_enviado=0
  timeout --verbose --kill-after=5 "$prazo" "$@" >"$saida_etapa" 2>"$stderr_etapa" &
  pid_etapa=$!
  interromper_etapa
  local sinais_antes
  while :; do
    sinais_antes=$sinais_recebidos
    codigo_etapa=0
    wait "$pid_etapa" || codigo_etapa=$?
    [ "$sinais_antes" -ne "$sinais_recebidos" ] || break
  done
  pid_etapa=''
  if [ "$etapa" != restauração ] && [ "$sinal" -ne 0 ]; then
    relatar_interrupcao
    exit "$sinal"
  fi

  case "$codigo_etapa" in
    0) estado_etapa=ok ;;
    124) estado_etapa='timeout' ;;
    137)
      # GNU e BSD devolvem 137 na escalada para KILL. Um KILL externo sem aviso
      # do timeout continua sendo tratado como falha de processo.
      if grep -Eq '^timeout: (sending signal (KILL|kill\(9\))|time limit reached)' "$stderr_etapa"; then
        estado_etapa='timeout'
      fi
      ;;
  esac
  return "$codigo_etapa"
}

interromper_etapa() {
  if [ "$sinal" -ne 0 ] && [ -n "$pid_etapa" ] && [ "$etapa" != restauração ] &&
     [ "$cancelamento_enviado" -eq 0 ]; then
    cancelamento_enviado=1
    kill -TERM "$pid_etapa" 2>/dev/null || :
  fi
}

# Chamado pelos traps INT e TERM, inclusive enquanto o pai espera o subprocesso.
# shellcheck disable=SC2329
registrar_sinal() {
  sinal="$1"
  sinais_recebidos=$((sinais_recebidos + 1))
  interromper_etapa
}

relatar_interrupcao() {
  estado_etapa=interrompida
  codigo_etapa=$sinal
  relatar_etapa
}

relatar_etapa() {
  printf 'Mutação: etapa=%s' "$etapa" >&2
  if [ -n "$alvo_etapa" ]; then
    printf ' alvo=%s' "$alvo_etapa" >&2
  fi
  printf ' status=%s código=%s limite=%ss\n' "$estado_etapa" "$codigo_etapa" "$prazo" >&2
}

cauda_etapa() {
  cat "$saida_etapa" "$stderr_etapa" | tail -20 | sed 's/^/    /' >&2
}

# Usamos psql com limite no servidor além do limite do processo no host.
rodar_sql() {
  local etapa_sql="$1" prazo_sql="$2" alvo_sql="$3" limite_sql="$4"
  shift 4
  rodar_etapa "$etapa_sql" "$prazo_sql" "$alvo_sql" \
    docker exec -i -e "PGOPTIONS=-c statement_timeout=${limite_sql}s" "$DB" \
    psql -U postgres -d postgres -v ON_ERROR_STOP=1 "$@" || {
    if grep -q '^ERROR:.*canceling statement due to statement timeout' "$stderr_etapa"; then
      estado_etapa='timeout'
    fi
    return "$codigo_etapa"
  }
}

restaurar_alvo() {
  local comando="$restaurar_pendente"
  restaurar_pendente=''
  if ! rodar_sql restauração "$limite_ddl" "$restaurar_nome" 60 -q -c "$comando"; then
    relatar_etapa
    cauda_etapa
    echo 'RESTAURAÇÃO FALHOU. O estado do objeto ficou incerto. Rode supabase db reset antes de medir novamente.' >&2
    return "$codigo_etapa"
  fi
}

# Chamado pelo trap EXIT.
# shellcheck disable=SC2329
finalizar() {
  local codigo="$1"
  trap - EXIT
  # Receber TERM de novo não cancela a única tentativa de restauração/limpeza.
  trap ':' INT TERM
  if [ -n "$restaurar_pendente" ]; then
    if restaurar_alvo; then
      printf "Objeto devolvido: '%s'.\n" "$restaurar_nome" >&2
    fi
  fi
  rm -rf "$temporarios"
  if [ -n "$mapa_temporario" ]; then
    rm -f "$mapa_temporario"
  fi
  exit "$codigo"
}

trap 'finalizar "$?"' EXIT
trap 'registrar_sinal 130' INT
trap 'registrar_sinal 143' TERM

# Decisão de pular: só o código 10 autoriza. Erro mantém a falha segura preexistente.
if [ "$modo_completo" -eq 0 ] && [ "$forcar_mutacao" -eq 0 ] && [ "$regravar_mapa" -eq 0 ] && [ -z "$filtro" ]; then
  if [ -x "./scripts/deve-rodar-mutacao.sh" ]; then
    rodar_etapa decisão "$limite_metadados" '' ./scripts/deve-rodar-mutacao.sh
    decisao_codigo=$?
    cat "$saida_etapa"
    cat "$stderr_etapa" >&2
    if [ "$decisao_codigo" -eq 10 ]; then
      exit 0
    elif [ "$decisao_codigo" -ne 0 ]; then
      relatar_etapa
      echo "Aviso: decisor de mutação retornou código inesperado ($decisao_codigo). Rodando mutação por segurança." >&2
    fi
  fi
fi

# Nomes dos arquivos de teste que falharam, extraídos de uma saída de `supabase test db`
# lida da entrada padrão, um por linha.
#
# A saída entra por stdin, e não rodando a suíte aqui dentro, de propósito: quem precisa do
# nome já tem a saída da rodada que reprovou, e rodar de novo para descobrir o nome dá a
# resposta de **outra** rodada. Neste repositório isso não é hipótese — há teste que passa
# em banco limpo e cai na segunda passada, depois que os scripts de corrida e de
# demonstração deixam dado atrás.
nomes_falhados() { sed -n 's|.*/supabase/tests/\([0-9a-z_]*\)\.sql.*Failed.*|\1|p;
                           s|^/.*tests/\([0-9a-z_]*\)\.sql .*Dubious.*|\1|p' | sort -u; }

# Preserva o leitor de nomes, mas só aceita vermelho concluído pelo pgTAP.
# Um subprocesso pode escrever o primeiro Dubious e falhar antes de fechar o relatório.
medir_testes() {
  local fase="$1" prazo_testes="$2" alvo_testes="$3"
  shift 3
  quem=''
  if rodar_etapa "$fase" "$prazo_testes" "$alvo_testes" supabase test db "$@"; then
    return 0
  fi
  if [ "$codigo_etapa" -eq 1 ] &&
     grep -Eq '^Result: FAIL[[:space:]]*$' "$saida_etapa" "$stderr_etapa" &&
     ! grep -Eq '(^psql: error:|failed to connect to postgres)' "$saida_etapa" "$stderr_etapa" &&
     quem=$(cat "$saida_etapa" "$stderr_etapa" | nomes_falhados) &&
     [ -n "$quem" ]; then
    return 0
  fi
  relatar_etapa
  cauda_etapa
  exit "$codigo_etapa"
}

# ── Defesa 1: a linha de base ──────────────────────────────────────────────────
#
# A saída é guardada, e não descartada em `/dev/null`. Descartá-la custou caro: em 29/09 a
# suíte ficou vermelha em três branches ao mesmo tempo e este portão dizia apenas "SUÍTE JÁ
# VERMELHA", sem o nome do teste. O passo `pgTAP` do mesmo job passava, então nem o log da
# CI tinha o vermelho em outro lugar — descobrir qual teste era exigiu banco na mão. Um
# portão que sabe que está vermelho e joga fora a única informação que resolve é o mesmo
# pecado que ele existe para pegar.
printf '▸ Linha de base... '
if ! rodar_etapa 'linha de base' "$limite_suite" '' supabase test db; then
  relatar_etapa
  base=$(cat "$saida_etapa" "$stderr_etapa")
  echo "SUÍTE JÁ VERMELHA"
  echo
  vermelhos=$(printf '%s\n' "$base" | nomes_falhados)
  if [ -n "$vermelhos" ]; then
    echo "Vermelho em:"
    printf '%s\n' "$vermelhos" | sed 's/^/    /'
    # O nome do arquivo não basta: um vermelho intermitente não se repete quando alguém o procura.
    # A verificação, o obtido, o esperado e o erro saem da mesma rodada.
    detalhe=$(printf '%s\n' "$base" | grep -E '^(not ok|#[[:space:]]|psql:.*(ERROR|FATAL):|ERROR:)' | head -n 60)
    if [ -n "$detalhe" ]; then
      echo
      echo "O que caiu (até 60 linhas):"
      printf '%s\n' "$detalhe" | sed 's/^/    /'
    fi
  else
    # Sem nome extraído, a suíte provavelmente morreu antes de rodar teste algum — banco
    # fora do ar, migração que não aplica. A cauda crua diz isso; "SUÍTE JÁ VERMELHA"
    # sozinho, não.
    echo "Nenhum arquivo de teste foi nomeado na saída: a suíte pode ter morrido antes de"
    echo "rodar. As últimas 20 linhas:"
    printf '%s\n' "$base" | tail -20 | sed 's/^/    /'
  fi
  echo
  echo "Mutação não diz nada com a suíte quebrada: toda regra pareceria coberta."
  echo "Rode 'supabase test db' e conserte antes."
  exit "$codigo_etapa"
fi
echo "verde ✓"
echo

# ── Carregar mapa de matadores (Mudança 2) ──────────────────────────────────────
mapa_linhas=()
if [ -f "$MAPA" ]; then
  while IFS= read -r l || [ -n "$l" ]; do
    case "$l" in
      "#"*|"") continue ;;
      *) mapa_linhas+=("$l") ;;
    esac
  done < "$MAPA"
elif [ "$modo_completo" -eq 0 ]; then
  echo "Aviso: mapa de matadores '$MAPA' não encontrado. Executando suíte inteira por alvo." >&2
fi

obter_candidatos() {
  local prefixo="$1	$2	"
  local l
  for l in ${mapa_linhas[@]+"${mapa_linhas[@]}"}; do
    case "$l" in
      "$prefixo"*)
        echo "${l#"$prefixo"}"
        return 0
        ;;
    esac
  done
}

tem_no_mapa() {
  local prefixo="$1	$2	"
  local l
  for l in ${mapa_linhas[@]+"${mapa_linhas[@]}"}; do
    case "$l" in
      "$prefixo"*) return 0 ;;
    esac
  done
  return 1
}

# ── Defesa 2 (candidatos): validação da linha de base individual ───────────────
# O candidato só conta como matador se passa SOZINHO sem a mutação.
# Testes que dependem de ordem ou de fixture anterior são descartados antes de qualquer
# mutação e caem na suíte inteira.
candidatos_validos_lista=""
candidatos_invalidos_lista=""

if [ "$modo_completo" -eq 0 ] && [ "${#mapa_linhas[@]}" -gt 0 ]; then
  todos_candidatos=()
  for l in "${mapa_linhas[@]}"; do
    IFS=$'\t' read -r _ m_nome m_testes <<< "$l"
    if [ -z "$filtro" ] || [[ "$m_nome" == *"$filtro"* ]]; then
      for t in $m_testes; do
        case " ${todos_candidatos[*]:-} " in
          *" $t "*) ;;
          *) todos_candidatos+=("$t") ;;
        esac
      done
    fi
  done

  if [ "${#todos_candidatos[@]}" -gt 0 ]; then
    printf '▸ Linha de base individual dos candidatos (%d)... ' "${#todos_candidatos[@]}"
    descartados=0
    for cand in "${todos_candidatos[@]}"; do
      arq="supabase/tests/$cand.sql"
      if [ ! -f "$arq" ]; then
        candidatos_invalidos_lista="$candidatos_invalidos_lista $cand"
        descartados=$((descartados + 1))
      else
        medir_testes 'linha de base individual' "$limite_candidato" "$cand" "$arq"
        if [ -z "$quem" ]; then
          candidatos_validos_lista="$candidatos_validos_lista $cand"
        else
          candidatos_invalidos_lista="$candidatos_invalidos_lista $cand"
          descartados=$((descartados + 1))
        fi
      fi
    done
    if [ "$descartados" -gt 0 ]; then
      echo "verde ✓ ($descartados descartados por falharem sozinhos)"
    else
      echo "verde ✓"
    fi
    echo
  fi
fi

# ── Os alvos: restrições e triggers ────────────────────────────────────────────
alvos=()
adicionar() {
  # Um alvo por linha: a quebra que o banco puser numa expressão vai como \x1f e volta depois de separados os campos, para
  # a restauração ser o texto exato.
  if ! rodar_sql "catálogo ($1)" "$limite_catalogo" '' 45 -tAc "select replace(q.linha, chr(10), chr(31)) from ($2) as q(linha)"; then
    relatar_etapa
    cauda_etapa
    exit "$codigo_etapa"
  fi
  local linha
  while IFS= read -r linha; do
    [ -n "$linha" ] && alvos+=("$linha")
  done < "$saida_etapa"
}

# tipo|rótulo|derrubar|restaurar
#
# `public` **e** `privado`. Até 23/09 só `public` era varrido, e a primeira tabela de
# `privado` com restrição — a lista de termos do filtro da diretriz 1.2 — entrou sem que
# o total de alvos subisse: o verificador continuou dizendo 71 de 71, que é o jeito mais
# convincente de um portão mentir. Regra nova em schema que ninguém varre é regra sem
# cobertura que se apresenta como coberta.
adicionar "restrições" "
  select 'restrição|' || c.conname || '|' ||
         'alter table ' || c.conrelid::regclass || ' drop constraint ' || quote_ident(c.conname) || '|' ||
         'alter table ' || c.conrelid::regclass || ' add constraint ' ||
           quote_ident(c.conname) || ' ' || pg_get_constraintdef(c.oid)
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
   where n.nspname in ('public','privado') and c.contype in ('c','x')
   order by c.conname"

# Restrição de unicidade, em bloco próprio e não junto do `c`/`x` acima.
#
# Nove das dezesseis são o que torna uma RPC idempotente — candidatura por vaga e
# profissional, denúncia por chave do cliente, publicação por chave do cliente, avaliação
# por lado (RN07) — e `usuario_id_perfil` é RN25 inteira. Até aqui nenhuma delas era
# varrida: o filtro era `contype in ('c','x')` e 'u' não aparecia no arquivo.
#
# Bloco separado porque o comando de restauração **não** é o mesmo do `CHECK`:
#
#   · Derrubar uma unique derruba o índice por trás dela, e `add constraint ... UNIQUE
#     (cols)` constrói um índice novo com o nome da constraint. Isso é equivalente aqui
#     e não é equivalente num banco de produção, onde o índice pode ter sido criado
#     `concurrently`. Este portão só roda em banco de teste.
#
#   · Uma chave estrangeira pode depender do índice da unique, e aí o `drop` simples é
#     recusado pelo Postgres — medido em `usuario_id_perfil`, de quem dependem
#     `so_conta_de_profissional` e `so_conta_de_contratante`. Sem `cascade` a unique de
#     RN25 cairia em "não consegui mutar" para sempre, e um balde que não conta é o mesmo
#     pecado do "71 de 71". Com `cascade`, a restauração precisa devolver as três
#     constraints, e as definições das dependentes são colhidas **aqui**, antes do drop:
#     depois do drop elas não existem mais para serem lidas.
#
#   · A restauração vai dentro de `begin; … commit;`. DDL em Postgres é transacional, e
#     medido que `psql -c` com várias instruções reverte tudo se uma falhar. Sem isso um
#     restore de três passos teria dois estados intermediários em que o esquema está pela
#     metade, e a Defesa 3 só enxerga o resultado final.
#
# `cascade` só entra quando **todos** os dependentes são chaves estrangeiras, que são as
# únicas que esta consulta sabe devolver. Se algum dia algo mais depender do índice, a
# contagem não fecha, o `cascade` não é emitido, o `drop` simples é recusado e o alvo sai
# como "não medido" — ruidoso, em vez de um objeto perdido em silêncio.
adicionar "unicidade" "
  select 'unicidade|' || c.conname || '|' ||
         'alter table ' || c.conrelid::regclass || ' drop constraint ' || quote_ident(c.conname) ||
           case when d.todos > 0 and d.todos = d.estrangeiras then ' cascade' else '' end || '|' ||
         'begin; ' ||
         'alter table ' || c.conrelid::regclass || ' add constraint ' ||
           quote_ident(c.conname) || ' ' || pg_get_constraintdef(c.oid) || '; ' ||
         coalesce(d.devolve, '') ||
         'commit;'
    from pg_constraint c
    join pg_class t on t.oid = c.conrelid
    join pg_namespace n on n.oid = t.relnamespace
    left join lateral (
      select count(*) as todos,
             count(*) filter (where f.contype = 'f') as estrangeiras,
             string_agg('alter table ' || f.conrelid::regclass || ' add constraint ' ||
                          quote_ident(f.conname) || ' ' || pg_get_constraintdef(f.oid) || '; ',
                        '' order by f.conname) filter (where f.contype = 'f') as devolve
        from pg_depend p
        left join pg_constraint f
               on f.oid = p.objid and p.classid = 'pg_constraint'::regclass
       where p.refobjid = c.conindid
         and p.refclassid = 'pg_class'::regclass
         and p.deptype = 'n') d on true
   where n.nspname in ('public','privado') and c.contype in ('u'::char)
   order by c.conname"

# Índice único, que **não** é constraint: não tem `contype`, não está em `pg_constraint` e
# por isso estava fora do portão por dois motivos independentes — nem o filtro nem a
# tabela consultada o alcançavam.
#
# Os três da develop são parciais, e a cláusula `where` é a regra inteira:
# `usuario_email_ativo` só vale na conta não anonimizada (RF25 manda anonimizar em vez de
# apagar, e unicidade total trancaria o e-mail de quem encerrou a conta para sempre);
# `notificacao_marca_de_envio` só nos tipos que têm marca de envio; e
# `posicao_uma_reabertura_por_falta` só onde a coluna não é nula. Um restore que montasse
# o `create unique index` à mão perderia o `where` e **apertaria** a regra em silêncio —
# que é pior do que não medir, porque envenena todos os alvos seguintes com um esquema
# que ninguém sabe que mudou. `pg_get_indexdef` devolve a instrução completa, com o
# `where`, e é por isso que ela é o restore.
adicionar "índices" "
  select 'índice|' || i.relname || '|' ||
         'drop index ' || quote_ident(n.nspname) || '.' || quote_ident(i.relname) || '|' ||
         pg_get_indexdef(x.indexrelid)
    from pg_index x
    join pg_class i on i.oid = x.indexrelid
    join pg_class t on t.oid = x.indrelid
    join pg_namespace n on n.oid = t.relnamespace
   where n.nspname in ('public','privado')
     and x.indisunique
     and not exists (select 1 from pg_constraint c where c.conindid = x.indexrelid)
   order by i.relname"

# Trigger não se derruba e se recria de graça — desabilitar basta e é reversível.
adicionar "triggers" "
  select 'trigger|' || t.tgname || '|' ||
         'alter table ' || t.tgrelid::regclass || ' disable trigger ' || quote_ident(t.tgname) || '|' ||
         'alter table ' || t.tgrelid::regclass || ' enable trigger ' || quote_ident(t.tgname)
    from pg_trigger t
    join pg_class c on c.oid = t.tgrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname in ('public','privado') and not t.tgisinternal
   order by t.tgname"

# Política de RLS, por dois caminhos opostos, porque as falhas são opostas.
#
#   **ausente**  — a política some e a tabela fecha. Mata o teste que afirma que alguém
#                  LÊ algo. Pega a política sem nenhuma asserção positiva.
#   **frouxa**   — o `using` vira `true` e a tabela abre inteira. Mata o teste que afirma
#                  que alguém NÃO lê algo. Pega o `using (true)` posto por engano, que a
#                  mutação por ausência não enxerga: toda asserção de "fulano lê o
#                  próprio" continua verdadeira com a tabela escancarada.
#
# A segunda existe porque uma revisão mediu seis políticas que sobreviviam a ela, com a
# suíte verde — e o que passaria era token de push, distância de check-in e valor de
# turno de terceiros.
adicionar "políticas frouxas" "
  select 'frouxa|' || p.polname || '|' ||
         'alter policy ' || quote_ident(p.polname) || ' on ' || p.polrelid::regclass ||
           ' using (true)' || '|' ||
         'alter policy ' || quote_ident(p.polname) || ' on ' || p.polrelid::regclass ||
           ' using (' || pg_get_expr(p.polqual, p.polrelid) || ')'
    from pg_policy p
    join pg_class c on c.oid = p.polrelid
    join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public'
     and p.polqual is not null
     -- A política do catálogo de funções é using(true) por definição: ele é aberto a
     -- quem está logado. Afrouxá-la não muda nada, e cobrá-la seria cobrar um teste
     -- impossível.
     and pg_get_expr(p.polqual, p.polrelid) <> 'true'
   order by p.polname"

adicionar "políticas ausentes" "
  select 'ausente|' || p.polname || '|' ||
         'drop policy ' || quote_ident(p.polname) || ' on ' || p.polrelid::regclass || '|' ||
         'create policy ' || quote_ident(p.polname) || ' on ' || p.polrelid::regclass ||
           ' as ' || case when p.polpermissive then 'permissive' else 'restrictive' end ||
           ' for ' || case p.polcmd when 'r' then 'select' when 'a' then 'insert'
                                    when 'w' then 'update' when 'd' then 'delete'
                                    else 'all' end ||
           ' to ' || coalesce((select string_agg(quote_ident(r.rolname), ', ')
                                  from pg_roles r where r.oid = any (p.polroles)), 'public') ||
           coalesce(' using (' || pg_get_expr(p.polqual, p.polrelid) || ')', '') ||
           coalesce(' with check (' || pg_get_expr(p.polwithcheck, p.polrelid) || ')', '')
     from pg_policy p
     join pg_class c on c.oid = p.polrelid
     join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public'
    order by p.polname"

# ── O total, por categoria ─────────────────────────────────────────────────────
#
# Impresso antes de mutar, e não só somado no fim. O caso de 23/09 é o argumento: a
# primeira tabela de `privado` com restrição entrou sem que o total subisse, o
# verificador continuou dizendo 71 de 71, e ninguém teve de onde desconfiar. Um total que
# aparece é a única asserção que o portão faz sobre a própria cobertura.
echo "Alvos montados: ${#alvos[@]}"
printf '%s\n' ${alvos[@]+"${alvos[@]}"} | cut -d'|' -f1 | sort | uniq -c |
  sort -rn | sed 's/^ */    /'
if [ -n "$filtro" ]; then
  echo
  echo "Filtro '$filtro': só os alvos cujo nome o contém são mutados."
fi
alvos_a_mutar=()
if [ "$fatia_n" -gt 0 ]; then
  i=0
  for alvo in ${alvos[@]+"${alvos[@]}"}; do
    [ $((i % fatia_n)) -eq $((fatia_k - 1)) ] && alvos_a_mutar+=("$alvo")
    i=$((i + 1))
  done
  echo "Fatia $fatia_k/$fatia_n: ${#alvos_a_mutar[@]} de ${#alvos[@]} alvos são mutados nesta rodada."
else
  for alvo in ${alvos[@]+"${alvos[@]}"}; do alvos_a_mutar+=("$alvo"); done
fi
if [ "$modo_completo" -eq 1 ]; then
  echo "Modo completo ativo: executando suíte inteira por alvo."
else
  echo "Modo rápido ativo: testando candidato matador primeiro."
fi
echo

# ── Alvos de cobertura ESTRUTURAL, declarados aqui e em nenhum outro lugar ─────
#
# Dois dos alvos não são violáveis por dado nenhum. A asserção que morre quando eles
# caem é de catálogo — ela afirma que o objeto existe, não que o comportamento dele vale
# — e somar isso ao mesmo balde das outras faria o placar dizer "comportamento coberto"
# sobre uma regra que nenhuma asserção de comportamento vigia.
#
# Isso seria o pecado que este portão existe para pegar, agora com um número por cima:
# "regra sem cobertura que se apresenta como coberta". Daí os dois baldes. O alvo CONTA,
# e continua reprovando o portão se sobreviver; o que muda é que a natureza da cobertura
# dele fica declarada, com nome e razão, em vez de desaparecer dentro de um total.
#
# Entrar nesta lista não é desconto. É a afirmação de que o comportamento está coberto em
# OUTRO lugar, e esse lugar está citado. Quem acrescentar um nome aqui sem a citação está
# usando a lista para o oposto do que ela serve.
estruturais=(
  # `unique (id, perfil)` sobre tabela cuja chave primária é `id`: duas linhas com o
  # mesmo `id` não existem, logo não há insert que a viole. Ela existe para ser o alvo
  # das chaves estrangeiras compostas de RN25, e derrubá-la exige `cascade`, que leva as
  # duas junto — o vermelho que o portão vê vem delas, por 23503, e não da unicidade.
  # Comportamento de RN25 coberto em supabase/tests/010_identidade.sql:36 (o trigger de
  # perfil imutável), :48 e :59 (a chave estrangeira composta, nos dois sentidos) e
  # supabase/tests/050_restricoes_restantes.sql:43 e :51 (o CHECK de coluna, de
  # propósito separado da chave estrangeira).
  usuario_id_perfil

  # `unique (turno_id, autor_id)`: o gatilho `avaliacao_rn07` amarra o autor ao lado — o
  # profissional do turno só escreve `alvo_tipo = 'estabelecimento'`, um membro da casa
  # só escreve 'profissional' — e RN25 proíbe a mesma conta ser as duas partes. Logo
  # (turno, autor) determina o lado, e `um_voto_por_lado` recusa primeiro: toda violação
  # alcançável de uma passa pela outra. Comportamento coberto em
  # supabase/tests/030_turno_e_avaliacao.sql:152 e
  # supabase/tests/180_avaliar_e_perfil_publico.sql:366 (um voto por lado, na tabela),
  # :271 e :278 (409 `avaliacao_ja_registrada`, pela RPC) e :360 (o gatilho recusando
  # quem não é parte do turno).
  avaliacao_turno_id_autor_id_key
)

e_estrutural() {
  local n
  for n in ${estruturais[@]+"${estruturais[@]}"}; do
    [ "$n" = "$1" ] && return 0
  done
  return 1
}

sobreviventes=()
estrutura=()
pulados=()
caiu_na_suite_inteira=()
novos_matadores=()
mapa_desatualizado=()
alvos_novos_fora_do_mapa=()
mortos=0

# ── Aviso de alvo novo do PR fora do mapa de matadores ─────────────────────────
# Só atua em pull_request e no modo rápido, lendo as linhas adicionadas em
# supabase/migrations/ do commit de merge (HEAD^1..HEAD com HEAD^2 presente).
# Falha segura: erro do git ou ausência de merge não altera nem derruba a rodada.
linhas_migracao_adicionadas=''
if [ "${GITHUB_EVENT_NAME:-}" = "pull_request" ] && [ "$modo_completo" -eq 0 ]; then
  if rodar_etapa 'pais do merge' "$limite_metadados" '' git rev-parse --quiet --verify HEAD^2; then
    if rodar_etapa 'diff de migrações' "$limite_metadados" '' \
         git -c core.quotePath=false diff -U0 --no-renames HEAD^1..HEAD -- supabase/migrations/; then
      linhas_migracao_adicionadas=$(
        tr -d '\r' < "$saida_etapa" |
          sed -n '/^+++ /d; s/^+//p' |
          sed 's/--.*//'
      )
    else
      relatar_etapa
    fi
  elif [ "$codigo_etapa" -ne 1 ]; then
    relatar_etapa
  fi
fi

escapar_ere() {
  printf '%s' "$1" | sed 's/[.[*^()+?$\\{|]/\\&/g'
}

alvo_novo_do_pr() {
  local tipo="$1" nome="$2" derrubar="$3"
  [ -z "$linhas_migracao_adicionadas" ] && return 1
  tem_no_mapa "$tipo" "$nome" && return 1

  local nome_re
  nome_re=$(escapar_ere "$nome")
  # Sem -q com pipefail para não disparar SIGPIPE quando o diff for grande.
  if printf '%s\n' "$linhas_migracao_adicionadas" |
     grep -iE "(^|[^[:alnum:]_])${nome_re}($|[^[:alnum:]_])" >/dev/null; then
    return 0
  fi

  if [ "$tipo" = "restrição" ] || [ "$tipo" = "unicidade" ]; then
    local tabela tabela_re schema nome_tab schema_re nome_tab_re
    tabela=${derrubar#alter table }
    tabela=${tabela%% drop constraint *}
    tabela=${tabela//\"/}
    if [[ "$tabela" == *.* ]]; then
      schema=${tabela%%.*}
      nome_tab=${tabela#*.}
      nome_tab_re=$(escapar_ere "$nome_tab")
      if [ "$schema" = "public" ]; then
        tabela_re="(\"?public\"?\\.)?\"?${nome_tab_re}\"?"
      else
        schema_re=$(escapar_ere "$schema")
        tabela_re="\"?${schema_re}\"?\\.\"?${nome_tab_re}\"?"
      fi
    else
      nome_tab_re=$(escapar_ere "$tabela")
      tabela_re="(\"?public\"?\\.)?\"?${nome_tab_re}\"?"
    fi
    if printf '%s\n' "$linhas_migracao_adicionadas" |
       grep -iE "(^|[^[:alnum:]_])(create[[:space:]]+table([[:space:]]+if[[:space:]]+not[[:space:]]+exists)?|alter[[:space:]]+table([[:space:]]+if[[:space:]]+exists)?([[:space:]]+only)?)[[:space:]]+${tabela_re}($|[^[:alnum:]_])" >/dev/null; then
      return 0
    fi
  fi

  return 1
}

# ── Defesas 3 e 4: restauração antes de pontuar, inclusive ao interromper ───────
for alvo in ${alvos_a_mutar[@]+"${alvos_a_mutar[@]}"}; do
  IFS='|' read -r tipo nome derrubar restaurar <<< "$alvo"
  derrubar=${derrubar//$'\x1f'/$'\n'}
  restaurar=${restaurar//$'\x1f'/$'\n'}

  [ -n "$filtro" ] && [[ "$nome" != *"$filtro"* ]] && continue

  printf '  %-9s %-40s ' "$tipo" "$nome"

  # Arma antes do DROP: o servidor pode confirmar a alteração antes de o
  # cliente receber a resposta. Recusa SQL confirmada não exige devolução.
  restaurar_pendente="$restaurar"
  restaurar_nome="$nome"
  if ! rodar_sql mutação "$limite_ddl" "$nome" 60 -q -c "$derrubar"; then
    relatar_etapa
    cauda_etapa
    if { [ "$codigo_etapa" -eq 1 ] || [ "$codigo_etapa" -eq 3 ]; } &&
       grep -q '^ERROR:' "$stderr_etapa"; then
      restaurar_pendente=''
      [ "$estado_etapa" != timeout ] || exit "$codigo_etapa"
      echo "NÃO CONSEGUI MUTAR — não medido"
      pulados+=("$tipo $nome")
      continue
    fi
    exit "$codigo_etapa"
  fi

  quem=''
  usou_suite_inteira=0

  if [ "$modo_completo" -eq 1 ]; then
    medir_testes 'suíte completa' "$limite_suite" "$nome"
    if [ -n "$quem" ] && [ "$regravar_mapa" -eq 0 ]; then
      gravados=$(obter_candidatos "$tipo" "$nome")
      if [ -z "$gravados" ]; then
        mapa_desatualizado+=("$tipo $nome: não consta no mapa de matadores")
      else
        casou=0
        for g in $gravados; do
          for q in $quem; do
            if [ "$g" = "$q" ]; then
              casou=1
              break 2
            fi
          done
        done
        if [ "$casou" -eq 0 ]; then
          matou_txt=$(echo "$quem" | tr '\n' ' ' | sed 's/ $//')
          mapa_desatualizado+=("$tipo $nome: gravado ($gravados), mas morreu por ($matou_txt)")
        fi
      fi
    fi
  else
    # Modo rápido: tentar individualmente os candidatos válidos do mapa (um a um nos dois lados)
    candidatos_nomes=$(obter_candidatos "$tipo" "$nome")
    candidatos_validos=()
    for cand in $candidatos_nomes; do
      case " $candidatos_validos_lista " in
        *" $cand "*)
          candidatos_validos+=("supabase/tests/$cand.sql")
          ;;
      esac
    done

    if [ "${#candidatos_validos[@]}" -gt 0 ]; then
      for cand_arq in "${candidatos_validos[@]}"; do
        medir_testes 'candidato' "$limite_candidato" "$nome ($cand_arq)" "$cand_arq"
        if [ -n "$quem" ]; then
          break
        fi
      done
      if [ -z "$quem" ]; then
        # Candidatos individuais não mataram a mutação — cai na suíte inteira
        usou_suite_inteira=1
        medir_testes 'suíte completa' "$limite_suite" "$nome"
      fi
    else
      # Alvo sem candidatos válidos no mapa — cai na suíte inteira
      usou_suite_inteira=1
      medir_testes 'suíte completa' "$limite_suite" "$nome"
    fi
  fi

  if [ "$usou_suite_inteira" -eq 1 ]; then
    caiu_na_suite_inteira+=("$tipo $nome")
  fi

  restaurar_alvo
  codigo_restauracao=$?
  if [ "$sinal" -ne 0 ]; then
    relatar_interrupcao
    exit "$sinal"
  fi
  [ "$codigo_restauracao" -eq 0 ] || exit "$codigo_restauracao"

  if [ "$regravar_mapa" -eq 1 ] && [ -n "$quem" ]; then
    novos_matadores+=("$tipo"$'\t'"$nome"$'\t'"$(echo "$quem" | tr '\n' ' ' | sed 's/ $//')")
  fi

  if [ -n "$quem" ] && alvo_novo_do_pr "$tipo" "$nome" "$derrubar"; then
    alvos_novos_fora_do_mapa+=("$tipo"$'\t'"$nome"$'\t'"$(echo "$quem" | tr '\n' ' ' | sed 's/ $//')")
  fi

  # ── Defesa 2: identidade do que falhou ───────────────────────────────────────
  if [ -z "$quem" ]; then
    echo "SOBREVIVEU — nenhum teste reclamou"
    sobreviventes+=("$tipo $nome")
  elif e_estrutural "$nome"; then
    # Morreu, mas por asserção de catálogo. Balde separado para que a linha por alvo
    # também seja legível sozinha: quem lê "estrutura ✓" não lê "comportamento coberto".
    echo "estrutura ✓  ($(echo "$quem" | tr '\n' ' ' | sed 's/ $//'))"
    estrutura+=("$tipo $nome")
  else
    echo "morreu ✓  ($(echo "$quem" | tr '\n' ' ' | sed 's/ $//'))"
    mortos=$((mortos + 1))
  fi
done

echo
echo "comportamento: $mortos · estrutura: ${#estrutura[@]}" \
     "· sem cobertura: ${#sobreviventes[@]} · não medidas: ${#pulados[@]}" \
     "· de ${#alvos_a_mutar[@]} alvos" \
     "$([ "$fatia_n" -gt 0 ] && echo "(fatia $fatia_k/$fatia_n de ${#alvos[@]})")"

if [ "$regravar_mapa" -eq 1 ] && [ "${#novos_matadores[@]}" -gt 0 ]; then
  echo
  printf 'Regravando mapa em %s... ' "$MAPA"
  if mapa_temporario=$(mktemp "$MAPA.XXXXXX") &&
     printf '%s\n' $'# tipo\tnome\tmatadores' "${novos_matadores[@]}" > "$mapa_temporario" &&
     mv -f "$mapa_temporario" "$MAPA"; then
    mapa_temporario=''
  else
    codigo=$?
    printf 'Mutação: etapa=regravar mapa status=falha código=%s\n' "$codigo" >&2
    exit "$codigo"
  fi
  echo "concluído ✓ (${#novos_matadores[@]} entradas)"
fi

if [ "${#caiu_na_suite_inteira[@]}" -gt 0 ]; then
  echo
  echo "Alvos que caíram na suíte inteira (fora do mapa ou mapa desatualizado):"
  printf '  %s\n' "${caiu_na_suite_inteira[@]}"
  echo "Para atualizar o mapa: ./scripts/mutacao.sh --regravar-mapa"
fi

if [ "${#alvos_novos_fora_do_mapa[@]}" -gt 0 ]; then
  echo
  echo "Alvos novos do PR fora do mapa de matadores (${#alvos_novos_fora_do_mapa[@]}):"
  for item in "${alvos_novos_fora_do_mapa[@]}"; do
    IFS=$'\t' read -r n_tipo n_nome n_matadores <<< "$item"
    echo "::warning file=scripts/mutacao-matadores.tsv::Alvo novo '$n_tipo $n_nome' fora do mapa de matadores (matador: $n_matadores). Adicione em scripts/mutacao-matadores.tsv."
  done
  echo "Linhas prontas para colar em scripts/mutacao-matadores.tsv:"
  printf '%s\n' "${alvos_novos_fora_do_mapa[@]}"
fi

if [ "$modo_completo" -eq 1 ] && [ "${#mapa_desatualizado[@]}" -gt 0 ]; then
  echo
  echo "AVISO: O mapa de matadores ('$MAPA') está desatualizado para ${#mapa_desatualizado[@]} alvo(s):"
  printf '  - %s\n' "${mapa_desatualizado[@]}"
  echo "Execute './scripts/mutacao.sh --completo --regravar-mapa' para atualizar."
fi

falta=0

if [ "${#estrutura[@]}" -gt 0 ]; then
  echo
  echo "Cobertura ESTRUTURAL — o que morre é asserção de catálogo, não de comportamento."
  echo "Não leia estes como comportamento coberto. A razão de cada um, e onde o"
  echo "comportamento da regra é testado, está na lista 'estruturais' deste arquivo:"
  printf '  %s\n' "${estrutura[@]}"
fi

# A declaração não pode envelhecer em silêncio. Nome declarado que não casa com alvo
# nenhum é objeto renomeado ou objeto que saiu do esquema, e nos dois casos a lista
# passou a mentir — exatamente o modo de falha de 23/09, de novo. Conferido contra a
# lista inteira de alvos, e não contra o subconjunto filtrado, para que rodar com filtro
# não esconda o envelhecimento.
declarados_sem_alvo=()
for n in ${estruturais[@]+"${estruturais[@]}"}; do
  achou=0
  for alvo in ${alvos[@]+"${alvos[@]}"}; do
    case "$alvo" in *"|$n|"*) achou=1; break;; esac
  done
  [ "$achou" = 0 ] && declarados_sem_alvo+=("$n")
done

if [ "${#declarados_sem_alvo[@]}" -gt 0 ]; then
  echo
  echo "Declarado como estrutural, mas não existe alvo com esse nome:"
  printf '  %s\n' "${declarados_sem_alvo[@]}"
  echo
  echo "A lista 'estruturais' está desatualizada. Um nome que não casa com nada é um"
  echo "desconto concedido a um objeto que ninguém varre — conserte a lista ou remova"
  echo "o nome."
  falta=1
fi

if [ "${#sobreviventes[@]}" -gt 0 ]; then
  echo
  echo "Sem cobertura — cada uma precisa de uma asserção que fique vermelha sem ela:"
  printf '  %s\n' "${sobreviventes[@]}"
  falta=1
fi

if [ "${#pulados[@]}" -gt 0 ]; then
  echo
  echo "Não medidas — o comando de mutação falhou, então o portão não sabe nada sobre elas:"
  printf '  %s\n' "${pulados[@]}"
  falta=1
fi

[ "$sinal" -eq 0 ] || exit "$sinal"
if [ "$falta" -ne 0 ]; then
  echo 'Mutação: etapa=veredito status=reprovado código=1' >&2
  exit 1
fi
exit 0
