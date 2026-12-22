# Parar e religar a moderação de fotos

A moderação nasce **parada** e só religa por decisão de uma pessoa. Parada, as fotos ficam em análise e na fila, e nada é publicado. Uma foto em segunda análise pedida pelo titular continua com o prazo de 24 h e pode ser apagada durante a parada.

**Ver o estado**

```sql
select parada, parada_motivo, parada_em, falhas_seguidas, teste_ok_em, teste_provedor, religada_em, religada_motivo
  from privado.moderacao_controle;
```

> **Prod: não religue antes de as seis fotos presas em `limite_foto` terem destino.** Elas voltam a ficar visíveis a cada 2 minutos e acordariam a função sem parar, que é o custo que a parada corta.

**Religar**

1. Publique antes a versão de `moderar-midia` que conhece o teste. A versão antiga ignora o pedido e processa a fila.
2. Peça o teste: `select privado.testar_moderacao();`. Ele manda uma imagem sintética ao provedor configurado. Na Azure, gasta uma chamada da cota do mês.
3. Espere alguns segundos e confira `teste_ok_em` e `teste_provedor`. `teste_ok_em` vazio quer dizer que o teste falhou: veja o log da função.
4. Em até 15 minutos: `select privado.religar_moderacao('motivo, sem dado pessoal');`

O teste segue a mesma trava da moderação: o provedor `local` serve na pilha local e no DEV com `MODERACAO_PERMITE_LOCAL=1`, e **nunca no Prod**. Religar não mexe no `pg_cron`: se o job `processar_fila_moderacao_midia` estiver pausado, as fotos que já estavam na fila só andam quando chegar uma foto nova.

**Parar à mão:** `select privado.parar_moderacao();`

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três falhas seguidas.
