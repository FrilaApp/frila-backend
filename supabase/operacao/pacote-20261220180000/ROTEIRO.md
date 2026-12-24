# Só a `20261220180000`: fecha o pedido de exclusão de conta sem cadastro

**Aplicada no real em 24/12/2026, 04:00 UTC**, sozinha. Muda só `privado.excluir_conta` (duas chamadas a mais).
1. `conferir.sql` hoje: `a da 20261220180000`, `265`. `OUTRA`: pare. (Antes da aplicação era `a da main`, `264`.)
2. `aplicar.sql` já rodou; uma segunda rodada é recusada sem escrever.
3. Volta: `voltar.sql`, só se o pacote das 18 não tiver entrado. Não reabre pedido já concluído.

O pacote das 18 aceita o real com ou sem ela e, ao voltar, a preserva.

Exclusão real não foi exercitada no real depois da aplicação.

**Atenção:** até a migração estar na `main` (#774, em rascunho), o histórico do real tem uma versão que a `main` não
tem, e um `db push` a partir dela recusa. Vale também para o pacote das 18.
