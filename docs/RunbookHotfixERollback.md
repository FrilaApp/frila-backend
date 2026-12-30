# Runbook de hotfix e rollback

Como publicar uma correção no `frila-prod` e como desfazer uma migração. Escrito em 28/10/2026 a partir do que existe em `.github/workflows/entrega.yml` e em
`scripts/`; o que mede o estado real do repositório no GitHub vem marcado com a data. Em 25/11/2026 as citações `arquivo:linha` de
`entrega.yml`, `janela-de-manutencao.sh`, `teste-entrega.sh` e `aplicar-remoto.sh` foram conferidas contra a `develop` em `6225a77`.

**A janela de pico da RNF12 (quinta a domingo, das 16h às 2h, horário de São Paulo) só volta com 10 mil usuários ativos (decisão do Cauê, 08/11/2026); a meta de 99,5% segue.** Até lá, o passo `Fora da janela proibida (RNF12)` do workflow Entrega não roda (só roda com a variável do repositório `RNF12_ATIVA=1`), e `scripts/janela-de-manutencao.sh` não confere a janela: sai 0 com o
aviso "Janela de pico da RNF12 suspensa". Os comandos de medir a janela deste runbook só medem com `RNF12_ATIVA=1`
na frente (por exemplo, `RNF12_ATIVA=1 ./scripts/janela-de-manutencao.sh`), e qualquer valor
além de vazio, `0` e `1` sai 2.

Convenção: tudo que não tem `arquivo:linha` nem medição é **"proposta, a confirmar"**.
O que o repositório não prova está na seção 7.

Este documento não repete o diagnóstico de incidente nem o rollback de migração em geral:
`docs/RUNBOOK-INCIDENTES.md` (seção 6) é o procedimento canônico de migração corretiva.
Aqui entra o que falta em torno dele: a janela, a tag e o pico.

---

## 1. Quem decide

| Decisão | Quem | Fonte |
|---|---|---|
| Declarar hotfix e publicar em Prod | Os sócios têm comando total; quem leva o hotfix até a tag responde por ele | `AGENTS.md`, "Regras do time" |
| Aprovar o PR do hotfix | Qualquer um dos quatro sócios, menos quem abriu o PR, lendo o diff inteiro (migração e push são faixa vermelha) | `AGENTS.md`, "Regras do time" (Revisão) |
| Mesclar com a CI ainda rodando ou vermelha | Só em emergência, registrada no PR | `AGENTS.md`, "Branch e PR" |
| Aprovar o job de Prod no Environment | Revisor do Environment `frila-prod`. O Environment possui 4 revisores cadastrados (`cauecarneiro`, `fbtostadev`, `jotape12-Dev`, `silvaaszx`) com auto-aprovação prevenida (`prevent_self_review: true`) e bypass de admin ativo (fonte: medido via GitHub API em 30/10) | `entrega.yml:145-146`; GitHub API |
| Aplicar patch à mão em Prod | `[DONO]`, termo de `docs/RUNBOOK-INCIDENTES.md` (por exemplo, linha 224) que o documento não define | `RUNBOOK-INCIDENTES.md` |
| Exceção à janela proibida (só com a RNF12 ativa) | Proposta, a confirmar: `[DONO]`, com motivo e hora registrados no PR | não existe regra escrita |

O agente de IA prepara, testa e abre o PR. Ele nunca aprova nem mescla, e não empurra a tag
de Prod (`AGENTS.md`, "Regras do time").

---

## 2. Como a entrega funciona (o que o `entrega.yml` faz)

> **TRAVA vigente** (`docs/ESTADO.md:32`, decisão do O2 em 24/11/2026): nenhuma tag `backend-v*`
> enquanto o `entrega.yml` publicar as Edge Functions sem nome (`supabase functions deploy
> --project-ref "$REF"`, `entrega.yml:193`). A tag republicaria todas as funções do diretório, e
> o Prod anda por pacote (roteiro com árvore fixa), não pela tag. Enquanto a trava valer, os
> passos 9 e 10 da seção 3 e a seção 5 descrevem o fluxo da tag, não um caminho liberado. A
> situação atual está em `docs/ESTADO.md`.

- `develop` com mudança em `supabase/migrations/**`, `supabase/functions/**`, `seed.sql`,
  `config.toml` ou nos scripts de entrega publica no `frila-dev` sem passo manual
  (`entrega.yml:19-31`, job `frila-dev` em `:54-83`).
- A tag `backend-v*` leva ao `frila-prod` (`entrega.yml:21`, job `frila-prod` em `:140-208`).
  O job só existe para tag (`:143`). Tag não passa por filtro de caminho (`:22`). Quando a
  tag é criada, o job `aviso-tag-prod` (`:122-138`) avisa o Slack que ela aguarda aprovação.
- Além do push e do `workflow_dispatch`, o workflow roda todo dia às 8h de São Paulo
  (`schedule`, `0 11 * * *` em UTC, `:32-34`). No agendamento só o `desvio-dev` (`:85-120`)
  roda: compara o `frila-dev` com o que o repositório constrói e não publica nada
  (`:57` e `:90-92`).
- Dentro do job de Prod, na ordem:
  1. Environment `frila-prod` (`:145-146`), que pode exigir aprovação.
  2. **Janela da RNF12** (`:162-167`), só quando `RNF12_ATIVA` não é vazia nem `0` (`:164`).
  3. A tag precisa apontar para um commit da `develop` (`:169-175`). Não há atalho: hotfix
     também passa por PR na `develop`.
  4. O token existe (`:182-187`).
  5. `scripts/aplicar-remoto.sh` aplica migrações e semente (`:189-190`).
  6. `supabase functions deploy` (`:192-193`).
  7. `scripts/desvio.sh` compara o Prod com o que o repositório constrói (`:204-208`).
- Duas entregas no mesmo ambiente não correm juntas, e nenhuma é cancelada no meio
  (`:42-44`). Cada job tem 15 minutos (`:147` no job de Prod).
- Nada neste workflow desfaz sozinho uma publicação que deu errado. Se o `desvio.sh` reprova
  no passo `:207-208`, o Prod já foi alterado.

### Como a janela é aplicada

O passo `Fora da janela proibida (RNF12)` (`entrega.yml:162-167`) roda
`./scripts/janela-de-manutencao.sh`. A conta está em `scripts/janela-de-manutencao.sh:71-72`:

- bloqueado: quinta a domingo a partir das 16h, e sexta a segunda antes das 2h (a madrugada
  ainda é a noite anterior);
- horário de São Paulo (`:47`), lido do relógio do runner;
- saída `0` fora da janela, `1` dentro dela, `2` se não leu a hora, a margem ou a
  `RNF12_ATIVA` (`:26-27`).

Dentro da janela o passo termina em `1` (`:77-80`) e o job falha. Os passos de migração e de
Edge Function (`entrega.yml:189-193`) vêm depois, então não rodam (inferência: o GitHub
interrompe o job no primeiro passo vermelho).

Quando conferir: o comentário em `entrega.yml:156-157` explica que a aprovação pode chegar
horas depois da tag, então a janela é medida quando o job **começa**, e não quando a tag é
criada. Os casos de borda estão em `scripts/teste-entrega.sh:38-47` (por exemplo, quinta
15h59 passa, quinta 16h não, sexta 1h59 não, sexta 2h passa).

Para saber agora: `./scripts/janela-de-manutencao.sh` (a variável `FRILA_AGORA`, linha 18, é
só de autoteste; o workflow não a define, e defini-la seria uma mudança em `entrega.yml`
visível em PR).

---

## 3. Hotfix, passo a passo

1. **Classificar.** É incidente em produção? Comece por `docs/RUNBOOK-INCIDENTES.md`.
   Meça a janela agora: `./scripts/janela-de-manutencao.sh`. Dentro dela, siga a seção 5
   antes de planejar o prazo.
2. **Decidir** (seção 1): quem leva o hotfix e quem aprova o PR.
3. **Reproduzir e escrever o teste que falha.** pgTAP vermelho primeiro (`AGENTS.md`,
   "Rodar e testar"). Sem teste que reproduza, o hotfix é palpite.
4. **Branch a partir da `develop`:**
   `git fetch origin develop && git switch -c sX/<assunto> origin/develop`.
   Não existe branch de hotfix saindo da `main`: o job de Prod recusa tag fora da
   `develop` (`entrega.yml:169-175`).
5. **Gate local** (`AGENTS.md`, "Rodar e testar"): `supabase db reset`,
   `supabase test db`, `./scripts/ciclo-completo.sh`, `DB_CONTAINER=<contêiner> ./scripts/mutacao.sh`,
   `./scripts/lint-conhecido.sh`, `./scripts/advisor-conhecido.sh`. Se tocou Edge Function,
   `deno test --allow-all --no-check`.
6. **PR para `develop`** (`gh pr create --base develop`), com o que foi e o que não foi
   executado. A CI leva cerca de 24 min (medido em 16/11/2026 em 37 runs completos e verdes de 14 a 16/11: mínimo 11,9 min, mediana 24,4, p90 27,4, máximo 103,9;
   run de referência `43703361286`, 23 min 26 s, com "Migrações e pgTAP" como o job mais longo). A fila do GitHub pode levar o tempo bem acima disso
   (o máximo medido passa de 1 h 40), então um hotfix real conta com a mediana e reserva folga, ou usa a exceção de emergência registrada no PR.
7. **Aprovação e merge** por outro sócio (seção 1).
8. **Acompanhar o `frila-dev`.** O merge dispara a entrega para o `frila-dev`
   (`entrega.yml:54-83`) e depois o `desvio-dev` (`:85-120`). Confira o efeito do hotfix lá
   antes de seguir para Prod.
9. **Checar a janela de novo** e só então criar a tag no commit já mesclado na `develop`:
   `git tag backend-vX.Y.Z <sha> && git push origin backend-vX.Y.Z`. **Com a TRAVA vigente
   (aviso no início da seção 2, `docs/ESTADO.md:32`), este passo não vale: não crie a tag.**
   O padrão do nome é `backend-v*` (`entrega.yml:21`). As tags existentes (medido em 16/11/2026) são `backend-v1.1.0` e
   `backend-v1.1.1`; o esquema de numeração do próximo hotfix segue sendo proposta, a confirmar.
10. **Aprovar o job de Prod** se o Environment tiver revisor (`entrega.yml:145-146`).
    Acompanhe os passos da seção 2 até o `desvio.sh` terminar verde.
11. **Registrar** no PR: SHA, tag, hora, resultado do `desvio.sh`.

Smoke depois da publicação: `GET` na função `saude` do Prod só lê no caminho de sucesso
(`select 1` e, desde `25f475a` (#514), a idade dos jobs `reprocessar_despacho` e `verificar_saude` em `cron.job_run_details`; `supabase/functions/saude/index.ts`); no de falha, grava uma linha em
`registrar_falha_execucao` (`mantem-prod-vivo.yml:9`). Não rode `ciclo-completo.sh` nem `demonstracao.sh`
contra o Prod, porque gravam dados; a decisão de gravar em produção é do `[DONO]`.

---

## 4. Rollback de migração sem editar migração antiga

Migração aplicada é imutável. Quem edita ou apaga arquivo em `supabase/migrations/` reprova
na CI: `scripts/migracoes-imutaveis.sh:12` lista os arquivos modificados ou removidos
(`--diff-filter=MD`) em relação à base e sai com erro (`:14-20`). O desfazer é uma
**migração nova, à frente**, que reverte o efeito.

1. **Se a tag ainda não foi empurrada**, o Prod não recebeu a migração: corrija à frente na
   `develop` e não crie a tag. Nada mais a fazer em Prod.
2. **Se já foi aplicada**, crie `supabase migration new desfazer_<assunto>`. Reserve o
   carimbo antes: dois arquivos com a mesma versão quebram o `db reset`
   (`scripts/migracoes-sem-colisao.sh`).
3. **Escreva a reversão** como a seção 6 do `docs/RUNBOOK-INCIDENTES.md` descreve:
   `drop constraint`, `drop column`, ou `create or replace function` com o corpo anterior
   (recuperável com `git show <commit-anterior>:supabase/migrations/<arquivo>.sql`),
   mantendo `set search_path = ''` e os `grant`/`revoke`.
4. **Dado não volta.** `drop column` apaga o conteúdo. Mudança destrutiva em duas fases
   (acrescenta e escreve nos dois; só depois remove), por `AGENTS.md`, "Banco e migrações". Backup
   do Prod: existe backup lógico diário (`.github/workflows/backup-prod.yml`); o que ele garante e o que
   não garante está na seção 7. Sem restaurar esse backup, `drop column` em Prod não tem volta.
5. **pgTAP** que prova o estado revertido e as regras de negócio intactas;
   `supabase db reset` e `supabase test db` verdes.
6. **PR → `develop` → `frila-dev` → tag → `frila-prod`**, o mesmo caminho da seção 3, sob a
   mesma janela.
7. **Simulação prévia** em ambiente remoto: `./scripts/aplicar-remoto.sh <project_ref> --seco`
   lista o que seria aplicado, sem aplicar (`aplicar-remoto.sh:91-93` e `:107-110`).

Como a aplicação se comporta (`scripts/aplicar-remoto.sh:82-105`): aplica em ordem, cada
arquivo numa chamada à API, registra a versão só depois de o arquivo passar (`:100-102`) e
aborta no primeiro erro (`:96-99`). Reexecutar pula o que já está registrado (`:87-89`).

**Armadilha, por inferência dessas linhas:** se a migração N falhar em Prod, a N+1 de
reversão não é aplicada antes da N, porque a N é tentada primeiro de novo. A CI impede
corrigir a N editando o arquivo. O repositório não resolve esse caso; ver seção 7.
Para o procedimento e padrões de reversão de migrações que já foram aplicadas, consulte
[`docs/TemplateMigracaoCorretivaERollback.md`](TemplateMigracaoCorretivaERollback.md).

---

## 5. Tag em horário proibido

> Só vale com a RNF12 ativa (variável do repositório `RNF12_ATIVA=1`). Hoje o passo da janela não roda e não há horário proibido.

O que acontece (fatos da seção 2): a tag dispara o workflow; o job de Prod espera o
Environment; quando começa, o passo da janela mede o relógio de São Paulo e, dentro da
janela, reprova antes de qualquer migração ou deploy.

1. **Não aprove nem reexecute dentro da janela.** Meça com `./scripts/janela-de-manutencao.sh`.
2. **Confirme que nada foi aplicado.** Abra a execução na aba Actions: o passo
   `Fora da janela proibida (RNF12)` vermelho e os passos `Migrações e semente` e
   `Edge Functions` sem execução.
3. **Espere abrir.** Fora da janela: de sexta 2h às 16h; sábado e domingo das 2h às 16h;
   segunda das 2h até quinta às 16h (derivado de `janela-de-manutencao.sh:71-72`).
4. **Reexecute o job** na aba Actions depois das 2h. Ele usa o mesmo commit da tag. Se o
   hotfix mudou, é tag nova, em commit da `develop`. Não mova nem apague tag.
5. **Se o dano de esperar for maior que o de publicar** (proposta, a confirmar): o `[DONO]`
   decide a exceção e registra no PR o motivo, a hora e o que será aplicado.
   O workflow não tem exceção. O caminho que existe é à mão, com
   `./scripts/aplicar-remoto.sh <ref-prod>` e `supabase functions deploy --project-ref <ref>`,
   que não passam pela janela nem pela checagem da tag na `develop`. Depois rode
   `./scripts/desvio.sh <ref-prod>` (precisa de um banco local de pé com as migrações) e
   deixe o PR com o resultado.

---

## 6. Rotinas que acompanham este runbook

- `.github/workflows/mantem-prod-vivo.yml`: `GET` diário na `saude` do Prod, para o projeto
  gratuito não pausar por inatividade. Precisa da variável de repositório
  `FRILA_PROD_URL_SAUDE`.
- `.github/workflows/renova-contas-de-revisao.yml`: renovação, sob confirmação, das contas e
  dos dados que a Apple usa na revisão do app. Por `workflow_dispatch`, escolhendo `dev` ou
  `prod`.

---

## 7. O que NÃO foi comprovado

Medido em 28/10/2026 com `gh` e `git ls-remote` (só leitura), salvo indicação.

- **Existem duas tags `backend-v*`** (medido em 16/11/2026 com `gh api repos/FrilaApp/frila-backend/tags`):
  `backend-v1.1.0` (`61ed48f`, 04/11) e `backend-v1.1.1` (`e14a8d2`, 05/11). O job `frila-prod`
  rodou a partir delas com sucesso (runs `41826751600` e `42059164212`; job inteiro em 2,1 e 1,7 min, passo
  "Edge Functions" em 16 s e 12 s), então a seção 2 está provada em Prod para esses dois casos. Nenhum dos dois
  foi hotfix nem rollback. Depois de 05/11 o Prod recebeu pacotes por roteiro manual, fora de tag (`docs/ESTADO.md`, seção do `frila-prod`).
- **O Environment `frila-prod` possui regra de proteção ativa com revisores obrigatórios:**
  possui regra de proteção `required_reviewers` com 4 revisores (`cauecarneiro`, `fbtostadev`,
  `jotape12-Dev`, `silvaaszx`), `prevent_self_review: true` e `can_admins_bypass: true`
  (medido via `gh api repos/FrilaApp/frila-backend/environments/frila-prod` em 30/10). Não possui
  restrição de branch ou tag (`deployment_branch_policy: null`). O texto "exige a aprovação de
  um revisor" em `entrega.yml:3-5` e `:145` corresponde à proteção ativa no GitHub.
- **A janela só foi testada em unidade** (`scripts/teste-entrega.sh:38-47`); nunca vimos o
  passo barrando um job real.
- **A janela é medida só no começo do job** (`entrega.yml:156-167`). Inferência: um job que
  começa às 15h55 pode aplicar migração depois das 16h; o limite é o `timeout-minutes: 15`
  (`:147`).
- **Migração que falha no meio:** não se provou se a Management API roda o arquivo numa
  transação única (`aplicar-remoto.sh:96`). O estado parcial é desconhecido.
- **Fila bloqueada por migração falha** (seção 4): inferência, nunca exercida. Sair dela
  (editar a migração com exceção na CI, ou preparar o Prod à mão) é decisão do `[DONO]`.
- **Reexecutar o job** depois da janela: não se provou se pede nova aprovação do Environment.
- **Rollback de Edge Function:** o procedimento está em
  [`docs/RunbookRollbackEdgeFunction.md`](RunbookRollbackEdgeFunction.md). `supabase functions
  deploy` (`entrega.yml:192-193`) publica o código da tag. Se o Supabase guarda versões anteriores para voltar: não
  encontrado (buscado em: `entrega.yml`, `scripts/`, `docs/`, e na página de deploy da documentação do Supabase, lida em 16/11/2026).
  Nunca se executou um rollback de função em Prod.
- **Backup do Prod existe, com limites** (corrigido em 16/11/2026; o texto anterior dizia "não
  está configurado"). MEDIDO com `gh api` em `backup-prod.yml`: 13 execuções agendadas, 12 com
  sucesso e 1 com falha (04/11, a estreia); a última execução agendada com sucesso foi a de 16/11; cada execução começa entre 6,8 e 10,3 h depois do
  horário `0 7 * * *` UTC. Descrição do fluxo: `docs/BackupDoProd.md`, seção "Configuração do prod e
  agendamento diário". DEDUZIDO: o backup mais novo pode ter até ~34 h (24 h + o atraso máximo
  medido). NAO MEDIDO: restauração de um arquivo real do bucket (os ensaios restauram o script em
  banco local), custódia da chave privada `age`, ciclo de vida de 14 dias do bucket, RPO e RTO
  declarados. `drop column` em Prod só volta com a restauração desse backup, em banco novo, e perde
  o que entrou depois dele.
- **Nunca se executou um rollback real em Prod**, nem um hotfix de ponta a ponta.
- **`mantem-prod-vivo.yml`:** a variável `FRILA_PROD_URL_SAUDE` existe (MEDIDO em 16/11/2026
  com `gh api repos/FrilaApp/frila-backend/actions/variables`: é a única variável de repositório,
  `total_count` 1; em 28/10 não existia). Que a chamada
  diária impeça a pausa do projeto só se comprova esperando mais de sete dias; que o
  Supabase conte uma chamada à função como "uso": não encontrado.
- **`renova-contas-de-revisao.yml`:** o script chamado, `scripts/renovar-demonstracao.sh`,
  lê o código HTTP da resposta (`curl -sS -w`) e falha quando não é 200 nem 201 (linhas 75-82
  para `dev` e 97-104 para `prod`, desde o #337; conferido em 25/11/2026). Isso prova que a API
  aceitou a consulta, não o conteúdo renovado: o workflow lê as datas de volta, e essa leitura
  foi testada com `curl` simulado e com o banco local, nunca contra `dev` ou `prod`.
