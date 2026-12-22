# Parar e religar a moderação de fotos

A moderação nasce **parada** e só religa por decisão de uma pessoa. Parada, as fotos ficam em análise e na fila, e nada é publicado. Uma foto em segunda análise pedida pelo titular continua com o prazo de 24 h e pode ser apagada durante a parada.

**Ver o estado**

```sql
select parada, parada_motivo, parada_em, falhas_seguidas, teste_ok_em, religada_em, religada_motivo
  from privado.moderacao_controle;
```

**Religar**

1. Publique antes a versão de `moderar-midia` que conhece o teste. A versão antiga ignora o pedido e processa a fila.
2. Peça o teste: `select privado.testar_moderacao();`. Ele manda uma imagem sintética à Azure e gasta uma chamada da cota do mês.
3. Espere alguns segundos e confira `teste_ok_em`. Vazio quer dizer que o teste falhou: veja o log da função.
4. Em até 15 minutos: `select privado.religar_moderacao('motivo, sem dado pessoal');`

Só o teste com a **Azure** libera a retomada. Com `MODERACAO_PROVEDOR` em `local` ou `openai`, ele é recusado. Religar não mexe no `pg_cron`: se o job `processar_fila_moderacao_midia` estiver pausado, as fotos que já estavam na fila só andam quando chegar uma foto nova.

**Parar à mão:** `select privado.parar_moderacao();`

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três falhas seguidas.
