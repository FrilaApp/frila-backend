# Pacote de 24/12/2026 para o real: consertos de exclusão de conta e de exportação

**Não aplicado. Só com o ok do Cauê para este pacote.** Só funções Edge: sem migração, sem configuração e sem segredo.
Nada é apagado e não há dado para desfazer: a volta é publicar de novo a função de antes.

| Função | O que muda para quem usa |
|---|---|
| `excluir-conta` | A exclusão acontece inteira em até 10 s ou não acontece (#775); se terminar depois do teto da resposta, a Apple ainda é avisada (#780); com o serviço de contas fora do ar, a resposta é "tente de novo" (502), e não "sessão inválida" (401), que deslogava a pessoa (#693). |
| `exportar-meus-dados` | O arquivo passa a trazer os aparelhos lembrados e os pedidos de confirmação de aparelho, sem código nem versão embaralhada (#776); mesma troca de 401 por 502 (#696); a exportação confere se a sessão ainda vale antes de entregar. |
| `exportar-turnos` | Mesma troca de 401 por 502 (#694); recusa data sem fuso, dia que não existe e hora 24 (#691). |
| `definir-senha` | Com o serviço de contas sem responder na leitura da sessão, devolve "indisponível" (503) dentro do prazo; senha ausente ou que não é texto devolve 422. Se o prazo vencer na troca da senha em si, a resposta continua 500, como hoje (ver "Sobras"). |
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
   (`GET /v1/projects/<ref>/functions/<função>`). **Diferente da `main`: pare.** A pasta baixada é a volta: confira
   que ela tem, além da pasta de cada função, o `supabase/functions/_compartilhado/` que veio junto.
3. `source scripts/pg-sem-senha.sh && psql_url "$FRILA_DB_URL" -X -f supabase/operacao/pacote-20261224/conferir.sql`.
   Esperado: `historico|20261220180000|265`, cinco funções `true`, `apaga_login|t|t`, `papel_da_exclusao|postgres|…`,
   nenhuma linha `barra_a_exclusao` nem `gatilho_no_delete`, `exige_aparelho_verificado|f`, as duas tabelas com as
   colunas, `turnos_confirmados_a_frente` e `movimento_15min` perto de zero. **Se `apaga_login` não for `t|t` ou o
   papel não for `postgres`, a `excluir-conta` sai deste pacote:** sem a permissão, toda exclusão falharia. **Se
   `exige_aparelho_verificado` for `t`, pare e avise:** a exportação passaria a recusar sessão sem aparelho
   verificado com 401, e o iPhone 1.3.0 desloga nesse 401.
4. Publicar, uma por vez, nesta ordem: `exportar-turnos`, `definir-senha`, `revogar-dispositivos`,
   `exportar-meus-dados`, `excluir-conta`:
   `supabase functions deploy <função> --project-ref hbjkkcenbudiezmamiak`. Depois de cada uma, conferir a versão nova
   e `verify_jwt` igual ao de antes.
5. Prova no real, com conta criada para isso (sem vaga, sem mexer em conta de ninguém): entrar pela web, baixar os
   dados (o arquivo traz `aparelhos_lembrados` e `pedidos_de_confirmacao`, sem código), baixar o relatório dos turnos
   (`exportar-turnos`: com período válido responde 200 ou 204; com data sem fuso, por exemplo `2026-12-01`, responde
   422 `campo_invalido`), trocar a senha, sair de todos os dispositivos, entrar de novo e excluir a conta (some em
   menos de 10 s e não entra mais). Repetir o passo 3: `falhas_de_exclusao_24h` igual ao de antes.
6. PR espelho deste ramo para a `main`.

## Volta
Para cada função, publicar de novo a pasta guardada no passo 2 (precisa de `supabase/functions/`, com o
`_compartilhado/`, e de um `supabase/config.toml` com o `verify_jwt` anotado), na ordem inversa da publicação:

```bash
for f in excluir-conta exportar-meus-dados revogar-dispositivos definir-senha exportar-turnos; do
  supabase functions deploy "$f" --project-ref hbjkkcenbudiezmamiak --workdir "<pasta de volta>"
done
```

Para voltar uma só, o mesmo comando com o nome dela. Menos de 1 minuto por função. Não há migração nem dado a
desfazer.

## Como repetir o ensaio
Banco local com esta árvore mais a migração `20261220180000` (está no real e ainda não na `main`; espelho no #774),
e então, com as variáveis do `supabase status -o env`:

```bash
deno test --allow-all --lock=deno.lock --frozen scripts/exclusao-no-prazo_test.ts
deno test --allow-all --lock=deno.lock --frozen scripts/exportar-registros-da-entrada_test.ts
```

Resultado de 24/12: exclusão 5 de 5 e exportação 4 passos de 4; `deno test` das funções: 732 passaram, 0 falharam.

## O que muda sem aparecer na tela
- A exclusão apaga o login por SQL, dentro da mesma transação. A trilha do serviço de contas deixa de receber o
  evento `user_deleted`; o registro da exclusão fica em `public.pedido_de_exclusao`.
- A exportação confere a sessão antes de entregar. Com a exigência de aparelho verificado desligada (como está no
  real), nada muda para quem usa.

## Sobras
- `definir-senha`: prazo vencido durante a troca da senha responde 500, e a senha pode ter sido trocada sem os
  aparelhos lembrados serem revogados. Já é assim hoje; não piora com o pacote.

## Hora
O real estava sem turno confirmado e sem vaga publicada à frente, e com 3 sessões nas últimas 24 horas (leitura de
24/12, 09:16). Qualquer hora serve; confira o passo 3 na hora.
