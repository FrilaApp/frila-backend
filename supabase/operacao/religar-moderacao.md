# Parar e religar a moderação de fotos

A moderação nasce **parada** e só religa por decisão de uma pessoa. Parada, as fotos ficam em análise e na fila, e nada é publicado. Uma foto em segunda análise pedida pelo titular continua com o prazo de 24 h e pode ser apagada durante a parada.

**Ver o estado**

```sql
select parada, parada_motivo, parada_em, falhas_seguidas, testes_falhos, espera_ate, servico_ok_em, teste_ok_em, teste_provedor, religada_em, religada_motivo
  from privado.moderacao_controle;
```

**Religar no Prod, nesta ordem**

1. Confirme que o serviço da Azure está ativo. A assinatura foi desligada em 07/12/2026, e foi por isso que as fotos falharam.
2. Publique a migração e depois a versão de `moderar-midia` que conhece o teste. A versão antiga ignora o pedido e processa a fila.
3. Confira o agendador da fila. Sem ele, foto em espera e novo teste do provedor ficam parados em silêncio.

   ```sql
   select jobid, active from cron.job where jobname = 'processar_fila_moderacao_midia';
   ```

   No Prod ele estava inativo em 20/12. Para reativar, só com o **OK do JP na hora**: `select cron.alter_job(<jobid>, active := true);`. Com a moderação parada, ele roda e não chama ninguém.
4. Peça o teste: `select privado.testar_moderacao();`. Ele manda uma imagem sintética ao provedor configurado e gasta uma chamada da cota do mês. Espere alguns segundos e confira `teste_ok_em` e `teste_provedor`. `teste_ok_em` vazio quer dizer que o teste falhou: veja o log da função.
5. Reconfira a lista das fotos presas (abaixo).
6. Confira a qualidade delas, só leitura (abaixo).
7. Encerre as presas por lista de IDs (abaixo).
8. Se passaram 15 minutos do teste, teste de novo.
9. Religue: `select privado.religar_moderacao('motivo, sem dado pessoal');`. Isso zera a espera e os testes falhos. Com o agendador pausado, a função recusa com `agendador_pausado`.

Fora do Prod, bastam os passos 2, 3, 4 e 9.

**Fotos presas: conferir a qualidade**

Até esta versão, cada falha regravava o JPEG, e cada regravação perde um pouco de qualidade. Compare dimensões, tamanho em bytes e aparência. O original anterior às regravações pode não existir mais: nesse caso, registre a perda como **não mensurável**, sem inventar comparação.

São fotos de pessoas. Olhar no Prod só com o **OK do JP na hora**, sem copiar foto, link ou ID para relatório, ficha ou PR.

**Fotos presas: encerrar**

No Prod, só com o **OK do JP na hora**. Faça no dia de religar, e não antes: o prazo de 24 h para o arquivo ser apagado começa aqui, e é nele que a pessoa pode pedir nova análise.

1. Veja as candidatas de agora, sem mudar nada. As leituras antigas divergem (oito em 19/12, seis em 20/12); não confie nelas.

   ```sql
   select * from privado.conferir_fotos_presas();
   ```

2. Escreva a lista com os IDs conferidos e veja o que vai acontecer com cada um. Todas as linhas precisam dizer `encerrar`.

   ```sql
   select * from privado.conferir_fotos_presas(array['<id>', '<id>']::uuid[]);
   ```

3. Encerre a **mesma** lista. Se uma foto for recusada, nenhuma muda.

   ```sql
   select privado.encerrar_fotos_presas(array['<id>', '<id>']::uuid[]);
   ```

As fotos viram `nao_publicada`, com motivo `nao_analisada`. A função exige a moderação parada e recusa foto que não esteja em análise, que ainda possa ser enviada, que tenha envio em andamento ou que já tenha veredito.

O teste segue a mesma trava da moderação: o provedor `local` serve na pilha local e no DEV com `MODERACAO_PERMITE_LOCAL=1`, e **nunca no Prod**.

**Parar à mão:** `select privado.parar_moderacao();`

**Não pause o agendador para parar a moderação.** Use `parar_moderacao`. Só pausar deixa fotos e esperas paradas em silêncio, e a função ainda é chamada a cada foto nova.

**Teste automático.** Ligada, a função testa o provedor sozinha antes de baixar uma foto, se ele não respondeu bem nos últimos 15 minutos. Se o teste falha, nenhuma foto é tocada e todas esperam 2 minutos, depois 10. Esse teste não vale para religar. A coluna `espera_ate` mostra até quando ninguém chama a função; o teste pedido à mão ignora essa espera.

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três fotos diferentes falharam sem nenhum veredito no meio. Arquivo recusado pelo provedor (400, 413, 415, 422) não conta. Três testes automáticos falhos em seguida também param.
