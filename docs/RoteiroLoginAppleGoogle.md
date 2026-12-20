# Roteiro: ligar "Entrar com a Apple" e "Entrar com o Google" no real

**Preparado em 20/12/2026 e atualizado no mesmo dia com a revogação em segundo plano (#741). Nada deste roteiro foi
executado.** Cada passo que muda o real precisa do ok do Cauê.
Projeto do real: `hbjkkcenbudiezmamiak` (abaixo, `REF`). CPF e CNPJ ficam fora: nada aqui leva a
`20261216120000`, `20261216153000`, `20261216170000`, `_compartilhado/documento.ts` nem as mudanças de `autenticar-senha`.

**Não use a tag `backend-v*` para isto.** Ela publica todas as funções e todas as migrações pendentes da `develop`.

## Decisões de 20/12

- **O Google fica ligado no real.** Este roteiro não o desliga em passo nenhum, nem quando algo falha no meio.
- **A proteção de nome e foto e a limpeza das entradas não terminadas vão antes**, pelo `pacote-20261220`. Já estão
  autorizadas para 21/12, se a prova da madrugada passar (a rodada das 02:38 no ambiente de teste).

> **A entrada pelo Google vai mudar para o caminho direto** (sem o endereço do Supabase na tela), em outro PR.
> **O passo do Google depende dele:** teste e botão do Google só depois de ele estar publicado. Na web as chaves são
> separadas (`APPLE_ENTRAR` e `GOOGLE_ENTRAR`): a Apple pode seguir sem o Google. No iPhone a chave é uma só
> (`FRILA_LOGIN_SOCIAL_RELEASE`) e abre os dois botões, então o passo 6 espera por ele. Quando o PR existir, reveja
> aqui o que é do Google (passos 0, 4, 5 e 6 e "Desligar").

## A regra da ordem

Primeiro o que **cancela** o acesso, depois quem o usa, e só então o que **abre** a entrada:

| Passo | O que entra | Usuário real vê botão? | Se parar aqui |
|---|---|---|---|
| 0. Painéis da Apple e do Google | cadastros | não | igual a hoje |
| 1. Cancelamento: função, segredos e, na web, só `APPLE_SERVICES_ID` | servidor e web | não | igual a hoje para quem não tem Apple |
| 2. iPhone com o #1462, sem botões | loja | não | iPhone atualizado passa a revogar |
| 3. **Parada:** decisão do Cauê sobre quem ficou na 1.2.1 ou 1.3.0 | nada | não | idem |
| 4. Abrir o provedor Apple e `LOGIN_SOCIAL_ATIVO`, teste completo com cliente restrito | entrada | não | **a entrada direta fica aberta a qualquer um** |
| 5. Botões da web | web | **sim, na web** | web com botões; iPhone sem |
| 6. Botões do iPhone | loja | **sim, no iPhone** | tudo ligado |

**Passar do passo 3 ao 4 não tem volta completa:** depois que existir uma conta criada ou ligada com a Apple, a
função nova, os segredos `APPLE_*` e o `APPLE_SERVICES_ID` da web **ficam para sempre**, mesmo com a entrada desligada.
As voltas do passo 1 só valem antes do passo 4.

## Como está o real (20/12/2026)

| O quê | Estado | De onde |
|---|---|---|
| `autenticar-social`, tabelas, limpeza e aviso por e-mail | publicados (frila-backend #730) | conferência no painel, 19/12 |
| `LOGIN_SOCIAL_ATIVO` | desligado | resposta `503 indisponivel` da função |
| Provedor **Apple** | desligado | `GET /auth/v1/settings`, 20/12 às 15:10 |
| Provedor **Google** | **ligado, e fica** | idem |
| Banco | 261 migrações, a última `20261219234000`; `pacote-20261220` não aplicado | leitura, 20/12 às 15:06 |
| O que a `excluir-conta` nova usa no banco | já existe (ver o passo 1a) | idem |
| `excluir-conta` | sem a revogação da Apple | a `main`; o publicado se confere no passo 1a |
| Web | sem botões e sem `APPLE_SERVICES_ID` | publicação de 19/12, commit `7f44f6234` |
| iPhone | 1.2.1 na loja e 1.3.0 em revisão: sem botões e sem mandar o código da Apple | loja e `frila-frontend` `b9a00d006` |

Confira o estado dos dois provedores **no painel** antes de cada passo. Não use `GET /auth/v1/authorize` para conferir:
esse pedido grava uma linha em `auth.flow_state`.

Os provedores aceitam pedidos direto no Auth, sem passar pela `autenticar-social`. `LOGIN_SOCIAL_ATIVO` e as chaves
da web **não** fecham essa porta, e a entrada direta não dispara o aviso de vínculo do Frila. Quem fecha é desligar o
provedor. **Como o Google fica ligado, essa porta já está aberta para o Google:** nada muda nos passos, mas uma conta
Google pode nascer por ela antes da hora. A da Apple só abre no passo 4.

## Antes de começar

1. Política 1.8 e Termos 1.2.3 aprovados pelo Jurídico. Vão ao ar no mesmo dia dos botões, antes do passo 5, com o texto exato.
2. Teste do Cauê no ambiente de teste, web e iPhone, **incluindo excluir a conta** e ver `apple_revogada` no log.
   A função do #741 está no `frila-dev` desde 20/12 (versão 87).
3. `frila-frontend` com o #1462 (iPhone) e o #1463 (web), que mandam o código da Apple na exclusão.
4. Cópia de segurança do real feita e verde no dia.
5. O `pacote-20261220` aplicado no real: nome e foto fora do banco, limpeza das entradas não terminadas e o aviso se a
   proteção falhar. Segue o roteiro dele, na `develop` (`supabase/operacao/pacote-20261220/ROTEIRO.md`). Autorizado para
   21/12 se a prova da madrugada passar. **Conferir depois das 05:38 UTC (02:38 de Brasília) seguintes:** uma rodada
   `succeeded` da limpeza.
6. **O nome no registro do serviço de contas (condição 1 do Jurídico).** No dia de ligar: "Write audit logs to the database"
   desligada em Authentication, e `auth.audit_log_entries` sem linha com `actor_name`. Ligada, o nome ficaria no banco por
   meses e a Política ficaria falsa.

**Volta ao Jurídico antes de mudar de plano.** A Política diz que o Frila só consulta esse registro por no máximo 7 dias, o
que vale no plano grátis e no Pro. Antes de ir ao Team ou acima, ou se a Supabase mudar a tabela de prazos ou o contrato de
dados (os 365 dias), o texto volta a ele. Publique sempre o arquivo mais novo que o Jurídico entregou.

## Passo 0: painéis (ninguém vê)

**Apple Developer:**

- `com.frila.org.app` é o App ID primário, com "Sign in with Apple".
- O Services ID `com.frila.org.app.web` e a chave de "Sign in with Apple" estão **associados a esse App ID primário**.
- O Services ID tem os **dois** domínios, `hbjkkcenbudiezmamiak.supabase.co` e `frilabr.com`, e os dois endereços de volta:
  `https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback` (entrada) e
  `https://frilabr.com/app/conta/apple-exclusao` (exclusão, que volta direto ao Frila).
- "Sign in with Apple for Email Communication": domínio e remetente dos e-mails do Frila. Sem isso, quem ocultar o
  e-mail na Apple não recebe código nem aviso.

**Google Cloud (`frila-prod`), cliente "Frila Supabase PROD (web)":** endereço de volta
`https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback` e tela de consentimento publicada. **Não conferidos.**

O caminho direto do Google (nota no começo) pode mudar este item: reveja quando o PR dele existir.

**Supabase do real, Authentication:**

- *URL Configuration*: hoje há `https://frilabr.com/app/entrar/google/retorno`, `frila-auth://auth/callback` e
  `https://frilabr.com/app/auth/callback?tx=*`. A web volta com `?tx=...`: acrescente
  `https://frilabr.com/app/entrar/apple/retorno?tx=*` e `https://frilabr.com/app/entrar/google/retorno?tx=*`.
  (Elas já passariam por serem do mesmo endereço do site; ficam explícitas.)
- *Emails*: o aviso "identity linked" do Supabase desligado. O Frila já manda o dele.

## Passo 1: o que cancela o acesso

### 1a. Publicar `excluir-conta`

Guarde antes a versão no ar. O bloco para no primeiro erro, usa uma pasta nova a cada vez e só lê o real. Rode na raiz
de uma cópia limpa do ramo `prod/pacote-apple-google`, com `SUPABASE_ACCESS_TOKEN` já no ambiente
(`read -rs SUPABASE_ACCESS_TOKEN; export SUPABASE_ACCESS_TOKEN`, sem escrever o valor no comando):

```bash
bash <<'FIM'
set -euo pipefail
REF=hbjkkcenbudiezmamiak
REVISADO=c92b65ea   # commit deste ramo que traz a excluir-conta do #741
DEVELOP=fb2a487a    # a mesma função na develop, como passou na revisão do #741
REPO=$(git rev-parse --show-toplevel)

# O que vai ser publicado é o que foi revisado
git -C "$REPO" diff --exit-code "$REVISADO" -- supabase/functions supabase/config.toml
git -C "$REPO" diff --exit-code "$DEVELOP" -- supabase/functions/excluir-conta
test -z "$(git -C "$REPO" status --porcelain)"

VOLTA=$(mktemp -d "$HOME/frila-volta-excluir-conta.XXXXXX")
mkdir "$VOLTA/supabase"

# Referência da versão no ar e a configuração de publicação (o token vai por stdin)
printf 'Authorization: Bearer %s\n' "$SUPABASE_ACCESS_TOKEN" |
  curl -sS --fail -H @- -o "$VOLTA/no-ar.json" "https://api.supabase.com/v1/projects/$REF/functions/excluir-conta"
python3 -I -c 'import json,sys; f=json.load(open(sys.argv[1])); print("versão no ar:", f["version"], "| verify_jwt:", f["verify_jwt"], "| sha:", f.get("ezbr_sha256")); sys.exit(f["verify_jwt"] is not True)' "$VOLTA/no-ar.json"

# Código no ar, os três fontes
supabase functions download excluir-conta --project-ref "$REF" --workdir "$VOLTA" --use-api
for f in excluir-conta/index.ts _compartilhado/auth.ts _compartilhado/cors.ts; do
  git -C "$REPO" show "f18c7238:supabase/functions/$f" | diff - "$VOLTA/supabase/functions/$f"
done
test ! -e "$VOLTA/supabase/functions/excluir-conta/apple.ts"
git -C "$REPO" show f18c7238:supabase/config.toml > "$VOLTA/supabase/config.toml"
echo "CONFERE. Pasta de volta: $VOLTA"
FIM
```

`f18c7238` é a `main` de antes deste pacote. **Sem a linha `CONFERE`, pare:** o real não é o que o repositório diz, ou
o download falhou. Anote a pasta, a versão e o `sha`.

Confira no banco o que a função nova usa. Só leitura, com `psql` e a conexão do real:

```sql
begin read only;
select f, has_function_privilege('postgres', f, 'execute') as executa
  from (values ('privado.registrar_pedido_de_exclusao(uuid)'), ('privado.excluir_conta(uuid)'),
               ('privado.registrar_falha_execucao(text,text,jsonb)')) v(f);
select position('privado.falha_execucao' in pg_get_functiondef('privado.verificar_saude()'::regprocedure)) > 0
       as saude_le_as_falhas;
select jobname, schedule, active from cron.job where jobname = 'verificar_saude';
rollback;
```

Esperado: três linhas com `t`, `saude_le_as_falhas` `t` e o job `*/5 * * * *` ativo (assim estava em 20/12 às 15:06).
Função que não existe faz a consulta falhar: pare.

Depois, só esta função:

```bash
supabase functions deploy excluir-conta --project-ref hbjkkcenbudiezmamiak --use-api
```

Nunca rode `deploy` sem o nome da função.

**Conferir:** excluir uma conta de prova sem Apple (nunca uma de demonstração da loja) responde `202`, e ela não entra
mais. Sem código da Apple não sai linha de log da revogação.
**Voltar (só antes do passo 4):** `supabase functions deploy excluir-conta --project-ref hbjkkcenbudiezmamiak --use-api --workdir <pasta de volta>`.
A volta é só a função: não há migração nem dado para desfazer. A versão antiga ignora o código da Apple.
**Depois do passo 4** não se volta a ela (apagaria conta Apple sem revogar): defeito na função se corrige publicando a
correção.

### 1b. Segredos das Edge Functions (só os nomes)

`APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APPLE_BUNDLE_ID`, `APPLE_SERVICES_ID`, `APPLE_WEB_REDIRECT_URI`.

Ponha os seis num arquivo fora do repositório (`umask 077`), rode
`supabase secrets set --env-file <arquivo> --project-ref hbjkkcenbudiezmamiak` e apague o arquivo.
`APPLE_WEB_REDIRECT_URI` é idêntico ao endereço de volta da exclusão do passo 0. Gravar segredo cria versão nova de
todas as funções, com o mesmo código.

**Conferir:** `supabase secrets list` mostra os seis nomes. Confira também `IP_VISITANTE_HMAC_CHAVES`, sem o qual a
`autenticar-social` recusa a web.
**Voltar (só antes do passo 4):** `supabase secrets unset <os seis nomes> --project-ref hbjkkcenbudiezmamiak`.

### 1c. Web: só `APPLE_SERVICES_ID`

No `frila-frontend`, `Web/wrangler.jsonc`, em `env.producao.vars`: `APPLE_SERVICES_ID` = `com.frila.org.app.web`.
**Sem** `APPLE_ENTRAR` nem `GOOGLE_ENTRAR`. A web aceita: a exclusão depende só do Services ID
(`Web/app/rotas/conta/dados.tsx`). Muda **um** teste, `Web/testes/conta-excluir-apple.test.ts`
("só o DEV tem o Services ID…").

O efeito para todos, mesmo sem conta Apple: antes de excluir, a web passa a perguntar ao Auth se há identidade Apple.
Se o Auth não responder, a exclusão mostra "indisponível" e a pessoa tenta de novo.

O Worker é compilado inteiro da cópia de trabalho. Antes de publicar, fixe o commit e leia tudo que entra:
`git log --oneline 7f44f6234..<commit> -- Web` (em 20/12, só o #1463). Publicar por `Web/docs/publicacao.md`.
**Anote o id desta versão (A):** é para ela que a web volta.

**Conferir:** excluir na web uma conta de prova sem Apple funciona.
**Voltar (só antes do passo 4):** versão anterior do Worker.

**O que ainda não dá para provar:** com o provedor Apple desligado não existe conta Apple no real, então a revogação
(`apple_revogada`, ver "Como ler os registros da revogação") só se prova no passo 4, antes de qualquer botão.

## Passo 2: iPhone com o #1462, sem botões

Versão depois da 1.3.0, com `FRILA_LOGIN_SOCIAL_RELEASE = NO`, liberada na loja.
**Conferir:** excluir uma conta de prova sem Apple por ela.

## Passo 3: parada, decisão do Cauê

A 1.2.1 e a 1.3.0 não mandam o código. Uma conta que usou a Apple e for excluída por elas é apagada, a Apple **não** é
revogada e **não** sai linha de log. Antes de abrir os provedores, escolher:

- **Subir a versão mínima** para a do passo 2, depois que ela estiver liberada para todos
  (`supabase/operacao/subir-versao-minima.md`). A 1.2.1 e a 1.3.0 passam a mostrar só a tela de atualização.
- **Ou aceitar**, e publicar como tirar o acesso à mão: no iPhone, Ajustes, seu nome, "Iniciar sessão com a Apple",
  Frila, parar de usar.

Na mesma decisão, o que se aceita se for preciso desligar depois do passo 6: os botões do iPhone ficam na tela, com erro,
até uma versão nova passar pela revisão (ver "Desligar").

Também antes do passo 4: a pendência de `auth.flow_state`, no fim.

## Passo 4: abrir e testar, sem botão para o público

"Cliente restrito" quer dizer que só o testador vê botão. **O servidor fica aberto** a quem chamar o Auth ou a
`autenticar-social` direto: não há hoje como limitar a entrada a contas de prova (precisaria de um gancho
`before-user-created` no Auth, que não existe). Faça a janela curta e avise antes.

**Contas de prova:** um Apple ID e uma conta Google cujos e-mails **não tenham conta no Frila real**. Com o mesmo
e-mail, o Auth liga sozinho na conta que já existe, e o teste de excluir apaga a conta de verdade.

### 4a. Abrir

1. **Apple:** ligar, com *Client IDs* `com.frila.org.app.web,com.frila.org.app` (o primeiro é o da web; o segundo, o do
   iPhone) e o *Secret Key* da seção "Segredo da Apple". **Google:** já está ligado; não mexer. O teste e o botão do
   Google esperam o caminho direto (nota no começo): até lá, não se faz a parte do Google nos passos 4 a 6.
2. `supabase secrets set LOGIN_SOCIAL_ATIVO=true --project-ref hbjkkcenbudiezmamiak` (só o texto `true`).
3. No lembrete de vencimento, acrescentar o item `PROD`.

### 4b. Web: versão com botões em 0% do tráfego

A Cloudflare deixa publicar uma versão com **0%** do tráfego e chamá-la por um cabeçalho
([Version overrides](https://developers.cloudflare.com/workers/versions-and-deployments/version-overrides/)). Assim o
teste usa o `frilabr.com` e os endereços de volta de verdade, e o público segue na versão A.

1. PR no `frila-frontend` com `APPLE_ENTRAR` = `ligado` em produção e, **só se o caminho direto do Google já estiver
   publicado**, `GOOGLE_ENTRAR` também. Muda mais um teste por chave: `Web/testes/entrar-apple.test.ts`
   ("liga APPLE_ENTRAR apenas no DEV…") e `entrar-google.test.ts` ("…mantém ausentes em producao").
2. Do commit revisado desse PR: `CLOUDFLARE_ENV=producao npm run build`, depois `wrangler versions upload` (pelo script
   do time). Anote o id (B). **Não use `wrangler deploy`**, que põe 100%.
3. `wrangler versions deploy <A>@100% <B>@0%`.
4. No navegador do computador, uma extensão que acrescente, só para `frilabr.com`, o cabeçalho
   `Cloudflare-Workers-Version-Overrides: frila-web="<B>"`.
5. **Conferir antes de testar:** com o cabeçalho, `/app/entrar` mostra os botões ligados em B; sem ele (janela sem a
   extensão), nenhum.

Ninguém publica a web enquanto durar o teste. Quem souber o id B também vê os botões: não o divulgue.
Este caminho vem da documentação da Cloudflare e **não foi testado**. Se não funcionar, **não há hoje outro jeito
seguro de testar a web no real sem botão público**: pare, feche (4d) e peça um plano novo.
**Não troque `APPLE_WEB_REDIRECT_URI` por outro endereço.** A `excluir-conta` aceita um endereço só: trocá-lo faz a web
pública deixar de revogar na Apple, e já pode existir conta criada direto no Auth. Um Worker de homologação só serve
depois de a função aceitar mais de um endereço.

### 4c. iPhone: compilação instalada por cabo

A mesma versão do passo 2, com a chave ligada só na compilação, sem subir para a loja nem para o TestFlight
(em `frila-frontend/iOS`, com o `Secrets.xcconfig` do real):

```bash
xcodegen generate
xcodebuild -scheme Frila-Prod -destination 'id=<UDID>' -derivedDataPath <pasta temporária> \
  -allowProvisioningUpdates FRILA_LOGIN_SOCIAL_RELEASE=YES build
xcrun devicectl device install app --device <UDID> <pasta temporária>/Build/Products/Release-Prod-iphoneos/Frila.app
```

Ela substitui o Frila da loja naquele aparelho; no fim, reinstale o da loja. **Não testado:** se a assinatura de
desenvolvimento aceita a configuração `Release-Prod`.

### 4d. O teste, nos dois clientes e nos dois provedores

Para cada par (web e iPhone; Apple e Google):

1. Entrar e criar a conta de prova.
2. Sair e entrar de novo: cai na **mesma** conta, sem cadastro.
3. Excluir. Com a Apple, o log da `excluir-conta` tem que dizer `apple_revogada` (até uns 40 s depois da resposta;
   ver a seção abaixo), e o Frila some de "Iniciar sessão com a Apple". Com o Google não há revogação nem linha de log.

E uma vez com "Ocultar meu e-mail" na Apple: o código e os e-mails chegam.

**Qualquer falha fecha:** desligar o provedor **Apple** (seção "Desligar"),
`supabase secrets unset LOGIN_SOCIAL_ATIVO --project-ref hbjkkcenbudiezmamiak`,
`wrangler versions deploy <A>@100%`. O Google continua ligado. Função, segredos e `APPLE_SERVICES_ID` ficam.

## Passo 5: botões da web

`wrangler versions deploy <B>@100%`: publica exatamente a versão testada. Junte o PR do 4b.
**Conferir:** `frilabr.com/app/entrar`, sem extensão, mostra os botões testados; entrar com cada um.
**Voltar:** `wrangler versions deploy <A>@100%`. Saem só as chaves de entrada; a exclusão continua revogando.
Se a web tiver sido publicada outra vez depois de A, não volte versão: publique de novo **sem** `APPLE_ENTRAR` e
`GOOGLE_ENTRAR`, mantendo `APPLE_SERVICES_ID`. **Nunca** volte para uma versão anterior a A: ela exclui sem mandar o
código à Apple.

## Passo 6: botões do iPhone

`FRILA_LOGIN_SOCIAL_RELEASE = YES` em `iOS/Configurations/Prod.xcconfig`, com o `ConformidadeReleaseTests` ajustado
(hoje ele reprova `YES` no Prod). O passo 4 tem que estar no ar antes de mandar à revisão: o revisor toca nos botões.
Na loja, Google só aparece junto com a Apple.

**Não há volta rápida.** Não existe chave remota: quem instalou continua vendo os botões. Pausar a liberação gradual não
impede a atualização manual. Voltar é mandar versão nova com `NO` e esperar a revisão.

Android: opção de compilação, só o Google em versão de loja, e o app não é distribuído hoje.

## Como ler os registros da revogação

**Onde:** painel do real, Edge Functions, `excluir-conta`, Logs. A resposta `202` sai **sem esperar a Apple**: a linha
aparece depois dela, em até uns 40 s (20 s para a troca do código e 20 s para a revogação). O `202` não prova nada
sobre a Apple.

**Prova é a linha `apple_revogada`** (e o Frila sumir de "Iniciar sessão com a Apple"). Sem linha nenhuma não é prova:
o app não mandou o código (1.2.1 e 1.3.0), ou o processo foi encerrado antes de terminar.

Exemplos (os números são ilustrativos):

```
excluir-conta: apple_revogada troca_ms=410 revogacao_ms=380 revogacao=ok
excluir-conta: apple_revogada troca_ms=900 revogacao_ms=6671,350 revogacao=revogacao_sem_resposta,ok
excluir-conta: apple_nao_revogada motivo=token_recusado status=400 erro=invalid_client passo=troca troca_ms=300
excluir-conta: apple_nao_revogada motivo=prazo_estourado passo=troca troca_ms=20001
```

| Campo | O que é |
|---|---|
| `passo` | onde parou: `troca` (código pelo token) ou `revogacao` |
| `troca_ms` | quanto durou a troca do código, em milissegundos |
| `revogacao_ms` | quanto durou cada tentativa de revogar, até 3, separadas por vírgula |
| `revogacao` | como terminou cada tentativa, na mesma ordem (`ok` ou o motivo) |
| `motivo` | por que não revogou |
| `status`, `erro` | o que a Apple respondeu (status HTTP e código OAuth) |

| `motivo` | O que quer dizer | Alerta à equipe |
|---|---|---|
| `nao_configurada` | falta segredo `APPLE_*` | sim |
| `chave_invalida` | `APPLE_PRIVATE_KEY` não é uma chave legível | sim |
| `token_recusado` | a Apple recusou a troca; `invalid_client` é configuração, `5xx` é a Apple | sim, menos com `erro=invalid_grant` (código vencido ou já usado) |
| `revogacao_recusada` | a Apple recusou a revogação | sim |
| `resposta_invalida`, `id_token_invalido` | a Apple respondeu algo que não serve | sim |
| `apple_fora_do_ar` | falha de rede | sim |
| `prazo_estourado` | o passo passou de 20 s (na revogação: nada chegou a ser enviado) | sim |
| `prazo_estourado_sem_resposta` | o prazo do passo cortou uma tentativa no meio | sim |
| `revogacao_sem_resposta` | a tentativa passou de um terço do prazo sem resposta | sim |
| `outra_conta_apple` | o código é de outro Apple ID | não |
| `sem_identidade_apple`, `pedido_invalido` | a conta não tem Apple, ou o app mandou campo errado | não |

Duas outras linhas são defeito nosso: `não gravei o rastro da falha da Apple` (não haverá alerta) e
`a revogação da Apple parou num erro inesperado`.

**O alerta:** a falha vira uma linha em `privado.falha_execucao`, sem conta, e-mail, código ou token, guardada por 60
dias. O `verificar_saude` (a cada 5 minutos) manda por e-mail o alerta `falha_execucao_edge_function`, no máximo um por
hora, o mesmo para qualquer função: o e-mail não diz que foi a Apple. Para saber:

```sql
begin read only;
select criada_em at time zone 'America/Sao_Paulo' as quando, detalhes
  from privado.falha_execucao
 where origem = 'excluir_conta' and codigo = 'apple_nao_revogada'
 order by criada_em desc limit 20;
rollback;
```

**Se falhou:** a conta já foi apagada, o Frila não guarda token da Apple e o registro não diz de quem era. Não há como
repetir a revogação; quem pedir tira o acesso no iPhone (Ajustes, seu nome, "Iniciar sessão com a Apple", Frila).
Corrija a causa e teste de novo com uma conta de prova.

## Desligar

**Desligar o provedor Apple no Auth do real corta toda entrada nova pela Apple.** Pelo painel, ou, sem deixar o token
na linha do comando:

```bash
printf 'Authorization: Bearer %s\n' "$SUPABASE_ACCESS_TOKEN" |
  curl -sS --fail -o /dev/null -w '%{http_code}\n' -X PATCH -H @- -H 'Content-Type: application/json' \
  -d '{"external_apple_enabled": false}' \
  https://api.supabase.com/v1/projects/hbjkkcenbudiezmamiak/config/auth
```

**O Google fica ligado** (decisão de 20/12). Se o defeito for na entrada pelo Google, chame o Cauê: só com decisão nova
se desliga (`external_google_enabled`, no mesmo pedido).

Sem `set -x`. **Em seguida, `supabase secrets unset LOGIN_SOCIAL_ATIVO --project-ref hbjkkcenbudiezmamiak`**, para a pessoa ver uma mensagem em vez de uma
página de erro. Depois, a web volta às chaves desligadas (passo 5, "Voltar").

`LOGIN_SOCIAL_ATIVO` e a volta da web **também tiram a entrada pelo Google feita pelo Frila** (o provedor segue ligado
no Auth). Antes do passo 5 é o estado de hoje; com o botão do Google já aberto ao público, só com o ok do Cauê.

O que a pessoa vê com o botão ainda na tela (lido no código, não testado). A primeira coluna é para o provedor
desligado; com o Google ligado e sem `LOGIN_SOCIAL_ATIVO`, o que aparece no botão do Google não foi conferido:

| | Só provedores desligados | Também sem `LOGIN_SOCIAL_ATIVO` |
|---|---|---|
| Apple no iPhone | a folha da Apple e depois "Não foi possível concluir a entrada agora. Tente novamente ou use e-mail e senha." | a mesma mensagem |
| Google no iPhone | uma janela de navegador com o erro técnico do Auth; a pessoa precisa fechar | a mesma mensagem acima |
| Web | o erro técnico do Auth | volta à entrada com "indisponível" |

Também **não** se desfaz: sessão aberta continua aberta, e quem só tem entrada social fica sem entrar até religar, ou
cria senha em "Esqueci minha senha" (inferência, não testado). A exclusão continua revogando na Apple.

## Segredo da Apple: validade, renovação e aviso

São **dois** segredos, da mesma chave `.p8`:

| Segredo | Onde | Vence? | Se vencer ou faltar |
|---|---|---|---|
| *Secret Key* do provedor Apple (JWT) | Auth do projeto | **sim, no máximo 6 meses** | para a entrada com a Apple na web; a entrada nativa do iPhone não usa esse segredo (inferência pelo código do Auth) |
| `APPLE_PRIVATE_KEY` (o `.p8`) | Edge Functions | não; só se a chave for revogada na Apple | a conta é excluída sem revogar, com `apple_nao_revogada` no log |

- **Ambiente de teste:** emitido em 24/11/2026, vence em **23/05/2027 às 20:17 UTC** (180 dias).
- **Gerar o do real**, com a saída numa pasta temporária privada, fora do repositório:

  ```bash
  D=$(mktemp -d)
  python3 -I ~/.config/frila/bin/apple-client-secret.py <chave.p8> <TEAM_ID> <KEY_ID> com.frila.org.app.web "$D/apple.jwt" 180
  pbcopy < "$D/apple.jwt"   # colar no provedor Apple, sem abrir o arquivo
  rm -rf "$D"; printf '' | pbcopy
  ```

  O script não imprime a chave nem o token, e mostra a data de vencimento.
- **Renovar:** o mesmo, antes de vencer. Não há renovação automática.
- **Quem avisa:** o Worker `frila-lembrete-segredos` (`lembrete-segredos-cloudflare/`, na `develop`) roda todo dia às
  9h de Brasília e posta em `#alertas-prod` a partir de 14 dias antes. **Hoje ele só tem a data do ambiente de teste.**
  No passo 4a, acrescente o item `PROD` com `vence_em` em `wrangler.jsonc` e publique. Ponha também na agenda.
  Que o Worker está no ar hoje **não foi conferido**.

## Pendências

- **O caminho direto do Google:** em outro PR; o passo do Google espera por ele.
- **`auth.flow_state` no real:** a limpeza entra com o `pacote-20261220` ("Antes de começar", item 5). Depois da
  primeira rodada, conferir que ela deu `succeeded`; o roteiro do pacote diz como.
