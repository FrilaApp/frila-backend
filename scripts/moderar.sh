#!/usr/bin/env bash
# Moderação de conteúdo denunciado — a porta da Equipe Frila para a diretriz 1.2.
#
#   ./scripts/moderar.sh pendentes [horas]
#   ./scripts/moderar.sh ocultar        <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh reexibir       <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh ocultar-texto  <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh reexibir-texto <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh regra          <ocorrencia> <operador> <regra>
#   ./scripts/moderar.sh tirar-do-arquivo <ocorrencia> <operador>
#   ./scripts/moderar.sh encerrar       <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh retirar        <protocolo[,outros do mesmo conteúdo]> <operador> <motivo que vai aos dois lados…>
#   ./scripts/moderar.sh manter         <protocolo[,outros do mesmo conteúdo]> <operador> <motivo que vai aos dois lados…>
#   ./scripts/moderar.sh fora           <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh separar        <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh liberar        <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh ma-fe          <protocolo da denúncia> <operador> <motivo…>
#   ./scripts/moderar.sh desfazer-ma-fe <protocolo da denúncia> <operador> <motivo…>
#   ./scripts/moderar.sh volume
#   ./scripts/moderar.sh reenvio
#   ./scripts/moderar.sh liberar-foto    <mídia> <operador> <motivo…>
#   ./scripts/moderar.sh recusar-foto    <mídia> <operador> <motivo…>
#   ./scripts/moderar.sh codigo-do-texto <texto barrado…>
#   ./scripts/moderar.sh manter-codigos  <código[,outros]> <operador> <motivo…>
#   ./scripts/moderar.sh apagar-codigos  <código[,outros]> <operador> <motivo…>
#
# `ocultar` tira a vaga inteira da vitrine, do detalhe, da candidatura e do despacho, sem
# cancelá-la: quem já tem turno confirmado continua com ele. `ocultar-texto` deixa a vaga
# no ar e tira só o texto livre — que é o caso comum, porque uma linha ofensiva nas
# observações não é motivo para cancelar o turno de ninguém.
#
# As duas gravam `ocorrencia` de `suporte` assinada pelo **operador**, e não pelo alvo. As
# duas são reversíveis, e a reexibição devolve o texto inteiro.
#
# `encerrar` termina a análise que não pediu nenhuma dessas ações. Não avisa ninguém, e a falta que a denúncia
# suspendia volta a contar. Para tirar a falta de vez, `privado.anular_falta`, que também encerra a denúncia.
#
# `retirar` e `manter` decidem o conteúdo de uma denúncia de imagem íntima ou de violência contra a mulher, e a foto de perfil denunciada
# por qualquer motivo com o esconder ligado, e encerram a denúncia. O motivo vai por e-mail a
# quem publicou e a quem denunciou: não pode citar a denúncia, o relato, um contato nem o nome de alguém do caso. Se a recusa
# listar outras denúncias do mesmo conteúdo, leia cada uma e repita com os protocolos separados por vírgula.
#
# Ao retirar, o script mostra as Regras da Comunidade e pede qual delas o conteúdo descumpre. Quem publicou lê essa regra. A de crianças e
# adolescentes pede que alguém tenha olhado: rode `separar` e depois `liberar`, mesmo que o caso não esteja separado. Sem isso, o servidor
# recusa (`falta_liberar_o_caso`). Motivo: "aparece na foto uma criança ou um adolescente", sem falar em crime. Na dúvida, o caso fica
# separado. Se é a própria pessoa da conta que parece ter menos de 18 anos, não é esta regra: é a dos 18 anos.
#
# Antes de decidir, o script mostra os e-mails como vão sair e pede a confirmação. Se algo mudar no meio, nada é feito, e a resposta vem com
# `"confirmada": false`: rode de novo.
#
# `fora` responde a quem denunciou algo que não está no Frila, com o caminho a seguir, e encerra. A justificativa fica com a equipe.
#
# `separar` tira do caminho comum o caso com criança ou adolescente: quem publicou não recebe nada, e a decisão segue o roteiro próprio.
# `liberar` diz que alguém olhou e não é esse caso: a denúncia segue o caminho comum, e o aviso a quem publicou, se estava segurado, sai.
#
# `ma-fe` registra que uma pessoa da equipe reconheceu a má-fé de uma denúncia já analisada. Denúncia que não se confirmou, ou que se
# repetiu, não é má-fé por isso. Com duas em 90 dias, a foto denunciada por aquela conta por motivo comum deixa de sair do ar sozinha; imagem
# íntima e violência contra a mulher continuam saindo. Não suspende a conta. `desfazer-ma-fe` volta atrás. O motivo vai por e-mail a quem
# denunciou, que pode contestar: escreva para essa pessoa, sem citar quem foi denunciado. O script mostra o e-mail e pede a confirmação.
#
# `volume` mostra as contas que mais esconderam conteúdo hoje, só com o id, para a equipe ver de onde vem um ataque.
#
# `reenvio` mostra o que espera uma pessoa: as fotos barradas por parecer com uma retirada, em que o dono pediu nova análise, e os códigos que
# fizeram um ano. Foto barrada se confere em 24 horas: depois disso o arquivo se apaga, e a pessoa precisa enviar de novo.
# `liberar-foto` devolve aquela foto à análise de sempre; `recusar-foto` é a última palavra nela. Não diga à pessoa que houve denúncia.
#
# Quem teve um texto barrado escreve ao suporte. `codigo-do-texto` mostra de qual código ele é; se foi engano, `apagar-codigos`. O código de
# foto ou texto que ainda é preciso, `manter-codigos` guarda por mais um ano.
#
# ── Por que um script, e não uma RPC ──────────────────────────────────────────
#
# Porque isto não é operação de app. As funções vivem em `privado`, fora do PostgREST, e
# só o `service_role` as executa: não há como um cliente autenticado ocultar a vaga de
# outra pessoa, nem por engano nem de propósito. A Equipe Frila age daqui, com a conta de
# serviço, e cada ação fica registrada com o nome de quem assinou.
#
# ── O prazo ───────────────────────────────────────────────────────────────────
#
# A diretriz 1.2 pede ação sobre conteúdo denunciado em até 24 h, inclusive no fim de
# semana do piloto. `pendentes` é a fila de plantão: mostra o que está aberto, até quando
# tratar, e marca o que já venceu. A RN13 continua inteira — a resposta ao denunciante
# segue em até 5 dias úteis, e este prazo é sobre agir no conteúdo, não sobre responder.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

DB=${DB_CONTAINER:-supabase_db_frila-backend}

psql() { docker exec -i "$DB" psql -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }

# Sem fechar a entrada, este teste engoliria o que se digita mais adiante.
if ! psql -tAc 'select 1' </dev/null >/dev/null 2>&1; then
  echo "Banco '$DB' não responde. Suba com 'supabase start' ou aponte DB_CONTAINER." >&2
  exit 2
fi

# O motivo é texto de quem opera e vai para a `ocorrencia`. Entra por variável de ligação,
# e nunca interpolado no SQL: um apóstrofo no motivo não pode virar sintaxe.
acao_na_vaga() {
  local funcao="$1" vaga="$2" operador="$3" acao="$4" motivo="$5"
  psql -tA \
    -v vaga="$vaga" -v operador="$operador" -v acao="$acao" -v motivo="$motivo" \
    -c "select jsonb_pretty(privado.$funcao(:'vaga'::uuid, :'acao', :'motivo', :'operador'::uuid))"
}

case "${1:?uso: moderar.sh <comando> …}" in

  pendentes)
    horas="${2:-24}"
    psql -v horas="$horas" <<'SQL'
\pset border 2
\pset title 'Denúncias abertas e o prazo do tipo (24 h; 5 dias úteis só para outro sem foto)'
select ocorrencia_id            as protocolo,
       to_char(criada_em  at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as aberta,
       to_char(tratar_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as tratar_ate,
       case when vencida then 'VENCIDA' else 'no prazo' end as prazo,
       motivo
  from privado.moderacao_pendente((:'horas' || ' hours')::interval);
SQL
    ;;

  ocultar)        acao_na_vaga operacao_moderar_conteudo "${2:?vaga}" "${3:?operador}" ocultar  "${*:4}" ;;
  reexibir)       acao_na_vaga operacao_moderar_conteudo "${2:?vaga}" "${3:?operador}" reexibir "${*:4}" ;;
  ocultar-texto)  acao_na_vaga operacao_moderar_texto    "${2:?vaga}" "${3:?operador}" ocultar  "${*:4}" ;;
  reexibir-texto) acao_na_vaga operacao_moderar_texto    "${2:?vaga}" "${3:?operador}" reexibir "${*:4}" ;;

  # A regra que a equipe aplicou, lida por quem publicou no arquivo dos dados. As chaves estão em supabase/operacao/equipe-frila.md.
  regra)
    psql -tA -v ocorrencia="${2:?ocorrencia}" -v operador="${3:?operador}" -v regra="${4:?regra}" <<'SQL'
select privado.operacao_gravar_regra(:'ocorrencia'::uuid, :'regra', :'operador'::uuid);
SQL
    ;;

  # A decisão some do arquivo dos dados de quem publicou, sem volta por aqui. Quem perguntar é respondido por uma pessoa.
  tirar-do-arquivo)
    psql -tA -v ocorrencia="${2:?ocorrencia}" -v operador="${3:?operador}" <<'SQL'
select privado.operacao_tirar_do_arquivo(:'ocorrencia'::uuid, :'operador'::uuid);
SQL
    ;;

  encerrar)
    psql -tA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v justificativa="${*:4}" <<'SQL'
select jsonb_pretty(privado.operacao_encerrar_denuncia(:'denuncia'::uuid, :'justificativa', :'operador'::uuid));
SQL
    ;;

  retirar|manter|fora)
    decisao="$1"; [ "$1" != fora ] || decisao=fora_do_frila
    decidir() {
      psql -tA -v denuncias="{${1:?protocolo}}" -v decisao="$decisao" -v operador="${2:?operador}" -v motivo="$3" -v codigo="$4" -v publico="$publico" -v regra="$regra" <<'SQL'
select jsonb_pretty(privado.operacao_decidir_denuncia((:'denuncias'::uuid[])[1], :'decisao', :'motivo', :'operador'::uuid, (:'denuncias'::uuid[])[2:], nullif(:'codigo', ''), :'publico'::boolean, nullif(:'regra', '')));
SQL
    }
    publico=false regra=""
    if [ "$decisao" = retirar ]; then
      lista=$(deno run --no-remote scripts/previa-da-decisao.ts regras </dev/null)
      printf 'Qual regra o conteúdo descumpre? Quem publicou vai ler esta frase. Escolha pelo que você viu, e não pelo motivo da denúncia.\nAs Regras da Comunidade...\n'
      sed 's/^[a-z_]* //' <<<"$lista" | cat -n
      printf 'A de crianças e adolescentes: rode separar e depois liberar, mesmo que o caso não esteja separado. Sem isso, o servidor recusa. Na dúvida, deixe separado.\n'
      printf 'Número: '
      read -r numero
      [[ "$numero" =~ ^[1-9]$ ]] && regra=$(sed -n "${numero}p" <<<"$lista" | cut -d' ' -f1)
      [ -n "$regra" ] || { echo "Nada foi feito: escolha um número da lista." >&2; exit 1; }
    fi
    if [ "$decisao" = manter ]; then
      printf 'Quem denunciar o mesmo conteúdo depois pode receber este motivo na hora. Ele cita alguém, ou algo que só esta denúncia contou? (s/n) '
      read -r cita
      [ "$cita" != n ] || publico=true
    fi
    previa=$(decidir "${2:-}" "${3:-}" "${*:4}" "")
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    printf '\nLeia os textos acima. Nada mudou ainda. Para decidir e enviar, digite CONFIRMO: '
    read -r resposta
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    decidir "$2" "$3" "${*:4}" "$codigo"
    ;;

  separar|liberar)
    psql -tA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v justificativa="${*:4}" -v acao="$1" <<'SQL'
select jsonb_pretty(privado.operacao_separar_denuncia(:'denuncia'::uuid, :'justificativa', :'operador'::uuid, :'acao' = 'separar'));
SQL
    ;;

  ma-fe|desfazer-ma-fe)
    acao="$1"
    ma_fe() {
      psql -tA -v denuncia="${1:?protocolo}" -v operador="${2:?operador}" -v motivo="$3" -v acao="$acao" -v codigo="$4" <<'SQL'
select jsonb_pretty(privado.operacao_reconhecer_ma_fe(:'denuncia'::uuid, :'motivo', :'operador'::uuid, :'acao' = 'ma-fe', nullif(:'codigo', '')));
SQL
    }
    previa=$(ma_fe "${2:-}" "${3:-}" "${*:4}" "")
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    printf '\nLeia o texto acima. Nada mudou ainda. Para registrar e enviar, digite CONFIRMO: '
    read -r resposta
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    ma_fe "$2" "$3" "${*:4}" "$codigo"
    ;;

  liberar-foto|recusar-foto)
    psql -tA -v midia="${2:?mídia}" -v operador="${3:?operador}" -v motivo="${*:4}" -v acao="$1" <<'SQL'
select jsonb_pretty(privado.operacao_rever_foto_barrada(:'midia'::uuid, :'acao' = 'liberar-foto', :'motivo', :'operador'::uuid));
SQL
    ;;

  manter-codigos|apagar-codigos)
    psql -tA -v codigos="{${2:?código}}" -v operador="${3:?operador}" -v motivo="${*:4}" -v acao="$1" <<'SQL'
select jsonb_pretty(privado.operacao_rever_codigos(:'codigos'::uuid[], :'acao' = 'manter-codigos', :'motivo', :'operador'::uuid));
SQL
    ;;

  codigo-do-texto)
    psql -v texto="${*:2}" <<'SQL'
select c.id as codigo, to_char(c.criado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as criado, privado.codigo_vale(c.escondido_id) as vale
  from privado.codigo_de_reenvio c where c.tipo = 'texto' and c.exato = privado.codigo_do_texto(:'texto');
SQL
    ;;

  reenvio)
    psql <<'SQL'
\pset border 2
\pset title 'Fotos barradas que esperam uma pessoa'
select b.midia_id as midia, to_char(b.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as pedida,
       to_char(m.expurgo_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as arquivo_ate, m.storage_path as arquivo
  from privado.foto_barrada b join privado.midia m on m.id = b.midia_id
 where b.pedida_em is not null and b.liberada is null and m.estado = 'em_analise' order by b.pedida_em;
\pset title 'Códigos com um ano ou mais sem revisão'
select c.id as codigo, c.tipo, to_char(coalesce(c.revisto_em, c.criado_em) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as desde
  from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= privado.agora() - interval '1 year' order by 3, 1;
SQL
    ;;

  volume)
    psql <<'SQL'
\pset border 2
\pset title 'Conteúdos que saíram do ar hoje por denúncia, por conta, e denúncias de foto acima do limite'
select o.autor_id as conta,
       count(*) filter (where d.automatico = 'escondeu') as sairam_do_ar,
       count(*) filter (where d.automatico = 'limite')   as acima_do_limite,
       privado.denuncias_de_ma_fe(o.autor_id)            as ma_fe_em_90_dias
  from public.ocorrencia o
  join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
 where o.tipo = 'denuncia' and d.automatico in ('escondeu', 'limite')
   and o.criada_em >= date_trunc('day', privado.agora() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo'
 group by o.autor_id
 order by count(*) desc, o.autor_id
 limit 20;
SQL
    ;;

  *) sed -n '2,/^set -euo/{/^#/p;}' "$0"; exit 2 ;;
esac
