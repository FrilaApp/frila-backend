# Ligar, desligar e religar a denúncia urgente

A denúncia de imagem íntima e de violência contra a mulher tem uma chave só. Ligada, o conteúdo indicado sai do ar na hora, e a tela aparece onde houver versão mínima gravada. O servidor confere tudo no momento de ligar e recusa enquanto faltar algo.

**O que falta**, só leitura, a qualquer hora:

```sql
select codigo, falta, como_resolver from privado.condicoes_da_denuncia_urgente() where not cumprida;
```

| Condição | O que o servidor confere |
| --- | --- |
| `equipe` | há conta ativa, que não seja de demonstração, na lista da equipe |
| `decisao` | o agendamento do e-mail está ativo, e a `enviar-email` desta versão rodou nas últimas 24 horas |
| `reenvio` | os limites da foto e do texto estão gravados |
| `codigo_da_foto` | o agendamento `calcular_codigo_da_foto` está ativo, e a `moderar-midia` desta versão respondeu na última hora |
| `sem_conta` | os limites do aviso e do recibo estão gravados e acima de zero, e o prazo está na rotina diária |
| `copias` | esconder um texto tira também as cópias dele |
| `guarda` | o prazo do conteúdo retirado está na rotina, os arquivos são apagados, e a equipe tem o comando de ver a foto |
| `crianca` | o caso separado tem marca, comunicação e validação, e o vigia de saúde está ativo |
| `contestacao` | a equipe tem o comando que registra a contestação recebida por e-mail |
| `turnos` | retirar o endereço de uma vaga cuida dos turnos dela |

O servidor não enxerga se a `notificar-conteudo` e a web estão publicadas: confira à parte.

## Ligar

1. Publique a `enviar-email` e a `moderar-midia` desta versão.
2. Peça às duas que respondam, e espere 2 minutos:

   ```sql
   select privado.emitir_alerta('conferencia_do_correio', 1);  -- manda um e-mail de alerta à equipe
   select privado.conferir_codigo_da_foto();                   -- nulo: falta o segredo do agendador
   ```

3. Rode a leitura de cima. Ela tem de voltar vazia.
4. `select privado.mudar_denuncia_urgente(true, '<motivo, de 5 a 200 letras, sem dado pessoal>');`

A resposta da `moderar-midia` vale 1 hora, e a da `enviar-email`, 24. Se o roteiro demorar, repita o passo 2.

## Desligar

`select privado.mudar_denuncia_urgente(false, '<motivo>');` vale na hora, sem conferir nada, e até sem motivo (`null`). A tela some dos apps na próxima leitura da configuração. O que já saiu do ar continua à espera da decisão.

## Religar

Os mesmos passos de ligar, a partir do 2.

## Ligar para o iPhone ou o Android

Só a web tem versão mínima. Para os outros, grave a primeira versão que tem a tela. Não precisa de migração:

```sql
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('denuncia_urgente', 'ios', '<versão>');
```

Para tirar de uma plataforma sem desligar as outras, apague a linha dela.

## O código da foto

O agendamento `calcular_codigo_da_foto` roda a cada minuto e só chama a `moderar-midia` com a chave ligada e pedido na fila `codigo_de_foto`. Ele não depende da moderação automática e não mexe nela: com ela parada e o agendamento dela pausado, o código sai do mesmo jeito.

| Alerta | O que fazer |
| --- | --- |
| `codigo_da_foto_atrasado` | Há foto escondida há 15 minutos sem código, e o servidor continua tentando. Veja o log da `moderar-midia`. Sem o código, a mesma foto pode entrar de novo depois de retirada. |
| `codigo_da_foto_agendamento_parado` | O agendamento foi pausado ou mudou de comando com a chave ligada. Reative-o. |
