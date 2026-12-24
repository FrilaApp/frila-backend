# Contas de teste fora da página semanal

A página semanal de números ([`docs/PainelDeNumeros.md`](../../../docs/PainelDeNumeros.md)) deixa de fora as contas de
teste por esta regra. **Nada é gravado:** nenhuma conta é marcada, mudada ou apagada.

Não use a lista da equipe (`privado.conta_equipe`) para isso. Ela também diz quem pode constar como operador ao anular
uma falta (`privado.anular_falta`), e conta de teste ali enfraquece essa checagem.

Este repositório é público: aqui não entra e-mail, nome nem identificador de conta.

## Quem é conta de teste

A regra está num lugar só, `regra.sql`:

1. foi criada antes de 04/11/2026;
2. publicou vaga ou entrou numa casa antes de 17/12/2026;
3. está na lista de contas do time;
4. foi criada e excluída em até 15 minutos, como numa prova de cadastro. É uma suposição: uma pessoa de verdade que
   desista na hora também sai. A conta já não existe, então só mudam o total de passos de uso e o número de contas
   excluídas.

As datas são de corte das contas internas; o motivo está no `frila-docs`. São fixas: uma casa que chegue depois não é
pega. Candidatar-se a uma vaga do time não faz de ninguém conta de teste: a vaga já sai por quem a publicou.

**A lista do time** fica fora do git, num arquivo com uma conta por linha: o e-mail, ou `nome: Fulano Sobrenome`. No
Gmail, pontos e o que vem depois do `+` não contam. Use `nome:` só com sobrenome: nome comum pega gente de verdade.

## Conferir à parte

Na raiz do repositório, com a conexão em `FRILA_DB_URL` (só na memória da sessão):

```bash
source scripts/pg-sem-senha.sh
export FRILA_CONTAS_DO_TIME=/caminho/da/lista.txt
psql_url "$FRILA_DB_URL" -X -f supabase/operacao/contas-de-teste/conferir.sql
```

Só leitura e só contagem. Mostra quantas contas cada item da regra acha e refaz, por subtração, os números do topo da
página: contas ativas, vagas e turnos de verdade têm de ser iguais aos dela. Confira que `linhas_do_time` não é zero.

## Prova

`./scripts/teste-contas-de-teste.sh`, em banco local: a regra pega o que deve e deixa as contas de verdade, e um cenário
de resultado conhecido confere cada pergunta da página. A CI roda junto do `teste-operacao-sql.sh`.
