# CPF ou CNPJ da conta: corrigir e retirar

Como a Equipe Frila atende quem pede para corrigir ou tirar o documento da própria conta. Vale para o documento **da
conta**. O documento **da casa** segue o procedimento dos dados do estabelecimento.

O Frila não guarda o número informado na conta: guarda um código e uma máscara sem dígitos. Por isso ninguém consulta nem
edita o documento. Corrigir é retirar, e a pessoa informa de novo no app. A conta continua, e a entrada com o e-mail não muda.

**No servidor real, só com o ok de um sócio.** Quem executa tem de estar na Equipe Frila (`privado.conta_equipe`) e não pode
ser a pessoa atendida. A retirada fica registrada numa ocorrência de suporte, sem o número. Nunca escreva o número do
documento no atendimento, em chamado ou em mensagem da equipe.

1. O pedido tem de vir do e-mail da conta ([`canal-do-titular.md`](canal-do-titular.md), seção 2). Ache a conta por ele.
2. Rode `retirar-documento-da-conta.sql` com `motivo=correcao` ou `motivo=pedido_do_titular`.
3. **Se a resposta trouxer `aviso`,** a casa da pessoa usa o mesmo documento, e ela continua podendo entrar com ele. Diga
   isso a ela. Se ela também quiser tirar o da casa, é outro pedido.
4. Responda que o documento saiu da conta, que a entrada com o e-mail continua igual e, se for correção, que é só informar
   o número certo no app.

Quando outra pessoa diz que o documento é dela (`motivo=contestado`, com `conta-do-documento.sql`), siga o procedimento do
`frila-docs`, `operacao/documento-contestado.md`.
