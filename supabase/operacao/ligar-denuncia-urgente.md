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
| `codigo_da_foto` | o agendamento `calcular_codigo_da_foto` está ativo, e a `moderar-midia` desta versão respondeu na última hora, depois da última vez que a chave foi desligada |
| `sem_conta` | os limites do aviso e do recibo estão gravados e acima de zero, o limite diário dos e-mails do aviso está gravado, e o prazo está na rotina diária |
| `toque` | o alerta que toca tem canal e destinatário, e a `tocar-alerta` confirmou a chave do Slack nas últimas 24 horas |
| `copias` | esconder um texto tira também as cópias dele |
| `guarda` | o prazo do conteúdo retirado está na rotina, os arquivos são apagados, e a equipe tem o comando de ver a foto |
| `vigia` | o agendamento `vigiar_denuncia_urgente` está ativo |
| `crianca` | o caso separado tem marca, comunicação e validação, e o vigia de saúde está ativo |
| `contestacao` | a equipe tem o comando que registra a contestação recebida por e-mail |
| `turnos` | retirar o endereço de uma vaga cuida dos turnos dela |

O servidor não enxerga se a `notificar-conteudo` e a web estão publicadas: confira à parte.

## Ligar

1. Publique a `enviar-email`, a `moderar-midia` e a `tocar-alerta` desta versão. A `enviar-email` e a `tocar-alerta` vão na mesma janela da migração do limite diário.
   Na mesma janela, grave juntos o limite diário (abaixo), o canal e os destinatários do alerta que toca. Sem canal e com caso urgente à espera, sai um e-mail por hora até gravar o limite.
2. Peça às três que respondam, e espere 2 minutos:

   ```sql
   select privado.emitir_alerta('conferencia_do_correio', 1);  -- manda um e-mail de alerta à equipe
   select privado.conferir_codigo_da_foto();                   -- nulo: falta o segredo do agendador
   select privado.conferir_toque();                            -- não posta nada no Slack; nulo: falta o endereço ou o segredo
   ```

3. Rode a leitura de cima. Ela tem de voltar vazia.
4. `select privado.mudar_denuncia_urgente(true, '<motivo, de 5 a 200 letras, sem dado pessoal>');`

Ligar espera quem está publicando. Se responder `chave_mudou`, a chave foi gravada nesse meio-tempo, e vale o que está lá: alguém ligou ou desligou, também pela saída de emergência, ou a limpeza rodou. Confira e, se ainda for o caso, rode de novo.

A resposta da `moderar-midia` vale 1 hora, e as da `enviar-email` e da `tocar-alerta`, 24. A da `tocar-alerta` cai antes se o alerta parar.

A conferência da `tocar-alerta` prova só que o Slack aceita a chave. **Não prova que o robô está no canal:** isso só um toque de verdade prova. Antes de ligar, faça um no servidor de teste, com o mesmo robô e o mesmo canal. No servidor de produção não se cria caso fictício. Se o roteiro demorar, repita o passo 2.

**Antes de voltar a `moderar-midia` ou a `enviar-email` a uma versão anterior, desligue a chave.** Sempre. A versão anterior da `moderar-midia` não conhece o pedido de só tirar o código, e pode publicar uma foto igual à que foi retirada.

## Com a chave ligada

O agendamento `vigiar_denuncia_urgente` refaz as mesmas perguntas a cada 5 minutos e manda `denuncia_urgente_falta_<condição>` à equipe, no máximo um por hora de cada. Ele não desliga nada. Se uma migração estiver segurando uma tabela, ele espera meio segundo, registra a falha e tenta na rodada seguinte; os outros alertas do servidor não param por isso. O vigia de saúde confere se ele está ativo (`denuncia_urgente_falta_vigia`). Veja o que falta com a leitura de cima, resolva, e desligue se for demorar. As três provas com prazo (a `enviar-email`, a `moderar-midia` e a `tocar-alerta` terem respondido há pouco) só valem para ligar.

## Desligar

`select privado.mudar_denuncia_urgente(false, '<motivo>');` não confere nada, e aceita até sem motivo (`null`). A tela some dos apps na próxima leitura da configuração. O que já saiu do ar continua à espera da decisão.

- Não espera ninguém que esteja publicando. Só outra pessoa ligando ou uma migração na tabela da chave podem segurá-lo: ele tenta por 1 segundo. Se responder `chave_ocupada`, a chave **continua ligada**: rode de novo.
- A limpeza (soltar as fotos que esperavam) roda sozinha no minuto seguinte. Se atrasar 15 minutos, a equipe recebe `denuncia_urgente_limpeza_atrasada`. Para rodar na hora: `select privado.limpar_depois_de_desligar();`.

### Saída de emergência

Se o comando não responder ou der erro, desligue direto na chave. A gravação não chama função nenhuma do produto; a limpeza fica pedida para depois:

```sql
set lock_timeout = '5s';
update privado.denuncia_urgente_chave set ligada = false, mudada_em = now(), limpeza_pedida_em = now(), motivo = 'Desligada pela saída de emergência' where unica;
select ligada from privado.denuncia_urgente_chave;  -- tem de responder f
```

Se até isso der `lock timeout`, uma sessão está presa segurando a chave. Veja qual e encerre só ela, pelo número:

```sql
select distinct l.pid, a.state, a.xact_start from pg_locks l join pg_stat_activity a on a.pid = l.pid
 where l.relation = 'privado.denuncia_urgente_chave'::regclass and l.pid <> pg_backend_pid() order by a.xact_start;
select pg_terminate_backend(<pid>);
```

## Religar

Os mesmos passos de ligar, a partir do 2. A resposta que a `moderar-midia` deu antes de desligar não vale mais.

## Ligar para o iPhone ou o Android

Só a web tem versão mínima. Para os outros, grave a primeira versão que tem a tela. Não precisa de migração:

```sql
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('denuncia_urgente', 'ios', '<versão>');
```

Para tirar de uma plataforma sem desligar as outras, apague a linha dela.

## O limite diário dos e-mails do aviso sem conta

Os valores são gravados na operação, com histórico, e não ficam neste repositório:

```sql
select privado.mudar_limite_dos_emails_do_aviso(<recibo>, <comum>, <vítima>, <horas>, '<operador>', '<motivo>');
select dia, emails from privado.aviso_sem_conta_gasto order by dia desc limit 7;  -- quanto saiu por dia
```

Os três primeiros são até onde o gasto do dia pode ir para sair cada tipo: o recibo para primeiro, depois o alerta comum, e por último o da vítima e o do caso de criança. O dia vira à meia-noite UTC. O que não couber vai no e-mail junto, com o protocolo de cada vítima, e o alerta que toca continua igual. O último valor é o intervalo, em horas, entre dois e-mails juntos e entre dois avisos de que o alerta que toca parou: os dois saem mesmo com o dia cheio.

## O código da foto

O agendamento `calcular_codigo_da_foto` roda a cada minuto e só chama a `moderar-midia` com a chave ligada e pedido na fila `codigo_de_foto`. Ele não depende da moderação automática e não mexe nela: com ela parada e o agendamento dela pausado, o código sai do mesmo jeito.

| Alerta | O que fazer |
| --- | --- |
| `codigo_da_foto_atrasado` | Há foto escondida há 15 minutos sem código, e o servidor continua tentando. Veja o log da `moderar-midia`. Sem o código, a mesma foto pode entrar de novo depois de retirada. |
| `denuncia_urgente_falta_codigo_da_foto` | O agendamento foi pausado ou mudou de comando com a chave ligada. Reative-o. |
