# Prova no ambiente de teste (frila-dev): condições 1 e 2 da Política 1.8

Carregue a conexão do frila-dev em `FRILA_DEV_DB_URL` (só na memória da sessão). O script recusa outro banco e não
mostra e-mail, nome, foto nem chave.

## 0. Antes de juntar o PR

```bash
./scripts/prova-entrada-largada.sh estado
```

Guarde a saída. É o "antes": gatilhos 0, contagens do que há hoje, sem job.

## 1. Depois de a migração chegar ao teste

```bash
./scripts/prova-entrada-largada.sh estado
```

Esperado: `gatilhos_ligados` 3, o job `38 5 * * *` ativo, `com_campo_a_mais`, `com_nome_ou_foto` e `com_nome` em 0.

## 2. Condição 1: as entradas de verdade (Cauê)

1. Entrar duas vezes seguidas com o Google (web).
2. Entrar uma vez com a Apple pela web, **permitindo o nome**. A Apple só manda o nome na primeira autorização: se a
   conta já autorizou o Frila antes, tire o Frila em "Iniciar sessão com a Apple" nos Ajustes da conta e refaça.
3. `./scripts/prova-entrada-largada.sh estado`

Esperado, nas linhas `entrada_recente`: `chaves_da_ligacao` só com `custom_claims` (Apple), `email`, `email_verified`,
`iss`, `phone_verified`, `provider_id`, `sub`; `chaves_da_conta` sem `name`, `full_name`, `picture` ou `avatar_url`;
`entrou_de_novo` = `t` na do Google.

## 3. Condição 2: a entrada largada no meio

```bash
./scripts/prova-entrada-largada.sh antes    # as duas existem, tem_chave = t
```

A rotina roda às **05:38 UTC (02:38 de Brasília)**. Depois do horário:

```bash
./scripts/prova-entrada-largada.sh ver
```

Esperado: a largada `existe = f`; a recente `existe = t`; uma `rodada` `succeeded` depois da hora do `antes`.

Sem esperar o horário: `./scripts/prova-entrada-largada.sh rodar` chama a mesma função da rotina. Isso prova a função,
não o agendamento; para o Jurídico, vale a rodada das 05:38.

Depois: `./scripts/prova-entrada-largada.sh limpar` (tira a linha recente fictícia).

A rotina apaga também as outras entradas do teste com mais de 1 dia, sem volta.
