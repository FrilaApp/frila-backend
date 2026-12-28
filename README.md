# frila-backend

Servidor do **Frila**, em Supabase. Tem o banco de dados e as migrações, as regras de vaga,
turno e check-in, as funções do servidor, os avisos no celular e por e-mail, os testes e os
alertas.

O Frila liga bares, restaurantes e eventos do Distrito Federal a profissionais por turno. A
entrada é por e-mail e senha; em aparelho novo, o servidor pede também um código enviado por
e-mail.

O que o produto é hoje está em
[`produto/AGORA.md`](https://github.com/FrilaApp/frila-docs/blob/main/produto/AGORA.md), e o
trabalho em andamento, no [Trello](https://trello.com/b/TQ5MBmop/frila). Os dois links têm
acesso só do time.

## Rodar

Precisa de Docker, da [CLI do Supabase](https://supabase.com/docs/guides/local-development)
(a CI usa a 2.121.0) e do [Deno](https://deno.com) 2.

```bash
cp .env.example .env      # preencha AGENDADOR_SECRET com um valor qualquer, só para o local
supabase start            # sobe o banco, o login, a API e a caixa de e-mail local
supabase db reset         # recria o banco: migrações e dados de teste
supabase test db          # testes do banco (pgTAP)
./scripts/ciclo-completo.sh   # fluxo por HTTP: conta, vaga, candidatura e recusas
deno test --allow-all --lock=deno.lock --frozen supabase/functions/ supabase/templates/
```

- Os e-mails do ambiente local não saem de verdade: aparecem em http://127.0.0.1:54324.
- O `ciclo-completo.sh` precisa do `AGENDADOR_SECRET`, que ele grava no banco local.
- `supabase stop` desliga tudo.
- No macOS sem Docker Desktop, o [Colima](https://github.com/abiosoft/colima) funciona
  (`brew install colima docker` e
  `colima start --cpu 4 --memory 8 --vm-type vz --vz-rosetta`). Deixe o repositório dentro do
  seu `$HOME`: fora dele o `supabase test db` não enxerga os testes e responde `NOTESTS`.
- Se o `supabase start` falhar ao montar o `docker.sock`, use `supabase start -x vector,logflare`.

Os usuários e cenários de teste estão em [`supabase/README.md`](supabase/README.md). Essas contas
não têm senha: a entrada nelas é só pelo código.

## Estrutura

```
supabase/
├── migrations/    Esquema e regras do banco. Migração aplicada não se edita
├── functions/     Funções do servidor (Edge Functions, em Deno)
├── templates/     Modelos dos e-mails de acesso e a página do código
├── tests/         Testes do banco (pgTAP)
├── operacao/      Roteiros e SQL de operação
├── seed.sql       Dados que todo ambiente precisa (vai também para os remotos)
└── cenarios.sql   Dados de teste (só local e CI)

contrato/                      Cópia do contrato da API (openapi.yaml)
scripts/                       Testes de fluxo e de corrida, publicação, backup e operação
docs/                          Runbooks, decisões e guias
vigia-cloudflare/              Vigia externo da saúde do servidor (Worker da Cloudflare)
lembrete-segredos-cloudflare/  Aviso de chave perto de vencer (Worker da Cloudflare)
.github/workflows/             CI, publicação, backup e alertas
```

As funções em `supabase/functions/`:

| Assunto | Funções |
|---|---|
| Entrada e conta | `autenticar-senha`, `confirmar-dispositivo-otp`, `reenviar-dispositivo-otp`, `definir-senha`, `revogar-dispositivos`, `autenticar-social` (ainda não no ar), `entrar-demonstracao` (revisão da loja) |
| Avisos | `despachar`, `enviar-push`, `enviar-email` |
| Fotos | `enviar-midia`, `ler-midia`, `moderar-midia` |
| Dados da pessoa e relatórios | `excluir-conta`, `exportar-meus-dados`, `exportar-turnos` |
| Manutenção | `saude`, `limpar-contas-orfas`, `expurgar-midias`, `tocar-alerta` |

## Ambientes

| Ambiente | Para quê |
|---|---|
| local | A máquina de cada pessoa, com `supabase start` |
| `frila-dev` | Compartilhado pelo time, para integrar com os apps |
| `frila-prod` | Produção |

### Limites do plano gratuito do Supabase

No plano gratuito são no máximo dois projetos ativos, o projeto pausa depois de 1 semana sem
uso, não há backup automático e as cotas são somadas na organização (o uso do `frila-dev`
consome a cota do `frila-prod`). Os números estão na
[página de preços](https://supabase.com/pricing), e a escolha do plano, em
[`docs/decisoes/D03-plano-do-supabase.md`](docs/decisoes/D03-plano-do-supabase.md).

## Como se publica

Migração e função não são aplicadas à mão. O workflow
[`Entrega`](.github/workflows/entrega.yml) faz isso:

| Quando | O que acontece |
|---|---|
| Merge na `develop` que muda o banco ou as funções | Publica no `frila-dev` |
| Tag `backend-v*` num commit da `develop` | Publica no `frila-prod`, depois da aprovação de um revisor |

As migrações vão pelo `scripts/aplicar-remoto.sh`, e não por `supabase db push`. Os segredos
de cada projeto são configurados à parte, uma vez (veja o começo do workflow).

Cada conta faz até 60 escritas por minuto. Num projeto novo, confira que o papel
`authenticator` tem `pgrst.db_pre_request=requisicao.conferir_limite`.

**Desvio.** O `scripts/desvio.sh` compara o banco remoto com o que as migrações constroem e
acusa o que foi mudado por fora. Roda depois de cada publicação e uma vez por dia no
`frila-dev`.

A janela que impede publicar em produção de quinta a domingo, das 16h às 2h, está desligada.
Como religar e como voltar uma versão:
[`docs/RunbookHotfixERollback.md`](docs/RunbookHotfixERollback.md).

## Como se trabalha

- A branch nasce de `origin/develop` (`<tipo>/<assunto>`) e o PR vai para `develop`. A `main`
  recebe só releases.
- Um assunto por PR, pequeno. Lógica nova entra com teste.
- Mudou uma função pública da API? O contrato muda junto, primeiro no `frila-docs`.
- As regras completas, para pessoas e agentes de IA, estão no [`AGENTS.md`](AGENTS.md).

## Onde está o resto

| O quê | Onde |
|---|---|
| Versões | [`CHANGELOG.md`](CHANGELOG.md) |
| Apps iPhone, Android e web | [`FrilaApp/frila-frontend`](https://github.com/FrilaApp/frila-frontend) |
| Produto e contrato da API (acesso só do time) | [`FrilaApp/frila-docs`](https://github.com/FrilaApp/frila-docs) |
| Backup diário e restauração | [`docs/BackupDoProd.md`](docs/BackupDoProd.md) e o [ensaio](.github/workflows/ensaio-backup.yml) |
| Página semanal de números e métricas | [`docs/PainelDeNumeros.md`](docs/PainelDeNumeros.md). A regra que deixa contas de teste fora: [`contas-de-teste`](supabase/operacao/contas-de-teste/LEIA-ME.md) |
| Incidentes e plantão | [`docs/RUNBOOK-INCIDENTES.md`](docs/RUNBOOK-INCIDENTES.md) e [`docs/RunbookPlantao.md`](docs/RunbookPlantao.md) |

## Time

Cauê Carneiro · Fabrício Tosta · João Paulo Albuquerque · Matheus Silva
— FrilaApp.
