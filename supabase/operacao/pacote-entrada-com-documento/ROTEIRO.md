# Pacote da entrada com CPF ou CNPJ para o real

**Não aplicado. Nada aqui foi rodado fora de um banco local.** Aplicar, publicar a função, criar a chave e ligar nos
apps são quatro atos separados, e cada um pede o ok de um sócio.

O desenho, os limites medidos e a regra da chave estão no `frila-docs`, `arquitetura/ADR-004-login-por-documento.md`.

## O que tem
| Parte | Migrações | O que faz |
|---|---|---|
| `1-entrada` | `20261127041000`, `20261127051000`, `20261216120000`, `20261216153000`, `20261216170000` | A base da entrada por documento, desligada. CNPJ com letras passa a ser aceito no cadastro da casa. |
| `2-apagamento` | `20261223050000`, `20261223060000` | Casa com CPF que fica sem ninguém perde nome, CPF, endereço, ponto, convites e foto 15 dias depois. |
| função `autenticar-senha` | — | Aceita CPF ou CNPJ no lugar do e-mail. Sem a chave no cofre, responde 503 a documento, e o e-mail segue igual. |

As duas primeiras da parte 1 (tempo de reenvio do código) entram porque a `20261216153000` depende delas. Se ficassem
para depois, a `20261127051000` desfaria a configuração nova do app. O tempo de reenvio continua em 60 segundos.

**De onde vem.** A parte de banco é parte do pacote das 18 migrações do João Paulo (`frila-backend` #773, rascunho): são
dele o método (`gerar`, `conferir`, `ensaio`), quase toda a volta, a cópia das casas, a restauração e as casas do
ensaio. Aqui mudou: só as 7 migrações deste assunto, em duas partes com volta própria; a guarda olha o corpo de cada
função e não o total do histórico, porque outros pacotes entram antes; e há `desligar.sql` e `religar.sql`.
**Se o #773 for aplicado antes, as partes 1 e 2 já terão entrado:** o `conferir.sql` mostra isso, e daqui só se usam a
função e a chave.

## O que liga e o que desliga
**No servidor, o interruptor é a chave `documento_pepper` no cofre.** A função não consulta
`privado.recurso` antes de aceitar um documento: a linha `documento_profissional_obrigatorio` só decide se o cadastro
exige CPF e o que o iPhone mostra. Consequências:
- com a chave no cofre, a entrada por documento responde a quem chamar a função, mesmo com os apps desligados;
- desligar para todos é `desligar.sql`: troca o nome da chave, sem apagar, e volta com `religar.sql`;
- por plataforma, cada app tem a sua chave: iPhone, a linha acima, por versão mínima (e ela também torna o CPF
  obrigatório, e por isso precisa ser separada antes de ligar); Android, `FRILA_LOGIN_DOCUMENTO` na montagem; web, `LOGIN_DOCUMENTO`.

## Condições
**Para a parte 1 e a função, desligadas:** ok de um sócio e cópia de segurança do dia.

**Para criar a chave e ligar** (resposta do Jurídico de 24/12/2026: OK com condição; a lista completa está no `frila-docs`,
`juridico/entrada-com-cpf-cnpj.md`):

| Nº | Condição | Situação neste pacote |
|---|---|---|
| 1 | CPF opcional nos apps, com "Agora não" | Fora do servidor. `documento_profissional_obrigatorio` fica **desligado**; nenhum passo daqui o liga. |
| 2 | Política, Termos e página "Excluir conta" no mesmo dia | Texto pronto no `frila-docs`. |
| 3 | O número digitado não fica em registro | Provado em banco local (#822, `scripts/prova-documento-fora-dos-registros.ts`). No real, conferir as linhas `registro do banco` do `conferir.sql`: `log_statement` em `none` ou `ddl`; as durações `log_min_duration_*` em `-1`; `log_parameter_max_length_on_error` em `0`; `auto_explain.log_min_duration` em `-1` ou `10000` ou mais; `pgaudit.log` em `none`. **Diferente: não crie a chave.** |
| 4 e 5 | O suporte retira o documento, também o contestado | Migração `20261224280000`, #822. |
| 6 | Limite de tentativas ao informar o documento | A mesma migração. |
| 7 | Teste do legítimo interesse, registro das operações e formulários das lojas | No `frila-docs`. |

**A migração `20261224280000` entra neste pacote antes de ligar.** Ela ainda não está na `develop`: depois de juntada, ponha a
versão no fim da lista `1-entrada` do gerador, gere de novo e repita o ensaio. Ela troca `criar_conta` por trecho, e o gerador
só lê corpo inteiro: o resumo de `criar_conta` depois da parte 1 tem de ser posto à mão, lido no banco do ensaio. Sem ela, a
parte 1 pode ir ao real, mas a chave não.

**A função também é a do #822:** publique `autenticar-senha` de um commit da `develop` que já o tenha.

Faltam também as condições técnicas do ADR-004, seção "Antes de ligar".

**Parte 2: não aplique por este roteiro.** O apagamento é tratado em outro trabalho, com condições próprias, e as funções
desta parte ainda vão mudar. Ela fica aqui porque foi escrita e ensaiada junto, e serve de ponto de partida.

## Passos
Na raiz de uma cópia do repositório, com `FRILA_DB_URL` e `SUPABASE_ACCESS_TOKEN` só na memória da sessão.
`source scripts/pg-sem-senha.sh`; "rodar" é `psql_url "$FRILA_DB_URL" -X -v ON_ERROR_STOP=1 -f <arquivo>`.
`P=supabase/operacao/pacote-entrada-com-documento`.

1. **Refazer e ensaiar.** `git fetch`; conferir em `JA_NO_REAL` (`scripts/gerar-pacote-entrada-documento.py`) as
   migrações que o real tem e a `main` não; `./scripts/gerar-pacote-entrada-documento.py --conferir`; repetir o ensaio.
2. **Cópia de segurança do dia,** com sucesso: `gh run list --workflow backup-prod.yml --limit 1`.
3. **Antes:** rodar `conferir.sql` e guardar a saída. Esperado: `0 de 5` e `0 de 2`; `16 antes, 0 depois, 0 DIFERENTES`;
   `6 antes, 0 depois, 0 DIFERENTES`; as três linhas de chaves e de verificação de identidade em `0`.
   **Qualquer `DIFERENTE`: pare,** gere de novo com a `main` em dia e repita o ensaio.
4. **Parte 1:** rodar `1-entrada/aplicar.sql`. Tem de sair sem erro; se recusar, nada foi gravado. Rodar `conferir.sql`:
   `5 de 5` e `0 antes, 16 depois, 0 DIFERENTES`.
5. **Função.** Baixar a que está no ar (`supabase functions download autenticar-senha --project-ref <ref> --use-api
   --workdir <pasta de volta>`), anotar versão e `verify_jwt` (é `false`) e ler a diferença para a deste ramo. Pode vir
   junto o prazo de 10 segundos por chamada ao serviço de contas. Publicar só ela, com o nome escrito:
   `supabase functions deploy autenticar-senha --project-ref <ref> --use-api`. Sem o nome, a ferramenta publica todas.
6. **Prova sem a chave,** com conta criada para isso: senha errada, aparelho novo com código, aparelho lembrado e sair,
   no iPhone e na web. Com um CPF inventado, a função responde 503.
7. **Parte 2,** quando for a vez dela, com o pacote refeito: `2-apagamento/copia.sql` (a cópia fica dentro do banco e tem CPF e endereço),
   `2-apagamento/aplicar.sql`, `conferir.sql` (`2 de 2`; `0 antes, 6 depois`). Anotar a data: 15 dias depois a rotina
   diária apaga. Até o 14º dia, `apagar-copia.sql` ou, para desistir, `restaurar-casas.sql`.
8. **PR espelho** das migrações aplicadas para a `main`.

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
| A função deu problema no e-mail | Publicar de novo a pasta guardada no passo 5. A função antiga funciona com a parte 1 aplicada. |
| Desfazer a parte 2 antes de 15 dias | `restaurar-casas.sql`, `apagar-copia.sql` e `2-apagamento/voltar.sql`, nessa ordem. |
| Desfazer a parte 1 | Primeiro a parte 2, se entrou; depois `1-entrada/voltar.sql`. A função nova pode ficar: sem a base, responde 503 a documento. |

As voltas recusam, sem escrever nada, quando perderiam dado.

## O que não tem volta
1. **Casa com os dados apagados.** Depois dos 15 dias, só volta pela cópia do passo 7, se ela ainda existir. A foto não
   volta nem por ela.
2. **Convite vencido pela marcação.** Só `restaurar-casas.sql` devolve a validade, e um convite dura 7 dias.
3. **A chave.** Perdida ou trocada, os documentos informados pelas contas não são mais reconhecidos, e não há como
   recalcular: cada pessoa teria de informar de novo. O das casas é refeito pela reindexação.
4. **O código calculado de cada documento.** Assim que a chave existe, o servidor passa a guardar um por pessoa da equipe
   de cada casa. Tirar a tabela é possível, mas ele fica nas cópias de segurança até elas vencerem.
5. **Documento informado por alguém na própria conta.** A volta da parte 1 recusa enquanto houver um. Apagar é decisão à
   parte.
6. **CNPJ com letras já cadastrado.** A regra antiga não o aceita, e a volta da parte 1 recusa.

## Ensaio
Numa pilha local só sua (outro `project_id`, outras portas), com `supabase/` copiado deste ramo:
```bash
./scripts/ensaio-pacote-entrada-documento.sh <pasta da pilha>
```
**24/12/2026, `main` em `26e2ecf1` mais as duas migrações já no real, `develop` em `b9f7aa2f`: tudo certo.** Aplicar, recusar a segunda
rodada, voltar e aplicar de novo, nas duas partes; catálogo igual ao de antes depois de cada volta; 5 casas inventadas
intactas aos 14 dias, apagadas aos 16 e restauradas pela cópia; as 22 migrações que ainda faltavam, por cima, dão o mesmo
catálogo da `develop` do zero; testes do banco: 9.987 em 370 arquivos, com uma falha esperada (943, teste 3, que lê no
histórico o SQL que só a ferramenta grava; é a mesma do #773).

**Depois do ensaio, a `main` andou** (a `20261224240000` chegou nela antes de chegar à `develop`). Os `.sql` gerados não mudaram.
O passo 6 do ensaio, que compara com a `develop`, só volta a dar igual quando ela também a tiver.

**Entrar com e-mail e senha** (`scripts/prova-entrada-email-senha.ts`, por HTTP): senha errada, aparelho novo com código,
aparelho lembrado, cadastro sem documento e leitura da conta passaram em todos os estados abaixo.

| Banco | Função | Chave | Por documento |
|---|---|---|---|
| como o real | da `main` | não | 422 |
| parte 1 | da `main` | não | 422 |
| parte 1 | da `develop` | não | 503 |
| parte 1 | da `develop` | sim | 401 |
| parte 1, `desligar.sql` | da `develop` | nome trocado | 503 |
| parte 1, `religar.sql` | da `develop` | sim | 401 |
| partes 1 e 2 | da `develop` | sim | 401 |
| as duas voltas | da `develop` | sim | 503 |

Com a chave no cofre e sem as duas de envio, pedir a verificação de identidade foi recusado (`segredo_ausente`), sem
gravar pedido.

## Sem prova
O real não foi lido para este pacote. A função que está no ar não foi comparada com a deste ramo. Nenhum app de verdade
foi usado, só as mesmas chamadas. Os tempos do ADR-004 são de um Mac.
