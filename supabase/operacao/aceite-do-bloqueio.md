# Aceite da regra do bloqueio: ligar, voltar e retirar a falta

## Ordem
1. Publicar a web com a frase. Com o recurso desligado, nada muda na tela.
2. `contar-bloqueios-com-turno.sql` (só lê). Havendo bloqueio com turno confirmado pela frente, resolver um a um.
3. Aplicar as migrações: a da regra (`20261224150000`, o bloqueio não cancela turno confirmado) e a `20261225386000`.
4. Em seguida, na mesma janela: `ligar-aceite-do-bloqueio.sql`. Ele recusa se a regra do passo 3 não estiver aplicada.
5. Publicar o texto novo dos Termos e da página de Suporte.

**Entre o 3 e o 4** a regra já vale e a tela ainda não mostra a frase. Bloqueio feito nesse intervalo fica sem registro de
aceite e é tratado como o de app antigo (abaixo). O contrário (frase sem a regra) não acontece: o passo 4 confere.
App que já leu a configuração antes do passo 4 passa a mostrar a frase quando ler de novo.

## Voltar
- Só a frase: `update privado.recurso set ligado = false where chave = 'aceite_do_bloqueio';`
- Tudo desta migração: `voltar-aceite-do-bloqueio.sql`. Os aceites guardados ficam.

## Retirar a falta de quem bloqueou sem ter aceitado
Quem bloqueou antes de aceitar a regra (app antigo, ou bloqueio anterior) e cancelar o turno já confirmado com quem bloqueou
pode pedir ao suporte. A equipe confere e retira a falta com o comando que já existe, `anular-falta.sql`.

Conferência (a conta aceitou antes de bloquear?):

```sql
select b.criado_em as bloqueou_em, a.aceito_em
  from public.bloqueio b
  left join privado.aceite_regra_bloqueio a on a.usuario_id = b.autor_id
 where b.autor_id = :'conta'::uuid;
```

Sem `aceito_em`, ou `aceito_em` depois de `bloqueou_em`, o pedido procede.
