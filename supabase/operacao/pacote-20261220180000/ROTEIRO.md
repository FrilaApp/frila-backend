# Só a `20261220180000`: fecha o pedido de exclusão de conta sem cadastro

**Não aplicada.** Vai antes de abrir Apple/Google. Muda só `privado.excluir_conta` (duas chamadas a mais).
1. `conferir.sql`: esperado `a da main` e `264`. `OUTRA`: pare.
2. `aplicar.sql`. Recusa sem escrever se o real não for o da `main`. Depois, `conferir.sql`: `a da 20261220180000`, `265`.
3. Volta: `voltar.sql`, só se o pacote das 18 não tiver entrado. Não reabre pedido já concluído.

O pacote das 18 aceita o real com ou sem ela e, ao voltar, a preserva.

**Atenção:** até a migração estar na `main`, o histórico do real tem uma versão que a `main` não tem, e um `db push`
a partir dela recusa. Vale também para o pacote das 18.
