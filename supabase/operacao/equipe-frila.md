# Procedimento Operacional: Equipe Frila

Este documento padroniza a rotina operacional da Equipe Frila no atendimento a suporte, denúncias, contestações de suspensão, revisão de despacho e solicitações de direitos dos titulares (LGPD).

Requisitos e diretrizes: **D01 a D16, RN13, RN15, RF23, RF25, RF26, RF27, UC14, UC15, UC17, contrato 0.2.40 e Diretriz 1.2 da App Store**.

---

## 1. Rotina Diária e Prazos de Atendimento

A caixa oficial (`suporte@frilabr.com`) e a fila de ocorrências do banco de dados são monitoradas diariamente por membros designados da Equipe Frila.

| Tipo de Demanda | Prazo Máximo de Tratamento | SLA / Fundamento |
|---|---|---|
| **Denúncia de conteúdo (vagas)** | **Até 24 horas** | Diretriz 1.2 da App Store |
| **Denúncia entre partes com foto (`midia_id`) ou de motivo `risco_seguranca`, `assedio` ou `discriminacao`** | **Até 24 horas** | Regra do Cauê, 24/11/2026 (alerta `moderacao_vencida`) |
| **Foto de perfil denunciada por qualquer motivo, com o esconder ligado** | **Até 24 horas** | A foto some na 1ª denúncia e volta se ela não se confirmar (Cauê, 24/12/2026) |
| **Denúncia de motivo `conteudo_intimo` ou `violencia_mulher`** | **2 ou 6 horas com o conteúdo no ar; 24 horas depois de escondido** | Decreto 12.976/2026, arts. 7º e 12 (`privado.denuncia_decidir_ate`, contrato 0.2.139) |
| **Denúncia entre partes de motivo `outro` sem foto** | **Até 5 dias úteis** | RN13 / RF26 / UC17 |
| **Contestação de suspensão** | **Até 5 dias úteis** | RN13 / UC15 |
| **Revisão de despacho ("Por que recebo vagas")** | **Até 5 dias úteis** | RF27 / LGPD art. 20 |
| **Solicitação de dados do titular (LGPD)** | **Até 5 dias úteis** | LGPD art. 18 / RF25 |
| **Suporte a partir do turno (via e-mail `suporte@frilabr.com`)** | **Até 5 dias úteis** | RF23 / UC14 / D1=C / Contrato 0.2.40 |
| **Suporte geral e dúvidas** | **Até 5 dias úteis** | UC14 |
| **Resposta por e-mail a quem denunciou** | **Até 5 dias úteis do registro da denúncia** | Política, Termos, Regras e Suporte |

### 1.1. Em qual banco, e como ligar

**Nada aqui escolhe o banco sozinho.** O `moderar.sh` recebe o banco antes do comando: `local`, o Supabase do próprio computador, para ensaiar; ou o nome de um **serviço do psql**, que liga a um servidor. O `psql` direto usa o mesmo serviço. **Peça o serviço a quem cuida do servidor:** o nome, o endereço, a porta, a conta e a senha. Nada disso entra neste repositório.

**O que instalar**
- O cliente do PostgreSQL (`psql`), versão 16 ou mais nova. No macOS: `brew install libpq` e `export PATH="$(brew --prefix libpq)/bin:$PATH"`. No Linux, o pacote `postgresql-client` nessa versão.
- O `deno` (`brew install deno`, ou o instalador de deno.com): `retirar`, `manter`, `fora`, `ma-fe` e `desfazer-ma-fe` usam para mostrar os e-mails antes.
- Este repositório. Os comandos deste manual rodam a partir da pasta dele.
- Docker e Supabase, só para o `local`.

**O serviço** fica em `~/.pg_service.conf`, com os dados que você receber:

```
[<serviço>]
host=<endereço>
port=<porta>
dbname=postgres
user=<conta>
sslmode=require
```

A senha fica em `~/.pgpass`, numa linha `<endereço>:<porta>:postgres:<conta>:<senha>`, com `chmod 600 ~/.pgpass`. Senha e endereço nunca vão na linha de comando. Para conferir a ligação:

```bash
psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -c "select 1"
./scripts/moderar.sh <serviço> pendentes
```

- **Leia a primeira linha.** Todo comando do `moderar.sh` começa dizendo em que banco está. Sem a marca de teste no banco, ele manda tratar como servidor real: confira o nome do serviço.
- **Lista vazia** responde "nenhuma pendência" e diz de que banco é.
- **O serviço precisa levar a um servidor.** Sem `host`, ou apontando para o próprio computador, o `moderar.sh` recusa: o do computador é o `local`.
- **Mudar algo num servidor** pede que se digite o nome do serviço. Sem terminal interativo, o comando recusa. Ler não pede nada.
- **No `psql` direto**, mantenha o `-v ON_ERROR_STOP=1`: sem ele, uma recusa do banco sai como se tivesse dado certo. Antes de um comando que muda algo, confira o serviço escrito na linha.

Nos comandos abaixo, `<banco>` é `local` ou o serviço, e `<serviço>` é o serviço.

---

## 2. Triagem e Consulta de Chamados Pendentes

Os operadores devem executar o script `consultar-ocorrencias.sql` via console ou executar a query no painel seguro do Supabase:

```bash
psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -f supabase/operacao/consultar-ocorrencias.sql
```

A consulta classifica por prioridade, destacando chamados com prazo crítico de 24h (Diretriz 1.2 e denúncia com foto ou de motivo `risco_seguranca`, `assedio` ou `discriminacao`) antes dos demais prazos regulamentares de 5 dias úteis (suporte, LGPD e denúncia de motivo `outro` sem foto). O `prioridade_sla` de denúncia usa a mesma regra do alerta `moderacao_vencida` e de `privado.moderacao_pendente` (`privado.denuncia_decidir_ate`).

Campos retornados na consulta:
- `vaga_id` e `vaga`: a vaga do caso (função e dia), que vem da denúncia, do turno ou da chamada. "não ligada a uma vaga" quando não há nenhuma das três.
- `ocorrencia_id`: identificador UUID único da ocorrência no banco.
- `protocolo_curto`: 8 primeiros caracteres hexadecimais em maiúsculas gerados a partir do UUID (`protocoloCurto(id)`), correspondente ao assunto do e-mail.
- `tipo`: tipo da ocorrência (`suporte`, `denuncia`, `contestacao_suspensao`, `revisao_despacho`, `cancelamento`).
- `origem`: canal de abertura (`app` para chamados abertos pelo aplicativo via RPC `abrir_suporte`, `operacao` para procedimentos internos da equipe, ou nulo para legadas).
- `motivo`: motivo ou categoria do chamado (para suporte: `endereco`, `atraso`, `conduta`, `seguranca`, `outro`).
- `turno_id`: UUID do turno vinculado ao chamado de suporte ou denúncia.
- `chamada_id`: UUID da chamada direta em que a denúncia foi feita (CD-S13); nulo quando ela não veio de uma chamada. Só a referência: o recado da chamada não entra na fila (RN15).
- `criada_em` e `prazo_limite`: data de abertura e SLA limite em dias úteis calculado por `privado.prazo_de_resposta`.
- `prioridade_sla`: classificação visual de prazo.
- `autor_nome`, `autor_perfil`: dados cadastrais do autor obtidos por join interno (`usuario`).
- `relato`: texto livre da ocorrência (nulo para chamados de suporte, garantindo privacidade e LGPD).

**Qual é o alvo.** `./scripts/moderar.sh <banco> pendentes` mostra, em cada denúncia, a vaga (id, função, dia e casa) e a conta. Contra um profissional, a coluna diz só "de um turno" ou "de uma chamada". Quando a denúncia é da casa e não diz a vaga, ele diz quantas vagas publicadas ou futuras a casa tem, e `./scripts/moderar.sh <banco> vagas <casa_id>` as lista.

**Sigilo.** Não comente fora da equipe o que as telas do `moderar.sh` mostram.

Os blocos de SQL deste manual rodam no `psql` aberto no serviço:

```bash
psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>"
```

**O protocolo curto.** Nos comandos de denúncia do `moderar.sh`, `<protocolo>` pode ser o `ocorrencia_id` inteiro ou o começo dele, com 8 letras ou mais, como vem no assunto do e-mail e no alerta. O script mostra o inteiro que usou, e recusa sem gravar nada quando o começo serve a mais de uma denúncia ou a nenhuma. O `regra`, o `tirar-do-arquivo`, o `marcar-suporte` e o SQL pedem o `ocorrencia_id` inteiro; para achá-lo:

```sql
select o.id as ocorrencia_id, o.tipo, o.motivo, to_char(o.criada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as aberta,
       u.nome as quem_abriu, o.turno_id, o.resolvido_em is not null as resolvida
  from public.ocorrencia o
  join public.usuario u on u.id = o.autor_id
 where upper(left(replace(o.id::text, '-', ''), 8)) = upper('<protocolo curto>')
 order by o.criada_em;
```

**Se vierem duas linhas** (dois casos com os mesmos 8 caracteres), não rode comando nenhum antes de saber qual é: compare o tipo, a data de abertura e quem abriu com o e-mail que chegou.

**Só a fila de suporte aberta pelo app:**

```sql
select o.id as ocorrencia_id, upper(left(replace(o.id::text, '-', ''), 8)) as protocolo_curto, o.motivo, o.turno_id,
       to_char(o.criada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as aberta
  from public.ocorrencia o
 where o.tipo = 'suporte' and o.origem = 'app' and o.resolvido_em is null
 order by o.criada_em;
```

> 🔒 **Sigilo e LGPD (RN15):** Os relatos dos usuários contêm dados pessoais e confidenciais. É expressamente vedado compartilhar prints ou textos de relatos fora do ambiente operacional seguro.

### Texto de perfil denunciado

Vale para qualquer motivo, com a chave da denúncia urgente ligada. Decida em até 24 horas quando for assédio ou discriminação.

1. A denúncia chegou sem dizer o conteúdo e é sobre o que a pessoa escreveu no perfil: `./scripts/moderar.sh <banco> texto-do-perfil <protocolo> <uuid-do-operador>`. Mostra o texto no ar e pede `CONFIRMO`. Nada sai e ninguém é avisado.
2. Rode `retirar`, como na foto. O comando mostra o texto no ar em pedaços numerados. **Escolha só os pedaços que descumprem a regra**, e a regra pelo que você leu, não pelo motivo da denúncia. Depois marque os campos que não podem ser escritos de novo.
   Vale também para o texto que saiu do ar na separação e foi liberado: o comando mostra o que saiu, e o que você não escolher volta ao perfil.
3. **Nenhuma regra couber:** `manter`. A lista diz, pedaço por pedaço, se ele é o da denúncia: decida pelo que está no ar hoje. O e-mail a quem denunciou sai conforme o que a análise encontrou.
4. **Criança ou adolescente:** `separar` e o roteiro próprio, mesmo que a denúncia tenha outro motivo.
5. Imagem ou texto íntimo e violência contra a mulher seguem o fluxo e os prazos deles, abaixo.

### Decidir uma denúncia de imagem íntima, de violência contra a mulher ou de foto de perfil

Uma pessoa da equipe, sem relação com o caso, decide em até 24 horas: `retirar` ou `manter`. Com o esconder ligado, vale também para a foto de perfil denunciada por qualquer motivo.

```bash
./scripts/moderar.sh <banco> retirar <protocolo> <operador> "<motivo concreto>"
./scripts/moderar.sh <banco> manter  <protocolo> <operador> "<motivo concreto>"
```

Ao retirar texto de vaga, o comando pergunta se o problema está no endereço: ofensa escrita nele, ou a casa de uma vítima. Na dúvida, responda que sim; sem resposta, o servidor recusa. Com "sim", o endereço é apagado junto com o texto 6 meses depois; com "não", o de uma vaga que teve turno fica 5 anos depois do fim do turno.

**Os turnos, ao retirar texto de vaga.** Antes do `CONFIRMO`, o comando diz quantos turnos serão cancelados, quantos continuam confirmados e quantos estão em andamento, na vaga e nas cópias.

- **Problema no endereço:** o turno que ainda não começou é cancelado, sem reabrir o lugar e sem falta. Os dois lados são avisados, a vaga sai com as candidaturas pendentes, e o e-mail da decisão a quem publicou diz que houve cancelamento. Não é preciso `ocultar`.
- **Turno em andamento não é cancelado, nem o de quem já marcou a chegada.** A vaga dessa pessoa não sai; só os lugares vazios e as candidaturas dela se fecham. Fale agora com o profissional e com a casa e, se houver risco, diga para não ir ou sair do local. O ponto no mapa vira o centro da região: a chegada e a saída longe dele ficam registradas à espera da casa. Ninguém pode levar falta por isso: depois do turno, confira e, se ficou falta, anule com `anular-falta.sql`. Se a vaga em andamento ainda tem lugar aberto, tire-a do ar com `./scripts/moderar.sh <banco> ocultar <vaga> <operador> "<motivo>"`.
- **Sem problema no endereço:** nada é cancelado. Se houver risco, fale com os dois lados.
- **Caso separado:** nada é cancelado e ninguém é avisado. Vale antes de tudo o que está acima: primeiro o roteiro do caso separado, e só depois o contato, sem dizer o motivo.

**Qual decidir primeiro.** `pendentes` põe na frente o caso com turno que começa antes do prazo, com o horário na coluna `turno_antes_do_prazo`: decida antes de ele começar. Nas denúncias de texto de vaga, leia o relato: se ele diz que o problema é o local, decida essa na frente, mesmo sem turno marcado.

Depois da decisão, o arquivo de dados de quem teve turno naquela vaga mostra "Texto não disponível" no lugar do endereço. Se a pessoa pedir pelo suporte, informe o endereço, a não ser que o problema esteja nele: aí informe só a região e o ponto no mapa e, se for a casa de uma vítima, chame o Jurídico antes.

**Contestação em análise.** Chegou contestação de uma retirada (foto, texto ou endereço), marque na hora: enquanto ela não tiver resposta, nada é apagado.

```bash
./scripts/moderar.sh <banco> contestacao            <protocolo> <operador> <motivo…>
./scripts/moderar.sh <banco> contestacao-respondida <protocolo> <operador> <motivo…>
```

A marca vale 30 dias e se renova pelo mesmo comando, com o motivo. Vencida, o conteúdo continua guardado e a equipe recebe o alerta `contestacao_vencida_<protocolo>` todo dia, até renovar ou marcar `contestacao-respondida`. Respondida e mantida a retirada, vale o prazo de sempre; aceita a contestação, devolva o conteúdo. Sete dias antes de cada apagamento vem o alerta `apagamento_em_7_dias_<protocolo>`: confira se há contestação sem resposta no e-mail. Caso com criança ou adolescente não se marca: segue o roteiro próprio.

Se o comando recusar:

- `sem_retirada_para_contestar`: esse protocolo não tem retirada em vigor nem original guardado. Confira em `pendentes` e `retiradas` se o número é o certo. Sem decisão ainda, decida primeiro e marque em seguida. Conteúdo mantido que voltou à tela não tem o que marcar: ele está no ar.
- `conteudo_apagado`: o original já não existe e não volta. Não marque; responda à pessoa e leve o caso ao Jurídico se ela insistir.
- `caso_separado`: siga o roteiro próprio do caso.
- `sem_contestacao_aberta` (em `contestacao-respondida`): não há contestação marcada nesse protocolo. Confira o número.

**Quem publicou tem razão: devolver.** Com a contestação marcada, rode `devolver`. Não use `contestacao-respondida` antes: o comando fecha a contestação depois da volta.

```bash
./scripts/moderar.sh <banco> devolver            <protocolo> <operador> <motivo…>
./scripts/moderar.sh <banco> contestacoes        <operador>
./scripts/moderar.sh <banco> contestacao-chegada <protocolo> <operador> <AAAA-MM-DD HH:MM>
```

- **Prazo:** 24 horas se alguma denúncia da retirada for de imagem íntima ou violência contra a mulher; até o fim do 5º dia útil no resto, contados da chegada. Quem tem relação com qualquer uma delas não vê a contestação nem muda a chegada. Chegou antes de ser marcada, registre com `contestacao-chegada`. `contestacoes` mostra as abertas e o prazo de cada uma, também as de vaga ou texto escondidos à mão.
- **A prévia mostra** o que volta (`tudo`, `parte` ou `nada`) e os dois e-mails, sem endereço. Só depois do `CONFIRMO` o conteúdo volta, o bloqueio de reenvio se solta, a decisão anterior fica registrada e os e-mails saem. `tudo` é quando nenhum pedaço ficou de fora, e `parte`, quando algum pedaço original voltou a aparecer. Vaga encerrada ou cancelada não volta a aparecer.
- **O motivo** vai igual aos dois e não cita denúncia, contestação nem pessoa.
- **Turno cancelado não volta sozinho.**
- **O original já não existe:** nada volta. O comando dispensa a contestação marcada e pede uma justificativa.
- **Conteúdo que não volta por aqui** (criança ou adolescente, caso separado ou validado): o comando responde "Este conteúdo não volta por este comando. Não responda à pessoa ainda: chame o Jurídico e o Maestro hoje."
- **Recusa também:** denúncia aberta sobre o mesmo conteúdo (`outras_denuncias_abertas`), outra retirada em vigor dele (`outra_retirada_em_vigor`), retirada que veio de reanálise (`use reanalise-desfeita`), vaga escondida inteira (`use reexibir`), texto escondido à mão (`use reexibir-texto`) e quem tem relação com o caso.
- **Com ordem de autoridade**, o comando guarda uma cópia antes de devolver; `original` a mostra, e ela sai quando nenhuma ordem a pede.
- **Conta suspensa por essa retirada:** reveja no mesmo atendimento.
- **Só use depois** de a `enviar-email` desta versão estar publicada.

#### Resposta a quem contestou, quando o conteúdo não volta por este comando

Antes de responder qualquer coisa, siga o roteiro interno. Aqui ficam só as duas respostas abaixo.

**A nova análise confirma que aparece uma criança ou um adolescente.** Assunto: "Decisão sobre um conteúdo seu no Frila"

> Olá! Este e-mail é da equipe do Frila. Uma pessoa da equipe analisou a sua contestação sobre [conteúdo] e manteve a decisão. Motivo: as Regras da Comunidade proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes, mesmo com autorização da família. Esse conteúdo não volta a aparecer no Frila e não pode ser publicado de novo. Você pode enviar outro, sem crianças nem adolescentes.

- Até o fim do 5º dia útil depois da chegada. De preferência, analisa quem não decidiu antes.

**A pessoa diz que quem aparece é adulto.** Não negue de forma automática e não peça documento nem outra foto. Outra pessoa da equipe revê.

- **Não é adulto, ou há dúvida:** continua fora do ar. Na dúvida, chame o Jurídico antes de responder.
- **É adulto:** chame o Jurídico e o Maestro antes de responder. A devolução desse conteúdo não passa pelo `devolver`.
- **É a própria pessoa da conta e ela parece menor de idade:** vale a regra dos 18 anos, e não esta.

**"Não violou as regras", mas já tinha saído.** Quando a decisão mantém o conteúdo e quem publicou já tinha apagado ou trocado, o que não volta à tela (nome, foto ou texto) fica guardado por 15 dias depois da decisão e sai na rotina diária seguinte. O que volta à tela não ganha cópia. Fica por mais tempo só enquanto houver contestação em análise, outra denúncia em análise sobre o mesmo conteúdo ou sobre a vaga, o turno, a chamada ou o perfil a que ele pertence, apuração de suspeita de que o conteúdo mostra ou cita alguém com menos de 18 anos, ou pedido de autoridade. Se outro caso confirmar a violação do mesmo conteúdo, vale o prazo que terminar por último.

- Se quem denunciou contestar, marque com `contestacao <protocolo>` dentro dos 15 dias. Depois que o prazo passa e a rotina roda, não se abre contestação nova; as abertas se renovam e se respondem.
- **A reanálise concluiu que houve violação:** com a contestação marcada, rode `contestacao-aceita`, com a regra (as de `regra`, menos a de crianças e adolescentes, que tem caminho próprio). O comando mostra o e-mail a quem publicou e só decide depois que você digita `CONFIRMO`. Recusa quem tem relação com qualquer denúncia do mesmo conteúdo ou com quem publicou, e recusa quando outro registro do mesmo conteúdo está separado, é de criança ou tem apuração de menor (validada ou não). Ordem de autoridade não recusa: aceitar só guarda por mais tempo e barra o reenvio. Denúncia ainda aberta sobre ele não recusa: aparece na prévia. A decisão passa a ser retirar, o guardado fica 6 meses contados dela, e quem publicou recebe a decisão, com o motivo e o direito de contestar em 5 dias úteis, se ainda houver contato. Sobre nome, o e-mail a quem publicou vai à mão (texto abaixo). O motivo vai por e-mail: não cite denúncia nem pessoa. Responda a quem contestou em até 24 horas. O que já voltou à tela não entra aqui: retire como qualquer conteúdo no ar.
  - **Nome já trocado, à mão, a quem publicou:** "Revimos a decisão sobre um nome que você usou no Frila e concluímos que houve violação das Regras da Comunidade. Motivo: [motivo]. As Regras da Comunidade [regra]. Esse nome já tinha sido trocado antes desta decisão e não pode ser usado de novo. O seu nome atual não muda com esta decisão. Se você discorda, conteste em até 5 dias úteis, respondendo a este e-mail. Respondemos em até 24 horas."
  - **A quem contestou, à mão:** "Revimos a decisão sobre a denúncia de protocolo [número]. Resultado: o conteúdo violou as Regras da Comunidade. Ele já não estava no Frila e não volta a aparecer. Motivo: [motivo]."
  - **Se depois a equipe der razão a quem publicou,** marque a contestação dele com `contestacao <protocolo>` e rode `reanalise-desfeita`. A decisão volta a ser manter, o bloqueio de republicar cai, o arquivo dos dados deixa de mostrar a retirada, o que está guardado fica mais 15 dias, contados desta decisão, e a anterior fica registrada. Nada volta à tela. **Só use o comando depois de o texto novo das Regras estar no site, de a `enviar-email` desta versão estar publicada e de a limpeza de 5 anos (`20261225409000`) estar no servidor.** A prévia mostra os dois e-mails, sem endereço; o comando manda e só decide depois do `CONFIRMO`. Se o original já não existe, ele dispensa a contestação marcada e pede uma justificativa, que fica registrada. Recusa caso separado (`caso_separado`), conteúdo validado (`conteudo_validado`) e, por um instante, decisão cujo e-mail está saindo (`aguarde_o_envio`: rode de novo em um minuto).
    - **Quem julga:** de preferência outra pessoa, que não tenha tomado nenhuma das decisões anteriores. Se for a mesma, o comando avisa e pede a justificativa, que fica registrada. Quem tem relação com qualquer denúncia do mesmo conteúdo ou com quem publicou é recusado.
    - **O mesmo conteúdo:** recusa quando outro registro dele está separado, é de criança, tem apuração de menor, validada ou não (`caso_separado`), ou tem ordem de autoridade (`ordem_de_autoridade`). Com a ordem no próprio registro, não recusa: a prévia avisa, o original segue guardado e o bloqueio de reenvio cai. Denúncia ainda aberta sobre ele não recusa: aparece na prévia, e é julgada à parte.
    - **O motivo** vai igual aos dois e não cita denúncia, contestação, pessoa nem o nome analisado.
    - **Quem recebe:** quem publicou e, do lado de quem denunciou, só quem ouviu o resultado "houve violação" desta vez. Conta excluída não recebe.
    - **Envio de novo:** o e-mail só diz que o conteúdo deixou de estar bloqueado se nada mais o barra: outro caso, o mesmo texto, o mesmo arquivo de foto ou o conteúdo ainda fora do ar à espera de decisão.
    - **Fim do vaivém:** quem denunciou pode pedir nova análise em até 5 dias úteis, só com fato novo. Sem ele, responda e o caso termina. Com ele, julga de preferência quem ainda não decidiu.
    - **Arquivo dos dados:** a retirada desfeita some. Se a pessoa pedir mais, o suporte informa as duas datas: a da decisão e a em que foi desfeita.
    - **Não prometa:** foto já barrada num reenvio continua barrada (a pessoa envia de novo, ou a equipe libera à mão) e nenhum comando devolve o nome antigo.
    - **Má-fé:** desfazer não é motivo para marcar a denúncia como de má-fé, embora o sistema deixe de recusar.
  - **Desfeita sobre nome, os dois à mão.** Quem publicou, assunto "Decisão sobre um conteúdo seu no Frila": "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre um nome que você usou no Frila e concluímos que não houve violação das Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior. Esse nome não volta a aparecer sozinho, porque já tinha sido trocado, mas deixou de ser proibido. O seu nome atual não muda com esta decisão. Você não precisa fazer nada." Para casa: "um nome que o seu estabelecimento usou" e "O nome atual do estabelecimento". Se restar outro bloqueio, tire ", mas deixou de ser proibido".
  - **Quem denunciou o nome,** assunto "Decisão sobre o protocolo [número curto]": "Olá! Este e-mail é da equipe do Frila. Revimos a decisão sobre a denúncia de protocolo [número]. Resultado: o conteúdo não violou as Regras da Comunidade. Motivo: [motivo]. Esta decisão substitui a anterior. O nome denunciado já não aparecia no Frila, e esta decisão não o coloca de volta, mas ele deixou de ser proibido. Isso não quer dizer que você agiu de má-fé. Se você tem um fato novo, que ainda não contou à equipe, responda a este e-mail em até 5 dias úteis." Se restar outro bloqueio, tire "mas ele deixou de ser proibido".
  - **Conta suspensa por essa retirada:** reveja no mesmo atendimento, sem esperar pedido. 1. Só esta decisão sustentava a suspensão: reative e avise. 2. Havia outros motivos: outra pessoa avalia se bastam; se bastarem, mande o motivo corrigido, com novos 5 dias úteis para contestar. 3. Confira também turnos e vagas cancelados, falta ligada ao caso, marca de má-fé e, se a conta foi excluída suspensa, o bloqueio de 5 anos do CNPJ ou CPF. E-mail de conta reativada, assunto "[Frila] Decisão sobre a sua conta: conta reativada": "Olá, [Nome]. Revimos a decisão que levou à suspensão da sua conta e concluímos que não houve violação das Regras da Comunidade. A sua conta foi reativada, e você já pode usar o app. [Só se houve: Os turnos e as vagas cancelados na suspensão não voltam sozinhos.] Equipe Frila" Não cite denúncia. A quem denunciou, nada sobre a conta.
- **Em 5 anos o registro sai.** Cinco anos depois da última decisão ou da última resposta a uma contestação, o que vier por último (desfazer e aceitar a contestação renovam o prazo), a rotina diária apaga o registro inteiro: o que sobrou do original, a regra, o motivo, quem decidiu e as decisões desfeitas. Registro sem decisão não entra. Fica **inteiro** enquanto houver contestação aberta, denúncia ainda ligada a ele, denúncia aberta, caso separado, apuração de menor ou ordem de autoridade sobre o mesmo conteúdo, ou original ainda não apagado. Quando só o sistema o segura (código de texto que só vale para quem publicou, decisão de foto ligada ao caso, nome ainda provisório na conta, ou vaga ou cópia dela ainda não limpa), aos 5 anos saem o motivo (fica "Expurgado (LGPD)"), quem decidiu, quem classificou, as decisões desfeitas, a contestação já respondida com o histórico e, na troca de nome, o motivo e quem trocou, e ficam o conteúdo a que se refere, o resultado, a regra e as datas. O código que impede escrever ou enviar de novo o que foi retirado continua, só com o mês. A rotina devolve só quantos saíram, e o que cada passo tirou fica guardado em números por 30 dias, em `privado.resultado_da_rotina`.
- Para reexaminar, leia o que está guardado (a foto se abre por `denuncia-foto`). Cada leitura fica anotada com quem, quando e por quê, e caso separado não se abre por aqui.

```bash
./scripts/moderar.sh <banco> original <protocolo> <operador> <motivo…>
./scripts/moderar.sh <banco> contestacao-aceita <protocolo> <operador> <regra> <motivo…>
./scripts/moderar.sh <banco> reanalise-desfeita <protocolo> <operador> <motivo…>
```

- **Leia antes de confirmar.** O comando mostra os e-mails dos dois lados como vão sair e só decide depois que você digita `CONFIRMO`.
- **O motivo vai por e-mail aos dois lados.** Diga o que o conteúdo mostra ou diz, em uma frase ("A foto mostra nudez"). O servidor recusa motivo que fale da denúncia, do relato, de um contato ou do nome de alguém do caso.
- **Ao retirar, escolha a regra.** O comando mostra os itens da seção 1 das Regras da Comunidade e pede o número. Quem publicou lê essa regra no e-mail e no arquivo dos dados. Escolha pelo que o conteúdo mostra, e nunca pelo motivo marcado na denúncia.
- **A regra de crianças e adolescentes** é para a foto ou o texto que alguém já olhou, sem sinal de crime. Rode `separar` e depois `marca … sem-indicio <foto|dados|trabalho>`: o conteúdo sai com essa regra, e o aviso espera o `decidir-aviso`. Não fale em crime. Na dúvida, o caso fica separado. Se é a própria pessoa da conta que parece ter menos de 18 anos, não use esta regra: a regra é a dos 18 anos.
- **Outras denúncias do mesmo conteúdo:** a recusa `outras_denuncias_abertas` lista os protocolos. Leia cada uma e repita com todos, separados por vírgula.
- **Encerrar não decide.** Com o conteúdo escondido, `encerrar` é recusado (`conteudo_sem_decisao`).
- **Se o comando falhar com impasse** (`deadlock detected`, código `40P01`), nada foi gravado: rode o mesmo comando de novo. Se repetir, avise quem cuida do banco.
- **Já analisado:** a denúncia que repete a de um conteúdo mantido, sem fato novo, não esconde nada e fica na fila por 24 horas. O e-mail da equipe diz se quem denunciou já recebeu o motivo da decisão anterior. **Recebeu:** leia; se houver fato novo, decida, e o motivo novo vai por e-mail; se não houver, encerre. **Não recebeu:** decida, para a pessoa ter resposta.
- **O motivo pode ser reaproveitado?** Ao manter, o comando pergunta se ele cita alguém, ou algo que só aquela denúncia contou. Na dúvida, responda `s`: quem repetir recebe só o recebimento.
- **Quem publicou apagou ou trocou antes:** `manter` vale do mesmo jeito. Cada lado recebe o texto próprio para esse caso, sem dizer quem apagou.
- **Contestação de um texto mantido:** use `contestacao`; havendo recusa, siga o roteiro interno.
- **Recusa inesperada ao decidir:** siga o roteiro interno.
- **Não está no Frila:** `./scripts/moderar.sh <banco> fora <protocolo> <operador> "<justificativa>"`. Quem denunciou recebe o caminho a seguir. O servidor recusa se houver conteúdo para esconder, e na foto denunciada por motivo comum: se ela já saiu do perfil, use `encerrar`.
- **O aviso a quem publicou pode estar segurado.** Ele só sai na hora quando quem denunciou disse que a pessoa do conteúdo não parece ter menos de 18 anos. Nos outros casos, olhe o conteúdo e decida, ou rode `./scripts/moderar.sh <banco> liberar <protocolo> <operador> sem-retirada "<justificativa>"`.
- **Alertas `denuncia_20_horas_<protocolo>` e `denuncia_23_horas_<protocolo>`:** faltam 4 horas e 1 hora para o fim do prazo.
- **Alerta `caso_separado_<protocolo>`:** o caso segue o roteiro próprio, em `frila-docs`, `operacao/`. Os comandos são `moderar.sh separar`, com protocolo, operador e justificativa, `moderar.sh marca`, e `moderar.sh liberar` (só depois da marca), que pede também a escolha antes da justificativa: a classificação do que foi retirado, ou `sem-retirada`. Se a resposta trouxer `ATENCAO`, nada foi escondido: tire à mão com `ocultar` ou `ocultar-texto`. **Ao separar um caso que não diz qual é o conteúdo,** olhe na hora a foto e os textos do perfil da pessoa. Não há comando para ligar um caso já separado a uma dessas peças: se alguma tiver a ver, uma pessoa da equipe abre pelo app a denúncia daquela peça e outra a separa também. A denúncia separada continua aberta e na fila (coluna `separada`) até alguém rodar `liberar`; antes disso, `encerrar` é recusado (`caso_separado`). Enquanto uma denúncia está separada, a retirada ligada a ela fica fora do arquivo dos dados e não se classifica.
- **Quem avisou em caso separado e escreve ao suporte:** Em caso separado, responda só para o e-mail informado no aviso: 'O seu aviso está com a equipe, com prioridade. Neste tipo de caso, podemos não dar detalhes antes de terminar a análise ou de receber a orientação da autoridade.' Não diga mais nada sem a decisão registrada no caso.
- **A foto que ficou no ar.** Cada conta esconde até 5 conteúdos por dia, no horário de Brasília. Passou disso, a foto denunciada por motivo comum não some sozinha, o e-mail da denúncia diz por quê, e o alerta `denuncias_de_foto_em_volume` sai no máximo uma vez por hora. Veja a foto e decida. Imagem íntima e violência contra a mulher continuam sumindo, com o alerta `denuncias_urgentes_em_volume`. `./scripts/moderar.sh <banco> volume` mostra de que contas vem. O alerta `denuncias_em_massa` diz que muitos conteúdos saíram do ar no mesmo dia, mesmo sem nenhuma conta passar do limite.
- **Má-fé.** Só uma pessoa da equipe a reconhece, depois de analisar, e com o motivo: `./scripts/moderar.sh <banco> ma-fe <protocolo> <operador> "<motivo>"`. Denúncia que não se confirmou, ou que se repetiu, não é má-fé por isso. O motivo vai por e-mail a quem denunciou, que pode contestar em até 5 dias úteis: escreva para essa pessoa, sem citar quem foi denunciado. O comando mostra o e-mail e só registra depois de `CONFIRMO`. O servidor recusa a denúncia que a equipe confirmou (retirou o conteúdo ou anulou a falta) e a denúncia contra a casa enquanto a vaga dela está oculta ou com o texto fora do ar. Também recusa com o esconder desligado. Com duas em 90 dias, a foto denunciada por aquela conta por motivo comum deixa de sumir sozinha, até 90 dias depois da mais antiga das duas; nos dois motivos com prazo em lei, nada muda. Contestação aceita: `desfazer-ma-fe`, que também avisa a pessoa e, com a chave ligada, diz se as fotos que ela denuncia voltam a sair do ar na hora. Suspender é outra decisão, com `suspender-conta.sql`: a pessoa é avisada e pode contestar.
- **Publicação.** A migração `20261224290000` não entra no servidor sem a `20261224321000`, na mesma publicação. A condição `decisao` se cumpre quando a função `enviar-email` desta versão roda. Se for preciso voltar a uma versão anterior dela, desligue antes a chave da denúncia urgente.

---

## 3. Suporte por E-mail a partir do Turno (`suporte@frilabr.com`)

O atendimento de suporte a partir de um turno opera segundo o modelo da **Opção C** (v1.1, D1 a D16, contrato 0.2.40): sem ingestão direta de e-mails pelo backend. O fluxo conecta o aplicativo móvel, o banco de dados e a caixa postal oficial.

### 3.1. Endereço Oficial
O endereço único e oficial de suporte da plataforma Frila é:
```
suporte@frilabr.com
```
(D2: unifica e substitui qualquer endereço anterior ou legado).

### 3.2. Fluxo do Usuário no Aplicativo (UC14, RF23)
1. No turno em andamento ou já realizado, o usuário toca em "Ajuda no turno" e seleciona uma categoria (`endereco`, `atraso`, `conduta`, `seguranca`, `outro`).
2. Se a categoria for `seguranca`, o aplicativo apresenta imediatamente os atalhos para discagem de emergência (190 e 180) antes de qualquer outra ação.
3. O app chama a RPC `public.abrir_suporte(turno_id, categoria, chave)`:
   - Exige sessão autenticada (`401`) e conta ativa (`403 conta_suspensa` se suspensa).
   - Valida que o chamador é parte legítima do turno (profissional confirmado ou membro do estabelecimento da vaga, devolvendo `404` idêntico para turno inexistente ou alheio).
   - Aplica teto de segurança de **5 chamados novos por conta por dia** no fuso de Brasília (`429 limite_excedido`).
   - Aplica idempotência estrita pela `chave`: reenvios com a mesma chave devolvem o protocolo já gerado sem consumir novo teto diário.
4. A RPC grava em `public.ocorrencia`: `tipo = 'suporte'`, `origem = 'app'`, `turno_id`, `motivo = categoria` e `relato = null`. **Nenhum texto livre é gravado no banco nem enfileirado na fila `email`** (RN15, SU-RN03, SU-RN08).
5. O app exibe o prazo regulamentar calculado (`prazo_resposta_ate`, até 5 dias úteis) e aciona o cliente de e-mail padrão do aparelho:
   - **Destinatário:** `suporte@frilabr.com`
   - **Assunto pré-preenchido:** `[Frila Suporte #<protocolo curto>]` (ex.: `[Frila Suporte #A1B2C3D4]`)
   - **Corpo pré-preenchido:** identificação do turno para contexto.
6. O usuário redige seu relato e envia o e-mail diretamente por seu provedor.

### 3.3. Rotina da Equipe Frila ao Tratar o Chamado
1. O operador monitora a caixa `suporte@frilabr.com` e executa periodicamente `consultar-ocorrencias.sql`.
2. Ao receber um e-mail com assunto `[Frila Suporte #<protocolo curto>]`, o operador busca a ocorrência na fila pelo `protocolo_curto`.
3. Em caso de eventual colisão teórica dos 8 hexadecimais, o operador utiliza o `turno_id` e os dados do usuário para desambiguação.
4. O operador analisa o caso consultando os dados do turno e da vaga no banco, redige a orientação e responde ao usuário pelo próprio e-mail corporativo.
5. Concluído o atendimento, o operador fecha o chamado, com o que foi feito:
   ```bash
   ./scripts/moderar.sh <banco> fechar-chamado <ocorrencia_id> "Esclarecidas orientações de conduta e repasse de turno."
   ```

### 3.4. Chamado sem E-mail Recebido (D16, SU-RN10)
Se um usuário acionar "Ajuda no turno" no aplicativo (abrindo o chamado na fila), mas **nunca enviar o e-mail** (ou o e-mail não chegar) dentro do prazo regulamentar de 5 dias úteis (`prazo_limite` vencido em `consultar-ocorrencias.sql`):
- A Equipe Frila fecha o chamado manualmente com `moderar.sh fechar-chamado` (seção 5.4).
- O encerramento grava formalmente `resultado = 'sem_email_recebido'` e `resolvido_em = now()`.

### 3.5. Pedido de revisão de foto e decisão por uma pessoa

Vão para uma pessoa da equipe: a nova análise que falhou ou passou de 7 dias; a revisão pedida ao suporte até 24 horas depois da recusa; e, quando o arquivo já tinha sido apagado no registro, a próxima foto da conta, por até 7 dias da resposta, sem a conferência automática.

Quem decide é da equipe, com a conta em `privado.conta_equipe`, e não é o dono nem membro da casa. **A foto vem sempre pelo app, nunca por e-mail. A equipe nunca pede foto com nudez.**

**Leia o e-mail de suporte ao menos uma vez por dia, também em fim de semana e feriado.** O prazo para registrar um pedido corre a partir da chegada do e-mail, e o arquivo não espera. Não baixe, não copie e não encaminhe a foto, o link ou o id.

**O pedido chegou por e-mail.** Ache a conta pelo remetente (`select id from public.usuario where email = '<remetente>';`) e registre com a hora em que o e-mail **chegou**, no horário de Brasília. Se for a foto de uma casa, informe também o id dela.

```bash
./scripts/moderar.sh <banco> foto-pedido <usuario_id> "AAAA-MM-DD HH:MM" <operador> [casa]
```

| Resposta | O que fazer |
| --- | --- |
| `na_fila_da_equipe` | O arquivo está guardado. Decida (abaixo) e responda ao e-mail. |
| `pedido_ja_aberto` | Outra pessoa da casa já pediu a revisão desta foto. O pedido continua dela, e a foto está na fila: decida (abaixo). A quem escreveu, sem dizer quem pediu: "Recebemos a sua mensagem. Essa foto já está em análise. Uma pessoa da equipe vai decidir e responder." Depois da decisão, responda também a ela (abaixo). |
| `arquivo_ja_apagado` | O comando imprime a resposta. Envie **exatamente** esse texto e registre a hora da resposta com `foto-respondida`: os 7 dias contam da primeira resposta, e registrar de novo devolve `false` sem mudar o prazo. Se o pedido for registrado outra vez depois da resposta, o texto impresso já traz a data e a hora do prazo: envie esse, sem registrar hora nova. |
| `reenvio_ja_concedido` | Essa recusa já deu a foto de volta uma vez, ou a foto recusada entrou por essa concessão. O comando imprime a resposta: envie esse texto. Antes, leia a exceção abaixo. |
| `sem_recusa_no_prazo` | Antes de responder, olhe o registro do reenvio (abaixo): se já houve um, use o texto da situação dele. Se não houve, não há recusa nas 24 horas antes da chegada do e-mail. |
| `decisao_de_denuncia` | A foto saiu por uma denúncia: a contestação é pelo app. |
| `ja_decidida_por_pessoa` | Uma pessoa já decidiu essa foto. A decisão é final. Se era a foto mandada de novo, use o texto da recusada, abaixo. |
| `foto_trocada` | A conta já mandou outra foto: vale a nova. Se a outra é a reenviada, há texto pronto abaixo, um para cada situação. |
| `barrada_sem_arquivo` | A foto barrada já tinha saído. O comando imprime a resposta: envie **exatamente** esse texto, nunca o convite para mandar de novo, e **guarde o e-mail e a resposta por 5 anos** (este pedido não cria registro). |

**Quem escreveu depois (`pedido_ja_aberto`) também recebe a decisão.** Antes de responder, confira se a pessoa ainda está na equipe da casa.

```sql
select papel, criado_em from public.membro_estabelecimento where estabelecimento_id = '<uuid da casa>' and usuario_id = '<uuid de quem escreveu>';
```

**Se a consulta não trouxer linha**, quem escreveu depois não recebe o resultado. Quando a análise terminar, mande:

> A análise dessa foto terminou. A sua conta não está mais na equipe do estabelecimento, e por isso não informamos o resultado a você. Se você acha que isso é um engano, fale com quem administra o estabelecimento.

Quem tem o pedido no próprio nome (não foi `pedido_ja_aberto`) recebe o resultado mesmo depois de sair da casa: o registro já vai no arquivo dessa pessoa.

**Quando responder.** Anote o `pedido_id` que o `foto-pedido` devolveu e olhe o pedido ao menos uma vez por dia, até ele sair de "em análise". A consulta é interna e não diz de quem é o pedido:

```sql
select r.decisao, r.motivo, r.nota,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as publicada_em,
       to_char(r.encerrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as encerrada_em
  from privado.revisao_de_foto r
 where r.id = '<pedido_id>';
```

| O que a consulta mostra | O que fazer |
| --- | --- |
| `decisao` e `encerrada_em` vazios | Ainda em análise: não responda o resultado. |
| `recusada` | Mande o texto de recusada. |
| `aprovada` com `publicada_em` | Mande o texto de aprovada. |
| `aprovada` sem `publicada_em` e sem `encerrada_em` | Ainda não foi publicada: espere. |
| `encerrada_em` preenchida e sem `publicada_em` | Pedido encerrado sem valer: não diga que houve decisão. |

- **Aprovada**, só depois de publicada: "Uma pessoa da equipe olhou a foto do estabelecimento e a aprovou. Ela já foi publicada."
- **Recusada:** "Uma pessoa da equipe olhou a foto do estabelecimento e manteve a recusa. Motivo: [motivo]. Essa decisão é final para esta foto."
- O [motivo] de foto de estabelecimento é este, e vale para qualquer pessoa da casa que receba o resultado por e-mail. A casa pode usar foto ou logotipo.

| Motivo da recusa | [motivo] |
| --- | --- |
| `foto_inadequada` | a foto não é adequada para o perfil do estabelecimento, porque [complemento] |
| `texto_ou_dado_pessoal` | a foto tem telefone, e-mail, link, Pix, QR code, documento ou outro texto que não é do logotipo nem da fachada |
| `nao_e_pessoa_ou_servico` | a foto não mostra o estabelecimento, o logotipo nem o serviço dele |

- O [complemento] é um destes, e só: "mostra nudez, conteúdo sexual ou violência"; "tem conteúdo ofensivo ou discriminatório"; "não dá para ver bem a imagem". Quem recusa a foto de uma casa por `foto_inadequada` escreve na nota o complemento que vale: é a nota da consulta acima.
- Não cite denúncia, caso nem semelhança com outra foto. Suspeita de conteúdo sexual com criança ou adolescente não recebe este e-mail: segue o caminho do caso.

- **Nunca diga quem pediu primeiro.** Pedido encerrado sem decisão (a foto foi trocada, por exemplo): não diga que houve decisão.

**Textos do reenvio (Jurídico).** Olhe o registro antes, e use cada texto só na situação dele. As horas saem no horário de Brasília.

```sql
select to_char(r.registrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as registrada_em,
       to_char(r.respondida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as respondida_em,
       to_char(r.vale_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vale_ate,
       to_char(r.encerrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as encerrada_em,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as publicada_em,
       m.estado as foto_reenviada
  from privado.revisao_de_foto r
  left join privado.midia m on m.id = r.midia_id
 where r.usuario_id = '<uuid de quem escreveu>' and r.origem = 'suporte_sem_arquivo'
 order by r.registrada_em;
```

- **A foto reenviada está em análise** (`foto_reenviada` = `em_analise`, sem decisão): "Recebemos a sua mensagem. A foto que você mandou de novo está em análise. Uma pessoa da equipe vai decidir e responder. Não mande outra agora: ela troca a que está em análise e passa pela conferência automática."
- **A foto reenviada foi recusada por uma pessoa** (`decisao` = `recusada`): "Recebemos a sua mensagem. Uma pessoa da equipe já olhou a foto que você mandou de novo e manteve a recusa. Essa revisão vale uma vez para cada recusa. Você pode mandar outra foto pelo app quando quiser."
- **A foto reenviada foi aprovada e já publicada** (`publicada_em` preenchida): "Recebemos a sua mensagem. Uma pessoa da equipe aprovou a foto que você mandou de novo, e ela já foi publicada."
- **Exceção: o convite não saiu por falha nossa** (há a concessão, sem `respondida_em`, e o e-mail com o convite não foi enviado). Não diga que o prazo acabou, mesmo que o comando imprima isso: explique a falha e oriente a mandar uma foto nova.

**Decidir.**

```bash
./scripts/moderar.sh <banco> fotos                                  # o que espera
./scripts/moderar.sh <banco> foto-ver <midia> <operador>            # assume por 30 minutos; o link vale 10
./scripts/moderar.sh <banco> foto-aprovar <midia> <operador> [nota]
./scripts/moderar.sh <banco> foto-recusar <midia> <operador> <motivo> [nota]
```

Para olhar a foto de um caso de denúncia, diga o motivo. O link vale 10 minutos, cada abertura fica anotada com quem, quando e por quê, e caso separado ou com criança não se abre por aqui.

```bash
./scripts/moderar.sh <banco> denuncia-foto <protocolo> <operador> <motivo…>
```

- Só abra a foto se for decidir. Cada abertura fica registrada.
- Motivos da recusa: `foto_inadequada`, `texto_ou_dado_pessoal` e `nao_e_pessoa_ou_servico`. A recusa é final, e o arquivo é apagado 24 horas depois.
- A nota é curta (até 200 caracteres), não cita pessoa, caso nem protocolo e não traz motivo diferente do escolhido.
- `conta_excluida`: a conta foi excluída (ou a casa ficou sem membros). O pedido já se encerrou e a foto sai; não há o que decidir nem responder.
- `resolva_o_caso`: há denúncia aberta ou caso separado sobre a foto. Resolva o caso primeiro. Não diga nada disso a quem pediu.
- `O arquivo já tinha sido apagado quando a denúncia chegou.`: não há o que ver; siga o caso.
- Aprovada, a foto entra no perfil quando a fila roda, em alguns minutos.
- Aberta ou pedida ao suporte, a foto é de uma pessoa: a conferência automática não a aprova, não a recusa e não a encerra mais.
- O link mostra o arquivo sem localização e outros metadados. Se o arquivo não dá para ler, ele não abre, e a fila da pessoa o encerra como formato inválido: não conta como decisão, e quem tinha a concessão de reenvio pode mandar outra foto no prazo que resta.

O registro (quando, quem, origem, decisão, motivo e nota) fica 5 anos, sem a foto, também depois de a conta ser excluída.

**Se a pessoa perguntar.**

- Pelo pedido: "O seu pedido continua em análise. Uma pessoa da equipe vai decidir e responder."
- Se houve denúncia: não confirme nem negue, e nunca diga que o arquivo exportado está completo.

**Se a pessoa pedir o registro.** "Exportar meus dados" o traz (`revisoes_de_foto`), no arquivo de **quem pediu**: quem tocou em pedir a nova análise, ou quem escreveu ao suporte, e não quem enviou a foto. A quem pedir pelo suporte, a equipe entrega em até 15 dias corridos, com a consulta abaixo, que dá só o que sai: decisão concluída, e a aprovação só depois de a foto ser publicada. Pedido aberto ou encerrado sem decisão não aparece, nem quem decidiu ou abriu a foto. **Pedido sem pessoa** não vai em arquivo nenhum: é o de casa cujo autor excluiu a conta, ou feito pelo app antes de o servidor guardar quem pede.

**Entregue o pedido sem pessoa só se as três valerem:** o contato vem do e-mail da própria conta; a pessoa estava na equipe da casa na data do pedido; e ela informa a data aproximada, com algo da época, como um print. A consulta da equipe (acima) só mostra quem está na casa **hoje**, e desde quando (`criado_em`). Quem foi removido sai dela sem deixar histórico: consulta vazia não prova que a pessoa não estava lá na data. Para quem já saiu, aceite outra prova: uma vaga publicada pela conta dela naquela casa perto da data (consulta abaixo), ou um print que mostre a casa na conta dela. **Não pergunte à casa:** isso revelaria o pedido. O prazo continua em até 15 dias corridos. Sem as três, ou em dúvida, não entregue, e responda:

> O registro desse pedido não diz quem o fez. Para proteger as outras pessoas do estabelecimento, só o entregamos a quem mostrar que pediu. Se foi você, responda com a data aproximada e o que tiver do pedido, como um print da tela.

```sql
select to_char(v.publicado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vaga_publicada_em
  from public.vaga v
 where v.estabelecimento_id = '<uuid da casa>' and v.publicado_por = '<uuid de quem escreveu>'
 order by v.publicado_em;
```

**1º passo, interno: achar o pedido.** Esta lista é da equipe e **nunca vai para a pessoa**: ela pode trazer pedidos de outras pessoas. Compare a data e a hora de cada linha com a prova. Se a prova não distinguir um só pedido (dois no mesmo dia, sem hora, por exemplo), é dúvida: não entregue.

```sql
select r.id,
       to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as pedido,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.decisao = 'recusada' or r.publicada_em is not null then 'sim' else 'não' end as pode_entregar
  from privado.revisao_de_foto r
 where r.estabelecimento_id = '<uuid da casa>' and r.usuario_id is null
 order by r.pedida_em;
```

**2º passo: entregar um pedido só**, o comprovado, pelo `id` dele. Nunca pela casa. Sem linha na resposta, não há o que entregar (o pedido ainda não foi concluído).

```sql
select to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as pedido,
       to_char(r.decidida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as decisao_em,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end as foto,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as publicacao_da_aprovada,
       case r.motivo when 'foto_inadequada' then 'foto inadequada para o perfil'
                     when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                     when 'nao_e_pessoa_ou_servico' then case when r.estabelecimento_id is null then 'a foto não mostra uma pessoa nem um serviço'
                                                              else 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele' end end as motivo
  from privado.revisao_de_foto r
 where r.id = '<uuid do pedido comprovado>' and r.usuario_id is null and r.decisao is not null
   and (r.decisao = 'recusada' or r.publicada_em is not null);
```

**Pedido com pessoa** (o caso comum), pelo id de quem pediu:

```sql
select to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as pedido,
       to_char(r.decidida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as decisao_em,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end as foto,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as publicacao_da_aprovada,
       case r.motivo when 'foto_inadequada' then 'foto inadequada para o perfil'
                     when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                     when 'nao_e_pessoa_ou_servico' then case when r.estabelecimento_id is null then 'a foto não mostra uma pessoa nem um serviço'
                                                              else 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele' end end as motivo
  from privado.revisao_de_foto r
 where r.usuario_id = '<uuid de quem pediu>' and r.decisao is not null
   and (r.decisao = 'recusada' or r.publicada_em is not null)
 order by r.decidida_em;
```

**A nota** fica fora dessa resposta, mas não se nega que ela existe. Se a pessoa a pedir ao suporte, a equipe confere se a nota não expõe terceiro e entrega. A nota não pode trazer motivo diferente do informado.

### 3.6. Foto igual a uma já retirada

Com a chave da denúncia urgente ligada, a foto que a equipe retirou, ou a de um caso separado, não entra de novo, por qualquer conta. A que chega igual ou muito parecida é recusada. O arquivo fica guardado, escondido e com acesso restrito, por até 72 horas da recusa, e a limpeza termina dentro desse prazo. A recusa comum continua com 24 horas.

O pedido de revisão continua valendo só para o e-mail que **chegou nas primeiras 24 horas**; o resto do prazo é para a equipe registrar. Quando o arquivo já saiu, a resposta é esta, e só esta:

> Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo da foto já tinha sido apagado quando o registramos. Por isso, uma pessoa da equipe não consegue mais olhar essa foto. O atraso foi nosso, não seu. Você pode continuar a usar o app sem foto ou pôr outra foto no perfil quando quiser.

O pedido de revisão dela, pelo app ou pelo suporte, entra na mesma fila da seção 3.5, com a origem `barrada`. **Confira em até 24 horas.** Não diga à pessoa que houve denúncia nem com o que a foto se parece.

- `foto-aprovar`: foi engano. Aquela foto é publicada; o código continua valendo para as outras.
- `foto-recusar`: é a última palavra nela. O motivo é sempre `foto_inadequada`, e o arquivo sai 24 horas depois.
- O pedido da barrada vai sempre a uma pessoa, também com a chave desligada: a conferência automática não a publica.
- Na resposta à pessoa e no registro que ela pedir, nada diz que a foto foi barrada: vale "nova análise no app" ou "pedido ao suporte", conforme por onde ela pediu, e "foto inadequada para o perfil".
- A barrada **idêntica** à foto de um caso separado não é apagada: segue o prazo do caso. A revisão dela se decide como as outras. `foto-ver` mostra o aviso `parecida com conteúdo de um caso separado`, que é só para quem decide. Mantida a recusa, o arquivo fica até o caso sair; aprovada, ela sai do caso e é publicada.
- **A só parecida é comparada por uma pessoa da equipe em até 24 horas** (abaixo). Se não for do caso, é desligada dele e segue o prazo comum. Se for, é marcada e segue o prazo do caso.

**Comparar a só parecida.** Parecida não quer dizer de outra pessoa: a mesma imagem cortada, comprimida ou reenviada também cai aqui.

```bash
./scripts/moderar.sh <banco> parecidas
./scripts/moderar.sh <banco> parecida-ver <foto> <operador>
./scripts/moderar.sh <banco> parecida <foto> <operador> nao-e|do-caso "<o que viu>"
```

- Olhe primeiro a barrada, e não baixe nem copie. Cada abertura fica anotada, e o `parecida` só aceita a resposta depois de o arquivo ter carregado pelo link. A foto do caso separado não se abre por aqui.
- **Claramente outra** (`nao-e`): desliga na hora e sai no prazo comum de 72 horas da recusa, respeitada a revisão.
- **A mesma imagem, mesmo cortada ou editada** (`do-caso`): sai com a validação da autoridade, como a idêntica. De outra conta, é fato novo: preserve a conta e os registros dela e chame o Jurídico.
- **Outra foto que também pode mostrar menor:** abra um caso próprio, pelo roteiro de caso separado.
- **Na dúvida, não marque:** ela continua ligada ao caso. Chame o Jurídico, que opina em até 24 horas.
- **Ninguém comparou:** nada se apaga sozinho. O alerta chega às 24 horas e depois todo dia.
- Caso que termina como "não é menor" solta a parecida, que segue o prazo comum.
- A quem teve a foto barrada não se diz que houve denúncia, que existe um caso nem com o que ela se parece.

Ao aprovar qualquer outra foto, o servidor confere de novo: `foto_nao_conferida` quer dizer que a fila ainda não leu o arquivo (espere alguns minutos); a resposta `barrada` quer dizer que uma igual foi retirada no meio, e a foto foi barrada.

| Alerta | O que fazer |
| --- | --- |
| `reenvio_sem_codigo` | Um caso de foto ficou sem código por mais de 30 minutos, ou o arquivo não pôde ser lido. Confira o caso: sem código, a mesma foto entra de novo. |
| `foto_parecida_sem_comparar_<fim do id da foto>` | Barrada só parecida sem comparação há mais de 24 horas. Compare hoje, como acima. |
| `foto_barrada_sem_apagar` | O arquivo de uma foto barrada passou de 72 horas. Veja a rotina de expurgo e a fila `expurgo_midia`. |
| `texto_retirado_em_outra_conta` | Um texto marcado é usado também por outra conta ou casa. Confira os outros usos (seção 3.7). |
| `codigos_de_reenvio_para_rever` | Há código com 11 meses sem revisão. Faça a revisão anual (seção 3.8). |
| `codigos_de_reenvio_revisao_atrasada` | Há código com mais de 12 meses sem revisão: a revisão está **atrasada**. Nada é apagado; faça a revisão (seção 3.8). |

---

### 3.7. Texto igual a um já retirado

Com a chave da denúncia urgente ligada, o texto que a equipe marcar não é escrito de novo, por qualquer conta: perfil, serviços, vaga, escala, recado da chamada e motivo de cancelamento. A recusa que a pessoa recebe é a mesma do filtro de texto, e nada nela diz que houve denúncia.

- **Marque só o que descumpre a regra.** Ao rodar `retirar`, o comando pergunta os campos e mostra, antes do `CONFIRMO`, o que ganha código. Campo sem marca volta a poder ser escrito. Campo curto não gera código, mesmo marcado, e o comando avisa.
- **Depois.** `./scripts/moderar.sh <banco> textos-para-marcar` lista as retiradas sem marcação (também as antigas e as feitas com a chave desligada). `./scripts/moderar.sh <banco> marcar-texto <retirada> <operador> [campo,campo]` marca; sem campos, registra que ninguém vai ser marcado e tira da lista. Caso separado se marca antes da decisão.
- **Outra conta ou casa usa o texto**, no ar ou escondido em análise. O código vale só para quem publicou e sai com o caso. A equipe recebe o alerta `texto_retirado_em_outra_conta`, e a resposta do comando diz onde estão os outros usos. Confira: se o outro também descumprir as Regras, retire e **marque**: com duas retiradas marcadas, de autores diferentes, o texto passa a ser recusado a todos, mesmo que um terceiro uso continue no ar. Retirada sem marca não muda o alcance. Conteúdo devolvido volta a poder ser escrito por quem o publicou.
- **Revisão pedida por e-mail.** Responda com o texto abaixo, para todo texto recusado, inclusive pelo filtro comum:

> Recebemos o seu pedido de revisão. O nosso servidor não guarda o texto recusado. Para uma pessoa da equipe conferir, responda a este e-mail com o texto, do jeito que você escreveu, e diga em que parte do app tentou usar: perfil, vaga, recado da chamada ou motivo do cancelamento. Mande só o texto, sem foto, print, vídeo, link ou arquivo. Se ele tiver conteúdo sexual com criança ou adolescente, não mande: diga só em que parte do app tentou usar. Depois de receber o texto, uma pessoa da equipe confere e responde em até 5 dias úteis.

- Se o primeiro e-mail já trouxer o texto e o lugar, não peça de novo.
- Com o texto em mãos, `./scripts/moderar.sh <banco> revisar-texto <operador>` diz com que retirada ele casa; com `liberar` no fim, apaga o código. Cole o texto só na entrada do comando: não o ponha na linha de comando, em chamado, planilha ou mensagem, e não encaminhe o e-mail. Não há lista de contas liberadas.
- Se algum código que casa for de **caso separado**, `liberar` recusa (`caso_separado`) e não apaga nenhum, nem os outros: decida o caso e tire a separação antes de liberar. Sem `liberar`, a consulta continua mostrando.
- Se chegar conteúdo sexual com criança ou adolescente, mesmo sendo só texto: não peça mais nada, não abra anexo, não encaminhe, e trate como caso separado.
- Se a pessoa não mandar o texto, não escreva "recusa mantida": ninguém revisou. Se o texto não casar com nenhum código, não cite denúncia na explicação.

### 3.8. Revisão anual dos códigos

> Uma vez por ano, revise os códigos que impedem o reenvio, por lote: foto ou texto, e mês de criação. Não tente descobrir de que caso, conta ou pessoa era um código. Mantenha o lote se a função está em uso e os códigos ainda servem para a comparação. Se o caso ainda está guardado, mantenha e escolha "caso ainda guardado". Apague só se a função acabou de vez, se o modo de calcular mudou e os códigos não servem mais, se o lote nasceu de erro ou se houver ordem de autoridade, da Justiça ou mudança na lei. Em caso de ordem ou lei, fale antes com o Jurídico. Escolha o motivo na lista. Na dúvida, mantenha e pergunte ao Jurídico. Se a revisão atrasar, nada é apagado: o alerta continua todo dia até alguém revisar.

1. `./scripts/moderar.sh <banco> codigos-para-rever` lista os lotes para rever: tipo, mês de criação, quantos códigos, a última revisão e quantos ainda têm caso guardado.
2. Para manter: `./scripts/moderar.sh <banco> manter-codigos <operador> <foto|texto> <MM/AAAA> <motivo>`.
3. Para apagar: `./scripts/moderar.sh <banco> apagar-codigos <operador> <foto|texto> <MM/AAAA> <motivo>`, e `CONFIRMO`. **Não se desfaz:** o conteúdo volta a poder ser publicado.

| Motivo na lista | No comando | Serve para |
| --- | --- | --- |
| função em uso e código útil | `em_uso` | manter |
| caso ainda guardado | `caso_guardado` | manter |
| função encerrada | `funcao_encerrada` | apagar |
| modo de calcular mudou | `calculo_mudou` | apagar |
| lote criado por erro | `criado_por_erro` | apagar |
| ordem ou mudança na lei | `ordem_ou_lei` | apagar |

- O código com caso guardado **fica nos dois comandos** e é registrado como "caso ainda guardado": `apagar-codigos` não o toca. Num lote em que todos têm caso, mantenha com `caso_guardado`; num lote misto, com `em_uso`.
- Fica registrado quem reviu, quando, o lote, o que fez, o motivo e quantos, sem os códigos. O registro sai 5 anos depois, na rotina diária.

## 4. Critérios de Classificação de Denúncias

Toda denúncia registrada deve ser avaliada sob três critérios objetivos:

### 4.1. Denúncia Grave (Suspensão Imediata - RN13)
- **Hipóteses:**
  - Assédio moral, sexual ou discriminação (raça, gênero, orientação, religião).
  - Agressão física ou ameaça à integridade física no turno.
  - Fraude financeira, extorsão ou cobrança indevida por fora da plataforma.
  - Documentação falsa ou falsidade ideológica cadastral.
- **Ação:**
  - Confirmada a veracidade preliminar com as partes ou mediante comprovantes (mensagens, fotos, áudios), executar `suspender-conta.sql`.
  - O script suspende o usuário (`estado = 'suspensa'`), cancela turnos futuros e grava a ocorrência.

### 4.2. Denúncia de Conteúdo (Moderação em 24h - Diretriz 1.2)
- **Hipóteses:**
  - Vaga contendo termo ofensivo que escapou ao filtro, dados de contato explícitos na descrição, ou exigências discriminatórias.
- **Ação:**
  - `./scripts/moderar.sh <banco> ocultar <vaga> <operador> "<motivo>"`; só o texto livre sai com `ocultar-texto`.
  - A vaga **não é cancelada** (decisão de 29/09, contrato 0.2.23): sai da vitrine, do despacho e dos avisos de vaga, não recebe candidatura nova, a casa não escolhe candidato nem a republica (`422 vaga_oculta`) e vê a vaga como "oculta pela Equipe" no painel. Confirmados seguem confirmados e candidaturas pendentes seguem pendentes. O autor é orientado por e-mail (Modelo C1; quando só o texto sai, C2). **Não suspender sumariamente** se for a primeira infração leve de texto (RN13).
  - **Não há como corrigir o texto de uma vaga publicada.** Quem ainda precisa de gente publica outra vaga com o texto certo, só com as posições que faltam.
  - `reexibir` é para quando a equipe se enganou, ou deu razão a quem contestou: tira a marca e não muda o texto nem o estado (vaga que a casa cancelou continua cancelada). Só vale para a vaga que a Equipe ocultou (senão `422 campo_invalido`, `details: vaga_nao_ocultada`). Confere os outros casos da vaga: havendo caso separado ligado a ela (vaga, turno, chamada ou conteúdo), recusa com `409 conteudo_em_denuncia`, e o mesmo vale para `reexibir-texto` e para `manter` o texto da vaga; desfazer outra separação também não o devolve. Contam como ligadas as vagas do mesmo evento com o mesmo texto. Se o `reexibir` terminar antes de o caso ser separado, quem separa oculta de novo quando não houver conteúdo próprio do caso.
  - **Ocultar não encerra denúncia nenhuma.** O comando lista as abertas contra a casa naquela vaga, com protocolo, motivo e prazo; o caso com caminho próprio aparece sem protocolo. As demais se acompanham em `pendentes`. Decida cada uma e encerre com `./scripts/moderar.sh <banco> encerrar <protocolo> <operador> "<justificativa>"`. Enquanto aberta, ela segue no alerta de prazo, a falta que ela suspende continua suspensa (`encerrar`, `retirar`, `manter` e `fora` avisam antes de ela voltar a contar; para anular, a posição é a do turno da denúncia) e o caso conta como em apuração: os dados ligados a ele ficam guardados até alguém encerrar.
  - **Reexibir uma vaga publicada que ainda não começou faz o servidor oferecê-la de novo a quem ainda não recebeu o aviso.**

### 4.3. Denúncia Improcedente ou Desentendimento Leve
- **Hipóteses:**
  - Divergência simples sobre execução de tarefa no turno, reclamação de atraso isolado (já tratado pelo motor de avaliação e comparecimento).
- **Ação:**
  - Registrar arquivamento na ocorrência e responder só a quem denunciou, nunca às duas partes (modelo F2, seção 7).

---

## 5. Execução dos Scripts Operacionais

Todos os scripts operacionais utilizam transações atômicas e gravam ocorrências auditáveis em `public.ocorrencia`. **Nunca altere diretamente as tabelas por UPDATE sem registro de ocorrência.** O que a equipe muda no dia a dia passa pelo `moderar.sh`, que diz o banco e pede a confirmação.

### 5.0. Quem é da equipe

Todo comando que pede `<operador>` (`operador_id` nos `.sql`) quer o id em `public.usuario` da conta de quem executa. A conta precisa estar **ativa**, estar na **lista da equipe** (`privado.conta_equipe`) e não ser a do alvo. Fora da lista, o servidor recusa (`403 sem_permissao`, `operador_id`) e nada muda. Quem executa é o autor da ocorrência, nunca o alvo. Assim o motivo de uma suspensão não some quando a conta suspensa é excluída (a retenção apaga o relato das ocorrências de autoria da conta excluída), e a exportação de dados do alvo não lhe atribui o texto interno da equipe.

Abra o `psql` no serviço (`psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>"`) e cole o SQL.

**O seu id de operador**, pelo e-mail da sua conta no Frila:

```sql
select id, estado from public.usuario where email = '<o e-mail da sua conta>';
```

**Entrar na lista e sair dela só com a autorização de um sócio.** Quem cuida do servidor roda o SQL abaixo, direto no `psql`. Quem está na lista também fica fora das métricas do produto.

```sql
-- entrar (só conta ativa); a segunda consulta confirma
insert into privado.conta_equipe (usuario_id)
select u.id from public.usuario u where u.id = '<uuid>' and u.estado = 'ativa'
on conflict do nothing;
select usuario_id, criado_em from privado.conta_equipe where usuario_id = '<uuid>';
```

```sql
-- sair: devolve o id de quem saiu; o que a pessoa já fez continua registrado
delete from privado.conta_equipe where usuario_id = '<uuid>' returning usuario_id;
```

### 5.1. Suspender Conta
```bash
./scripts/moderar.sh <banco> suspender <uuid-do-usuario> <uuid-do-operador> "Assédio verbal no turno, contra a seção 8 dos Termos de Uso."
```
O comando mostra de quem é a conta, o texto que a pessoa vai ler e o que sai com a suspensão (turnos, vagas e candidaturas), e só suspende depois que você digita `CONFIRMO`. A pessoa não recebe e-mail sozinha: envie o Modelo A.

**O motivo é lido pela pessoa suspensa**, no app e no arquivo de "Exportar meus dados". Escreva a regra descumprida, sem citar denúncia nem outra pessoa. O banco só reconhece a palavra: recusa todo motivo com "denúncia", "denunciou" e parecidas, com o detalhe `motivo_cita_denuncia`. Ele não reconhece nome de gente nem "queixa" ou "reclamação": isso é com quem confirma. Se a falta foi acusar alguém sem verdade, escreva "Acusação falsa contra outra pessoa".

### 5.2. Reativar Conta (Após Julgamento de Contestação)
```bash
./scripts/moderar.sh <banco> reativar <uuid-do-usuario> <uuid-do-operador> "Contestação aceita: comprovado que o profissional esteve no local e não houve recusa dolosa."
```

### 5.3. Moderação de Conteúdo (Ocultar / Reexibir)
```bash
# Ocultar vaga denunciada
./scripts/moderar.sh <banco> ocultar <uuid-da-vaga> <uuid-do-operador> "Observações contêm texto desrespeitoso aos candidatos."

# Reexibir: a equipe se enganou (a vaga futura volta a ser oferecida a quem ainda não recebeu)
./scripts/moderar.sh <banco> reexibir <uuid-da-vaga> <uuid-do-operador> "A conferência mostrou que o texto não descumpre a regra."
```

As decisões sobre a vaga e o texto dela saem no arquivo de "Exportar meus dados" de quem publicou, em frases prontas e só com o dia. O `motivo` que a equipe escreve não sai.

**Vaga inteira escondida: o que se apaga e quando.** Seis meses depois do que vier por último, o `ocultar` ou a decisão `retirar` sobre o texto da vaga (na primeira análise ou na `contestacao-aceita`), a rotina diária apaga quem recebe, o traje e as observações. Sem essa decisão, espera também o fim do último turno: denúncia recusada, encerrada sem decisão ou sobre outra coisa não dispensa a espera. Antes, a equipe recebe o alerta `apagamento_em_7_dias_<protocolo>`, com o começo da `ocorrencia_id` do `ocultar`. **Os 7 dias contam de quando o e-mail saiu:** enquanto ele não sai, o alerta se repete a cada dia e nada se apaga. Se a decisão `retirar` sair depois do alerta, ele deixa de valer, e sai outro 7 dias antes da nova data.

- **Alerta `apagamento_em_7_dias_turno_<protocolo>`:** há turno por terminar. Antes de apagar, avise quem tem o turno de quem recebe e do traje, se esse não for o trecho que violou as Regras.
- **Endereço e ponto no mapa:** com turno confirmado, mesmo que cancelado depois, ficam 5 anos depois do horário marcado para o fim dele; sem turno, saem junto com os textos. Se o problema está no endereço, marque, e eles saem junto mesmo com turno. Quem é parte na denúncia não marca. Marcou errado, desfaça antes de apagar:
  ```bash
  ./scripts/moderar.sh <banco> endereco-no-problema <uuid-da-vaga> <uuid-do-operador> "<motivo>"
  ./scripts/moderar.sh <banco> endereco-sem-problema <uuid-da-vaga> <uuid-do-operador> "<motivo>"
  ```
  **No motivo, não escreva o endereço nem o nome de ninguém.** A resposta sobre a vaga e a anotação dela saem 5 anos depois ou, se vier depois, quando o endereço e o nome saírem da vaga. Denúncia, contestação, apuração e pedido de autoridade seguram, e a marca de problema no endereço não sai por essa rotina.
- **Segura:** denúncia aberta ou caso em apuração, contestação marcada, outra retirada do mesmo texto ainda no prazo e pedido de autoridade. Vale em toda rotina que apaga, inclusive a de 5 anos, que também espera o prazo desta vaga.
- **Quem publicou contestou:** `contestacao <protocolo>`, com a `ocorrencia_id` do `ocultar` ou o protocolo da denúncia sobre a vaga; ao responder, `contestacao-respondida` no mesmo protocolo. Cada protocolo é uma contestação, e a vaga só se solta com todas respondidas. Depois de apagado não há o que contestar.
- Depois de apagado, `reexibir` recusa (`409 conteudo_apagado`).
- Quem publicou excluiu a conta: o texto sai nos prazos da exclusão. Com contestação em análise, o que sai na hora vai para a guarda da apuração, ligado ao protocolo da contestação (`privado.operacao_ler_guarda`, com cada leitura anotada).
- **Evento:** o nome e o endereço do evento da vaga não saem junto. Se o problema estiver neles, a equipe trata o evento à parte.
- **Não copie o texto escondido no motivo** de comando nenhum: o motivo não se apaga junto.

**Só o texto escondido (`ocultar-texto`).** Valem as mesmas regras para o que ficou guardado de quem recebe, do traje e das observações: 6 meses do que vier por último, esconder ou a decisão `retirar` (na primeira análise ou na `contestacao-aceita`); a espera pelo fim do turno sem essa decisão; o alerta, também o `_turno_`, com os 7 dias contados do envio, sem valer o que saiu antes da decisão `retirar`; uma contestação por protocolo (a `ocorrencia_id` do `ocultar-texto` ou o protocolo da denúncia sobre a vaga), que segura também a vaga inteira e a retirada por denúncia que alcançam a mesma vaga, e que quem é parte numa denúncia sobre a vaga não marca nem responde; e as mesmas guardas, inclusive na rotina de 5 anos. Depois de apagado, `reexibir-texto` recusa (`409 conteudo_apagado`). Quem publicou excluiu a conta, ou a casa ficou sem ninguém: o texto guardado sai aos 15 dias, e não antes de 15 dias do `ocultar-texto`, se a vaga já não está em uso e nada o segura. **Não copie o texto escondido no motivo.**

**Classifique toda retirada, na própria decisão.** Toda retirada nasce `pendente` e só entra no arquivo de quem publicou depois de classificada: com a regra aplicada, ou tirada do arquivo. A classificação é **de cada retirada**, e não da denúncia nem da foto: duas retiradas da mesma foto têm cada uma a sua. Retirada é o que estava no ar e saiu: foto recusada na conferência do envio não é. A decisão de `retirar` já grava a regra. Quem publicou lê a regra, e nunca o motivo marcado por quem denunciou:
```bash
./scripts/moderar.sh <banco> regra <ocorrencia devolvida pelo comando> <operador> <regra>
```
| `regra` | As Regras da Comunidade... |
|---|---|
| `conteudo_intimo` | proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização |
| `ofensa` | proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa |
| `discriminacao` | proíbem discriminar |
| `violencia` | proíbem publicar atos de violência |
| `contato` | proíbem inserir dados de contato direto em textos livres |
| `golpe` | proíbem pedir adiantamentos, códigos, senhas ou dados bancários, ou divulgar vagas falsas |
| `dado_de_terceiro` | proíbem divulgar fotos, documentos ou dados de terceiros sem autorização |
| `termos` | (a frase da seção 8 dos Termos de Uso, quando nenhuma regra acima serve) |

`./scripts/moderar.sh <banco> retiradas` mostra o que espera: o número de cada retirada, do que se trata (texto da vaga ou vaga inteira, com função e dia; foto de perfil ou da casa) e o motivo gravado pela equipe ou pela conferência. Nada ali vem de quem denunciou, e o número é da equipe: não vai para a pessoa. `regra`, `classificar`, `corrigir-classificacao` e `tirar-do-arquivo` respondem como ficou: a retirada, a classificação e se ela entra no arquivo dos dados. Sem denúncia, ou quando há mais de uma retirada, classifique pelo número: `./scripts/moderar.sh <banco> classificar <retirada> <operador> <regra|termos|fora>`. A que retirada uma denúncia se liga fica gravado quando é certo (ao separar ou liberar, quando nasce a retirada de um caso separado, ou no primeiro comando sobre a denúncia) e não muda depois. Na denúncia de vaga que chega com mais de uma retirada no episódio, não se sabe qual é: `tirar-do-arquivo`, `regra` e `liberar` com regra recusam (`retirada_incerta`) e listam os números; `liberar` com `sem-retirada` vale e lista os que ficaram sem classificação.

**Nenhum comando fica calado.** Repetir o que já está feito responde e avisa que nada mudou. `tirar-do-arquivo` em ocorrência que não entra no arquivo é recusado (`sem_efeito`): confira o número.

**Classificação gravada não se troca** por `regra`, `classificar` nem `retirar`: o servidor recusa (`so_por_correcao`). `liberar` um caso que está separado é a exceção: a escolha vale para a retirada ligada àquela denúncia, e a anterior fica registrada, menos `crianca`. Se estiver errada: `./scripts/moderar.sh <banco> corrigir-classificacao <retirada> <operador> <regra> "<motivo>"`, que fica registrado. Para sair de `crianca`, são duas pessoas: o primeiro comando só registra a proposta, e a classificação muda quando outra pessoa, sem relação com o caso, rodar o mesmo comando com o motivo dela. No lugar da regra, `nenhuma` diz que nenhuma foi violada; o conteúdo só volta ao ar pelo `devolver`.

**`crianca` e `termos` na mesma foto:** com `crianca` numa retirada, `termos` é recusado nas outras (`foto_com_crianca`), e o que já estava gravado como `termos` volta a `pendente`, com registro. Classifique de novo com a regra que serve.

**Denúncia e retirada** se ligam pela decisão dela ou, sem decisão, pelo episódio: a retirada entre a volta anterior e a seguinte. Na vaga, a retirada que a equipe fez entre a devolução anterior e a seguinte; se houver duas no mesmo episódio, não se sabe qual é: nenhuma se liga, e cada uma se classifica pelo número.

**"Tirar do arquivo" antes de haver retirada** deixa uma marca, que aparece em `retiradas` e vale só para a próxima retirada daquele conteúdo.

**Liberar** só vale para caso separado, ou para soltar o aviso segurado com `sem-retirada`. Nos outros, o servidor recusa (`caso_nao_separado`) e nada muda.

`termos` é uma escolha, e não o padrão: a seção 8 não fala de nudez, de dado de contato nem de crianças. O alerta `retirada_sem_classificar`, uma vez por dia, diz quantas retiradas esperam. Retirada antiga se classifica uma a uma, depois de olhar o motivo guardado no registro, nunca em lote; se ele não disser, responda a quem perguntar que não há esse detalhe, sem deduzir.

**O motivo não diz a regra?** Não deduza. Rode `./scripts/moderar.sh <banco> classificar <retirada> <operador> fora`. **`fora` não tem volta:** a retirada sai do arquivo dos dados de quem publicou, e nenhum comando a põe de volta, nem `corrigir-classificacao`.

**Prazo para classificar.** As retiradas antigas se classificam antes de ligar a função. Se sobrar alguma, em até 5 dias úteis do primeiro alerta, e **nunca depois de 15 dias corridos do pedido da pessoa** (na dúvida, conte do clique em "Exportar meus dados"). Caso separado fica fora desse prazo até ser liberado. Linha que entra tarde pode sair sem "Você pode contestar": se a pessoa não foi avisada da retirada na época, aceite a contestação.

**Quem escreve perguntando** recebe resposta em até 15 dias, com o texto geral do aviso do arquivo. O suporte não confirma denúncia nem retirada e não diz que o arquivo está completo: repete o aviso e passa o pedido à equipe.

**A regra de crianças e adolescentes** (`crianca`: "proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes") tem caminho próprio. Nesse caso o arquivo nunca pode citar a seção 8.
- **Foto denunciada, com a chave ligada:** a regra entra por `retirar`, depois de `separar` e `liberar`.
- **Foto denunciada que já saiu do ar sem essa decisão:**
  1. Olhe a foto. Se há qualquer sinal de crime, ou se você ficou na dúvida, rode `separar` e pare: enquanto o caso está separado, nada vai ao arquivo. Nesse caso, quem libera depois é outra pessoa.
  2. É foto comum? Rode `./scripts/moderar.sh <banco> separar <denúncia> <operador> "<o que você viu>"`, depois `./scripts/moderar.sh <banco> marca <denúncia> <operador> sem-indicio foto "Olhei: é foto comum, sem sinal de crime"` e, por fim, `./scripts/moderar.sh <banco> decidir-aviso <denúncia> <operador> nao-comunicar "<motivo>"`.
  3. Se é a própria pessoa da conta que parece ter menos de 18 anos, não é esta regra: é a dos 18 anos.
- **Vaga ou texto, sem denúncia:** o servidor recusa `crianca`.
  1. Oculte com `ocultar` ou `ocultar-texto` e anote a `ocorrencia_id` da resposta. Enquanto não for classificada, a retirada não aparece no arquivo.
  2. Tire a decisão do arquivo de uma vez: `./scripts/moderar.sh <banco> tirar-do-arquivo <ocorrencia_id> <operador>`. Não há volta por aqui.
  3. Se a pessoa perguntar, quem responde é uma pessoa da equipe.

Há decisão que só uma pessoa responde. O roteiro está no documento interno.

### 5.3.1. Nome em análise

Só para denúncia **sobre o nome**, de imagem íntima ou de violência contra a mulher, ou em caso separado. **Nada troca sozinho:** quem vê o alerta roda o comando, no mesmo prazo do caso. Quem opera é alguém da equipe sem relação com o caso, e o motivo fica anotado.

- `./scripts/moderar.sh <banco> nome-trocar <protocolo> <uuid-do-operador> <motivo>`: o nome da pessoa ou da casa vira "Nome em análise" para todos, também para ela e em turno já confirmado. O turno se confere pela função, pelo horário, pelo endereço e pelo código de chegada.
- **Não se confirmou:** `nome-devolver`, e depois `encerrar` o caso. `retirar` e `manter` não valem para o nome.
- **Confirmou:** `nome-retirar` (aparece "Nome retirado") e depois `encerrar`. Peça à pessoa, por e-mail, o nome novo, e grave com `nome-novo <protocolo> <uuid-do-operador> "<nome>" <motivo>`. O app não deixa a pessoa trocar o nome. O nome novo segue a regra do cadastro: sem telefone, e-mail, @ nem endereço de site, com 2 letras ou mais. Para corrigir, rode `nome-novo` de novo.
- O original fica guardado e sai 6 meses depois da retirada. Conta excluída no meio: nada volta.
- **Antes de `encerrar`:** com o nome trocado, o caso só se encerra depois de `nome-devolver` ou `nome-retirar`.
- **Turno marcado:** a resposta do comando diz quantos turnos confirmados há nas próximas 48 horas (`turnos_confirmados_48h`). Havendo algum, avise os dois lados pelo suporte: o nome aparece "em análise" e o turno continua valendo, conferido pelo código de chegada.
- **Confira o mesmo nome em outros lugares**, que o comando não troca: texto da vaga, nome do evento, apresentação do perfil e a foto ou o logo. Para cada um, siga a decisão de conteúdo (5.3).
- O original segue guardado enquanto houver outro caso aberto sobre o nome, ordem de autoridade sobre a conta ou a casa, ou contestação em análise.
- **Uma troca em vigor por pessoa ou casa.** Os comandos de um caso mais antigo são recusados e dizem o protocolo da que vale.
- **Passados os 6 meses**, o original já saiu: `nome-devolver` é recusado; grave o nome que a pessoa escolher com `nome-novo`.
- Troca sem `nome-devolver` nem `nome-retirar` há mais de 24 horas avisa a equipe todo dia (`nome_sem_decisao_…`).
- A contestação da retirada do nome não vale em caso separado ou com criança.
- **Nome que não volta:** se a conta foi excluída ou já há um nome novo, `nome-devolver` não mexe na tela e responde `nome_nao_voltou`. O original fica por 15 dias depois da decisão e sai na rotina diária seguinte, salvo se algo o segura (`segurado`): outro caso aberto sobre o nome, caso separado, ordem de autoridade, contestação em análise ou outro caso que confirmou a violação, pelo prazo que terminar por último. Quando o último acabar, sai na rotina seguinte. O próprio caso não segura, salvo se estiver separado: caso separado segura até o fim da marca, também antes de ela existir.
- **Quem denunciou contestou o "não se confirmou":** rode `contestacao <protocolo> <uuid-do-operador> <motivo>` dentro dos 15 dias, e `contestacao-respondida` depois de responder. Passado o prazo, depois da primeira rotina diária não se abre contestação nova, mesmo com o original ainda guardado; as já abertas se respondem.
- **Voltar as migrações do nome:** com original guardado depois de um `nome-devolver`, nem a volta desta regra (`voltar-nome-guarda-o-original.sql`) nem a anterior (`voltar-nome-em-analise.sql`) rodam, mesmo que a mensagem peça para devolver antes: já foi devolvido. A saída é esperar o que o segura acabar e a rotina diária passar, ou consertar com uma migração nova. Não rode comandos de nome durante a volta.
- O e-mail de decisão do nome não sai sozinho: responda a quem denunciou (`a-responder`).

#### Avisar quem teve o nome trocado

O aviso **não sai sozinho**: mande pelo suporte, para o e-mail da conta (no caso de casa, para quem a administra), **na troca**, no mesmo atendimento, e **de novo na decisão**.

**Na troca.** Assunto: `Um conteúdo seu está em análise no Frila`

> Olá! Este e-mail é da equipe do Frila e trata de um conteúdo seu no aplicativo. Os detalhes estão logo abaixo.
>
> Trocamos o seu nome no Frila por "Nome em análise", de forma provisória, enquanto a equipe analisa se ele está de acordo com as Regras da Comunidade, que [regra]. Ainda não há decisão. A sua conta, as suas candidaturas e os seus turnos não mudam: turno confirmado continua valendo, e a chegada se confere pelo código. Uma pessoa da equipe decide em até 24 horas, e você recebe o resultado por e-mail. Até lá, não dá para trocar o nome. Se você discorda, conteste respondendo a este e-mail. Respondemos em até 24 horas.

- **Casa:** troque "o seu nome" por "o nome do seu estabelecimento", e "as suas candidaturas e os seus turnos" por "as suas vagas e os seus turnos".
- **[regra], imagem íntima:** `proíbem publicar nudez, conteúdo sexual e imagem de outra pessoa sem autorização`.
- **[regra], violência:** `proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa`.

**Na decisão.** Assunto: `Decisão sobre um conteúdo seu no Frila`, com a mesma primeira frase ("Olá! Este e-mail é da equipe do Frila...").

> **Voltou:** A equipe terminou a análise, e o seu nome voltou a aparecer no Frila. Motivo: está de acordo com as Regras da Comunidade. Você não precisa fazer nada.

> **Retirado:** A equipe analisou e retirou o seu nome do Frila. Motivo: [motivo]. As Regras da Comunidade [regra]. Responda a este e-mail com o nome novo. Se você discorda, conteste em até 5 dias úteis respondendo a este e-mail. Respondemos em até 24 horas.

- **Não se confirmou, mas já há outro nome** (`nome_nao_voltou`): não use "Voltou". Mesmo assunto e mesma primeira frase, e um destes textos. **Não prometa devolver o nome antigo:** depois de `nome-devolver`, o `nome-novo` é recusado. Conta excluída não recebe e-mail.

> **Pessoa:** A equipe terminou a análise do seu nome anterior no Frila. Ele está de acordo com as Regras da Comunidade. Como o seu nome foi trocado por outro durante a análise, continua valendo o nome novo, e o anterior não volta a aparecer. Você não precisa fazer nada.

> **Casa:** A equipe terminou a análise do nome anterior do seu estabelecimento no Frila. Ele está de acordo com as Regras da Comunidade. Como o nome foi trocado por outro durante a análise, continua valendo o nome novo, e o anterior não volta a aparecer. Você não precisa fazer nada.

- **Quem denunciou:** mande a decisão no mesmo atendimento.
- **Contestação que o comando recusa** (passaram os 15 dias da decisão e a rotina diária já passou): analise pelo relato e pelo motivo registrado, responda em até 24 horas e anote no caso.
- **Não escreva:** o nome trocado, o protocolo, quem denunciou nem o motivo que essa pessoa escolheu. O motivo da decisão também não repete o nome, porque fica registrado.

**Quando não avisar na troca:**

- suspeita com criança ou adolescente, ou caso separado: espere a decisão registrada sobre o aviso, ou a orientação da autoridade;
- sigilo imposto por lei ou ordem judicial;
- conta excluída ou sem e-mail.

Risco para quem denunciou **não** basta para deixar de avisar, porque a pessoa já vê o nome trocado. Em perigo concreto, segure por pouco tempo, anote o motivo no caso e peça orientação.

**Contestação durante a análise:** vale. Entra na mesma análise, com resposta em até 24 horas.

### 5.4. Fechar Chamado Manual sem E-mail Recebido (D16, SU-RN10)
Quando o prazo de 5 dias úteis do chamado de suporte expirar e nenhum e-mail tiver sido recebido na caixa postal:
```bash
# Pelo UUID da ocorrência ou pelo protocolo curto (8 hexadecimais; se dois chamados abertos tiverem o mesmo, use o UUID):
./scripts/moderar.sh <banco> fechar-chamado <uuid-da-ocorrencia>
./scripts/moderar.sh <banco> fechar-chamado A1B2C3D4

# Opcionalmente, com outro resultado:
./scripts/moderar.sh <banco> fechar-chamado <uuid-da-ocorrencia> "atendido_por_outro_canal"
```

---

### 5.5. Suporte que fica 5 anos

O pedido de suporte feito pelo app sai 12 meses depois da resposta. Ele fica 5 anos quando está ligado a uma denúncia ou a um pedido da pessoa sobre os dados dela. O que é do mesmo turno de uma denúncia, o servidor reconhece sozinho. Os outros, marque ao responder:
```bash
./scripts/moderar.sh <banco> marcar-suporte <uuid-da-ocorrencia> <uuid-do-operador> pedido_de_dados
```
O `motivo` é `denuncia` ou `pedido_de_dados`.

**Pedido aberto de quem excluiu a conta.** O texto sai 15 dias depois da exclusão. Até lá, o pedido aparece em `privado.suporte_de_conta_excluida()`, na checagem diária e num alerta por dia (`suporte_de_conta_excluida`). Pode ser relato de risco ou pedido sobre os dados: leia, responda e marque enquanto há texto. Quando o texto sai, a rotina encerra o pedido com o resultado "Encerrado sem resposta: conta excluída", e o prazo conta daí. O que está preso por apuração ou ordem continua aberto. Denúncia e contestação nunca se encerram sozinhas.

**Esse pedido não foi respondido.** Quem contar atendimentos deixa de fora as linhas com esse resultado (`privado.resultado_sem_resposta()`).

### 5.6. Ver o que a rotina diária vai apagar

A lista é a mesma que a rotina usa. Só lê:
```sql
select classe, presa_por, count(*), min(vence_em) as vence_desde from privado.ocorrencias_vencidas() group by 1, 2 order by 1, 2;
```
Sai o que tem `presa_por` vazio ou `sai_com_a_suspensao` (a reativação, que sai na mesma rodada da suspensão dela). O resto está vencido e fica: `apuracao`, `ordem`, `sem_guarda`, `citada` (outro registro ainda aponta para ela, como a vaga oculta) ou `suspensao_guardada`. A linha `citada` pode sair no mesmo dia: a limpeza das vagas roda antes, e, quando a vaga dela é limpa, nada mais aponta para o registro. Uma ordem sobre a casa ou a vaga também aparece como `ordem` nos registros do turno e da chamada, mesmo depois que eles saem.

Se `ligacoes_das_ocorrencias` aparecer em `falhas`, as limpezas de chamadas, turnos e vagas não rodaram naquele dia e também aparecem ali. Elas voltam sozinhas quando o passo passar.

**Antes de publicar a rotina no real:** na mesma transação da migração e antes do commit, essa lista tem de vir vazia. Se vier uma linha, volte atrás e leia.

Pedido sem resposta de conta aberta, suspensão em vigor e denúncia aberta não têm data e nunca saem: responder e encerrar é o que faz o prazo correr. O registro que não se encaixa em nenhum tipo também nunca sai; a rotina conta esses em `sem_prazo`.

### 5.7. Documento de estabelecimento sem ninguém na equipe

Quem cadastra o CNPJ ou CPF de um estabelecimento sem ninguém na equipe recebe um estabelecimento novo, vazio, e o número sai do antigo. Não passa enquanto houver suspensão em vigor de quem estava na equipe (conta excluída suspensa: 5 anos da suspensão) ou denúncia em aberto contra o estabelecimento ou contra quem estava na equipe. A denúncia que eles fizeram não segura. Quem tenta recebe a mesma recusa de um documento em uso, sem o motivo.

**Quem já estava sem ninguém quando a regra entrou não tem a marca de saída e fica preso até ser conferido.** No dia da publicação, confira todos, antes de correrem os 15 dias da limpeza.

```bash
./scripts/moderar.sh <banco> casas-sem-ninguem
./scripts/moderar.sh <banco> conferir-casa <casa_id> <operador> "<como se conferiu>"
```

Antes de conferir, veja se houve suspensão de quem era da equipe (a coluna `alguem_ja_suspenso` olha quem publicou vaga ou chamou por lá; quem nunca publicou não aparece) ou denúncia (`denuncia_aberta`). **Houve suspensão que vale:** não confira; marque com `supabase/operacao/marcar-suspensao-na-casa.sql`, que segura o número por 5 anos da suspensão.

**Troca indevida** (quem prova que o número é seu, e foi outra pessoa que o cadastrou): suspenda cada conta da equipe do estabelecimento novo (5.1) e rode `supabase/operacao/desfazer-troca-de-documento.sql`. Com duas contas ou mais, a suspensão não cancela as vagas, e o roteiro recusa até elas e os turnos confirmados terminarem, dizendo quantos e até quando. Feito, **o dono cadastra na hora**, antes que quem estava na equipe volte com outra conta. Nada do antigo passa para ele. Confirme a identidade por fora antes, e não escreva o documento na justificativa.

A pessoa suspensa que procurar o suporte precisa saber da suspensão e de como contestar (Termos). Nunca diga quem denunciou.

### 5.7.1. Confirmar a presença em casa sem ninguém na equipe

Quem trabalhou num turno registrou a chegada, o turno fechou como **não verificado** e a casa ficou sem ninguém na equipe: a pessoa pede a revisão, e uma pessoa da Equipe Frila decide.

Antes, confira: o pedido é de quem trabalhou no turno; a casa está mesmo sem ninguém, e **desde quando**; há chegada registrada; há ou não denúncia sobre o turno; e você não tem relação com a vaga (casa, publicação, turno, candidatura, chamada ou denúncia). Junte o que mostra que a pessoa trabalhou.

A posição sai do turno do pedido, junto com o que se sabe da chegada:
```sql
select p.id as posicao_id, p.estado, p.falta, t.verificacao, t.checkin_tipo, t.checkin_distancia_m, t.checkin_recebido_em,
       t.checkin_em, t.checkout_em
  from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = '<turno_id>';
```
Desde quando a casa está sem ninguém (a última saída registrada; sem linha, confira por outro caminho):
```sql
select max(s.saiu_em) as sem_ninguem_desde
  from public.turno t join public.posicao p on p.id = t.posicao_id join public.vaga v on v.id = p.vaga_id
  join privado.casa_saida s on s.estabelecimento_id = v.estabelecimento_id
 where t.id = '<turno_id>';
```
Denúncia sobre o turno (aberta ou já decidida):
```sql
select o.id, o.motivo, o.criada_em, o.resolvido_em
  from public.ocorrencia o left join public.turno t on t.id = '<turno_id>'
 where o.tipo = 'denuncia' and (o.turno_id = t.id or o.posicao_id = t.posicao_id);
```

Confirmada a presença, rode:
```bash
psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v posicao_id="<uuid>" -v motivo="<o que se conferiu>" -v operador_id="<operador>" -f supabase/operacao/confirmar-presenca.sql
```
O turno passa a verificado, a taxa de comparecimento e os turnos realizados são refeitos, e o turno passa a informar aos apps que a confirmação foi **da equipe do Frila**, nunca da casa. A confirmação corrige a presença, não o endereço: sem presença verificada ele pode já ter sido apagado, e isso não volta. Não prometa o endereço. Repetir não muda nada.

Fica o registro de quem confirmou, quando e por quê, por 5 anos depois do fim do turno. A pessoa vê a confirmação e a data; o motivo é entregue se ela pedir ao suporte. Por isso, não escreva nele o nome de ninguém, nem o de quem trabalhou, e não ponha endereço, contato nem documento.
```sql
select confirmada_em, confirmada_por, motivo from privado.presenca_confirmada_pela_equipe where turno_id = '<turno_id>';
```

| Recusa | O que quer dizer |
|---|---|
| `casa_com_equipe` | Há alguém na casa: a confirmação é dela, no prazo dela |
| `checkin_pendente` | Não há chegada registrada. Se ficou falta e ela não se sustenta, é o `anular-falta.sql` |
| `turno_nao_fechado` | O turno ainda não fechou como não verificado, ou a posição não foi cumprida |
| `checkin_ja_confirmado` | A presença já estava confirmada por outro caminho |
| `sem_permissao` | Você não é da equipe ou tem relação com a vaga: outra pessoa decide |

### O alerta que toca no celular

Enquanto houver denúncia urgente sem decisão, ou caso separado, sem ninguém cuidando, o Slack recebe uma mensagem a cada 10
minutos, com o prazo e o protocolo curto de cada caso. O tipo não vai na mensagem: aparece ao abrir o caso. O e-mail de alerta continua igual, por outro caminho.

```bash
./scripts/moderar.sh <banco> assumir <protocolo> <operador>
```

Assumir cala o alerta daquele caso. Com a peça ainda no ar, por 30 minutos; fora do ar, a posse vence sozinha, de 30 minutos a
4 horas, conforme o prazo. Decidir o caso encerra o alerta. O caso separado já comunicado também para de tocar: dali em diante
só se espera a validação.

Quem posta no Slack é a função `tocar-alerta`; o banco só a chama, com o segredo do agendador, e não vê a chave do robô. Cada
servidor precisa, gravados à mão: a chave do robô como segredo das funções, `SLACK_TOQUE_TOKEN` (com `supabase secrets set
--env-file`, lendo de um arquivo fora do repositório, nunca na linha de comando); o canal em `privado.toque.canal`; e os membros
em `privado.toque_destino`. O endereço da função sai de `edge_function_url`, ou de `toque_function_url` se gravado. Faltando
algum, não toca: registra "bloqueado", e o alerta `toque_falhou` vai por e-mail, com o que falta e o protocolo de cada caso à
espera. Só conta como enviado quando o Slack responde `"ok": true`; três falhas seguidas mandam o mesmo alerta. Para conferir a
chave sem postar nada: `select privado.conferir_toque();`. Sem ela conferida, a denúncia urgente não liga. Para calar o Slack na
hora, esvazie `privado.toque_destino`: os casos à espera passam a ir por e-mail.
Só no servidor de teste existe o segredo `SLACK_TOQUE_AVISO` = `teste`: o alerta começa com "TESTE, pode ignorar". No real
ele não pode existir, para um alerta de verdade nunca sair marcado como teste.

---

### 5.8. O recibo por e-mail

A confirmação de recebimento é o protocolo na tela; o recibo por e-mail pode não sair.

**Quem perdeu o protocolo do aviso sem conta:** Se a pessoa não tiver o protocolo, procure o caso pelo e-mail que ela informou no aviso. Responda só para esse e-mail.

O limite diário daqui vale só para o segundo recibo em diante, no mesmo dia, de quem denuncia com a conta. A primeira confirmação do
dia, o recibo de caso urgente, a decisão, a resposta pronta e o pedido de dado dessa conta saem como antes. O recibo de quem não tem
conta segue o limite do aviso. Sem valor gravado, nada muda. O valor é gravado por quem é da operação e não fica no repositório:

```sql
select privado.mudar_limite_de_recibo_com_conta(<recibos a mais por dia>, '<id de quem é da equipe>', '<por quê>');
```

O recibo que não saiu por causa do limite fica anotado na ocorrência:

```sql
select count(*) from public.ocorrencia where email_ultimo_erro = 'recibo_fora_do_limite' and criada_em > now() - interval '1 day';
```

Volta: `supabase/operacao/voltar-limite-diario-dos-emails.sql`.

### 5.9. Várias denúncias da mesma conta: o e-mail junto

Quando a mesma conta faz várias denúncias no dia, as primeiras chegam uma a uma e as seguintes vão num e-mail só, com o protocolo
curto, o tipo e o prazo de cada uma. Todas entram na fila da equipe na hora, com ou sem e-mail, e o prazo conta da denúncia.

Casos urgentes, de risco e com possível menor chegam na hora, sempre. Sem valor gravado, tudo sai uma a uma. O valor é gravado por
quem é da operação e não fica no repositório:

```sql
select privado.mudar_email_junto_da_equipe(<quantas na hora>, <de quantos em quantos minutos>, '<id de quem é da equipe>', '<por quê>');
```

O que ainda espera o e-mail junto:

```sql
select count(*), min(incluida_em) from privado.denuncia_no_junto where enviado_em is null;
```

Volta: `supabase/operacao/voltar-emails-a-equipe-juntos.sql`. **Se a `enviar-email` voltar à versão anterior, rode a volta:** a versão
antiga não manda o e-mail junto.

---

### 5.10. Aviso de apagamento sem confirmação

O conteúdo só se apaga depois de o aviso à equipe ter o envio confirmado. Quando a confirmação não vem, o Slack avisa (`aviso de apagamento sem confirmação`, com o prazo e o começo do protocolo) e o caso aparece no `pendentes`. Nada se apaga sozinho.

1. Veja por que o e-mail não saiu (função `enviar-email`, caixa da equipe) e conserte: o pedido se repete e a confirmação vem sozinha.
2. `./scripts/moderar.sh <banco> avisos-sem-confirmacao <operador>` mostra o protocolo inteiro, as datas e o que segura o caso hoje, sem o texto e sem o autor. Quem tem relação com o caso, ou o passou por conhecer alguém, não o vê.
3. A partir da data indicada na lista, se o envio não tiver como ser consertado, uma pessoa sem relação com o caso confere e confirma: `./scripts/moderar.sh <banco> confirmar-aviso <protocolo inteiro> <operador> <motivo…>`. O começo do protocolo, que o Slack mostra, não serve: pode ser o de mais de um caso.
4. Confirmar é atestar o aviso, e **não** autorizar o apagamento. Vale como o envio confirmado e fica registrado; ordem de autoridade, contestação e apuração continuam segurando o que seguram. Passados o prazo e os 7 dias, o que não estiver segurado se apaga, sem volta.

Sobre o aviso no Slack:

- Sai um e, enquanto durar, um lembrete por dia. Um caso novo entra no lembrete seguinte, que mostra os 15 que vencem primeiro.
- Se o Slack recebeu e a resposta se perdeu no caminho, não há como saber: o aviso pode chegar de novo cerca de uma hora depois.
- O que não sai (sem canal, sem destinatário, sem chave ou recusado) fica em `falha_execucao`, com a origem `aviso_sem_confirmacao`, uma vez por dia para cada causa. A causa é um código curto: `sem_canal`, `sem_destinatario`, `sem_endereco`, `sem_chave`, `bloqueado`, `sem_resposta`, o da recusa (`http_403`, `channel_not_found`…), `funcao_500` quando é a própria função que falha, ou `nao_saiu` quando não é conhecida.

---

## 6. Retenção de Dados e Prática de Apagar E-mails (LGPD)

O Frila opera sob o princípio da necessidade e minimização de dados (LGPD art. 6º, III; art. 18; RN15, RF25, D9, SU-RN11):

1. **Privacidade por Desenho (Privacy by Design):**
   - O banco de dados do Frila **não armazena o corpo dos e-mails de suporte, nem textos livres ou anexos**.
   - Na tabela `public.ocorrencia`, residem exclusivamente dados estruturados: categoria (`motivo`), identificador do turno (`turno_id`), autor (`autor_id`), origem (`app`), datas de SLA e resultado objetivo. O campo `relato` é mantido nulo.
2. **Prática Obrigatória de Expulgo na Caixa de E-mail (D9, SU-RN11):**
   - O texto livre e eventuais anexos (comprovantes, mensagens, fotos) permanecem estritamente na caixa `suporte@frilabr.com`.
   - **Ao concluir e fechar o chamado no banco:** O operador responsável deve **apagar o e-mail e o histórico da conversa da caixa postal**, esvaziando inclusive a pasta de Itens Excluídos / Lixeira. O histórico auditável da tratativa permanece preservado no banco através do registro da ocorrência com `resolvido_em` e `resultado`.
   - É expressamente vedado manter acervo de e-mails antigos arquivados na caixa de entrada sem justificativa legal ativa.
3. **Direito do Titular à Exclusão de Conta (RF25, LGPD art. 18, VI):**
   - Quando um usuário solicita exclusão de conta via app (`excluir_conta`), o banco executa a anonimização cadastral imediata e aplica a rotina de retenção de até 15 dias.
   - Como a caixa de e-mail é externa ao banco de dados, a Equipe Frila deve verificar periodicamente e purgar em definitivo da caixa `suporte@frilabr.com` qualquer mensagem ou histórico vinculado à conta excluída ou aos seus protocolos.
4. **Segurança Operacional:**
   - O acesso à caixa `suporte@frilabr.com` é restrito a operadores autorizados, com autenticação em dois fatores (2FA/MFA) habilitada obrigatoriamente.
   - É terminantemente proibido encaminhar mensagens de suporte contendo relatos ou dados de usuários para e-mails pessoais.

### 6.1. Guarda da apuração: quem opera

- **Declare as suas contas pessoais.** Quem opera a guarda informa aos sócios todas as contas que tem no Frila, além da conta de equipe, e as casas de que participa. O banco compara só o código do operador: caso ou ordem que alcance uma conta pessoal sua fica com outra pessoa da equipe, desde o início.
- **Quem não decide o caso:** quem denunciou, quem foi denunciado, quem é da casa envolvida ou da vaga denunciada, quem publicou a vaga, quem criou a chamada e quem disse, na área da equipe, que conhece uma das partes. Os comandos recusam essas contas. Quem passou o caso só por falta de tempo continua podendo.
- Quem tem relação com o caso ou com a ordem não lê a guarda, não diz de que vaga a denúncia trata, não marca nem encerra a ordem, e não vê o caso na lista.
- **Quem aplicou uma suspensão não marca nem encerra ordem sobre ela.** Marca outra pessoa da equipe, ou a ordem vai sobre a conta (`conta`), e aí ela segura TODOS os registros da pessoa, e não só a suspensão.
- **A conferência semanal é feita por duas pessoas, cada uma com a sua conta de equipe**, e sem falhar semana: o vigia avisa (`conferencia_da_guarda_atrasada`) quando há caso aberto e passam mais de 10 dias desde a última conferência (ou desde a chegada do caso aberto mais antigo, se ela for mais recente). Cada uma confere só o que pode ver.
- **Os alertas da guarda vão para quem não confere sozinho.** O alerta `caso_guarda_sem_conferencia` é, por natureza, o aviso de que existe um caso escondido de quem conferiu; se a única pessoa que confere também lê a caixa dos alertas, ela deduz que o caso é dela. Por isso a conferência é de duas pessoas e os alertas da guarda (`caso_guarda_sem_conferencia`, `conferencia_da_guarda_atrasada`, `guarda_pendente_antiga`) são lidos por alguém que não seja o único conferente.
- `pendentes_antigas` maior que zero: há texto esperando cópia há mais de 3 dias. Siga o alerta `guarda_pendente_antiga` em `docs/RUNBOOK-INCIDENTES.md`. Nada se apaga sozinho.

### 6.2. Ordem de autoridade: marcar e encerrar

Chegou ofício ou pedido de autoridade sobre uma denúncia: marque no mesmo dia, **sem data** (com data, a ordem deixa de valer sozinha).

```bash
./scripts/moderar.sh <banco> ordem-marcar denuncia <protocolo> <uuid-do-operador> sem-data "<número do ofício ou do processo>"
```

- **A ordem sobre a denúncia segura sozinha** a denúncia, a decisão, a contestação, as decisões desfeitas e o conteúdo denunciado (texto ou endereço da vaga, foto, texto do perfil denunciado, nome, recado ou motivo de cancelamento), com as cópias, enquanto ela valer.
- **Denúncia sobre texto de perfil:** leia o aviso do comando e chame o Jurídico e o Maestro no mesmo dia. Ao marcar a ordem, o texto denunciado é copiado para a guarda. Se o comando avisar que parte não foi guardada ou que não dá para confirmar, chame os dois agora.
- **Cópia à mão do texto do perfil**, na ordem sobre a denúncia ou sobre a conta: `./scripts/moderar.sh <banco> ordem-copiar-perfil <ordem> <operador> <hipótese>`. Pede o motivo na tela e `CONFIRMO`, e fica registrado quem copiou, quando e por quê. Quando usar está no manual interno.
- **Texto escondido por outra denúncia**, na ordem sobre a denúncia: `./scripts/moderar.sh <banco> ordem-copiar-escondido <ordem> <protocolo da outra> <operador> <hipótese>`. Roda num terminal: pede o motivo na tela, mostra o texto, e a leitura fica anotada; pede os números dos trechos conferidos e `CONFIRMO`. Não copie o texto para chamado nem mensagem, e não o escreva no motivo.
- **Texto retirado, na ordem sobre a conta:** `./scripts/moderar.sh <banco> ordem-ler-retiradas <ordem> <operador>`. Roda num terminal: pede o motivo na tela e mostra o texto das retiradas confirmadas que as peças da ordem pedem. Só lê, e a leitura fica anotada. Antes de usar, leia o manual interno.
- **Peças na ordem sobre a conta:** `ordem-marcar conta` exige as peças que o ofício pede, como `perfil` (apresentação, onde trabalhei, cursos e serviços) e `nome`. Faltou uma: marque outra ordem com o mesmo número de ofício, sem encerrar a primeira.
- **Ordem judicial:** `./scripts/moderar.sh <banco> ordem-judicial <ordem> <operador>`. Recado e motivo de cancelamento só são lidos em ordem judicial. O comando pede `CONFIRMO`: só se há ordem de juiz.
- **A hipótese da cópia:** em `ordem-copiar-perfil`, `perfil_de_hoje` ou `prova_do_denunciado` na ordem sobre a denúncia, e só `perfil_de_hoje` na ordem sobre a conta; em `ordem-copiar-escondido`, `texto_escondido` ou `prova_do_denunciado`. No motivo, não escreva o texto do perfil nem dado de quem denunciou.
- **Cada ordem vale para a versão denunciada** do nome e do texto do perfil.
- **Denúncia que não diz o conteúdo** segura só o registro dela (e a vaga ou a chamada que apontar): marque também a conta ou a casa, com as peças do ofício.
- **Não segura:** nome, e-mail e foto das partes que não sejam o conteúdo denunciado, os registros de acesso nem outras vagas. Se o ofício pedir algum deles, marque também a conta, a casa, a vaga ou a chamada, dizendo as peças (`vaga,chamada,ocorrencia,estabelecimento,nome,email,foto`). Registro de acesso tem guarda própria, que exige data final: enquanto o pedido estiver aberto, prorrogue a data.
- O comando mostra, em número, o que fica guardado só por aquela ordem. O que já estava apagado não volta, e o que está escondido continua escondido: guardar não é devolver ao ar.
- **Segunda pessoa:** `ordem-resumo <ordem> <uuid-do-operador>` mostra, sem mudar nada, a ordem, o que ela guarda, o que ficou por copiar e os avisos. Quem roda não pode ter relação com o caso.
- `ordens <uuid-do-operador>` lista as ordens em vigor. `ordem-encerrar <ordem> <uuid-do-operador>` mostra o que deixa de estar guardado e pede `CONFIRMO`: fale com o Jurídico antes, porque o que sair na limpeza seguinte não volta. **Encerrou por engano: marque de novo na hora**, sobre a mesma denúncia; a fila de arquivos pode apagar a foto antes da limpeza diária. Quem tem relação com o caso recebe, para a ordem, a resposta de ordem inexistente.
- **O registro da ordem** sai na rotina diária 5 anos depois do fim dela (o encerramento ou a data final, o que vier primeiro), e só quando nada mais o cita: peça guardada, registro de cópia ou registro de leitura. Ordem em vigor não vence.

---

## 7. Modelos Oficiais de Resposta por E-mail

Ao responder, use exclusivamente os modelos abaixo adaptando os campos entre colchetes. Mantenha tom formal, transparente e acolhedor.

### Modelo A: Suspensão de Conta (Notificação ao Usuário Suspenso)

O motivo é o mesmo registrado no app.

```
Assunto: [Frila] Notificação importante sobre sua conta

Olá, [Nome do Usuário].

A sua conta no Frila foi suspensa em [data] porque descumpriu esta regra [das Regras da Comunidade / da seção 8 dos Termos de Uso]: [regra]. [O que foi visto, em uma frase, sem citar denúncia nem outra pessoa.]

[Só se houve, para profissional: Os seus turnos futuros confirmados foram cancelados, sem contar como falta.]
[Só se houve, para contratante: As vagas futuras do estabelecimento foram canceladas.]

Se você não concorda, conteste em até 5 dias úteis, pela tela de conta suspensa no app ou respondendo a este e-mail. Se tiver comprovante, mande por e-mail: a tela do app só recebe texto. Uma pessoa da equipe responde em até 5 dias úteis.

Atenciosamente,
Equipe Frila
suporte@frilabr.com
```

### Modelo B: Contestação Acolhida (Reativação de Conta)
```
Assunto: [Frila] Decisão sobre sua contestação: conta reativada

Olá, [Nome].

Uma pessoa da equipe analisou a sua contestação, [PROTOCOLO], e deu razão a você. A sua conta foi reativada, e você já pode usar o app.

[Só se houve: Os turnos e as vagas cancelados na suspensão não voltam sozinhos.]

Equipe Frila
suporte@frilabr.com
```

### Modelo C: Vaga ou texto ocultos (Diretriz 1.2)

**Quando usar**
- Quando a equipe oculta pelos comandos `ocultar` ou `ocultar-texto`, com ou sem denúncia comum. Eles não avisam a casa.
- Nunca mande o C junto com o e-mail automático da mesma decisão.
- Nunca cite denúncia, mesmo quando houve.
- Não use em caso separado ou com aviso retido, em conteúdo com criança ou adolescente, imagem íntima ou violência contra a mulher. Esses seguem o caminho próprio.
- Se a regra for `termos`, troque "das Regras da Comunidade" por "da seção 8 dos Termos de Uso".
- Com turno próximo, responda à contestação antes do início dele.

**C1, vaga oculta**
```
Assunto: [Frila] Aviso sobre vaga publicada

Olá, [Nome].

A vaga de [função] do dia [data] saiu da lista do Frila porque descumpre esta regra das Regras da Comunidade: [regra]. [O que foi visto, em uma frase, sem citar denúncia nem pessoa.]

Ela não foi cancelada. Quem já estava confirmado continua confirmado, e as candidaturas já enviadas continuam pendentes. Enquanto estiver oculta, ela não recebe candidaturas novas e você não consegue escolher candidatos.

Se ainda faltam profissionais, publique outra vaga com o texto corrigido, só com as posições que faltam.

Se você não concorda, responda a este e-mail em até 5 dias úteis, contando por quê. Uma pessoa da equipe confere e responde em até 5 dias úteis. Se você tiver razão, a vaga deixa de ficar oculta.

Equipe Frila
suporte@frilabr.com
```

**C2, só o texto**
```
Assunto: [Frila] Aviso sobre vaga publicada

Olá, [Nome].

Tiramos da vaga de [função] do dia [data] os campos "Quem recebe o profissional no local", "Traje" e "Observações", porque o texto descumpre esta regra das Regras da Comunidade: [regra]. [O que foi visto, em uma frase, sem citar denúncia nem pessoa.]

A vaga continua no ar, sem esses campos. As candidaturas e os turnos confirmados continuam valendo, mas essas pessoas também deixam de ver os campos. Se já há alguém confirmado, combine com essa pessoa quem vai recebê-la e o traje.

Se você não concorda, responda a este e-mail em até 5 dias úteis, contando por quê. Uma pessoa da equipe confere e responde em até 5 dias úteis. Se você tiver razão, o texto volta.

Equipe Frila
suporte@frilabr.com
```

### Modelo D: Atendimento a Solicitação de Dados Pessoais (LGPD art. 18 / RF25)

Passo a passo do atendimento: [`canal-do-titular.md`](canal-do-titular.md).

Responda na mesma conversa do pedido (o assunto começa com "Re:" e repete o do pedido). **Como enviar a resposta:** só pelo Gmail na web da caixa do `suporte@` (o "Enviar como" usa o Resend) ou direto pelo SMTP do Resend. Nunca por script no SMTP do próprio Gmail: a mensagem sai pelos servidores do Google, sem a assinatura do frilabr.com, e chega com `dmarc=fail` (medido em 17/11/2026; com o DMARC em quarantine, vai para o spam).

```
Assunto: Re: [ASSUNTO DO PEDIDO] · protocolo [PROTOCOLO]

Olá, [primeiro nome].

Recebemos em [DATA DO PEDIDO] o seu pedido de [acesso / correção / exclusão / informação] dos seus dados pessoais no Frila (LGPD, art. 18). [UMA DAS RESPOSTAS ABAIXO]

— Acesso: segue em anexo o arquivo com os dados ligados à sua conta, no mesmo formato da opção "aba Conta → Exportar meus dados" do app. Ele traz dados ligados à sua conta, mas não tudo o que o Frila guarda. Para que usamos cada dado e por quanto tempo está na nossa Política de Privacidade, no site do Frila.
— Mais do que o arquivo traz, com decisões: As decisões da equipe que podemos informar são estas: [LISTA]. Esta resposta pode não trazer alguma decisão, como a que ainda está em conferência. Isso vale para todas as contas. Para proteger outras pessoas, não informamos, em nenhum caso, se houve denúncia nem quem denunciou. Se não concordar com uma decisão, você pode contestar por aqui. Você também pode reclamar à ANPD. Esta resposta também pode não trazer um conteúdo guardado por prazo curto para proteger direitos de outras pessoas. Os casos e os prazos estão na seção 6 da Política.
— Mais do que o arquivo traz, sem decisões: Não há decisão da equipe que possamos informar agora. Esta resposta pode não trazer alguma decisão, como a que ainda está em conferência. Isso vale para todas as contas. Para proteger outras pessoas, não informamos, em nenhum caso, se houve denúncia nem quem denunciou. Se não concordar com uma decisão, você pode contestar por aqui. Você também pode reclamar à ANPD. Esta resposta também pode não trazer um conteúdo guardado por prazo curto para proteger direitos de outras pessoas. Os casos e os prazos estão na seção 6 da Política.
— Correção: corrigimos [DADO] para [VALOR NOVO]. A mudança já aparece no app.
— Exclusão: encerramos a sua conta em [DATA]. O acesso acabou na hora; o seu nome e e-mail foram apagados, e o restante sai depois de 15 dias, na limpeza diária seguinte, menos o que fica guardado pelos prazos da seção 6 da Política. As avaliações e os turnos ficam sem o seu nome, para não prejudicar a outra parte. [Para quem tinha estabelecimento: Os dados do estabelecimento continuam guardados. Para pedir a exclusão deles, responda a este e-mail.]
— Informação: [RESPOSTA OBJETIVA].
— Pedido para apagar antes do prazo: O que está no app sai agora. O que a Política, na seção 6, manda guardar por prazo certo, para permitir contestação e proteger direitos, sai no fim desse prazo, sem uso para outra coisa.

Para proteger os seus dados, só respondemos ao e-mail cadastrado na conta. Se você não fez este pedido, responda a este e-mail.

Se tiver qualquer outra dúvida sobre os seus dados, é só responder. Você também pode peticionar à Autoridade Nacional de Proteção de Dados (ANPD).

Atenciosamente,
Equipe Frila
suporte@frilabr.com
```

### Modelo E: Resposta a Suporte de Turno (`suporte@frilabr.com`)
```
Assunto: Re: [Frila Suporte #[Protocolo Curto]]

Olá, [Nome do Usuário].

Recebemos seu pedido de suporte referente ao turno [Data/Função] sob o protocolo #[Protocolo Curto].

[Esclarecimento objetivo ou providência adotada pela Equipe Frila em relação à categoria reportada: endereço, atraso, conduta, segurança ou dúvidas gerais].

[Só se a equipe mudou mesmo o registro: Mudamos no registro do turno: [o que mudou].]

Se precisar de novos esclarecimentos, basta responder a este e-mail mantendo o protocolo no assunto.

Atenciosamente,
Equipe Frila
suporte@frilabr.com
```

### Modelos F: Resposta a quem denunciou

**Quem responder e o que falta**
```bash
# As encerradas sem resposta, com o prazo de análise, o de resposta e o e-mail de quem denunciou
./scripts/moderar.sh <banco> a-responder

# Depois de enviar o e-mail, grave qual modelo foi (o script não manda nada)
./scripts/moderar.sh <banco> respondida <protocolo> <uuid-do-operador> <F1|F2|F3|automatico_a_mao|sem_resposta_conta_excluida>
```
O banco guarda só a data, o modelo e quem registrou, sem cópia do e-mail, pelos mesmos 5 anos da denúncia. Quem denunciou vê as datas em "Exportar meus dados"; o nome de quem respondeu, nunca.

**Como usar**
- Responda **só a quem denunciou**, nunca às duas partes: escrever à outra parte revelaria a denúncia.
- Conte o que houve com o conteúdo e com a falta de quem denunciou. Advertência, suspensão ou falta de outra pessoa, não.
- Responda na mesma conversa, se houver. Sem conversa, o assunto é `[Frila] Protocolo PROTOCOLO`.
- Em risco, assédio ou ameaça, ponha antes da assinatura, nos três: "Se você estiver em perigo, ligue 190."
- **Caso separado:** registre a marca com `./scripts/moderar.sh <banco> marca <protocolo> <uuid> <nao-menor|indicio> <motivo>` ou `marca <protocolo> <uuid> sem-indicio <foto|dados|trabalho> <motivo>`. Na dúvida, `indicio`; texto com teor sexual sobre menor é sempre `indicio`; menção que não identifica ninguém é `nao-menor`. `sem-indicio` retira a foto ou o texto e não avisa ninguém até a decisão, registrada com `decidir-aviso <protocolo> <uuid> <nao-comunicar|comunicar> <motivo>`, em até 24 horas; imagem íntima não aceita essa saída. `nao-comunicar` quer dizer que o caso não segue o roteiro de comunicação de violência: se foi a outro canal (trabalho de menor, por exemplo), escreva no motivo qual e quando. Se a foto for da própria pessoa da conta, vale a regra dos 18 anos, e não esta. **Antes de `liberar` um caso separado, marque cada caso separado do conteúdo** (senão a resposta é `marque_antes`); separado de novo, marque de novo. O mesmo vale para o caso sem conteúdo escondido. `nao-menor` pede sempre `CONFIRMO`, porque pode desfazer a separação, e já solta; se responder que falta a regra (há retirada ligada ao caso), rode `liberar` com a regra. **Denúncia repetida** do mesmo conteúdo de um caso já comunicado, ou já retirado como `sem-indicio`: não marque indício de novo; rode `encerrar-repetido <protocolo repetido> <uuid> <protocolo do caso decidido> <motivo>`. O mesmo vale quando o `decidir-aviso nao-comunicar` responde `outro_caso_no_conteudo` por um caso já retirado junto e sem marca. Quando o encerramento solta o apagamento do original, o comando avisa antes e pede `CONFIRMO`. Repetido de **imagem íntima** sobre caso `sem-indicio` não se liga: é mais grave, marque `indicio`. Aviso que chega depois de o conteúdo ter saído por uma denúncia comum aceita `nao-menor` e `sem-indicio`: a retirada continua como estava. `sem-indicio` e `validado` valem para o caso separado seja qual for o motivo da denúncia. Se o comando não aceitar, chame o Jurídico. Com indício: comunique a autoridade e registre `comunicado <protocolo> <uuid> <AAAA-MM-DD> <canal>`; data errada se acerta com `corrigir-comunicado <protocolo> <uuid> <AAAA-MM-DD> <canal> <motivo>`. Quando ela validar, `validado <protocolo> <uuid> <AAAA-MM-DD>`: o comando mostra o protocolo inteiro, o tipo do conteúdo, a data e o canal da comunicação e o que vai apagar (a foto, com as cópias barradas idênticas, ou o texto original), e pede que você digite as 8 primeiras letras do protocolo, porque **não tem volta**. Confira se é o caso certo. Cópia só parecida não se apaga, e a idêntica com revisão aberta ou com menos de 72 horas sai depois. Quando `marca` ou `decidir-aviso` soltam o último caso, o comando avisa a partir de quando a rotina diária apaga o original. Sem a validação, nada do caso se apaga. Se o arquivo não sair em um dia, chega o alerta `caso_separado_arquivo_ficou_<protocolo>`: confira a fila de expurgo. **Pedido de autoridade sem ordem judicial** é lembrado aos 60 dias, e sem data, a cada 6 meses; havendo ordem judicial, registre com `select privado.operacao_marcar_ordem_judicial(<ordem>, <uuid>)`. Com mais de um caso do mesmo conteúdo, olhe todos: o conteúdo só é solto ou encerrado quando todos tiverem fim.
- **Contestação enquanto a análise não termina:** responda em até 24 horas: "Recebemos a sua contestação. O conteúdo continua fora do ar enquanto a análise não termina."
- **Aviso de quem não tem conta, sem dar para saber qual é o conteúdo** (só o nome e a região, por exemplo): não use "manteve" nem "não está no Frila". Peça o dado com `./scripts/moderar.sh <banco> pedir-dado <protocolo> <uuid-do-operador>`: o texto aprovado vai a quem avisou, e o caso continua aberto. Quando a resposta disser de quem é, rode `./scripts/moderar.sh <banco> dizer-o-perfil <protocolo> <uuid-do-operador> <usuario|casa> <id> <foto|texto|-> <motivo>` e só então decida. Vale também no caso separado, em que quem esconde é o `separar`. Disse o perfil errado e nada saiu do ar: rode de novo com o certo, ou com `nenhum - -` para limpar.
- **F3 não encerra o caso.** Mande dentro do prazo de análise e não adie medida de proteção. Sem retorno, use o F2 e troque "não encontrou descumprimento das regras do Frila" por "não encontrou informação suficiente para confirmar um descumprimento".
- **Falta suspensa:** decida se ela será anulada **antes** de encerrar, porque encerrar faz a falta voltar a contar.
- **Não use** se já saiu e-mail automático de decisão para a mesma denúncia, ou se ele ainda está na fila, nem em caso separado. O `a-responder` não lista esses.
- **O e-mail automático não saiu** (decisão, "não está no Frila" ou má-fé que o provedor não entregou): o `a-responder` marca e mostra o texto. Mande esse texto, sem F1 nem F2, e registre `automatico_a_mao`. A falha também acende o alerta `falha_execucao_edge_function`.
- **Conta suspensa:** responda com o mesmo texto. **Conta excluída:** decida o caso, mas não procure o e-mail em outro lugar. Só responda se a denúncia veio por e-mail e a conversa ainda está guardada, ou se a pessoa escrever. Sem isso, registre `sem_resposta_conta_excluida`.
- **Passou do prazo:** confirme que uma pessoa analisou o caso (se não, analise) e acrescente, depois de "Olá, [Nome].": "Esta resposta passou do prazo, e pedimos desculpa pelo atraso." Os 5 dias úteis para discordar contam desse e-mail. Comece por risco, assédio e discriminação, que o `a-responder` já mostra primeiro.

**F1, houve medida**
```
Olá, [Nome].

Uma pessoa da equipe analisou a sua denúncia, PROTOCOLO, e tomou uma medida.

[Só se a vaga foi oculta: A vaga que você apontou saiu da lista do Frila.]
[Só se foi o texto: O texto que você apontou saiu da vaga.]
[Só se a falta era de quem denunciou: A falta registrada para você nesse turno foi anulada.]

Motivo: [uma frase, sem nome de ninguém e sem citar outra denúncia].

Para proteger as pessoas envolvidas, não informamos se houve medida na conta de outra pessoa, nem qual.

Se você discorda ou quer acrescentar algo, responda a este e-mail em até 5 dias úteis. Uma pessoa da equipe confere e responde em até 5 dias úteis.

Equipe Frila
suporte@frilabr.com
```

**F2, sem descumprimento**
```
Olá, [Nome].

Uma pessoa da equipe analisou a sua denúncia, PROTOCOLO, e não encontrou descumprimento das regras do Frila. Por isso, ela foi encerrada sem medida.

Motivo: [uma frase, sem nome de ninguém e sem citar outra denúncia].

[Só se havia falta suspensa e ela não foi anulada: A falta registrada para você nesse turno, que não contava durante a análise, voltou a contar.]

Isso não quer dizer que você agiu de má-fé. Se algo acontecer, você pode denunciar de novo.

Se você discorda ou tem algo novo, responda a este e-mail em até 5 dias úteis. Uma pessoa da equipe confere e responde em até 5 dias úteis.

Equipe Frila
suporte@frilabr.com
```

**F3, faltou informação**
```
Olá, [Nome].

Uma pessoa da equipe leu a sua denúncia, PROTOCOLO, mas faltam informações para decidir.

Responda a este e-mail em até 5 dias úteis contando: [só o que falta: o que aconteceu, quando, em que vaga, turno ou parte do app]. Se tiver comprovante, pode mandar. Não mande imagem com nudez nem de criança ou adolescente.

Depois da sua resposta, uma pessoa da equipe analisa e responde em até 5 dias úteis. Se você não responder, decidimos com o que temos e avisamos você.

Não contamos à outra pessoa quem fez a denúncia.

Equipe Frila
suporte@frilabr.com
```
