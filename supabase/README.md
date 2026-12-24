# O banco do Frila, no local

Como subir, o que aparece dentro depois do `db reset`, e para que serve cada cenário.

> **Conferido em 24/12/2026:** só o que este arquivo diz sobre a entrada (a seção "Como entrar
> com uma conta de teste" e as duas menções nas contas de revisão), contra as Edge Functions,
> o contrato e o Auth da pilha local. A CI roda a cada PR os três comandos abaixo (o `start`
> com menos serviços) e o `ciclo-completo.sh`; os demais comandos do arquivo **não foram
> conferidos**. As outras seções (contas, casas, vagas, turnos e contagens) também não foram
> reconferidas.

```bash
supabase start      # sobe Postgres 17, PostgREST, Auth e a caixa de e-mail
supabase db reset   # aplica as migrações, o catálogo e os cenários
supabase test db    # a suíte pgTAP inteira
```

| | |
|---|---|
| Banco | `postgresql://postgres:postgres@127.0.0.1:54322/postgres` |
| API | http://127.0.0.1:54321 |
| Studio | http://127.0.0.1:54323 |
| Caixa de e-mail | http://127.0.0.1:54324 |

---

## Os dois arquivos de semente, e por que são dois

| Arquivo | Conteúdo | Vai para o remoto? |
|---|---|---|
| `seed.sql` | O catálogo de 32 funções, a lista de termos bloqueados e **as duas contas de revisão da App Store** | **Sim.** `scripts/aplicar-remoto.sh` o aplica |
| `cenarios.sql` | Contas, casas, vagas e turnos de teste | **Não.** Só `db reset`, no local e na CI |

O catálogo de funções é dado de produto: sem ele não há o que escolher na publicação, e
ele precisa existir em todo ambiente. Dado de teste não — um estabelecimento fantasma
no `frila-dev` é dívida que alguém descobre no pior momento.

### A exceção: as contas de revisão em produção

As duas contas de demonstração (cartão `7gpPBgTH`, do quadro antigo do Trello, já apagado)
são a **única** exceção à frase acima, e elas vão para o `frila-prod` de propósito. A App
Store exige que o revisor use o app inteiro (diretriz 2.1). A entrada do Frila é por e-mail
e senha e, em aparelho novo, pede um código que chega por e-mail; o revisor não tem a caixa
de entrada de ninguém. São duas porque RN25 dá um perfil por conta e a revisão precisa dos
dois lados.

O que o `seed.sql` semeia para elas: a conta contratante, a conta profissional, uma casa,
uma vaga aberta e um turno confirmado com o contato já liberado — sem isso o revisor veria
uma lista vazia, que é a diretriz 4.2.

Elas não encostam na população real. `usuario.demonstracao` separa as duas em
`vagas_abertas`, `detalhe_vaga`, `candidatar` e, desde 25/09, **na própria política de
leitura de `vaga`** — antes disso quem lesse `rest/v1/vaga` direto passava ao lado do
filtro, e isso foi medido, não deduzido.

**A janela do registro de presença não se aplica a elas**, e esta é a segunda exceção do
arquivo. O turno semeado começa dois dias depois de o seed rodar, e `privado.exigir_janela`
aceita registro de 60 minutos antes do início até o fim previsto: sete horas que abrem 47
horas depois do seed e depois fecham para sempre. Em produção o seed entra uma vez, e a
revisão não tem data marcada — medido em 25/09, `fazer_checkin` respondia
`422 fora_da_janela` para a conta de revisão, o que deixaria check-in, confirmação manual e
check-out inalcançáveis. A migração `20260925230000_janela_da_demonstracao` faz
`privado.exigir_janela` devolver cedo quando `privado.conta_de_demonstracao()`.

O que ela **não** afrouxa: `registrado_em` nulo continua `campo_obrigatorio`, registro no
futuro continua `registro_no_futuro`, e o check-in sem distância continua nascendo `manual` e
`pendente`, precisando do toque da casa para virar `verificado`. O revisor percorre o RF20,
e não um atalho. O par de controle está em `supabase/tests/230_janela_da_demonstracao.sql`:
toda asserção da conta de revisão tem a gêmea da conta real no mesmo relógio, e é ela que
morre se alguém trocar a condição por `true`.

As notas que vão no campo *App Review Information* do App Store Connect estão em
[`docs/notas-da-revisao.md`](../docs/notas-da-revisao.md), em português e inglês.

A entrada é a Edge Function `entrar-demonstracao`, que aceita só os endereços declarados
com um código fixo em segredo. Os segredos não moram no repositório:

```bash
cp supabase/functions/.env.exemplo supabase/functions/.env.local   # local
supabase functions serve --env-file supabase/functions/.env.local
./scripts/demonstracao.sh                                          # o portão

./scripts/demonstracao-remoto.sh dev --seco                        # o que faria
./scripts/demonstracao-remoto.sh dev                               # segredos, deploy e a medida
```

O `demonstracao-remoto.sh` faz os três passos do remoto na ordem e **mede o resultado**:
`secrets set`, `functions deploy`, e o `demonstracao.sh` apontado ao projeto. O terceiro é
o motivo de ele existir — segredo gravado e função no ar não provam que o revisor entra. Na
primeira vez que isto foi montado à mão, a função subiu e respondeu 404 em tudo, porque os
segredos foram para o processo da CLI e não para o worker.

Ele recusa antes de escrever: token que não responde 200 na Management API, código de
exemplo (`troque-este-codigo`, `codigo-de-ci-sem-valor`, que estão em arquivo versionado),
código com menos de 8 caracteres, e `prod` sem `EU_SEI_QUE_E_PRODUCAO=1` — porque o
`demonstracao.sh` **grava**: percorre o ciclo da presença no turno semeado e gasta o teto de
tentativas.

**Não precisa de `supabase login` interativo.** A CLI aceita `SUPABASE_ACCESS_TOKEN` do
ambiente, e o `.env` já tem a variável; o que ela precisa é de um token válido, de
https://supabase.com/dashboard/account/tokens. Em 25/09 o token do `.env` respondia **401**,
e é a primeira coisa que o script mede.

**`cenarios.sql` deixa as colunas de token do GoTrue em NULL**, e com NULL o
`POST /auth/v1/admin/generate_link` responde `500 Database error finding user` — o GoTrue
lê essas colunas em campos que não aceitam nulo. As contas de revisão no `seed.sql` vão
com string vazia por causa disso. As do `cenarios.sql` continuam com NULL, e por isso também
não abrem sessão pelo Auth (seção "Como entrar com uma conta de teste").

Os dois entram no `db reset` por `config.toml → db.seed.sql_paths`. Só o primeiro é
lido por `aplicar-remoto.sh`.

**Nada aqui grava `privado.ambiente`.** É a linha que torna `privado.agora()`
sobreponível, e com ela todo prazo do produto vira decoração: os 7 dias do contato
(RN10), as 24 h do modo seleção (RN24), o fim previsto que libera a avaliação (RN07).
Quem a escreve é o teste, dentro da transação, e o `rollback` a leva junto.
`tests/090_cenarios.sql` confere que ela continua fora.

---

## Como entrar com uma conta de teste

**No app** (iPhone, Android e web), a entrada é por e-mail e senha, pela Edge Function
`autenticar-senha`. Em aparelho que não está lembrado (novo, sem a opção de lembrar,
revogado ou vencido depois de 30 dias), ela responde `desafio_otp` e um código de 6 dígitos
sai por e-mail; o app o confirma em `confirmar-dispositivo-otp`. A mesma função confirma o
código de quem cria a conta e de quem recupera a senha, e `definir-senha` grava a senha. As
rotas estão em [`contrato/openapi.yaml`](../contrato/openapi.yaml).

**As contas deste cenário não abrem sessão pelo Auth.** Elas não têm senha (o
`cenarios.sql` não grava nenhuma), e o código pedido direto ao Auth também não sai. Medido
em 24/12/2026 na pilha local (GoTrue 2.197.0): `POST /auth/v1/otp` com `marta@frila.test`
responde `500 Database error finding user`, pelas colunas de token em NULL descritas acima.

**Para ter uma sessão por HTTP no local, use um e-mail novo.** O Auth local cria a conta
ao receber o pedido do código:

```bash
curl -s -X POST 'http://127.0.0.1:54321/auth/v1/otp' \
  -H "apikey: $(supabase status -o env | sed -n 's/^ANON_KEY="\(.*\)"$/\1/p')" \
  -H 'Content-Type: application/json' \
  -d '{"email":"conta-nova@frila.test"}'
```

O código de 6 dígitos chega em http://127.0.0.1:54324. Troque-o por sessão em
`POST /auth/v1/verify` com `{"email":…,"token":…,"type":"email"}`. Medido em 24/12/2026
com um e-mail novo: `200` no pedido e sessão no `verify`. A conta nasce só no Auth, sem
cadastro no produto. `scripts/ciclo-completo.sh` faz o caminho inteiro por HTTP, cadastro
incluído, com uma conta nova a cada execução, e roda na CI.

Esse atalho não é o caminho que o app faz. Ele vale enquanto
`privado.config_auth.exigir_dispositivo_verificado` estiver em `false`, que é como ela
nasce no `db reset` (migração `20261124235000_autenticacao_dispositivo_confiavel_30d`). Com
ela em `true`, o servidor recusa com `401 dispositivo_nao_verificado` a sessão tirada
direto do Auth. A entrada por senha no local, pelas Edge Functions, não tem roteiro neste
arquivo e não foi conferida aqui.

---

## As contas

Doze profissionais e quatro contratantes. Todos com credencial em `auth.users` e conta
em `public.usuario`: sem a primeira ninguém entra, sem a segunda o app manda para o
cadastro quem já se cadastrou.

### Profissionais

Os sete primeiros existem por causa da RN05, medida contra a **vaga de referência**
(`d…01`, garçom no Bar do Cerrado, próxima sexta 18:00–02:00). Cada um é barrado por
exatamente um critério — quem reprova em dois não documenta critério nenhum.

| E-mail | Nome | Onde mora | Na vaga de referência | Para que serve |
|---|---|---|---|---|
| `ana@frila.test` | Ana Ribeiro | Asa Norte | **elegível** | O controle positivo: passa nos seis critérios. Tem histórico (1 turno, 1 avaliação positiva) |
| `bruno@frila.test` | Bruno Sales | Asa Norte | barrado por **função** | Chapeiro e limpeza; nunca foi garçom |
| `carla@frila.test` | Carla Nunes | Asa Norte | barrado por **horário** | Tem a função. A grade é segunda de manhã e sábado cedo |
| `diego@frila.test` | Diego Matos | Águas Claras | barrado por **distância** | 17,4 km do bar. Medido, não estimado |
| `elisa@frila.test` | Elisa Prado | Asa Norte | barrado por **conta suspensa** | RN13: continua lendo o próprio histórico |
| `felipe@frila.test` | Felipe Rocha | Asa Norte | barrado por **bloqueio** | RF26: some da casa inteira, não só da Zélia |
| `gabi@frila.test` | Gabi Teles | Asa Norte | barrado por **turno sobreposto** | RN21: já confirmada na `d…06`, mesma janela |
| `heitor@frila.test` | Heitor Lima | Lago Sul | elegível | 8,6 km: o Lago Sul alcança a Asa Norte, Águas Claras não. Histórico com **avaliação negativa** |
| `iara@frila.test` | Iara Souza | Águas Claras | **elegível** | RF18: 16,9 km e passa assim mesmo, por ser da equipe de confiança do bar. É a única diferença entre ela e o Diego |
| `joao@frila.test` | João Vitor Sá | Asa Norte | barrado por função | Limpeza e carregador. Cumpriu turno com check-in geolocalizado |
| `karen@frila.test` | Karen Dias | Asa Norte | elegível | **Sem histórico**: `taxa_comparecimento` nula, e não 0.000 (RF16). Grade única de 12:00 a 02:00 |
| `leo@frila.test` | Léo Franco | Asa Norte | elegível | **Faltou** ao único turno que tinha: taxa 0.000. Faltar não torna ninguém inelegível |

### Contratantes

| E-mail | Nome | Casa | Papel |
|---|---|---|---|
| `zelia@frila.test` | Zélia Martins | Bar do Cerrado | administradora |
| `paulo@frila.test` | Paulo Freitas | Bar do Cerrado | **operador** — é com ele que se testa o papel sem poder de administração |
| `ricardo@frila.test` | Ricardo Aguiar | Buffet Águas Claras | administrador |
| `marta@frila.test` | Marta Bezerra | Empório Lago Sul | administradora |

---

## As casas

Três regiões escolhidas pela distância entre elas: Asa Norte e Lago Sul se alcançam
dentro dos 15 km da RN05, Águas Claras não alcança nenhuma das duas.

| Casa | Tipo | Documento | Região |
|---|---|---|---|
| Bar do Cerrado | `food_service` | CNPJ | Asa Norte |
| Buffet Águas Claras | `evento` | CNPJ | Águas Claras |
| Empório Lago Sul | `varejo` | **CPF** | Lago Sul |

O CPF é deliberado: serviço doméstico e MEI também contratam pelo Frila, e um cenário
só com CNPJ deixaria esse caminho sem cobertura.

---

## As vagas

Os horários pendem da **próxima sexta-feira às 18:00** em São Paulo, sempre entre 7 e
13 dias no futuro. É por dia da semana, e não por `now() + N dias`, porque a grade de
disponibilidade é semanal: com data relativa, o dia da semana da vaga mudaria conforme
o dia do `db reset` e metade dos cenários de elegibilidade viraria outra coisa às
segundas-feiras.

| Id | Estado | Casa | Função | Quando | Para que serve |
|---|---|---|---|---|---|
| `d…01` | publicada | Bar | garçom | sexta 18:00–02:00 | **A vaga de referência da RN05.** Duas posições abertas, três candidaturas pendentes |
| `d…02` | preenchida | Bar | bartender | sábado 18:00–02:00 | Posição confirmada com turno ainda não começado |
| `d…03` | encerrada | Buffet | limpeza pós-evento | sábado passado 06:00–14:00 | Os quatro desfechos do check-in, mais a falta. Cinco posições |
| `d…04` | cancelada | Empório | repositor de gôndola | domingo 10:00–16:00 | A casa cancelou antes de confirmar ninguém. Tem ocorrência com o motivo |
| `d…05` | publicada | Empório | vendedor extra | sexta seguinte 14:00–20:00 | **Modo seleção** (RN24): publicada com mais de 24 h de antecedência |
| `d…06` | preenchida | Buffet | garçom | sexta 18:00–02:00 | Cruza com a `d…01`. É o que torna a Gabi inelegível |
| `d…07` | encerrada | Bar | garçom | sexta passada 18:00–02:00 | O histórico da Ana e do bar: turno cumprido e avaliado dos dois lados |
| `d…08` | preenchida | Buffet | garçom | **em andamento**: 1 h antes do reset até 7 h depois | O check-in manual esperando a casa. Única vaga fora da âncora da sexta |

A `d…08` pende do instante do reset, e não da sexta, porque o check-in manual
`pendente` só existe durante o turno: no fim, sem confirmação, o fechamento agendado no
pg_cron (`fechar_turnos_e_vagas`, a cada cinco minutos) o vira `nao_verificado`. Sete
horas depois do `db reset` o turno termina e o cenário muda de verdade no banco — quem
quiser mostrar a tela do pendente roda outro `db reset`. O `090_cenarios` não depende
disso: ele aceita o pendente enquanto o turno dura e o `nao_verificado` depois do fim, e
recusa qualquer outro desfecho.

As duas vagas do passado descontam **21** dias da âncora — a âncora está entre 7 e 13
dias no futuro, e só 21 garante o passado em qualquer dia e hora do reset. O trigger de
RN07 recusaria as avaliações com `avaliacao_indisponivel / antes_do_fim`, que foi como
isso apareceu na primeira vez.

### Quanto tempo o cenário vale

Todo tempo de `cenarios.sql` sai de um instante só, `frila.cenarios_agora`, que por
padrão é o `now()` do `db reset`. A suíte roda depois, e o pg_cron trabalha nesse
meio-tempo; por isso ela é medida com o relógio andado:

```bash
./scripts/relogio-deslocado.sh                    # reset há 8 h, há 3 dias e num sábado 23:30
./scripts/relogio-deslocado.sh '6 days 20 hours'  # qualquer intervalo, ou um instante
```

O script refaz o cenário como se o reset tivesse rodado no passado, roda cada job do
pg_cron uma vez, roda `supabase test db` e, no fim, devolve o banco a um reset comum.
Medido em 29/09: verde com 8 h, 3 dias, sábado e 6 dias e 20 h.

**O prazo é de 7 dias.** A âncora cai entre 7 e 13 dias depois do reset; passado isso a
vaga de referência vira passado, o agendador a encerra, e `090`, `260` e `360` ficam
vermelhos (medido com 14 dias). Não é bomba escondida, é validade: rode `db reset`.

O que o script **não** alcança: o `now()` dos próprios testes, que é sempre o de agora,
e as vagas de demonstração do `seed.sql`, que pendem de `privado.agora()`. Teste que
cria os próprios dados não escreve data de calendário que possa passar: ou conta a data
a partir de `now()`, ou congela o relógio do produto (`frila.agora`, dentro da
transação) antes de chamar a regra.

---

## Os turnos: os três desfechos de RN22

| Turno | Check-in | Verificação | Para que serve |
|---|---|---|---|
| Ana na `d…07` | geolocalizado, 45 m | `verificado` | O caminho feliz. Guarda a **distância**, nunca a coordenada |
| João na `d…03` | geolocalizado, 80 m | `verificado` | Check-out a 120 m: sai do local e encerra assim mesmo |
| Heitor na `d…03` | manual, confirmado pelo contratante | `verificado` | Sem GPS, com prova |
| Carla na `d…03` | manual, sem confirmação | `nao_verificado` | O contratante não respondeu até o fim. Não vira presença por decurso de prazo: vira `nao_verificado` (decisão do cartão `8zLfn0mt`, critério 1; quadro antigo do Trello, já apagado) |
| Heitor na `d…08` | manual, sem confirmação | `pendente` | O turno está acontecendo e a casa ainda pode confirmar |
| Bruno na `d…03` | nenhum | `nao_verificado` | **O turno que aconteceu e não tem prova.** É o que costuma faltar num cenário montado às pressas |
| Léo na `d…03` | — | — | Posição cancelada com `falta = true`. Sem turno |
| Ana na `d…02` e Gabi na `d…06` | — | `pendente` | Confirmados, ainda não começaram |

Avaliação só existe sobre turno verificado e depois do fim previsto — é o trigger
`avaliacao_rn07` que cobra, e o arquivo de cenários não tenta contorná-lo. São seis, e
**uma é negativa**: um cenário em que todo mundo responde "sim" não exercita a tela que
mostra o denominador, que é onde a RN08 vive.

---

## O que é medido e o que está escrito à mão

As contagens de comparecimento — `taxa_comparecimento`, `turnos_realizados` — estão
**escritas à mão** no arquivo, coerentes com os turnos. Quem as recalcula no produto é
`privado.recalcular_comparecimento`, chamada pelo check-in e pelo cancelamento; o
cenário escreve direto na tabela e não passa por ela. A aritmética usada é
`cumpridas / (cumpridas + faltas)`.

**Mexer num turno aqui obriga a mexer no número correspondente.**
`tests/090_cenarios.sql` cobre a forma do cenário, não essa aritmética.

`aval_positivas` e `aval_total` **não** são escritas à mão: o gatilho
`avaliacao_soma_na_reputacao` soma cada avaliação inserida. Escrevê-las aqui contaria
cada avaliação duas vezes, e `tests/180_avaliar_e_perfil_publico.sql` confere a
coerência dos contadores com as avaliações do banco inteiro.

## Uma lacuna do modelo, encontrada ao montar isto

A suspensão da Elisa **não tem ocorrência**, e não é esquecimento:
`ocorrencia.autor_id` é `not null` e referencia `usuario`, e não existe conta de
plataforma para assinar uma suspensão decidida pela Equipe Frila. Ou o modelo ganha
essa conta, ou `autor_id` passa a aceitar nulo para os tipos decididos pela plataforma.
Estava comentado no cartão `Cc2XYCi0`, do quadro antigo do Trello, já apagado.

---

## Se você mexer aqui

`tests/090_cenarios.sql` mede este arquivo e falha alto quando ele deixa de bater.
Rode `supabase db reset && supabase test db` antes de abrir o PR.

Os outros arquivos de teste criam os próprios dados e os desfazem no fim, mas
compartilham o banco com o cenário: consulta sem filtro em `public.turno` ou
`public.vaga` não significa mais "o que este teste criou". Três asserções já precisaram
de escopo por causa disso.
