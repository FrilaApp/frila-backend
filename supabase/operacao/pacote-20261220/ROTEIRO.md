# Pacote de 20/12/2026 para o real (Política 1.8, condições 1 e 2)

**Não aplicado. Só com o ok do Cauê, porque apaga dado sem volta.** O ok dado antes para a limpeza de aparelho lembrado
e de pedido de confirmação não cobre este pacote.

Só banco: três migrações, sem função Edge, sem configuração e sem segredo. O resto da `develop` (CPF/CNPJ e o que mais
estiver pendente) fica de fora.

| Migração | O que muda no real |
|---|---|
| `20261220110000` | O nome e a foto que a Apple ou o Google mandam deixam de ser guardados, e os já guardados saem. |
| `20261220110500` | Limpeza diária, às 05:38 UTC (02:38 de Brasília), das entradas não terminadas com mais de 1 dia. |
| `20261220120000` | A `verificar_saude` avisa a equipe se essa proteção deixar de valer. |

## O que é apagado sem volta

- **Ao aplicar:** nome e foto das ligações sociais, dos metadados das contas e o nome copiado na auditoria do Auth
  (`actor_name`). Nas ligações sociais sai também qualquer campo fora de identificador, emissor, e-mail, confirmação e
  "e-mail oculto" (idioma e domínio da conta Google, por exemplo). Nenhuma conta, ligação ou sessão é apagada, e a
  senha não muda.
- **Linha de auditoria com texto que o `jsonb` não aceita** (`\u0000`, meio par de surrogate, número fora de escala):
  é reescrita antes da limpeza, porque derrubaria o pacote inteiro. O caractere inválido vira `�`. Na linha reescrita,
  **um emoji válido que esteja escrito como par de escapes (`\ud83d\ude00`) também vira `�`**; o escrito direto, em
  UTF-8, fica, e as outras linhas não são tocadas. Se nem assim converter, o payload vira `{"frila_ilegivel": true}`. O `aplicar.sql` diz quantas foram
  (`auditoria ilegível: …`). Não sei se existe alguma no real.
- **Na primeira rodada da rotina, às 05:38 UTC seguintes:** as linhas de `auth.flow_state` com mais de 1 dia. A equipe
  informa 137 no real, a mais velha de 29/10/2026, nenhuma com chave. Não medi: o passo 2 mostra o número de hoje.

A volta desfaz o código, não devolve dado. O backup do passo 1 guarda o que será apagado, pelo tempo da retenção dele;
restaurar de lá traria de volta o que a Política diz que não fica.

## A hora, e quem estiver entrando naquele instante

Aplique em hora quieta. Sugestão (inferência, não medi o uso do real): entre 4h e 7h de Brasília. O `conferir.sql`
mostra `movimento_15min`, as sessões criadas ou renovadas nos últimos 15 minutos: se não estiver perto de zero, espere.

O pacote trava `auth.users`, `auth.identities` e `auth.audit_log_entries` contra gravação, em uma transação só:

- **Entrar, criar conta, renovar a sessão ou trocar a senha** naquele instante: espera o `commit` e segue, já com os
  gatilhos. Não recebe erro. No ensaio, o pacote inteiro levou menos de 1 s com 5 mil contas e 100 mil linhas de
  auditoria.
- **Quem já está dentro e usa o app:** nada muda. A leitura não é travada.
- **Se houver uma entrada em curso na hora de travar:** o pacote não espera segurando parte das tabelas (é o que
  causaria impasse e derrubaria a entrada da pessoa). Solta tudo e tenta de novo por até 5 s; se não conseguir, para
  com `recusado: o Auth não liberou as tabelas`, **sem gravar nada**. Rode de novo.

O ensaio provou os três casos no banco local, com o Auth criando contas sem parar durante o pacote (todas 200, nenhuma
com nome).

## O que cada arquivo faz

- `aplicar.sql`: uma transação só. Recusa, sem escrever nada, se o histórico não for o da `main` (topo
  `20261219234000`, 261 versões), se algum objeto do pacote já existir ou se a `verificar_saude` não for a da `main`.
  Confere antes do `commit` que não sobrou nome nem foto.
- `conferir.sql`: só leitura; contagens, nomes de chave e hashes. Nenhum e-mail, nome, foto ou chave.
- `voltar.sql`: tira gatilhos, job e funções e devolve a `verificar_saude` de antes. Só roda no estado que o
  `aplicar.sql` deixou.
- `voltar-sem-drop.sql`: para quando a remoção do gatilho for negada. Ver "Volta".
- `o-que-muda.diff`: tudo o que muda no catálogo.

Os `.sql` são gerados por `scripts/ensaio-pacote-20261220.sh --gerar`; não edite à mão. Rode com `psql`, não pelo
painel.

## Passos

Na raiz do repositório, com a conexão em `FRILA_DB_URL` (só na memória da sessão):

```bash
source scripts/pg-sem-senha.sh
P=supabase/operacao/pacote-20261220
```

1. Backup: `scripts/backup-logico.sh` (`docs/BackupDoProd.md`).
2. `psql_url "$FRILA_DB_URL" -X -f $P/conferir.sql`. Esperado: `historico|20261219234000|261|0`, as seis funções
   `ausente`, `saude|antes`, `gatilhos_ligados` 0, sem job. Olhe `movimento_15min`. Guarde a saída.
3. `psql_url "$FRILA_DB_URL" -X -f $P/aplicar.sql`. Se recusar ou falhar, pare: nada foi gravado.
4. Repita o passo 2. Esperado: `historico|20261220120000|264|3`, as seis em `depois`, `saude|depois`,
   `gatilhos_ligados` 3, o job `38 5 * * *`, `intocados` igual ao de antes (salvo movimento real) e zero em
   `com_campo_a_mais`, `com_nome_ou_foto` e `com_nome`.
5. No dia seguinte, depois das 05:38 UTC, repita o passo 2. Esperado: uma `rodada` `succeeded` e
   `com_mais_de_2_dias` 0. É a prova da condição 2 no real.

Entre o passo 3 e a primeira rodada as entradas antigas continuam lá, e a `verificar_saude` fica quieta sobre elas de
propósito. Depois da primeira rodada, qualquer uma com mais de 2 dias gera aviso.

Depois: PR espelho `prod/pacote-…` para a `main` com as três migrações, os testes `390`, `938`, `939` e `940` e os
scripts, e então `scripts/desvio.sh <project_ref>` nessa árvore.

## Volta

- **`voltar.sql`** desfaz o pacote inteiro: `psql_url "$FRILA_DB_URL" -X -f $P/voltar.sql`. Trava as três tabelas do
  mesmo jeito, mas também contra leitura, por um instante.
- **`voltar-sem-drop.sql`**, se o `voltar.sql` falhar com `must be owner of relation` (a plataforma deixou de liberar o
  `drop trigger`) ou não conseguir a trava: as três funções de gatilho passam a só devolver a linha, e o Auth grava
  como gravava antes. Não mexe em tabela do Auth, então não trava ninguém. Os gatilhos, a rotina diária e o aviso
  ficam; o histórico não muda. A equipe passa a receber `nome_foto_guardado` (no máximo um por hora) até a correção,
  que entra como migração nova, repetindo a limpeza. O texto da Política 1.8 deixa de valer enquanto isso.

O ensaio negou o `drop trigger` de verdade (tirando a liberação do `supautils` no banco local): o `voltar.sql` falhou
sem gravar nada, o `voltar-sem-drop.sql` aplicou e o Auth voltou a gravar o nome.

## Quando o Supabase atualiza o Auth

- Os gatilhos ficam: eles não dependem de coluna nenhuma na definição, então não barram uma migração do Auth.
- Se o Auth renomear ou trocar uma coluna, ou passar a mandar nome em outro lugar, a entrada continua funcionando e o
  nome volta a ser guardado **sem erro para o usuário**. Os sinais são o aviso `nome_foto_guardado` ou
  `nome_foto_monitor_indisponivel` e a linha `nome_e_foto_nao_removidos` no log do Postgres. Rode o `conferir.sql`
  depois de cada atualização do Auth.
- A CI roda o pgTAP numa versão fixa do Auth; ela não vê a versão do real.

## O que o pacote não alcança

- **Log do serviço de contas:** ao criar a conta ou ligar o provedor, o Auth escreve o nome no próprio log
  (`auth_event` e `auth_audit_event`), antes de gravar no banco. Isso não se corrige pelo banco; o log sai pela
  retenção do Supabase.
- **Primeiro token na porta direta:** na entrada por `id_token` ou implícita feita direto no Auth, o primeiro token de
  acesso (e a resposta) ainda leva nome e foto para a própria pessoa; da renovação em diante, não. Pela
  `autenticar-social` e pela web (PKCE), sai limpo já na primeira entrada.
- **Auditoria nova ilegível:** se depois do pacote o Auth gravar um payload que o `jsonb` não aceita, o gatilho deixa a
  linha como veio (com aviso no log do Postgres), e a `verificar_saude` não conta a auditoria.
- **Backups:** os feitos antes do pacote têm os dados antigos até saírem pela retenção.

## O que o ensaio supõe

O real é igual à `main`. Nada foi medido no real. Os privilégios sobre as tabelas do `auth` (gatilho, `lock table`,
`drop trigger`) foram vistos na imagem local (`supabase/postgres` 17.11.0.004, GoTrue v2.197.0). Se o real negar a
trava, o `aplicar.sql` falha sem gravar nada.

Ensaio: `./scripts/ensaio-pacote-20261220.sh` (só banco local; recria o banco várias vezes).
