# Apagamento de estabelecimento (anonimização da casa PF)

Como o Frila trata os dados de um estabelecimento (casa) quando a conta que o
administrava é excluída. É a contraparte, para a casa, da regra "exclusão de conta é
anonimização" (RF25, art. 18 da LGPD).

> Este documento descreve o comportamento do código deste repositório. O que o Frila promete ao titular está na Política de Privacidade (seção 6).

Fonte no banco: `supabase/migrations/20261223050000_exclusao_dados_casa_pf.sql`
(anonimização da casa, #769) e `supabase/migrations/20261223060000_marcar_casas_pf_orfas_anteriores.sql`
(backfill das casas que já estavam órfãs, #771).

## O que acontece, em uma frase

Quando o **último membro** de uma casa com **CPF** sai por exclusão de conta, a casa
fica marcada "sem membros". Já na exclusão o servidor tira dados de localização das
**vagas** dela; passados **15 dias**, uma rotina diária **anonimiza** os dados que
identificam a casa, tira mais campos das vagas e enfileira a foto/logo para expurgo.

## Quando dispara

1. **Último membro sai.** `privado.excluir_conta` (na mesma 20261223050000), ao excluir
   a conta do único membro de uma casa, grava `public.estabelecimento.sem_membros_em = privado.agora()`
   e expira os convites de membro pendentes daquela casa. A partir daí,
   `public.aceitar_convite_membro` recusa qualquer aceite em casa com `sem_membros_em`
   preenchido (`422 convite_invalido`, sem mudança de contrato).

2. **Casas que já estavam órfãs antes do fluxo existir.** A 20261223060000
   (`privado.marcar_casas_pf_orfas_anteriores`) grava `sem_membros_em = privado.agora()`
   nas casas CPF que já estavam sem nenhum membro, iniciando a mesma carência de 15 dias.
   Ela **não** anonimiza nada por si; só marca e expira convites pendentes, como a
   exclusão de conta faz.

## Escopo: quem entra e quem nunca entra

Entra (todas as condições):

- documento é **CPF** — casa o padrão de 11 dígitos (`^[0-9]{11}$`);
- `sem_membros_em` preenchido há **15 dias ou mais** e a casa **sem nenhum membro**;
- `anonimizado_em` nulo (idempotente: casa já anonimizada é ignorada).

Nunca entra:

- casa com **CNPJ** (numérico ou alfanumérico, inclusive MEI) — intocada;
- casa **com membros** — intocada;
- casa marcada há menos de 15 dias — espera a carência.

> O "CNPJ nunca é tocado" vale para os **dados da casa**. As **vagas** da casa seguem
> as regras de localização de vaga (abaixo), que independem de a casa ser PF ou PJ.

## A carência e a rotina diária

A anonimização da casa é feita por `privado.limpar_casas_pf_sem_membros(p_dias integer default 15)`,
chamada no fim de `privado.limpar_contas_anonimizadas(15)`, que por sua vez roda dentro de
`privado.executar_retencao_diaria()`.

Essa rotina consolidada é agendada pelo `pg_cron` como o job **`retencao_e_limpeza_diaria`**,
diariamente às **06:30 UTC (03:30 em Brasília)**, fora do pico de RNF12
(`supabase/migrations/20260927010000_retencao_e_limpeza.sql`).

## O que é anonimizado na casa

Em `public.estabelecimento`, para cada casa elegível:

| Campo | Vira | Por quê |
|---|---|---|
| `nome` | `'Conta encerrada'` | tira o identificador, mantém a linha legível |
| `documento` | `NULL` | **libera o CPF** para novo cadastro sem colidir no `UNIQUE` |
| `endereco` | `'[removido por exclusão de conta]'` | marcador neutro |
| `ponto` | `NULL` | tira a coordenada do mapa |
| `anonimizado_em` | `privado.agora()` | carimbo de quando foi feito |

Além disso, na mesma passada:

- **convites de membro restantes** (expirados ou usados) da casa são apagados;
- a **foto/logo** da casa (`privado.midia`) vai para o estado `'removida'` e entra na fila
  `pgmq` **`expurgo_midia`** (bucket `midia-perfil`, original e miniatura `_thumb.jpg`); quem
  apaga o byte no Storage é o consumidor da fila. Há uma segunda passada de convergência:
  mídia de casa já anonimizada cujo arquivo ficou no bucket sem pedido na fila é
  reenfileirada.

A coluna `documento` e `ponto` passaram a aceitar `NULL`, e um `CHECK`
(`estabelecimento_anonimizacao_coerente`) garante a coerência: com `anonimizado_em` nulo,
`documento` e `ponto` têm de ser não nulos; com a casa anonimizada, os dois têm de ser nulos.

## O que acontece com as vagas da casa

As vagas **não** ficam intactas:

- **Na exclusão da conta**, a função de exclusão **cancela as vagas publicadas e preenchidas**
  da casa e tira delas **endereço, responsável no local, traje e observações**. A exceção fica
  **como está**: vaga com **turno em andamento**, ou com **presença verificada em turno não
  cancelado antes de começar** — o endereço do turno que aconteceu permanece **na própria vaga**,
  pela regra do #833 (teste 975).
- **Aos 15 dias**, a rotina diária tira das vagas da casa sem ninguém **responsável no local,
  traje, observações, endereço e ponto**, inclusive das vagas que outra pessoa publicou
  (`20261224211000`, teste 961).

## O que permanece na casa

`id`, a linha da casa, os **turnos**, as **avaliações** e a **reputação** continuam —
pertencem também à contraparte (seção 6 da Política de Privacidade).

## A guarda da apuração (caso aberto ou ordem de autoridade)

A anonimização e a liberação do CPF acontecem no prazo, mas **não apagam o que está ligado
a um caso em apuração**. Quando há **denúncia ou contestação em apuração**, ou **ordem de
autoridade** sobre o conteúdo, uma **cópia** do dado fica **guardada à parte, com acesso
restrito** (guarda da apuração, #828). A casa é anonimizada e o CPF é liberado como descrito
acima; é a cópia guardada que preserva o necessário para o caso. Essa cópia **não sai no
instante em que o caso termina**: sai na **rotina diária**, quando **nada mais a prende**, e
**nunca antes de uma data mínima gravada com ela**.

## Como conferir

Casas marcadas sem membros, na carência (não anonimizadas):

```sql
select id, sem_membros_em, (sem_membros_em + interval '15 days') as anonimiza_a_partir_de
  from public.estabelecimento
 where documento ~ '^[0-9]{11}$'
   and sem_membros_em is not null
   and anonimizado_em is null
 order by sem_membros_em;
```

Casas já anonimizadas:

```sql
select id, nome, documento, anonimizado_em
  from public.estabelecimento
 where anonimizado_em is not null
 order by anonimizado_em desc;
```

Pedidos de expurgo de mídia pendentes na fila:

```sql
select msg_id, message ->> 'verificacao_id' as midia_id, message ->> 'bucket' as bucket
  from pgmq.q_expurgo_midia;
```

Prova no pgTAP: `supabase/tests/942_exclusao_dados_casa_pf.sql` (anonimização da casa e o que
fica de fora), `supabase/tests/943_marcar_casas_pf_orfas_anteriores.sql` (backfill das órfãs)
e `supabase/tests/961_vagas_da_casa_sem_ninguem.sql` (o que sai das vagas).

## Funções e migrações de referência

- `privado.excluir_conta(uuid)` — marca `sem_membros_em`, expira convites e tira a
  localização das vagas ao sair o último membro.
- `privado.marcar_casas_pf_orfas_anteriores()` — backfill das casas CPF já órfãs (#771).
- `privado.limpar_casas_pf_sem_membros(integer)` — anonimiza a casa aos 15 dias; idempotente.
- `privado.limpar_contas_anonimizadas(integer)` — chama a limpeza das casas no fim.
- `privado.executar_retencao_diaria()` — rotina diária consolidada, no job `retencao_e_limpeza_diaria`.
- `public.aceitar_convite_membro(text)` — recusa aceite em casa sem membros.

Migrações: `20261223050000_exclusao_dados_casa_pf.sql`,
`20261223060000_marcar_casas_pf_orfas_anteriores.sql`,
`20261224211000` (localização das vagas da casa sem ninguém),
`20260927010000_retencao_e_limpeza.sql` (rotina e agendamento).
