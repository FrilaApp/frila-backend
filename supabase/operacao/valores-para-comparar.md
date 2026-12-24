# A tabela "Para comparar" ao publicar a vaga

A tela mostra a tabela da convenção coletiva para dez funções (contrato 0.2.141). Ela mora em `privado.valor_para_comparar`, e só o dono do banco escreve. Trocar um valor ou desligar não pede versão nova do app: quem abrir a tela de novo já vê.

**Nunca compare a tabela com o valor das vagas**, nem em conta somada (Jurídico, 24/12/2026).

## Ligar numa plataforma

Com o ok de um sócio. São dois atos: a chave, uma vez, e a versão mínima de cada plataforma.

```sql
update privado.recurso set ligado = true where chave = 'valor_sugerido';
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('valor_sugerido', '<ios|android|web>', '<versão que tem a tela>');
```

**No iPhone, há uma condição do Jurídico** (24/12/2026):

> "No iPhone, em 'Publicar vaga', no modo 'Por turno', a referência só liga quando o valor for um campo de digitar que começa vazio e aceita qualquer valor em reais, com os mesmos avisos de R$ 50 e de R$ 2.000 das outras plataformas. A barra e os botões de valor pronto saem desse modo em todas as funções, com ou sem referência. Versão do app que ainda tenha a barra ou os botões não mostra a referência."

Então a versão mínima do `ios` é a primeira que já tem o campo de digitar no lugar da barra e dos botões, e não a primeira que tem o texto. Os detalhes estão na parte 5 da [especificação da tela](https://github.com/FrilaApp/frila-docs/blob/main/design/valor-para-comparar-ao-publicar-a-vaga.md#5-onde-aparece). O Android, a web e a escala do iPhone não dependem dessa troca.

## Desligar tudo na hora

```sql
update privado.recurso set ligado = false where chave = 'valor_sugerido';
```

## Trocar a tabela

Só com a convenção ou o aditivo aberto. Título novo, ou tabela de outra convenção, passa antes pelo Jurídico.

```sql
begin;
update privado.valor_para_comparar v
   set valor_no_estabelecimento_centavos = 17800, valor_fora_centavos = 25200, valido_ate = '2027-04-30'
  from public.funcao f where f.id = v.funcao_id and f.nome = 'garçom';
-- confira as dez linhas antes de gravar
select titulo, valor_no_estabelecimento_centavos, valor_fora_centavos, horas_limite, valido_ate from privado.valor_para_comparar order by titulo;
commit;
```

Condição do Jurídico sobre a data (24/12/2026):

> "Se um aditivo mudar a tabela com efeito antes de 01/05/2027, a referência é atualizada ou desligada no dia em que o valor novo começar a valer."

**Em 31/03/2027,** confira se saiu o aditivo com o índice de 2027 e a partir de que dia ele vale. Sem revisão, a referência some sozinha depois de 30/04/2027.

## Voltar a migração

`supabase/operacao/voltar-valores-para-comparar.sql`, como migração nova. Para só tirar da tela, basta desligar a chave.
