# Runbook de Operações e Resolução de Incidentes

Guia operacional técnico para diagnóstico, mitigação e resolução de incidentes no backend do Frila (`frila-backend`).

Instruções e consultas estruturadas para operação e diagnóstico técnico a partir das migrações, scripts de automação e Edge Functions do repositório.

Outros runbooks, para o que este documento não cobre:

- [`RunbookPushParado.md`](RunbookPushParado.md): `enviar-push` com erro e push parado.
- [`RunbookRollbackEdgeFunction.md`](RunbookRollbackEdgeFunction.md): voltar uma Edge Function.
- [`RunbookSupabaseIndisponivel.md`](RunbookSupabaseIndisponivel.md): Supabase pausado ou fora do ar.
- [`RunbookRotacaoDeSegredos.md`](RunbookRotacaoDeSegredos.md): rotação de cada segredo.
- [`RunbookVazamentoDeDadosPessoais.md`](RunbookVazamentoDeDadosPessoais.md): vazamento de dado pessoal, ANPD e titular.
- [`RunbookPlantao.md`](RunbookPlantao.md): quem é o plantão e como é acionado.
- [`RunbookHotfixERollback.md`](RunbookHotfixERollback.md): hotfix, tag e janela de pico.

---

## 1. Despacho / Entrega Falhando por `frila.agendador_secret` Ausente

### Sintomas
- Chamadas a `public.publicar_vaga(...)` ou `public.cancelar_posicao(...)` falham com erro de banco:
  ```text
  ERROR: Configuração frila.agendador_secret ausente no banco de dados
  ```
  (Exceção levantada em `privado.disparar_despacho(p_vaga_id uuid)`, invocada pelo gatilho `trg_despacho_enfileirado` ao inserir em `pgmq.q_despacho`).
- Publicação de novas vagas de urgência e cancelamento de posições ficam bloqueados.
- Nenhuma nova mensagem de despacho é processada pelo motor assíncrono.

### Causa Raiz
O gatilho `trg_despacho_enfileirado` em `pgmq.q_despacho` executa `privado.trg_disparar_despacho()` a cada inserção na fila (`20260926010000_motor_despacho.sql`), que por sua vez chama `privado.disparar_despacho(NEW.message->>'vaga_id'::uuid)`. A função exige que a configuração `frila.agendador_secret` esteja presente para autenticar a chamada HTTP via `pg_net` (`net.http_post`) para a Edge Function `despachar`. Se a variável estiver nula ou vazia, `privado.disparar_despacho` levanta exceção intencionalmente, abortando a transação mãe por design de segurança (comportamento cravado pelo teste pgTAP `supabase/tests/692_trg_disparar_despacho.sql`).

### Diagnóstico (Somente Leitura)
1. **Verificar se o parâmetro de banco está preenchido na sessão (sem expor o segredo):**
   ```sql
   select coalesce(length(current_setting('frila.agendador_secret', true)) > 0, false) as preenchido;
   ```
   *Resultado esperado:* `true`. A query afere a presença sem imprimir o conteúdo do segredo no histórico do SQL Editor ou em logs.

2. **Verificar no catálogo se a configuração existe para o banco (`pg_db_role_setting`), sem expor o valor:**
   ```sql
   select exists (
     select 1
       from pg_db_role_setting s,
            unnest(s.setconfig) c
      where c like 'frila.agendador_secret=%'
   ) as configurado_no_banco;
   ```
   *Resultado esperado:* `true`.

3. **Verificar volumetria e mensagem mais antiga na fila de despacho:**
   ```sql
   select count(*) as total_na_fila,
          min(enqueued_at) as mensagem_mais_antiga
     from pgmq.q_despacho;
   ```

### Mitigação
1. **No ambiente local / CI (onde o usuário `postgres` tem privilégios de superusuário):**
   Definir o segredo efêmero na sessão ou no banco local:
   ```sql
   -- Na sessão/transação atual:
   set local frila.agendador_secret = 'segredo-local-efemero';

   -- Ou persistente no banco local:
   alter database postgres set frila.agendador_secret = 'segredo-local-efemero';
   ```
2. **Em homologação (`frila-dev`) e produção (`frila-prod`):**
   - **Atenção:** Em instâncias gerenciadas do Supabase (AWS), executar `alter database postgres set frila.agendador_secret = '...'` **falha com erro 42501** (`ERROR: 42501: permission denied to set parameter "frila.agendador_secret"`), pois o usuário `postgres` não possui privilégios de superusuário.
   - O caminho em uso nos ambientes remotos é o **Supabase Vault** (`vault.decrypted_secrets`; PR #187), que lê o segredo do catálogo criptografado sem exigir superusuário nem GUC global. O `frila-prod` já usa o Vault: o retrato de 08/11/2026 em `docs/ESTADO.md` (seção "O `frila-prod` em 08/11/2026", linha "Vault") lista `agendador_secret` entre os segredos presentes, e `scripts/aplicar-remoto.sh` recusa seguir sem ele (no Vault ou, só em teste, na GUC).
   - Este incidente, em ambiente remoto, quer dizer que o segredo `agendador_secret` sumiu do Vault ou ficou vazio. Confira por nome, sem imprimir o valor (consulta em [`docs/RunbookRotacaoDeSegredos.md`](RunbookRotacaoDeSegredos.md), seção 2), e recadastre com `vault.create_secret`/`vault.update_secret`. O valor tem de ser o mesmo da variável `AGENDADOR_SECRET` das Edge Functions; a ordem e os efeitos estão nesse runbook.
   - Estado do Prod depois de 08/11/2026: não reverificado neste documento.

### Quem Decide / Quem Age
- **Ambiente Local / CI:** Engenheiro responsável pela suíte ou execução local.
- **Ambiente Remoto (`frila-dev` / `frila-prod`):** **`[DONO]`**. Envolve acesso administrativo de infraestrutura e deliberação sobre o Supabase Vault (PR #187).

---

## 2. Fila de E-mails Parada (`pgmq.q_email`, `processar_fila_email`, `enviar-email`)

### Sintomas
- Notificações por e-mail (denúncias, contestações de turnos, comunicados à equipe) não chegam aos destinatários.
- A contagem de mensagens na fila `pgmq.q_email` cresce continuamente sem ser drenada.
- Ocorrências registradas (`public.ocorrencia`) ou chamados de suporte deixam de disparar e-mails de alerta operacional.

### Causa Raiz
O fluxo de envio de e-mails depende de três elos (`20260929174512_emails_transacionais.sql` e `supabase/functions/enviar-email/index.ts`):
1. O trigger `trg_email_enfileirado` em `pgmq.q_email` chama `privado.trg_disparar_email()`.
2. O job periódico `processar_fila_email` (`* * * * *`) invoca `privado.disparar_email()` a cada minuto.
3. `privado.disparar_email()` dispara `net.http_post` para a Edge Function `enviar-email`, que consome a fila com visibilidade controlada (`VT_PADRAO_EMAIL = 60s`, teto de 5 leituras) e envia via SMTP.
Falhas no segredo do agendador, queda do servidor SMTP ou credenciais inválidas congelam o consumo. Se `frila.agendador_secret` estiver vazio, `privado.disparar_email()` emite um `WARNING` no log e retorna `NULL` sem abortar a transação mãe (comportamento coberto pelo teste pgTAP `supabase/tests/701_cron_processar_fila_email.sql`).

### Diagnóstico (Somente Leitura)
1. **Verificar volumetria e estado da fila de e-mails:**
   ```sql
   select count(*) as total_mensagens,
          count(*) filter (where read_ct = 0) as pendentes,
          count(*) filter (where read_ct >= 5) as travadas_teto_leitura
     from pgmq.q_email;
   ```

2. **Inspecionar as mensagens mais antigas na fila:**
   ```sql
   select msg_id,
          read_ct,
          enqueued_at,
          vt,
          message->>'origem' as origem,
          message->>'ocorrencia_id' as ocorrencia_id
     from pgmq.q_email
    order by msg_id asc
    limit 10;
   ```

3. **Verificar se o job do pg_cron está ativo:**
   ```sql
   select jobid, jobname, schedule, active, command
     from cron.job
    where jobname = 'processar_fila_email';
   ```

4. **Verificar o histórico de execuções do job:**
   ```sql
   select runid, status, return_message, start_time, end_time
     from cron.job_run_details
    where jobid = (select jobid from cron.job where jobname = 'processar_fila_email')
    order by start_time desc
    limit 10;
   ```

5. **Verificar status das requisições disparadas pelo `pg_net`:**
   ```sql
   select id, status_code, error_msg, created
     from net._http_response
    order by id desc
    limit 10;
   ```

### Mitigação
1. Se o segredo `frila.agendador_secret` estiver ausente, diagnosticar conforme o Item 1.
2. Se `status_code` no `pg_net` for `500` ou erro de conexão com a Edge Function:
   - Checar logs da Edge Function `enviar-email` via Supabase CLI:
     ```bash
     supabase functions logs enviar-email
     ```
   - Validar credenciais SMTP (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`) conforme `supabase/operacao/configurar-smtp-auth.md`.
3. Se mensagens estiverem travadas por `read_ct >= 5` devido a falha permanente no destinatário (ex.: erro 550 do servidor de correio), arquivar manualmente a mensagem no `pgmq` para desobstruir a fila:
   ```sql
   select pgmq.archive('email', <msg_id>);
   ```

### Quem Decide / Quem Age
- **Investigação de logs e fila:** Engenharia de Backend.
- **Configuração de SMTP e descarte manual de mensagens em produção:** **`[DONO]`**.

---

## 3. Jobs do `pg_cron` Falhando (`cron.job_run_details`)

### Sintomas
- Turnos expirados não transitam para fechados a cada 5 minutos (`fechar_turnos_e_vagas`).
- Reconciliação diária de comparecimento não roda às 06:00 UTC (`reconciliar_reputacao_diaria`).
- Limpeza de retenção LGPD não expurga eventos antigos às 06:30 UTC (`retencao_e_limpeza_diaria`).
- Notificações periódicas de atraso ou fim de turno sem checkout não disparam.

> **Com a coleta do registro de acessos ligada, o `pg_cron` parado também enche o disco:** a autoproteção do slot roda nos jobs `consumir_registro_acesso` e `verificar_saude`. Com o `pg_cron` inteiro parado, nenhum dos dois roda, e o slot retém ~480 MB/h até o servidor invalidá-lo com 1 GB (~2 h). Desligar a coleta e conferir o WAL: `docs/RunbookWalESlot.md`. A sonda da `saude` (#514 e #532) já mede a idade dos jobs, mas não o slot nem o disco; o vigia externo existe: o workflow `.github/workflows/vigia-saude.yml` (GitHub Actions, agendado a cada 10 min → Slack; ativo). O GitHub executa o `schedule` com atraso e pula execuções, e o próprio workflow admite isso: MEDIDO em 26/11/2026 com `gh run list`, o workflow tem 7 execuções, 1 manual e 6 agendadas, todas com sucesso, em cerca de 56 h (de 23/11 às 16h00 UTC a 26/11 às 00h18 UTC), então a cadência real é bem menor que a agendada e, como vigia principal segundo `docs/RunbookWalESlot.md` (seção 6), o Worker de `vigia-cloudflare/`, a cada 5 min (se já foi publicado na conta Cloudflare: não verificado). Os dois medem a `saude`, não o slot nem o disco.

### Causa Raiz
O banco possui jobs ativos agendados no `pg_cron`. O número cresce com cada job novo: o pgTAP `supabase/tests/390_agendamentos_do_pg_cron.sql` lista 26 nomes conhecidos na `develop` em `a55aab0` (contagem por `awk`, 16/11/2026) e falha se um job novo entrar sem entrar no teste. Todos invocam funções no formato canônico `select privado.<funcao>()`. Se uma migração revogar privilégios, alterar a assinatura da função sem valor default para argumentos, fixar um `search_path` que oculte tipos de dados ou introduzir uma exceção não tratada, o job falha em silêncio no background sem notificar o app.

### Retenção diária (LGPD): o que alerta e o que não alerta
Medido em `frila-dev` em 26/11/2026 (migração mais nova aplicada: `20261125160000`), só com leitura. Cartão `ZRZrYYAe`.

- **O job:** `retencao_e_limpeza_diaria`, `30 6 * * *` (UTC), ativo, chama `privado.executar_retencao_diaria()`. As 5 últimas execuções (22 a 26/11/2026) terminaram em `succeeded`.
- **Passo que falha:** cada passo roda num bloco de exceção próprio. A falha vai para `privado.falha_execucao` (origem `executar_retencao_diaria`, código `retencao_passo_falhou`, só o passo e o SQLSTATE) e a rotina segue. O item 6 de `privado.verificar_saude()` (a cada 5 minutos) conta as linhas dos últimos 15 minutos e emite o alerta **`falha_execucao_edge_function`**, no máximo um por hora, na fila `email` da equipe. O pgTAP `supabase/tests/915_retencao_passo_falhou_aciona_alerta.sql` prova esse elo (passo falha, alerta sai uma vez, some fora da janela, aviso sem dado pessoal).
- **Erro fora dos passos:** a execução do job fica `failed` em `cron.job_run_details` e o item 3 emite `job_cron_falhou` (lido no código, sem teste próprio para a retenção).
- **Visto em `frila-dev`:** o canal do alerta existe e já disparou (`privado.alerta_emitido`: `falha_execucao_edge_function`, último em 24/11/2026 às 18:45 UTC; as linhas de `privado.falha_execucao` de lá são de `enviar_email` e `saude`). **Nenhuma falha da retenção chegou a acontecer em `frila-dev`** (`privado.falha_execucao` não tem linha de origem `executar_retencao_diaria`), então o alerta da retenção em si não foi visto disparar lá, só provado no pgTAP.
- **Não há alerta, e a sonda `saude` também não olha:** o job `retencao_e_limpeza_diaria` desativado, apagado ou que deixou de rodar. `job_despacho_parado` e a sonda `privado.consultar_saude_cron` vigiam só `reprocessar_despacho` e `verificar_saude`. Nenhum alerta mede também "linha vencida que a limpeza não apagou". Sem OK do Cauê para uma migração, isso fica na checagem diária (`docs/ChecagemDiariaProd.md`) e nas consultas abaixo.
- **"Sinal 13":** não existe com esse nome neste repositório. `verificar_saude()` tem os itens 0 a 12; no guarda-chuva `746`, o 13º bloco é `demonstracao_sob_ataque`.

Conferência de leitura (humano, `begin read only`):
```sql
select jobname, schedule, active from cron.job where jobname = 'retencao_e_limpeza_diaria';
select r.status, r.start_time from cron.job_run_details r join cron.job j using (jobid)
 where j.jobname = 'retencao_e_limpeza_diaria' order by r.start_time desc limit 5;
select origem, codigo, count(*), max(criada_em) from privado.falha_execucao
 where origem = 'executar_retencao_diaria' group by 1, 2;
```

### Nome e foto do login social (LGPD): os avisos do item 12
A Política 1.8 promete que nome e foto da Apple e do Google não ficam guardados e que a entrada não terminada sai. Os avisos levam só contagem. Contagens do banco, sem dado de pessoa: `supabase/operacao/prova-login-social/estado.sql`.

| Aviso | O que quer dizer | O que fazer |
|---|---|---|
| `nome_foto_gatilho_ausente` | falta (ou está desligado) um dos 3 gatilhos `frila_sem_nome_nem_foto` em `auth.users`, `auth.identities` ou `auth.audit_log_entries` | ver quem mudou o esquema `auth` (atualização do Supabase, volta); recriar por migração nova |
| `nome_foto_guardado` | há ligação social ou conta com nome, foto ou campo fora da lista | rodar o `estado.sql`; ver `nome_e_foto_nao_removidos` no log do Postgres; corrigir e limpar por migração nova. É o esperado depois do `voltar-sem-drop.sql` |
| `entrada_nao_terminada_antiga` | há linha em `auth.flow_state` com mais de 2 dias | ver o job `apagar_entradas_nao_terminadas` (ativo? falhou?) |
| `guarda_pendente_antiga` | há pendência da guarda da apuração com mais de 3 dias, vista na conferência semanal | a cópia diária está falhando: ver `guarda_nao_gravada` em `privado.falha_execucao` (tipo da peça e SQLSTATE) e consertar a causa. Não apagar a pendência |
| `conferencia_da_guarda_atrasada` | há caso aberto e passaram mais de 10 dias sem conferência da guarda. O aviso leva só a contagem de dias | no mesmo dia, as duas pessoas da conferência (`supabase/operacao/equipe-frila.md`, 6.1), cada uma com a sua conta de equipe: `select * from privado.operacao_casos_da_guarda('<uuid-do-operador>');` e depois `select privado.operacao_conferir_guarda('{}'::jsonb, '<uuid-do-operador>');`. Havendo caso com dias > 30 na lista (31 dias completos), no lugar de `{}` vai o motivo de cada um: `{"<id-do-caso>": "<motivo>"}`. Depois, volta o ritmo de uma conferência por semana |
| `caso_guarda_sem_conferencia` | há caso aberto com dias > 30 na lista (31 dias completos) que não entrou em nenhuma conferência, embora tenha havido conferência depois disso: quem conferiu não o vê | quem lê o aviso não pode ser o único conferente (6.1). Pede a conferência à outra pessoa, sem relação com o caso, com os mesmos dois comandos, antes da próxima conferência semanal. Se as duas tiverem relação, outra conta de equipe faz. O aviso não diz qual é o caso, e ninguém o procura por fora da lista |
| `nome_foto_monitor_indisponivel` | a própria conferência falhou (o Auth mudou uma tabela, uma função sumiu, ou uma tabela do Auth ficou travada por mais de 2 s) | se veio uma vez só, foi trava passageira; se repetir, rodar o `estado.sql`: até corrigir, ninguém está vigiando essa proteção |

### Limite de tentativas ao informar o documento: os alertas próprios
Os avisos levam só contagem. O que foi registrado, sem dado de pessoa: `select codigo, count(*), max(criada_em) from privado.falha_execucao where origem = 'limite_documento' group by 1;`

| Aviso | O que quer dizer | O que olhar primeiro |
|---|---|---|
| `limite_documento_contagem_na_metade_web` | uma conexão da web (assinatura que não vale, ou saída pela rede de Workers da Cloudflare sem assinatura válida) chegou à metade do limite por hora | a assinatura do endereço na web (`docs/RotacaoDoSegredoIpVisitante.md`) |
| `limite_documento_contagem_na_metade` | uma conexão sem assinatura, fora da rede de Workers, chegou à metade do limite por hora | se é muita gente na mesma rede |
| `limite_documento_rede_nao_conhecida` | chegou tentativa sem o endereço da conexão | se a borda continua enviando `cf-connecting-ip` |

### Diagnóstico (Somente Leitura)
1. **Identificar jobs desativados no catálogo do cron:**
   ```sql
   select jobid, jobname, schedule, active, command
     from cron.job
    where not active;
   ```
   *Resultado esperado:* 0 linhas. Nenhum job pode estar com `active = false`.

2. **Consultar o log de falhas recentes de todos os jobs:**
   ```sql
   select j.jobname,
          d.runid,
          d.status,
          d.return_message,
          d.start_time,
          d.end_time
     from cron.job_run_details d
     join cron.job j on j.jobid = d.jobid
    where d.status = 'failed'
    order by d.start_time desc
    limit 20;
   ```

3. **Verificar integridade da assinatura de todas as funções agendadas:**
   ```sql
   select j.jobname,
          j.command,
          p.proname,
          p.prosecdef,
          p.proconfig
     from cron.job j
     left join pg_proc p
       on p.proname = substring(j.command from '^select privado\.([a-z_]+)\(\)$')
      and p.pronamespace = 'privado'::regnamespace
    where p.proname is null
       or not (p.pronargs = p.pronargdefaults);
   ```
   *Resultado esperado:* 0 linhas. Se retornar alguma linha, a função foi renomeada ou passou a exigir argumento obrigatório.

4. **Verificar concessão de privilégios para execução dos jobs:**
   ```sql
   select j.jobname,
          has_function_privilege('postgres', 'privado.' || substring(j.command from '^select privado\.([a-z_]+)\(\)$') || '()', 'execute') as postgres_ok,
          has_function_privilege('service_role', 'privado.' || substring(j.command from '^select privado\.([a-z_]+)\(\)$') || '()', 'execute') as service_role_ok
     from cron.job j;
   ```

### Mitigação
1. Se um job estiver desativado por engano, reativá-lo via API oficial do `pg_cron` (`cron.alter_job`):
   ```sql
   select cron.alter_job(
     job_id := (select jobid from cron.job where jobname = '<nome_do_job>'),
     active := true
   );
   ```
2. Se a falha for provocada por erro interno na procedure (ex: `fora_da_janela`, violação de FK, deadlock transitório), analisar o `return_message` e corrigir o registro inconsistente ou a procedure através de nova migração corretiva.
3. Para reexecutar imediatamente em homologação/produção e aferir o retorno (**atenção: operação que altera estado** ao fechar vagas e turnos expirados):
   ```sql
   -- [DONO] Execução pontual controlada (altera estado no banco; somente via service_role/postgres):
   select privado.fechar_turnos_e_vagas();
   ```

### Quem Decide / Quem Age
- **Diagnóstico:** Engenharia de Backend.
- **Reativação de jobs ou aplicação de patches em produção:** **`[DONO]`**.

---

## 4. Exclusão de Conta que Falhou no Meio (Híbrida: Anonimizada no Banco, Credencial Viva no Auth)

### Sintomas
- Usuário clica em "Excluir conta" nas configurações do app (RF19, LGPD Art. 18 VI).
- O app exibe o alerta: *"Não foi possível concluir a exclusão da conta. Tente novamente."* (status HTTP 502 devolvido pela Edge Function `excluir-conta`).
- Se o usuário fecha o aplicativo, ao reabri-lo recebe erro `401 nao_autenticado` e não consegue mais acessar a tela de exclusão.
- Se tenta criar uma nova conta usando o mesmo e-mail, o cadastro falha porque a credencial no Supabase Auth (`auth.users`) continua ocupando o e-mail.

### Causa Raiz
Até a versão de dezembro de 2026, a `excluir-conta` confirmava a anonimização no banco e só depois apagava o login pela Admin API. Se essa segunda chamada demorasse ou falhasse, a pessoa via `502` com a conta já anonimizada e o login vivo.

Desde então, os dados (`privado.excluir_conta`) e o login (`auth.users`) saem na mesma transação, dentro de um prazo único de 10 s: erro quer dizer conta intacta. Sobra um caso que o servidor não elimina: a transação foi confirmada e a resposta se perdeu no caminho. Aí a conta saiu **inteira**, e o pedido aparece `concluido`. O estado híbrido abaixo só existe em conta excluída pela versão antiga.

### Diagnóstico (Somente Leitura)
1. **Identificar contas anonimizadas com registro de pedido em `public.pedido_de_exclusao`:**
   ```sql
   select u.id as usuario_id,
          u.estado,
          u.nome,
          p.id as pedido_id,
          p.pedido_em,
          p.estado as estado_pedido,
          p.tentativas,
          p.concluido_em
     from public.usuario u
     join public.pedido_de_exclusao p on p.usuario_id = u.id
    where u.estado = 'anonimizada'
      and p.concluido_em is not null
    order by p.concluido_em desc
    limit 10;
   ```

2. **Cruzar com a tabela de credenciais do Auth (`auth.users`) para confirmar o estado híbrido (e-mail mascarado por proteção de dados):**
   ```sql
   select a.id,
          left(a.email, 3) || '***' as email_mascarado,
          a.created_at,
          u.estado as estado_usuario_banco,
          u.nome as nome_usuario_banco
     from auth.users a
     join public.usuario u on u.id = a.id
    where u.estado = 'anonimizada';
   ```
   *Se retornar linhas:* A credencial continua existindo no Auth mesmo com o perfil já anonimizado no Postgres.

### Mitigação
1. **Remoção Administrativa Direta da Credencial no Auth:**
   Como a Edge Function `excluir-conta` valida o token do usuário titular em `/auth/v1/user` (recusando chaves `service_role` com `401 nao_autenticado`), a intervenção administrativa deve acionar diretamente a Admin API do Supabase Auth. A chave de serviço deve ser lida exclusivamente de variáveis de ambiente para evitar exposição no histórico do terminal:
   ```bash
   # [DONO] Remoção definitiva da credencial presa no Auth:
   curl -X DELETE "${SUPABASE_URL}/auth/v1/admin/users/${USUARIO_ID}" \
     -H "Authorization: Bearer ${SUPABASE_SERVICE_ROLE_KEY}" \
     -H "apikey: ${SUPABASE_SERVICE_ROLE_KEY}"
   ```

2. **Decisão Arquitetural Estrutural de Produto:**
   - **Opção A (Reativa):** Aceitar o tratamento reativo via suporte técnico quando um titular reportar dificuldade de recadastro, efetuando a remoção manual acima na Admin API.
   - **Opção B (Automática via Job):** Evoluir a rotina `privado.contas_auth_orfas` (consumida pela Edge Function `limpar-contas-orfas`) para incluir contas com `estado = 'anonimizada'` há mais de 24h na lista de credenciais a serem purgadas automaticamente no Supabase Auth (hoje a rotina só varre credenciais sem correspondência em `public.usuario`).

### Quem Decide / Quem Age
- **`[DONO]` exclusivamente.** Envolve exclusão direta de credenciais em produção e definição da política automática de purga de contas híbridas.

---

## 5. CI Vermelha por pgTAP / Plano de Consulta / Contrato

### Sintomas
- Pull Request aberto contra `develop` ou commit bloqueado com jobs reprovados no GitHub Actions.
- Portões automatizados do workflow `.github/workflows/ci.yml` falhando.

### Roteiro de Diagnóstico e Validação Local (Sem `supabase db reset`)

> [!WARNING]
> Nunca execute `supabase db reset` localmente sob restrição severa de espaço em disco no host de desenvolvimento (pouco espaço em disco) e nunca ligue o daemon Docker local caso ele esteja parado. Utilize scripts focados e verifique os logs do GitHub Actions.

#### A. Falha em `Migrações sem colisão de versão`
- **Causa comum:** Duas branches criaram migrações com o mesmo carimbo de data/hora ou um teste novo usou `now()` sem congelar `frila.agora`.
- **Scripts de conferência no repositório:**
  ```bash
  # Verifica colisão de versão e nomenclatura:
  ./scripts/teste-migracoes-sem-colisao.sh
  ./scripts/migracoes-sem-colisao.sh

  # Verifica bombas-relógio de relógio estático em testes:
  ./scripts/teste-relogio-em-testes.sh
  ./scripts/relogio-em-testes.sh
  ```
- **Correção:** Renomear o timestamp da migração mais recente ou adicionar `set local frila.agora = '...'` no início do teste pgTAP.

#### B. Falha em `O contrato acompanhou o código` ou `Contrato em dia com o Frila`
- **Causa comum:** Mudança em colunas de tabelas `public` ou parâmetros de RPCs públicas sem atualização sincronizada no `openapi.yaml`.
- **Scripts de conferência no repositório:**
  ```bash
  # Verifica se alteração de código público exigiu contrato:
  ./scripts/teste-contrato-acompanha.sh
  ./scripts/contrato-acompanha-o-codigo.sh "origin/develop"

  # Verifica paridade do espelho local com o contrato canônico:
  ./scripts/contrato-em-dia.sh
  ```
- **Correção:** Atualizar `contrato/openapi.yaml` refletindo os novos parâmetros e schemas conforme diretriz contract-first.

#### C. Falha em `Plano do caminho quente com o volume do DF`
- **Causa comum:** Introdução de `Seq Scan` em tabelas quentes (`usuario`, `posicao`, `vaga`, `disponibilidade`) sob volume de dados representativo (350 mil linhas sintéticas do DF).
- **Scripts de conferência no repositório:**
  ```bash
  ./scripts/teste-planos-com-carga.sh
  # A execução de planos-com-carga.sh exige container de banco dedicado com carga.
  ```
- **Correção:** Revisar joins e subqueries (evitar subqueries que sofrem pull-up para Hash Join sem índice adequado) e garantir que predicados casem com índices parciais existentes.

#### D. Falha em `Migrações e pgTAP` (`mutacao.sh` ou `contrato-responde.sh`)
- **Causa comum:** Um teste pgTAP foi alterado mas não derruba o teste quando a regra de negócio/constraint é removida (teste sobrevivente à mutação) ou o schema JSON retornado pela RPC não bate com o OpenAPI.
- **Scripts de conferência no repositório:**
  ```bash
  # Validação de lint plpgsql sem achados novos:
  ./scripts/lint-conhecido.sh

  # Autoteste da linha de base de mutação:
  ./scripts/teste-mutacao-linha-de-base.sh

  # Portões de contrato (corpo e promessas):
  ./scripts/teste-contrato-responde.sh
  ./scripts/teste-contrato-promete.sh
  ```
- **Correção:** Adicionar asserções determinísticas de mutação com rollback no teste pgTAP e adequar os JSONBs retornados pelas funções ao schema oficial.

### Quem Decide / Quem Age
- **Autor do PR / Engenharia de Backend.** Correção técnica de código e testes em branches de trabalho.

---

## 6. Rollback de Migração (Migrações são Imutáveis)

### Sintomas
- Uma migração recém-aplicada em homologação (`frila-dev`) ou produção (`frila-prod`) causou quebra de contrato, erro de execução ou incompatibilidade operacional.

### Princípio Fundamental de Engenharia
No Frila, as migrações são **estritamente lineares, imutáveis e forward-only**:
1. **É terminantemente proibido:**
   - Deletar arquivos de migração já aplicados em `origin/develop` ou ambientes remotos.
   - Editar retroativamente migrações antigas (`./scripts/migracoes-imutaveis.sh` bloqueia o CI se qualquer migração comitada for alterada).
   - Executar `supabase db reset` em ambientes de homologação ou produção.
2. A integridade do histórico do banco de dados depende de linearidade absoluta registrada no catálogo `supabase_migrations.schema_migrations`.

### Procedimento Canônico de Resolução (Forward Fix)
Para reverter os efeitos de uma migração problemática, o procedimento obrigatório consiste em criar uma **nova migração corretiva linear à frente**.

> [!TIP]
> **Consulte o guia completo e checklist operacional em:**
> [`docs/TemplateMigracaoCorretivaERollback.md`](TemplateMigracaoCorretivaERollback.md) — contém padrões prontos de reversão para funções, RLS, constraints, colunas e dados, além de exemplos reais e checklist pré/pós deploy.

1. **Criar a migração corretiva:**
   ```bash
   supabase migration new desfazer_<nome_da_operacao>
   ```

2. **Escrever a instrução reversa explícita no novo arquivo:**
   - Se adicionou uma constraint incorreta:
     ```sql
     alter table public.<tabela> drop constraint <nome_da_constraint>;
     ```
   - Se adicionou uma coluna:
     ```sql
     alter table public.<tabela> drop column <nome_da_coluna>;
     ```
   - Se alterou o corpo de uma função:
     Reescrever a função para o corpo anterior conhecido com `create or replace function ...` garantindo `set search_path = ''` e privilégios intactos.

3. **Garantir os testes pgTAP correspondentes:**
   - Criar ou atualizar a suíte de teste garantindo que o estado anterior e as regras de negócio permanecem íntegros.

4. **Aplicar em homologação / produção:**
   O script de implantação remota `./scripts/aplicar-remoto.sh` recebe a referência do projeto (`<project_ref>`, por exemplo `jcobftbhbqdikratzizz` para `frila-dev`) e aplica estritamente as migrações pendentes:
   ```bash
   # [DONO] Simulação prévia das migrações que seriam aplicadas (--seco):
   ./scripts/aplicar-remoto.sh <project_ref> --seco

   # [DONO] Aplicação definitiva das migrações:
   ./scripts/aplicar-remoto.sh <project_ref>
   ```

### Quem Decide / Quem Age
- **Criação do PR corretivo:** Engenharia de Backend.
- **Aprovação do PR e execução do `aplicar-remoto.sh` em ambientes remotos:** **`[DONO]`**.

---

## 7. `/saude` Responde 503 (Sonda Externa)

### Sintomas
- O monitor externo (que não usa `pg_cron`, `pgmq` nem e-mail) avisa que `GET` ou `HEAD /functions/v1/saude` devolve `503`.
- O corpo do `GET` traz só o `status`: `atrasado` (job do `pg_cron` parado ou inativo), `degradado` (fila, `pg_net` ou SMTP) ou `indisponivel` (o banco não respondeu, ou a consulta da sonda falhou).
- O corpo público não traz nome de job, fila ou tabela de propósito (RN15). O detalhe está no log da função `saude`.

### O que a sonda vigia
- **Jobs do `pg_cron`:** `reprocessar_despacho` e `verificar_saude` (`privado.consultar_saude_cron`), mais `processar_fila_email` e, só com a coleta de registro de acesso ligada, `consumir_registro_acesso` (`privado.consultar_saude_operacional`). Job inativo, sem sucesso no histórico ou com o último sucesso além da tolerância derruba a sonda.
- **Filas:** mensagem mais velha de `pgmq.q_email` ou `pgmq.q_despacho` com mais de 15 minutos.
- **`pg_net`:** 3 ou mais falhas de transporte (timeout, erro ou 5xx) em `net._http_response` nos últimos 15 minutos. Se a tabela não for legível, a sonda NÃO adoece e o log traz `transporte_legivel: false`.
- **SMTP:** uma ou mais linhas em `privado.falha_execucao` com origem `enviar_email` nos últimos 30 minutos. A `enviar-email` grava essa linha quando arquiva um pedido que não saiu (falha definitiva, ou teto de leituras estourado), antes só havia o arquivamento.

### Diagnóstico (Somente Leitura)
1. **Ler o log da função `saude`** e procurar a linha JSON com `"evento":"saude_operacional_degradada"`. Os campos são `entrega_idade_segundos`, `entrega_ativo`, `registro_idade_segundos`, `registro_ativo`, `fila_idade_segundos`, `transporte_falhas`, `transporte_legivel` e `entrega_falhas`.
2. **Ver o mesmo estado no banco** (`service_role`):
   ```sql
   select * from privado.consultar_saude_operacional();
   select * from privado.consultar_saude_cron();
   ```
3. **Se `entrega_falhas > 0`:** ver os códigos (nunca há destinatário nem texto de erro):
   ```sql
   select codigo, count(*), max(criada_em)
     from privado.falha_execucao
    where origem = 'enviar_email' and criada_em > now() - interval '30 minutes'
    group by codigo order by 3 desc;
   ```
   `falha_de_autenticacao` e `falha_de_conexao` apontam para o SMTP (credencial, host, porta). `smtp_5xx` na caixa da equipe aponta para a caixa de destino. O restante do roteiro de e-mail está na seção 2.
4. **Se a idade de um job estiver alta ou o job estiver inativo:** seguir a seção 3.

### Mitigação
- A sonda volta a `200` sozinha quando o sinal sai da janela. Falha de SMTP leva até 30 minutos para sair; religar um job leva até a tolerância dele (10 minutos).
- Não há ação de mitigação nesta seção: corrigir a causa pela seção 2 ou 3.

### Quem Decide / Quem Age
- **Leitura de log e diagnóstico:** Engenharia de Backend.
- **Correção de SMTP e reativação de job em produção:** **`[DONO]`**.
