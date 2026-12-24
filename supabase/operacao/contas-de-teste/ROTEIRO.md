# Contas de teste fora dos números

Põe na lista da equipe (`privado.conta_equipe`) as contas do time e de teste que ainda contam como gente de verdade nas
visões `metrica.*`. Só essa tabela muda. Nenhuma conta, vaga ou turno é apagado, e nada muda no app.

Este repositório é público: aqui não entra e-mail, nome nem identificador de conta.

**No servidor real, só com o pedido de um sócio e depois de revisão.**

## Quem é conta de teste

A regra está num lugar só, `regra.sql`, e a página semanal usa a mesma:

1. foi criada antes de 04/11/2026, quando o app ainda não estava na loja nem a web no ar;
2. publicou vaga ou entrou numa casa até 16/12/2026, quando todas as casas, vagas e turnos eram do time ou de teste;
3. se candidatou ou teve turno numa dessas vagas;
4. está na lista de contas do time;
5. foi criada e excluída em até 15 minutos, como fazem as provas do time. É uma suposição: uma pessoa de verdade que
   desista na hora também sai. A conta já não existe, então só o total de passos de uso muda.

As datas são fixas: uma casa de verdade que chegue depois não é pega.

**A lista do time** fica fora do git, num arquivo com uma conta por linha: o e-mail, ou `nome: Fulano Sobrenome`. No
Gmail, pontos e o que vem depois do `+` não contam. Use `nome:` só com sobrenome: nome comum pega gente de verdade.

## Efeito a mais

`privado.conta_equipe` também diz quem pode constar como operador ao anular uma falta (`anular-falta.sql`). Só o
servidor faz essa operação, com o identificador escrito por quem opera. Ainda assim: ao anular uma falta, use a conta de
quem opera, nunca uma conta de teste.

## Passos

Na raiz do repositório, com a conexão em `FRILA_DB_URL` (só na memória da sessão):

```bash
source scripts/pg-sem-senha.sh
P=supabase/operacao/contas-de-teste
export FRILA_CONTAS_DO_TIME=/caminho/da/lista.txt
```

1. **Antes.** `psql_url "$FRILA_DB_URL" -X -f $P/conferir.sql`. Só leitura e só contagem. Guarde a saída. Confira que
   `linhas_do_time` não é zero e leia `faltam_marcar`. Se for 0, não há o que fazer.
2. **Olhe o que sobra.** Os dois últimos quadros dizem quantas contas, vagas e turnos continuam contando depois. Se
   alguma vaga ou turno que você sabe ser de verdade fosse sumir, pare: a regra está errada.
3. **Aplicar.** `psql_url "$FRILA_DB_URL" -X -v esperadas=<faltam_marcar> -f $P/aplicar.sql`. Recusa, sem gravar nada,
   se o número mudou desde o passo 1 ou se a lista do time não foi lida. **Guarde o `marcado_em`** que ele mostra.
4. **Depois.** Repita o passo 1. Esperado: `faltam_marcar` 0 e as visões iguais ao que o passo 1 dizia que sobraria.
   `casas` pode não zerar: a visão conta também a casa que ficou sem ninguém dentro. A página não conta.
   Gere a página (`docs/PainelDeNumeros.md`): o aviso de contas pendentes some.

## Volta

```bash
psql_url "$FRILA_DB_URL" -X -v marcado_em=<do passo 3> -v esperadas=<contas_marcadas> -f $P/voltar.sql
```

Tira da lista só as contas daquele lote. Se o `marcado_em` se perdeu, o último quadro do `conferir.sql` mostra todos os
lotes.

## Prova

`./scripts/teste-contas-de-teste.sh`, em banco local: a regra pega o que deve e deixa as contas de verdade, o
`aplicar.sql` recusa sem gravar, a volta devolve a lista de antes. A CI roda junto do `teste-operacao-sql.sh`.
