# Parar e religar a moderação de fotos

A moderação nasce **parada** e só religa por decisão de uma pessoa. Parada, as fotos ficam em análise e na fila, e nada é publicado. Uma foto em segunda análise pedida pelo titular não é apagada durante a parada: ela espera a resposta.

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

As fotos viram `nao_publicada`, com motivo `nao_analisada`. A função exige a moderação parada e recusa foto que não esteja em análise, que ainda possa ser enviada, que tenha envio em andamento, que já tenha veredito ou que espere uma pessoa (abaixo).

O teste segue a mesma trava da moderação: o provedor `local` serve na pilha local e no DEV com `MODERACAO_PERMITE_LOCAL=1`, e **nunca no Prod**.

**Fotos que esperam uma pessoa**

Com nova análise pedida, a foto não é apagada nem encerrada enquanto não houver resposta. A equipe recebe um alerta com 24 horas de espera, contadas do pedido (`nova_analise_24h`), e outro no 5º dia (`nova_analise_5_dias`). Aos 7 dias corridos, ou antes, se a nova análise automática falhar, a foto não vai mais ao provedor e quem decide é uma pessoa; passados os 7 dias, o alerta `nova_analise_espera_pessoa` se repete uma vez por dia. Ela segue escondida.

Quais são, só leitura, sem copiar ID para fora:

```sql
select id, nova_analise_pedida_em from privado.midia
 where estado = 'em_analise' and nova_analise_pedida_em is not null order by 2;
```

Sem decisão, o arquivo só é apagado se a própria pessoa apagar a foto ou mandar outra no lugar, se a conta for excluída ou se a casa ficar sem membros. A de denúncia aberta ou caso separado não é apagada, saia da lista por onde sair (removida, trocada, substituída, conta excluída ou casa sem membros): o arquivo espera o caso fechar, mesmo que a denúncia tenha chegado depois do pedido de apagar. Recusada de novo, ele sai 24 horas depois da segunda decisão.

Excluída a conta, ou ficando a casa sem membros, o pedido que esperava se encerra sem decisão, a marca da próxima foto também, e o prazo da foto vence na hora. A equipe não abre nem decide mais (`conta_excluida`).

Quem decide usa `./scripts/moderar.sh <banco> fotos`, `foto-ver`, `foto-aprovar` e `foto-recusar` (`equipe-frila.md`, seção 3.5). A fila da pessoa não usa o provedor: ela anda também com a moderação parada, desde que o agendamento `processar_fila_moderacao_midia` esteja ativo. Com a chave da denúncia urgente ligada, o mesmo vale para a fila que tira o código das fotos escondidas. Excluída a conta, a mensagem de quem esperava fica na fila até a foto ser apagada: não é falha. O encerramento em lote das fotos presas pula a que é de uma pessoa.

**Os limites do reenvio.** A comparação de fotos e a de textos usam dois valores que não estão neste repositório: quem opera o servidor os recebe por fora e os grava à mão, uma vez em cada servidor. Sem o da foto, só o arquivo idêntico é barrado; sem o do texto, nenhum texto ganha código; sem os dois, a chave não liga.

```bash
psql -v foto="<valor recebido>" -v texto="<valor recebido>" <<'SQL'
insert into privado.reenvio_limite (distancia, texto_minimo) values (:foto, :texto)
on conflict (unico) do update set distancia = excluded.distancia, texto_minimo = excluded.texto_minimo, gravado_em = now();
SQL
```

**Religar a denúncia urgente.** Desligar a chave esquece a confirmação de que a `moderar-midia` sabe comparar fotos. Antes de religar, a função precisa processar uma fila (uma foto mandada pelo app de teste basta): só então a condição `reenvio` volta a ficar cumprida. O `testar_moderacao` não confirma.

**Ao ligar.** Toda foto em análise sem conferência volta ao preparo, inclusive a aprovada que ainda não foi publicada. Nada é publicado antes de conferido, e a aprovação de uma pessoa responde `foto_nao_conferida` enquanto isso, por alguns minutos. A foto que o preparo não consegue ler só pode ser recusada.

**Parar à mão:** `select privado.parar_moderacao();`

**Não pause o agendador para parar a moderação.** Use `parar_moderacao`. Só pausar deixa fotos e esperas paradas em silêncio, e a função ainda é chamada a cada foto nova.

**Teste automático.** Ligada, a função testa o provedor sozinha antes de baixar uma foto, se ele não respondeu bem nos últimos 15 minutos. Se o teste falha, nenhuma foto é tocada e todas esperam 2 minutos, depois 10. Esse teste não vale para religar. A coluna `espera_ate` mostra até quando ninguém chama a função; o teste pedido à mão ignora essa espera.

**Paradas automáticas**, com um e-mail à equipe em cada uma:

- `configuracao_invalida`: falta variável, ou a Azure recusou a chave ou o endereço (401, 403, 404).
- `falhas_do_provedor`: três fotos diferentes falharam sem nenhum veredito no meio. Arquivo recusado pelo provedor (400, 413, 415, 422) não conta. Três testes automáticos falhos em seguida também param.
