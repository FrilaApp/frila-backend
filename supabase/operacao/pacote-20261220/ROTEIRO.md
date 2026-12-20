# Pacote de 20/12/2026 para o real (Política 1.8, condições 1 e 2)

**Não aplicado. Só com o ok do Cauê, porque apaga dado sem volta.** O ok dado antes para a limpeza de aparelho lembrado
e de pedido de confirmação não cobre este pacote.

Só banco: duas migrações, sem função Edge, sem configuração e sem segredo. O resto da `develop` (CPF/CNPJ e o que mais
estiver pendente) fica de fora.

| Migração | O que muda no real |
|---|---|
| `20261220110000` | O nome e a foto que a Apple ou o Google mandam deixam de ser guardados, e os já guardados saem. |
| `20261220110500` | Limpeza diária, às 05:38 UTC (02:38 de Brasília), das entradas não terminadas com mais de 1 dia. |

## O que é apagado sem volta

- **Ao aplicar:** nome e foto das ligações sociais, dos metadados das contas e o nome copiado na auditoria do Auth
  (`actor_name`). Nas ligações sociais sai também qualquer campo fora de identificador, emissor, e-mail, confirmação e
  "e-mail oculto" (idioma e domínio da conta Google, por exemplo). Nenhuma conta, ligação ou sessão é apagada, e a
  senha não muda.
- **Na primeira rodada da rotina, às 05:38 UTC seguintes:** as linhas de `auth.flow_state` com mais de 1 dia. A equipe
  informa 137 no real, a mais velha de 29/10/2026, nenhuma com chave. Não medi: o passo 2 mostra o número de hoje.

O `voltar.sql` desfaz o código, não devolve dado. O backup do passo 1 guarda o que será apagado, pelo tempo da
retenção dele; restaurar de lá traria de volta o que a Política diz que não fica.

## O que cada arquivo faz

- `aplicar.sql`: uma transação só. Recusa, sem escrever nada, se o histórico não for o da `main` (topo
  `20261219234000`, 261 versões) ou se algum objeto do pacote já existir. Confere antes do `commit` que não sobrou nome
  nem foto. Espera trava por no máximo 2 s: se uma entrada estiver em curso, falha inteiro e pode rodar de novo.
- `conferir.sql`: só leitura; contagens, nomes de chave e hashes. Nenhum e-mail, nome, foto ou chave.
- `voltar.sql`: tira gatilhos, job e funções. Só roda no estado que o `aplicar.sql` deixou.
- `o-que-muda.diff`: tudo o que muda no catálogo.

Os três `.sql` são gerados por `scripts/ensaio-pacote-20261220.sh --gerar`; não edite à mão. Rode com `psql`, não pelo
painel.

## Passos

Na raiz do repositório, com a conexão em `FRILA_DB_URL` (só na memória da sessão):

```bash
source scripts/pg-sem-senha.sh
P=supabase/operacao/pacote-20261220
```

1. Backup: `scripts/backup-logico.sh` (`docs/BackupDoProd.md`).
2. `psql_url "$FRILA_DB_URL" -X -f $P/conferir.sql`. Esperado: `historico|20261219234000|261|0`, as seis funções
   `ausente`, `gatilhos_ligados` 0, sem job. Guarde a saída.
3. `psql_url "$FRILA_DB_URL" -X -f $P/aplicar.sql`. Se recusar ou falhar, pare: nada foi gravado.
4. Repita o passo 2. Esperado: `historico|20261220110500|263|2`, as seis em `depois`, `gatilhos_ligados` 3, o job
   `38 5 * * *`, `intocados` igual ao de antes (salvo movimento real) e zero em `com_campo_a_mais`, `com_nome_ou_foto`
   e `com_nome`.
5. No dia seguinte, depois das 05:38 UTC, repita o passo 2. Esperado: uma `rodada` `succeeded` e
   `com_mais_de_2_dias` 0. É a prova da condição 2 no real.
6. Volta, se precisar: `psql_url "$FRILA_DB_URL" -X -f $P/voltar.sql`. Se o real não deixar o `postgres` remover
   gatilho em tabela do `auth` (no local deixa), a saída é recriar as três funções de gatilho só com `return new`.

Depois: PR espelho `prod/pacote-…` para a `main` com as duas migrações, os testes `390`, `938` e `939` e os scripts, e
então `scripts/desvio.sh <project_ref>` nessa árvore.

## Quando o Supabase atualiza o Auth

- Os gatilhos ficam: eles não dependem de coluna nenhuma na definição, então não barram uma migração do Auth.
- Se o Auth renomear ou trocar uma coluna, ou passar a mandar nome em outro lugar, a entrada continua funcionando e o
  nome volta a ser guardado **sem erro para o usuário**. O sinal é a linha `nome_e_foto_nao_removidos` no log do
  Postgres e as contagens do `conferir.sql` acima de zero. Rode o `conferir.sql` depois de cada atualização do Auth.
- A CI roda o pgTAP numa versão fixa do Auth; ela não vê a versão do real.

## O que o pacote não alcança

- **Log do serviço de contas:** ao criar a conta ou ligar o provedor, o Auth escreve o nome no próprio log
  (`auth_event` e `auth_audit_event`), antes de gravar no banco. Isso não se corrige pelo banco; o log sai pela
  retenção do Supabase.
- **Primeiro token na porta direta:** na entrada por `id_token` ou implícita feita direto no Auth, o primeiro token de
  acesso (e a resposta) ainda leva nome e foto para a própria pessoa; da renovação em diante, não. Pela
  `autenticar-social` e pela web (PKCE), sai limpo já na primeira entrada.
- **Backups:** os feitos antes do pacote têm os dados antigos até saírem pela retenção.

## O que o ensaio supõe

O real é igual à `main`. Nada foi medido no real. Os privilégios sobre as tabelas do `auth` foram vistos na imagem
local (`supabase/postgres` 17.11.0.004, GoTrue v2.197.0).

Ensaio: `./scripts/ensaio-pacote-20261220.sh` (só banco local; recria o banco várias vezes).
