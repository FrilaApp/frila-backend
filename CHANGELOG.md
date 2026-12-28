# Changelog

Todas as alterações notáveis neste projeto serão documentadas neste arquivo.

O formato é baseado em [Keep a Changelog](https://keepachangelog.com/pt-BR/1.1.0/),
e este projeto adere ao [Versionamento Semântico](https://semver.org/lang/pt-BR/).

## [Não lançado]

> **Rascunho das notas da próxima tag de backend.** Ainda não é uma versão publicada: não há tag nem data, e o número (provável **1.2.0** — muitas funções novas, sem quebra para os apps já publicados) é decisão do empacotamento. Consolidado da `develop` desde a `backend-v1.1.1`: **497 commits**, **181 migrações novas** e **177 suítes pgTAP novas**, com o espelho do contrato indo de **0.2.50 a 0.2.138**. As frentes que dominam são **login e identidade** (entrada por CPF/CNPJ, senha e login social Apple/Google, com confirmação de dispositivo por OTP), **denúncia e moderação de conteúdo**, **LGPD** (exclusão como anonimização, retenção e expurgo em várias frentes) e **chamada direta** (profissional chamado por nome, inclusive no navegador).

### Adicionado
- **Login e identidade (várias PRs, contrato na faixa 0.2.9x–0.2.13x):** entrada por **CPF/CNPJ** com documento indexado e normalizado, inclusive **CNPJ alfanumérico/MEI** (#722, #725, #726); **login social Apple e Google** por Edge Function em Deno, com escolha de conta a cada login do Google e aviso por e-mail ao vincular nova identidade (#721, #727, #728, #729); **confirmação de dispositivo por OTP**, definição e troca de senha e revogação de dispositivos (Edge Functions `confirmar-dispositivo-otp`, `reenviar-dispositivo-otp`, `definir-senha`, `revogar-dispositivos`; #799).
- **Denúncia e moderação de conteúdo:** a equipe **encerra uma denúncia analisada** (#818); prazo único por tipo de denúncia alimentando alerta, fila de plantão e console (#616, #618); **assunto neutro** no e-mail a quem denuncia (#830); a **falta de quem desistiu fica suspensa** enquanto a denúncia é analisada (#789).
- **Chamada direta:** chamada direta **no navegador** e **código de chegada no Android** (#787); aviso à casa quando **ninguém vê a vaga direta** de quem saiu (#791); o painel da casa monta o cartão de cada pessoa **uma vez por chamada** (#832).
- **Exportação e portabilidade (LGPD):** exportação dos próprios dados e dos turnos por Edge Function, incluindo **aparelhos lembrados e pedidos de confirmação** (#776); Auth fora do ar responde **502**, não 401 que deslogaria a pessoa (#692, #694).
- **Web/painel:** lista de **membros do estabelecimento** só para o administrador e `vaga_publica` mostrando o nome só de casa com CNPJ e vaga aberta (#549, #552); página semanal de números, sem contas de teste (#813).

### Alterado
- **Espelho do contrato de 0.2.50 a 0.2.138** (`contrato/openapi.yaml`, com a soma regravada a cada passo). Mudanças compatíveis com os apps já publicados; superfície que quebraria app antigo entraria como operação `_v2`.
- **Verificação progressiva de identidade (RN14) recuada para dormente:** a Edge Function `enviar-documento-verificacao` foi retirada (#578, #580) e a sobra da verificação saiu do servidor (#820). A estrutura permanece desligada.
- **A moderação de fotos nasce parada e só é religada por decisão humana, com teste do provedor** (#751, #752).
- **A API expõe só o schema `public`** (#839); textos de apoio atualizados: quadro do Trello, entrada por senha, frase de pagamento e chat (#777).

### Corrigido
- **Exclusão de conta mais robusta:** conclui dentro de um prazo único de 10 s (#775); conclui o pedido mesmo quando não há nada a anonimizar (#743); **revoga o Entrar com a Apple** ao excluir, inclusive em segundo plano e depois do teto da resposta (#732, #741, #780).
- **`exportar-turnos`/`exportar-meus-dados`:** recusa hora 24 com `422 campo_invalido` (#691) e trata o Auth fora do ar como 502 (#692, #694).
- **Conclui a troca de senha quando a resposta do Auth se perde** (#799); o aviso de vínculo social não presume que a conta tem senha (#727).

### Segurança e LGPD
- **Exclusão é anonimização, em várias frentes novas:** anonimização da **casa PF sem membros após 15 dias**, com backfill das órfãs anteriores (#769, #771; ver `docs/operacao/apagamento-de-estabelecimento.md`); apaga **registros de aparelho vencidos** sem reativar sessão; a **marca de sessão confirmada sai com a sessão** (#819, #836); guarda da apuração e inventário de leituras do registro de acesso sob a rotina diária de retenção.
- **Endereço e ponto do turno:** guarda-se o endereço só do turno que aconteceu (#833) e o **ponto sai do mapa junto com o endereço** da vaga (#795).

### Operação
- **Jobs novos no `pg_cron`** para as frentes de LGPD e chamada direta: limpeza de contas órfãs, expurgo de mídia, e expiração/lembrete de chamadas diretas.
- **Roteiros e voltas** acompanham cada migração destrutiva, em duas fases quando preciso.

### Testes e CI
- **177 suítes pgTAP novas** acompanham as migrações; a CI roda também os **testes Deno que precisam de banco** (#778).
- **A suíte para os agendamentos enquanto roda** (nenhum disparo de `pg_cron` durante a bateria) (#827); a Entrega e o ensaio de restauração **reservam as portas** do Supabase local (#823, #834); a mutação completa roda em até 6 fatias por vez (#781).

## [1.1.1] - 2026-11-05

Release de correção e de estrutura, consolidada do tronco `develop` em `78a03f3`. São **40 commits** desde a `backend-v1.1.0`, com **7 migrações novas** e **6 suítes pgTAP novas**. Duas frentes dominam: a estrutura da verificação progressiva de identidade (RN14), que nasce completa no banco mas **desligada** por falta de parecer jurídico, e o envio de push no `frila-prod`, que **não acontecia** porque nenhum job chamava a Edge Function.

> **Nota de operação.** Antes de publicar esta versão no `frila-prod`, dois segredos novos precisam existir no Vault: `documento_pepper` e `storage_jwt_secret`. Sem eles, as funções de verificação de identidade recusam com `pepper_ausente` e `segredo_ausente` — recusa por desenho, para não gravar hash inútil nem emitir URL que o Storage rejeita. Nenhuma operação existente depende deles. **Não vale mais desde 19/11/2026:** a verificação de identidade não será feita, e `storage_jwt_secret` não deve ser criado (`docs/VerificacaoDeIdentidade.md`, seção 6).

### Adicionado
- **Estrutura da verificação progressiva de identidade (RN14, cartão `aEqry9vB`, PR #398):**
  - `supabase/migrations/20261104110000_verificacao_identidade.sql`: enum `public.status_verificacao` (`nao_exigida`, `pendente`, `em_analise`, `aprovada`, `rejeitada`), tabela `privado.verificacao_identidade` com RLS habilitado e sem política, coluna `identidade_verificada boolean not null default false` em `public.profissional` (o selo do nível 3), bucket privado `documentos-identidade` e a fila `pgmq` `expurgo_midia`.
  - Número do documento guardado **só** como HMAC-SHA256 com *pepper* do Vault (`privado.documento_hmac`): CPF tem 11 dígitos, e hash sem segredo nesse espaço é invertível por força bruta. Deduplicação por índice parcial sobre o aprovado, não sobre a tentativa — barrar no envio diria a um fraudador qual documento já está em uso.
  - **Expurgo de mídia em duas fases** (`privado.expurgar_midias_verificacao_identidade` e `privado.confirmar_expurgo_midia`): apagar a linha de `storage.objects` não apaga o byte no Storage, então o banco enfileira e quem remove é a Edge Function, que confirma depois. Reenfileira a cada 24 h sem confirmação e, da quinta tentativa em diante, registra em `privado.falha_execucao` — mídia vencida que não sai do bucket deixa de ser silêncio.
  - `privado.executar_retencao_diaria()` passa a enfileirar o expurgo, sem job novo.
- **As três RPCs da verificação de identidade (cartão `86CC7PW3`, PR #402, contrato 0.2.50):**
  - `supabase/migrations/20261104130000_rpcs_verificacao_identidade_rn14.sql`: `public.minha_identidade_status()`, `public.solicitar_upload_verificacao(text)` e `public.confirmar_envio_verificacao()`.
  - A URL assinada de upload é emitida em SQL, válida por 2 h, no formato que o Storage aceita (cabeçalho `{"alg":"HS256"}` e carga `{url, upsert, scope, iat, exp}` em HMAC-SHA256 com o segredo do projeto). O contrato não expõe `documento_hmac`, caminho de arquivo nem score.
  - Recusas estáveis: `409 verificacao_indisponivel` (com `details` `em_analise`, `aprovada` ou `sem_envio_solicitado`), `422 evidencia_incompleta` nomeando a parte que falta, `422 campo_invalido` para documento fora de `rg`/`cnh`, `403 sem_permissao` para quem não é profissional e `401` para conta anonimizada. **Conta suspensa passa**: é ela que precisa enviar documento na apuração (RN13).
- **Envio automático de push no `frila-prod` (cartão `hQDlvpHi`, PR #405):**
  - `supabase/migrations/20261104140200_disparar_push_agendador.sql`: `privado.disparar_push()`, gatilho pós-insert e job `pg_cron` de um minuto. Medido no Prod: `cron.job` não tinha job nenhum chamando `enviar-push`, e as notificações ficavam em `pendente` para sempre.
  - `supabase/migrations/20261104140100_expirar_notificacoes_pendentes_legadas.sql`: retira da fila as pendentes antigas (54 medidas no Prod) antes de o job ligar, para a plataforma não despejar de uma vez avisos de eventos que já passaram.

### Corrigido
- **`privado.despachar_vaga` realinhada com o repositório (PR #397):** a definição no `frila-prod` havia divergido do arquivo; `supabase/migrations/20261104100000_realinha_despachar_vaga_prod.sql` recoloca a versão do repositório, com a suíte `792_despachar_vaga_com_rodada.sql` cravando o comportamento.
- **`privado.reivindicar_lote_push` devolve a `proxima_tentativa_em` de antes da reivindicação (PR #405):** a `20261018050000` avança o campo em 5 minutos como *lease* e devolvia o valor novo; a Edge Function `enviar-push`, que pula item com `proxima_tentativa_em` no futuro, descartava o próprio lote que acabara de reivindicar.
- **`enviar-push` processa o lote reivindicado e pede entrega imediata (PR #405):** cabeçalhos APNs de `alert` corrigidos.
- **`privado.executar_retencao_diaria()` voltou a purgar a telemetria de app:** a reprodução da função na migração da verificação de identidade partiu da definição original em vez da mais recente e apagou a chamada a `privado.limpar_eventos_app(90)`. A telemetria pararia de ser purgada em silêncio, com a rotina continuando a responder "ok"; o pgTAP `721` reprovou.
- **RLS habilitado em `privado.verificacao_identidade`:** a tabela nasceu sem `relrowsecurity` e quebrou o invariante de 100 % do schema `privado` (testes `738` e `785`).

### Alterado
- **`public.contato_do_turno` marcada como deprecada no catálogo (issue #396, PR #399, contrato 0.2.49):** decisão de produto de 04/11/2026 — o contato não é trocado pelo app, o que sobrescreve a US13 e a RN10 e deixa a RN15 sem objeto. **Nenhum comportamento muda nesta versão:** a função segue respondendo para os apps já publicados, e `candidatar`, `escolher_candidato` e `meus_turnos` continuam entregando `contato` e `contato_visivel_ate`. Parar de entregá-los exige versão própria do contrato e corte por versão mínima de app, porque o app na loja ainda decodifica os dois como obrigatórios.
- **Espelho do contrato nas versões 0.2.49 e 0.2.50** (`contrato/openapi.yaml`), com a soma regravada.
- **Ferramentas legadas da Bancada removidas do backend (PR #401).**

### Documentação
- **Diretrizes operacionais do time, versão 4 (PR #400):** `AGENTS.md` passa a ser a fonte das regras e o `CLAUDE.md` fica enxuto.
- **`docs/VerificacaoDeIdentidade.md` (PR #398):** o que existe e o que não existe, os prazos de retenção, a ordem do expurgo em duas fases e as consultas de mídia vencida que não saiu do bucket.

### Testes
- **Novas suítes pgTAP:** `151_contato_do_turno_deprecada.sql` (9 asserções, com arame de tropeço sobre a compatibilidade da 0.2.49), `792_despachar_vaga_com_rodada.sql`, `793_verificacao_identidade.sql` (59), `794_rpcs_verificacao_identidade.sql` (43), `795_expirar_notificacoes_legadas.sql` e `796_disparar_push.sql`.
- **Censo e matriz atualizados:** `735_rpc_blindagem_global_catalogo.sql` (51 rotinas em `public`, 48 `SECURITY DEFINER`, 47 expostas a `authenticated`) e `786_matriz_autorizacao_papeis_rpc.sql` (47 RPCs e 196 asserções, com as três operações novas em todos os quatro papéis).
- **Portões de contrato sincronizados:** as três operações entram em `VIGIADAS` com os dez pares de recusa que o contrato promete, com cenário real em `scripts/contrato-respostas.sql`; as fixturas sintéticas de `teste-contrato-responde.sh` e `teste-contrato-promete.sh` acompanham.
- **Bomba-relógio de modo seleção desarmada em `480`, `481` e `630`:** `publicar_vaga` não passa `publicado_em` no insert, a coluna cai no `default now()` e ignora o `frila.agora` dos testes; o `check selecao_com_antecedencia` passou a reprovar os três arquivos a partir das 20:00 UTC de 04/11, sem ninguém ter mudado código. Os testes passam a fixar o default dentro da própria transação. **A correção definitiva é `publicar_vaga` passar `privado.agora()`**, e segue pendente.

### Pendente para a próxima versão
- Segredos `documento_pepper` e `storage_jwt_secret` no Vault de cada ambiente.
- Edge Function que apaga a mídia no Storage e confirma o expurgo: sem ela o ciclo da RN14 não fecha, e nenhuma mídia deve ser enviada ao bucket.
- Pareceres jurídicos que o contrato 0.2.50 registra como abertos (conservação do `documento_hmac` após pedido de eliminação, RIPD da biometria, cláusulas do DPA do fornecedor).
- `publicar_vaga` passando `privado.agora()` em `publicado_em`.

## [1.1.0] - 2026-11-02

Versão base do backend consolidada a partir do tronco `develop` para a release em produção (`frila-prod`).

> **Nota sobre o histórico:** Este changelog documenta os principais marcos consolidados das frentes de trabalho. Cerca de 200 pull requests foram integrados na `develop` desde a versão 1.0.0 de 04/10/2026. Entre as evoluções operacionais não detalhadas individualmente neste arquivo destacam-se: as 4 migrações DDL posteriores à 1.0.0 (`20261018050000` SKIP LOCKED em push no PR #295, `20261020100000` alerta em demonstração no PR #309, `20261020150000` semeadura de revisão no PR #311 e `20261020180000` retenção de falhas no PR #185), push FCM data-only para Android e APNs alert para iOS (RN15, PR #320), núcleo compartilhado de autenticação em tempo constante (PR #319), supressão de mensagens brutas de banco em `tratarErroBanco` (PR #318), sanitização de cabeçalhos SMTP contra injeção CRLF (PR #317 / PR #326), rate limit em demonstração (PR #349) e atualização da caixa de suporte para `suporte@frilabr.com` (PR #339). Para o histórico completo e detalhado de commits e PRs, consulte o `git log origin/develop`.

### Corrigido
- **Sanitização de caracteres fora do charset WinAnsi no gerador de PDF de turnos (PR #229):**
  - `supabase/functions/exportar-turnos/index.ts`: sanitiza caracteres não suportados pela fonte Helvetica em WinAnsi substituindo-os por '?', preservando acentuação pt-BR, aspas curvas e travessões; adiciona `try/catch` no handler em volta de `gerarPdf` retornando envelope de erro 500 estruturado em vez de falha não tratada.

### Documentação
- **Guia de padrões, boas práticas e armadilhas de testes pgTAP e banco (PR #226):**
  - `docs/TESTES-PGTAP-PADROES.md`: consolida diretrizes para isolamento de container compartilhado local vs CI, `plan(N)` com rollback, padrão de claims JWT em JSON (`request.jwt.claims`), precondição de `privado.ambiente (eh_teste = true)` e fixação de `frila.agora` antes dos dados, validação de `search_path=""` no catálogo, campos `termos_versao` e `termos_aceite_em` NOT NULL em `public.usuario`, e mitigação de testes falso-verde.
- **Refinamento do runbook operacional de incidentes e diagnóstico (PR #233):**
  - `docs/RUNBOOK-INCIDENTES.md`: refinamento de queries de diagnóstico somente-leitura para filas de despacho e e-mail, procedimentos de mitigação, mascaramento de e-mails em relatórios de auditoria e diretrizes de escalonamento operacional.

### Testes
- **Caracterização de resiliência e mascaramento de lote na Edge Function `despachar` (PR #220):**
  - `supabase/functions/despachar/index_test.ts`: valida resiliência contra indisponibilidade do banco/pgmq e documenta o comportamento atual de retorno HTTP 200 com array de status parciais em falhas de lote.
- **Resiliência a 429 e remoção de lote sem truncamento em `limpar-contas-orfas` (PR #221):**
  - `supabase/functions/limpar-contas-orfas/index_test.ts`: prova que lote de 65 contas não é truncado no laço de exclusão e que resposta 429 da Admin API é registrada em `erros_remocao` sem abortar o restante do lote.
- **Borda estrita de 60 dias no job pg_cron `limpar_dispositivos_inativos` (PR #222):**
  - `supabase/tests/702_cron_limpar_dispositivos_inativos.sql`: valida o registro do job no catálogo `cron.job` e afere a borda estrita no segundo de `privado.limpar_dispositivos_inativos()` com `frila.agora` determinístico (60d 00h 00s preservado vs 60d 00h 01s purgado).
- **Resiliência a chave privada corrompida e PEM inválido em `enviar-push` (PR #223):**
  - `supabase/functions/enviar-push/index_test.ts`: valida resposta 500 estruturada sem vazamento de chave privada no corpo da resposta durante falha de importação de credencial do Firebase (FCM).
- **Caracterização de falhas de WinAnsi com emojis e unicode em `exportar-turnos` (PR #224):**
  - `supabase/functions/exportar-turnos/index_test.ts`: caracteriza a recusa de caracteres fora de WinAnsi pelo `pdf-lib` em relatórios PDF de turnos.
- **Rejeição de probe SQL na Edge Function `saude` (PR #225):**
  - `supabase/functions/saude/index_test.ts`: exercita recusa de conexão do probe contra `127.0.0.1:1` e valida retorno HTTP 503 com envelope de erro fixo.
- **Tratamento de TimeoutError no banco e ausência de dados pessoais em `console.error` em `exportar-meus-dados` (PR #227):**
  - `supabase/functions/exportar-meus-dados/index_test.ts`: falha do banco (57014/TimeoutError) vira 500 erro_interno com log só da constante, sem PII nem texto do Postgres no console.error; e 255 linhas mockadas nas coleções LGPD saem sem truncar com Cache-Control: no-store.
- **Espionagem de `console.error` provando ausência de vazamento de chave privada em `enviar-push` (PR #228):**
  - `supabase/functions/enviar-push/index_test.ts`: prova via espião que `console.error` não imprime a chave privada nem trechos do PEM durante falha de importação da conta de serviço Google (FCM).
- **Varredura sem limite e carência de 24h em `privado.contas_auth_orfas` (PR #230):**
  - `supabase/tests/703_contas_auth_orfas.sql`: prova que `privado.contas_auth_orfas` devolve contas de `auth.users` sem linha em `public.usuario` sem LIMIT (65 contas testadas), respeita a carência de 24h e não devolve contas anonimizadas que possuem registro em `usuario`.
- **Classificação de erro de transporte SMTP e política de fila em `enviar-email` (PR #231):**
  - `supabase/functions/enviar-email/index_test.ts`: valida classificação do erro de transporte como `falha_de_conexao` via mock de envio e a política de reencaminhamento para fila.
- **Cobertura pgTAP do trigger `usuario_perfil_imutavel` (RN25) em `public.usuario` (PR #232):**
  - `supabase/tests/704_trg_usuario_perfil_imutavel.sql` (14 asserções, `plan(14)`): valida impedimento de alteração de perfil entre profissional e contratante com erro 23514 e search_path vazio.
- **Cobertura pgTAP do trigger `despacho_imutavel` (RNF13, RN23, RF25) em `public.despacho` (PR #234):**
  - `supabase/tests/705_trg_despacho_imutavel.sql` (19 asserções, `plan(19)`): prova imutabilidade de colunas de despacho, regra de repontamento único de `notificacao_id` e bypass sob `privado.retencao = 'on'`.
- **Cobertura pgTAP do trigger `pedido_de_exclusao_concluido` (RF25) em `public.usuario` (PR #235):**
  - `supabase/tests/707_trg_pedido_de_exclusao_concluido.sql` (20 asserções, `plan(20)`): valida que a anonimização de usuário transita seu `pedido_de_exclusao` pendente para o estado `concluido` com `concluido_em` preenchido.
- **Cobertura pgTAP do trigger `turno_verificacao_nunca_em_posicao_cancelada` (RN22, RN07) em `public.turno` (PR #236):**
  - `supabase/tests/706_trg_turno_verificacao_nunca_em_posicao_cancelada.sql` (13 asserções, `plan(13)`): valida bloqueio de verificação em posições canceladas com erro 409, idempotência e descarte de colunas vizinhas.
- **Cobertura pgTAP do trigger `vaga_fechada_expira_candidaturas` (D3, RN24) em `public.vaga` (PR #237):**
  - `supabase/tests/708_trg_vaga_fechada_expira_candidaturas.sql` (17 asserções, `plan(17)`): valida expiração de candidaturas pendentes na transição da vaga para `cancelada` ou `encerrada`.
- **Cobertura pgTAP dos 6 triggers de auditoria de ciclo (RNF13) (PR #238):**
  - `supabase/tests/711_trg_auditoria_ciclo.sql` (38 asserções, `plan(38)`): valida existência no catálogo dos 6 gatilhos de auditoria de ciclo (`vaga_auditoria`, `posicao_auditoria`, `candidatura_auditoria`, `turno_auditoria`, `avaliacao_auditoria`, `ocorrencia_auditoria`) e o disparo dos cinco com estado/nascimento (avaliacao_auditoria só no catálogo).
- **Cobertura pgTAP do trigger `posicao_reaberta_abre_rodada` (RN05, RN12, RN22, RN23) em `public.posicao` (PR #239):**
  - `supabase/tests/709_trg_posicao_reaberta_abre_rodada.sql` (20 asserções, `plan(20)`): valida incremento em `vaga.rodada_despacho` após inserção de posição com `reaberta_por_atraso_de` preenchido, e ausência de disparo em posições comuns.
- **Cobertura pgTAP do trigger `vaga_horario_sincroniza` (RN21) em `public.vaga` (PR #240):**
  - `supabase/tests/710_trg_vaga_horario_sincroniza.sql` (20 asserções, `plan(20)`): valida sincronização atômica de horários de início e fim entre vaga e posições abertas.

### Adicionado
- **Suíte de privilégios mínimos nas tabelas do schema `privado` (Defesa em profundidade):**
  - Teste pgTAP `supabase/tests/681_privilegios_tabelas_privado.sql` (35/35 asserções) cobrindo a recomendação da auditoria de segurança da develop (16/10, Oráculo).
  - Garante que nem `authenticated`, nem `anon`, nem `public` possuem privilégios de dados (`SELECT`, `INSERT`, `UPDATE`, `DELETE`) ou DDL/manutenção (`REFERENCES`, `TRIGGER`, `TRUNCATE`, `MAINTAIN`) em qualquer relação de `privado` (tabelas, visões e tabelas estrangeiras), incluindo validação estrita por coluna via `has_any_column_privilege`.
  - Garante ausência de privilégios (`USAGE`, `SELECT`, `UPDATE`) em sequências de `privado`.
  - Confere a existência efetiva das 9 tabelas sem RLS (`ambiente`, `auditoria_ciclo`, `conta_equipe`, `divergencia_reputacao`, `parametro_notificacao`, `termo_bloqueado`, `texto_da_vaga_ocultado`, `tipo_no_teto`, `vaga_ocultada`) e sua vedação total contra acessos de `authenticated`.
  - Assegura que `authenticated` possui apenas `USAGE` em `privado` (necessário para RPCs/tipos) sem `CREATE`, que `anon`/`public` não possuem `USAGE` nem `CREATE`, que tabelas futuras não herdam privilégios indevidos e que qualquer concessão acidental (em nível de tabela ou coluna) quebra o teste imediatamente.
- **Suíte de paridade exaustiva de `privado.elegiveis` (RNF11, RNF12):**
  - Teste pgTAP `supabase/tests/680_elegiveis_paridade_e_comportamento.sql` comprovando a equivalência estrita de elegíveis (10/10 asserções cobrindo 100% das vagas cadastradas, fixtures de demonstração e `excluir_conta`).
  - Documentação técnica e comprovação experimental refutando a Recomendação 1 do relatório #195: a reordenação interna da CTE sofre *subquery pull-up* pelo planejador PostgreSQL, gerando plano físico idêntico ao canônico, enquanto a extração de `usuario` para a consulta externa dispara varredura sequencial em `disponibilidade` e `usuario`.

### Modificado
- **Espelho do contrato 0.2.44 do frila-docs (PR frila-docs#92):**
  - Documentação das recusas nas operações de presença (`fazer_checkin`, `confirmar_checkin_manual` e `fazer_checkout`): `422 registro_no_futuro` (relógio do aparelho adiantado mais de 2 min), `422 fora_da_janela` (fora do intervalo de 60 min antes do início até o fim previsto do turno, com isenção para a conta de revisão da App Store conforme diretriz 2.1) e `409 checkin_pendente` (tentativa de confirmar manual ou dar check-out em turno sem check-in realizado).
  - Atualização dos arquivos `contrato/openapi.yaml` e `contrato/openapi.yaml.sha256`.
- **Espelho do contrato 0.2.43 do frila-docs (PR frila-docs#89):**
  - Alinhamento da documentação de `contestarSuspensao` e `pedirRevisaoDespacho`: o relato das contestações não passa pelo filtro de termos da diretriz 1.2 (decisão J1=B, migração `20261013110000`).
  - Atualização dos arquivos `contrato/openapi.yaml` e `contrato/openapi.yaml.sha256`.
- **Espelho do contrato 0.2.42 do frila-docs (PR frila-docs#88):**
  - Documentação do comportamento de bloqueio mútuo no modo seleção para `candidatosDaVaga` (ocultação de profissionais bloqueados) e `escolherCandidato` (recusa `403 sem_permissao` sem `details` indistinguível de inexistente e com precedência sobre `409`).
  - Atualização dos arquivos `contrato/openapi.yaml` e `contrato/openapi.yaml.sha256`.

### Documentação
- **Auditoria de consistência e saneamento de deriva do backend (`docs/ESTADO.md`, PR #213):**
  - Alinhamento de métricas e contratos com a `develop` em 16/10: contrato atualizado para 0.2.43 com sha256 (`acb687f...`) e tamanho conferidos, 107 migrações sem colisão, contagem de regras pgTAP atualizada para 2.980 asserções verdes e imunização de relógio.
- **Medição de triggers e decisão sobre índices parciais em `fechar_turnos_e_vagas` (P3, carga 2x):**
  - Aferição empírica com `EXPLAIN (ANALYZE, BUFFERS)` dos comandos `UPDATE public.posicao` e `UPDATE public.vaga` na carga 2x do DF (40.000 vagas/posições, 2.000 expiradas): medição a 2x demonstra que 79% a 88% do tempo total decorre de gatilhos por linha (`audita_ciclo`, `vaga_fechada_expira_candidaturas`, `posicao_recalcula_comparecimento` e FKs), sendo consistente com a hipótese para o resíduo a 10x (26,6 µs/posição a 2x contra 28,7 µs a 10x).
  - Avaliação experimental indicando que índices parciais em `fim_em` reduzem a leitura mas não justificam o acréscimo no schema (ganho ≤ 3,1 ms por rodada; custo de escrita não medido; diferenças no tempo total não distinguíveis entre execuções únicas).
  - Seção 3.4 e Recomendação 3 atualizadas em `docs/historico/carga-10x.md`.
- **Relatório de desempenho e planos sob carga em escala 10x do DF (RNF11, RNF12):**
  - Aferição do comportamento sob volume de 1,3 milhão de usuários, 1 milhão de profissionais, 200 mil vagas e 2 milhões de disponibilidades no DF.
  - Parametrização dinâmica do gerador de carga (`supabase/tests/carga/gerar_df.sql` via `frila.carga_escala`) e do portão (`scripts/planos-com-carga.sh --escala <N>`), preservando o padrão 1x da CI.
  - Mapeamento detalhado de planos `EXPLAIN (ANALYZE, BUFFERS)` e identificação de gargalos de escalabilidade em `privado.elegiveis` (varredura de 1,3M de linhas em `usuario`), `public.vagas_abertas` (filtro de data pós-GiST) e `privado.fechar_turnos_e_vagas` (ausência de índices em `fim_em` para posições e vagas expiradas).
  - Recomendações técnicas documentadas em `docs/historico/carga-10x.md` para futuros PRs dedicados de otimização e índices com pgTAP.

### Testes
- **Cobertura de ativação automática de RLS (`ensure_rls` e `public.rls_auto_enable`, RNF11, PR #202):**
  - Teste pgTAP `supabase/tests/690_rls_auto_enable.sql` cobrindo a lacuna #1 do mapa pgTAP (10 asserções).
  - Validação de existência, linguagem e `SECURITY DEFINER` de `public.rls_auto_enable()` e revogação de `EXECUTE` para `anon` e `authenticated`.
  - Validação do event trigger `ensure_rls` em `ddl_command_end` e comprovação de que `CREATE TABLE` e `CREATE TABLE AS` ativam automaticamente `relrowsecurity = true` nas novas tabelas criadas no schema `public`.
  - Comprovação de não interferência em tabelas temporárias (`pg_temp`).
- **Cobertura pgTAP da trilha de auditoria (`privado.auditoria_do_periodo`, RNF13, RF22, RN15, PR #203):**
  - Teste pgTAP `supabase/tests/691_auditoria_do_periodo.sql` (12 asserções) cobrindo a lacuna #2 do mapa pgTAP.
  - Validação de ordenação cronológica estrita por `(em, id)` comprovada com registros out-of-order gerados via `OVERRIDING SYSTEM VALUE` e fuso horário fixado deterministicamente (`set local timezone = 'UTC'`).
  - Prova do intervalo semiaberto `[de, ate)` com inclusão exata do marco inicial e exclusão do marco final.
- **Cobertura pgTAP do disparo de despacho assíncrono (`trg_despacho_enfileirado` e `privado.trg_disparar_despacho`, RNF03, RF18, PR #204):**
  - Teste pgTAP `supabase/tests/692_trg_disparar_despacho.sql` (11 asserções) cobrindo a lacuna #3 do mapa pgTAP.
  - Validação determinística do gatilho na fila `pgmq.q_despacho`, provando a recusa na ausência do segredo do agendador e o enfileiramento com sucesso quando definido na transação, sem execução externa e com execução em bloco transacional sob rollback.
- **Cobertura pgTAP de parsing de versão semântica (`privado.versao_em_partes`, S0, RNF01, PR #205):**
  - Teste pgTAP `supabase/tests/693_versao_em_partes.sql` (28 asserções) cobrindo a lacuna #4 do mapa pgTAP.
  - Validação exaustiva de versões válidas, limites extremos, zeros à esquerda, espaços periféricos, pontos consecutivos e recusas de formato com search_path vazio.
- **Cobertura pgTAP de barramento de contas suspensas em RPCs críticas e exceções de regex (PR #206):**
  - Teste pgTAP `supabase/tests/682_exigir_conta_ativa_rpcs_criticas.sql` (35 asserções) cobrindo a validação de `privado.exigir_conta_ativa` e imunidade a regressão em `pg_context`.
  - Prova de recusa com `403 conta_suspensa` em 9 RPCs críticas de escrita (`publicar_vaga`, `escolher_candidato`, `cancelar_posicao`, `cancelar_vaga`, `fazer_checkin`, `fazer_checkout`, `avaliar`, `denunciar`, `bloquear`) e recusa com `401 nao_autenticado` para contas inexistentes ou anonimizadas (excluídas).
  - Prova de que `candidatar` responde com `422 inelegivel/perfil_suspenso` em virtude de exceção contratual.
  - Validação das 5 exceções contratuais na regex de `exigir_conta_ativa` (`candidatar`, `contestar_suspensao`, `registrar_dispositivo`, `remover_dispositivo`, `privado.excluir_conta`), garantindo que refatorações ou renomeações não permitam desvio silencioso do barramento.
- **Cobertura pgTAP de reconciliação de reputação (`privado.reconciliar_reputacao`, RNF13, RF22, PR #208):**
  - Teste pgTAP `supabase/tests/694_reconciliar_reputacao.sql` (14 asserções) cobrindo a lacuna #5 do mapa pgTAP.
  - Validação de detecção e correção do cache de reputação adulterado (`taxa_comparecimento`, `turnos_realizados`, `aval_positivas`, `aval_total`), gravação da divergência em `privado.divergencia_reputacao` e retorno 0 em reexecução idempotente.
- **Cobertura pgTAP de fechamento de turnos e vagas (`privado.fechar_turnos`, RNF03, RF11, PR #209):**
  - Teste pgTAP `supabase/tests/695_fechar_turnos.sql` (15 asserções) cobrindo a lacuna #6 do mapa pgTAP.
  - Validação de transições de estado (posições confirmadas expiradas para `cumprida`, posições abertas para `cancelada`, vagas expiradas para `encerrada`), enfileiramento de notificação `avaliacao_disponivel` e idempotência de execução (retorno 0).
- **Cobertura pgTAP consolidada das lacunas 7 a 10 do mapa do backend (S0, RNF01, RNF13, PR #210):**
  - **Lacuna 7 (`privado.limite_de_suporte_por_dia`):** teste pgTAP `supabase/tests/696_limite_suporte_por_dia.sql` (8 asserções) cobrindo volatilidade IMMUTABLE, search_path vazio, privilégios e validação do teto regulamentar de 5 chamados/dia (D13).
  - **Lacuna 8 (Isolamento RLS e privilégios em `evento_app` e `entrada_demonstracao`):** teste pgTAP `supabase/tests/697_tabelas_sem_politica_evento_e_demonstracao.sql` (25 asserções) comprovando contenção em duas camadas: RLS ativada sem políticas permissivas com recusa estrita `42501` para `anon` e `authenticated` em SELECT e INSERT, preservando acesso exclusivo para `service_role`.
  - **Lacuna 9 (`privado.ponto_do_json`):** teste pgTAP `supabase/tests/698_ponto_do_json.sql` (22 asserções) cobrindo conversão PostGIS POINT (SRID 4326), aceite de fronteiras (-90..90, -180..180), recusas PGRST (`campo_obrigatorio`, `campo_invalido`) e propagação de campo customizado em `details`.
  - **Lacuna 10 (`privado.exigir_janela`):** teste pgTAP `supabase/tests/699_exigir_janela.sql` (17 asserções) com relógio fixado deterministicamente (`frila.agora`), tolerância máxima de 2 min contra o futuro, recusas PGRST (`campo_obrigatorio`, `registro_no_futuro`, `fora_da_janela`), aceite nos marcos exatos da janela e isenção da conta de demonstração (atravessa turnos antigos mas mantém barramento contra o futuro).
- **Robustez estatística do portão de caminho quente sob carga (`scripts/planos-com-carga.sh`):**
  - Implementado aquecimento prévio robusto (2 voltas em `privado.elegiveis` e 10 chamadas de `public.vagas_abertas`) descartando transientes de cache e povoando buffers do índice espacial.
  - Ampliação da amostragem (50 chamadas de `vagas_abertas` e 36 de `elegiveis` por bateria) e julgamento pelo melhor resultado entre 3 baterias consecutivas (mínimo independente de mediana e p95), eliminando a vulnerabilidade amostral do p95 de 25 chamadas.
  - Mantida reprovação categórica se houver varredura sequencial (`Seq Scan`) em tabelas grandes ou regressão acima dos tetos.
  - O autoteste `scripts/teste-planos-com-carga.sh` afere regras sobre saídas sintéticas (11/11); mutação real verificada com `MUTAR=cte` (reprova) e `MUTAR=indice` (sai 0, recaindo na chave única).
- **Follow-up de bloqueio mútuo e recusas indistinguíveis no modo seleção (RF26, RN10, RN19, PR #192, follow-up ao #184):**
  - Prova estrita de equivalência entre tentativa de escolher candidatura inexistente e candidatura de profissional com bloqueio mútuo ativo: ambas retornam `403 sem_permissao` com payloads de erro indistinguíveis, nos dois sentidos de bloqueio (profissional bloqueia casa e casa bloqueia profissional), preservando o sigilo sem vazar a existência do bloqueio.
  - Validação do fluxo legítimo no modo seleção: confirmação com sucesso, geração de `turno_id`, retorno do contato do profissional em `escolher_candidato` e retorno do contato do estabelecimento ao profissional confirmado em `contato_do_turno`.
  - Suíte pgTAP `671_bloqueio_escolher_candidato_recusa_e_contato.sql` (9 asserções).

### Segurança
- **Fixação de actions por commit SHA e permissões mínimas em workflows (PR #211):**
  - Endurecimento de segurança contra ataques de cadeia de suprimentos nos workflows do GitHub Actions (`ci.yml`, `ensaio-backup.yml`, `entrega.yml`), fixando actions por commit SHA imutável e adicionando bloco `permissions: contents: read` explícito.
- **Mitigação de riscos em Edge Functions (Auditoria 16/10/2026, Achados Baixos, RN15):**
  - **Sanitização de logs de erro (`despachar` e `enviar-push`):** remoção da impressão do objeto bruto de erro nos blocos `catch` de conexão e processamento em `despachar` e de autenticação Google OAuth em `enviar-push`. Os logs passam a registrar apenas código/mensagem tipada (`err.name: err.message`), prevenindo vazamento de metadados internos de conexão de drivers PostgreSQL ou stacks de rede.
  - **Validação e teto (`clamp`) de parâmetros de lote (`limite` e `vt`):** adição de limites de contenção (clamp) nos parâmetros recebidos via payload JSON em `enviar-email` (`limite` 1..200, `vt` 1..300), `enviar-push` (`limite` 1..200) e `despachar` (`limite` 1..100, `vt` 1..300), prevenindo alocação excessiva de memória ou negação de serviço por consultas abusivas.
  - Testes unitários Deno cobrindo o clamp de limites e a formatação tipada de logs de erro em `despachar/index_test.ts`, `enviar-email/index_test.ts` e `enviar-push/index_test.ts`.
- **Bloqueio mútuo no modo seleção e concessão mínima de privilégios (Auditoria 15/10/2026, Achados 1 a 4, RF26, RN10, RN15, LGPD):**
  - **Achado 1 (Alta):** Filtro de bloqueio mútuo (`not privado.bloqueado_com_estabelecimento(...)`) adicionado a `public.candidatos_da_vaga` e validação em `public.escolher_candidato`. Candidatos com bloqueio mútuo não aparecem para o contratante e tentativas de confirmação são recusadas com `403 sem_permissao` (resposta idêntica a candidatura inexistente ou de outra casa, sem vazar a existência do bloqueio), impedindo vazamento de contatos telefônicos de profissionais com bloqueio mútuo com o contratante ou estabelecimento.
  - **Achado 2 (Média):** Adicionado bloco de configuração `[functions.enviar-push]` em `supabase/config.toml` com `verify_jwt = false`, alinhando o gateway do Supabase Edge Runtime à autenticação interna da Edge Function via `AGENDADOR_SECRET` (`x-agendador-secret` ou `Bearer <AGENDADOR_SECRET>`) e prevenindo rejeição indevida com 401 Unauthorized em produção/homologação.
  - **Achado 3 (Baixa):** Revogada permissão de `EXECUTE` em `privado.taxa_aceite_notificacoes_7d()` para `authenticated` e `anon`, mantendo concessão estrita para `service_role`.
  - **Achado 4 (Baixa):** Revogado `ALL` em `public.pedido_de_exclusao` explicitamente de `public`, alinhando o DDL à documentação de privilégios da tabela.
  - Migração `20261015150000_seguranca_bloqueio_e_privilegios.sql` e suíte pgTAP `670_seguranca_bloqueio_e_privilegios.sql` (7 asserções cobrindo bloqueio nos dois sentidos, ocultação na listagem, recusa em escolher_candidato e privilégios de função e tabela).

### Operação
- **Retenção e purga periódica em higienizar_tabelas (Achados 5 e 6 da caçada):**
  - Adicionada purga de tentativas na porta de demonstração da App Store (`public.entrada_demonstracao`) com mais de 30 dias na rotina periódica `privado.higienizar_tabelas()`, evitando retenção perpétua de registros não cadastrais (Achado 5).
  - Adicionada purga de falhas operacionais registradas (`privado.falha_execucao`) com mais de 60 dias em `privado.higienizar_tabelas()`, estabelecendo janela temporal de retenção para diagnóstico sem acúmulo descontrolado (Achado 6).
  - Prazos propostos como recomendação operacional, aguardando decisão final do dono da plataforma.
  - Migração `20261020180000_retencao_demonstracao_e_falhas.sql` e suíte pgTAP `752_retencao_demonstracao_e_falhas.sql` (4 asserções cobrindo expurgo temporal e preservação de registros recentes).

### Corrigido
- **Otimização do laço de avaliacao_disponivel em fechar_turnos_e_vagas (Achado 2):**
  - Adicionado filtro com `not exists` em `public.notificacao` (tipo `'avaliacao_disponivel'`) e janela retroativa de 7 dias na consulta de turnos cumpridos e verificados em `privado.fechar_turnos_e_vagas()`.
  - Elimina a varredura e renotificação O(N) de todo o histórico da plataforma a cada 5 minutos, mantendo estrita idempotência e zero overhead acumulativo.
  - Aferido pelo portão de caminho quente sob carga do DF (`scripts/planos-com-carga.sh`), com latências de 13.9 ms e 15.2 ms, bem abaixo dos tetos.
- **Filtro de vagas ativas no alarme de despachos travados de verificar_saude (Achado 3):**
  - Ajuste na contagem de despachos retidos sob a regra do teto (RN23) em `privado.verificar_saude()`, adicionando join com `public.vaga` para considerar apenas vagas que continuam com `estado = 'publicada'` e no futuro (`inicio_em > agora`).
  - Previne falso positivo perpétuo de infraestrutura (`despacho_esperando_alem_do_teto`) quando vagas são canceladas, encerradas, preenchidas ou iniciadas naturalmente antes do fim da janela do teto, preservando a imutabilidade estrita da tabela `public.despacho`.
  - Migração `20261015140000_correcao_ciclo_de_vida_achados_2_e_3.sql` e suíte pgTAP `660_ciclo_de_vida_achados.sql` (5 asserções cobrindo Achados 1, 2 e 3).
- **Encerramento de vagas publicadas e cancelamento de posições abertas após fim_em (D654gdGQ):**
  - Correção na rotina `privado.fechar_turnos_e_vagas()` para cancelar posições remanescentes que permaneceram em `estado = 'aberta'` após o término do turno (`fim_em <= privado.agora()`) e encerrar as vagas correspondentes (`estado = 'encerrada'`).
  - Previne acúmulo perpétuo de vagas expiradas com `estado = 'publicada'` no índice espacial GiST (`vaga_ponto_publicada`), eliminando degradação progressiva de latência na busca geográfica de `public.vagas_abertas()`.
  - Migração `20261015100000_fechar_vagas_expiradas_sem_processo.sql` e suíte pgTAP `650_fechamento_vaga_expirada_sem_processo.sql` (12 asserções cobrindo vaga sem confirmações, vaga com confirmação parcial e sobras abertas, vagas futuras intocadas e idempotência).

### Adicionado
- **Cobertura de testes pgTAP para mutantes sobreviventes (MUTACAO-15-10.md):**
  - **Mutante 4 (RN23, RNF13):** Prova que `privado.liberar_teto_do_profissional` não renotifica despachos represados quando a vaga foi cancelada no intervalo, mantendo `notificacao_id` nulo de forma imutável e sem disparar falso alerta de `despacho_esperando_alem_do_teto` em `privado.verificar_saude()`.
  - **Mutante 5 (RN07, #181):** Prova que a janela retroativa de 7 dias em `privado.fechar_turnos_e_vagas()` emite notificação `avaliacao_disponivel` para turnos concluídos recentemente (ex.: 5 dias) e conclui como cumpridas sem emitir avaliações obsoletas para turnos concluídos além da janela regulamentar de 7 dias (ex.: 8 dias).
  - **Mutante 6 (RN10, #179, J5):** Prova a detecção de telefones camuflados por combinações de separadores variados (barras, hífens, pontos, parênteses) em `privado.contem_contato_ou_link` e integração com `public.publicar_vaga`, garantindo recusa com `422 campo_invalido` (`details: observacoes`) sem afetar expressões legítimas de horários, datas e valores.
  - Suíte pgTAP `672_mutantes_sobreviventes_ciclo_e_texto.sql` com 12 asserções cobrindo os três cenários.
- **Recusa de telefone, e-mail e link no texto livre da vaga (J5, pBXTS4vv, RN10):**
  - Validação em `privado.contem_contato_ou_link` integrada a `privado.exigir_texto_aceitavel` recusando telefones (8+ dígitos mesmo com separadores ou camuflagem por hífens/espaços/pontos, ex: `61-98-7654321`, `61-9-8765-4321`, `61 98 7654 321`, `61.98.7654.321`), e-mails (@ + domínio) e links/URLs (`http://`, `https://`, `www.`, domínios com TLDs comuns e encurtadores `wa.me`, `bit.ly`, `t.me`, `linktr.ee`) nos campos de texto livre (`local`, `responsavel_local`, `traje`, `observacoes` em `publicar_vaga`/`republicar_vaga` e `nome`/`endereco` em `cadastrar_estabelecimento`) com `422 campo_invalido` e nome do campo em `details`.
  - Tratamento de falsos positivos legítimos com máscaras estritas: datas de calendário válidas (dia 01-31, mês 01-12, anos 19xx/20xx ou 2 dígitos com barra), horários (como `18h30`, `18h às 22h`, `14:00 às 22:00`, `18:30 às 23:30`), valores monetários (`R$ 1.200,00`, `150 reais`), CEPs com e sem formatação, numeração de endereços de Brasília e UUIDs de sistema.
  - Limitação conhecida documentada: números digitados por extenso ("seis um nove oito...") estão fora do escopo desta validação sintática via expressões regulares (demandariam moderação semântica/LLM).
  - Em conformidade com RN15 e LGPD, dados de contato ou links rejeitados não são gravados em logs nem em `public.ocorrencia`.
  - Migração `20261014160000_recusar_contato_e_link_texto_vaga.sql` e suíte pgTAP `640_contato_e_link_texto_vaga.sql` (74 asserções cobrindo casos positivos, negativos, camuflagens de contato, falsos positivos legítimos, idempotência, republicação e ausência de rastro).
- **Republicação de posições restantes em urgência (D1-C, contrato 0.2.41, PR #170):**
  - RPC `public.republicar_posicoes_restantes(vaga_id, chave)` permitindo ao contratante reabrir posições não preenchidas ou canceladas de vaga fechada sem candidatos em seleção ativa. Cria nova vaga em modo urgência com posições clonadas, mantendo rastreabilidade via `vaga.republicada_de`.
  - Migrações `20261009100000_vaga_republicada_de_e_republicacao_da_selecao.sql` e `20261009110000_republicar_posicoes_restantes_e_painel.sql`.
  - Suíte pgTAP `630_republicar_posicoes_restantes.sql` (55 asserções), teste de concorrência Cenário 11 em `scripts/corrida-ciclo.sh` e recusas contratuais vigiadas `401` (`nao_autenticado`), `403` (`sem_permissao`), `404` (`nao_encontrado`) e `422` (`republicacao_indisponivel`).
- **Suporte por e-mail a partir do turno (Opção C, contrato 0.2.40, RF23, UC14, PR #169):**
  - RPC `public.abrir_suporte(turno_id, motivo)` para abertura de chamados vinculados ao turno com tipo `'suporte'`, `origem = 'app'`, categoria predefinida e sem texto livre (`relato` nulo, LGPD/RN15), gerando `protocolo` (UUID) e `protocolo_curto` (8 caracteres hexadecimais em maiúsculas).
  - Migrações `20261008100000_categoria_suporte_e_origem_ocorrencia.sql` e `20261008110000_abrir_suporte.sql`.
  - Suíte pgTAP `620_abrir_suporte.sql` (26 asserções) e recusa contratual vigiada `abrirSuporte:422` (`motivo_obrigatorio`).
- **Operação do suporte por e-mail a partir do turno (P6, contrato 0.2.40, PR #171):**
  - Ajuste do script operacional `consultar-ocorrencias.sql` para exibir `protocolo_curto` (8 hexadecimais em maiúsculas), `origem`, categoria (`motivo`) e `turno_id`, mantendo join interno em `usuario` autor.
  - Script operacional `fechar-chamado-sem-email.sql` para fechamento manual pela Equipe Frila com resultado `sem_email_recebido` após expiração do prazo regulamentar de 5 dias úteis (D16, SU-RN10).
  - Atualização do manual de procedimentos em `supabase/operacao/equipe-frila.md` documentando o fluxo completo com endereço oficial `suporte@frila.app`, SLA de 5 dias úteis, busca por protocolo curto, critérios de encerramento manual e política rigorosa de retenção e expurgo de e-mails em conformidade com a LGPD (D9, SU-RN11).
- **Modo de seleção e reposição dentro de 24h (D4=C, D5=A, contrato 0.2.38, PR #161):**
  - Publicação de novas vagas e reabertura de posições com menos de 24h para o início forçadas para o modo urgência, recusando seleção manual com `422 modo_indisponivel`.
  - Migração `20261007110000_modo_selecao_reabertura_urgencia.sql`.
- **Revisão de Despacho (Opção B) e Exportação de Turnos (contrato 0.2.37, PR #155):**
  - Trava de unicidade no app em `pedir_revisao_despacho` recusando reenvio com `409 contestacao_ja_aberta`. Migração `20261006160000_revisao_despacho_opcao_b.sql` e suíte pgTAP `605_revisao_despacho_opcao_b.sql`.
  - Edge Function `exportar-turnos` com janela máxima regulamentar de 30 dias (`422 intervalo_maximo_excedido`) e parâmetros opcionais `de`/`ate`.
- **Contestação de Suspensão com Opção B (contrato 0.2.36, PR #153):**
  - Unicidade da contestação de suspensão no app com `409 contestacao_ja_aberta`. Migração `20261005190000_situacao_da_conta_contestacao_respondida.sql` e suíte pgTAP `604_situacao_da_conta_contestacao_respondida.sql`.
- **Cancelamento Idempotente (contrato 0.2.35, PR #149):**
  - Resposta 200 idempotente para reenvios de `cancelar_posicao` e `cancelar_vaga`. Migração `20261005090000_cancelamento_idempotente.sql` e suíte pgTAP `603_cancelamento_idempotente_reenvio.sql`.
- **Endurecimento do Portão do Contrato e Cobertura Integral de Recusas (PRs #150, #154, #156, #157, #159, #163, #164, #165, #167):**
  - Expansão dos Lotes 3 a 10 de recusas críticas no `contrato-responde.sh`, alcançando 100% de cobertura das 167 recusas declaradas pelo contrato OpenAPI (151 vigiadas e alcançadas no banco, 16 isentas com justificativa documentada em `ISENTAS` e 0 não vigiadas).
  - Suítes pgTAP `487` a `494` e garantia de bloqueio na CI caso novos pares de recusa sejam adicionados sem teste ou justificativa explícita.
  - Autotestes do portão expandidos para 14 casos verdes (`teste-contrato-responde.sh`).

### Alterado
- **Remoção de status 403 não documentado (contrato 0.2.39, PR #167):**
  - Limpeza de declarações de 403 em operações sem restrição de papel ou perfil.
- Correções das versões 1.0.x decorrentes dos testes do TestFlight e feedback do piloto no DF (cartão `RzllRo3o`).

## [1.0.0] - 2026-10-04

Versão base do backend para o lançamento do MVP e início do piloto no Distrito Federal (DF), consolidada a partir do tronco `develop`.

### Contrato OpenAPI (`contrato/openapi.yaml`)
- **Alinhamento e espelhamento oficial (0.2.0 → 0.2.34):**
  - Espelho integral e sincronizado com `FrilaApp/frila-docs · api/openapi.yaml`, validado por portão automatizado contra divergência via SHA-256 (`contrato-em-dia.sh`).
  - **0.2.2**: Estruturação inicial do contrato, autenticação por código no e-mail, criação de conta com perfil e portão de contrato (PRs #7 e #15).
  - **0.2.5**: Modo seleção recusado na v1.0 com `campo_invalido` (`details: modo`).
  - **0.2.7**: Vaga preenchida recusa candidatura com `posicao_ja_preenchida`.
  - **0.2.8**: Inclusão de `meus_turnos` no ciclo por HTTP.
  - **0.2.11**: Posição cancelada não retorna para aberta (criação de nova posição na vaga).
  - **0.2.12**: Avaliação por lado do turno (`unique (turno_id, alvo_tipo)`) e catálogo de recusa `409 avaliacao_ja_registrada`.
  - **0.2.13**: RPC `republicar_vaga` para reutilização ágil de vagas frequentes sem duplicar digitação.
  - **0.2.15**: Portão de validação de corpo JSON Schema de cada RPC contra o contrato OpenAPI (PR #29).
  - **0.2.16 e 0.2.17**: RPC `configuracao_do_app` (leitura sem sessão para versão mínima) e catálogo formal de notificações.
  - **0.2.18**: Operação `excluir_conta` (resposta 202 com anonimização imediata e recusa 401 para contas encerradas).
  - **0.2.19**: Alerta de atraso aos 15 min, RPC `reabrir_por_atraso` e candidatura em posição reaberta até 1 h antes do fim do turno (PR #49).
  - **0.2.20**: Atributo `regiao_administrativa` em estabelecimento e vaga, interpolado nas notificações push (PR #54).
  - **0.2.21**: RPCs de moderação `denunciar` e `bloquear` com validação de formato e recusa 422 (PR #57 e #65).
  - **0.2.22 a 0.2.24**: Alinhamento de recusas e esquemas de erros, painel de métricas do piloto (PR #84) e modo seleção (PR #82).
  - **0.2.25**: Sinalização de deslocamento "Estou a caminho" (`avisar_a_caminho`, `a_caminho_em` no turno e painel, PR #85).
  - **0.2.26 e 0.2.27**: Registro de dispositivo (422) e moderação de texto denunciado em vagas (PR #88, #91 e #92).
  - **0.2.28**: Bloqueio bidirecional esconde perfil público com resposta `404 nao_encontrado` (PR #103 e #104).
  - **0.2.29**: RPC `meu_estabelecimento` para consulta de contexto por membros vinculados (PR #125).
  - **0.2.30**: Identificador `vinculo_id` do aparelho no push e registro de dispositivo (PR #129).
  - **0.2.31**: Turno cancelado, avaliação concedida e cancelamento exposto no painel do contratante (PR #131).
  - **0.2.32**: Cancelamento no turno e amarração de `turno_id` na candidatura (PR #130).
  - **0.2.33**: Sete coleções completas em `MeusDados` (`privado.meus_dados`, PR #99 e #135) para cumprimento integral da LGPD.
  - **0.2.34**: Documentação formal de status codes adicionais (409 em `contestar_suspensao`) e sincronização estrita (PR #140).

### Banco de Dados e Migrações (`supabase/migrations/`)
- **93 migrações imutáveis:**
  - Histórico linear de 93 arquivos DDL versionados cronologicamente, com integridade garantida por portões de não colisão e imutabilidade.
- **Estrutura de Schemas e Tabelas:**
  - **Schema `public` (22 tabelas):**
    `avaliacao`, `bloqueio`, `candidatura`, `despacho`, `disponibilidade`, `dispositivo`, `entrada_demonstracao`, `equipe_confianca`, `estabelecimento`, `evento`, `evento_app`, `funcao`, `membro_estabelecimento`, `notificacao`, `ocorrencia`, `pedido_de_exclusao`, `posicao`, `profissional`, `profissional_funcao`, `turno`, `usuario`, `vaga`.
  - **Schema `privado`:** 127 funções auxiliares `security definer`, catálogo e lógica de domínio blindados contra acesso externo, e controle de ambiente (`privado.ambiente`).
  - **Schema `requisicao`:** Função `requisicao.conferir_limite()` vinculada a `pgrst.db_pre_request` no papel `authenticator`, impondo teto estrito de 60 escritas por minuto por usuário autenticado.
  - **Schema `metrica`:** Views analíticas de acompanhamento do piloto (`funil_geral`, `funil_por_estabelecimento`, `funil_por_dia`) com isolamento automático de contas de teste e da equipe (`privado.conta_equipe`).
- **Políticas e Regras de Segurança:**
  - 21 políticas de leitura (RLS) em `public`; nenhuma política de escrita direta (toda mutação ocorre exclusivamente através de RPCs controladas).
  - Mais de 107 restrições `CHECK`, 1 restrição de exclusão temporal/espacial (RN21) e restrições de unicidade.
  - Hardening de permissões: revogação de privilégios excessivos da role `authenticated` sobre tabelas internas em `public` (PR #118 e #121).
- **Regras de Negócio e Integridade Temporal:**
  - Implementação das regras RN01 a RN25 (incluindo RN07 avaliação, RN10 privacidade e omissão de identificadores sensíveis, RN12 regras de cancelamento, RN15 filtragem de payload push, RN19 concorrência de vagas, RN23 controle de teto de despacho e RN25 unicidade de perfil).
  - Centralização temporal em `privado.agora()` em todas as funções e validações de prazo, garantindo determinismo em testes e operações.
  - Isolamento de dados de demonstração da App Store (`revisao-contratante` e `revisao-profissional`) no `supabase/seed.sql` com regras de janela estendida (`20260925230000_janela_da_demonstracao.sql`).

### Superfície de API e RPCs (42 Autenticadas + 1 Anônima)
- **Conta e Perfil:**
  - `criar_conta`, `minha_conta`, `situacao_da_conta`, `contestar_suspensao`.
  - `criar_perfil_profissional`, `meu_perfil_profissional`, `atualizar_perfil_profissional`.
- **Contratante e Estabelecimento:**
  - `cadastrar_estabelecimento`, `painel_estabelecimento`, `meus_estabelecimentos`, `meu_estabelecimento`.
- **Equipe de Confiança:**
  - `equipe_de_confianca`, `incluir_na_equipe`, `remover_da_equipe`.
- **Vagas e Seleção:**
  - `publicar_vaga`, `republicar_vaga`, `vagas_abertas`, `detalhe_vaga`, `cancelar_vaga`.
  - `candidatos_da_vaga`, `escolher_candidato`, `retirar_candidatura`.
- **Turnos e Presença:**
  - `candidatar`, `minhas_candidaturas`, `meus_turnos`, `contato_do_turno`, `cancelar_posicao`, `avisar_a_caminho`.
  - `fazer_checkin`, `fazer_checkout`, `confirmar_checkin_manual`.
- **Reputação e Moderação:**
  - `avaliar`, `perfil_publico`.
  - `denunciar`, `bloquear`.
- **Dispositivos e Telemetria:**
  - `registrar_dispositivo`, `remover_dispositivo`, `criterios_de_notificacao`.
  - `registrar_evento`.
- **Despacho:**
  - `pedir_revisao_despacho`, `reabrir_por_atraso`.
- **Pública (sem sessão):**
  - `configuracao_do_app` (exceção controlada para consulta de versão mínima por clientes não autenticados).

### Edge Functions e Processamento em Segundo Plano
- **9 Edge Functions (Deno):**
  - `despachar`: motor de despacho e notificação de vagas.
  - `enviar-push`: despacho de mensagens FCM com sanitização estrita de payload (RN15/RN10).
  - `enviar-email`: processamento de mensagens transacionais.
  - `excluir-conta` e `limpeza-contas-orfas`: anonimização imediata e expurgo de contas conforme LGPD.
  - `exportar-turnos`, `exportar-turnos-csv`, `exportar-turnos-pdf`: geração e exportação de relatórios de turnos.
  - `entrar-demonstracao`: porta de autenticação restrita para revisão da App Store.
- **13 Rotinas Agendadas (`pg_cron`):**
  - `alertar_atrasos` (`* * * * *`)
  - `alertar_fim_sem_checkout` (`*/5 * * * *`)
  - `alertar_vagas_vazias` (`*/5 * * * *`)
  - `enviar_lembretes_turno` (`*/5 * * * *`)
  - `fechar_selecoes` (`* * * * *`)
  - `fechar_turnos_e_vagas` (`*/5 * * * *`)
  - `liberar_teto` (`* * * * *`)
  - `limpar_dispositivos_inativos` (`17 6 * * *`)
  - `processar_fila_email` (`* * * * *`)
  - `reconciliar_reputacao_diaria` (`0 6 * * *`)
  - `reprocessar_despacho` (`* * * * *`)
  - `retencao_e_limpeza_diaria` (`30 6 * * *`)
  - `verificar_saude` (`*/5 * * * *`)
- **Filas de Mensageria (`pgmq`):**
  - `pgmq.q_despacho`: fila durável de oportunidades e cancelamentos de vagas.
  - `email`: fila durável de e-mails transacionais.

### Portões de Qualidade e CI/CD (`.github/workflows/ci.yml`)
- **Esteira de 14 portões automatizados em 6 jobs paralelos:**
  1. `Migrações sem colisão de versão` (`scripts/migracoes-sem-colisao.sh`): bloqueia colisões de identificador de versão entre PRs simultâneos.
  2. `Migrações imutáveis` (`scripts/migracoes-imutaveis.sh`): impede alterações retroativas em migrações já consolidadas na base.
  3. `pgTAP` (`supabase test db`): suíte relacional abrangendo 83 arquivos de teste e 2362 asserções.
  4. `Corridas e concorrência` (`scripts/corrida-*.sh`):
     - Candidatura concorrente da RN19 (20 conexões simultâneas).
     - Cadastro concorrente de estabelecimento pelo mesmo titular.
     - 10 cenários de concorrência em 50 rodadas cada (reabertura x check-in, cancelamento x candidatura, despacho x teto).
  5. `Ciclo completo HTTP` (`scripts/ciclo-completo.sh`): smoke test e2e de ponta a ponta validando status HTTP e envelopes de erro.
  6. `Contas de demonstração HTTP` (`scripts/demonstracao.sh`): verificação do fluxo e credenciais de revisão da App Store por HTTP.
  7. `Mutação de regras de banco` (`scripts/mutacao.sh`): teste de mutação derrubando individualmente `CHECK`, triggers, políticas e restrições de unicidade (PR #128) para garantir que testes falhem na ausência da regra.
  8. `Lint PL/pgSQL` (`scripts/lint-conhecido.sh`): análise com `plpgsql_check` e rastreamento de achados conhecidos.
  9. `Relógio do produto` (`scripts/relogio-do-produto.sh`): inspeção estática no `pg_proc` assegurando ausência de chamadas a `now()`.
  10. `Contrato acompanha o código` (`scripts/contrato-acompanha-o-codigo.sh`): vincula mudanças em `public` a atualizações no contrato OpenAPI ou marcação formal de corpo sem mudança de superfície (PR #136).
  11. `Contrato em dia` (`scripts/contrato-em-dia.sh`): garantia de paridade SHA-256 entre o espelho local e o repositório de documentação.
  12. `Contrato responde e auditoria de coleções` (`scripts/contrato-responde.sh`): validação de payloads reais de 44 RPCs contra o schema OpenAPI, exigindo 100% de preenchimento das 36 coleções auditadas (PR #140).
  13. `Testes em Deno` (`supabase/functions`): 171 testes unitários e de integração das Edge Functions (PR #78).
  14. `Plano do caminho quente sob volume do DF` (`scripts/planos-com-carga.sh`): carga sintética (100k profissionais, 30k contratantes, 20k vagas) exigindo zero `Seq Scan` e p95 < 400ms em elegíveis e < 600ms em vagas abertas (PR #67).

### Infraestrutura, Backup e Segurança
- **Ensaio de Restauração de Backup (RNF12, PR #119 e #120):**
  - Automação de dump lógico (`scripts/ensaio-restauracao.sh`) com criptografia AES-256 e validação exata de contagem de linhas e pgTAP em banco restaurado. Workflow agendado em `.github/workflows/ensaio-backup.yml`.
- **Janela de Manutenção Protegida (RNF12, PR #89):**
  - Bloqueio automático de migrações nos horários de pico operacional do food service (quinta a domingo das 16h às 02h) via `scripts/janela-de-manutencao.sh` e testes em `scripts/teste-entrega.sh`.
- **Mitigação de Impasses Concorrentes:**
  - Resolução definitiva de deadlock `40P01` entre `excluir_conta` e `candidatar` através de ordenação canônica de travas (PR #101).
  - Robustecimento de margens de temporização e isolamento de transações no agendador do teto (PR #134).
