# Roteiro: ligar "Entrar com a Apple" e "Entrar com o Google" no real

**Preparado em 20/12/2026 e atualizado em 24/12/2026.** No real já estão o passo 0 (com as ressalvas dele) e o passo 1
(1a, 1b e 1c), todos de 24/12, e o passo 3 está decidido. Faltam os passos 2, 4, 5 e 6. Cada passo ainda
por fazer que mude o real precisa do ok de um sócio.
Projeto do real: `hbjkkcenbudiezmamiak` (abaixo, `REF`). CPF e CNPJ ficam fora: nada aqui leva a
`20261216120000`, `20261216153000`, `20261216170000`, `_compartilhado/documento.ts` nem as mudanças de `autenticar-senha`.

**Não use a tag `backend-v*` para isto.** Ela publica todas as funções e todas as migrações pendentes da `develop`.

## Decisões de 20/12

- **O Google fica ligado no real.** Este roteiro não o desliga em passo nenhum, nem quando algo falha no meio.
- **A proteção de nome e foto e a limpeza das entradas não terminadas vão antes**, pelo `pacote-20261220`. Já estão
  autorizadas para 21/12, se a prova da madrugada passar (a rodada das 02:38 no ambiente de teste). **Aplicado no real
  em 21/12 às 04:00 (Brasília)** (frila-backend #744).

> **A entrada pelo Google vai mudar para o caminho direto** (sem o endereço do Supabase na tela). No teste ele já existe
> na web (frila-frontend #1464) e no iPhone (#1466). Para o real, o #1469 (21/12) pôs o `client_id` do cliente de Prod na
> web (`env.producao.vars`) e no iPhone (`Prod.xcconfig`), com tudo desligado, e registra que o endereço
> `https://frilabr.com/app/entrar/google/retorno` foi autorizado no cliente web do Google Cloud. **Falta** conferir os
> *Client IDs* aceitos (web e iOS) pelo provedor Google do Auth do real e ligar.
> **O passo do Google depende disso:** teste e botão do Google só depois do caminho direto conferido no real. Na web as
> chaves são separadas (`APPLE_ENTRAR` e `GOOGLE_ENTRAR`): a Apple pode seguir sem o Google. No iPhone a chave é uma só
> (`FRILA_LOGIN_SOCIAL_RELEASE`) e abre os dois botões, então o passo 6 espera por ele.

## A regra da ordem

Primeiro o que **cancela** o acesso, depois quem o usa, e só então o que **abre** a entrada:

| Passo | O que entra | Usuário real vê botão? | Se parar aqui |
|---|---|---|---|
| 0. Painéis da Apple e do Google (**feito 24/12**, ver ressalvas) | cadastros | não | igual a hoje |
| 1. Cancelamento: função, segredos e, na web, só `APPLE_SERVICES_ID` (**feito 24/12**) | servidor e web | não | igual a hoje para quem não tem Apple |
| 2. iPhone com o #1462, sem botões | loja | não | iPhone atualizado passa a revogar |
| 3. Quem ficou na 1.3.0 ou anterior (**decidido 24/12:** ninguém é obrigado a atualizar) | nada | não | idem |
| 4. Política 1.8 no ar; abrir o provedor Apple e `LOGIN_SOCIAL_ATIVO`; teste com a Apple | entrada | não | **a entrada direta fica aberta a qualquer um** |
| 5. Botão da Apple na web, **no mesmo dia do passo 4** | web | **sim, na web** | web com botões; iPhone sem |
| 6. Botões do iPhone | loja | **sim, no iPhone** | tudo ligado |

**Passar do passo 3 ao 4 não tem volta completa:** depois que existir uma conta criada ou ligada com a Apple, a
função nova, os segredos `APPLE_*` e o `APPLE_SERVICES_ID` da web **ficam para sempre**, mesmo com a entrada desligada.
As voltas do passo 1 só valem antes do passo 4.

## Como está o real (24/12/2026)

| O quê | Estado | De onde |
|---|---|---|
| `autenticar-social`, tabelas, limpeza e aviso por e-mail | publicados (frila-backend #730) | conferência no painel, 19/12 |
| `LOGIN_SOCIAL_ATIVO` | ausente (entrada desligada) | conferência de 24/12 |
| Provedor **Apple** | desligado | idem |
| Provedor **Google** | **ligado, e fica** | idem |
| Banco | 265 migrações, a última `20261220180000` (aplicada sozinha em 24/12 à 01:00); `pacote-20261220` aplicado em 21/12 e a limpeza diária conferida em 22/12 | frila-backend #744 e #774 |
| `excluir-conta` | **a que revoga a Apple** (commit `e32fd64d`), publicada em 24/12 | passo 1a |
| Segredos `APPLE_*` e `IP_VISITANTE_HMAC_CHAVES` | presentes (os seis `APPLE_*` gravados em 24/12) | passo 1b |
| Web | sem botões; com `APPLE_SERVICES_ID` | publicação de 24/12, commit `36ed44463` (passo 1c) |
| Exclusão de conta | provada pela web, sem Apple, em 24/12; a revogação na Apple ainda não | passos 1a e 4 |
| iPhone | 1.3.0 na loja: sem botões e sem mandar o código da Apple | loja e `frila-frontend` `b9a00d006` |
| Cópia de segurança | a de 24/12 está verde; a de 23/12 foi restaurada em 24/12 num banco descartável, sem erro | GitHub Actions, "Backup diário do frila-prod", e a restauração de 24/12 |

Confira o estado dos dois provedores **no painel** antes de cada passo. Não use `GET /auth/v1/authorize` para conferir:
esse pedido grava uma linha em `auth.flow_state`.

Os provedores aceitam pedidos direto no Auth, sem passar pela `autenticar-social`. `LOGIN_SOCIAL_ATIVO` e as chaves
da web **não** fecham essa porta, e a entrada direta não dispara o aviso de vínculo do Frila. Quem fecha é desligar o
provedor. **Como o Google fica ligado, essa porta já está aberta para o Google:** nada muda nos passos, mas uma conta
Google pode nascer por ela antes da hora. A da Apple só abre no passo 4.

## Em cada terminal novo

O token e a conexão valem só para a sessão em que foram carregados. Terminal novo, carregue de novo. **Cole um bloco por
vez:** onde há `read`, `bash` ou `psql`, o que vier colado junto é engolido por eles.

O token: cole quando o cursor parar e dê Enter. Ele não aparece nem vai ao histórico.

```bash
read -rs SUPABASE_ACCESS_TOKEN; export SUPABASE_ACCESS_TOKEN
```

Para os blocos SQL deste roteiro, sem a senha do banco na linha de comando nem no histórico, na raiz do repositório. O
ajudante de conexão é de bash, então primeiro, sozinho:

```bash
bash
```

Depois, já no bash. No Mac do Cauê a conexão vem do arquivo; noutro lugar, troque a primeira atribuição por
`read -rs FRILA_DB_URL`, colada sozinha.

```bash
source scripts/pg-sem-senha.sh
FRILA_DB_URL=$(cat ~/.config/frila/prod-db-url)
psql_url "$FRILA_DB_URL" -X -v ON_ERROR_STOP=1
```

No `psql`, cole o SQL e saia com `\q`. Por último:

```bash
unset FRILA_DB_URL; exit
```

## Antes de começar

1. Política 1.8 e Termos 1.2.3 aprovados pelo Jurídico, com as condições dela provadas (cabeçalho do arquivo do
   Jurídico). **Vão ao ar, com o texto exato, no dia do passo 4 e antes de ele abrir a Apple**, e o passo 5 é no mesmo
   dia (condição 7: o texto vai ao ar no dia em que os botões ligarem). Se nesse dia o botão não ligar, a Política volta
   à 1.7.7 e o Jurídico é avisado.
   **O arquivo novo da Política 1.8 chegou em 24/12** (conta o uso, no iPhone, do nome que a Apple entrega,
   frila-frontend #1481); o `sha256` está no passo 4a. O Jurídico acrescentou as condições 8 e 9 (itens 7 e 8 abaixo).
2. Teste do Cauê no ambiente de teste, web e iPhone, **incluindo excluir a conta** e ver `apple_revogada` no log.
   A função do #741 está no `frila-dev` desde 20/12 (versão 87).
3. `frila-frontend` com o #1462 (iPhone) e o #1463 (web), que mandam o código da Apple na exclusão. Os dois já estão na
   `main`. A web já foi publicada (passo 1c); falta o iPhone (passo 2).
4. Cópia de segurança do real feita e verde no dia (a de 24/12 está; vale a do dia do passo).
5. O `pacote-20261220` aplicado no real: nome e foto fora do banco, limpeza das entradas não terminadas e o aviso se a
   proteção falhar. **Aplicado em 21/12 e a limpeza conferida no real em 22/12:** a rodada das 02:38 (Brasília) não deu
   erro, as entradas antigas saíram e nenhuma conta mudou.
6. **O nome no registro do serviço de contas (condição 1 do Jurídico).** No painel do real, Authentication, Audit Logs, a
   chave **"Write audit logs to the database" fica DESLIGADA** (o Auth não grava a trilha no banco; já estava desligada
   quando foi conferida em 24/12). Até 27/10/2025 ela
   se chamava "Disable writing auth audit logs to project database" e, com aquele nome, o estado certo era ligada: a
   busca da documentação ainda devolve o nome antigo. Vale o texto do painel
   ([código dele](https://github.com/supabase/supabase/blob/master/apps/studio/components/interfaces/Auth/AuditLogsForm.tsx)).
   Ligada a gravação, o nome ficaria no banco por meses e a Política ficaria falsa.

   Prova: a tela do painel e esta consulta, no dia, antes e depois do teste do passo 4:

   ```sql
   begin read only;
   select count(*) as total,
          count(*) filter (where payload::text like '%"actor_name"%') as com_nome,
          max(created_at) at time zone 'America/Sao_Paulo' as ultima_gravada
     from auth.audit_log_entries;
   rollback;
   ```

   Esperado: `com_nome` 0, e `total` e `ultima_gravada` iguais antes e depois das entradas de prova. Em 20/12 às 16:02 o
   real tinha `total` 0.

   **Onde o Google só manda o e-mail (caminho direto),** a prova é mostrar que nome e foto não chegam nem à conta nem ao
   registro do serviço de contas: depois de uma entrada de prova, a ligação e os dados da conta sem chave de nome ou foto
   (o `conferir.sql` do `pacote-20261220` lista as chaves) e a linha dessa entrada nos logs do Auth, no painel, sem nome
   nem endereço de foto.

7. **Condição 8 do Jurídico (o nome que a Apple entrega).** A versão do iPhone que mostrar o botão contém o
   frila-frontend #1481 (commit `40f709ed3`) e os testes dele passaram. Prova no aparelho, no passo 4d: na primeira
   entrada com a Apple, permitindo o nome, o campo do cadastro vem preenchido e aceita mudança; antes de enviar o
   cadastro, os dados da conta e o registro do serviço de contas não têm o nome; fechar o app antes do cadastro e entrar
   de novo deixa o campo vazio. **Se o iPhone deixar de pedir o nome, o texto volta ao Jurídico.**
8. **Condição 9 do Jurídico.** No dia, a aba dos aplicativos nas lojas se chama "Conta" e tem "Exportar meus dados" e
   "Excluir conta"; o único administrador de um estabelecimento com outros membros recebe a recusa e consegue passar a
   administração ou retirar os membros.

**Volta ao Jurídico antes de mudar de plano.** A Política diz que o Frila só consulta esse registro por no máximo 7 dias, o
que vale no plano grátis e no Pro. Antes de ir ao Team ou acima, ou se a Supabase mudar a tabela de prazos, o texto volta
a ele. Publique sempre o arquivo mais novo que o Jurídico entregou (se mudar, os sha256 do passo 4a mudam junto).

## Passo 0: painéis (ninguém vê). Feito em 24/12, com ressalvas

**Apple Developer.** Como tem que estar:

- `com.frila.org.app` é o App ID primário, com "Sign in with Apple".
- O Services ID `com.frila.org.app.web` e a chave de "Sign in with Apple" estão **associados a esse App ID primário**.
- O Services ID tem os **dois** domínios, `hbjkkcenbudiezmamiak.supabase.co` e `frilabr.com`, e os dois endereços de volta:
  `https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback` (entrada) e
  `https://frilabr.com/app/conta/apple-exclusao` (exclusão, que volta direto ao Frila).
- "Sign in with Apple for Email Communication": domínio e remetente dos e-mails do Frila. Sem isso, quem ocultar o
  e-mail na Apple não recebe código nem aviso.

**Conferido em 24/12:** a Apple aceita os dois endereços de volta (`GET` na página de autorização dela; um endereço
inventado é recusado). **Não reconferido em 24/12 no painel da Apple:** a associação da chave e do Services ID ao App ID
e o registro do e-mail oculto; a última conferência é de 20/12.

**A chave `.p8`:** os seis valores gravados foram conferidos pela impressão digital (passo 1b); a prova no real é a
linha `apple_revogada` do passo 4. Chamar o endpoint de token da Apple com um código falso não serve de prova: ele
responde `invalid_grant` até com uma chave falsa.

**Google Cloud (`frila-prod`), cliente "Frila Supabase PROD (web)":** endereço de volta
`https://hbjkkcenbudiezmamiak.supabase.co/auth/v1/callback` e tela de consentimento publicada. **Não conferidos.**
O endereço do caminho direto (`https://frilabr.com/app/entrar/google/retorno`) consta como autorizado no #1469.

**Supabase do real, Authentication.** Conferido em 24/12:

- *URL Configuration*: acrescentados `https://frilabr.com/app/entrar/apple/retorno?tx=*` e
  `https://frilabr.com/app/entrar/google/retorno?tx=*`, junto dos que já havia
  (`https://frilabr.com/app/entrar/google/retorno`, `frila-auth://auth/callback` e
  `https://frilabr.com/app/auth/callback?tx=*`).
- *Emails*: o aviso "Sign-in method linked" ("identity linked") já estava desligado; não foi mudado. O Frila já manda o
  dele.
- *Audit Logs*: "Write audit logs to the database" já estava desligada; não foi mudada ("Antes de começar", item 6).

## Passo 1: o que cancela o acesso

### 1a. `excluir-conta`: publicada em 24/12

**Feito pelo JP em 24/12**, só esta função, do commit `e32fd64d` da `develop`. A pasta `excluir-conta` e os
`_compartilhado/auth.ts` e `cors.ts` daquele commit são **iguais aos deste ramo** (pasta `2b641e9d`, `auth.ts`
`9f65c0a6`, `cors.ts` `2310485e` nos dois).

Antes, estava no ar (versão 17) o `index.ts` e o `auth.ts` de `e2d6403` (21/10), sem `cors.ts` (conferência de 23/12, nos
comentários do #738). Por isso a publicação levou, além da revogação da Apple (#732 e #741), o que mais entrou nesses
arquivos desde 21/10: testes e ajustes de revisão (#374 e #376), a lista de origens do CORS (#530; sem o segredo
`CORS_ORIGENS_PERMITIDAS` nada muda) e o segredo do agendador no `auth.ts` (#587, que esta função não usa).

**Exclusão provada no real em 24/12 às 04:25**, pela web, com duas contas criadas para isso e sem Apple: uma no meio do
cadastro e outra com cadastro completo. As duas foram excluídas em menos de 2 s, não entram mais, e não houve falha
registrada. Vale para o 1a e o 1c. **A revogação na Apple continua sem prova no real** (só no passo 4).

**Como conferir o que está no ar.** Só lê o real. Na raiz de um clone completo (sem `--depth`), com o token carregado nesta
sessão ("Em cada terminal novo"). Se a função for publicada de novo, troque o commit em `PUBLICADO`:

```bash
bash <<'FIM'
set -euo pipefail
REF=hbjkkcenbudiezmamiak
PUBLICADO=e32fd64d
REPO=$(git rev-parse --show-toplevel)
: "${SUPABASE_ACCESS_TOKEN:?carregue o token nesta sessão}"
git -C "$REPO" fetch --quiet origin develop
git -C "$REPO" cat-file -e "$PUBLICADO^{commit}"
NO_AR=$(mktemp -d)
trap 'rm -rf "$NO_AR"' EXIT
mkdir "$NO_AR/supabase"

# Versão e verify_jwt (o token vai por stdin)
printf 'Authorization: Bearer %s\n' "$SUPABASE_ACCESS_TOKEN" |
  curl -sS --fail -H @- -o "$NO_AR/no-ar.json" "https://api.supabase.com/v1/projects/$REF/functions/excluir-conta"
python3 -I -c 'import json,sys; f=json.load(open(sys.argv[1])); print("versão no ar:", f["version"], "| verify_jwt:", f["verify_jwt"], "| sha:", f.get("ezbr_sha256")); sys.exit(f["verify_jwt"] is not True)' "$NO_AR/no-ar.json"

# Código no ar, os quatro fontes
supabase functions download excluir-conta --project-ref "$REF" --workdir "$NO_AR" --use-api
for f in excluir-conta/index.ts excluir-conta/apple.ts _compartilhado/auth.ts _compartilhado/cors.ts; do
  git -C "$REPO" show "$PUBLICADO:supabase/functions/$f" | diff - "$NO_AR/supabase/functions/$f"
done
echo "CONFERE com $PUBLICADO."
FIM
```

**Sem a linha `CONFERE`, pare:** o real não é o que este roteiro diz, `verify_jwt` está desligado ou a leitura falhou.

Confira no banco o que a função usa. Só leitura ("Em cada terminal novo"):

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

**Voltar (só antes do passo 4):** o JP guardou, fora do repositório, a cópia do que estava no ar antes de publicar; peça a
ele. A volta é só a função: não há migração nem dado para desfazer. A versão antiga ignora o código da Apple. A pasta
precisa ter `supabase/functions/` e um `supabase/config.toml` com `verify_jwt = true` para a função (o de `f18c7238`
serve). Cole só esta linha, digite o caminho completo da pasta e dê Enter:

```bash
read -r VOLTA; export VOLTA
```

Depois:

```bash
bash <<'FIM'
set -euo pipefail
: "${VOLTA:?informe a pasta da cópia}" "${SUPABASE_ACCESS_TOKEN:?carregue o token nesta sessão}"
test -f "$VOLTA/supabase/functions/excluir-conta/index.ts"
test -f "$VOLTA/supabase/functions/_compartilhado/auth.ts"
test ! -e "$VOLTA/supabase/functions/excluir-conta/apple.ts"
grep -A3 '^\[functions\.excluir-conta\]' "$VOLTA/supabase/config.toml" | grep -q '^verify_jwt = true'
supabase functions deploy excluir-conta --project-ref hbjkkcenbudiezmamiak --use-api --workdir "$VOLTA"
echo "VOLTOU."
FIM
```

Sem `VOLTOU.`, nada garante a volta: confira o que está no ar.
**Depois do passo 4** não se volta a ela (apagaria conta Apple sem revogar): defeito na função se corrige publicando a
correção, sempre com o nome da função. Nunca rode `deploy` sem o nome.

### 1b. Segredos das Edge Functions (só os nomes): gravados em 24/12

`APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY`, `APPLE_BUNDLE_ID`, `APPLE_SERVICES_ID`, `APPLE_WEB_REDIRECT_URI`.

**Feito em 24/12 às 04:13 (Brasília), pelo painel do projeto, não pela CLI.** Os seis valores gravados foram conferidos
pela impressão digital que o painel mostra. A chave foi gravada em várias linhas, sem a quebra final.

**Pelo painel** (para regravar): *Edge Functions*, *Secrets*; com várias linhas o botão se chama "Bulk save". A coluna
*Digest* é o `sha256` do valor: compare com `printf %s '<valor>' | shasum -a 256` e, para a chave,
`printf %s "$(cat ~/.config/frila/apple-sign-in-AuthKey.p8)" | shasum -a 256` (o `$(...)` tira a quebra final).

**Pela CLI**, a alternativa:

- **A chave `.p8`** é a de "Sign in with Apple", baixada da Apple Developer quando foi criada. Fica só no Mac do Cauê,
  em `~/.config/frila/apple-sign-in-AuthKey.p8`, fora do repositório. O Key ID dela e o Team ID estão na Apple Developer.
- **Pela CLI ela vai em uma linha só, entre aspas, com `\n` no lugar das quebras.** Em várias linhas sem aspas, a CLI (2.121.0)
  grava **só a primeira linha e responde que deu certo** (medido em 20/12 com chave falsa). A função lê as duas formas.
- O arquivo com os seis é temporário e o bloco o apaga, mesmo se falhar. **Nunca apague o `.p8`.**

Primeiro os dois ids. Cole só esta linha e digite o Team ID e o Key ID, separados por espaço:

```bash
read -r APPLE_TEAM_ID APPLE_KEY_ID; export APPLE_TEAM_ID APPLE_KEY_ID
```

Depois:

```bash
bash <<'FIM'
set -euo pipefail
umask 077
P8="$HOME/.config/frila/apple-sign-in-AuthKey.p8"
: "${APPLE_TEAM_ID:?}" "${APPLE_KEY_ID:?}" "${SUPABASE_ACCESS_TOKEN:?carregue o token nesta sessão}"
openssl pkey -in "$P8" -noout        # para se o arquivo não for uma chave
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
{
  printf "APPLE_PRIVATE_KEY='"; awk 'NF{printf "%s\\n", $0}' "$P8"; printf "'\n"
  printf 'APPLE_TEAM_ID=%s\nAPPLE_KEY_ID=%s\n' "$APPLE_TEAM_ID" "$APPLE_KEY_ID"
  printf 'APPLE_BUNDLE_ID=com.frila.org.app\nAPPLE_SERVICES_ID=com.frila.org.app.web\n'
  printf 'APPLE_WEB_REDIRECT_URI=https://frilabr.com/app/conta/apple-exclusao\n'
} > "$D/apple.env"
supabase secrets set --env-file "$D/apple.env" --project-ref hbjkkcenbudiezmamiak
echo "GRAVADO."
FIM
```

`APPLE_WEB_REDIRECT_URI` é idêntico ao endereço de volta da exclusão do passo 0. Gravar segredo cria versão nova de todas
as funções, com o mesmo código.

**Conferir:** `supabase secrets list` (ou o painel) mostra os seis nomes. `IP_VISITANTE_HMAC_CHAVES`, sem o qual a
`autenticar-social` recusa a web, está presente no real (conferido no painel em 24/12). A prova da chave no real é a linha
`apple_revogada` do passo 4.
**Voltar (só antes do passo 4):** `supabase secrets unset <os seis nomes> --project-ref hbjkkcenbudiezmamiak`.

### 1c. Web: só `APPLE_SERVICES_ID`. Feito em 24/12 às 04:24 (Brasília)

O frila-frontend #1475 foi juntado (merge `36ed44463`) e a web publicada desse commit: `APPLE_SERVICES_ID` =
`com.frila.org.app.web` em `env.producao.vars`, **sem** `APPLE_ENTRAR` nem `GOOGLE_ENTRAR`. Foram junto #1463, #1464,
#1465, #1469, #1477 e #1479 (o link "Excluir conta" no meio do cadastro).

- **Versão A** (a do passo 4b): `9d7d3744-f511-4d00-aa6a-b6f43d1ebcfd`.
- **Anterior** (volta, só antes do passo 4): `cccd76ec-8c43-421c-8264-867562692576`.
- **Conferido:** nenhum botão nem rota de entrada da Apple ou do Google (404); 4 páginas do site iguais; variáveis = as de
  antes mais `APPLE_SERVICES_ID` e `GOOGLE_DIRETO_CLIENT_ID`. A exclusão está no passo 1a.
- A cópia de `Web/build/client` desta versão está guardada fora do repositório: o passo 4b compara com ela.

O efeito para todos, mesmo sem conta Apple: antes de excluir, a web pergunta ao Auth se há identidade Apple. Se o Auth
não responder, a exclusão mostra "indisponível" e a pessoa tenta de novo.

**Lição:** o `wrangler deploy` terminou com código 1 **depois** de publicar, porque o token usado não tem permissão de rota.
Na web, use `wrangler versions upload` e `wrangler versions deploy`, e confira com `wrangler deployments status`.

**Voltar (só antes do passo 4)**, para a versão anterior. O wrangler não pede confirmação: leia primeiro o ensaio.

```bash
wrangler versions deploy cccd76ec-8c43-421c-8264-867562692576@100% --name frila-web --dry-run
```

Só depois:

```bash
wrangler versions deploy cccd76ec-8c43-421c-8264-867562692576@100% --name frila-web
wrangler deployments status --name frila-web
```

**O que ainda não dá para provar:** com o provedor Apple desligado não existe conta Apple no real, então a revogação
(`apple_revogada`, ver "Como ler os registros da revogação") só se prova no passo 4, antes de qualquer botão.

## Passo 2: iPhone com o #1462, sem botões

Versão depois da 1.3.0, com `FRILA_LOGIN_SOCIAL_RELEASE = NO`, liberada na loja.
**Conferir:** excluir uma conta de prova sem Apple por ela.

## Passo 3: quem ficou na 1.3.0 ou anterior. Decidido em 24/12

A 1.2.1 e a 1.3.0 não mandam o código. Uma conta que usou a Apple e for excluída por elas é apagada, a Apple **não** é
revogada e **não** sai linha de log.

**Decidido pelo Cauê em 24/12: não obrigar ninguém a atualizar.** Aceita-se que quem excluir a conta pela 1.3.0 ou
anterior continue com o Frila na lista da Apple; a Política 1.8 (seção 6) ensina a tirar à mão: no iPhone, Ajustes, seu
nome, "Iniciar sessão com a Apple", Frila, "Apagar". **Se esse trecho da Política mudar, a decisão volta.**

**Aberto, ainda não decidido:** o que se aceita se for preciso desligar depois do passo 6. Os botões do iPhone ficam na
tela, com erro, até uma versão nova passar pela revisão (ver "Desligar").

## Passo 4: abrir e testar, sem botão para o público

"Cliente restrito" quer dizer que só o testador vê botão. **O servidor fica aberto** a quem chamar o Auth ou a
`autenticar-social` direto: não há hoje como limitar a entrada a contas de prova (precisaria de um gancho
`before-user-created` no Auth, que não existe). Faça a janela curta e avise antes.

**Contas de prova:** um Apple ID (e, quando o Google entrar, uma conta Google) cujo e-mail **não tenha conta no Frila
real**. Com o mesmo e-mail, o Auth liga sozinho na conta que já existe, e o teste de excluir apaga a conta de verdade.

### 4a. Abrir

1. **Política 1.8 e Termos 1.2.3 no ar**, com o texto exato e a data do dia (condições provadas).
   **Antes de trocar a data e publicar, abra `juridico/politica-1.8-e-termos-1.2.3-LEIA-ME.md` no `frila-docs`, na
   `main` do dia.** É ele que diz quais são os dois arquivos aprovados e o sha256 de cada um.
   - Se o LEIA-ME disser que algum dos textos volta ao Jurídico, ou que não deve ser publicado como está, **pare: não
     publique.** Peça ao Jurídico o texto fechado.
   - Senão, confira os dois arquivos contra os sha256 que estiverem no LEIA-ME nesse dia:

   ```bash
   (cd <pasta do frila-docs>/juridico && shasum -a 256 <os dois arquivos que o LEIA-ME aponta>)
   ```

   Os dois resumos têm que ser iguais aos do LEIA-ME. Senão, pare: não é o texto aprovado. Este roteiro não guarda
   sha256 de propósito: o texto aprovado muda, e um número antigo aqui confirmaria texto velho.
   Só depois o resto.
2. **Apple:** ligar, com *Client IDs* `com.frila.org.app.web,com.frila.org.app` (o primeiro é o da web; o segundo, o do
   iPhone) e o *Secret Key* da seção "Segredo da Apple". **Google:** já está ligado; não mexer.
3. `supabase secrets set LOGIN_SOCIAL_ATIVO=true --project-ref hbjkkcenbudiezmamiak` (só o texto `true`).
4. No lembrete de vencimento, acrescentar o item `PROD`.

### 4b. Web: versão com o botão em 0% do tráfego

A Cloudflare deixa publicar uma versão com **0%** do tráfego e chamá-la por um cabeçalho
([Version overrides](https://developers.cloudflare.com/workers/versions-and-deployments/version-overrides/)). Assim o
teste usa o `frilabr.com` e os endereços de volta de verdade, e o público segue na versão A.

**A limitação:** o cabeçalho só vale no pedido que o leva. A página de B não faz o navegador pedir os arquivos de B: um
pedido de `/app/assets/…` sem o cabeçalho vai para A, e o arquivo que só existir em B falha
([Version skew](https://developers.cloudflare.com/workers/versions-and-deployments/version-skew/)). Se o local que
atende ainda não tiver B, ou o cabeçalho estiver escrito errado, a Cloudflare o ignora **sem erro** e responde com A.
O Prod tem `preview_urls` `false`: não há endereço próprio da versão.

**O que torna o teste confiável:** B é o commit de A **mais só as variáveis** (e os testes). Aí os arquivos do navegador
são os mesmos nas duas versões, e tanto faz qual os entrega; só muda a página montada no Worker. Medido em 20/12 no
`74a65f529`, com duas compilações: A com `APPLE_SERVICES_ID` e B com `APPLE_ENTRAR` e `GOOGLE_ENTRAR` deram
`build/client` idêntico (93 arquivos). O teste na Cloudflare **não foi feito**.

1. PR no `frila-frontend`, sobre o commit de A, com `APPLE_ENTRAR` = `ligado` em `env.producao.vars`. `GOOGLE_ENTRAR` só
   com o caminho direto pronto para o real (o `GOOGLE_DIRETO_CLIENT_ID` já está lá, #1469). Mudam os testes
   `Web/testes/entrar-apple.test.ts` ("liga APPLE_ENTRAR apenas no DEV…") e `entrar-google.test.ts`
   ("…mantém ausentes em producao", que também cobra a Apple). `git diff <commit de A> -- Web` mostra só `wrangler.jsonc`
   e testes.
2. Do commit revisado: `CLOUDFLARE_ENV=producao npm run build`, depois `diff -r <cópia de A>/client build/client`, que
   **tem de sair vazio**. Só então `wrangler versions upload` (pelo script do time). Anote o id (B).
   **Não use `wrangler deploy`**, que põe 100%.
3. **O wrangler não pede confirmação** quando o comando já traz os ids e as porcentagens: publica na hora (lido no
   código da 4.163.0). Um `<B>@100%` trocado vai para todo mundo. Rode primeiro com `--dry-run`, leia, e depois sem ele:

   ```bash
   wrangler versions deploy <A>@100% <B>@0% --name frila-web --dry-run
   ```

   Só depois de ler o que ele mostrou:

   ```bash
   wrangler versions deploy <A>@100% <B>@0% --name frila-web
   wrangler deployments status --name frila-web
   ```

   O último tem que mostrar A em 100% e B em 0%.

4. No Chrome do computador, uma extensão que acrescente, só para `frilabr.com` e em todo tipo de pedido, o cabeçalho
   `Cloudflare-Workers-Version-Overrides: frila-web="<B>"`. Nas ferramentas do desenvolvedor, abertas durante o teste:
   *Network*, "Disable cache"; *Application*, *Service workers*, "Bypass for network" (senão o service worker da web
   faz a navegação por conta própria).
5. **Conferir antes de testar:**
   - com o cabeçalho, `/app/entrar` mostra o botão da Apple; numa janela sem a extensão, não mostra;
   - em *Network*, filtro `/app/assets/`: nenhum pedido com erro;
   - os arquivos carregados são os de B. No *Console*:

     ```js
     copy(performance.getEntriesByType('resource').map(r => r.name).filter(n => n.includes('/app/assets/')).map(n => n.split('/').pop()).join('\n'))
     ```

     e, na pasta `Web` do commit de B (nada pode aparecer):

     ```bash
     pbpaste | while read -r f || [ -n "$f" ]; do test -f "build/client/app/assets/$f" || echo "NÃO é de B: $f"; done
     ```

**Se não for B:** sem o botão, o cabeçalho não foi aplicado: espere um minuto e confira o id, as aspas e o
`deployments status`. Arquivo com erro ou que não é de B: pare, `wrangler versions deploy <A>@100% --name frila-web`,
e refaça a compilação.

**Outro caminho, se a extensão não bastar** (também não testado): na zona `frilabr.com`, uma *Request Header Transform
Rule* que põe o mesmo cabeçalho nos pedidos vindos do IP de quem testa, só nas rotas do Worker (`/app`, `/app/*` e
`/app.data`, e não em tudo que começa com `/app`):
`(http.host eq "frilabr.com" and (http.request.uri.path in {"/app" "/app.data"} or starts_with(http.request.uri.path, "/app/")) and ip.src eq <IP>)`.
O IP é o da linha `ip=` de `https://frilabr.com/cdn-cgi/trace`. A Cloudflare aplica a regra antes de escolher a versão,
então vale para página, arquivos, service worker e qualquer navegador. É mudança na zona do real: pede ok de um sócio, e a
regra sai no fim do teste. Quem sair pela mesma internet vê o botão. **Sem um dos dois caminhos conferido, pare**, feche
(4d) e peça um plano novo.

Ninguém publica a web enquanto durar o teste. Quem souber o id B também vê o botão: não o divulgue.
**Não troque `APPLE_WEB_REDIRECT_URI` por outro endereço.** A `excluir-conta` aceita um endereço só: trocá-lo faz a web
pública deixar de revogar na Apple, e já pode existir conta criada direto no Auth. Um Worker de homologação só serve
depois de a função aceitar mais de um endereço.

### 4c. iPhone: compilação instalada por cabo

A mesma versão do passo 2, com a chave ligada só na compilação, sem subir para a loja nem para o TestFlight
(em `frila-frontend/iOS`, com o `Secrets.xcconfig` do real). O commit precisa conter o `40f709ed3` (condição 8):
`git merge-base --is-ancestor 40f709ed3 HEAD && echo OK`.

```bash
xcodegen generate
xcodebuild -scheme Frila-Prod -destination 'id=<UDID>' -derivedDataPath <pasta temporária> \
  -allowProvisioningUpdates FRILA_LOGIN_SOCIAL_RELEASE=YES build
xcrun devicectl device install app --device <UDID> <pasta temporária>/Build/Products/Release-Prod-iphoneos/Frila.app
```

Ela substitui o Frila da loja naquele aparelho; no fim, reinstale o da loja. **Não testado:** se a assinatura de
desenvolvimento aceita a configuração `Release-Prod`. O botão do Google também aparece nela: não entra no teste.

### 4d. O teste, com a Apple, na web e no iPhone

**O Google não entra aqui:** ele espera o caminho direto no real (nota no começo). Quando vier, repete-se o teste com
ele, sem revogação nem linha de log.

Na web e no iPhone:

1. Entrar com a Apple e criar a conta de prova.
2. Sair e entrar de novo: cai na **mesma** conta, sem cadastro.
3. Excluir. O log da `excluir-conta` tem que dizer `apple_revogada` (até uns 40 s depois da resposta; ver a seção
   abaixo), e o Frila some de "Iniciar sessão com a Apple".

E uma vez com "Ocultar meu e-mail": o código e os e-mails chegam.

**Só no iPhone, a prova da condição 8** ("Antes de começar", item 7). Use um Apple ID em que o Frila não esteja em "Iniciar
sessão com a Apple" (a Apple só entrega o nome na primeira autorização) e, na primeira entrada, permita o nome:

- antes de enviar o cadastro, o campo do nome vem preenchido e aceita mudança;
- nesse momento, os dados da conta e o registro do serviço de contas (item 6) não têm o nome;
- fechando o app antes de enviar o cadastro e entrando de novo, o campo vem vazio.

`chave_invalida` no log deste teste é o primeiro sinal de `.p8` gravado errado: refaça o 1b.

**No Safari do Mac, a janela da Apple pode falhar com um 503 do servidor dela e não voltar ao site.** Espere e tente de
novo. **Nunca use "Excluir mesmo assim" na prova:** apaga a conta sem revogar. Se a janela fechar sozinha, a página diz
que a conta não foi excluída.

**O passo 4 passa, só com a Apple, quando tudo isto valer:**

- web e iPhone fizeram os três itens, com `apple_revogada` e o Frila fora da lista da Apple;
- com o e-mail oculto, o código e os e-mails chegaram;
- no iPhone, a prova da condição 8 passou;
- nenhuma linha nova `apple_nao_revogada` em `privado.falha_execucao` desde o começo do teste (ver "Como ler");
- a trilha do Auth no banco igual à de antes ("Antes de começar", item 6).

Passou: passo 5 **no mesmo dia**. O passo 6 continua esperando o Google.

**Qualquer falha fecha:** desligar o provedor **Apple** (seção "Desligar"),
`supabase secrets unset LOGIN_SOCIAL_ATIVO --project-ref hbjkkcenbudiezmamiak`,
`wrangler versions deploy <A>@100% --name frila-web`. O Google continua ligado. Função, segredos e `APPLE_SERVICES_ID`
ficam. Se o botão não for ligar nesse dia, a Política volta à 1.7.7 e o Jurídico é avisado.

## Passo 5: botões da web

No mesmo dia do passo 4, com a Política 1.8 no ar. `wrangler versions deploy <B>@100% --name frila-web` (publica na
hora, sem perguntar: `--dry-run` antes, `deployments status` depois) leva exatamente a versão testada. Junte o PR do 4b.
**Conferir:** `frilabr.com/app/entrar`, sem extensão (e sem a regra da zona), mostra o botão testado; entrar com ele.
**Voltar:** `wrangler versions deploy <A>@100% --name frila-web`. Saem só as chaves de entrada; a exclusão continua revogando.
Se a web tiver sido publicada outra vez depois de A, não volte versão: publique de novo **sem** `APPLE_ENTRAR` e
`GOOGLE_ENTRAR`, mantendo `APPLE_SERVICES_ID`. **Nunca** volte para uma versão anterior a A: ela exclui sem mandar o
código à Apple.

## Passo 6: botões do iPhone

`FRILA_LOGIN_SOCIAL_RELEASE = YES` em `iOS/Configurations/Prod.xcconfig`, com o `ConformidadeReleaseTests` ajustado
(hoje ele reprova `YES` no Prod). O passo 4 tem que estar no ar antes de mandar à revisão: o revisor toca nos botões.
Na loja, Google só aparece junto com a Apple.

**Condições do Jurídico para este passo** ("Antes de começar", itens 7 e 8): a versão que mostra o botão contém o #1481,
com os testes passando e a prova no aparelho (8); e, no dia, a aba "Conta" e o caso do único administrador (9).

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
: "${SUPABASE_ACCESS_TOKEN:?carregue o token nesta sessão}"
printf 'Authorization: Bearer %s\n' "$SUPABASE_ACCESS_TOKEN" |
  curl -sS --fail -o /dev/null -w '%{http_code}\n' -X PATCH -H @- -H 'Content-Type: application/json' \
  -d '{"external_apple_enabled": false}' \
  https://api.supabase.com/v1/projects/hbjkkcenbudiezmamiak/config/auth
```

**O Google fica ligado** (decisão de 20/12). Se o defeito for na entrada pelo Google, só com o ok de um sócio
se desliga (`external_google_enabled`, no mesmo pedido).

Sem `set -x`. **Em seguida, `supabase secrets unset LOGIN_SOCIAL_ATIVO --project-ref hbjkkcenbudiezmamiak`**, para a pessoa ver uma mensagem em vez de uma
página de erro. Depois, a web volta às chaves desligadas (passo 5, "Voltar").

`LOGIN_SOCIAL_ATIVO` e a volta da web **também tiram a entrada pelo Google feita pelo Frila** (o provedor segue ligado
no Auth). Antes do passo 5 é o estado de hoje; com o botão do Google já aberto ao público, só com o ok de um sócio.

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
  python3 -I ~/.config/frila/bin/apple-client-secret.py ~/.config/frila/apple-sign-in-AuthKey.p8 <TEAM_ID> <KEY_ID> com.frila.org.app.web "$D/apple.jwt" 180
  pbcopy < "$D/apple.jwt"
  ```

  O segredo está na área de transferência: cole no provedor Apple, sem abrir o arquivo. Só depois apague os dois:

  ```bash
  rm -rf "$D"; printf '' | pbcopy
  ```

  O script não imprime a chave nem o token, e mostra a data de vencimento. **Ele não está no repositório:** o script e o
  `.p8` ficam no Mac do Cauê, e quem gera o segredo é ele. Noutra máquina, peça a ele.
- **Renovar:** o mesmo, antes de vencer. Não há renovação automática.
- **Quem avisa:** o Worker `frila-lembrete-segredos` (`lembrete-segredos-cloudflare/`, na `develop`) roda todo dia às
  9h de Brasília e posta em `#alertas-prod` a partir de 14 dias antes. **Hoje ele só tem a data do ambiente de teste.**
  No passo 4a, acrescente o item `PROD` com `vence_em` em `wrangler.jsonc` e publique. Ponha também na agenda.
  Que o Worker está no ar hoje **não foi conferido**.

## Pendências

- **Passos 2, 4, 5 e 6.**
- **Condições 8 e 9 do Jurídico:** provar ("Antes de começar", itens 7 e 8).
- **Desligar depois do passo 6:** o que se aceita ainda não foi decidido (passo 3).
- **Painel da Apple:** reconferir a associação ao App ID e o e-mail oculto (passo 0).
- **Revogação na Apple no real:** só se prova no passo 4 (`apple_revogada`).
- **Caminho direto do Google no real:** conferir os *Client IDs* no Auth e ligar; o passo do Google e o passo 6 esperam.
