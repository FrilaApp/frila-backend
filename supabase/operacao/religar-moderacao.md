# Parar e religar a moderação de fotos

A moderação nasce **parada** e só religa por decisão de uma pessoa. Parada, as fotos ficam em análise e na fila, e nada é publicado. Uma foto em segunda análise pedida pelo titular continua com o prazo de 24 h e pode ser apagada durante a parada.

**Ver o estado**

```sql
select parada, parada_motivo, parada_em, falhas_seguidas, teste_ok_em, teste_provedor, religada_em, religada_motivo
  from privado.moderacao_controle;
```

**Religar**

1. Publique antes a versão de `moderar-midia` que conhece o teste. A versão antiga ignora o pedido e processa a fila.
2. Peça o teste: `select privado.testar_moderacao();`. Ele manda uma imagem sintética ao provedor configurado. Na Azure, gasta uma chamada da cota do mês.
3. Espere alguns segundos e confira `teste_ok_em` e `teste_provedor`. `teste_ok_em` vazio quer dizer que o teste falhou: veja o log da função.
4. **No Prod, encerre as fotos presas antes de religar** (abaixo). Sem isso, elas acordam a função a cada 2 minutos, que é o custo que a parada corta.
5. Em até 15 minutos do teste: `select privado.religar_moderacao('motivo, sem dado pessoal');`. Se o teste venceu, volte ao passo 2.

**Encerrar as fotos presas**

No Prod, só com o **OK do JP na hora**. Faça no dia de religar, e não antes: o prazo de 24 h para o arquivo ser apagado começa aqui, e é nele que a pessoa pode pedir nova análise.

1. Veja as candidatas de agora, sem mudar nada. A leitura de 20/12 mostrava seis; não confie nela.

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

As fotos viram `nao_publicada`, com motivo `nao_analisada`. A função exige a moderação parada e recusa foto que não esteja em análise, que ainda possa ser enviada ou que tenha envio em andamento.

O teste segue a mesma trava da moderação: o provedor `local` serve na pilha local e no DEV com `MODERACAO_PERMITE_LOCAL=1`, e **nunca no Prod**. Religar não mexe no `pg_cron`: se o job `processar_fila_moderacao_midia` estiver pausado, as fotos que já estavam na fila só andam quando chegar uma foto nova.

**Parar à mão:** `select privado.parar_moderacao();`

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três fotos diferentes falharam sem nenhum veredito no meio. Arquivo recusado pelo provedor (400, 413, 415, 422) não conta.
