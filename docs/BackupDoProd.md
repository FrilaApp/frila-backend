# Backup lógico cifrado

`scripts/backup-logico.sh` gera um pacote v2 com `banco.dump` (pg_dump custom),
`extensoes.sql` (suplemento de dados de extensão) e `formato.txt`. Cifra o pacote
com chave pública, publica apenas `.tar.age`/`.tar.cms` e remove todos os claros.
Não usa Docker nem Supabase CLI. Complementa o ensaio local existente em
`scripts/ensaio-restauracao.sh`, que depende de Docker.

## Configuração e execução manual

Use Bash, `tar` padrão (GNU tar no Linux ou bsdtar no macOS), Git, `psql` e `pg_dump` compatível com o servidor.
O script consulta `server_version_num` em transação **READ ONLY**, compara a versão
principal do `pg_dump` e recusa cliente mais antigo antes de criar pasta/dump.
Use a mesma instalação de `psql`/`pg_dump` no PATH. Para o dev PostgreSQL 17, use
`/opt/homebrew/opt/postgresql@17/bin`. Conforme a [documentação do pg_dump](https://www.postgresql.org/docs/17/app-pgdump.html),
cliente mais antigo não exporta servidor mais novo; a comparação é de versão
principal (17.11 atende servidor 17.6), sem exigir igualdade de patch.
Precisa de conexão PostgreSQL com permissão
para exportar todos os objetos; token da API Supabase não substitui essa conexão.

| Variável | Valor |
| --- | --- |
| `BACKUP_DB_URL` | Conexão PostgreSQL percent-encoded, somente no ambiente |
| `BACKUP_DIR` | Pasta absoluta dedicada, fora de qualquer Git, inclusive por symlink |
| `BACKUP_PUBLIC_KEY` | Destinatário público age, ou caminho de certificado público PEM RSA no fallback |
| `BACKUP_KEEP` | Quantidade a manter nessa pasta; padrão `14` |
| `BACKUP_CIPHER` | `auto` (padrão), `age` ou `openssl` |

Em `auto`, usa age quando instalado; caso contrário, OpenSSL **3**, CMS com
AES-256-GCM e RSA-OAEP. Certificado PEM e destinatário age são formatos diferentes:
ao mudar o modo, configure também a chave pública correspondente. O script nunca
precisa da chave privada.

Guarde a identidade privada age (gerada por `age-keygen`) ou a chave RSA privada
fora do Git, com permissão `0600` e cópia separada protegida. Uma pasta sugerida é
`~/.config/frila/backup/` (`0700`). Distribua apenas a chave pública ao operador de
backup. No fallback, Cauê provisiona um certificado público RSA correspondente à
chave privada; OpenSSL do macOS sem suporte a CMS/GCM não serve.

Depois de Cauê carregar a conexão no ambiente por seu mecanismo seguro, sem
imprimir ou colocar a conexão no histórico:

```bash
set +x
export PATH="/opt/homebrew/opt/postgresql@17/bin:/opt/homebrew/bin:$PATH"
export BACKUP_DIR="$HOME/Backups/frila-dev"
export BACKUP_CIPHER=age
export BACKUP_PUBLIC_KEY="$(cat "$HOME/.config/frila/backup/destinatario.age")"
export BACKUP_KEEP=14
./scripts/backup-logico.sh
unset BACKUP_DB_URL
```

`destinatario.age` contém somente o destinatário público produzido por `age-keygen -y`.
Para o fallback, selecione `BACKUP_CIPHER=openssl` e defina `BACKUP_PUBLIC_KEY` como
o caminho do certificado público PEM RSA. O script exige a conexão em `BACKUP_DB_URL`; não lê arquivos
de credenciais. SSL é exigido por padrão; configure validação de certificado na
conexão para o ambiente remoto. Apenas o ensaio descartável usou `sslmode=disable`.

Use uma pasta por ambiente. A retenção considera mtime, mantém o backup recém
gerado e só remove nomes próprios `frila-backup-*.tar.age`/`.tar.cms` e legados
`.dump.age`/`.dump.cms`, com formato validado. Só roda após dump, suplemento,
cifra e remoção dos claros bem-sucedidos. Arquivo cifrado
com permissão `0600`, pasta `0700`. Falha retorna código não zero; saída sensível dos
subprocessos é suprimida. Não rode com rastreamento/depuração de ambiente.

Uma trava impede duas execuções na mesma pasta. Após queda abrupta, confira se
nenhuma execução está viva antes de remover `.backup-logico.lock` e eventuais
`.backup-logico.*` residuais. Interrupções tratáveis limpam esses temporários;
desligamento forçado/SIGKILL exige essa conferência manual.

## Decifrar e restaurar em destino descartável

Provisionar primeiro um **banco/projeto descartável vazio**, com extensões e roles
compatíveis. Nunca apontar a restauração ao frila-dev usado pelo time nem ao prod.
Cauê deve conferir também os privilégios padrão do destino antes de restaurar ACLs.
`ARQUIVO_CIFRADO`, `CHAVE_PRIVADA` e `CERTIFICADO_PUBLICO` abaixo são caminhos locais;
`RESTORE_DB_URL` é a conexão do destino descartável carregada somente no ambiente.

Execute em Bash. Decifre para temporário restrito e valide o código de saída antes
de chamar `pg_restore`: uma cifra autenticada pode produzir bytes antes de detectar
adulteração, por isso não use pipe direto para o banco.

```bash
set +x
set -euo pipefail
umask 077
tmp_restore=$(mktemp -d)
trap 'rm -rf -- "$tmp_restore"' EXIT

# Escolha UM comando, conforme a extensão da cifra:
age --decrypt --identity "$CHAVE_PRIVADA" \
  --output "$tmp_restore/pacote" "$ARQUIVO_CIFRADO" >/dev/null 2>&1
# Ou, para .cms, em vez do comando age:
# openssl cms -decrypt -binary -inform DER -in "$ARQUIVO_CIFRADO" \
#   -recip "$CERTIFICADO_PUBLICO" -inkey "$CHAVE_PRIVADA" \
#   -out "$tmp_restore/pacote" >/dev/null 2>&1

case "$ARQUIVO_CIFRADO" in
  *.tar.age|*.tar.cms)
    tar -xf "$tmp_restore/pacote" -C "$tmp_restore" formato.txt banco.dump extensoes.sql
    [[ "$(cat "$tmp_restore/formato.txt")" == frila-backup-v2 ]]
    ;;
  *.dump.age|*.dump.cms) mv "$tmp_restore/pacote" "$tmp_restore/banco.dump" ;;
  *) exit 1 ;;
esac
```

Depois restaure, no mesmo terminal:

```bash
pg_restore --exit-on-error --single-transaction --no-owner \
  --dbname "$RESTORE_DB_URL" "$tmp_restore/banco.dump" >/dev/null 2>&1
if [[ -f "$tmp_restore/extensoes.sql" ]]; then
  psql -X --no-password --set ON_ERROR_STOP=1 --single-transaction \
    --dbname "$RESTORE_DB_URL" --file "$tmp_restore/extensoes.sql" >/dev/null 2>&1
fi
unset RESTORE_DB_URL
```

Se algum comando falhar, encerre a sessão de ensaio e investigue sem publicar saída
crua, que pode conter conexão ou conteúdo de linhas. Depois confira contagens,
hashes dos dados, constraints, índices, políticas RLS, sequências e permissões com
consultas que não exponham dados pessoais. Remova o destino descartável ao concluir.

### Quando uma trava recusa uma linha da cópia

Uma trava `check` é conferida de novo na restauração, linha por linha. Se ela depende do relógio (por exemplo,
`data >= current_date`), uma linha que era válida quando foi gravada pode não passar mais. Como o `pg_restore` roda com
`--exit-on-error --single-transaction`, a consequência não é perder só aquela linha ou aquela tabela: **nada é restaurado**.

Antes de contornar, confirme que o problema é a trava, não o dado: a linha era válida quando foi gravada e a trava compara
com o momento da leitura. Se o dado estiver errado de verdade, pare e investigue.

**Pelo roteiro** (`scripts/restauracao-real.sh`): quando isso acontece, ele diz o nome da trava e como rodar de novo,
sem mostrar a linha:

```bash
SEM_TRAVA="esquema.tabela:nome_da_trava" ARQUIVO_CIFRADO=… CHAVE_PRIVADA=… SAIDA=… ./scripts/restauracao-real.sh
```

**À mão.** O bloco de restauração acima fecha o terminal e apaga a cópia aberta no primeiro erro (`set -e` e `trap`).
Abra um terminal novo, **rode de novo o primeiro bloco, o de preparação** (decifrar e extrair, até o `esac`) e siga, um bloco
de cada vez.

1. Desligue a saída no primeiro erro, repita a restauração inteira guardando o erro e confirme que é uma trava. O erro tem
   linhas da cópia: não abra o arquivo nem cole em lugar nenhum; o comando mostra só os nomes.

```bash
set +eu
pg_restore --exit-on-error --single-transaction --no-owner \
  --dbname "$RESTORE_DB_URL" "$tmp_restore/banco.dump" >/dev/null 2>"$tmp_restore/erro"
grep -m1 '^pg_restore: error: COPY failed for table' "$tmp_restore/erro" | grep -oE 'relation "[a-z_0-9]+" violates check constraint "[a-z_0-9]+"'
```

**Só siga se aparecer a linha `relation "…" violates check constraint "…"`.** Sem ela o problema é outro: pare.

2. Confirme que o destino continua vazio (a restauração inteira foi desfeita). Tem de sair `0`:

```bash
sql() { psql -X --no-password --set ON_ERROR_STOP=1 --dbname "$RESTORE_DB_URL" -Atc "$1"; }
sql "select count(*) from pg_tables where schemaname in ('public', 'privado')"
```

3. Preencha com os nomes do passo 1 (o esquema quase sempre é `public` ou `privado`):

```bash
ESQUEMA=public
TABELA=nome_da_tabela
TRAVA=nome_da_trava
```

4. Restaure em três seções, sem a trava enquanto os dados entram. A definição que o banco devolve já vem com `CHECK (…)`:
   ela volta inteira, uma vez, seguida de um só `not valid`.

```bash
restaurar() { pg_restore --exit-on-error --single-transaction --no-owner --section="$1" \
  --dbname "$RESTORE_DB_URL" "$tmp_restore/banco.dump" >/dev/null 2>"$tmp_restore/erro" || { echo "a seção $1 falhou"; return 1; }; }
ALVO="\"$ESQUEMA\".\"$TABELA\""
restaurar pre-data &&
  definicao=$(sql "select pg_get_constraintdef(oid) from pg_constraint where contype = 'c' and conrelid = '$ALVO'::regclass and conname = '$TRAVA'") &&
  [ -n "$definicao" ] &&
  sql "alter table $ALVO drop constraint \"$TRAVA\"" &&
  restaurar data &&
  restaurar post-data &&
  sql "alter table $ALVO add constraint \"$TRAVA\" ${definicao% NOT VALID} not valid" &&
  echo "restaurado, com a trava de volta"
```

**Só siga se sair `restaurado, com a trava de volta`.** Se não sair, descarte o destino e comece de novo.

Siga para o suplemento (`extensoes.sql`) como no roteiro acima. A trava volta `not valid`: ela não confere as linhas que
já vieram, mas continua valendo para o que for gravado depois, **inclusive um `update` na linha antiga**. Se o banco
restaurado for servir o app, conserte a trava por migração antes de liberar o acesso.

O suplemento consulta `pg_depend`, `pg_extension.extconfig`, `pg_class` e
`pg_attribute`: seleciona tabelas ordinárias pertencentes a extensões, fora de
`extconfig`, com linhas, sem lista fixa de tabelas de filas. Usa `COPY TO STDOUT`
com colunas explícitas, sem colunas geradas, e gera `COPY FROM stdin` para restaurar.
O dump e o suplemento compartilham o snapshot de uma transação READ ONLY mantida
pela sessão psql; o pg_dump filho recebe `--snapshot`. `row_security=off` evita
exportação silenciosamente filtrada por políticas. Qualquer erro de leitura/COPY/dump
impede publicar o pacote. O suplemento limpa com `TRUNCATE ONLY` cada tabela que
reporá; rode só no destino descartável após o dump. Se constraints impedirem o
suplemento, descarte o destino e investigue; não considere restauração parcial aprovada.

**Perda aceita por Nick Fury em 20/10 às 23h:** `net._http_response` é log transitório
de respostas HTTP do pg_net e fica fora do dump e do suplemento. Sua divergência de linhas
é esperada; não é dado necessário para reconstruir as filas. Backups legados
`.dump.*` não possuem suplemento e não recuperam `pgmq.meta`.

O archive guarda ACLs e definições de RLS, mas `pg_dump` não exporta roles globais,
senhas de roles, configuração do projeto, chaves do Vault, Edge Functions ou arquivos
binários do Storage. Metadata de Storage não substitui os arquivos. A restauração
de ownership é omitida no exemplo; as roles citadas em ACLs precisam existir. No
Supabase gerenciado, permissões, extensões e objetos de sistema ainda precisam do
ensaio real. Não exclua esquemas silenciosamente para contornar erro de permissão.

## Ensaios sintético e no dev real

Em 20/10/2026, Postgres **16.13 Homebrew**, porta alta livre, escuta exclusivamente
em `127.0.0.1`, dados sintéticos: 10.000 clientes e 50.000 turnos. OpenSSL **3.6.4**,
certificado/chave de ensaio RSA 3072, CMS AES-256-GCM + RSA-OAEP.

| Etapa | Tempo medido | Tamanho |
| --- | ---: | ---: |
| `pg_dump` custom | 0,0657 s | 297.028 bytes |
| Cifrar | 0,0068 s | 304.697 bytes |
| Decifrar | 0,0090 s | Pacote v2 |
| `pg_restore` em banco vazio | 0,0538 s | 60.000 linhas |

Backup completo com validação do destinatário e limpeza: **0,3769 s**. Medições por
relógio monotônico externo ao script; a saída operacional do script usa segundos
inteiros. Hashes e estrutura restaurados conferidos, adulteração da cifra recusada,
retenção 14/2, falhas de dump/cifra e limpeza conferidas. Cluster desligado e
diretório temporário, dumps e chaves de ensaio apagados. Esses números medem apenas
a base sintética; não estimam duração nem recuperabilidade do Supabase real.

**Ensaio real com PostgreSQL 17 e age — 20/10/2026.** A conexão do session
pooler foi carregada em memória/ambiente a partir de `~/.config/frila/dev-db-url`,
com autorização de Cauê, sem imprimir ou registrar seu conteúdo. A origem foi
usada apenas para SELECTs em transação `REPEATABLE READ READ ONLY` e `pg_dump`.
O script exporta o snapshot dessa transação para o pg_dump filho. O medidor
importa esse mesmo snapshot para conferir as contagens, sem substituí-lo; o
suplemento é extraído pela sessão que mantém o snapshot vivo.

O destino usa PostgreSQL **17.11 Homebrew**, com cópia temporária dos binários,
headers, bibliotecas e arquivos de extensão. A árvore de diretórios preserva o
layout relativo do brew para que `pg_config` e o servidor resolvam os arquivos
**na cópia**, sem instalar extensões na instalação do PostgreSQL do Mac.
`initdb` cria um cluster novo; `pg_ctl` usa porta alta livre, escuta somente em
`127.0.0.1` e socket Unix desativado. Nenhum serviço brew é iniciado ou alterado.
Logs de SQL/erros do servidor não são gravados; saídas de ferramentas ficam
capturadas em memória, sem publicar conteúdo de linhas ou credenciais.

Foram criadas **15 roles auxiliares NOLOGIN**, sem senhas, para resolver as ACLs
do archive. A restauração usa `--no-owner --single-transaction --exit-on-error`.
Isso não reproduz atributos globais, membership, autenticação ou ownership de
produção. Nenhuma role do dev foi criada ou alterada.

**Correção das extensões, aceita para ensaio em 20/10 às 23h.** O pacote v2
acrescenta o suplemento dinâmico. Medições finais com age **1.3.2** (relógio
monotônico externo ao script):

| Etapa real | Tempo medido | Tamanho |
| --- | ---: | ---: |
| `pg_dump` 17 custom | 53,2899 s | 2.820.466 bytes |
| Suplemento descoberto pelo catálogo | Incluído no backup | 277 bytes, 1 tabela |
| Pacote v2 antes da cifra | Incluído no backup | 2.827.264 bytes |
| Cifrar pacote com age | 0,0086 s | 2.828.152 bytes |
| Decifrar pacote com age | 0,0096 s | 2.827.264 bytes |
| `pg_restore` transacional | 1,2700 s | Código 0 |
| Restaurar suplemento com psql | 0,0212 s | Código 0 |
| `initdb` isolado | 0,4122 s | Cluster novo |

Backup completo com preflight, contagens da instrumentação, suplemento e limpeza:
**55,5415 s**. Dump/cifra/decifra/restaurações terminaram com código zero.
O TOC contém **81 itens TABLE DATA**, incluindo **2 tabelas de filas do pgmq**.
As 81 tabelas identificadas no TOC tiveram contagens iguais. As extensões também
criam tabelas; por isso a comparação integral cobre **85 tabelas** em cada lado,
sem ausentes ou extras: **84 contagens iguais**, com uma diferença aceita abaixo.
Total: **77.342 linhas no snapshot do dev**, **76.970 no restaurado**.
Em `public`: **22 tabelas, 137 linhas em cada lado, zero divergências**.

| Prova das filas e exceção aceita | Dev | Restaurado |
| --- | ---: | ---: |
| `pgmq.meta` | 2 linhas | 0 após dump; **2 após suplemento** |
| Tabelas das filas incluídas no archive | 2 | 2 presentes após restauração |
| `pgmq.list_queues()` no destino | Não altera origem | **2 filas retornadas** |
| `net._http_response` (log transitório, perda aceita) | 372 linhas | 0 |

**Bloqueio das extensões fechado:** dados de `pgmq.meta` vêm do suplemento
cifrado, descoberto pelo catálogo, e as filas são listadas no destino. Nenhum
metadado foi fabricado. A única divergência é o log transitório autorizado;
`--exclude-table-data=net._http_response` também o exclui explicitamente do dump.
Os números são do snapshot deste ensaio e não estimam duração do prod.

Cluster desligado com `pg_ctl stop`; diretório temporário, cópia do servidor,
dumps claros/cifrados e chave age temporária apagados. GEOS, PROJ, pkgconf e
libxml2, instalados só para o build, também removidos. PostgreSQL 16/17 e age
provisionados por Cauê permanecem disponíveis. Prod não foi acessado.

| Extensão adicional no destino | Tratamento executado |
| --- | --- |
| `supabase_vault` 0.3.1 | Compilada da tag oficial v0.3.1, somente na cópia temporária; sem ler chave mestre do dev |
| `pg_net` 0.20.4 | Compilada da tag oficial v0.20.4; worker configurado para banco inexistente, sem enviar requisições restauradas |
| `pgmq` 1.5.1 | SQL oficial da tag v1.5.1 instalado como extensão real |
| `pg_cron` release v1.6.4 | Compilado da tag oficial; versão SQL local `1.6`, origem informa `1.6.4`; jobs desativados por `cron.launch_active_jobs=off` |
| `postgis` 3.3.7 | Compilado da distribuição oficial 3.3.7; sem raster/topology/SFCGAL, extensões que o dev não utiliza |

`plpgsql`, `pg_stat_statements`, `uuid-ossp`, `pgcrypto`, `btree_gist` e `citext`
usaram os arquivos do PostgreSQL 17 copiado. Não houve stubs, exclusão de schemas
nem filtragem do archive para contornar incompatibilidades. Os ajustes de build
no macOS foram caminho do SDK do Xcode, headers/libs gettext/libsodium e helper
`install-sh`; nenhuma definição SQL de aplicação foi alterada.

Fontes das extensões: [Vault](https://github.com/supabase/vault/tree/v0.3.1),
[pg_net](https://github.com/supabase/pg_net/tree/v0.20.4),
[pgmq](https://github.com/pgmq/pgmq/tree/v1.5.1),
[pg_cron](https://github.com/citusdata/pg_cron/tree/v1.6.4),
[PostGIS](https://postgis.net/docs/manual-3.3/postgis_installation.html).

A versão anterior do cliente (16.13) foi recusada pelo novo preflight contra o
servidor 17.6, antes de criar pasta de saída. O caminho OpenSSL foi testado
novamente com dados sintéticos e passou; age **1.3.2** foi usado no ensaio real.

**Cobertura e limites:** o pg_dump omite dados de tabelas pertencentes a extensões
fora de `extconfig`, conforme a [documentação do PostgreSQL](https://www.postgresql.org/docs/17/extend-extensions.html#EXTEND-EXTENSIONS-CONFIG-TABLES).
O pacote v2 cobre essas tabelas ordinárias com linhas pelo suplemento; neste dev,
a única selecionada foi `pgmq.meta`. O log `net._http_response` é excluído de forma
explícita e aceita. Chaves do Vault, roles globais, autenticação do projeto,
ownership e arquivos binários do Storage continuam fora do escopo validado.
As ACLs são aplicadas com roles auxiliares; não equivalem à configuração de segurança
do ambiente gerenciado. A compatibilidade deve ser reavaliada ao mudar extensões.

Além do ensaio real, uma extensão sintética instalada apenas na cópia temporária
provou descoberta sem lista fixa, cópia de quatro linhas com aspas, barra,
quebra de linha, NULL e Unicode, valores de identity e coluna gerada, com hash igual.
Um usuário sujeito a RLS foi recusado sem publicar backup. A regressão OpenSSL
com pacote v2 passou, incluindo falha SQL do suplemento e retenção entre formatos
novos e legados. O empacotamento com `tar` portátil (usando `COPYFILE_DISABLE=1` no macOS) empacota só os três arquivos (`formato.txt`, `banco.dump`, `extensoes.sql`), compatível tanto com GNU tar no Linux quanto com bsdtar no macOS.

Com as dependências resolvidas, um operador autorizado pode carregar a conexão
sem colocá-la no histórico e executar o comando da seção inicial:

```bash
set +x
export BACKUP_DB_URL="$(cat "$HOME/.config/frila/dev-db-url")"
./scripts/backup-logico.sh
unset BACKUP_DB_URL
```

Depois, decifrar e restaurar conforme a seção anterior, exclusivamente no destino
descartável. Medir e conferir os dados antes de considerar o ensaio aprovado.

## Configuração do prod e agendamento diário (.github/workflows/backup-prod.yml)

O backup diário do `frila-prod` (issue #352, RNF12) é automatizado pelo workflow
`.github/workflows/backup-prod.yml`. O workflow executa diariamente às **07:00 UTC**
(04:00 BRT, horário de menor movimento) e sob demanda via `workflow_dispatch`.

O fluxo executa `scripts/backup-logico.sh` num diretório temporário isolado do runner
fora do checkout (`BACKUP_DIR="${RUNNER_TEMP}/frila-backup-prod"`), empacota o dump
lógico v2 (`banco.dump`, `extensoes.sql` e `formato.txt`), cifra com `age` utilizando
a chave pública configurada, e transfere o pacote `.tar.age` diretamente para um bucket
de armazenamento S3-compatível (hoje, o Cloudflare R2 da conta do Frila, ver
[Onde fica o bucket](#onde-fica-o-bucket-e-as-chaves)) utilizando `aws-cli` com
`--endpoint-url`. O repositório é público: nenhum dump é publicado como artefato do
GitHub Actions (`upload-artifact` desativado), e todo dado claro em disco é apagado
pelo próprio script antes da publicação do arquivo cifrado.

### Environment `frila-backup` e segredos necessários

O job utiliza o Environment **`frila-backup`** no GitHub Actions.
Esse Environment é deliberadamente separado de `frila-prod`: o Environment `frila-prod`
possui (ou possuirá) revisores humanos obrigatórios para deploys e ações administrativas,
o que travaria qualquer agendamento automatizado na madrugada exigindo aprovação manual.
O Environment `frila-backup` isola as credenciais necessárias exclusivamente para a
rotina de backup, sem revisores impeditivos.

Segredos configurados no Environment `frila-backup` (sem valores reais no repositório):

| Segredo | Finalidade e Requisitos |
| --- | --- |
| `BACKUP_DB_URL` | Conexão PostgreSQL com `sslmode=require` apontando para o banco de produção `frila-prod`. Precisa de permissão para leitura de catálogo e exportação de dados via `pg_dump` e transação `READ ONLY`. |
| `BACKUP_PUBLIC_KEY` | Destinatário público `age` (`age1...`). Apenas a chave pública é necessária para cifrar. A chave privada correspondente **nunca** entra no repositório nem no GitHub Actions, devendo permanecer sob custódia offline segura dos administradores. |
| `BACKUP_S3_ENDPOINT` | URL do endpoint da API S3-compatível (ex.: `https://<account_id>.r2.cloudflarestorage.com` no Cloudflare R2 ou `https://s3.<region>.backblazeb2.com` no Backblaze B2). |
| `BACKUP_S3_BUCKET` | Nome do bucket dedicado no storage S3. |
| `BACKUP_S3_ACCESS_KEY_ID` | Chave de acesso (Access Key ID) da chave `backup-prod-escrita` (R2 Object Read & Write, limitada ao bucket; esse nível apaga, mas a trava do bucket segura os objetos por 14 dias, ver "Onde fica o bucket e as chaves"). |
| `BACKUP_S3_SECRET_ACCESS_KEY` | Chave secreta de acesso (Secret Access Key) correspondente. |

### Onde fica o bucket e as chaves

Desde 17/11/2026 o backup diário vai para a conta Cloudflare do Frila (frila.org). O destino anterior
deixou de receber envios e não é mais usado.

| Item | Valor |
| --- | --- |
| Bucket | `frila-backup-prod`, classe Standard |
| Regra de ciclo de vida | `expira-14-dias`: apaga o objeto 14 dias depois do envio. O upload multipart incompleto é abortado por outra regra, a padrão do R2, após 7 dias |
| Trava do bucket (Bucket Lock) | Regra `retencao-14-dias`, no bucket inteiro, com Lock Duration de 14 dias, ligada em 17/11/2026 (painel da Cloudflare, sem custo). Nenhum objeto pode ser apagado nem sobrescrito antes de 14 dias, nem pela chave de escrita. Convive com a `expira-14-dias`: a trava segura o objeto, e passados os 14 dias a regra de ciclo de vida o remove. Como provar: ver "Como provar a trava" |
| Chave `backup-prod-escrita` | R2 API Token com **Object Read & Write**, limitado ao bucket `frila-backup-prod`. Esse nível **grava, lê, lista e apaga** objetos do bucket: o R2 não oferece token só de gravação. Alimenta os segredos `BACKUP_S3_ACCESS_KEY_ID` e `BACKUP_S3_SECRET_ACCESS_KEY` do Environment `frila-backup`. É usada pelo GitHub Actions todo dia e foi usada também, uma vez, em 17/11, no envio manual de ensaio feito a partir do Mac de custódia |
| Chave `backup-prod-leitura` | R2 API Token com **Object Read only**, limitado ao mesmo bucket. Serve para restaurar: lista e baixa, e recusa gravação (`AccessDenied` num `PutObject` de teste). Não está no GitHub |

Nível das chaves, limite ao bucket, classe Standard e a regra do multipart: conferidos no painel da Cloudflare
em 17/11/2026 (não por comando). Provado por comando: o `AccessDenied` da chave de leitura num `PutObject`, o
`x-amz-expiration` de cada objeto e o `AccessDenied` de `GetBucketLifecycleConfiguration` na chave de escrita.

**O que a chave de escrita pode fazer.** O nível Object Read & Write inclui apagar e sobrescrever, e quem tiver o
segredo `BACKUP_S3_SECRET_ACCESS_KEY` (o GitHub Actions e o Mac de custódia) tem esse nível. O que segura os
backups é a **trava do bucket**: enquanto o objeto tem menos de 14 dias, nem essa chave o apaga nem o
sobrescreve (`ObjectLockedByBucketPolicy`); só se cria objeto novo, e é isso que o envio diário faz. Passados os 14
dias, a `expira-14-dias` tira o objeto. Consequência: um objeto enviado por engano também fica 14 dias. A 2ª
defesa é a **cópia local diária no Mac de custódia**, fora do bucket, com `BACKUP_KEEP=14` (o log do roteiro mostra
`retidos=14`, conferido em 17/11).

**Como provar a trava.** Com a chave de escrita (lida do teclado, como em "Como restaurar a partir do bucket"),
use um objeto de teste e **nunca um backup real**: se a trava estivesse desligada, o delete apagaria o objeto.
O nome começa por `0-` para ficar antes dos backups na listagem.

```bash
set +x
printf 'Access Key ID (backup-prod-escrita): '; read -rs AWS_ACCESS_KEY_ID; echo
printf 'Secret Access Key (backup-prod-escrita): '; read -rs AWS_SECRET_ACCESS_KEY; echo
printf 'Endpoint S3 da conta do Frila: '; read -r R2_ENDPOINT; echo
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT AWS_DEFAULT_REGION=auto
TESTE="$(mktemp)"; echo "teste da trava" > "$TESTE"
CHAVE_TESTE="0-teste-trava-$(date +%Y%m%d%H%M%S).txt"

# 1. Objeto NOVO entra (tem de dar certo)
aws s3api put-object --bucket frila-backup-prod --key "$CHAVE_TESTE" --body "$TESTE" --endpoint-url "$R2_ENDPOINT"
# 2. Sobrescrever o mesmo objeto (tem de falhar com ObjectLockedByBucketPolicy)
aws s3api put-object --bucket frila-backup-prod --key "$CHAVE_TESTE" --body "$TESTE" --endpoint-url "$R2_ENDPOINT"
# 3. Apagar o mesmo objeto (tem de falhar com ObjectLockedByBucketPolicy)
aws s3api delete-object --bucket frila-backup-prod --key "$CHAVE_TESTE" --endpoint-url "$R2_ENDPOINT"

rm -f "$TESTE"
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT
```

O passo 1 grava e os passos 2 e 3 têm de dar erro com `ObjectLockedByBucketPolicy`. Se o 3 apagar o objeto, a trava
**não está valendo**: avise os sócios. O objeto de teste (1 linha) sai sozinho em 14 dias.

**Prova feita (17/11/2026, 19:37 UTC, com a chave de escrita).** Objeto novo: entrou. Sobrescrever o mesmo objeto:
`ObjectLockedByBucketPolicy`. `DeleteObject` nele: `ObjectLockedByBucketPolicy`. `DeleteObject` num backup real
anterior à trava (`...070106Z-OoHaLp`): `ObjectLockedByBucketPolicy`. O envio diário segue entrando: o run
44160577046 fechou verde e deixou `frila-backup-20261117T194121Z-Iz0Y0p.tar.age` no bucket.

Os valores das chaves e o endpoint nunca entram no repositório. O endpoint (`BACKUP_S3_ENDPOINT`) e o nome
do bucket (`BACKUP_S3_BUCKET`) também ficam só no Environment `frila-backup`.

**Quem pode abrir o backup.** O segredo `BACKUP_PUBLIC_KEY` é o destinatário público da identidade age guardada
no Mac de custódia. Vale para os backups enviados a partir de **17/11/2026 18:16 UTC**: esses abrem com essa
identidade. Os objetos que o GitHub Actions enviou antes das 18:16:38 UTC foram cifrados para outro
destinatário, cuja chave privada o time não tem; no bucket novo há um só (`5CToxM`, do 1º run), que expira
sozinho em 01/12/2026. Os envios do destino anterior ficam lá e não entram na restauração.

Variável opcional (Action Variables):
- `BACKUP_S3_REGION`: Região S3 (padrão: `auto`).
- `BACKUP_LIMITE_GB`: Limite de armazenamento para projeção de custos e alertas em GB (padrão: `10`, alinhado à cota gratuita de 10 GB da Cloudflare R2 e Backblaze B2). **Variável de Environment (NÃO segredo)**.

### Política de Retenção de 14 dias

A política de retenção dos backups é implementada em duas camadas:

1. **No bucket S3 (primária):** Há uma regra de ciclo de vida (Lifecycle Rule) no bucket,
   `expira-14-dias`, com expiração e exclusão automática de objetos após 14 dias
   (`Delete after 14 days`). Assim nenhuma rotina precisa apagar objeto à mão. A regra
   **sozinha não impede** apagar antes: quem impede é a trava do bucket `retencao-14-dias` (14 dias, ver
   "Onde fica o bucket e as chaves"). A credencial do GitHub Actions (Object Read & Write) tem nível de
   apagar, mas a trava o recusa até o objeto completar 14 dias; depois disso a `expira-14-dias` o remove.

   **Prova da regra (17/11/2026).** O R2 devolve a expiração em cada objeto. `HeadObject` do objeto enviado
   às 18:08:54 UTC trouxe `x-amz-expiration: expiry-date="Tue, 01 Dec 2026 18:08:54 GMT", rule-id="expira-14-dias"`,
   isto é, envio + 14 dias exatos. O objeto que o GitHub Actions enviou no 1º run trouxe a mesma regra,
   com vencimento em 01/12/2026 18:14:54 GMT. A chave de objeto **não lê a configuração** da regra
   (`GetBucketLifecycleConfiguration` dá `AccessDenied`, esperado nesse tipo de token): para ver a regra em si,
   use o painel da Cloudflare. Para conferir que ela vale, use `HeadObject` e procure `x-amz-expiration`.
2. **No runner local:** O script `scripts/backup-logico.sh` define `BACKUP_KEEP=14`
   durante sua execução local, e o job limpa completamente o diretório temporário no
   runner ao final (`if: always()`).

### Monitoramento e limites de armazenamento do backup (Storage R2 / B2)

O backup diário inclui uma verificação automatizada de consumo de armazenamento (`scripts/verifica-limite-backup.sh`), garantindo que o volume total de backups nunca se aproxime silenciosamente do teto do plano gratuito do storage externo (**10 GB** no Cloudflare R2 e no Backblaze B2).

#### Contexto e fatos medidos

- **Volumetria do banco:** O banco de produção `frila-prod` foi medido em 04/11/2026 totalizando **37 MB** em disco (com aproximadamente 2 MB de dados de aplicação nos esquemas `public` e `privado`, e o restante composto pelo catálogo do PostgreSQL e extensões gerenciadas do Supabase como PostGIS e Vault).
- **Consumo projetado:** Com o empacotamento v2 e cifra `age`, cada dump gera um arquivo compacto (~2.8 a 3.5 MB compactado/cifrado). Com a política de retenção de **14 dias** (`BACKUP_KEEP=14`), o volume cumulativo mantido no storage é de aproximadamente **500 MB a 600 MB**, correspondendo a cerca de **5% a 6%** da cota gratuita de 10 GB.

#### Restrição arquitetural: Projeção linear determinística (não é inventário nem medição)

A credencial de acesso S3 configurada no GitHub Actions (`backup-prod-escrita`, Object Read & Write) poderia listar o bucket, mas a verificação **não o lista**.

Por isso a verificação adota **projeção linear determinística**: logo após o upload, o passo `Verificar limite de armazenamento do backup` no workflow lê o tamanho exato do arquivo `.tar.age` recém-enviado, multiplica pela retenção configurada (`BACKUP_KEEP=14`), e compara o resultado contra o limite em `BACKUP_LIMITE_GB`.

> [!IMPORTANT]
> **Distinção conceitual mandatória:**
> - **Projeção linear determinística (no runner):** Multiplicação direta do tamanho do artefato do dia pela retenção ($\text{tamanho} \times 14$). Avalia se a taxa diária atual comprometeria a cota se mantida durante o ciclo. **NÃO é medição do bucket e NÃO é inventário remoto.**
> - **Regra de Ciclo de Vida / Lifecycle Rule (no bucket):** É estritamente uma **política assíncrona de expurgo** (`Delete after 14 days`). **Lifecycle NÃO é inventário e NÃO é medição**: ele remove objetos antigos em segundo plano, sem emitir relatórios de volumetria e sem alertar sobre consumo de cota.
> - **Mecanismo de métricas do Cloudflare R2:** O R2 não oferece relatório diário de inventário em lote (como o S3 Inventory da AWS). As métricas de uso no R2 são agregadas pelo plano de controle da Cloudflare (dashboard e GraphQL Analytics `r2StorageAdaptiveGroups`), com defasagem típica de 24 h a 48 h. No plano gratuito do R2, não há alertas nativos de percentual de cota pré-configurados sem vinculação de faturamento ou Workers. Por isso, a projeção preventiva imediata pós-dump no runner garante observabilidade determinística no momento exato de cada execução.

#### Portões e alertas operacionais no GitHub Actions

O script `scripts/verifica-limite-backup.sh` opera sob três faixas de controle:

1. **Abaixo de 50% (< 5 GB):** Status seguro (`OK`), conclui com exit code 0 e registra a volumetria e porcentagem no `GITHUB_STEP_SUMMARY`.
2. **Entre 50% e 80% (5 GB a 8 GB):** Faixa de aviso. Emite anotação `::warning::` no log da Action e destaca o alerta no Step Summary, concluindo com exit code 0 para permitir acompanhamento preventivo sem interromper o serviço.
3. **A partir de 80% (>= 8 GB):** Limiar crítico de risco. Emite anotação `::error::` e **falha o job com exit code 1**. Essa falha intencional dispara os alertas de execução com falha monitorados pelo Vigia / equipe, garantindo ação imediata antes do esgotamento da cota gratuita.

#### Como alterar o limite (`BACKUP_LIMITE_GB`)

O limite de armazenamento é parametrizável via variável de ambiente do GitHub Actions:

1. Acesse o repositório no GitHub: **Settings** → **Environments** → **`frila-backup`**.
2. Na seção **Environment variables** (atenção: variável, **NÃO** segredo), adicione ou edite `BACKUP_LIMITE_GB`.
3. Defina o valor desejado em GB (ex.: `10` para 10 GB, `20` para plano pago de 20 GB, ou `5` para um teto mais restrito). O valor padrão caso a variável não seja configurada é `10`.

#### Observabilidade externa e defesa em profundidade

Para complementar a projeção determinística da esteira sem conceder permissões extras ao runner:

- **Backblaze B2:** Permite configurar em *Caps & Alerts* limites de faturamento e alertas diários por e-mail quando o uso se aproxima do teto.
- **Cloudflare R2:** Acompanhamento periódico da volumetria real via dashboard Cloudflare (R2 → Overview / Analytics) ou consultas analíticas GraphQL, ciente da defasagem de processamento do plano de controle.

## Restauração real de 17/11/2026

Cartão `U3RlsJF7` (pedido 16-28, item 7). Um backup real do `frila-prod` foi decifrado e restaurado num
Postgres descartável, e as contagens de linhas foram conferidas. Roteiro: `scripts/restauracao-real.sh`.

### De onde veio o arquivo

Duas provas, uma por caminho.

**1. Cópia local (16/11, 21:34 em Brasília).** O primeiro ensaio, em 17/11 de madrugada, usou a cópia local do
Mac de custódia e não o bucket, porque ainda não havia credencial de leitura do R2.

- Arquivo: `frila-backup-20261117T003409Z-jK1Mho.tar.age`, com 5.165.480 bytes. Gerado às 00:34:09 UTC de
  17/11 (21:34:09 em Brasília, 16/11). É o backup que o roteiro do Prod "ligar a busca" tira antes de aplicar,
  pelo `scripts/backup-logico.sh` da árvore do corte, e o mais novo da pasta local.
- Formato: o mesmo do bucket. O pacote decifrado trouxe `formato.txt` = `frila-backup-v2`, `banco.dump`
  (5.156.906 bytes) e `extensoes.sql` (375 bytes).
- Chave: o roteiro cifra para o destinatário público do Mac de custódia, e a decifra usou a identidade
  privada desse destinatário.

**2. Bucket do Frila (17/11, à tarde).** A pendência da primeira rodada está **FEITA**. Com a chave
`backup-prod-leitura` e o bucket na conta do Frila:

- **Envio manual.** O backup local das 04:00 foi enviado com a chave de escrita, baixado com a de leitura e
  conferido: `sha256` igual ao do arquivo local. Restauração real: rc=0, 116 tabelas iguais + 1 igual pelo
  suplemento + 2 vazias sem dados no pacote, RTO sem download de 7,46 s.
- **Caminho diário do GitHub Actions.** O 1º run (44144914807, `workflow_dispatch` na `develop`) fechou verde, mas o
  objeto dele **não abriu** com a identidade do Mac (`age não decifrou`): o `BACKUP_PUBLIC_KEY` gravado em
  04/11 era de outro destinatário. Às 18:16:38 UTC o segredo passou a ser o destinatário público do Mac
  (gravado por entrada padrão, a chave privada nunca saiu do Mac).
- **Run 44146116086** (`workflow_dispatch` na `develop`, verde): objeto
  `frila-backup-20261117T182044Z-ESX4mO.tar.age`, com 5.193.144 bytes. Baixado com a chave de leitura em
  **3 s**. `scripts/restauracao-real.sh`: rc=0; 120 tabelas contadas, **116 iguais**, 1 igual pelo
  suplemento (`pgmq.meta`) e 2 vazias sem dados no pacote (`net._http_response` e `net.http_request_queue`);
  "OK: restaurado igual ao pacote em todas as tabelas contadas". **RTO sem download: 5,93 s** (com o download,
  cerca de 9 s). O decifrado foi apagado e o contêiner removido.
- O objeto do 1º run (`frila-backup-20261117T181453Z-5CToxM.tar.age`) segue no bucket, cifrado para o
  destinatário antigo, e expira sozinho em 01/12/2026.

Resultado: o caminho completo (Actions → R2 do Frila → download → decifra → restauração) está provado, e o
`BACKUP_PUBLIC_KEY` do GitHub é, de fato, o destinatário do Mac de custódia.

### Como restaurar a partir do bucket

Precisa de: a chave `backup-prod-leitura` (endpoint, Access Key ID e Secret lidos do teclado para variáveis de
ambiente, nunca escritos na linha de comando nem em arquivo dentro do Git), a identidade privada age do
destinatário, `aws-cli`, `age`, Docker e `pg_restore` 17 ou mais novo no `PATH`.

Rode a partir da **raiz do checkout** do `frila-backend` (o roteiro é `./scripts/restauracao-real.sh`). Execute
o bloco por partes, não colado de uma vez: as linhas `read` esperam você digitar.

```bash
set +x
# Pasta de saída nova, só sua (700), fora de qualquer repositório Git
export SAIDA="$(mktemp -d "${TMPDIR:-/tmp}/frila-restauracao.XXXXXX")"
chmod 700 "$SAIDA"

# Credenciais lidas do teclado (não aparecem na tela nem no histórico do shell)
printf 'Access Key ID (backup-prod-leitura): '; read -rs AWS_ACCESS_KEY_ID; echo
printf 'Secret Access Key (backup-prod-leitura): '; read -rs AWS_SECRET_ACCESS_KEY; echo
printf 'Endpoint S3 da conta do Frila: '; read -r R2_ENDPOINT; echo
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT AWS_DEFAULT_REGION=auto

# 1. Escolher o backup mais novo: o nome leva a data e a hora, e o filtro tira objetos que não são backup
#    (como os de teste da trava), que também ficam no bucket por 14 dias
aws s3 ls "s3://frila-backup-prod/" --endpoint-url "$R2_ENDPOINT" | grep 'frila-backup-.*\.tar\.age$' | tail -1

# 2. Baixar (troque <arquivo> pelo nome inteiro, sem o .tar.age)
aws s3 cp "s3://frila-backup-prod/<arquivo>.tar.age" "$SAIDA/" --endpoint-url "$R2_ENDPOINT"

# 3. Restaurar num Postgres descartável (contêiner sem rede)
export PATH="/opt/homebrew/opt/postgresql@17/bin:$PATH"
ARQUIVO_CIFRADO="$SAIDA/<arquivo>.tar.age" CHAVE_PRIVADA="<caminho da identidade age>" \
  ./scripts/restauracao-real.sh

# 4. Limpar
rm -f "$SAIDA/<arquivo>.tar.age"
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY R2_ENDPOINT
```

- Só backups de **17/11/2026 18:16 UTC em diante** abrem com a identidade do Mac de custódia.
- O roteiro exige `pg_restore` 17 ou mais novo e para antes de começar se a versão for menor.
- O roteiro apaga o decifrado e o contêiner ao terminar, também na falha. O passo 4 apaga o `.tar.age`
  baixado; na pasta de saída ficam só os tempos e as contagens (`tempos.tsv` e afins), sem linha de dado.
- Esse caminho restaura só o banco. Auth, Edge Functions, segredos, Vault e os arquivos do Storage seguem
  fora do backup (ver "Decifrar e restaurar em destino descartável").

### Restaurou uma cópia anterior a 08/12/2026? Anule os telefones de novo

Em 08/12/2026 o Frila apagou os telefones guardados (migração `20261208090000_anular_telefones_gravados.sql`; o
cadastro não pede mais telefone). As cópias feitas antes da anulação ainda têm os números, inclusive as de
08/12/2026 anteriores a ela (o backup do E3 do pacote da F-0412.E é uma delas), e saem do rodízio sozinhas
(14 dias no armazenamento externo; 14 cópias mais novas no computador da equipe). Se alguém restaurar uma dessas
cópias **num banco que vá servir o app** (projeto novo, volta de incidente), antes de liberar o acesso ao app,
nesta ordem:

1. Veja o topo do banco restaurado: `select max(version) from supabase_migrations.schema_migrations;`. Se for
   **anterior a `20261204213000`**, aplique antes as migrações da F-0412, `20261204210000` e `20261204213000`.
   Sem a segunda, a trava `telefone_ate_anonimizar` ainda existe e o passo 2 falha com 23514 em conta ativa.
2. Reaplique a migração `20261208090000_anular_telefones_gravados.sql` **inteira**, não só o `update`: as funções
   de demonstração antigas (`privado.renovar_dados_demonstracao` e `privado.semear_vagas_demonstracao`) gravam
   telefone de novo, e a migração as troca pelas novas. Ela é reexecutável.
3. Confira que não sobrou número, sem mostrar nenhum:

```sql
select count(*) from public.usuario where telefone is not null;  -- tem de dar 0
```

Num destino descartável que ninguém usa (o ensaio de restauração), não é preciso. Esta regra sai do documento
quando a última cópia anterior à anulação sair do rodízio (Inferência: 14 dias depois do dia do backup do E3,
que é a cópia mais nova com números; no computador da equipe, quando as 14 mais novas forem todas posteriores à
anulação). A data certa se escreve aqui quando o E4 rodar no Prod.

### Destino descartável

- Imagem `public.ecr.aws/supabase/postgres:17.6.1.075`, num contêiner do Colima com `--network none`: sem
  porta publicada e sem saída para a rede. O acesso foi só por `docker exec`, de modo que nada pôde apontar
  ao dev nem ao Prod.
- O banco `ensaio` foi criado antes do restore, com `cron.database_name = 'ensaio'` e
  `cron.launch_active_jobs = off`. Os 26 jobs restaurados não rodaram.
- Os papéis `supabase_functions_admin` e `supabase_realtime_admin` foram criados sem login, porque a imagem
  não os traz.
- Restore: `pg_restore --exit-on-error --single-transaction --no-owner`, mais o suplemento
  `extensoes.sql` (`psql --single-transaction`, `ON_ERROR_STOP`). Os dois terminaram com código 0.
- Logo depois do restore, `privado.chave_cursor_busca` ganhou chave nova, para a cópia não cunhar link de foto
  válido no Prod.
- Limpeza (pelo `trap`, que roda também na falha): a pasta temporária do decifrado ficou vazia (`ls -A` → `[]`)
  e foi removida, e o contêiner foi apagado (0 contêineres `frila-restauracao-*` no `docker ps -a`).

### Tempos medidos (RTO)

Relógio de alta resolução (`Time::HiRes`), em segundos. A rodada 1 (03:31 UTC) teve o restore perfeito, mas
parou na comparação por um defeito do contador do roteiro, já corrigido. A rodada 2 (03:34 UTC) passou
inteira.

| Etapa | Rodada 1 | Rodada 2 |
| --- | ---: | ---: |
| Baixar do bucket | n/a (arquivo local) | n/a (arquivo local) |
| Subir o contêiner, criar o banco e reiniciar | 7,756 | 4,000 |
| Decifrar com age | 0,047 | 0,024 |
| Extrair o pacote | 0,030 | 0,019 |
| Copiar para o contêiner | 0,218 | 0,097 |
| `pg_restore` | 1,908 | 0,972 |
| Suplemento `extensoes.sql` | 0,155 | 0,058 |
| **Total, sem o download** | **10,910** | **5,843** |

**RTO do banco, medido: cerca de 11 s** com o arquivo já no disco (primeiro ensaio, cópia local). Com o objeto
do GitHub Actions, em 17/11 à tarde: **5,93 s** sem download e cerca de 9 s com ele (download de 3 s). Esse número vale só para o banco num
Postgres descartável. Uma volta de verdade, num projeto Supabase novo, soma etapas que não foram medidas:
o download (5 MB), a criação do projeto, a configuração do Auth, as Edge Functions, os segredos e o Vault,
e os arquivos do Storage, que ficam fora do backup (ver "Decifrar e restaurar em destino descartável").

### Contagens de linhas

O pacote não grava contagem. O roteiro conta as linhas de cada `COPY` do `banco.dump` e do suplemento,
sem mostrar nenhuma linha, e compara com `count(*)` no restaurado. Depois compara com o Prod, numa transação
`REPEATABLE READ READ ONLY` com `row_security = off`, aberta às 03:34:50 UTC, 3 h 01 depois do snapshot.

As 5 tabelas `privado.registro_acesso*` foram restauradas, mas ficaram fora de toda contagem: decisão do
Cauê de 08/11/2026 (só se leem com ordem dele). O TOC tem 122 itens `TABLE DATA`, e foram comparadas
**120 tabelas**:

- **116 iguais** entre o pacote e o restaurado.
- **1 igual pelo suplemento:** `pgmq.meta`, com 4 linhas.
- **1 com linhas da própria extensão:** `extensions.spatial_ref_sys`. O pacote traz 0 linhas, porque o
  `pg_dump` só exporta o que o usuário acrescenta; o `CREATE EXTENSION postgis` cria 8.500, o mesmo que o Prod.
- **2 vazias e sem dados no pacote:** `net._http_response`, excluída de propósito (perda aceita em 20/10),
  e `net.http_request_queue`.
- **Nenhuma diferente.**

Total: **134.172 linhas no pacote** e **142.672 no restaurado** (134.172 + as 8.500 do PostGIS).

| Esquema | Tabelas | Pacote | Restaurado | Prod às 03:34:50 UTC |
| --- | ---: | ---: | ---: | ---: |
| `public` | 31 | 1.091 | 1.091 | 1.091 |
| `privado` (sem `registro_acesso*`) | 34 | 553 | 553 | 554 |
| `auth` | 27 | 296 | 296 | 296 |
| `storage` (só metadados) | 10 | 83 | 83 | 83 |
| `pgmq` | 9 | 446 | 446 | 446 |
| `cron` | 2 | 131.386 | 131.386 | 133.571 |
| `supabase_migrations` | 1 | 213 | 213 | 213 |
| `realtime` | 2 | 96 | 96 | 96 |
| `vault` (texto cifrado, sem a chave) | 1 | 8 | 8 | 8 |
| `extensions` | 1 | 0 | 8.500 | 8.500 |
| `net` | 2 | 0 | 0 | 366 |

Nas tabelas principais de `public`, restaurado = Prod: `evento_app` 501, `notificacao` 119,
`profissional_funcao` 79, `disponibilidade` 67, `funcao` e `posicao` 38 cada, `usuario` 33 e `vaga` 25.
`auth.users` tem 22.

Só 3 tabelas do Prod diferem do restaurado, e as três diferenças vêm do tempo:

| Tabela | Restaurado | Prod | Por quê |
| --- | ---: | ---: | --- |
| `cron.job_run_details` | 131.360 | 133.545 | São 2.185 execuções do pg_cron em 3 h 01 (Inferência: ~12 por minuto, 26 jobs) |
| `net._http_response` | 0 | 366 | Log transitório do pg_net, excluído do dump (perda aceita em 20/10) |
| `privado.recurso_versao_minima` | 4 | 5 | O "ligar a busca" rodou às 21:34:16 de Brasília, 7 s depois do backup, e o SQL dele insere a linha `busca_profissionais`/`ios` (o Android ficou desligado). A linha não foi lida |

### Horário real dos backups e RPO

O cron pede 07:00 UTC, mas o GitHub atrasou todas as execuções agendadas. Fonte: `gh run list --workflow
backup-prod.yml` e `gh api .../actions/runs/<id>/attempts/<n>`, lidos em 17/11/2026 às 03:2x UTC.

| Dia | Início (UTC) | Fim (UTC) |
| --- | --- | --- |
| 05/11 | 15:15:06 | 15:18:36 |
| 06/11 | 14:50:25 | 14:54:06 |
| 07/11 | 13:47:34 | 13:52:55 |
| 08/11 | 14:07:59 | 14:13:31 |
| 09/11 | 17:15:45 | 17:19:49 |
| 10/11 | 15:26:59 | 15:32:14 |
| 11/11 | 14:57:43 | 18:25:32 (2ª tentativa) |
| 12/11 | 15:50:41 | 15:55:01 |
| 13/11 | 15:10:41 | 15:15:00 |
| 14/11 | 13:58:44 | 14:04:30 |
| 15/11 | 14:34:38 | 14:39:39 |
| 16/11 | 16:50:12 | 16:54:50 |

**Achado de 11/11 (3,5 h):** a 1ª tentativa falhou em "Instalar postgresql-client-17 e age" (das 14:57:48
às 15:02:37 UTC). Uma reexecução manual, às 18:20:18 UTC, gerou o backup do dia às 18:25:31 UTC. O
`gh run list` mostra só a última tentativa (`success`): para ver a falha, consulte `attempts/1`. O passo
que falhou instala pacotes pelo apt, antes de qualquer acesso ao banco.

**Achado da cópia local:** o lançador do Mac falhou em 16/11 às 04:06 ("falha ao gerar dump e suplemento de
extensões no mesmo snapshot", no `~/.config/frila/backup/log/backup.log`). As cópias locais seguintes são
as duas que os roteiros do Prod tiraram, às 00:27 e às 00:34 UTC de 17/11.

**RPO medido: até ~27 h.** O maior intervalo entre o fim de dois backups bons seguidos foi de 27,1 h (de
08/11 14:13 a 09/11 17:19 UTC). Os outros ficaram entre 21,4 h e 26,8 h. Isso confirma o ~28 h da
[D03](decisoes/D03-plano-do-supabase.md). Um dia que falhe sem reexecução leva o RPO a ~48 h ou mais.

### Em aberto

- **"2 pessoas com a chave": EM ABERTO**, por decisão do Cauê. Este ensaio não muda isso.
- O download do bucket e a regra de 14 dias no R2 estão **FEITOS** (17/11/2026), como descrito acima.
