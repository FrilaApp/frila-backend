# A lista da área da equipe: quem entra e quem sai

A área da equipe (web) só responde a quem está numa lista própria, separada da `conta_equipe`. A lista nasce vazia e só muda
por estes comandos. Para quem está fora, a área responde como uma rota que não existe.

A função `equipe` não tem CORS de propósito: a web a chama pelo servidor dela, e nenhum navegador fala direto com ela.

| Comando | O que faz |
|---|---|
| `./scripts/moderar.sh <banco> equipe-listar` | só leitura: quem está na lista (id, primeiro nome, desde quando, quem pôs) e quantos |
| `./scripts/moderar.sh <banco> equipe-conferir` | só leitura: pede o e-mail na hora (não fica gravado) e diz o id, o estado, se é de demonstração e se já está na lista |
| `./scripts/moderar.sh <banco> equipe-por <conta> <operador> <motivo>` | entra |
| `./scripts/moderar.sh <banco> equipe-tirar <conta> <operador> <motivo>` | sai |

- `<operador>` é a conta de quem executa, mesmo fora da lista. A primeira entrada fica marcada como primeira.
- Conta suspensa, excluída ou de demonstração não entra, e quem deixa de estar ativa perde o acesso na chamada seguinte.
- **Tirar** marca a saída sem apagar a linha, devolve na hora o caso que estava com a pessoa e encerra a entrada dela. A saída
  mostra quantos casos voltaram e avisa quando sobram menos de duas pessoas com caso aberto.
- **Desfazer:** não se apaga a saída. Ponha de novo, com o motivo.
- **Guarda:** a linha de quem saiu, com o nome, o motivo e quem pôs e tirou, é apagada pela rotina diária 5 anos depois da saída.
  O registro de abertura também fica 5 anos.
- **Quem entra:** além de estar na lista, a pessoa precisa de sessão aberta, aparelho confirmado e nenhuma senha pendente pela
  regra de login (quem entra com Apple ou Google não precisa ter senha). Sair da conta, trocar a senha noutro aparelho ou perder a
  confirmação corta o acesso na chamada seguinte.
- **Ao ligar cada pessoa:** depois do `equipe-por`, peça que abra a área. Se ela responder como página que não existe, a pessoa
  sai da conta e entra de novo (com senha, Apple ou Google): a confirmação do aparelho lembrado vence em 30 dias.
- Antes de tirar, rode `equipe-listar`: o prazo de um caso pode ser de 2 horas, e alguém precisa estar de sobreaviso. Com conta
  invadida ou perda de confiança, tire primeiro e avise depois; o registro de abertura mostra o que a conta abriu.
