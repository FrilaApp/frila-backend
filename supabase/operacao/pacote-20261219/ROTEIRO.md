# Pacote de 19/12/2026 para o real

Só banco: cinco migrações, sem função Edge, sem configuração e sem segredo. O resto da `develop` (CPF/CNPJ e o
que mais estiver pendente) fica de fora.

| Migração | O que muda no real |
|---|---|
| `20261127080000` | "Aceito chamadas diretas" deixa de aparecer desligado ao reabrir o perfil. |
| `20261127090000` | A chamada aceita passa a trazer o turno (`turno_id`). |
| `20261127130000` | Conta encerrada que tenta sair da equipe recebe 401. |
| `20261219192500` | A lista de chamadas deixa de pular uma chamada por página. |
| `20261219234000` | Limpeza diária dos registros de aparelho, às 05:53 UTC (02:53 de Brasília). |

## O que cada arquivo faz

- `aplicar.sql`: uma transação só. Recusa, sem escrever nada, se o histórico não for o da `main` (topo
  `20261215100000`, 256 versões) ou se o corpo de alguma das quatro funções for outro. Grava as cinco versões no
  histórico e confere o resultado antes do `commit`.
- `conferir.sql`: só leitura; contagens, hashes e permissões. Rodar antes e depois.
- `voltar.sql`: desfaz o pacote. Só roda no estado que o `aplicar.sql` deixou. **Registro que a limpeza já apagou
  não volta.**
- `o-que-muda.diff`: tudo o que muda no catálogo do banco.

Os três `.sql` são gerados por `scripts/ensaio-pacote-real.sh --gerar`; não edite à mão. Usam comandos do `psql`
(`\set`), então rode com `psql`, não pelo painel.

## Passos

Na pasta deste roteiro, com a conexão do banco em `FRILA_DB_URL` (só na memória da sessão):

1. Backup: `scripts/backup-logico.sh` (`docs/BackupDoProd.md`).
2. `psql "$FRILA_DB_URL" -X -At -f conferir.sql`. Esperado: `historico|20261215100000|256|0`, as quatro funções em
   `antes`, a limpeza em `ausente`, `job|27|0`. Guarde a saída.
3. `psql "$FRILA_DB_URL" -X -f aplicar.sql`. Se recusar, pare: nada foi gravado.
4. Repita o passo 2. Esperado: `historico|20261219234000|261|5`, as cinco funções em `depois`, `job|28|1`, e as
   linhas `aparelhos`, `pedidos` e `intocados` iguais às de antes (salvo movimento real no intervalo).
5. Volta, se precisar: `psql "$FRILA_DB_URL" -X -f voltar.sql`.

Depois: PR espelho `prod/pacote-…` para a `main` com as cinco migrações, o script de corrida e os testes `390`,
`842`, `911`, `912`, `935` e `937`, e então `scripts/desvio.sh <project_ref>` nessa árvore.

## O que o ensaio supõe

O real é igual à `main` (`docs/ESTADO.md`: a `main` é o espelho do Prod). Nada foi medido no real. A guarda do
`aplicar.sql` confere o histórico e o corpo das quatro funções; o resto do catálogo ela não olha.

Ensaio: `./scripts/ensaio-pacote-real.sh` (só banco local; recria o banco várias vezes).

## Registros de aparelho, em uma frase cada

- **Aparelho lembrado** (`dispositivos_confiaveis`): é apagado 30 dias depois de vencer ou de ser cancelado, o que
  vier primeiro, na rotina diária seguinte; se ainda houver uma sessão aberta ligada a ele, só depois que essa
  sessão acaba.
- **Pedido de confirmação** (`desafios_dispositivo`): é apagado 30 dias depois de vencer ou de ser usado, na rotina
  diária seguinte.
- **Marca de sessão confirmada** (`sessoes_verificadas`): esta rotina não a apaga; quando o aparelho dela sai, a
  marca de uma sessão já encerrada fica sem a ligação.

A sessão parada há mais de 6 meses já é apagada por `privado.limpar_trilha_e_sessoes_auth`; a sessão em uso não tem
prazo.
