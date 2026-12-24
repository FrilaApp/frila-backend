# Pacote de 24/12/2026 para o real: consertos de exclusão de conta e de exportação

**Não aplicado. Só com o ok do Cauê para este pacote.** Só funções Edge: sem migração, sem configuração e sem segredo.
Nada é apagado e não há dado para desfazer: a volta é publicar de novo a função de antes.

| Função | O que muda para quem usa |
|---|---|
| `excluir-conta` | A exclusão acontece inteira em até 10 s ou não acontece (#775); se terminar depois do teto da resposta, a Apple ainda é avisada (#780); com o serviço de contas fora do ar, a resposta é "tente de novo" (502), e não "sessão inválida" (401), que deslogava a pessoa (#693). |
| `exportar-meus-dados` | O arquivo passa a trazer os aparelhos lembrados e os pedidos de confirmação de aparelho, sem código nem versão embaralhada (#776); mesma troca de 401 por 502 (#696); a exportação confere se a sessão ainda vale antes de entregar. |
| `exportar-turnos` | Mesma troca de 401 por 502 (#694); recusa data sem fuso, dia que não existe e hora 24 (#691). |
| `definir-senha` | Com o serviço de contas sem responder, devolve "indisponível" (503) dentro do prazo; senha ausente ou que não é texto devolve 422. |
| `revogar-dispositivos` | Com o serviço de contas sem responder, devolve "indisponível" (503) dentro do prazo. |

## De onde vem
Ramo `prod/pacote-20261224`: a `main` (`944e395f`, espelho do real) com as cinco pastas byte a byte da `develop`
(`fcd171c9`). `_compartilhado/auth.ts`, `cors.ts` e `dispositivo_auth.ts` são iguais na `main` e na `develop`.

## O que fica de fora, de propósito
Entrada com CPF ou CNPJ (`autenticar-senha`, `reenviar-dispositivo-otp`), foto (`enviar-midia`), avisos de Apple e
Google (`enviar-email`) e todas as migrações pendentes (#773, #779).

## Consequência no texto da Política
A Política 1.7.9, seção 8, diz que os registros da entrada na conta "ainda não vêm nesse arquivo". Depois deste
pacote eles vêm. O texto fica do lado seguro (promete menos do que entrega), mas precisa ser acertado na versão seguinte.

## O que o ensaio supõe
As cinco funções no real são as da `main`. O banco do real foi lido em 24/12 às 09:16 (só leitura): histórico
`20261220180000`, 265 versões, e as funções e colunas que o pacote usa existem. O código das funções no real **não**
foi lido (falta token): o passo 2 confere antes de publicar e para se for diferente.

## Passos
Na raiz deste ramo, com `SUPABASE_ACCESS_TOKEN` do real e `FRILA_DB_URL` só na memória da sessão.

1. Cópia de segurança de hoje: `gh run list --workflow backup-prod.yml --limit 1` (em 24/12 às 04:06: sucesso).
2. Guardar o que está no ar e conferir que é a `main`. Para cada função, baixar com
   `supabase functions download <função> --project-ref hbjkkcenbudiezmamiak --workdir <pasta de volta> --use-api` e
   comparar com `git show origin/main:supabase/functions/<arquivo>`. Anotar a versão e o `verify_jwt` de cada uma
   (`GET /v1/projects/<ref>/functions/<função>`). **Diferente da `main`: pare.** A pasta baixada é a volta.
3. `source scripts/pg-sem-senha.sh && psql_url "$FRILA_DB_URL" -X -f supabase/operacao/pacote-20261224/conferir.sql`.
   Esperado: `historico|20261220180000|265`, cinco funções `true`, as duas tabelas com as colunas,
   `turnos_confirmados_a_frente` e `movimento_15min` perto de zero.
4. Publicar, uma por vez, nesta ordem: `exportar-turnos`, `definir-senha`, `revogar-dispositivos`,
   `exportar-meus-dados`, `excluir-conta`:
   `supabase functions deploy <função> --project-ref hbjkkcenbudiezmamiak`. Depois de cada uma, conferir a versão nova
   e `verify_jwt` igual ao de antes.
5. Prova no real, com conta criada para isso (sem vaga, sem mexer em conta de ninguém): entrar pela web, baixar os
   dados (o arquivo traz `aparelhos_lembrados` e `pedidos_de_confirmacao`, sem código), trocar a senha, sair de todos
   os dispositivos, entrar de novo e excluir a conta (some em menos de 10 s e não entra mais). Repetir o passo 3:
   `falhas_de_exclusao_24h` igual ao de antes.
6. PR espelho deste ramo para a `main`.

## Volta
Para cada função, publicar de novo a pasta guardada no passo 2 (precisa de `supabase/functions/` e de um
`supabase/config.toml` com o `verify_jwt` anotado). Menos de 1 minuto por função. Não há migração nem dado a desfazer.

## Hora
O real estava sem turno confirmado e sem vaga publicada à frente, e com 3 sessões nas últimas 24 horas (leitura de
24/12, 09:16). Qualquer hora serve; confira o passo 3 na hora.
