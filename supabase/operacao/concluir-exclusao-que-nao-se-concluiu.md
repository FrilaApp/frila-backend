# Concluir a exclusão de conta que não se concluiu

Quando usar: chegou à caixa dos casos o aviso **"Exclusão de conta não concluída"**, com o código da conta e o tipo da peça, e a pessoa não conseguiu excluir a conta em 24 horas.

O que aconteceu: ao excluir a conta, um texto que **pode** estar ligado a uma apuração ou a uma ordem de autoridade tinha de ser copiado para a guarda, e nem a cópia nem a pendência se gravaram. A exclusão inteira voltou atrás: nada foi apagado, e a pessoa ainda entra no app e pode tentar de novo. A exclusão só é barrada quando a peça está ligada a um caso ou a uma ordem, ou quando a consulta dessa ligação falhou e não deu para saber; nesse último caso o aviso diz **"ligação não verificada"**. Nada fica gravado na conta como "ligada": cada tentativa (da pessoa ou da equipe) consulta de novo.

**A ordem importa: primeiro conferir a ligação e guardar, só então concluir.** O passo 4 abaixo faz isso sozinho — `privado.excluir_conta` roda os mesmos gatilhos, que consultam a ligação e copiam para a guarda o que estiver ligado, antes de apagar. Por isso o passo 3 (ensaio) tem de passar antes: se a cópia da guarda não funciona, não conclua.

## Regras

- **Não diga o motivo a ninguém de fora da equipe**, nem à pessoa. Se ela escrever, responda: "A exclusão não se concluiu por uma falha nossa. Pode tentar de novo pelo app; se não der, nós concluímos e confirmamos por e-mail."
- **Não force.** Se o ensaio do passo 3 falhar, o banco ainda não voltou: conserte a causa antes. Nunca desligue o gatilho nem apague a peça à mão.
- No servidor real, só com a ordem de um sócio. O e-mail à pessoa é escrito e enviado por alguém da equipe, nunca por script.

## 1. Achar a causa e consertar

O log da função `excluir-conta` só diz que houve erro interno. O motivo está no log do Postgres, na hora do aviso: procure `guarda_nao_gravada` e o erro que vem antes dele, em `privado.guarda_da_apuracao` e em `privado.guarda_pendente` (sem espaço, sem permissão, tabela travada). O conserto vai por migração, como sempre.

## 2. Ver se ainda falta (só leitura)

```bash
psql -v ON_ERROR_STOP=1 -v uid="<código da conta>" <<'SQL'
begin read only;
select p.pedido_em, p.tentativas, p.pedido_em < now() - interval '24 hours' as passou_de_24_horas, u.estado, a.email
  from privado.pedidos_de_exclusao_pendentes() p
  left join public.usuario u on u.id = p.usuario_id
  left join auth.users a on a.id = p.usuario_id
 where p.usuario_id = :'uid'::uuid;
rollback;
SQL
```

- Nenhuma linha: a pessoa já conseguiu. Pare aqui.
- `passou_de_24_horas = f`: espere. A pessoa ainda pode concluir sozinha.
- Uma linha com `t`: siga. **Anote o `email` agora**, só para a confirmação do passo 6: ele some no passo 4.

## 3. Ensaiar (não muda nada)

```bash
psql -v ON_ERROR_STOP=1 -v uid="<código da conta>" <<'SQL'
begin;
select privado.excluir_conta(:'uid'::uuid);
delete from auth.users where id = :'uid'::uuid;
rollback;
SQL
```

- Passou: siga.
- `guarda_nao_gravada`: a falha continua. Volte ao passo 1.
- `administrador_unico`: a pessoa é a única administradora de uma casa com mais gente. Não é este caso: peça que ela passe a administração antes, como o app já pede.

## 4. Concluir (consulta a ligação, guarda e conclui, numa transação só)

Os dados e o acesso saem numa transação só, como na `excluir-conta`: ou sai tudo, ou nada. Nesta mesma transação, os gatilhos consultam de novo se a peça está ligada a um caso ou a uma ordem e copiam para a guarda o que estiver — primeiro guardar, só então apagar. Com o passo 3 passando, isto corre sem barrar.

```bash
psql -v ON_ERROR_STOP=1 -v uid="<código da conta>" <<'SQL'
begin;
select privado.excluir_conta(:'uid'::uuid);
delete from auth.users where id = :'uid'::uuid;
commit;
SQL
```

Guarde a data de `perfil_removido_em`, que vai na confirmação. Se a pessoa entrava com a Apple, a ligação não se desfaz por aqui (o código vem do app): ela a remove nos ajustes do iPhone.

## 5. Conferir (só leitura)

Passe em `peca` o **tipo da peça do aviso** (`vaga`, `chamada`, `evento`, `convite`, `foto`, `nome` ou `email`).

```bash
psql -v ON_ERROR_STOP=1 -v uid="<código da conta>" -v peca="<tipo da peça do aviso>" <<'SQL'
begin read only;
select u.estado, u.nome = 'Conta encerrada' as nome_trocado, u.email is null as email_apagado,
       exists (select 1 from auth.users a where a.id = u.id) as ainda_entra,
       (select e.estado from public.pedido_de_exclusao e where e.usuario_id = u.id) as pedido
  from public.usuario u where u.id = :'uid'::uuid;
-- A PEÇA do aviso, não só a soma: ela tem de estar na guarda ou na pendência, pelo tipo.
select (select count(*) from privado.guarda_da_apuracao where origem = :'peca') as dessa_peca_na_guarda,
       (select count(*) from privado.guarda_pendente   where origem = :'peca') as dessa_peca_pendente;
rollback;
SQL
```

Esperado na primeira linha: `anonimizada | t | t | f | concluido`. Na segunda, a peça do tipo do aviso aparece na guarda **ou** na pendência (a pendência se resolve na rotina do dia seguinte). Se as duas forem zero para essa peça, não conclua de novo: a cópia ainda não guardou o que o aviso apontou — volte ao passo 1 e avise os sócios.

## 6. Confirmar por e-mail

Escreva à mão, do `suporte@frilabr.com`, para o endereço anotado no passo 2, com o **Modelo D** de [`equipe-frila.md`](equipe-frila.md), bloco "Exclusão". Não cite apuração, ordem nem o motivo da demora. Depois, apague a anotação do endereço. A guarda da conversa segue o [`canal-do-titular.md`](canal-do-titular.md), seção 1.
