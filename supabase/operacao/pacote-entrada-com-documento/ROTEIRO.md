# Pacote da entrada com CPF ou CNPJ para o real

**Não aplicado. Nada aqui foi rodado fora de um banco local.** Aplicar, publicar a função, criar a chave e ligar nos
apps são quatro atos separados, cada um com o seu ok. Criar a chave e ligar pedem um ok próprio do Cauê (ADR-004).

O desenho, os limites medidos e a regra da chave estão no `frila-docs`, `arquitetura/ADR-004-login-por-documento.md`.

## O que tem
| O quê | O que faz |
|---|---|
| 6 migrações, em `aplicar.sql`: `20261127041000`, `20261127051000`, `20261216120000`, `20261216153000`, `20261216170000`, `20261224280000` | A base da entrada por documento, desligada, com o limite de tentativas ao informar e a retirada pelo suporte. CNPJ com letras passa a ser aceito no cadastro da casa. |
| função `autenticar-senha` | Aceita CPF ou CNPJ no lugar do e-mail. Sem a chave no cofre, responde 503 a documento, e o e-mail segue igual. |

**Não tem o apagamento da casa com CPF que fica sem ninguém** (`20261223050000` e `20261223060000`): é outro trabalho, com
condições próprias e sem volta. Este pacote não depende dele; ele depende deste, porque troca uma função daqui. No real, ele
tem de levar junto a `20261224249000`: a `20261223050000` recria a exclusão da conta e apagaria o que a `20261224246000` pôs lá.

As duas primeiras (tempo de reenvio do código) entram porque a `20261216153000` depende delas. Se ficassem
para depois, a `20261127051000` desfaria a configuração nova do app. O tempo de reenvio continua em 60 segundos.

**De onde vem.** Do pacote das 18 migrações do João Paulo (`frila-backend` #773, rascunho): são dele o método (`gerar`,
`conferir`, `ensaio`) e quase toda a volta. Aqui mudou: só as migrações deste assunto; a guarda olha o corpo de cada função e
não o total do histórico, porque outros pacotes entram antes; e há `desligar.sql` e `religar.sql`. **Se o #773 for aplicado
antes,** o `conferir.sql` mostra o que já entrou, e este pacote recusa: gere de novo com a `main` em dia.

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

**Para criar a chave e ligar** (resposta do Jurídico de 24/12/2026: OK com condição; a lista completa está no `frila-docs`,
`juridico/entrada-com-cpf-cnpj.md`):

| Nº | Condição | Situação neste pacote |
|---|---|---|
| 1 | CPF opcional nos apps, com "Agora não" | Fora do servidor. `documento_profissional_obrigatorio` fica **desligado**; nenhum passo daqui o liga. |
| 2 | Política, Termos e página "Excluir conta" no mesmo dia | Texto pronto no `frila-docs`. |
| 3 | O número digitado não fica em registro | Provado em banco local (#822, `scripts/prova-documento-fora-dos-registros.ts`). No real, conferir as linhas `registro do banco` do `conferir.sql`: `log_statement` em `none` ou `ddl`; as durações `log_min_duration_*` em `-1`; `log_parameter_max_length_on_error` em `0`; `auto_explain.log_min_duration` em `-1` ou `10000` ou mais; `pgaudit.log` em `none`; e `prazo por comando` de `authenticated` e `authenticator` em `8s`, menor que o do registro de comando lento. **Diferente: não crie a chave.** |
| 4 e 5 | O suporte retira o documento, também o contestado | Neste pacote (`20261224280000`). |
| 6 | Limite de tentativas ao informar o documento | Neste pacote, a mesma migração. |
| 7 | Teste do legítimo interesse, registro das operações e formulários das lojas | No `frila-docs`. |

**A função é a da `develop`,** com o prazo de 8 segundos por comando ao banco (#822).

Faltam também as condições técnicas do ADR-004, seção "Antes de ligar", e esta, achada na revisão: com a chave no cofre, duas
pessoas gravadas **direto no banco** na equipe da mesma casa, ao mesmo tempo, fazem uma das gravações falhar (`23505`, no
gatilho da `20261216153000`). O convite do app passa pela trava da casa. Consertar o gatilho antes de ligar.

## Passos
Na raiz de uma cópia do repositório, com `FRILA_DB_URL` e `SUPABASE_ACCESS_TOKEN` só na memória da sessão.
`source scripts/pg-sem-senha.sh`; "rodar" é `psql_url "$FRILA_DB_URL" -X -v ON_ERROR_STOP=1 -f <arquivo>`.
`P=supabase/operacao/pacote-entrada-com-documento`.

1. **Refazer e ensaiar.** `git fetch`; conferir em `JA_NO_REAL` (`scripts/gerar-pacote-entrada-documento.py`) as
   migrações que o real tem e a `main` não; `./scripts/gerar-pacote-entrada-documento.py --conferir`; repetir o ensaio.
2. **Cópia de segurança do dia,** com sucesso: `gh run list --workflow backup-prod.yml --limit 1`.
3. **Antes:** rodar `conferir.sql` e guardar a saída. Esperado: `0 de 6`; `22 antes, 0 depois, 0 DIFERENTES`;
   as três linhas de chaves e de verificação de identidade em `0`.
   **Qualquer `DIFERENTE`: pare,** gere de novo com a `main` em dia e repita o ensaio.
4. **Banco:** rodar `aplicar.sql`. Tem de sair sem erro; se recusar, nada foi gravado. Rodar `conferir.sql`:
   `6 de 6` e `0 antes, 22 depois, 0 DIFERENTES`.
5. **Função.** Baixar a que está no ar (`supabase functions download autenticar-senha --project-ref <ref> --use-api
   --workdir <pasta de volta>`), anotar versão e `verify_jwt` (é `false`) e ler a diferença para a deste ramo. Pode vir
   junto o prazo de 10 segundos por chamada ao serviço de contas. Publicar só ela, com o nome escrito:
   `supabase functions deploy autenticar-senha --project-ref <ref> --use-api`. Sem o nome, a ferramenta publica todas.
6. **Prova sem a chave,** com conta criada para isso: senha errada, aparelho novo com código, aparelho lembrado e sair,
   no iPhone e na web. Com um CPF inventado, a função responde 503.
7. **PR espelho** das migrações aplicadas para a `main`, com os testes que mudam junto.

### Ligar (outro ato; não faz parte deste pacote)
1. Criar a chave `documento_pepper` no cofre do real, uma vez, gerada sem aparecer na tela, com cópia no cofre de senhas da
   equipe **antes** de gravar. O passo a passo é o do #773, seção "`documento_pepper`". Nunca criar `storage_url` nem
   `storage_jwt_secret`: são da verificação de identidade, que continua sem uso.
2. `select privado.reindexar_documentos_estabelecimento();` tem de responder `t`.
3. `conferir.sql`: chave `1`; chaves de envio `0`; pedidos de verificação `0`.
4. Prova com contas criadas para isso; depois, os apps, um de cada vez.

## Volta
| Situação | O que fazer |
|---|---|
| A entrada por documento deu problema | `desligar.sql`. É na hora, e o e-mail não muda. |
| A função deu problema no e-mail | Publicar de novo a pasta guardada no passo 5. A função antiga funciona com o pacote aplicado. |
| Desfazer o banco | `voltar.sql`. Recusa se o apagamento da casa com CPF já tiver entrado, ou se outra migração tiver mudado alguma das funções. A função nova pode ficar: sem a base, responde 503 a documento. |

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
Numa pilha local só sua (outro `project_id`, outras portas), com `supabase/` copiado deste ramo:
```bash
./scripts/ensaio-pacote-entrada-documento.sh <pasta da pilha>
```
**24/12/2026, `main` em `f0224d16` mais a `20261220180000` (270 migrações, como o real), `develop` em `30a6c1a7`: tudo
certo.** Aplicar, recusar a segunda rodada, voltar com o catálogo igual ao de antes e aplicar de novo; a chave liga, desliga e
religa.

**O pacote não usa nada da `develop` que o real não tem.** Só com ele por cima do banco como o real, o lint não acha função que
aponte para o que não existe, e os 197 testes do documento passam. As 53 migrações que ainda faltavam, aplicadas depois, dão o
mesmo catálogo da `develop` do zero, e os 11.577 testes do banco passam. Só a ordem das colunas de `vaga` é outra, com ou sem
este pacote: o real recebeu a `20261224246000` antes da `20261224100000`.

**Testes da `main` com o pacote dentro:** 35 dos 8.855 deixam de passar, em 10 arquivos, porque conferem listas exatas: o campo
`falta_documento` na conta, o recurso `documento_profissional_obrigatorio` e o `reenviar_otp_em_segundos` na configuração, a
operação nova, o nome novo da função de exportação e o documento com pontuação, que passa a ser aceito. A `develop` já tem esses
testes acertados: o PR espelho leva os dois juntos.

**Entrar com e-mail e senha** (`scripts/prova-entrada-email-senha.ts`, por HTTP, sobre o banco como o real): senha errada,
aparelho novo com código, aparelho lembrado, cadastro sem documento e leitura da conta passaram em todos os estados abaixo.

| Banco | Função | Chave | Por documento |
|---|---|---|---|
| como o real | da `main` | não | 422 |
| com o pacote | da `main` | não | 422 |
| com o pacote | da `develop` | não | 503 |
| com o pacote | da `develop` | sim | 401 |
| com o pacote, `desligar.sql` | da `develop` | nome trocado | 503 |
| com o pacote, `religar.sql` | da `develop` | sim | 401 |
| depois do `voltar.sql` | da `develop` | sim | 503 |

No mesmo banco, com a chave: informar o documento, cadastrar com ele e entrar com ele funcionam; documento de outra conta
responde 409, e a sexta tentativa na hora, 429.

Com a chave no cofre e sem as duas de envio, pedir a verificação de identidade foi recusado (`segredo_ausente`), sem
gravar pedido.

## Sem prova
O real não foi lido para este pacote. A função que está no ar não foi comparada com a deste ramo. Nenhum app de verdade
foi usado, só as mesmas chamadas. Os tempos do ADR-004 são de um Mac.
