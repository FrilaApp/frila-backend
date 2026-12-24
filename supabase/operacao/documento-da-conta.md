# CPF ou CNPJ da conta: corrigir, retirar e contestação

Como a Equipe Frila atende quem pede para corrigir ou tirar o documento da própria conta, e quem diz que o documento dele
está em outra conta. Vale para o documento **da conta**. O documento **da casa** segue o procedimento dos dados do
estabelecimento.

O Frila não guarda o número: guarda um código e uma máscara sem dígitos. Por isso ninguém consulta nem edita o documento.
Corrigir é retirar, e a pessoa informa de novo no app. Em todos os casos a conta continua, e a entrada com o e-mail não muda.

**No servidor real, só com o ok de um sócio.** Guarde o registro que o comando devolve no atendimento, pelo prazo de
[`canal-do-titular.md`](canal-do-titular.md). Nunca escreva o número do documento no atendimento, em chamado ou em mensagem
da equipe.

## A pessoa quer corrigir ou retirar o próprio documento
1. O pedido tem de vir do e-mail da conta (`canal-do-titular.md`, seção 2). Ache a conta por ele.
2. Rode `retirar-documento-da-conta.sql` com `motivo=correcao` ou `motivo=pedido_do_titular`.
3. Responda que o documento saiu, que a entrada com o e-mail continua igual e, se for correção, que é só informar o número
   certo no app.

## A pessoa diz que o documento dela está em outra conta
O Frila só confere os dígitos: não sabe de quem é um documento. **Não peça foto de documento.**
1. O pedido tem de vir do e-mail da conta de quem reclama. Sem conta, oriente a criar uma, sem documento.
2. Peça que a pessoa tente informar o documento no app. Só siga se o app recusar.
3. Rode `conta-do-documento.sql` com o tipo da conta de quem reclama. Sem resultado, não há conta com esse documento.
4. Rode `retirar-documento-da-conta.sql` na conta encontrada, com `motivo=contestado`.
5. Avise quem reclamou que já pode informar o documento. **Não diga de quem era a outra conta** nem nada sobre ela.
6. Escreva para o e-mail da conta de onde o documento saiu: ele foi retirado porque outra pessoa o contestou; a conta
   continua ativa e a entrada é com o e-mail; se o documento for seu, responda a esta mensagem. Não diga quem contestou.
7. Se as duas pessoas insistirem, o documento fica fora das duas contas, e a decisão é de um sócio.

Nenhuma conta é suspensa só por causa de um documento contestado.
