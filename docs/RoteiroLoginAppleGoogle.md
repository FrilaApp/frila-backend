# Roteiro: ligar "Entrar com a Apple" e "Entrar com o Google" no real

**Preparado em 20/12/2026. Nada deste roteiro foi executado.** Cada passo que muda o real precisa do ok do Cauê.
Projeto do real: `hbjkkcenbudiezmamiak` (abaixo, `REF`). CPF e CNPJ ficam fora: nada aqui leva a
`20261216120000`, `20261216153000`, `20261216170000`, `_compartilhado/documento.ts` nem as mudanças de `autenticar-senha`.

**Não use a tag `backend-v*` para isto.** Ela publica todas as funções e todas as migrações pendentes da `develop`.

## Como está o real hoje

| O quê | Estado | De onde |
|---|---|---|
| `autenticar-social`, tabelas, limpeza e aviso por e-mail | publicados, desligados (frila-backend #730) | conferência no painel, 19/12 |
| `LOGIN_SOCIAL_ATIVO` | desligado: a função responde `503 indisponivel` | POST sem efeito, 20/12 |
| Provedor **Apple** na entrada | desligado | `GET /auth/v1/authorize?provider=apple`, 20/12 |
| Provedor **Google** na entrada | **já ligado** | mesmo pedido com `google`, 20/12 |
| `excluir-conta` | sem a revogação da Apple (#732) | a `main`; o código publicado se confere no passo 1 |
| Web | sem botões (`/app/entrar/apple` e `/google` dão 404) | 20/12 |
| iPhone | 1.2.1 na loja e 1.3.0 em revisão: sem botões e sem mandar o código da Apple | loja e `frila-frontend` `b9a00d006` |

Os provedores aceitam pedidos direto no Auth, sem passar pela `autenticar-social`. `LOGIN_SOCIAL_ATIVO` e as chaves
da web **não** fecham essa porta. Quem fecha é desligar o provedor. Uma entrada feita direto no Auth também não dispara
o aviso de vínculo do Frila.

## Antes de começar

1. Texto do Jurídico (Política e Termos) aprovado e publicado. A entrada social não vai a usuário real antes dele.
2. Teste do Cauê no ambiente de teste, web e iPhone, **incluindo excluir a conta** e ver `apple_revogada` no log.
3. `frila-frontend`: a `main` usada na web e no iPhone precisa ter o #1462 (iPhone) e o #1463 (web), que mandam o
   código da Apple na exclusão. A web publicada em 19/12 e a 1.3.0 são anteriores aos dois.
4. Cópia de segurança do real feita e verde no dia.

## Ordem e efeito de cada passo

| Passo | Muda | Usuário real vê botão? | Se parar aqui |
|---|---|---|---|
| 1. `excluir-conta` | função | não | igual a hoje |
| 2. Segredos da Apple | variáveis | não | igual a hoje |
| 3. Provedores | entrada do Auth | não | a porta direta do Auth passa a aceitar a Apple também |
| 4. `LOGIN_SOCIAL_ATIVO` | variável | não | a `autenticar-social` passa a responder |
| 5. iPhone com o #1462, botões desligados | loja | não | exclusão pelo iPhone passa a revogar em quem atualizou |
| 6. Chaves da web | Worker da web | **sim, na web** | web com botões; iPhone sem |
| 7. iPhone com os botões | loja | **sim, no iPhone** | tudo ligado |

A web mostra os botões só no passo 6. O iPhone, só na versão do passo 7: a chave é de compilação, o servidor não a muda.

## Passo 1: publicar `excluir-conta`

**1.1 Guarde a versão que está no ar** (é a volta). Só leitura:

```bash
REF=hbjkkcenbudiezmamiak
VOLTA="$HOME/frila-volta-excluir-conta"; mkdir -p "$VOLTA/supabase"
supabase functions download excluir-conta --project-ref "$REF" --workdir "$VOLTA" --use-api
git show f18c7238:supabase/functions/excluir-conta/index.ts | diff - "$VOLTA/supabase/functions/excluir-conta/index.ts"
```

`f18c7238` é a `main` de antes deste pacote. Se houver diferença, **pare**: o real não é o que o repositório diz.

**1.2 Publique, só esta função**, de uma cópia limpa do ramo `prod/pacote-apple-google`:

```bash
git status --short   # tem que sair vazio
supabase functions deploy excluir-conta --project-ref "$REF" --use-api
```

Nunca rode `deploy` sem o nome da função. O `config.toml` mantém `verify_jwt = true` nela.

**Conferir:** `curl -s -o /dev/null -w '%{http_code}' https://$REF.supabase.co/functions/v1/excluir-conta` dá `401`.
Exclua uma conta de prova criada para isso (nunca uma de demonstração da loja): resposta `202` e a conta não entra mais.

**Voltar:** `supabase functions deploy excluir-conta --project-ref "$REF" --use-api --workdir "$VOLTA"`.
Os segredos do passo 2 podem ficar: a função antiga não os lê.

## Passo 2: segredos das Edge Functions (só os nomes)

`APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APPLE_BUNDLE_ID`, `APPLE_SERVICES_ID`, `APPLE_WEB_REDIRECT_URI`.

Ponha os seis num arquivo fora do repositório (`umask 077`), rode
`supabase secrets set --env-file <arquivo> --project-ref "$REF"` e apague o arquivo. Gravar segredo cria versão nova de
todas as funções, com o mesmo código.

`APPLE_WEB_REDIRECT_URI` tem que ser idêntico ao endereço de volta da exclusão cadastrado no passo 3.

**Conferir:** `supabase secrets list --project-ref "$REF"` mostra os seis nomes.
**Voltar:** `supabase secrets unset <nomes> --project-ref "$REF"`. A exclusão segue funcionando, e o log passa a dizer
`apple_nao_revogada motivo=nao_configurada`.

## Passo 3: painéis e provedores

**No Apple Developer:**

- App ID `com.frila.org.app` com "Sign in with Apple".
- Services ID `com.frila.org.app.web`: domínio `hbjkkcenbudiezmamiak.supabase.co` e **dois** endereços de volta,
  `https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback` (entrada) e
  `https://frilabr.com/app/conta/apple-exclusao` (exclusão).
- "Sign in with Apple for Email Communication": cadastre o domínio e o remetente dos e-mails do Frila. Sem isso, quem
  ocultar o e-mail na Apple não recebe código nem aviso.

**No Google Cloud (`frila-prod`), cliente "Frila Supabase PROD (web)":**

- Endereço de volta `https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback`.
- Tela de consentimento publicada. Os dois itens **não foram conferidos**.

**No Supabase do real, Authentication:**

- **Apple:** ligar. *Client IDs*, nesta ordem: `com.frila.org.app.web,com.frila.org.app`. O primeiro é o usado pela web;
  o segundo é o do iPhone. *Secret Key*: o JWT da seção "Segredo da Apple".
- **Google:** já está ligado. Não mude o cliente; só confira.
- **URL Configuration:** hoje há `https://frilabr.com/app/entrar/google/retorno`, `frila-auth://auth/callback` e
  `https://frilabr.com/app/auth/callback?tx=*`. A volta da Apple na web já é aceita por ser do mesmo endereço do site;
  para ficar explícito, acrescente `https://frilabr.com/app/entrar/apple/retorno`.
- **Emails, aviso de "identity linked" do Supabase:** deixar desligado. O Frila já manda o próprio aviso, e com os dois a
  pessoa recebe dois e-mails.

**Conferir:** `GET /auth/v1/authorize?provider=apple` deixa de responder "provider is not enabled" e redireciona à Apple.
Cada pedido desses pode criar um registro temporário no Auth: faça uma vez só.
**Voltar:** desligar o provedor Apple. Contas já criadas com a Apple deixam de entrar por ela enquanto estiver desligado.

## Passo 4: `LOGIN_SOCIAL_ATIVO`

```bash
supabase secrets set LOGIN_SOCIAL_ATIVO=true --project-ref "$REF"
```

Vale só o texto `true`.
**Conferir:** `curl -s -X POST -H 'Content-Type: application/json' -d '{}' https://$REF.supabase.co/functions/v1/autenticar-social`
passa de `503 indisponivel` para `422 campo_invalido`. Não grava nada.
**Voltar:** `supabase secrets unset LOGIN_SOCIAL_ATIVO --project-ref "$REF"`.

## Passo 5: iPhone que manda o código da Apple

Versão depois da 1.3.0, com o #1462, ainda com `FRILA_LOGIN_SOCIAL_RELEASE = NO`. Vem **antes** dos botões da web porque
uma conta criada com a Apple na web pode ser excluída pelo iPhone, e a 1.2.1 e a 1.3.0 não mandam o código. Nesse caso
a conta é apagada, a Apple **não** é revogada e **não** sai linha de log. Quem não atualizar continua assim; para fechar,
só subindo a versão mínima (`supabase/operacao/subir-versao-minima.md`), decisão à parte.

## Passo 6: chaves da web (os botões aparecem)

No `frila-frontend`, `Web/wrangler.jsonc`, em `env.producao.vars`: `APPLE_SERVICES_ID` = `com.frila.org.app.web`,
`APPLE_ENTRAR` = `ligado`, `GOOGLE_ENTRAR` = `ligado`. Três testes hoje exigem que elas **não** existam em produção e
mudam no mesmo PR: `Web/testes/entrar-apple.test.ts`, `entrar-google.test.ts` e `conta-excluir-apple.test.ts`.
Publicar por `Web/docs/publicacao.md`.

**Conferir:** `frilabr.com/app/entrar` mostra os dois botões; entrar com cada um; excluir uma conta de prova da Apple e
ver `excluir-conta: apple_revogada` no log.
**Voltar:** voltar a versão do Worker (`wrangler rollback`, mesmo documento).

## Passo 7: iPhone com os botões

`FRILA_LOGIN_SOCIAL_RELEASE = YES` em `iOS/Configurations/Prod.xcconfig`, com o `ConformidadeReleaseTests` ajustado
(hoje ele reprova `YES` no Prod). Os passos 1 a 4 têm que estar no ar **antes** de mandar à revisão: o revisor toca nos
botões. Na loja, Google só aparece junto com a Apple.
**Voltar:** não há chave remota. Pausar a liberação gradual ou publicar versão com `NO`. Com o servidor desligado, os
botões ficam e dão erro.

Android: opção de compilação, só o Google em versão de loja, e o app não é distribuído hoje.

## Desligar tudo num passo só

**Desligue os dois provedores no Auth do real** (painel, ou uma chamada):

```bash
curl -s -o /dev/null -w '%{http_code}\n' -X PATCH "https://api.supabase.com/v1/projects/$REF/config/auth" \
  -H "Authorization: Bearer $SUPABASE_ACCESS_TOKEN" -H 'Content-Type: application/json' \
  -d '{"external_apple_enabled": false, "external_google_enabled": false}'
```

Isso fecha a entrada nova por Apple e Google em todos os caminhos: web, iPhone, Android, função e Auth direto.
**Não** faz três coisas:

- os botões continuam na tela e dão erro (a web sai com `wrangler rollback`; o iPhone, só com versão nova);
- sessão já aberta continua aberta;
- quem só tem entrada social fica sem entrar até religar, ou cria senha em "Esqueci minha senha" (inferência, não testado).

A exclusão de conta continua revogando na Apple: ela fala com a Apple direto, sem o provedor do Auth.

## Segredo da Apple: validade, renovação e aviso

São **dois** segredos diferentes, feitos da mesma chave `.p8`:

| Segredo | Onde | Vence? | Se vencer ou faltar |
|---|---|---|---|
| *Secret Key* do provedor Apple (JWT) | Auth do projeto | **sim, no máximo 6 meses** | para a entrada com a Apple na web; a entrada nativa do iPhone não usa esse segredo (inferência pelo código do Auth) |
| `APPLE_PRIVATE_KEY` (o `.p8`) | Edge Functions | não; só se a chave for revogada na Apple | a conta é excluída sem revogar, com `apple_nao_revogada` no log |

- **Ambiente de teste:** emitido em 24/11/2026, vence em **23/05/2027 às 20:17 UTC** (180 dias).
- **Gerar o do real:** `python3 -I ~/.config/frila/bin/apple-client-secret.py <chave.p8> <TEAM_ID> <KEY_ID>
  com.frila.org.app.web <saida> 180`. O script não imprime a chave nem o token, e mostra a data de vencimento.
  Cole o conteúdo de `<saida>` no provedor Apple e apague o arquivo.
- **Renovar:** o mesmo comando, antes de vencer, e colar de novo. Não há renovação automática.
- **Quem avisa:** o Worker `frila-lembrete-segredos` (`lembrete-segredos-cloudflare/`, na `develop`) roda todo dia às
  9h de Brasília e posta em `#alertas-prod` a partir de 14 dias antes. **Hoje ele só tem a data do ambiente de teste.**
  No passo 3, acrescente o item `PROD` com `vence_em` em `wrangler.jsonc` e publique. Ponha também na agenda.
  Que o Worker está no ar hoje **não foi conferido**.
