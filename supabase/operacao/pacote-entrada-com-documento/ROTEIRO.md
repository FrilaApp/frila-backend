# Pacote da entrada com CPF ou CNPJ

**Aplicar, publicar a função, criar a chave e ligar nos apps são quatro atos separados, cada um com o seu ok. Criar a chave e
ligar pedem um ok próprio de um sócio (ADR-004).** Aqui, "base de destino" é o banco em que o pacote vai ser aplicado.

O desenho, os limites medidos e a regra da chave estão no `frila-docs`, `arquitetura/ADR-004-login-por-documento.md`.

## O que tem
| O quê | O que faz |
|---|---|
| 8 migrações, em `aplicar.sql`: `20261127041000`, `20261127051000`, `20261216120000`, `20261216153000`, `20261216170000`, `20261224280000`, `20261225140000`, `20261225150000` | A base da entrada por documento, desligada, com o limite de tentativas ao informar, os alertas dele no vigia e a retirada pelo suporte. CNPJ com letras passa a ser aceito no cadastro da casa. |
| função `autenticar-senha` | Aceita CPF ou CNPJ no lugar do e-mail. Sem a chave no cofre, responde 503 a documento, e o e-mail segue igual. |

**Não tem o apagamento da casa com CPF que fica sem ninguém** (`20261223050000` e `20261223060000`): é outro trabalho, com
condições próprias e sem volta. Este pacote não depende dele; ele depende deste, porque troca uma função daqui. Na base de destino, ele
tem de levar junto a `20261224249000`: a `20261223050000` recria a exclusão da conta e apagaria o que a `20261224246000` pôs lá.

As duas primeiras (tempo de reenvio do código) entram porque a `20261216153000` depende delas. Se ficassem
para depois, a `20261127051000` desfaria a configuração nova do app. O tempo de reenvio continua em 60 segundos.

**De onde vem.** Do pacote das 18 migrações (`frila-backend` #773, rascunho): vêm de lá o método (`gerar`,
`conferir`, `ensaio`) e quase toda a volta. Aqui mudou: só as migrações deste assunto; a guarda olha a definição inteira e o dono de
cada função, as duas restrições recriadas e o que o pacote cria, e não o total do histórico, porque outros pacotes entram antes; e há `desligar.sql` e `religar.sql`. **Se o #773 for aplicado
antes,** o `conferir.sql` mostra o que já entrou, e este pacote recusa: meça de novo com a `main` em dia.

## O que liga e o que desliga
**No servidor, o interruptor é a chave `documento_pepper` no cofre.** A função não consulta
`privado.recurso` antes de aceitar um documento: a linha `documento_profissional_obrigatorio` só decide se o cadastro
exige CPF e o que o iPhone mostra. Consequências:
- com a chave no cofre, a entrada por documento responde a quem chamar a função, mesmo com os apps desligados;
- desligar para todos é `desligar.sql`: troca o nome da chave, sem apagar, e volta com `religar.sql`;
- por plataforma, cada app tem a sua chave: iPhone, a linha acima, por versão mínima (e ela também torna o CPF
  obrigatório, e por isso precisa ser separada antes de ligar); Android, `FRILA_LOGIN_DOCUMENTO` na montagem; web, `LOGIN_DOCUMENTO`.

## Condições
**Para o banco e a função, desligados:** ok de um sócio e cópia de segurança do dia.

**Para criar a chave e ligar,** as condições estão no `frila-docs`, `juridico/entrada-com-cpf-cnpj.md`:

| Nº | Condição | Situação neste pacote |
|---|---|---|
| 1 | CPF opcional nos apps, com "Agora não" | Fora do servidor. `documento_profissional_obrigatorio` fica **desligado**; nenhum passo daqui o liga. |
| 2 | Política, Termos e página "Excluir conta" no mesmo dia | Texto pronto no `frila-docs`. |
| 3 | O número digitado não fica em registro | Provado em banco local (#822, `scripts/prova-documento-fora-dos-registros.ts`). Na base de destino, conferir as linhas `registro do banco` do `conferir.sql`: `log_statement` em `none` ou `ddl`; as durações `log_min_duration_*` em `-1`; `log_parameter_max_length_on_error` em `0`; `auto_explain.log_min_duration` em `-1` ou `10000` ou mais; `pgaudit.log` em `none`; e `prazo por comando` de `authenticated` e `authenticator` em `8s`, menor que o do registro de comando lento. **Diferente: não crie a chave.** |
| 4 e 5 | O suporte retira o documento, também o contestado | Neste pacote (`20261224280000`). |
| 6 | Limite de tentativas ao informar o documento | Neste pacote: a `20261216170000`, com as `20261225140000` e `20261225150000`. |
| 7 | Teste do legítimo interesse, registro das operações e formulários das lojas | No `frila-docs`. |

**A função é a da `develop`,** com o prazo de 8 segundos por comando ao banco (#822).

Faltam também as condições técnicas do ADR-004, seção "Antes de ligar", e esta, achada na revisão: com a chave no cofre, duas
pessoas gravadas **direto no banco** na equipe da mesma casa, ao mesmo tempo, fazem uma das gravações falhar (`23505`, no
gatilho da `20261216153000`). O convite do app passa pela trava da casa. Consertar o gatilho antes de ligar.

## Passos
Na raiz de uma cópia do repositório, com `FRILA_DB_URL` e `SUPABASE_ACCESS_TOKEN` só na memória da sessão.
`source scripts/pg-sem-senha.sh`; "rodar" é `psql_url "$FRILA_DB_URL" -X -v ON_ERROR_STOP=1 -f <arquivo>`. Com isso a senha não vai à
linha de comando; o endereço vai.
`P=supabase/operacao/pacote-entrada-com-documento`.

1. **Medir e ensaiar.** `git fetch`; conferir em `JA_NO_DESTINO` (`scripts/gerar-pacote-entrada-documento.py`) as
   migrações que a base de destino tem e a `main` não; rodar o ensaio numa pilha descartável (o uso está no topo do script). Se os resumos mudaram, rodar com `PACOTE_MEDIR=1`,
   revisar a diferença e commitar.
2. **Cópia de segurança do dia,** com sucesso.
3. **Antes:** rodar `conferir.sql` e guardar a saída. Esperado: `0 de 8`; nenhum objeto `DIFERENTE`, todos `antes`;
   as três linhas de chaves e de verificação de identidade em `0`.
   **Qualquer divergência do esperado, em qualquer linha, inclusive chave já no cofre: pare** e apure antes de seguir. Com objeto
   `DIFERENTE`, meça de novo com a `main` em dia e repita o ensaio.
4. **Banco:** rodar `aplicar.sql`. Tem de sair sem erro; se recusar, nada foi gravado. Ele recusa também se a coluna ou o
   recurso que cria já existirem, se houver chave da entrada ou de envio de documento no cofre, ou pedido de verificação. Rodar `conferir.sql`: `8 de 8` e todos `depois`.
   **Logo depois, guarde o retrato:** o `aplicar.sql` o imprime no fim da própria transação (linha `RETRATO`), e o `conferir.sql`
   na linha `retrato`; os dois têm de ser iguais. Sem ele a volta não roda. **Nunca troque o retrato original por um tirado
   depois:** um retrato novo aceitaria o que entrou no banco nesse meio tempo.
5. **Função.** Baixar a que está publicada (`supabase functions download autenticar-senha --project-ref <ref> --use-api
   --workdir <pasta de volta>`), anotar versão e `verify_jwt` (é `false`) e ler a diferença para a deste ramo. Pode vir
   junto o prazo de 10 segundos por chamada ao serviço de contas. Publicar só ela, com o nome escrito:
   `supabase functions deploy autenticar-senha --project-ref <ref> --use-api`. Sem o nome, a ferramenta publica todas.
6. **Prova sem a chave,** com conta criada para isso: senha errada, aparelho novo com código, aparelho lembrado e sair,
   no iPhone e na web. **Não invente número de CPF ou CNPJ para provar:** o que não é documento a função recusa com 422, e o
   503 da entrada sem a chave é provado no ensaio.
7. **PR espelho** das migrações aplicadas para a `main`, com os testes que mudam junto.

### Ligar (outro ato; não faz parte deste pacote)
Criar a chave e ligar pedem procedimento próprio, revisado e ensaiado antes, que ainda não existe. **Sem ele, não ligar.**

## Volta
**Se outra coisa entrou no banco depois do pacote, desfaça-a antes ou use `desligar.sql`,** que é na hora e não perde nada.

| Situação | O que fazer |
|---|---|
| A entrada por documento deu problema | `desligar.sql`. É na hora, e o e-mail não muda. |
| A função deu problema no e-mail | Publicar de novo a pasta guardada no passo 5. A função antiga funciona com o pacote aplicado. |
| Desfazer o banco | **Confira antes para que banco `FRILA_DB_URL` aponta.** Com a entrada ligada, `desligar.sql` antes. Depois `psql_url "$FRILA_DB_URL" -X -v ON_ERROR_STOP=1 -v retrato='<o guardado>' -f $P/voltar.sql`. Antes da primeira mudança ele compara o banco com o retrato e recusa, sem mudar nada, dizendo em que grupo está a diferença. Recusa também, com o nome, se um objeto de fora do pacote depender do que vai sair. Também recusa com a entrada ligada, com o apagamento da casa com CPF já aplicado ou havendo dado que a volta perderia. Não há opção de forçar. A função nova pode ficar: sem a base, responde 503 a documento. |

**O retrato** é um resumo, por grupo, do catálogo inteiro de `public` e `privado` (tabelas, colunas e padrões, restrições,
índices, gatilhos, funções, políticas, tipos, donos, permissões e comentários) e das linhas de configuração que o pacote cria ou
toca. Não traz dado de pessoa. Limites aceitos:
1. Função não se trava: sobra uma janela mínima entre a comparação e a mudança. Não rode a volta junto com outra publicação.
2. Uma atualização da plataforma que mexa em `public` faz a volta recusar. É o lado seguro: use `desligar.sql`.
3. O alvo de estatística de coluna (`SET STATISTICS`) não é conferido: não guarda dado e se refaz.
4. O retrato não distingue dois bancos idênticos. Por isso o passo confere o destino antes.

As voltas recusam, sem escrever nada, quando perderiam dado.

## O que não tem volta
1. **A chave.** Perdida ou trocada, os documentos informados pelas contas não são mais reconhecidos, e não há como
   recalcular: cada pessoa teria de informar de novo. O das casas é refeito pela reindexação.
2. **O código calculado de cada documento.** Assim que a chave existe, o servidor passa a guardar um por pessoa da equipe
   de cada casa. Tirar a tabela é possível, mas ele fica nas cópias de segurança até elas vencerem.
3. **Documento informado por alguém na própria conta.** A volta recusa enquanto houver um. Apagar é decisão à
   parte.
4. **CNPJ com letras já cadastrado.** A regra antiga não o aceita, e a volta recusa.

## Ensaio
Numa pilha local **descartável** e só sua (outro `project_id`, outras portas), com `supabase/` copiado deste ramo e o arquivo-marca
`.pilha-descartavel`. O ensaio zera o banco dela e apaga `real/` e `supabase/tests`; sem a marca, ou num repositório git, recusa:
```bash
./scripts/ensaio-pacote-entrada-documento.sh <pasta da pilha>
```
Ele monta a base de destino com a `main` e o `JA_NO_DESTINO`, mede os resumos, prova as recusas do aplicar, aplica,
confere que o retrato não muda entre leituras, volta com o catálogo, o dono, o comentário e as permissões iguais aos de antes,
faz a volta recusar uma mudança de cada tipo feita depois de aplicar, reaplica, roda os
testes do documento só com o que a base de destino tem, liga, desliga e religa, aplica por cima o que falta da `develop` e roda
os testes do banco.

A entrada por documento é exercitada no ensaio com um texto obviamente falso e a validação **simulada**, dentro de uma transação
desfeita. O pacote não leva essa troca, e o `--conferir` reprova um arquivo que a leve.

**Entrar com e-mail e senha** (`scripts/prova-entrada-email-senha.ts`, por HTTP): senha errada, aparelho novo com código,
aparelho lembrado, cadastro sem documento, leitura da conta e a recusa do que não é documento.

## Sem prova
A base de destino não foi lida para este pacote. A função publicada não foi comparada com a deste ramo. O ensaio não prova a
entrada com documento: a validação é **simulada** nele. O custo medido para o ADR-004 não se refaz aqui.

Por HTTP, fora deste ensaio, a entrada com CPF e CNPJ foi provada de ponta a ponta com o número reservado de teste
(`20261225160000`): cadastro de profissional, de contratante e de casa; entrada certa e errada; aparelho novo e lembrado; 429 por
número, por endereço e ao informar o documento; o limite por conta na entrada responde 401; o piso de 1.000 ms se cumpriu em
todas as classes; retirado o número da lista, 422.

**Continuam sem prova** os apps, a web e os tetos de 100 por hora por número e de 200 por hora por rede.
