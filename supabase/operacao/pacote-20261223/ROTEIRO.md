# Pacote de 23/12/2026 para o real: as 18 migrações que só estão na `develop`

**Não aplicado**, com uma exceção: a `20261220180000` foi aplicada **sozinha** no real em 24/12/2026, 04:00 UTC
(pasta `pacote-20261220180000/`). A função `excluir-conta` também já foi publicada (24/12, passo 1a do #738). O JP autorizou em 23/12 aplicar depois de: (1) ensaio verde, (2) backup conferido, (3) revisão do
CTO. A aplicação também espera a resposta sobre o aviso ao Cauê e o "pode aplicar" do CTO.

**Autoriza:** as 18 migrações, as funções abaixo e criar `documento_pepper`. **Não autoriza:** ligar login por CPF,
Apple ou Google, publicar site ou Política, religar moderação, mexer no Auth.

## O que entra
- Banco: `aplicar.sql` (as 18, byte a byte, em ordem, numa transação).
- Funções: `autenticar-senha`, `definir-senha`, `enviar-email`, `enviar-midia`, `exportar-meus-dados`,
  `exportar-turnos`, `reenviar-dispositivo-otp`, **do commit `e32fd64de699766391958c0009f5f4d9d0b48cab` da `develop`**.
- **Fora: `excluir-conta`** (passo 1a do #738). Este pacote não a publica; a do ar é a publicada em 24/12, não a da `main`.

## Antes (todos)
1. `conferir.sql`. Esperado, medido no real em 24/12 depois da `20261220180000`:
   `historico 20261220180000 | 265 | do pacote: 1`; `funcoes 27 antes, 1 depois, 1 DIFERENTES`; a única
   `funcao diferente` é `privado.excluir_conta`. Essa diferença é esperada (o `conferir.sql` das 18 não conhece o
   corpo da migração sozinha), e **só vale se** o `../pacote-20261220180000/conferir.sql` disser
   `a da 20261220180000`. Qualquer outra coisa: **pare**. Anote casas, vagas, turnos, fotos, pepper e cron.
2. **Backup completo.** Disparar o workflow `backup-prod.yml` (`Backup diário do frila-prod`), baixar o objeto do
   bucket `frila-backup-prod` e provar que restaura com `scripts/restauracao-real.sh` (identidade age de
   quem faz a custódia, ver `docs/BackupDoProd.md`). Sem `OK: restaurado igual ao pacote`, **não aplicar**.
   Esta condição **ainda não foi cumprida**.
3. **Cópia das casas:** `copia.sql`. As contagens têm de bater com o passo 1.
4. `documento_pepper` (abaixo).

## `documento_pepper`
Se o `conferir.sql` disser `1`, **não troque**: trocar invalida todos os índices de documento.
Se disser `0`, gerar sem mostrar, guardar no Chaveiro **antes**, depois gravar no Vault:
```bash
set +x
printf 'add-generic-password -a frila -s frila-prod-documento-pepper -w %s\n' "$(openssl rand -hex 32)" | security -i >/dev/null
security find-generic-password -a frila -s frila-prod-documento-pepper >/dev/null && echo "no Chaveiro"
security find-generic-password -a frila -s frila-prod-documento-pepper -w | tr -d '\n' | pbcopy
```
No painel do frila-prod, Vault, "New secret": nome `documento_pepper`, colar, salvar. Depois: `pbcopy </dev/null`.
Não usar o editor SQL para gravar (o texto fica no histórico). Conferir sem mostrar o valor: os dois comandos abaixo
têm de dar o mesmo resumo.
```sql
select encode(extensions.digest(decrypted_secret, 'sha256'), 'hex') from vault.decrypted_secrets where name = 'documento_pepper';
```
```bash
security find-generic-password -a frila -s frila-prod-documento-pepper -w | tr -d '\n' | shasum -a 256
```
**Se faltar:** o pacote aplica; casas ficam marcadas para reindexar; cadastro com documento, `informar_documento`,
login por CPF e a verificação de identidade falham (`pepper_ausente`). Login por e-mail não muda. Criado depois,
rodar `select privado.reindexar_documentos_estabelecimento();`.

## Aplicar
1. Hora quieta (`sessoes renovadas em 15 min` perto de zero).
2. `aplicar.sql` inteiro, numa execução. Recusa ou erro: **nada foi gravado**; pare e avise.
3. `conferir.sql`: `20261223060000 | 282 | do pacote: 18`; funções `28 depois`.
4. Publicar as sete funções (abaixo).
5. Saúde (`saude`), iPhone 1.3.0 e web entrando **só com conta de prova**.

## Publicar as funções
O `supabase` do brew (3.6) só acha o login quando chamado de dentro de `o checkout `frila-backend` de quem tem o login`, e recusa
o `config.toml` do repositório (chave `inbucket`). Então: pasta temporária `$W` com `supabase/functions` copiado do
commit `e32fd64d` da `develop` e um `supabase/config.toml` só com `project_id` e os sete blocos `[functions.*]` do
repositório (são eles que dizem o `verify_jwt`: `true` em `definir-senha`, `exportar-meus-dados` e
`exportar-turnos`; `false` nas outras quatro). Depois, uma por uma, **com o nome sempre escrito**:
```bash
supabase functions deploy <nome> --project-ref hbjkkcenbudiezmamiak --use-api --workdir "$W"
```
Sem nome, a CLI publica todas, `excluir-conta` junto. **Não usar o `entrega.yml`**, pelo mesmo motivo.
Conferir com `supabase functions list`: versão nova só nas sete, `verify_jwt` igual ao de antes.

### O que muda para o usuário ao publicar
O Prod está atrás da `main` em `exportar-meus-dados`, `exportar-turnos` e `_compartilhado/dispositivo_auth.ts`
(conferido em 23/12), então publicar leva mais que as 18:

| Função | Muda para quem usa |
|---|---|
| `autenticar-senha` | aceita `identificador` (CPF/CNPJ), que só vale com o recurso ligado (fica desligado). Login por e-mail: sem mudança esperada, **a provar no ensaio** |
| `definir-senha` | senha ausente ou de tipo errado passa a responder `campo_obrigatorio`/`campo_invalido` |
| `enviar-email` | alerta para a equipe ganha o ambiente fora do Prod; SMTP remoto sem usuário e senha é recusado (no Prod os dois segredos existem) |
| `enviar-midia` | aceita o token de envio também no cabeçalho `x-upload-token` |
| `reenviar-dispositivo-otp` | o tempo de reenvio vem do banco (30 ou 60 s), antes fixo em 60 s |
| `exportar-meus-dados` | **passa a conferir se a sessão é de aparelho autorizado**; ganha CORS, sem efeito sem o segredo `CORS_ORIGENS_PERMITIDAS` |
| `exportar-turnos` | recusa data que não existe no calendário; ganha CORS, sem efeito sem o segredo |
| as que usam `dispositivo_auth.ts` | chamada ao Auth com prazo de 10 s |

O código no ar antes do pacote fica salvo fora do repositório (`funcoes-prod-antes/`, na pasta de backup do pacote).
A web chama as exportações e a exclusão pelo servidor (Worker), então o CORS não muda o que ela consegue fazer.

**Voltar das funções, o que foi provado:** as cópias do ar, servidas sobre o banco voltado, responderam a login por
e-mail, `definir-senha`, `reenviar-dispositivo-otp` e às exportações. `enviar-midia` só subiu e recusou o método;
`enviar-email` não foi exercitada. A republicação em si, pela CLI, não foi tentada.

## Voltar
`voltar.sql` (banco) e republicar as sete funções **a partir de `funcoes-prod-antes/`** (não da `main`). Recusa se já houver casa anonimizada, CNPJ
alfanumérico cadastrado ou documento de conta coletado.
**Não volta:** casa anonimizada (só por `restaurar-casas.sql`), arquivo de foto expurgado, convite expirado pela
marcação (idem), pedido de exclusão já concluído.

## Prazo que corre sozinho
A marcação (`20261223060000`) começa 15 dias. Depois a rotina diária anonimiza. Para desistir: `restaurar-casas.sql`
antes disso. A cópia tem CPF: `apagar-copia.sql` até o 14º dia, quando o JP confirmar.

## O que muda no roteiro do #738 (não editado aqui)
O estado do banco (261 migrações, topo `20261219234000`) passa a 282, topo `20261223060000`; a `excluir_conta` do
banco passa a marcar a casa sem membros (o pedido de conta sem cadastro já fecha desde 24/12). Este pacote não muda a
função `excluir-conta`.

## Ensaio (23/12, só banco local)
`scripts/ensaio-pacote-20261223.sh`, saída 0: `aplicar.sql` deixa o catálogo igual ao da `develop` do zero; recusa a
2ª rodada; `voltar.sql` devolve o da `main`; a `20261220180000` sozinha aplica, volta e aceita as 18 por cima; 5 casas
de teste são marcadas, anonimizadas aos 15 dias e restauradas pela cópia. pgTAP da `develop`: uma falha esperada
(943, teste 3, lê no histórico o SQL que só a CLI grava).

Com as 18 aplicadas: a suíte da `main` falha em vários testes de censo e de "campos exatos"; nas respostas ao cliente
só há campos e recursos **a mais**. Por HTTP, com as funções da `main` e com as baixadas do Prod (inclusive a
`excluir-conta`), sobre o banco aplicado e sobre o voltado: login por e-mail, `criar_conta` de seis argumentos, casa,
painel, exportações e exclusão de conta responderam como esperado. Uma mudança de comportamento: documento com
pontuação em `cadastrar_estabelecimento` passa a ser normalizado em vez de recusado.

## Sem prova até aqui
No real, das 18 só houve leitura (`conferir.sql`, 24/12). Sem teste com o app iPhone 1.3.0 de verdade (só as chamadas). Funções novas da
`develop` não foram servidas contra o banco (valem os testes da CI) nem publicadas. `enviar-email` não foi exercitada.
Backup não conferido.
