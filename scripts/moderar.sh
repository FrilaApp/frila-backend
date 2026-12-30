#!/usr/bin/env bash
# Moderação de conteúdo denunciado — a porta da Equipe Frila para a diretriz 1.2.
#
#   ./scripts/moderar.sh <banco> pendentes [horas]
#   ./scripts/moderar.sh <banco> assumir        <protocolo do alerta> <operador>
#   ./scripts/moderar.sh <banco> vagas          <casa_id>
#   ./scripts/moderar.sh <banco> casas-sem-ninguem
#   ./scripts/moderar.sh <banco> conferir-casa  <casa_id> <operador> <justificativa…>
#   ./scripts/moderar.sh <banco> suspender      <usuario_id> <operador> <motivo que a pessoa vai ler…>
#   ./scripts/moderar.sh <banco> reativar       <usuario_id> <operador> <justificativa…>
#   ./scripts/moderar.sh <banco> marcar-suporte <ocorrencia> <operador> <denuncia|pedido_de_dados>
#   ./scripts/moderar.sh <banco> fechar-chamado <ocorrencia|protocolo curto> [resultado…]
#   ./scripts/moderar.sh <banco> ocultar        <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> reexibir       <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> endereco-no-problema <vaga> <operador> <motivo…>   (vaga escondida: o endereço sai com os textos)
#   ./scripts/moderar.sh <banco> endereco-sem-problema <vaga> <operador> <motivo…>   (desfaz a marca)
#   ./scripts/moderar.sh <banco> ocultar-texto  <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> reexibir-texto <vaga> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> regra          <ocorrencia> <operador> <regra>
#   ./scripts/moderar.sh <banco> tirar-do-arquivo <ocorrencia> <operador>
#   ./scripts/moderar.sh <banco> retiradas
#   ./scripts/moderar.sh <banco> classificar    <retirada> <operador> <regra|termos|fora> [<endereço> <nome>]
#   ./scripts/moderar.sh <banco> responder-vaga <vaga> <operador> <endereço> <nome>   (cada um sim, nao ou duvida)
#   ./scripts/moderar.sh <banco> corrigir-classificacao <retirada> <operador> <regra|nenhuma> <motivo…>
#   ./scripts/moderar.sh <banco> encerrar       <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh <banco> marca          <protocolo> <operador> <nao-menor|indicio> <motivo…>
#   ./scripts/moderar.sh <banco> marca          <protocolo> <operador> sem-indicio <foto|dados|trabalho> <motivo…>
#   ./scripts/moderar.sh <banco> decidir-aviso  <protocolo> <operador> <nao-comunicar|comunicar> <motivo…>
#   ./scripts/moderar.sh <banco> comunicado     <protocolo> <operador> <AAAA-MM-DD> <canal…>
#   ./scripts/moderar.sh <banco> corrigir-comunicado <protocolo> <operador> <AAAA-MM-DD> <canal> <motivo…>
#   ./scripts/moderar.sh <banco> validado       <protocolo> <operador> <AAAA-MM-DD>
#   ./scripts/moderar.sh <banco> encerrar-repetido <protocolo repetido> <operador> <protocolo do caso decidido> <motivo…>
#   ./scripts/moderar.sh <banco> pedir-dado     <protocolo do aviso sem conta> <operador>
#   ./scripts/moderar.sh <banco> dizer-o-perfil <protocolo do aviso sem conta> <operador> <usuario|casa|nenhum> <id|-> <foto|texto|-> <motivo…>
#   ./scripts/moderar.sh <banco> a-responder
#   ./scripts/moderar.sh <banco> respondida     <protocolo da denúncia> <operador> <F1|F2|F3|automatico_a_mao|sem_resposta_conta_excluida>
#   ./scripts/moderar.sh <banco> texto-do-perfil <protocolo> <operador>   (anota que a denúncia é sobre o texto do perfil: mostra o texto e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> retirar        <protocolo[,outros do mesmo conteúdo]> <operador> <motivo que vai aos dois lados…>
#   ./scripts/moderar.sh <banco> manter         <protocolo[,outros do mesmo conteúdo]> <operador> <motivo que vai aos dois lados…>
#   ./scripts/moderar.sh <banco> fora           <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh <banco> separar        <protocolo da denúncia> <operador> <justificativa…>
#   ./scripts/moderar.sh <banco> liberar        <protocolo da denúncia> <operador> <regra|termos|sem-retirada> <justificativa…>
#   ./scripts/moderar.sh <banco> ma-fe          <protocolo da denúncia> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> desfazer-ma-fe <protocolo da denúncia> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> textos-para-marcar
#   ./scripts/moderar.sh <banco> marcar-texto   <retirada> <operador> [campo,campo…]
#   ./scripts/moderar.sh <banco> revisar-texto  <operador> [liberar]      (o texto entra pela entrada padrão)
#   ./scripts/moderar.sh <banco> codigos-para-rever
#   ./scripts/moderar.sh <banco> manter-codigos <operador> <foto|texto> <MM/AAAA> <em_uso|caso_guardado>
#   ./scripts/moderar.sh <banco> apagar-codigos <operador> <foto|texto> <MM/AAAA> <funcao_encerrada|calculo_mudou|criado_por_erro|ordem_ou_lei>
#   ./scripts/moderar.sh <banco> volume
#   ./scripts/moderar.sh <banco> equipe-listar
#   ./scripts/moderar.sh <banco> equipe-conferir                      (o e-mail se digita na hora, ou entra pela entrada padrão)
#   ./scripts/moderar.sh <banco> equipe-por     <usuario_id> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> equipe-tirar   <usuario_id> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> fotos
#   ./scripts/moderar.sh <banco> foto-pedido     <usuario_id> "<AAAA-MM-DD HH:MM em que o e-mail chegou>" <operador> [casa]
#   ./scripts/moderar.sh <banco> foto-respondida <pedido> "<AAAA-MM-DD HH:MM em que a resposta saiu>" <operador>
#   ./scripts/moderar.sh <banco> foto-ver        <midia> <operador>
#   ./scripts/moderar.sh <banco> foto-aprovar    <midia> <operador> [nota…]
#   ./scripts/moderar.sh <banco> foto-recusar    <midia> <operador> <foto_inadequada|texto_ou_dado_pessoal|nao_e_pessoa_ou_servico> [nota…]
#   ./scripts/moderar.sh <banco> denuncia-foto   <protocolo> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> original        <protocolo> <operador> <motivo…>   (o que foi mantido e não voltou à tela)
#   ./scripts/moderar.sh <banco> contestacao            <protocolo> <operador> <motivo…>   (segura o apagamento por 30 dias)
#   ./scripts/moderar.sh <banco> contestacao-respondida <protocolo> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> contestacao-aceita     <protocolo> <operador> <regra> <motivo…>   (houve violação: mostra o e-mail e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> reanalise-desfeita     <protocolo> <operador> <motivo…>   (quem publicou tinha razão: mostra o que muda e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> devolver               <protocolo> <operador> <motivo…>   (contestação procede: o conteúdo volta; mostra os e-mails e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> contestacoes           <operador>   (as abertas, com o prazo)
#   ./scripts/moderar.sh <banco> contestacao-chegada    <protocolo> <operador> <AAAA-MM-DD HH:MM>   (quando ela chegou: o prazo conta daí)
#   ./scripts/moderar.sh <banco> parecidas
#   ./scripts/moderar.sh <banco> parecida-ver    <foto> <operador>
#   ./scripts/moderar.sh <banco> parecida        <foto> <operador> <nao-e|do-caso> <o que viu…>
#
# Nos comandos de denúncia, <protocolo> é o inteiro ou o começo dele (8 letras ou mais), como vem no e-mail e no alerta.
#
# Nome em análise (equipe-frila.md, 5.3.1): só em denúncia sobre o nome, de motivo urgente ou em caso separado. Nada troca sozinho.
#   ./scripts/moderar.sh <banco> nome-trocar   <protocolo> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> nome-devolver <protocolo> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> nome-retirar  <protocolo> <operador> <motivo…>
#   ./scripts/moderar.sh <banco> nome-novo     <protocolo> <operador> "<nome que a pessoa escolheu>" <motivo…>
#
# O nome novo segue a regra do cadastro: sem telefone, e-mail, @ nem endereço de site. Para corrigir, rode `nome-novo` de novo.
#
# Ordem de autoridade (equipe-frila.md, 5.3.1). Sobre a `denuncia`, segura o conteúdo denunciado e as cópias dele; o que o ofício
# pedir além disso leva marca própria, na conta, na casa, na vaga ou na chamada, com as peças.
#   ./scripts/moderar.sh <banco> ordem-marcar   <conta|casa|vaga|chamada|denuncia> <id ou protocolo> <operador> <AAAA-MM-DD|sem-data> "<ofício ou processo>" [peça,peça…]
#   ./scripts/moderar.sh <banco> ordem-copiar-perfil <ordem> <operador> <perfil_de_hoje|prova_do_denunciado>   (cópia à mão do texto do perfil: mostra o tamanho e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> ordem-copiar-escondido <ordem> <protocolo da outra denúncia> <operador> <texto_escondido|prova_do_denunciado>   (pede o motivo, mostra o texto, pede os números e CONFIRMO)
#   ./scripts/moderar.sh <banco> ordem-ler-retiradas <ordem> <operador>   (ordem sobre a conta: pede o motivo e mostra o texto retirado que ela segura)
#   ./scripts/moderar.sh <banco> ordem-judicial <ordem> <operador>   (a ordem é judicial: só assim o recado e o motivo de cancelamento são lidos)
#   Em "ordem-marcar conta", as peças são obrigatórias: diga só as que o ofício pede (perfil, nome, vaga, chamada, ocorrencia…).
#   ./scripts/moderar.sh <banco> ordens         <operador>
#   ./scripts/moderar.sh <banco> ordem-resumo   <ordem> <operador>   (só lê: a ordem, o que ela guarda, o que ficou por copiar e os avisos)
#   ./scripts/moderar.sh <banco> ordem-encerrar <ordem> <operador>   (mostra o que deixa de estar guardado e pede CONFIRMO)
#   ./scripts/moderar.sh <banco> avisos-sem-confirmacao <operador>
#   ./scripts/moderar.sh <banco> confirmar-aviso <protocolo inteiro> <operador> <motivo…>   (mostra o caso e pede CONFIRMO)
#
# <banco> é `local` (o Supabase deste computador, `supabase start`) ou o nome de um serviço do psql que liga ao servidor
# (pg_service.conf; a senha fica no .pgpass). Não há padrão: sem dizer, o script recusa. Endereço e senha não vão na linha de
# comando e não são impressos. Como criar o serviço: supabase/operacao/equipe-frila.md, 1.1.
#
# Todo comando começa dizendo, na saída de erro, em qual banco está. `ocultar`, `reexibir`, os de texto, `suspender`, `reativar` e os
# de foto mostram em seguida o que vai ser mexido (a vaga, a conta ou de quem é a foto), e id que não existe é recusado ali.
# `vagas`, `pendentes`, `a-responder`, `retiradas`, `textos-para-marcar`,
# `codigos-para-rever`, `volume` e `fotos` só leem. Os outros mudam dados: fora do `local`, pedem que se digite o nome do
# serviço, e sem terminal interativo recusam.
#
# `ocultar` tira a vaga inteira da vitrine, do detalhe, da candidatura e do despacho, sem
# cancelá-la: quem já tem turno confirmado continua com ele. `ocultar-texto` deixa a vaga
# no ar e tira só o texto livre — que é o caso comum, porque uma linha ofensiva nas
# observações não é motivo para cancelar o turno de ninguém.
#
# As duas gravam `ocorrencia` de `suporte` assinada pelo **operador**, e não pelo alvo. As
# duas são reversíveis, e a reexibição devolve o texto inteiro. Nenhuma encerra denúncia: ao ocultar, o script lista as abertas
# daquela vaga, para decidir uma a uma.
#
# `encerrar` termina a análise de uma denúncia, também a da vaga que a equipe ocultou. Não avisa ninguém, e a falta que a denúncia
# suspendia volta a contar: o script diz antes, aqui e em `retirar`, `manter` e `fora`. Para tirar a falta de vez, `privado.anular_falta`, que
# também encerra a denúncia.
#
# `a-responder` lista as denúncias encerradas em que ninguém respondeu a quem denunciou, com o prazo de análise e o de resposta
# (5 dias úteis), os dois contados do registro, e o e-mail. Primeiro risco, assédio, discriminação e os de prazo em lei. Ficam fora o
# caso separado e quem já foi avisado: o e-mail automático saiu, ou o pedido ainda está na fila. Se ele não saiu, a lista marca e
# mostra o texto: mande esse, e registre `automatico_a_mao`. Nos outros, os textos F1, F2 e F3 estão em equipe-frila.md, 7.
# `respondida` grava quando a resposta saiu, depois de você enviar: o script não manda e-mail. F3 pede informação com o caso aberto,
# e não conta como resposta.
#
# `retirar` e `manter` decidem o conteúdo de uma denúncia de imagem íntima ou de violência contra a mulher, e a foto de perfil denunciada
# por qualquer motivo com o esconder ligado, e encerram a denúncia. O motivo vai por e-mail a
# quem publicou e a quem denunciou: não pode citar a denúncia, o relato, um contato nem o nome de alguém do caso. Se a recusa
# listar outras denúncias do mesmo conteúdo, leia cada uma e repita com os protocolos separados por vírgula.
#
# Ao retirar, o script mostra as Regras da Comunidade e pede qual delas o conteúdo descumpre. Quem publicou lê essa regra. A de crianças e
# adolescentes não se escolhe aqui: rode `separar` e depois `marca … sem-indicio <foto|dados|trabalho>`, que retira com essa regra. Na
# dúvida, o caso fica separado. Se é a própria pessoa da conta que parece ter menos de 18 anos, não é esta regra: é a dos 18 anos.
#
# Antes de decidir, o script mostra os e-mails como vão sair e pede a confirmação. Se algo mudar no meio, nada é feito, e a resposta vem com
# `"confirmada": false`: rode de novo.
#
# `fora` responde a quem denunciou algo que não está no Frila, com o caminho a seguir, e encerra. A justificativa fica com a equipe.
#
# `separar` tira do caminho comum o caso com criança ou adolescente: quem publicou não recebe nada, e a decisão segue o roteiro próprio.
# `liberar` diz que alguém olhou e não é esse caso: a denúncia segue o caminho comum, e o aviso a quem publicou, se estava segurado, sai.
# Caso separado se marca antes (`marca`): sem a marca, a resposta é `marque_antes`.
# Pede a escolha: a classificação do que foi retirado, ou `sem-retirada`, aceito só quando nada saiu do ar. Caso que não está
# separado é recusado, salvo para soltar o aviso segurado.
#
# `retiradas` lista o que espera classificação: o número de cada retirada, do que se trata e o motivo gravado, e as marcas de
# "tirar do arquivo" que esperam a próxima. Cada retirada tem a sua classificação: o número não vai para a pessoa.
# `regra`, `tirar-do-arquivo`, `classificar` e `corrigir-classificacao` respondem como ficou.
#
# Todo comando que pede `<operador>` só aceita conta ativa que esteja na lista da equipe (supabase/operacao/equipe-frila.md, 5).
#
# Classificação gravada não se troca por `regra`, `classificar` nem `retirar`: só por `corrigir-classificacao`, ou por `liberar`
# um caso que está separado, menos quando a gravada é `crianca`.
#
# `ma-fe` registra que uma pessoa da equipe reconheceu a má-fé de uma denúncia já analisada. Denúncia que não se confirmou, ou que se
# repetiu, não é má-fé por isso, e a denúncia contra a casa cuja vaga está oculta ou sem o texto é recusada. Com duas em 90 dias, a foto denunciada por aquela conta por motivo comum deixa de sair do ar sozinha; imagem
# íntima e violência contra a mulher continuam saindo. Não suspende a conta. `desfazer-ma-fe` volta atrás. O motivo vai por e-mail a quem
# denunciou, que pode contestar: escreva para essa pessoa, sem citar quem foi denunciado. O script mostra o e-mail e pede a confirmação.
#
# `volume` mostra as contas que mais esconderam conteúdo hoje, só com o id, para a equipe ver de onde vem um ataque.
#
# `fotos` lista o que espera a decisão de uma pessoa sobre foto de perfil. `foto-ver` assume a foto por 30 minutos e dá um link de
# 10 minutos: só abra se for decidir. `foto-aprovar` e `foto-recusar` decidem; a recusa é final. A nota é curta, fica no registro e
# não cita pessoa, caso nem protocolo. `foto-pedido` registra o pedido de revisão que chegou ao suporte: a hora é a da chegada do
# e-mail, no horário de Brasília. Se o arquivo já tinha sido apagado, o comando imprime a resposta pronta, e `foto-respondida`
# registra a hora em que ela saiu. A foto vem sempre pelo app, nunca por e-mail. A equipe nunca pede foto com nudez.
#
# `codigos-para-rever` lista os lotes de códigos que impedem o reenvio (tipo e mês de criação) com código há 11 meses sem revisão.
# `manter-codigos` grava a revisão do lote. `apagar-codigos` apaga os códigos sem caso guardado: o conteúdo volta a poder ser
# publicado, e não se desfaz. O código com caso guardado fica, nos dois comandos. O motivo é um destes:
#   em_uso            função em uso e código útil            funcao_encerrada  função encerrada
#   caso_guardado     caso ainda guardado                    calculo_mudou     modo de calcular mudou
#                                                            criado_por_erro   lote criado por erro
#                                                            ordem_ou_lei      ordem ou mudança na lei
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
erros_da_previa=''
cd "$(dirname "${BASH_SOURCE[0]}")/.."

qual_banco() {
  cat >&2 <<'EOF'
Diga em qual banco: ./scripts/moderar.sh <banco> <comando> …
  local     o Supabase deste computador (supabase start)
  <serviço> o serviço do psql que liga ao servidor (pg_service.conf; a senha fica no .pgpass)
O script não escolhe sozinho. Como criar o serviço: supabase/operacao/equipe-frila.md, 1.1.
EOF
  exit 2
}
ajuda() { sed -n '2,/^set -euo/{/^#/p;}' "scripts/moderar.sh" >&2; exit 2; }

# A resposta depois do CONFIRMO. Se o caso mudou desde a prévia, o código não confere e nada é gravado.
conferir_gravacao() {
  printf '%s\n' "$1"
  ! grep -q '"confirmada": false' <<<"$1" || { echo "NADA FOI GRAVADO: o caso mudou desde a prévia. Rode o comando de novo e leia o que mudou." >&2; exit 1; }
}

# Os protocolos abertos sobre o mesmo conteúdo, quando a prévia traz algum.
denuncias_abertas() {
  local lista
  # Para no fim desta lista, venha ela vazia numa linha ou em várias: o que vem depois são casos já decididos.
  lista=$(awk '/"denuncias_abertas": \[/{f=1} f{print} f&&/\]/{exit}' <<<"$1" | grep -oE '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}' || true)
  [ -z "$lista" ] || printf '\nHÁ DENÚNCIA ABERTA sobre o mesmo conteúdo. Este comando não a julga:\n%s\n' "$lista"
}

SO_LEEM=' vagas casas-sem-ninguem pendentes a-responder retiradas textos-para-marcar codigos-para-rever volume fotos parecidas equipe-listar equipe-conferir ordens ordem-resumo contestacoes avisos-sem-confirmacao '
MUDAM=' responder-vaga marca decidir-aviso comunicado corrigir-comunicado validado encerrar-repetido pedir-dado dizer-o-perfil texto-do-perfil ocultar reexibir endereco-no-problema endereco-sem-problema ocultar-texto reexibir-texto regra tirar-do-arquivo classificar corrigir-classificacao encerrar respondida retirar manter fora separar liberar ma-fe desfazer-ma-fe marcar-texto revisar-texto manter-codigos apagar-codigos foto-pedido foto-respondida foto-ver foto-aprovar foto-recusar denuncia-foto original contestacao contestacao-respondida contestacao-aceita reanalise-desfeita suspender reativar marcar-suporte fechar-chamado conferir-casa equipe-por equipe-tirar assumir parecida-ver parecida '
MUDAM+='nome-trocar nome-devolver nome-retirar nome-novo ordem-marcar ordem-encerrar ordem-copiar-perfil ordem-copiar-escondido ordem-ler-retiradas ordem-judicial devolver contestacao-chegada confirmar-aviso '

# O que foi digitado não é repetido na recusa: pode ser um endereço com a senha junto.
ALVO=${1:-}
case "$ALVO" in
  '') qual_banco ;;
  -*|*[!A-Za-z0-9_-]*) echo "O banco é \"local\" ou o nome de um serviço do psql, só com letras, números, _ e -. Endereço e senha não vão na linha de comando." >&2; exit 2 ;;
esac
[[ "$SO_LEEM$MUDAM" != *" $ALVO "* ]] || { echo "Faltou dizer o banco antes do comando." >&2; qual_banco; }
shift
[[ "$SO_LEEM$MUDAM" == *" ${1:-nenhum} "* ]] || ajuda

if [ "$ALVO" = local ]; then
  DB=${DB_CONTAINER:-supabase_db_frila-backend}
  cliente() { docker exec -i "$DB" psql -X -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
else
  command -v psql >/dev/null || { echo "Falta o psql neste computador (supabase/operacao/equipe-frila.md, 1.1)." >&2; exit 2; }
  # O destino vem só do serviço: sem isto, um serviço sem host herdaria o PGHOST, o PGPORT ou o PGDATABASE deste terminal.
  unset PGHOST PGHOSTADDR PGPORT PGDATABASE PGSERVICE
  # Só para o teste deste script, que faz as vezes de servidor com o banco daqui. Precisa da variável e do prefixo no nome.
  ENSAIO=nao
  if [[ "$ALVO" == ensaio_* && "${MODERAR_ENSAIO_NESTE_COMPUTADOR:-}" = 1 ]]; then
    ENSAIO=sim
    echo "▸ ENSAIO: a conferência de que o serviço é de outro computador está desligada." >&2
  fi
  # Roda em cada ligação, antes da consulta: tem de ter chegado pela rede a um servidor, e não a este computador.
  guarda() {
    cat <<'SQL'
select :'ensaio' <> 'sim' and (inet_server_addr() is null or host(inet_server_addr()) ~ '^(127\.|::1$|::ffff:127\.)'
         or :'HOST' ~* '^($|/|@|localhost$|127\.|::1$|0\.0\.0\.0$)') as neste_computador \gset
\if :neste_computador
  do $$ begin raise exception 'este serviço liga a este computador, e não a um servidor'; end $$;
\endif
SQL
  }
  # -w: não pergunta senha a cada consulta; ela vem do .pgpass, ou de onde o psql já a lê.
  cliente() {
    LC_MESSAGES=C PGCLIENTENCODING=UTF8 command psql -X -w -v ON_ERROR_STOP=1 -v ensaio="$ENSAIO" -d "service=$ALVO" -f <(guarda) "$@" -f -
  }
fi

# A mensagem de falha de ligação do psql traz endereço e porta: ela não sai.
psql() {
  { cliente "$@" 2>&1 1>&3 |
      sed -E 's/^.*(connection to (the )?server|could not translate host name|invalid (integer value|port number)).*$/Falha na ligação com o banco (o endereço não é mostrado)./' >&2; } 3>&1
}

# Sem fechar a entrada, este teste engoliria o que se digita mais adiante.
if ! saida=$(psql -qtA <<<'select exists (select 1 from privado.ambiente where eh_teste)' 2>&1); then
  if grep -qF 'liga a este computador' <<<"$saida"; then
    echo "O serviço \"$ALVO\" liga a este computador, e não a um servidor. Para o Supabase daqui, use \"local\"; para o servidor, confira o host no pg_service.conf." >&2
  elif [ "$ALVO" = local ]; then
    echo "O banco local não responde. Suba com 'supabase start' ou aponte DB_CONTAINER." >&2
  else
    echo "Não consegui ler o banco pelo serviço \"$ALVO\". Confira o pg_service.conf e a senha no .pgpass, e se a conta lê o esquema privado." >&2
  fi
  exit 2
fi
marca=${saida##*$'\n'}

if [ "$ALVO" = local ]; then
  ONDE="no banco local"
  echo "▸ Banco local, o deste computador." >&2
elif [ "$marca" = t ]; then
  ONDE="no servidor de teste $ALVO"
  echo "▸ Servidor de teste (serviço $ALVO)." >&2
else
  ONDE="no servidor $ALVO"
  echo "▸ Servidor (serviço $ALVO). Sem marca de teste: trate como servidor real." >&2
fi

# Antes de qualquer pergunta, o que vai ser mexido. Sai na tela de quem opera, para não errar a pessoa: não vai para arquivo.
mostrar() { # <vaga|conta|casa|foto|pedido> <id>
  local linha
  linha=$(psql -qtA -v id="$2" <<<"$(sql_do_alvo "$1")")
  [ -n "$linha" ] || { echo "Nada foi feito: não há $1 com esse id neste banco." >&2; exit 1; }
  printf '▸ %s\n' "$linha" >&2
}
sql_do_alvo() {
  # De quem é: a casa, ou a pessoa com o e-mail.
  local dono="coalesce('casa ' || e.nome, u.nome || ' · ' || coalesce(u.email, 'sem e-mail'), 'conta excluída')"
  case "$1" in
    vaga) echo "select format('Vaga de %s · %s · casa %s · %s', f.nome, to_char(v.inicio_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'), e.nome, v.estado)
  from public.vaga v join public.funcao f on f.id = v.funcao_id join public.estabelecimento e on e.id = v.estabelecimento_id where v.id = :'id'::uuid;" ;;
    conta) echo "select format('Conta de %s · %s · %s · %s%s', u.nome, coalesce(u.email, 'sem e-mail'), u.perfil, u.estado,
         (select ' · casa ' || string_agg(c.nome, ', ' order by c.nome) from public.membro_estabelecimento m join public.estabelecimento c on c.id = m.estabelecimento_id where m.usuario_id = u.id))
  from public.usuario u where u.id = :'id'::uuid;" ;;
    casa) echo "select format('Casa %s', e.nome) from public.estabelecimento e where e.id = :'id'::uuid;" ;;
    foto) echo "select format('Foto de %s', $dono) from privado.midia m
  left join public.estabelecimento e on e.id = m.estabelecimento_id left join public.usuario u on u.id = m.dono_usuario_id where m.id = :'id'::uuid;" ;;
    pedido) echo "select format('Pedido de foto de %s', $dono) from privado.revisao_de_foto r
  left join public.estabelecimento e on e.id = r.estabelecimento_id left join public.usuario u on u.id = r.usuario_id where r.id = :'id'::uuid;" ;;
  esac
}
# O que só uma ordem de autoridade segura, em número. Usa as variáveis :ordem e :operador.
# O motivo vai pela entrada do psql, e não pelos argumentos do processo, onde outro programa o leria.
motivo_na_entrada() {
  local aspa="'"
  printf "select set_config('moderar.motivo', '%s', false) as _motivo \\gset\n" "${1//$aspa/$aspa$aspa}"
}
# A chave da leitura vai pelo mesmo caminho.
chave_na_entrada() { printf "select set_config('moderar.chave', '%s', false) as _chave \\gset\n" "$1"; }
sql_do_resumo() {
  cat <<'SQL'
select privado.operacao_resumo_da_ordem(:'ordem'::uuid, :'operador'::uuid) as r \gset
with n (tipo, chave, nome) as (values
  ('texto_vaga', 'r', 'texto da vaga'), ('foto_perfil', 'r', 'foto de perfil'), ('texto_perfil', 'r', 'texto do perfil'), ('nome', 'r', 'nome'),
  ('recado_chamada', 'r', 'recado da chamada'), ('motivo_cancelamento', 'r', 'motivo de cancelamento'),
  ('vaga', 'c', 'vaga'), ('evento', 'c', 'evento'), ('chamada', 'c', 'chamada'), ('ocorrencia', 'c', 'ocorrência'), ('estabelecimento', 'c', 'casa'),
  ('convite', 'c', 'convite'), ('nome', 'c', 'nome'), ('email', 'c', 'e-mail'), ('foto', 'c', 'foto'), ('perfil', 'c', 'texto do perfil')),
t as (
  select string_agg(n.nome || ': ' || x.value, ', ' order by n.nome) filter (where n.chave = 'r') as registros,
         string_agg(n.nome || ': ' || x.value, ', ' order by n.nome) filter (where n.chave = 'c') as copias
    from (select 'r' as chave, * from jsonb_each_text(:'r'::jsonb -> 'registros')
          union all select 'c', * from jsonb_each_text(:'r'::jsonb -> 'copias')) x
    join n on n.tipo = x.key and n.chave = x.chave)
select '=> Sobre ' || case :'r'::jsonb ->> 'alvo' when 'ocorrencia' then 'a denúncia' when 'estabelecimento' then 'a casa' when 'conta' then 'a conta'
            when 'vaga' then 'a vaga' else 'a chamada' end
       || ', ' || (:'r'::jsonb ->> 'referencia') || ', peças ' || (select string_agg(p, ', ') from jsonb_array_elements_text(:'r'::jsonb -> 'pecas') p)
       || coalesce(', vale até ' || to_char((:'r'::jsonb ->> 'vale_ate')::date, 'DD/MM/YYYY'), ', sem data para acabar') || '.'
  from t
union all
select '=> Guardado só por esta ordem: ' || coalesce(nullif(concat_ws('; ', 'registros (' || registros || ')', 'cópias (' || copias || ')'), ''),
       'nada do que já saiu do ar') || '.' from t
union all
select '=> ATENÇÃO: em ' || (:'r'::jsonb ->> 'originais_ja_apagados') || ' registro(s) o original já tinha sido apagado. A ordem não o traz de volta.'
 where (:'r'::jsonb ->> 'originais_ja_apagados')::int > 0
union all
select '=> ATENÇÃO: parte do conteúdo desta denúncia não foi guardada. Chame o Jurídico e o Maestro agora.'
 where :'r'::jsonb ->> 'copia_do_perfil' = 'parte'
union all
select '=> ATENÇÃO: não dá para confirmar o conteúdo desta denúncia. Chame o Jurídico e o Maestro agora.'
 where :'r'::jsonb ->> 'copia_do_perfil' = 'sem_conferencia'
union all
select case when (x ->> 'so_com_ordem')::boolean
         then '=> ATENÇÃO: há cópia de um texto deste perfil que outra denúncia tinha escondido: protocolo ' || (x ->> 'protocolo')
              || '. Ela só fica guardada enquanto outra ordem a pedir e pode ser apagada assim que essa ordem terminar.'
         else '=> ATENÇÃO: há texto deste perfil escondido por outra denúncia: protocolo ' || (x ->> 'protocolo')
              || coalesce(', pode ser apagado a partir de ' || to_char((x ->> 'vence_em')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'),
                          ', ainda sem decisão e sem data para ser apagado') || '.'
       end || ' Pode não ser o mesmo texto: confira hoje. Chame o Jurídico e o Maestro agora.'
  from jsonb_array_elements(coalesce(:'r'::jsonb -> 'outra_denuncia', '[]')) x
union all
select '=> ATENÇÃO: denúncia sobre texto de perfil. Chame o Jurídico e o Maestro agora.'
 where (:'r'::jsonb ->> 'texto_de_perfil')::boolean
union all
select '=> A ordem guarda: não esconde nem devolve ao ar.' where :'r'::jsonb ->> 'alvo' = 'ocorrencia';
SQL
}
# Encerrar a denúncia faz voltar a contar a falta que ela suspendia: quem opera lê antes de confirmar. Sem a posição: ela é de quem denunciou.
sql_da_falta() {
  cat <<'SQL'
select format('ATENÇÃO: encerrar a denúncia %s faz voltar a contar uma falta que ela suspendia. Se a falta não deve contar, anule com anular-falta.sql.', o.id)
  from public.ocorrencia o
  join public.turno t on t.id = o.turno_id
  join public.posicao p on p.id = t.posicao_id and p.falta
 cross join lateral privado.denuncia_que_suspende_falta(p.id) d
 where o.id = :'id'::uuid and o.resolvido_em is null and d.ocorrencia_id = o.id;
SQL
}
avisar_falta() { # <protocolo da denúncia>
  local linha
  linha=$(psql -qtA -v id="$1" <<<"$(sql_da_falta)")
  [ -z "$linha" ] || printf '▸ %s\n' "$linha" >&2
}
# Depois de encerrar: se quem denunciou ainda espera resposta, dizer agora, com o prazo.
lembrar_da_resposta() { # <protocolo da denúncia>
  psql -qtA -v id="$1" <<'SQL'
select format('FALTA RESPONDER a quem denunciou (%s): ', ocorrencia_id)
       || case when conta_excluida then 'a conta foi excluída. Dê baixa com respondida <protocolo> <operador> sem_resposta_conta_excluida.'
               when automatico_nao_saiu then 'o e-mail automático não saiu. Veja o texto em a-responder.'
               else format('até %s, com F1 ou F2 (equipe-frila.md, 7). Depois de enviar: respondida <protocolo> <operador> <F1|F2>.',
                           to_char(responder_ate, 'DD/MM')) end
  from privado.denuncias_a_responder() where ocorrencia_id = :'id'::uuid;
SQL
}
# O e-mail e o alerta mostram o começo do protocolo. Ele vira o inteiro aqui, para todo comando de denúncia, antes de
# qualquer outra consulta. O que foi digitado não é repetido na recusa.
inteiro() {
  local p=${1//-/} achados
  [ "${#p}" -ne 32 ] || { printf '%s\n' "$1"; return; }
  [[ "$p" =~ ^[0-9A-Fa-f]{8,31}$ ]] ||
    { echo "Nada foi feito: isso não é um protocolo. Use o inteiro, ou as 8 primeiras letras ou mais." >&2; return 1; }
  achados=$(psql -qtA -v p="$p" <<<"select id from public.ocorrencia where (tipo = 'denuncia' or id in (select ocorrencia_id from privado.vaga_ocultada) or id in (select ocorrencia_id from privado.texto_da_vaga_ocultado)) and replace(id::text, '-', '') like lower(:'p') || '%' limit 2") || return 1
  case "$achados" in
    '') echo "Nada foi feito: nenhuma denúncia deste banco começa com esse protocolo." >&2; return 1 ;;
    *$'\n'*) echo "Nada foi feito: mais de uma denúncia começa assim. Use o protocolo inteiro." >&2; return 1 ;;
  esac
  printf '▸ Protocolo inteiro: %s\n' "$achados" >&2
  printf '%s\n' "$achados"
}
args=("$@")
protocolo_na() { # <posição em args>
  [ -n "${args[$1]:-}" ] || return 0
  local achado
  achado=$(inteiro "${args[$1]}") || exit 2
  args[$1]=$achado
}
case "$1" in
  encerrar|separar|liberar|ma-fe|desfazer-ma-fe|marca|decidir-aviso|comunicado|corrigir-comunicado|validado|pedir-dado|dizer-o-perfil|texto-do-perfil|respondida|assumir|denuncia-foto|original|contestacao|contestacao-respondida|contestacao-aceita|reanalise-desfeita|devolver|contestacao-chegada) protocolo_na 1 ;;
  encerrar-repetido) protocolo_na 1; protocolo_na 3 ;;
  ordem-marcar) [ "${2:-}" != denuncia ] || protocolo_na 2 ;;
  ordem-copiar-escondido) protocolo_na 2 ;;
  retirar|manter|fora)
    if [ -n "${2:-}" ]; then
      IFS=, read -ra partes <<<"$2"
      lista=""
      for parte in ${partes[@]+"${partes[@]}"}; do
        achado=$(inteiro "${parte// /}") || exit 2
        lista="$lista${lista:+,}$achado"
      done
      # O banco quer na frente uma denúncia que se decide (imagem íntima, violência contra a mulher ou foto): a ordem digitada não importa.
      if [ "$1" != fora ] && [[ "$lista" == *,* ]]; then
        principal=$(psql -qtA -v ids="{$lista}" <<<"select x.id from unnest(:'ids'::uuid[]) with ordinality x (id, n) where privado.denuncia_se_decide(x.id) order by x.n limit 1") || exit 2
        if [ -n "$principal" ] && [[ "$lista" != "$principal",* ]]; then
          resto=",$lista,"; resto=${resto/,$principal,/,}; resto=${resto#,}
          lista="$principal,${resto%,}"
          printf '▸ Começando por %s: é a denúncia que pede a decisão.\n' "$principal" >&2
        fi
      fi
      args[1]=$lista
    fi ;;
esac
set -- "${args[@]}"

case "$1" in
  encerrar) avisar_falta "${2:?protocolo}" ;;
  retirar|manter|fora)
    IFS=, read -ra protocolos <<<"${2:?protocolo}"
    for protocolo in "${protocolos[@]}"; do avisar_falta "${protocolo// /}"; done ;;
  ocultar|reexibir|endereco-no-problema|endereco-sem-problema|responder-vaga|ocultar-texto|reexibir-texto) mostrar vaga "${2:?vaga}" ;;
  suspender|reativar|equipe-por|equipe-tirar) mostrar conta "${2:?usuario_id}" ;;
  foto-ver|foto-aprovar|foto-recusar|parecida-ver|parecida) mostrar foto "${2:?midia}" ;;
  foto-pedido) mostrar conta "${2:?usuario_id}"; [ -z "${5:-}" ] || mostrar casa "$5" ;;
  foto-respondida) mostrar pedido "${2:?pedido}" ;;
  vagas|conferir-casa) mostrar casa "${2:?casa_id}" ;;
esac

if [ "$ALVO" != local ] && [[ "$MUDAM" == *" $1 "* ]]; then
  [ -t 0 ] || { echo "Nada foi feito: mudar dados no servidor pede a confirmação num terminal." >&2; exit 1; }
  printf 'Isto muda dados no servidor %s. Para confirmar, digite %s: ' "$ALVO" "$ALVO" >&2
  read -r resposta
  [ "$resposta" = "$ALVO" ] || { echo "Nada foi feito." >&2; exit 1; }
fi

# Lista sem linha nenhuma diz de que banco ela é, para ninguém achar que a fila do servidor está vazia olhando outro.
lista() {
  local saida
  saida=$(psql -q "$@")
  if grep -qE '^\(0 rows\)$' <<<"$saida"; then
    echo "${VAZIA:-nenhuma pendência} $ONDE"
  else
    printf '%s\n' "$saida"
  fi
}

# Roda o SQL (pela entrada) e devolve as linhas marcadas com `=> `, que são a resposta para quem opera. Os avisos do banco podem
# chegar antes ou depois dela (vêm pela saída de erro), e são repassados. Recusa do banco sai em português.
rodar() {
  local saida resposta
  if ! saida=$(psql -qtA "$@" 2>&1); then recusa_do_banco "$saida"; return 1; fi
  grep -v '^=> ' <<<"$saida" >&2 || true
  resposta=$(grep '^=> ' <<<"$saida") || { echo "O banco não respondeu o que era esperado. Confira antes de repetir." >&2; return 1; }
  sed 's/^=> //' <<<"$resposta"
}

# Proposta de outra pessoa à espera: o banco confere quem pede antes de mostrar qualquer coisa, e quem vai confirmar lê
# quem propôs, quando e o motivo. VISTA diz ao banco o que foi lido.
VISTA=nenhuma
ver_proposta() {  # ver_proposta <item> <operador>
  local previa resposta
  VISTA=nenhuma
  if ! previa=$(psql -qtA -v item="$1" -v operador="$2" 2>&1 <<'SQL'
select '=> ' || vista || ' ' || regexp_replace(texto, '[[:space:]]+', ' ', 'g')
  from privado.ver_proposta_de_correcao(:'item'::uuid, :'operador'::uuid);
SQL
  ); then recusa_do_banco "$previa"; return 1; fi
  grep -v '^=> ' <<<"$previa" | grep . >&2 || true
  previa=$(sed -n 's/^=> //p' <<<"$previa")
  [ -n "$previa" ] || return 0
  VISTA=${previa%% *}
  printf '%s\nNada mudou ainda. Se o seu comando pedir a mesma coisa, ele confirma essa proposta. Para seguir, digite CONFIRMO: ' "${previa#* }"
  read -r resposta || resposta=""
  [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; return 1; }
}

# A confirmação vale só para a proposta que foi lida: se ela mudou enquanto o terminal esperava, mostra de novo.
com_proposta() {  # com_proposta <item> <operador> <comando…>
  local item=$1 operador=$2 erros rc
  shift 2
  while :; do
    ver_proposta "$item" "$operador" || return 1
    { erros=$("$@" 2>&1 1>&3) && rc=0 || rc=$?; } 3>&1
    if [ "$rc" != 0 ] && grep -q proposta_mudou <<<"$erros"; then
      echo "A proposta mudou enquanto o terminal esperava. Leia de novo." >&2
      continue
    fi
    [ -z "$erros" ] || printf '%s\n' "$erros" >&2
    return "$rc"
  done
}
# Conteúdo que não volta tem uma resposta só, seja qual for o comando e a causa (Jurídico).
NAO_VOLTA="Este conteúdo não volta por este comando. Não responda à pessoa ainda: chame o Jurídico e o Maestro hoje."
recusa_de_volta() {
  if grep -qE '"code" : "(caso_separado|conteudo_validado)"' <<<"$1"; then
    echo "$NAO_VOLTA" >&2
  else
    recusa_do_banco "$1"
  fi
  exit 1
}
# O erro e os avisos do banco vão a um arquivo à parte, que sai em qualquer saída do comando.
erro_a_parte() {
  erro=$(mktemp)
  trap 'rm -f "$erro"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

recusa_do_banco() {
  local codigo detalhe porque
  codigo=$(sed -n 's/.*ERROR: .*"code" : "\([a-z_]*\)".*/\1/p' <<<"$1" | head -1)
  detalhe=$(sed -n 's/.*ERROR: .*"details" : "\([a-z_]*\)".*/\1/p' <<<"$1" | head -1)
  case "$codigo/$detalhe" in
    */motivo_cita_denuncia) porque='o motivo cita denúncia, e a pessoa vai ler esse texto. Escreva a regra descumprida, sem citar denúncia nem outra pessoa.' ;;
    sem_permissao/*) porque='a conta de operador não pode fazer isto: precisa estar ativa, na lista da equipe, e não ser o alvo.' ;;
    ja_avisada_por_email/*) porque='quem denunciou já recebeu o e-mail automático, ou ele ainda está na fila: não mande outro.' ;;
    automatico_nao_saiu/*) porque='o e-mail automático desta denúncia não saiu: mande o texto dele, que o a-responder mostra, e registre automatico_a_mao.' ;;
    sem_automatico/*) porque='não há e-mail automático pendente nesta denúncia: responda com F1 ou F2.' ;;
    conta_ativa/*) porque='a conta de quem denunciou está ativa: responda com F1 ou F2.' ;;
    denuncia_encerrada/*) porque='o caso já está encerrado: responda com F1 ou F2, e não com F3.' ;;
    caso_separado/*)
      if [ -n "${DEVOLVE:-}" ]; then echo "$NAO_VOLTA" >&2; return; fi
      porque='é um caso separado: siga o roteiro próprio dele.' ;;
    marca_nao_menor/*) porque='o caso está marcado "não é menor": essa regra não se aplica.' ;;
    caso_com_indicio/*) porque='há indício ou comunicação neste conteúdo: siga o roteiro interno.' ;;
    campo_invalido/pedacos) porque='o texto mudou desde a lista: rode de novo e escolha outra vez.' ;;
    texto_mudou/*) porque='o texto mudou desde a lista: nada foi gravado. Leia a lista abaixo e rode de novo.' ;;
    decida_antes/*)
      porque="há texto deste perfil fora do ar: decida antes a denúncia $(sed -n 's/.*ERROR: .*"details" : "\([0-9a-f-]*\)".*/\1/p' <<<"$1" | head -1)." ;;
    campo_invalido/decisao) porque='esta decisão ainda não se toma por aqui.' ;;
    denuncia_urgente_desligada/*) porque='a chave da denúncia urgente está desligada neste banco.' ;;
    */modelo) porque='o modelo é F1, F2, F3, automatico_a_mao ou sem_resposta_conta_excluida.' ;;
    */vaga_nao_ocultada) porque='a vaga não foi ocultada pela equipe: não há o que reexibir.' ;;
    */texto_nao_ocultado) porque='o texto não foi ocultado pela equipe: não há o que reexibir.' ;;
    denuncia_confirmada/vaga_oculta) porque='o texto ou a vaga dessa denúncia está fora do ar.' ;;
    denuncia_confirmada/*) porque='a equipe agiu por causa desta denúncia (retirou o conteúdo, ocultou ou anulou a falta): ela se confirmou.' ;;
    denuncia_aberta/*) porque='a denúncia ainda está aberta: isto só vale depois de encerrada.' ;;
    */estado_da_vaga) porque='só se oculta vaga publicada ou preenchida.' ;;
    marque_antes/pedacos) porque='há suspeita de menor sem análise sobre este texto: registre a análise (marca) antes de devolver qualquer parte; retirar tudo continua possível.' ;;
    marque_antes/*) porque='marque o caso antes (marca <protocolo> <operador> …).' ;;
    conteudo_em_denuncia/*) porque='há uma denúncia ainda sem decisão ligada a este conteúdo: ele não volta ao ar antes dela.' ;;
    proposta_mudou/*) porque='a proposta mudou enquanto o terminal esperava (proposta_mudou).' ;;
    conta_ja_anonimizada/*) porque='a conta já foi excluída.' ;;
    casa_com_equipe/*) porque='o estabelecimento tem gente na equipe: não há o que conferir.' ;;
    nao_espera_comparacao/*) porque='esta foto não espera comparação: veja a lista em parecidas.' ;;
    falta_abrir_a_foto/*) porque='abra o link do parecida-ver e veja a foto carregar antes de dizer o que ela é.' ;;
    justificativa_insuficiente/*) porque='escreva a justificativa com 10 letras ou mais.' ;;
    ja_confirmado/*) porque='o aviso já está confirmado, pelo e-mail ou por outra pessoa.' ;;
    ainda_no_prazo/*) porque='ainda não é a data de confirmar à mão, que a lista mostra: conserte o envio.' ;;
    aviso_nao_gravado/*) porque='a confirmação não foi gravada: rode avisos-sem-confirmacao e confira.' ;;
    nao_encontrado/*) porque='não há registro com esse id.' ;;
    campo_obrigatorio/*) porque="falta preencher: $detalhe." ;;
    /) printf '%s\n' "$1" >&2; return ;;
    *) porque='ver o código acima.' ;;
  esac
  echo "O banco recusou ($codigo${detalhe:+ $detalhe}): $porque Nada mudou." >&2
}

# O motivo é texto de quem opera e vai para a `ocorrencia`. Entra por variável de ligação,
# e nunca interpolado no SQL: um apóstrofo no motivo não pode virar sintaxe. O SQL vai pela
# entrada padrão: com `-c`, o psql não troca a variável.
acao_na_vaga() {
  local funcao="$1" vaga="$2" operador="$3" acao="$4" motivo="$5"
  rodar -v funcao="$funcao" -v vaga="$vaga" -v operador="$operador" -v acao="$acao" -v motivo="$motivo" <<'SQL'
begin;
select privado.:"funcao"(:'vaga'::uuid, :'acao', :'motivo', :'operador'::uuid) as r \gset
-- A casa só é avisada quando o manual deixa: com caso separado, aviso segurado, criança ou adolescente, imagem íntima ou violência
-- contra a mulher ligados à vaga, ou ainda em aberto na casa, o caminho é o do caso. Na dúvida, não se sugere o e-mail.
with x as (select :'r'::jsonb as j,
  exists (select 1 from public.ocorrencia o left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.tipo = 'denuncia'
             and (coalesce(d.vaga_id,
                    (select q.vaga_id from public.turno t join public.posicao q on q.id = t.posicao_id where t.id = o.turno_id),
                    (select c.vaga_id from public.chamada c where c.id = o.chamada_id)) = :'vaga'::uuid
                  or (o.estabelecimento_id = (select v.estabelecimento_id from public.vaga v where v.id = :'vaga'::uuid)
                      and (o.resolvido_em is null or d.separada_em is not null)))
             and (privado.denuncia_separada(o.id) or privado.motivo_urgente(o.motivo) or d.parece_menor in ('sim', 'nao_sei')
                  or privado.aviso_segurado(d.escondido_id)))
  or exists (select 1 from privado.conteudo_escondido e where e.conteudo = 'texto_vaga' and e.referencia = :'vaga'::uuid
              and (e.classificacao = 'crianca' or e.regra_aplicada = 'crianca' or privado.aviso_segurado(e.id) or privado.conteudo_separado(e.id)))
  as caminho_proprio)
select '=> ' || case
         when j ? 'ja_estava_oculta' then 'A vaga já estava oculta: nada mudou.'
         when j ? 'ja_estava_oculto' then 'O texto já estava oculto: nada mudou.'
         when :'acao' = 'ocultar' then
           case when j ? 'texto_oculto' then 'Texto oculto: a vaga continua no ar sem ele.' else 'Vaga oculta: os turnos confirmados continuam.' end
           || format(' Ocorrência: %s. ', j ->> 'ocorrencia_id')
           || case when caminho_proprio then 'NÃO avise a casa: siga o caminho próprio deste caso, e confira o caso antes de classificar (equipe-frila.md, 5.3 e 7).'
                   else format('Próximo passo: classifique a retirada (regra <ocorrência> <operador> <regra>) e envie o Modelo %s (equipe-frila.md, 7).',
                               case when j ? 'texto_oculto' then 'C2' else 'C1' end) end
           -- Ocultar não encerra nada: as abertas desta vaga ficam à vista, para decidir uma a uma. O caso de caminho próprio aparece sem protocolo.
           -- Só as contra a casa: a da casa contra um profissional, ao lado desta vaga, diria em pendentes qual casa denunciou.
           || coalesce((select E'\n=> Continuam abertas. Decida cada uma: encerrar <protocolo> <operador> <justificativa>'
                               || string_agg(E'\n=>   ' || case when privado.denuncia_separada(o.id) or privado.motivo_urgente(o.motivo) or d.parece_menor in ('sim', 'nao_sei')
                                                              or privado.aviso_segurado(d.escondido_id) or privado.denuncia_espera_decisao(o.id) then 'caso com caminho próprio'
                                      else format('%s · %s · tratar até %s%s', o.id, o.motivo, to_char(p.tratar_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'),
                                                  case when p.vencida then ' (VENCIDA)' else '' end) end, '' order by o.criada_em, o.id)
                          from public.ocorrencia o
                          join privado.moderacao_pendente('24 hours') p on p.ocorrencia_id = o.id
                          left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                         where o.estabelecimento_id is not null
                           and coalesce(d.vaga_id,
                                 (select q.vaga_id from public.turno t join public.posicao q on q.id = t.posicao_id where t.id = o.turno_id),
                                 (select c.vaga_id from public.chamada c where c.id = o.chamada_id)) = :'vaga'::uuid
                        having count(*) > 0), '')
         else
           case when j ? 'texto_oculto' then 'Texto de volta.' else 'A vaga deixou de estar oculta.' end
           || case when not j ? 'texto_oculto' and exists (select 1 from public.vaga v where v.id = :'vaga'::uuid and v.estado = 'publicada' and v.inicio_em > privado.agora())
                   then ' Ela volta a ser oferecida a quem ainda não recebeu.' else '' end
           || ' Próximo passo: se a casa contestou, responda a ela.'
       end
  from x;
commit;
SQL
}

# A suspensão e o que ela leva: conta antes, suspende, conta de novo. Com `rollback`, é a prévia: os números e as recusas são os
# do próprio banco, e nada fica gravado. A `marca` resume a conta e o que sairia (turnos, vagas e candidaturas, um a um); na
# execução, se a de agora não é a que a pessoa confirmou, tudo é desfeito.
suspensao() { # <commit|rollback> [marca confirmada]
  rodar -v id="$usuario" -v operador="$operador" -v motivo="$motivo" -v fim="$1" -v esperado="${2:-}" <<'SQL'
begin;
set local lock_timeout = '5s';
select u.estado as estado_antes from public.usuario u where u.id = :'id'::uuid \gset
select coalesce(array_agg(v.id), '{}') as vagas from public.vaga v
 where v.estabelecimento_id in (select m.estabelecimento_id from public.membro_estabelecimento m where m.usuario_id = :'id'::uuid) \gset
select coalesce(array_agg(p.id), '{}') as confirmados from public.posicao p
 where p.estado = 'confirmada' and p.inicio_em > privado.agora()
   and (p.vaga_id = any (:'vagas'::uuid[]) or p.profissional_id = (select x.id from public.profissional x where x.usuario_id = :'id'::uuid)) \gset
select (select count(*) from public.vaga where id = any (:'vagas'::uuid[]) and estado = 'cancelada') as vagas_antes,
       (select count(*) from public.candidatura c join public.posicao p on p.id = c.posicao_id where c.estado = 'retirada'
           and (p.vaga_id = any (:'vagas'::uuid[]) or c.profissional_id = (select x.id from public.profissional x where x.usuario_id = :'id'::uuid))) as retiradas_antes \gset
select privado.suspender(:'id'::uuid, :'motivo', :'operador'::uuid) as r \gset
with turnos as (select coalesce(string_agg(id::text, ',' order by id), '') as ids from public.posicao
                 where id = any (:'confirmados'::uuid[]) and estado <> 'confirmada'),
     fora as (select count(*) as n, coalesce(string_agg(id::text, ',' order by id), '') as ids from public.vaga
               where id = any (:'vagas'::uuid[]) and estado = 'cancelada'),
     retiradas as (select count(*) as n, coalesce(string_agg(c.id::text, ',' order by c.id), '') as ids
                     from public.candidatura c join public.posicao p on p.id = c.posicao_id where c.estado = 'retirada'
                      and (p.vaga_id = any (:'vagas'::uuid[]) or c.profissional_id = (select x.id from public.profissional x where x.usuario_id = :'id'::uuid)))
select md5(concat_ws('/', :'estado_antes', :'r'::jsonb ->> 'turnos_cancelados', turnos.ids, fora.ids, retiradas.ids)) as marca,
       fora.n - :vagas_antes as vagas_fora, retiradas.n - :retiradas_antes as retiradas_agora from turnos, fora, retiradas \gset
select :'esperado' = '' or :'esperado' = :'marca' as confere \gset
\if :confere
  :fim;
\else
  rollback;
\endif
select format('=> %s|%s|%s|%s|%s', case when :'r'::jsonb ? 'ja_estava_suspensa' then 'sim' else 'nao' end,
              :'r'::jsonb ->> 'turnos_cancelados', :vagas_fora, :retiradas_agora, :'marca');
SQL
}

reativacao() {
  rodar -v id="$1" -v operador="$2" -v justificativa="$3" <<'SQL'
select privado.reativar(:'id'::uuid, :'justificativa', :'operador'::uuid) as r \gset
select '=> ' || case when :'r'::jsonb ? 'ja_estava_ativa' then 'A conta já estava ativa: nada mudou.'
            else 'Conta reativada. Turnos e vagas cancelados na suspensão não voltam sozinhos. Próximo passo: envie o Modelo B (equipe-frila.md, 7).' end;
SQL
}

case "$1" in

  pendentes)
    horas="${2:-24}"
    lista -v horas="$horas" -v banco="$ALVO" <<'SQL'
\pset border 2
\pset expanded auto
\pset title 'Denúncias abertas e o prazo do tipo (24 h; 5 dias úteis só para outro sem foto). Primeiro as com turno que começa antes do prazo'
-- O alvo de cada caso, sem quem denunciou e sem o relato. A vaga vem da denúncia, do turno ou da chamada.
select p.ocorrencia_id          as protocolo,
       to_char(p.criada_em  at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as aberta,
       to_char(p.tratar_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as tratar_ate,
       case when p.vencida then 'VENCIDA' else 'no prazo' end as prazo,
       to_char(h.inicio at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as turno_antes_do_prazo,
       p.motivo,
       -- Contra um profissional, a casa da vaga é quem denunciou: a coluna diz só de onde veio.
       case when o.usuario_id is not null then case when o.turno_id is not null then 'de um turno' when o.chamada_id is not null then 'de uma chamada' else 'não ligada a uma vaga' end
            when v.id is not null then format('%s · %s · %s · casa %s', v.id, f.nome, to_char(v.inicio_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'), ev.nome)
            when e.id is not null then format('não ligada a uma vaga · casa %s, %s vaga(s) publicada(s) ou futura(s): ./scripts/moderar.sh %s vagas %s', e.nome,
                   (select count(*) from public.vaga x where x.estabelecimento_id = e.id and (x.estado = 'publicada' or x.inicio_em > privado.agora())), :'banco', e.id)
            else 'não ligada a uma vaga' end as vaga,
       case when u.id is not null then format('%s · %s', u.id, u.nome) end as conta
  from privado.moderacao_pendente((:'horas' || ' hours')::interval) p
  join public.ocorrencia o on o.id = p.ocorrencia_id
 cross join lateral (select privado.turno_antes_da_decisao(p.ocorrencia_id, p.tratar_ate) as inicio) h
  left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
  left join public.vaga v on v.id = coalesce(d.vaga_id,
         (select q.vaga_id from public.turno t join public.posicao q on q.id = t.posicao_id where t.id = o.turno_id),
         (select c.vaga_id from public.chamada c where c.id = o.chamada_id))
  left join public.funcao f on f.id = v.funcao_id
  left join public.estabelecimento ev on ev.id = v.estabelecimento_id
  left join public.estabelecimento e on e.id = o.estabelecimento_id
  left join public.usuario u on u.id = o.usuario_id
 order by h.inicio nulls last, p.criada_em;
SQL
    VAZIA="nenhum aviso de apagamento sem confirmação" lista <<'SQL'
\pset border 2
\pset title 'Avisos de apagamento sem confirmação há mais de um dia (moderar.sh avisos-sem-confirmacao <operador>)'
select a.protocolo, to_char(min(a.pedido_desde) at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as pedido_desde,
       to_char(min(a.vence_em) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vence_em
  from privado.avisos_sem_confirmacao() a
 group by a.protocolo having min(a.pedido_desde) <= privado.agora() - interval '24 hours'
 order by min(a.vence_em), 1;
SQL
    ;;

  # Por onde procurar quando a denúncia é da casa e não diz a vaga.
  vagas)
    VAZIA="nenhuma vaga publicada ou futura"
    lista -v casa="${2:?casa_id}" <<'SQL'
\pset border 2
\pset title 'Vagas publicadas ou futuras da casa'
select v.id as vaga, f.nome as funcao, to_char(v.inicio_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as dia, v.estado,
       case when privado.vaga_oculta(v.id) then 'oculta' end as moderacao
  from public.vaga v join public.funcao f on f.id = v.funcao_id
 where v.estabelecimento_id = :'casa'::uuid and (v.estado = 'publicada' or v.inicio_em > privado.agora())
 order by v.inicio_em;
SQL
    ;;

  # Estabelecimentos sem ninguém na equipe. A lista não traz o documento.
  casas-sem-ninguem)
    VAZIA="nenhum estabelecimento sem ninguém"
    lista <<'SQL'
\pset border 2
\pset title 'Estabelecimentos sem ninguém na equipe'
select c.casa_id as casa, c.nome, to_char(c.desde at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as sem_equipe_desde, c.documento,
       c.turnos_feitos, case when c.denuncia_aberta then 'sim' else '' end as denuncia_aberta,
       case when c.conta_ja_suspensa then 'sim' else '' end as alguem_ja_suspenso,
       to_char(c.conferida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as conferida, c.situacao
  from privado.casas_sem_ninguem() c;
SQL
    ;;

  conferir-casa)
    rodar -v casa="${2:?casa_id}" -v operador="${3:?operador}" -v justificativa="${*:4}" <<'SQL'
select privado.operacao_conferir_casa(:'casa'::uuid, :'justificativa', :'operador'::uuid) as r \gset
select '=> ' || case :'r'::jsonb ->> 'situacao'
         when 'liberada' then 'Conferido: o documento passa para o próximo cadastro que o pedir.'
         else 'Conferido, mas segue travado: há denúncia em aberto ou suspensão posterior. Veja em casas-sem-ninguem.' end;
SQL
    ;;

  ocultar)        acao_na_vaga operacao_moderar_conteudo "${2:?vaga}" "${3:?operador}" ocultar  "${*:4}" ;;
  reexibir)       DEVOLVE=1; acao_na_vaga operacao_moderar_conteudo "${2:?vaga}" "${3:?operador}" reexibir "${*:4}" ;;
  ocultar-texto)  acao_na_vaga operacao_moderar_texto    "${2:?vaga}" "${3:?operador}" ocultar  "${*:4}" ;;
  reexibir-texto) DEVOLVE=1; acao_na_vaga operacao_moderar_texto    "${2:?vaga}" "${3:?operador}" reexibir "${*:4}" ;;

  # A regra que a equipe aplicou, lida por quem publicou no arquivo dos dados. As chaves estão em supabase/operacao/equipe-frila.md.
  regra)
    psql -qtA -v ocorrencia="${2:?ocorrencia}" -v operador="${3:?operador}" -v regra="${4:?regra}" <<'SQL'
select privado.operacao_gravar_regra(:'ocorrencia'::uuid, :'regra', :'operador'::uuid) as gravou \gset
select privado.como_ficou_no_arquivo(:'ocorrencia'::uuid);
SQL
    echo 'select privado.vagas_sem_resposta();' | psql -qtA
    ;;

  # A decisão some do arquivo dos dados de quem publicou, sem volta por aqui. Quem perguntar é respondido por uma pessoa.
  tirar-do-arquivo)
    psql -qtA -v ocorrencia="${2:?ocorrencia}" -v operador="${3:?operador}" <<'SQL'
select privado.operacao_tirar_do_arquivo(:'ocorrencia'::uuid, :'operador'::uuid) as gravou \gset
select privado.como_ficou_no_arquivo(:'ocorrencia'::uuid);
SQL
    ;;

  retiradas)
    lista <<'SQL'
\pset border 2
\pset title 'Retiradas sem classificação e marcas que esperam a próxima'
select retirada, situacao, sobre, motivo, referencia, to_char(desde at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as desde
  from privado.retiradas_com_motivo();
SQL
    ;;

  # A classificação de uma retirada, pelo número dela. `fora` tira do arquivo dos dados.
  classificar)
    if [ -z "${5:-}" ]; then
      psql -qtA -v retirada="${2:?retirada}" -v operador="${3:?operador}" -v regra="${4:?regra}" <<'SQL'
select privado.operacao_classificar_retirada(:'retirada'::uuid, :'regra', :'operador'::uuid) as gravou \gset
select privado.como_ficou_no_arquivo(:'retirada'::uuid);
SQL
    else
      # Com as respostas, é uma coisa só: quem não pode responder também não classifica por aqui.
      psql -qtA -v retirada="${2:?retirada}" -v operador="${3:?operador}" -v regra="${4:?regra}" -v endereco="$5" \
        -v nome="${6:?nome de quem recebe: sim, nao ou duvida}" <<'SQL'
begin;
select privado.operacao_classificar_retirada(:'retirada'::uuid, :'regra', :'operador'::uuid) as gravou \gset
select jsonb_pretty(privado.operacao_responder_sobre_a_vaga(coalesce(privado.vaga_da_retirada(:'retirada'::uuid),
  (select e.referencia from privado.conteudo_escondido e where e.id = :'retirada'::uuid and e.conteudo = 'texto_vaga')),
  :'endereco', :'nome', :'operador'::uuid));
select privado.como_ficou_no_arquivo(:'retirada'::uuid);
commit;
SQL
    fi
    echo 'select privado.vagas_sem_resposta();' | psql -qtA
    ;;

  corrigir-classificacao)
    : "${2:?retirada}" "${3:?operador}" "${4:?regra}"
    corrigir_no_banco() {
      psql -qtA -v retirada="$2" -v operador="$3" -v regra="$4" -v motivo="${*:5}" -v vista="$VISTA" <<'SQL' || return $?
select set_config('frila.proposta_vista', :'vista', false) \g /dev/null
select privado.operacao_corrigir_classificacao(:'retirada'::uuid, :'regra', :'motivo', :'operador'::uuid) as gravou \gset
select '=> nada mudou ainda: falta outra pessoa rodar o mesmo comando.' where not :'gravou'::boolean;
select privado.como_ficou_no_arquivo(:'retirada'::uuid);
SQL
    echo 'select privado.vagas_sem_resposta();' | psql -qtA
    }
    com_proposta "$2" "$3" corrigir_no_banco "$@"
    ;;

  encerrar)
    psql -tA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v justificativa="${*:4}" <<'SQL'
select jsonb_pretty(privado.operacao_encerrar_denuncia(:'denuncia'::uuid, :'justificativa', :'operador'::uuid));
SQL
    lembrar_da_resposta "$2"
    ;;

  a-responder)
    VAZIA="ninguém esperando resposta"
    lista <<'SQL'
\pset border 2
\pset expanded auto
\pset title 'Denúncias encerradas sem resposta a quem denunciou (prazos contados do registro)'
select ocorrencia_id as protocolo, motivo,
       to_char(analise_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as analise_ate,
       to_char(responder_ate, 'DD/MM') as responder_ate,
       case when responder_ate < (privado.agora() at time zone 'America/Sao_Paulo')::date then 'VENCIDA' else 'no prazo' end as prazo,
       case when conta_excluida then 'sem resposta: conta excluída' else para end as para,
       to_char(informacao_pedida_em at time zone 'America/Sao_Paulo', 'DD/MM') as informacao_pedida,
       case when automatico_nao_saiu then 'o e-mail automático não saiu' end as automatico
  from privado.denuncias_a_responder();
SQL
    # O texto do automático que não saiu, com os mesmos modelos do servidor. Conta excluída não tem a quem mandar.
    nao_sairam=$(psql -qtA <<<'select ocorrencia_id from privado.denuncias_a_responder() where automatico_nao_saiu and not conta_excluida')
    for protocolo in $nao_sairam; do
      printf '\nProtocolo %s: o e-mail automático não saiu. Mande este texto, sem trocar, e registre: respondida %s <operador> automatico_a_mao\n' "$protocolo" "$protocolo"
      dados=$(psql -qtA -v id="$protocolo" <<<"select privado.email_que_nao_saiu(:'id'::uuid)")
      if [ -n "$dados" ]; then
        deno run --no-remote scripts/previa-da-decisao.ts <<<"$dados"
      else
        echo "Não há como refazer o texto: o banco tem este aviso como registrado, sem a data do envio. Confira se ele saiu."
      fi
    done
    ;;

  pedir-dado)
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" <<'SQL'
select privado.operacao_pedir_dado_do_aviso(:'denuncia'::uuid, :'operador'::uuid) as r \gset
select '=> pedido do dado na fila de e-mail. O caso continua aberto, com o mesmo prazo.';
SQL
    ;;

  texto-do-perfil)
    anotar() { # <commit|rollback>
      rodar -v denuncia="$denuncia" -v operador="$operador" -v fim="$1" <<'SQL'
begin;
select privado.operacao_dizer_que_e_o_texto(:'denuncia'::uuid, :'operador'::uuid) \g /dev/null
select '=> ' || linha from privado.operacao_ver_texto_do_perfil(:'denuncia'::uuid, :'operador'::uuid) order by n;
:fim;
SQL
    }
    denuncia="${2:?protocolo}" operador="${3:?operador}"
    previa=$(anotar rollback) || exit 1
    printf '%s\nNada mudou ainda. Para anotar que a denúncia é sobre o texto do perfil, digite CONFIRMO: ' "$previa"
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    anotar commit >/dev/null
    echo "=> anotado no caso. Nada saiu do ar e ninguém foi avisado. Para tirar do ar o que descumpre a regra, rode retirar."
    ;;

  dizer-o-perfil)
    usuario='' casa='' conteudo=''
    case "${4:?usuario, casa ou nenhum}" in usuario) usuario="${5:?id}" ;; casa) casa="${5:?id}" ;; nenhum) ;; *) echo "Diga usuario, casa ou nenhum." >&2; exit 2 ;; esac
    # "-" quando o aviso já diz o que é.
    case "${6:?foto, texto ou -}" in foto) conteudo=foto_perfil ;; texto) conteudo=texto_perfil ;; -) ;; *) echo "Diga foto, texto ou -." >&2; exit 2 ;; esac
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v usuario="$usuario" -v casa="$casa" -v conteudo="$conteudo" -v motivo="${*:7}" <<'SQL'
select privado.operacao_dizer_o_perfil(:'denuncia'::uuid, nullif(:'usuario', '')::uuid, nullif(:'casa', '')::uuid, :'operador'::uuid,
                                       :'motivo', nullif(:'conteudo', '')) as r \gset
select '=> anotado no caso. Nada saiu do ar e ninguém foi avisado. No caso com criança ou adolescente, esconda com separar; nos outros, decida com retirar, manter ou fora.';
SQL
    ;;

  marca)
    # Sem indício pede o motivo que vai no e-mail: foto, dados (de criança ou adolescente) ou trabalho (menor de 18 trabalhando).
    # Texto com teor sexual sobre menor é sempre indicio.
    aviso='' inicio=5
    case "${4:?nao-menor, sem-indicio ou indicio}" in
      nao-menor|indicio) ;;
      sem-indicio) case "${5:?foto, dados ou trabalho}" in foto|dados|trabalho) aviso="$5"; inicio=6 ;; *) echo "Diga foto, dados ou trabalho." >&2; exit 2 ;; esac ;;
      *) echo "Diga nao-menor, sem-indicio ou indicio." >&2; exit 2 ;;
    esac
    # A marca nao-menor pode desfazer a separação, agora ou quando o último caso do conteúdo for marcado: pede sempre CONFIRMO.
    if [ "$4" = nao-menor ]; then
      printf 'Marcar nao-menor pode DESFAZER A SEPARAÇÃO, agora ou quando o último caso do conteúdo for marcado: o aviso e o conteúdo que ela segurava seguem o caminho comum.\nNada mudou ainda. Para registrar, digite CONFIRMO: '
      read -r resposta || resposta=""
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    fi
    marcar_no_banco() {
      rodar -v denuncia="$2" -v operador="$3" -v marca="${4//-/_}" -v aviso="$aviso" -v motivo="${*:$inicio}" -v vista="$VISTA" <<'SQL'
select set_config('frila.proposta_vista', :'vista', false) \g /dev/null
select privado.operacao_marcar_menor(:'denuncia'::uuid, :'marca', :'motivo', :'operador'::uuid, nullif(:'aviso', '')) as r \gset
select case when :'r'::jsonb ? 'falta_outra_pessoa' then '=> nada mudou ainda: falta outra pessoa rodar o mesmo comando.' else
       '=> marca registrada: ' || (:'r'::jsonb ->> 'marca')
       || case when :'r'::jsonb ? 'esperando_outro_caso' then '. Há outro caso do mesmo conteúdo sem marca: nada foi solto ainda.' else '' end
       || case when :'r'::jsonb ? 'decisao_anterior' then '. A decisão que já havia sobre o conteúdo continua valendo.' else '' end
       || case when :'r'::jsonb ? 'falta_liberar_com_regra' then '. Há retirada ligada ao caso: agora rode liberar com a regra. Nada foi solto ainda.' else '' end end;
select '=> NADA FOI RETIRADO. Confira o que está no ar e, se preciso, tire à mão.' where :'r'::jsonb ? 'nada_foi_retirado';
-- Solta a separação e o conteúdo ainda espera decisão: liberar e encerrar recusariam, então diga o comando que vale.
select '=> A separação acabou, e o conteúdo ainda espera a decisão. Rode: manter (ou retirar) '
       || string_agg(o.id::text, ',' order by privado.denuncia_se_decide(o.id) desc, o.criada_em, o.id) || ' <operador> "<motivo>"'
  from privado.denuncia_detalhe esta
  join privado.denuncia_detalhe d on d.escondido_id = esta.escondido_id
  join public.ocorrencia o on o.id = d.ocorrencia_id and o.resolvido_em is null
 where esta.ocorrencia_id = :'denuncia'::uuid and not privado.denuncia_separada(esta.ocorrencia_id)
   and privado.denuncia_espera_decisao(o.id) and not privado.denuncia_separada(o.id)
having count(*) > 0;
select '=> O caso deixa de ser separado.' where not privado.denuncia_separada(:'denuncia'::uuid);
SQL
    }
    # Subir para "há indício" não confirma proposta nenhuma: não passa pela prévia, e a relação conferida é com este caso.
    if [ "$4" = indicio ]; then
      marcar_no_banco "$@"
    else
      com_proposta "${2:?protocolo}" "${3:?operador}" marcar_no_banco "$@"
    fi
    ;;

  decidir-aviso)
    # nao-comunicar: não segue o roteiro de comunicação de violência. Se o caso foi a outro canal, escreva no motivo qual e quando.
    case "${4:?nao-comunicar ou comunicar}" in nao-comunicar|comunicar) ;; *) echo "Diga nao-comunicar ou comunicar." >&2; exit 2 ;; esac
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v decisao="${4//-/_}" -v motivo="${*:5}" <<'SQL'
select privado.operacao_decidir_aviso_menor(:'denuncia'::uuid, :'decisao', :'motivo', :'operador'::uuid) as r \gset
select '=> decisão registrada. ' || case when :'r'::jsonb ? 'esperando_outro_caso' then 'Há outro aviso deste conteúdo esperando decisão: nada foi solto ainda.'
                                       when :'r'::jsonb ->> 'aviso' = 'solto' then 'O aviso da retirada vai aos dois lados.'
                                       else 'O caso segue como indício; ninguém é avisado.' end;
SQL
    ;;

  comunicado)
    # Caso com o indício baixado: o banco confere quem pede, avisa, e só grava com CONFIRMO.
    if ! previa=$(psql -qtA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" 2>&1 <<'SQL'
select '=> ' || privado.ver_baixa_do_indicio(:'denuncia'::uuid, :'operador'::uuid);
SQL
    ); then recusa_do_banco "$previa"; exit 1; fi
    grep -v '^=> ' <<<"$previa" | grep . >&2 || true
    previa=$(sed -n 's/^=> //p' <<<"$previa")
    if [ -n "$previa" ]; then
      printf '%s\nNada mudou ainda. Para registrar, digite CONFIRMO: ' "$previa"
      read -r resposta || resposta=""
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    fi
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v em="${4:?AAAA-MM-DD}" -v canal="${*:5}" <<'SQL'
select privado.operacao_registrar_comunicacao(:'denuncia'::uuid, :'em'::date, :'canal', :'operador'::uuid) as r \gset
select '=> comunicação registrada. Quando a autoridade validar, registre com validado.';
SQL
    ;;

  corrigir-comunicado)
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v em="${4:?AAAA-MM-DD}" -v canal="${5:?canal}" -v motivo="${*:6}" <<'SQL'
select privado.operacao_corrigir_comunicacao(:'denuncia'::uuid, :'em'::date, :'canal', :'motivo', :'operador'::uuid) as r \gset
select '=> data e canal corrigidos.';
SQL
    ;;

  encerrar-repetido)
    # O mesmo conteúdo de um caso já comunicado ou já retirado como "sem indício": liga e encerra, sem marcar indício de novo.
    repetido() { # <commit|rollback>
      rodar -v denuncia="$denuncia" -v operador="$operador" -v caso="$caso" -v motivo="$motivo" -v fim="$1" <<'SQL'
begin;
select privado.operacao_encerrar_repetido(:'denuncia'::uuid, :'caso'::uuid, :'motivo', :'operador'::uuid) as r \gset
select '=> ' || case when :'fim' = 'rollback' then 'Se confirmar, o repetido é ligado ao caso e encerrado.' else 'repetido ligado ao caso e encerrado. Ninguém foi avisado.' end
       || case when :'r'::jsonb ? 'apaga_depois' then ' ATENÇÃO: com isto o original deste conteúdo passa a poder ser apagado, e não tem volta.' else '' end;
:fim;
SQL
    }
    denuncia="${2:?protocolo repetido}" operador="${3:?operador}" caso="${4:?protocolo do caso decidido}" motivo="${*:5}"
    previa=$(repetido rollback) || exit 1
    # Só pergunta quando o encerramento solta o apagamento do original.
    if [[ "$previa" == *ATENÇÃO* ]]; then
      printf '%s\nNada mudou ainda. Para encerrar, digite CONFIRMO: ' "$previa"
      read -r resposta || resposta=""
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    fi
    repetido commit
    ;;

  validado)
    # Validar apaga o original, e não tem volta: primeiro a prévia, que se desfaz. Para confirmar, o começo do protocolo.
    validacao() { # <commit|rollback>
      rodar -v denuncia="$denuncia" -v operador="$operador" -v em="$em" -v fim="$1" <<'SQL'
begin;
select privado.operacao_registrar_validacao(:'denuncia'::uuid, :'em'::date, :'operador'::uuid) as r \gset
-- O caso, sem nome de ninguém: é o que se confere antes de apagar.
select '=> Protocolo ' || g.ocorrencia_id || ': '
       || case d.conteudo when 'foto_perfil' then 'foto do perfil (é foto)' when 'texto_perfil' then 'texto do perfil (é texto)'
            when 'texto_vaga' then 'texto de vaga (é texto)' when 'recado_chamada' then 'recado de chamada (é texto)'
            when 'motivo_cancelamento' then 'motivo de cancelamento (é texto)' else 'conteúdo não identificado' end
       || '. Comunicado em ' || to_char(g.comunicado_em, 'DD/MM/YYYY') || ' por: ' || g.canal
  from privado.guarda_menor g join privado.denuncia_detalhe d on d.ocorrencia_id = g.ocorrencia_id
 where g.ocorrencia_id = :'denuncia'::uuid;
select '=> ' || case
         when :'r'::jsonb ? 'esperando_outro_caso' then 'Há outro caso do mesmo conteúdo sem fim: nada sai nem é encerrado.'
         else 'A guarda vai até ' || to_char((:'r'::jsonb ->> 'guarda_ate')::date, 'DD/MM/YYYY') || '. Ninguém é avisado.'
       end || case
         when (:'r'::jsonb ->> 'apaga')::boolean then ' SERÁ APAGADO, sem volta: ' || case :'r'::jsonb ->> 'o_que' when 'foto' then 'o arquivo da foto e as cópias barradas idênticas.' else 'o texto original.' end
              || case when (:'r'::jsonb ->> 'copias_depois')::boolean then ' Cópia com revisão aberta ou com menos de 72 horas sai depois.' else '' end
         when :'r'::jsonb ->> 'porque' = 'nao_retirado' then ' Nada se apaga: o conteúdo não foi retirado.'
         when :'r'::jsonb ->> 'porque' is not null then ' Nada se apaga: outro caso ou uma ordem de autoridade ainda precisa do original.'
         else '' end;
:fim;
SQL
    }
    denuncia="${2:?protocolo}" operador="${3:?operador}" em="${4:?AAAA-MM-DD}"
    validacao rollback || exit 1
    comeco=$(rodar -v denuncia="$denuncia" <<<"select '=> ' || left(:'denuncia'::uuid::text, 8);") || exit 1
    printf '\nNada mudou ainda. Confira o caso acima. Para registrar a validação, digite as 8 primeiras letras do protocolo: '
    read -r resposta || resposta=""
    [ "$(tr '[:upper:]' '[:lower:]' <<<"$resposta")" = "$comeco" ] || { echo "Nada foi feito." >&2; exit 1; }
    validacao commit
    ;;

  respondida)
    rodar -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v modelo="${4:?F1, F2, F3, automatico_a_mao ou sem_resposta_conta_excluida}" <<'SQL'
select privado.operacao_registrar_resposta_de_denuncia(:'denuncia'::uuid, :'modelo', :'operador'::uuid) as r \gset
select '=> ' || case when (:'r'::jsonb ->> 'ja_estava_registrada')::boolean then format('Já estava registrada (%s): nada mudou.', :'r'::jsonb ->> 'modelo')
         when :'r'::jsonb ->> 'modelo' = 'F3' then 'Pedido de informação registrado. O caso continua aberto: decida dentro do prazo de análise.'
         when :'r'::jsonb ->> 'modelo' = 'sem_resposta_conta_excluida' then 'Baixa registrada: sem resposta, conta excluída.'
         else format('Resposta registrada (%s).', :'r'::jsonb ->> 'modelo') end;
SQL
    ;;

  retirar|manter|fora)
    decisao="$1"; [ "$1" != fora ] || decisao=fora_do_frila
    decidir() {
      psql -tA -v pedacos="${pedacos:-}" -v versao="${versao:-}" -v denuncias="{${1:?protocolo}}" -v decisao="$decisao" -v operador="${2:?operador}" -v motivo="$3" -v codigo="$4" -v publico="$publico" -v regra="$regra" -v campos="$campos" -v endereco="$endereco" <<'SQL'
select set_config('frila.problema_no_endereco', :'endereco', false) \gset
select set_config('frila.pedacos_do_perfil', :'pedacos', false) \gset
select set_config('frila.versao_do_texto', :'versao', false) \gset
select jsonb_pretty(privado.operacao_decidir_denuncia((:'denuncias'::uuid[])[1], :'decisao', :'motivo', :'operador'::uuid, (:'denuncias'::uuid[])[2:], nullif(:'codigo', ''), :'publico'::boolean, nullif(:'regra', ''), string_to_array(nullif(replace(:'campos', ' ', ''), ''), ',')));
SQL
    }
    publico=false regra="" campos="" endereco=""
    exigir_o_deno() { command -v deno >/dev/null || { echo "Nada foi feito: falta o deno nesta máquina, e é ele que monta o texto do e-mail." >&2; exit 1; }; }
    # Denúncia de texto do perfil: os pedaços no ar, para escolher os que descumprem a regra. Nas outras, não escreve nada.
    pedacos=""
    ler_o_texto() {
      psql -qtA -F $'\t' -v denuncia="${1%%,*}" -v operador="${2:?operador}" <<'SQL'
select chave, linha from privado.operacao_ver_texto_do_perfil(:'denuncia'::uuid, :'operador'::uuid) order by n;
select 'versao', current_setting('frila.versao_lida', true);
SQL
    }
    # Recusada pelo banco: diz por quê e, se o texto mudou, mostra a lista de novo.
    recusada() {
      printf '%s\n' "$1" >&2
      recusa_do_banco "$1"
      case "$1" in *'"texto_mudou"'*) ler_o_texto "$2" "$3" | awk -F'\t' '$1!="versao"' | cut -f2- ;; esac
      exit 1
    }
    erros_da_previa=$(mktemp)
    # O temporário sai em qualquer saída daqui em diante, também na interrupção.
    trap 'rm -f "$erros_da_previa"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    if ! lido=$(ler_o_texto "${2:-}" "${3:?operador}" 2>"$erros_da_previa"); then
      recusada "$(cat "$erros_da_previa")" "${2:-}" "${3:-}"
    fi
    cat "$erros_da_previa" >&2
    versao=$(awk -F'\t' '$1=="versao"{print $2; exit}' <<<"$lido")
    visto=$(awk -F'\t' '$1!="versao"' <<<"$lido")
    [ -z "$visto" ] || cut -f2- <<<"$visto"
    # Pede a escolha só quando há linha que se escolha.
    if [ "$decisao" = retirar ] && [ -n "$(awk -F'\t' '$1!=""' <<<"$visto")" ]; then
      printf 'Quais pedaços descumprem a regra? Escolha só esses: números separados por vírgula. '
      read -r numeros
      for numero in ${numeros//,/ }; do
        [[ "$numero" =~ ^[0-9]+$ ]] && chave=$(sed -n "${numero}p" <<<"$visto" | cut -f1) && [ -n "$chave" ] && [[ ",$pedacos," != *",$chave,"* ]] \
          || { echo "Nada foi feito: escolha números da lista, sem repetir." >&2; exit 1; }
        pedacos="$pedacos${pedacos:+,}$chave"
      done
      [ -n "$pedacos" ] || { echo "Nada foi feito: escolha ao menos um pedaço." >&2; exit 1; }
    fi
    if [ "$decisao" = retirar ]; then
      exigir_o_deno
      lista=$(deno run --no-remote scripts/previa-da-decisao.ts regras </dev/null)
      printf 'Qual regra o conteúdo descumpre? Quem publicou vai ler esta frase. Escolha pelo que você viu, e não pelo motivo da denúncia.\nAs Regras da Comunidade...\n'
      sed 's/^[a-z_]* //' <<<"$lista" | cat -n
      printf 'A de crianças e adolescentes: não escolha aqui. Rode separar e depois marca sem-indicio, que retira com essa regra. Na dúvida, deixe separado.\n'
      printf 'Número: '
      read -r numero
      [[ "$numero" =~ ^[1-9]$ ]] && regra=$(sed -n "${numero}p" <<<"$lista" | cut -d' ' -f1)
      [ -n "$regra" ] || { echo "Nada foi feito: escolha um número da lista." >&2; exit 1; }
      printf 'Se for texto, quais campos não podem ser escritos de novo? Marque só o que descumpre a regra: apresentacao, onde_trabalhei, cursos, descricao_pacote, inclui, responsavel_local, traje, observacoes, evento_nome, recado ou motivo, separados por vírgula. Vazio: nenhum.\nCampos: '
      read -r campos
      printf 'Se for texto de vaga: o problema está no endereço escrito (ofensa nele, ou a casa de uma vítima)? Na dúvida, s. (s/n) '
      read -r no_endereco
      case "$no_endereco" in s) endereco=sim ;; n) endereco=nao ;; esac
    fi
    if [ "$decisao" = manter ]; then
      printf 'Quem denunciar o mesmo conteúdo depois pode receber este motivo na hora. Ele cita alguém, ou algo que só esta denúncia contou? (s/n) '
      read -r cita
      [ "$cita" != n ] || publico=true
    fi
    # O erro do banco vai para um arquivo: a prévia é só o que o banco respondeu.
    
    if ! previa=$(decidir "${2:-}" "${3:-}" "${*:4}" "" 2>"$erros_da_previa"); then recusada "$(cat "$erros_da_previa")" "${2:-}" "${3:-}"; fi
    cat "$erros_da_previa" >&2
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    exigir_o_deno
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    printf '\nLeia os textos acima. Nada mudou ainda. Para decidir e enviar, digite CONFIRMO: '
    read -r resposta
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    if ! feito=$(decidir "$2" "$3" "${*:4}" "$codigo" 2>"$erros_da_previa"); then recusada "$(cat "$erros_da_previa")" "$2" "$3"; fi
    cat "$erros_da_previa" >&2
    printf '%s\n' "$feito"
    ;;

  textos-para-marcar)
    lista <<'SQL'
\pset border 2
\pset title 'Textos retirados sem os campos marcados'
select retirada, conteudo, array_to_string(campos, ',') as campos, to_char(retirada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as desde
  from privado.textos_para_marcar();
SQL
    ;;

  # Sem campos: a equipe olhou e não marcou nenhum, e a retirada sai da lista.
  marcar-texto)
    psql -tA -v retirada="${2:?retirada}" -v operador="${3:?operador}" -v campos="${4:-}" <<'SQL'
select jsonb_pretty(privado.operacao_marcar_texto(:'retirada'::uuid, coalesce(string_to_array(nullif(replace(:'campos', ' ', ''), ''), ','), '{}'), :'operador'::uuid));
SQL
    ;;

  # O texto que a pessoa mandou por e-mail. Sai da entrada direto para o psql, por um cano: não vira argumento de processo,
  # variável de ambiente nem arquivo, e vai ao banco como parâmetro, fora do comando que o registro guarda.
  revisar-texto)
    operador="${2:?operador}" liberar=false
    [ "${3:-}" != liberar ] || liberar=true
    [ ! -t 0 ] || echo 'Cole o texto como a pessoa mandou e termine com Ctrl-D.' >&2
    {
      printf '\\set texto '\'
      base64 | tr -d '\n'
      printf \''\n'
      cat <<'SQL'
select jsonb_pretty(privado.operacao_revisar_texto(convert_from(decode($1, 'base64'), 'UTF8'), $2::uuid, $3::boolean)) \bind :texto :operador :liberar \g
SQL
    } | psql -tA -v operador="$operador" -v liberar="$liberar"
    ;;

  # A revisão anual, por lote. A lista não mostra conta, conteúdo nem número de código.
  codigos-para-rever)
    lista <<'SQL'
\pset border 2
\pset title 'Lotes de códigos para rever (tipo e mês de criação)'
select * from privado.lotes_para_rever();
SQL
    ;;

  manter-codigos|apagar-codigos)
    acao="${1%-codigos}" operador="${2:?operador}" tipo="${3:?foto ou texto}" mes="${4:?mês do lote, MM/AAAA}" motivo="${5:?motivo}"
    if [ "$acao" = apagar ]; then
      psql -q -v tipo="$tipo" -v mes="$mes" <<'SQL'
\pset border 2
select * from privado.lotes_para_rever() l where l.tipo = :'tipo' and l.mes = :'mes';
SQL
      printf 'Apagar não se desfaz: o conteúdo volta a poder ser publicado. Os códigos com caso guardado ficam. Para apagar, digite CONFIRMO: '
      read -r resposta
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    fi
    psql -tA -v funcao="operacao_${acao}_codigos" -v tipo="$tipo" -v mes="$mes" -v motivo="$motivo" -v operador="$operador" <<'SQL'
select jsonb_pretty(privado.:"funcao"(:'tipo', :'mes', :'motivo', :'operador'::uuid));
SQL
    ;;

  separar)
    psql -tA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v justificativa="${*:4}" <<'SQL'
select jsonb_pretty(privado.operacao_separar_denuncia(:'denuncia'::uuid, :'justificativa', :'operador'::uuid, true));
SQL
    ;;

  # "Assumi": cala o alerta que toca. Com a peça ainda no ar, só por 30 minutos.
  assumir)
    psql -tA -v protocolo="${2:?protocolo}" -v operador="${3:?operador}" <<'SQL'
select jsonb_pretty(privado.operacao_assumir_toque(:'protocolo', :'operador'::uuid));
SQL
    ;;

  # A escolha vai na mesma transação da liberação: recusada, nada muda.
  liberar)
    psql -tA -v denuncia="${2:?protocolo}" -v operador="${3:?operador}" -v regra="${4:?regra ou sem-retirada}" -v justificativa="${*:5}" <<'SQL'
select jsonb_pretty(privado.operacao_liberar_com_regra(:'denuncia'::uuid, :'justificativa', :'operador'::uuid, :'regra'));
SQL
    echo 'select privado.vagas_sem_resposta();' | psql -qtA
    ;;

  ma-fe|desfazer-ma-fe)
    acao="$1"
    ma_fe() {
      rodar -v denuncia="${1:?protocolo}" -v operador="${2:?operador}" -v motivo="$3" -v acao="$acao" -v codigo="$4" <<'SQL'
select privado.operacao_reconhecer_ma_fe(:'denuncia'::uuid, :'motivo', :'operador'::uuid, :'acao' = 'ma-fe', nullif(:'codigo', '')) as r \gset
select '=> ' || replace(jsonb_pretty(:'r'::jsonb), E'\n', E'\n=> ');
SQL
    }
    previa=$(ma_fe "${2:-}" "${3:-}" "${*:4}" "") || exit 1
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    printf '\nLeia o texto acima. Nada mudou ainda. Para registrar e enviar, digite CONFIRMO: '
    read -r resposta
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    ma_fe "$2" "$3" "${*:4}" "$codigo"
    ;;

  # Quem entra na área da equipe da web. A lista é própria (não é a conta_equipe) e nasce vazia.
  equipe-listar)
    psql -tA <<<'select jsonb_pretty(privado.equipe_listar());'
    ;;
  equipe-conferir)
    [ ! -t 0 ] || printf 'E-mail da conta (não fica gravado): ' >&2
    IFS= read -r email || true
    [ -n "${email:-}" ] || { echo "Faltou o e-mail." >&2; exit 2; }
    printf '%s' "$email" | base64 | tr -d '\n' | {
      read -r codificado || true
      psql -tA -v codificado="$codificado" <<'SQL'
select jsonb_pretty(privado.equipe_conferir(convert_from(decode(:'codificado', 'base64'), 'UTF8')));
SQL
    }
    ;;
  equipe-por|equipe-tirar)
    usuario="${2:?usuario_id}" operador="${3:?operador}" motivo="${*:4}"
    funcao=equipe_por
    [ "$1" = equipe-por ] || funcao=equipe_tirar
    psql -tA -v funcao="$funcao" -v usuario="$usuario" -v operador="$operador" -v motivo="$motivo" <<'SQL'
select jsonb_pretty(privado.:"funcao"(:'usuario'::uuid, :'operador'::uuid, :'motivo'));
SQL
    ;;

  volume)
    lista <<'SQL'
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

  fotos)
    lista <<'SQL'
\pset border 2
\pset title 'Fotos que esperam a decisão de uma pessoa (horário de Brasília)'
select midia_id as midia,
       origem,
       to_char(pedida_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as pedida,
       case when da_casa then 'casa' else 'profissional' end as de,
       em_analise_por as aberta_por,
       to_char(em_analise_ate at time zone 'America/Sao_Paulo', 'HH24:MI') as ate
  from privado.fotos_para_pessoa();
SQL
    ;;

  foto-pedido)
    psql -qtA -v usuario="${2:?usuario_id}" -v chegou="${3:?data e hora em que o e-mail chegou}" -v operador="${4:?operador}" -v casa="${5:-}" -v banco="$ALVO" <<'SQL'
with r as materialized (
  select privado.operacao_registrar_pedido_de_foto(:'usuario'::uuid, (:'chegou')::timestamp at time zone 'America/Sao_Paulo', :'operador'::uuid, nullif(:'casa', '')::uuid) as j
)
select jsonb_pretty(j - 'responda_assim')
       || coalesce(E'\n\nResponda ao e-mail exatamente assim:\n\n' || (j ->> 'responda_assim'), '')
       -- Com `prazo_ate` a resposta já tinha sido registrada: não há hora nova a anotar.
       || case when j ? 'prazo_ate' then '' else
            coalesce(E'\n\nDepois de enviar, registre a hora: ./scripts/moderar.sh ' || :'banco' || ' foto-respondida ' || (j ->> 'pedido_id') || ' "AAAA-MM-DD HH:MM" <operador>', '') end
       -- Sem registro (a barrada que já saiu), não há hora a anotar: guarda-se o e-mail e a resposta.
       || case when j ->> 'resultado' = 'barrada_sem_arquivo' then E'\n\nGuarde o e-mail e a resposta por 5 anos: este pedido não cria registro.' else '' end
  from r;
SQL
    ;;

  foto-respondida)
    psql -qtA -v pedido="${2:?pedido}" -v quando="${3:?data e hora em que a resposta saiu}" -v operador="${4:?operador}" <<'SQL'
select case when privado.operacao_registrar_resposta_de_foto(:'pedido'::uuid, (:'quando')::timestamp at time zone 'America/Sao_Paulo', :'operador'::uuid)
            then 'Resposta registrada.' else 'Este pedido já tinha resposta registrada: o prazo conta da primeira, e nada mudou.' end;
SQL
    ;;

  parecidas)
    lista <<'SQL'
\pset border 2
\pset title 'Fotos barradas só por serem parecidas, esperando a comparação (24 h da recusa)'
select s.midia_id as foto,
       s.protocolo as protocolo_do_caso,
       to_char(s.barrada_em at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as barrada,
       case when s.barrada_em <= privado.agora() - interval '24 hours' then 'VENCIDA' else 'no prazo' end as prazo
  from privado.parecidas_sem_comparar() s
 order by s.barrada_em;
SQL
    ;;

  parecida-ver)
    psql -qtA -v midia="${2:?foto}" -v operador="${3:?operador}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_abrir_parecida(:'midia'::uuid, :'operador'::uuid));
SQL
    ;;

  parecida)
    case "${4:?nao-e ou do-caso}" in do-caso) resposta=do_caso ;; nao-e) resposta=fora ;; *) echo "Diga nao-e ou do-caso. Nada foi feito." >&2; exit 2 ;; esac
    rodar -v midia="${2:?foto}" -v operador="${3:?operador}" -v resposta="$resposta" -v motivo="${*:5}" <<'SQL'
select privado.operacao_comparar_parecida(:'midia'::uuid, :'resposta', :'motivo', :'operador'::uuid) as r \gset
select '=> ' || case when (:'r'::jsonb ->> 'ja_estava_comparada')::boolean then 'Já estava comparada: nada mudou.' else :'r'::jsonb ->> 'o_que_fazer' end;
SQL
    ;;

  denuncia-foto)
    psql -qtA -v oc="${2:?protocolo}" -v operador="${3:?operador}" -v motivo="${*:4}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_ver_foto_da_denuncia(:'oc'::uuid, :'motivo', :'operador'::uuid));
SQL
    ;;
  responder-vaga)
    psql -qtA -v vaga="${2:?vaga}" -v operador="${3:?operador}" -v endereco="${4:?endereço: sim, nao ou duvida}" -v nome="${5:?nome de quem recebe: sim, nao ou duvida}" <<'SQL'
select jsonb_pretty(privado.operacao_responder_sobre_a_vaga(:'vaga'::uuid, :'endereco', :'nome', :'operador'::uuid));
SQL
    ;;
  endereco-no-problema|endereco-sem-problema)
    sim=true; [ "$1" != endereco-sem-problema ] || sim=false
    psql -qtA -v vaga="${2:?vaga}" -v operador="${3:?operador}" -v motivo="${*:4}" -v sim="$sim" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_marcar_endereco_da_vaga(:'vaga'::uuid, :'motivo', :'operador'::uuid, :'sim'::boolean));
SQL
    ;;
  original)
    psql -qtA -v oc="${2:?protocolo}" -v operador="${3:?operador}" -v motivo="${*:4}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_ler_original(:'oc'::uuid, :'motivo', :'operador'::uuid));
SQL
    ;;
  contestacao-aceita)
    aceitar() {
      psql -qtA -v oc="$1" -v operador="$2" -v regra="$3" -v motivo="$4" -v codigo="$5" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_aceitar_contestacao(:'oc'::uuid, :'regra', :'motivo', :'operador'::uuid, nullif(:'codigo', '')));
SQL
    }
    previa=$(aceitar "${2:?protocolo}" "${3:?operador}" "${4:?regra}" "${*:5}" "")
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    ! grep -q '"email_a_mao": true' <<<"$previa" || printf '\nÉ sobre nome: o e-mail a quem publicou vai à mão.\n'
    denuncias_abertas "$previa"
    printf '\nResponda à parte a quem contestou, em até 24 horas (texto em equipe-frila.md).\nNada mudou ainda. Para decidir e enviar, digite CONFIRMO: '
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    resultado=$(aceitar "$2" "$3" "$4" "${*:5}" "$codigo")
    conferir_gravacao "$resultado"
    ;;

  reanalise-desfeita)
    desfazer() {
      psql -qtA -v oc="$1" -v operador="$2" -v motivo="$3" -v codigo="$4" -v justificativa="$5" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_desfazer_reanalise(:'oc'::uuid, :'motivo', :'operador'::uuid, nullif(:'codigo', ''), nullif(:'justificativa', '')));
SQL
    }
    erro_a_parte
    previa=$(desfazer "${2:?protocolo}" "${3:?operador}" "${*:4}" "" "" 2>"$erro") || recusa_de_volta "$(cat "$erro")"
    cat "$erro" >&2
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    printf '%s\n\n' "$previa"
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    ! grep -q '"email_a_mao": true' <<<"$previa" || printf '\nÉ sobre nome: os dois e-mails vão à mão (texto em equipe-frila.md).\n'
    ! grep -q '"motivo_cita_contestacao": true' <<<"$previa" || printf '\nATENÇÃO: o motivo parece citar contestação ou reanálise. O motivo vai aos dois lados: não cite.\n'
    denuncias_abertas "$previa"
    ! grep -q '"ordem_de_autoridade_no_registro": true' <<<"$previa" || printf '\nHÁ ORDEM DE AUTORIDADE sobre este registro. Desfazer não a encerra: o original segue guardado, e o bloqueio de reenvio cai.\n'
    if grep -q '"conta_suspensa": true' <<<"$previa"; then
      printf '\nA CONTA DE QUEM PUBLICOU ESTÁ SUSPENSA. Reveja neste atendimento (equipe-frila.md):\n'
      printf '  1. Só esta decisão sustentava a suspensão: reative e avise.\n  2. Havia outros motivos: outra pessoa avalia se bastam.\n'
      printf '  3. Confira turnos e vagas cancelados, falta ligada ao caso, marca de má-fé e, se a conta foi excluída suspensa, o bloqueio do CNPJ ou CPF.\n'
    fi
    justificativa=""
    pede=""
    ! grep -q '"original_guardado": false' <<<"$previa" || pede="O ORIGINAL JÁ NÃO EXISTE, e não há contestação marcada. Escreva por que desfazer mesmo assim"
    ! grep -q '"mesma_pessoa": true' <<<"$previa" || pede="VOCÊ JÁ DECIDIU NESTE CASO. De preferência, passe a outra pessoa. Para seguir, escreva por que é você de novo"
    if [ -n "$pede" ]; then
      printf '\n%s: ' "$pede"
      read -r justificativa || justificativa=""
    fi
    printf '\nNada mudou ainda. Para desfazer e enviar, digite CONFIRMO: '
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    resultado=$(desfazer "$2" "$3" "${*:4}" "$codigo" "$justificativa" 2>"$erro") || recusa_de_volta "$(cat "$erro")"
    cat "$erro" >&2
    conferir_gravacao "$resultado"
    ;;

  devolver)
    devolver() {
      psql -qtA -v oc="$1" -v operador="$2" -v motivo="$3" -v codigo="$4" -v justificativa="$5" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_devolver_conteudo(:'oc'::uuid, :'motivo', :'operador'::uuid, nullif(:'codigo', ''), nullif(:'justificativa', '')));
SQL
    }
    erro_a_parte
    # O que o banco avisa sai na tela também quando dá certo, e não só na recusa.
    previa=$(devolver "${2:?protocolo}" "${3:?operador}" "${*:4}" "" "" 2>"$erro") || recusa_de_volta "$(cat "$erro")"
    cat "$erro" >&2
    codigo=$(sed -n 's/.*"confirmacao": "\([0-9a-f]*\)".*/\1/p' <<<"$previa")
    [ -n "$codigo" ] || { printf '%s\n' "$previa"; exit 0; }
    printf '%s\n\n' "$previa"
    deno run --no-remote scripts/previa-da-decisao.ts <<<"$previa"
    ! grep -q '"voltou": "parte"' <<<"$previa" || printf '\nSÓ PARTE VOLTA A APARECER. Os e-mails dizem que foi uma parte.\n'
    ! grep -q '"voltou": "nada"' <<<"$previa" || printf '\nNADA VOLTA A APARECER. Os e-mails não dizem que voltou.\n'
    ! grep -q '"motivo_cita_contestacao": true' <<<"$previa" || printf '\nATENÇÃO: o motivo parece citar contestação ou reanálise. O motivo vai aos dois lados: não cite.\n'
    ! grep -q '"copia_guardada_por_ordem": true' <<<"$previa" || printf '\nHÁ ORDEM DE AUTORIDADE sobre este registro: antes de devolver, uma cópia do original é guardada.\n'
    if grep -q '"conta_suspensa": true' <<<"$previa"; then
      printf '\nA CONTA DE QUEM PUBLICOU ESTÁ SUSPENSA. Reveja neste atendimento (equipe-frila.md).\n'
    fi
    justificativa=""
    pede=""
    ! grep -q '"original_guardado": false' <<<"$previa" || pede="O ORIGINAL JÁ NÃO EXISTE e nada volta. Escreva por que desfazer mesmo assim"
    ! grep -q '"mesma_pessoa": true' <<<"$previa" || pede="VOCÊ JÁ DECIDIU NESTE CASO. De preferência, passe a outra pessoa. Para seguir, escreva por que é você de novo"
    if [ -n "$pede" ]; then
      printf '\n%s: ' "$pede"
      read -r justificativa || justificativa=""
    fi
    printf '\nNada mudou ainda. Para devolver e enviar, digite CONFIRMO: '
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    resultado=$(devolver "$2" "$3" "${*:4}" "$codigo" "$justificativa" 2>"$erro") || recusa_de_volta "$(cat "$erro")"
    cat "$erro" >&2
    conferir_gravacao "$resultado"
    ;;

  contestacoes)
    VAZIA="nenhuma contestação aberta" lista -v operador="${2:?operador}" <<'SQL'
set time zone 'America/Sao_Paulo';
select protocolo, conteudo, to_char(chegou_em, 'DD/MM HH24:MI') as chegou, to_char(vence_em, 'DD/MM HH24:MI') as vence,
       case when atrasada then 'ATRASADA' else '' end as situacao
  from privado.operacao_listar_contestacoes(:'operador'::uuid);
SQL
    ;;

  contestacao-chegada)
    psql -qtA -v oc="${2:?protocolo}" -v operador="${3:?operador}" -v quando="${*:4}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_registrar_chegada_da_contestacao(:'oc'::uuid, :'quando'::timestamptz, :'operador'::uuid));
SQL
    ;;

  contestacao|contestacao-respondida)
    acao=$([ "$1" = contestacao ] && echo em_analise || echo respondida)
    psql -qtA -v oc="${2:?protocolo}" -v acao="$acao" -v operador="${3:?operador}" -v motivo="${*:4}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_marcar_contestacao(:'oc'::uuid, :'acao', :'motivo', :'operador'::uuid));
SQL
    ;;

  foto-ver)
    psql -qtA -v midia="${2:?midia}" -v operador="${3:?operador}" <<'SQL'
set time zone 'America/Sao_Paulo';
select jsonb_pretty(privado.operacao_abrir_foto(:'midia'::uuid, :'operador'::uuid));
SQL
    ;;

  foto-aprovar|foto-recusar)
    midia="${2:?midia}" operador="${3:?operador}" motivo=""
    if [ "$1" = foto-recusar ]; then
      decisao=recusar
      motivo="${4:?motivo: foto_inadequada, texto_ou_dado_pessoal ou nao_e_pessoa_ou_servico}"
      nota="${*:5}"
      printf 'Recusar é final: não há nova análise, e o arquivo é apagado em 24 horas. Para recusar, digite CONFIRMO: '
      read -r resposta
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    else
      decisao=aprovar
      nota="${*:4}"
    fi
    psql -qtA -v midia="$midia" -v operador="$operador" -v decisao="$decisao" -v motivo="$motivo" -v nota="$nota" <<'SQL'
select jsonb_pretty(privado.operacao_decidir_foto(:'midia'::uuid, :'decisao', :'motivo', :'nota', :'operador'::uuid));
SQL
    ;;

  suspender)
    usuario="${2:?usuario_id}" operador="${3:?operador}" motivo="${*:4}"
    previa=$(suspensao rollback) || exit 1
    IFS='|' read -r ja turnos vagas candidaturas marca <<<"$previa"
    [ "$ja" != sim ] || { echo "A conta já está suspensa: nada a fazer."; exit 0; }
    separado=$(rodar -v id="$usuario" <<'SQL'
select '=> ' || privado.conta_com_caso_separado(:'id'::uuid);
SQL
    ) || exit 1
    [ "$separado" != true ] || printf '\nATENÇÃO: há caso separado desta conta. O aviso de suspensão pode alertar a pessoa antes da hora. Confira o roteiro antes de confirmar.\n'
    printf '\nO que a pessoa vai ler, no app e no arquivo dos dados dela:\n  "%s"\n' "$motivo"
    while :; do
      printf 'O que vai acontecer:\n  turnos futuros cancelados: %s\n  vagas que saem: %s\n  candidaturas retiradas: %s\n' "$turnos" "$vagas" "$candidaturas"
      printf '  A pessoa recebe o aviso no app, sem o motivo, e NÃO recebe e-mail sozinha: o Modelo A é enviado à mão.\n'
      printf '\nPara suspender, digite CONFIRMO: '
      read -r resposta || resposta=""
      [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
      confirmada=$marca
      feito=$(suspensao commit "$confirmada") || exit 1
      IFS='|' read -r ja turnos vagas candidaturas marca <<<"$feito"
      [ "$ja" != sim ] || { echo "A conta já foi suspensa por outra pessoa: nada mudou."; exit 1; }
      [ "$marca" != "$confirmada" ] || break
      printf '\nA conta mudou desde a prévia: nada foi feito. Confira de novo e confirme outra vez.\n'
    done
    echo "Conta suspensa. Turnos cancelados: $turnos. Vagas que saíram: $vagas. Candidaturas retiradas: $candidaturas."
    echo "Próximo passo: envie o Modelo A por e-mail (supabase/operacao/equipe-frila.md, 7)."
    ;;

  reativar)
    reativacao "${2:?usuario_id}" "${3:?operador}" "${*:4}"
    ;;

  marcar-suporte)
    psql -q -v ocorrencia="${2:?ocorrencia}" -v operador="${3:?operador}" -v motivo="${4:?denuncia ou pedido_de_dados}" <<'SQL'
select privado.operacao_marcar_suporte(:'ocorrencia'::uuid, :'motivo', :'operador'::uuid) as gravou \gset
select ocorrencia_id, motivo, to_char(marcada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as marcada_em
  from privado.suporte_guarda_longa where ocorrencia_id = :'ocorrencia'::uuid;
SQL
    ;;

  fechar-chamado)
    chave=ocorrencia_id
    [[ "${2:?ocorrencia ou protocolo curto}" =~ ^[0-9A-Fa-f]{8}$ ]] && chave=protocolo_curto
    chamado=(-v "$chave=$2")
    [ -z "${3:-}" ] || chamado+=(-v resultado="${*:3}")
    psql "${chamado[@]}" < supabase/operacao/fechar-chamado-sem-email.sql
    ;;

  nome-trocar|nome-devolver|nome-retirar|nome-novo)
    acao=${1#nome-} denuncia=${2:?protocolo} operador=${3:?operador} novo=""
    if [ "$acao" = novo ]; then novo=${4:?nome que a pessoa escolheu}; motivo=${*:5}; else motivo=${*:4}; fi
    trocar_o_nome() {
      psql -tA -v denuncia="$denuncia" -v operador="$operador" -v acao="$acao" -v motivo="$motivo" -v novo="$novo" <<'SQL'
select jsonb_pretty(privado.operacao_trocar_nome(:'denuncia'::uuid, :'operador'::uuid, :'acao', :'motivo', nullif(:'novo', '')));
SQL
    }
    if [ "$acao" = devolver ]; then
      saida=$(trocar_o_nome 2>&1) || recusa_de_volta "$saida"
      printf '%s\n' "$saida"
    else
      trocar_o_nome
    fi
    ;;

  ordem-marcar)
    case "${2:?conta, casa, vaga, chamada ou denuncia}" in
      conta|vaga|chamada) alvo=$2 ;;
      casa) alvo=estabelecimento ;;
      denuncia) alvo=ocorrencia ;;
      *) echo "Diga conta, casa, vaga, chamada ou denuncia." >&2; exit 2 ;;
    esac
    ate="${5:?AAAA-MM-DD ou sem-data}"
    [ "$ate" != sem-data ] || ate=""
    pecas="${7:-}"
    [ "$alvo" != conta ] || [ -n "$pecas" ] || { echo "Na ordem sobre a conta, diga as peças que o ofício pede (perfil, nome, vaga, chamada, ocorrencia, estabelecimento, email, foto). Nada foi feito." >&2; exit 2; }
    {
      cat <<'SQL'
begin;
\if :sem_pecas
select privado.operacao_marcar_ordem(:'alvo', :'id'::uuid, :'referencia', nullif(:'ate', '')::date, :'operador'::uuid) as ordem \gset
\else
select privado.operacao_marcar_ordem(:'alvo', :'id'::uuid, :'referencia', nullif(:'ate', '')::date, :'operador'::uuid, string_to_array(:'pecas', ',')) as ordem \gset
\endif
select '=> Ordem marcada: ' || :'ordem';
SQL
      sql_do_resumo
      echo 'commit;'
    } | rodar -v alvo="$alvo" -v id="${3:?id ou protocolo}" -v operador="${4:?operador}" -v ate="$ate" -v referencia="${6:?número do ofício ou do processo}" \
          -v pecas="${pecas// /}" -v sem_pecas="$([ -z "$pecas" ] && echo true || echo false)"
    ;;

  ordens)
    VAZIA="nenhuma ordem em vigor" lista -v operador="${2:?operador}" <<'SQL'
select ordem_id as ordem, alvo, alvo_id as sobre, referencia, array_to_string(pecas, ',') as pecas,
       coalesce(to_char(vale_ate, 'DD/MM/YYYY'), 'até ser encerrada') as vale, to_char(criada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as desde
  from privado.operacao_listar_ordens(:'operador'::uuid);
SQL
    ;;

  ordem-resumo)
    # Para uma segunda pessoa conferir. O resumo ensaia o encerramento por dentro e desfaz; a transação inteira também se desfaz.
    # A situação da ordem vem depois dele: quem tem relação com o caso recebe a recusa antes de qualquer linha.
    {
      echo 'begin;'
      sql_do_resumo
      cat <<'SQL'
select case when (:'r'::jsonb ->> 'encerrada')::boolean then '=> Ordem encerrada: ela já não segura nada.'
            when (:'r'::jsonb ->> 'vale_ate')::date < (privado.agora() at time zone 'America/Sao_Paulo')::date
              then '=> A data desta ordem passou: ela já não segura nada.'
            else '=> Ordem em vigor.' end
union all
select '=> Sem aviso de cópia incompleta nesta ordem.' where :'r'::jsonb ->> 'copia_do_perfil' is null;
rollback;
SQL
    } | rodar -v ordem="${2:?ordem}" -v operador="${3:?operador}"
    ;;

  ordem-copiar-perfil)
    copiar() {
      { motivo_na_entrada "$3"; cat <<'SQL'
select '=> ' || privado.operacao_copiar_perfil_na_ordem(:'ordem'::uuid, current_setting('moderar.motivo'), :'operador'::uuid, nullif(:'codigo', ''), :'hipotese')::text;
SQL
      } | rodar -v ordem="$1" -v operador="$2" -v codigo="$4" -v hipotese="$hipotese"
    }
    hipotese="${4:?perfil_de_hoje ou prova_do_denunciado}"
    [ $# -le 4 ] || { echo "O motivo é pedido na tela, não na linha de comando. Nada foi feito." >&2; exit 2; }
    printf 'Digite o motivo da cópia, sem o texto do perfil nem dado de quem denunciou: '
    read -r motivo || motivo=""
    previa=$(copiar "${2:?ordem}" "${3:?operador}" "$motivo" "") || exit 1
    numero() { sed -n "s/.*\"$1\": \"\{0,1\}\([0-9a-f]*\).*/\1/p" <<<"$previa"; }
    codigo=$(numero confirmacao)
    [ -n "$codigo" ] || { echo "O banco não respondeu o que era esperado. Nada foi feito." >&2; exit 1; }
    printf 'Vai para a guarda o texto que o perfil tem agora: %s trecho(s), %s caracteres. Nada mudou ainda. Para copiar, digite CONFIRMO: ' \
      "$(numero trechos)" "$(numero caracteres)"
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    saida=$(copiar "$2" "$3" "$motivo" "$codigo") || exit 1
    grep -q '"confirmada": true' <<<"$saida" || { echo "Nada foi feito: o perfil mudou. Rode de novo." >&2; exit 1; }
    echo "Texto do perfil copiado para a guarda."
    ;;

  ordem-judicial)
    printf 'A ordem judicial libera a leitura de recado e de motivo de cancelamento, e não se desfaz. Marque só se há ordem de juiz.\nPara marcar, digite CONFIRMO: '
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    rodar -v ordem="${2:?ordem}" -v operador="${3:?operador}" <<'SQL' || exit 1
select privado.operacao_marcar_ordem_judicial(:'ordem'::uuid, :'operador'::uuid) as ok \gset
select '=> Ordem anotada como judicial.';
SQL
    ;;

  ordem-ler-retiradas)
    ordem="${2:?ordem}" operador="${3:?operador}"
    [ $# -le 3 ] || { echo "O motivo é pedido na tela, não na linha de comando. Nada foi feito." >&2; exit 2; }
    [ -t 0 ] && [ -t 1 ] || { echo "Este comando mostra o texto de uma pessoa: rode num terminal, sem redirecionar a entrada nem a saída." >&2; exit 2; }
    printf 'Para ler o texto, digite o motivo, sem o texto retirado nem dado de quem denunciou: '
    read -r motivo || motivo=""
    # O texto vai do banco direto para a tela: não passa por variável, arquivo nem argumento.
    { motivo_na_entrada "$motivo"; cat <<'SQL'
select privado.operacao_ler_retiradas_da_ordem(:'ordem'::uuid, current_setting('moderar.motivo'), :'operador'::uuid);
SQL
    } | psql -qtA -P pager=off -v ordem="$ordem" -v operador="$operador" || exit 1
    printf '\nA leitura ficou anotada. Na resposta à autoridade, leve só o que o ofício pede.\n'
    ;;

  ordem-copiar-escondido)
    ordem="${2:?ordem}" outra="${3:?protocolo da outra denúncia}" operador="${4:?operador}" hipotese="${5:?texto_escondido ou prova_do_denunciado}"
    [ $# -le 5 ] || { echo "O motivo é pedido na tela, não na linha de comando. Nada foi feito." >&2; exit 2; }
    # O texto vai do banco direto para a tela: não passa por variável, arquivo nem argumento.
    [ -t 0 ] && [ -t 1 ] || { echo "Este comando mostra o texto de uma pessoa: rode num terminal, sem redirecionar a entrada nem a saída." >&2; exit 2; }
    printf 'Para ler o texto, digite o motivo, sem o texto do perfil nem dado de quem denunciou: '
    read -r motivo || motivo=""
    # A chave liga a confirmação a esta leitura.
    chave=$(psql -qtA <<<'select gen_random_uuid()') || exit 1
    { motivo_na_entrada "$motivo"; chave_na_entrada "$chave"; cat <<'SQL'
select privado.operacao_ver_escondido(:'ordem'::uuid, :'outra'::uuid, current_setting('moderar.motivo'), :'operador'::uuid, current_setting('moderar.chave')::uuid);
SQL
    } | psql -qtA -P pager=off -v ordem="$ordem" -v outra="$outra" -v operador="$operador" || exit 1
    printf '\nA leitura ficou anotada. Copie só se a ordem pede este texto ou se há prova de que é o mesmo; parecido não serve.\nPara copiar, digite os números dos trechos conferidos, separados por vírgula (vazio para desistir): '
    read -r trechos || trechos=""
    trechos=${trechos// /}
    [[ "$trechos" =~ ^[0-9]+(,[0-9]+)*$ ]] || { echo "Nada foi feito." >&2; exit 1; }
    printf 'Vai para a guarda desta ordem: trecho(s) %s. Para copiar, digite CONFIRMO: ' "$trechos"
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    { motivo_na_entrada "$motivo"; chave_na_entrada "$chave"; cat <<'SQL'
select privado.operacao_copiar_escondido_na_ordem(:'ordem'::uuid, :'outra'::uuid, :'trechos'::integer[], current_setting('moderar.motivo'), :'operador'::uuid, :'hipotese', current_setting('moderar.chave')::uuid) as r \gset
select '=> Copiado para a guarda: ' || (:'r'::jsonb ->> 'trechos') || ' trecho(s), ' || (:'r'::jsonb ->> 'caracteres') || ' caracteres.';
SQL
    } | rodar -v ordem="$ordem" -v outra="$outra" -v operador="$operador" -v trechos="{$trechos}" -v hipotese="$hipotese"
    ;;

  ordem-encerrar)
    ordem="${2:?ordem}" operador="${3:?operador}"
    sql_do_resumo | rodar -v ordem="$ordem" -v operador="$operador" || exit 1
    printf '\nEncerrada a ordem, o que só ela segura volta ao prazo de sempre e pode ser apagado na próxima limpeza, sem volta.\nFale com o Jurídico antes. Nada mudou ainda. Para encerrar, digite CONFIRMO: '
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    rodar -v ordem="$ordem" -v operador="$operador" <<'SQL'
select privado.operacao_encerrar_ordem(:'ordem'::uuid, :'operador'::uuid) as ok \gset
select '=> Ordem encerrada.';
SQL
    ;;

  avisos-sem-confirmacao)
    VAZIA="nenhum aviso esperando confirmação" lista -v operador="${2:?operador}" <<'SQL'
\pset border 2
\pset title 'Avisos de apagamento sem confirmação'
select protocolo, to_char(pedido_desde at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as pedido_desde,
       to_char(vence_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vence_em,
       to_char(confirmar_a_partir_de at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI') as confirmar_a_partir_de,
       segura_hoje
  from privado.operacao_listar_avisos_sem_confirmacao(:'operador'::uuid);
SQL
    ;;

  confirmar-aviso)
    protocolo="${2:?protocolo}" operador="${3:?operador}" motivo="${*:4}"
    [ -n "$motivo" ] || { echo "Diga o motivo." >&2; exit 2; }
    # O caso aparece antes do CONFIRMO, e só pelo protocolo inteiro.
    inteiro='^([0-9a-fA-F]{32}|[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})$'
    [[ "$protocolo" =~ $inteiro ]] ||
      { echo "Use o protocolo inteiro, de avisos-sem-confirmacao: o começo não serve. Nada foi feito." >&2; exit 1; }
    caso=$(rodar -v protocolo="$protocolo" -v operador="$operador" <<'SQL'
with c as (select * from privado.operacao_listar_avisos_sem_confirmacao(:'operador'::uuid, :'protocolo'::uuid))
select '=> Protocolo ' || protocolo || ' · vence em ' || to_char(vence_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')
       || ' · segura hoje: ' || segura_hoje from c
union all
select '=> fora da lista' where not exists (select 1 from c);
SQL
) || exit 1
    if [ "$caso" = 'fora da lista' ]; then
      echo "Este protocolo não está na lista de avisos-sem-confirmacao. Pode já estar confirmado. Nada foi feito." >&2
      exit 1
    fi
    printf '%s\n\nConfirmar é atestar que o aviso chegou à equipe, e não autorizar o apagamento: o que segura o caso continua\nsegurando. Passados o prazo e os dias de espera, o que não estiver segurado se apaga, sem volta.\nNada mudou ainda. Para confirmar, digite CONFIRMO: ' "$caso"
    read -r resposta || resposta=""
    [ "$resposta" = CONFIRMO ] || { echo "Nada foi feito." >&2; exit 1; }
    rodar -v protocolo="$protocolo" -v operador="$operador" -v motivo="$motivo" <<'SQL'
select privado.operacao_confirmar_aviso_a_mao(:'protocolo', :'motivo', :'operador'::uuid) ->> 'protocolo' as feito \gset
select '=> Aviso ' || :'feito' || ' confirmado à mão.';
SQL
    ;;

  *) ajuda ;;
esac
