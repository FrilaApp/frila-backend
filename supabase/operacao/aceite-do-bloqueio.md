# Aceite da regra do bloqueio: ligar, voltar e retirar a falta

## Uma chave, duas coisas
`aceite_do_bloqueio` liga juntas a regra (o turno já confirmado segue depois do bloqueio, com código de chegada e vaga
abertos) e a frase com o aceite na tela. Desligada, o bloqueio age como antes da `20261224150000`.

## Ordem
1. Publicar a web com a frase. Com o recurso desligado, nada muda na tela.
2. Aplicar as migrações (`20261224150000` e `20261225386000`, juntas). Com a chave desligada, nada muda para ninguém.
3. `contar-bloqueios-com-turno.sql` (só lê). Havendo bloqueio com turno confirmado pela frente, resolver um a um.
4. `ligar-aceite-do-bloqueio.sql`: a regra e a frase passam a valer no mesmo instante no servidor.
5. Publicar o texto novo dos Termos e da página de Suporte.

App que leu a configuração antes do passo 4 só mostra a frase quando ler de novo: bloqueio feito assim fica sem registro de
aceite e é tratado como o de app antigo (abaixo).

## Voltar
- Regra e frase: `update privado.recurso set ligado = false where chave = 'aceite_do_bloqueio';` O código de chegada volta a
  não abrir para partes bloqueadas, inclusive em turno já confirmado.
- Também a chamada e a exportação: `voltar-aceite-do-bloqueio.sql`. Os aceites guardados ficam.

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
