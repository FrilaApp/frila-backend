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
3. Peça o teste: `select privado.testar_moderacao();`. Ele manda uma imagem sintética ao provedor configurado e gasta uma chamada da cota do mês. Espere alguns segundos e confira `teste_ok_em` e `teste_provedor`. `teste_ok_em` vazio quer dizer que o teste falhou: veja o log da função.
4. Reconfira a lista das fotos presas (abaixo).
5. Confira a qualidade delas, só leitura (abaixo).
6. Encerre as presas por lista de IDs (abaixo).
7. Se passaram 15 minutos do teste, teste de novo.
8. Religue: `select privado.religar_moderacao('motivo, sem dado pessoal');`. Isso zera a espera e os testes falhos.

Fora do Prod, bastam os passos 2, 3 e 8.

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

O teste segue a mesma trava da moderação: o provedor `local` serve na pilha local e no DEV com `MODERACAO_PERMITE_LOCAL=1`, e **nunca no Prod**. Religar não mexe no `pg_cron`: se o job `processar_fila_moderacao_midia` estiver pausado, as fotos que já estavam na fila só andam quando chegar uma foto nova.

**Parar à mão:** `select privado.parar_moderacao();`

**Teste automático.** Ligada, a função testa o provedor sozinha antes de baixar uma foto, se ele não respondeu bem nos últimos 15 minutos. Se o teste falha, nenhuma foto é tocada e todas esperam 2 minutos, depois 10. Esse teste não vale para religar. A coluna `espera_ate` mostra até quando ninguém chama a função; o teste pedido à mão ignora essa espera.

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três fotos diferentes falharam sem nenhum veredito no meio. Arquivo recusado pelo provedor (400, 413, 415, 422) não conta. Três testes automáticos falhos em seguida também param.
