# Runbook · O WAL do frila-prod e o slot do registro de acessos

Conferência diária e resposta a incidente do slot lógico `frila_registro_acesso` (registro de acessos, Marco Civil art. 15; migração `20261108110000`) e da pasta do WAL do Prod. Vale enquanto a coleta estiver ligada.

> **Datas dos números:** os números das seções 1 e 2 são de 08/11/2026 (o disco de 2 GB foi reconfirmado em 13/11, `docs/decisoes/D03-plano-do-supabase.md`). Não foram remedidos em 22/11/2026: remeça antes de usá-los como limite novo.

## 1. Por que isto importa: o disco é pequeno e o WAL anda sozinho

Medido no frila-prod em 08/11/2026, só leitura (Management API `config/disk` e `config/disk/util`, `pg_settings`, `pg_ls_waldir()` e duas amostras de `pg_current_wal_lsn()` com 10 min de intervalo):

| Medida | Valor |
|---|---|
| Plano e disco | plano free; gp3 de **2 GB**, com 336 MB usados e 1,74 GB livres |
| Bancos | 55 MB no total; a pasta do WAL tinha 8 arquivos e 96 MB |
| `archive_timeout` | **2 min**: fecha um segmento de 16 MB a cada 2 min, mesmo sem escrita |
| Ritmo do WAL | **~474 MB/h** (80 MB em 10,1 min); é o que um slot parado retém |
| `max_slot_wal_keep_size` | **1 GB** (override desde 08/11, 19:31; a plataforma não aceita menos) |
| `min_wal_size` / `max_wal_size` | 1 GB / 4 GB. O `max_wal_size` é maior que o disco: um risco da plataforma, anterior ao slot |

Um slot lógico segura todo o WAL desde o `restart_lsn` dele. Parado, ele retém ~480 MB/h.

**Três defesas, em ordem:**
1. **Autoproteção:** `privado.proteger_slot_registro_acesso` derruba o slot com atraso acima de `teto_wal_mb` (128 MB, ~16 min de WAL) e registra o buraco (`registro_acesso_buraco` em `privado.falha_execucao`, motivo `slot_acima_do_teto`).
   - Ela roda no começo do job `consumir_registro_acesso`, a cada minuto, **e** no começo da `verificar_saude`, a cada 5 min (`20261108110000:302` e `:542`).
   - Com só o consumidor parado, a `verificar_saude` ainda derruba o slot em 128 MB.
2. **Alertas:** a `verificar_saude`, a cada 5 min, emite `registro_acesso_wal_atrasado` (atraso acima da metade do teto) e `registro_acesso_parado` (sem consumo há mais de 15 min).
3. **O servidor:** acima de 1 GB retido, o Postgres invalida o slot (`wal_status = lost`). Leva ~2 h a partir do slot parado. É a defesa de quando o `pg_cron` inteiro para: os dois jobs juntos.

As defesas 1 e 2 rodam no `pg_cron`. **Se o `pg_cron` parar, só a 3 protege o disco, e nada avisa ninguém** (a sonda da `saude` mede os jobs, mas não o slot nem o disco; o vigia externo é o da seção 6).

## 2. A pasta do WAL não encolhe depois de uma invalidação

Medido em 08/11/2026 pelo revisor da A3 v4, num banco descartável:
- depois de reter ~1,1 GB e de o servidor marcar o slot `lost`, a pasta do WAL ficou em **1024 MB (64 arquivos)**, mesmo depois de 2 checkpoints sem slot;
- o Postgres **recicla** os segmentos até o `min_wal_size` em vez de apagá-los.

No Prod, com `min_wal_size = 1GB`:
- depois de um evento desses, o disco livre fica em **~0,7 GB de forma permanente** e não volta a 1,74 GB;
- um segundo evento reaproveita os mesmos arquivos e não soma.

**Inferência:** a pasta perto de 1 GB, com o slot saudável, é o rastro de um evento antigo, não um incidente novo. Confira a data do último `registro_acesso_buraco` em `privado.falha_execucao` (consulta 4 da seção 3).

## 3. Conferência diária e depois de qualquer incidente do `pg_cron`

Uma vez por dia, junto da `docs/ChecagemDiariaProd.md`. Também logo depois de qualquer incidente do agendador (`docs/RUNBOOK-INCIDENTES.md`, seção 3) e antes e depois de manutenção da plataforma. Só leitura:

```sql
begin read only;
-- 1. O slot e o WAL que ele retém, SÓ pelo catálogo: nenhuma leitura de privado.registro_acesso* (regra do Cauê
--    de 08/11/2026). Os metadados do slot, nunca o peek. O atraso é medido pelo restart_lsn, que é o que retém o WAL.
select s.slot_name, s.plugin, s.temporary, s.active, s.wal_status,
       round(pg_wal_lsn_diff(pg_current_wal_lsn(), s.restart_lsn) / 1048576.0) as atraso_mb,
       round(s.safe_wal_size / 1048576.0) as folga_ate_invalidar_mb
  from pg_replication_slots s
 where s.slot_name = 'frila_registro_acesso';
-- 2. A pasta do WAL e os tetos.
select count(*) as arquivos_wal, round(sum(size) / 1048576.0) as pasta_wal_mb from pg_ls_waldir();
select name, setting, unit from pg_settings
 where name in ('max_slot_wal_keep_size', 'min_wal_size', 'max_wal_size', 'archive_timeout') order by name;
-- 3. O agendador: a última rodada boa dos jobs que protegem e vigiam o slot.
select j.jobname, j.active, max(d.end_time) filter (where d.status = 'succeeded') as ultima_rodada_ok
  from cron.job j
  left join cron.job_run_details d on d.jobid = j.jobid and d.start_time > now() - interval '1 day'
 where j.jobname in ('consumir_registro_acesso', 'verificar_saude')
 group by 1, 2 order by 1;
-- 4. Falhas e buracos do registro (sem dado pessoal). O buraco traz o motivo e o intervalo perdido.
select codigo, count(*), max(criada_em) from privado.falha_execucao
 where codigo like 'registro_acesso_%' and criada_em > now() - interval '1 day' group by 1 order by 1;
select criada_em, detalhes ->> 'motivo' as motivo, detalhes ->> 'desde' as desde, detalhes ->> 'ate' as ate,
       detalhes ->> 'recriado' as recriado
  from privado.falha_execucao where codigo = 'registro_acesso_buraco' and criada_em > now() - interval '7 days'
 order by criada_em desc;
select codigo, ultimo_em, suprimidos from privado.alerta_emitido where codigo like 'registro_acesso_%' order by 2 desc;
rollback;
```

**Sem ler a tabela da chave:**
- **O teto da autoproteção** (`teto_wal_mb`) é 128 MB, o padrão da `20261108110000:76`. O `service_role` pode ajustá-lo entre 16 e 192 MB sem migração. Esse ajuste só existe na tabela: quem o fizer registra no log de plantão, e a conferência usa 128.
- **Coleta ligada** se lê pela presença do slot. Com a coleta desligada, o consumidor derruba o slot na rodada seguinte.
- **O consumo** se lê pela última rodada boa do `consumir_registro_acesso` (consulta 3). Uma rodada que não consegue consumir vira `registro_acesso_consumo_falhou` ou `registro_acesso_buraco` (consulta 4).

E o disco, fora do banco, pela Management API: `GET /v1/projects/hbjkkcenbudiezmamiak/config/disk/util` devolve `fs_size_bytes`, `fs_used_bytes` e `fs_avail_bytes`.
- Em 08/11 funcionou com o token de 24 h da janela (permissões FGA de Edge Functions, segredos, chaves e `database_config`). A permissão exata dessa rota não foi isolada.
- **Não conferido:** onde o painel mostra o mesmo número.

| Veredito | Critério |
|---|---|
| 🟢 VERDE | slot `frila_registro_acesso` presente (coleta ligada), `active` ou entre rodadas, com `wal_status = reserved`; atraso abaixo de 64 MB (metade do teto de 128 MB); os 2 jobs `active`, com rodada boa nos últimos 10 min; nenhum buraco novo; disco com mais de 0,6 GB livres |
| 🟡 AMARELO | atraso entre 64 e 128 MB; ou pasta do WAL perto de 1 GB com o slot saudável (rastro de evento antigo, seção 2); ou disco entre 0,3 e 0,6 GB livres |
| 🔴 VERMELHO | `wal_status` `unreserved` ou `lost`; slot ausente com a coleta ligada (fora o intervalo de uma rodada entre a derrubada e a recriação, que deixa um `registro_acesso_buraco` na consulta 4); um dos 2 jobs inativo ou sem rodada boa há mais de 15 min; disco abaixo de 0,3 GB livres |

**Sobre o `wal_status` neste Prod:** como o `max_wal_size` (4 GB) é maior que o teto do slot (1 GB), o `extended` não deve aparecer. O caminho é `reserved` → `unreserved` (passou de 1 GB; o próximo checkpoint apaga) → `lost` (inferência pela documentação do PostgreSQL 17, não medida no Prod).

## 4. O que fazer

- **Atraso subindo com o job rodando** (🟡): a autoproteção derruba em 128 MB e registra o buraco. Conferir em `cron.job_run_details` se o `consumir_registro_acesso` está `succeeded`, e ler a `return_message` das falhas.
- **`pg_cron` parado ou job inativo** (🔴): seguir a seção 3 do `docs/RUNBOOK-INCIDENTES.md`.
  - Com só o `consumir_registro_acesso` parado, a `verificar_saude` ainda derruba o slot em 128 MB, e o buraco fica registrado.
  - Com o `pg_cron` inteiro parado, o slot cresce ~480 MB/h e chega a 1 GB em ~2 h.
  - **Se o agendador não volta logo, desligar a coleta.** É o que libera o disco: a chave vira, o slot cai, e nada mais retém WAL.
    - Comando: `select privado.definir_coleta_registro_acesso(false);`, pelo `service_role`.
    - Rodar entre os segundos :15 e :45 do minuto. A função não protege o `drop`: com o slot em uso, a transação inteira volta e a coleta segue ligada ("is active"). Nesse caso, repetir depois de 15 s.
  - Religar só com a causa resolvida e o teto conferido.
    - A função `privado.definir_coleta_registro_acesso(true)` **não** confere o teto do servidor. Antes de religar, ler o `max_slot_wal_keep_size` e confirmar `1GB`.
    - Na janela de 08/11, quem conferiu foi a trava do `ligar-coleta.sql` do executor da janela, fora do repositório, que aceita 1024 ou 2048 MB.
- **Slot `lost` ou buraco registrado** (`registro_acesso_buraco`, com motivo `slot_invalidado`, `slot_acima_do_teto` ou `slot_ausente`): o intervalo de `desde` a `ate` não foi registrado.
  - A autoproteção recria o slot na rodada seguinte.
  - Anotar o intervalo no log de plantão, porque é um buraco no registro do Marco Civil. Avisar os sócios.
- **Nunca chamar `privado.consumir_registro_acesso()` à mão com o job ativo.** A disputa pelo slot dá `55006`, vira `registro_acesso_consumo_falhou` e alerta a equipe.
- **Antes de qualquer upgrade do Postgres pelo painel, desligar a coleta.** Um slot lógico atrasado barra o `pg_upgrade` (inferência; não executado).
- **Voltar o teto** (só com a coleta desligada e com decisão de um sócio): `supabase --experimental postgres-config delete --config max_slot_wal_keep_size --no-restart`. Ele volta ao padrão de 2 GB, que no disco de 2 GB enche antes de o teto agir.

## 5. Quem decide e quem age

- **Age:** o plantonista do dia roda a conferência e, no 🔴, desliga a coleta e segue o runbook do `pg_cron`.
- **Decide:** um sócio decide religar a coleta, apagar ou anotar um buraco, mudar o teto e subir de plano ou de disco. O que for mudança de banco vira migração nova (`docs/RunbookHotfixERollback.md`).

## 6. Vigia externo: Cloudflare Worker a cada 5 min → Slack (B-098, 23/11/2026)

**O vigia principal é o Worker `frila-vigia-saude`**, na conta Cloudflare do Frila.
Código, testes e roteiro completo: `vigia-cloudflare/LEIAME.md`. Substitui a escolha
pelo Actions do B-092.1 (decisão de 22/11/2026, cartão `bB0tV5R8`).

**Como funciona**
- Um Cron Trigger `*/5 * * * *` (UTC) chama `scheduled`. Faz GET na `URL_SAUDE`,
  pública no `wrangler.jsonc`, sem gravar no Prod. HTTP 200 com `{"ok":true}` é saudável.
- Se falhar, espera 60 s e tenta novamente: só a segunda falha conta. Timeout de
  20 s por chamada. O endpoint HTTP do Worker responde somente `200 ok`, sem detalhes;
  responder bem nesse endpoint não prova a execução do cron.
- Primeiro alerta e lembrete a cada ~1 h começam por 🔴; recuperação única, com duração,
  começa por 🟢. Se a execução anterior tiver mais de 15 min, avisa 🟠 na próxima execução.
  URLs, tokens e corpos crus nunca entram em mensagem ou log; só `status` curto validado.
- Estado no **Workers KV**, binding `ESTADO_VIGIA`, chave `estado`: marca da última
  execução, início da queda, último aviso e etiqueta do teste. O ID do namespace está
  em `vigia-cloudflare/wrangler.jsonc`, após sua criação pelo líder. Uma escrita por
  execução reúne tudo. Inferência: 24 × 60 ÷ 5 = 288 escritas/dia, abaixo das 1.000
  gratuitas/dia ([limites do KV](https://developers.cloudflare.com/kv/platform/limits/));
  a cota é compartilhada pela conta. Sem recursos pagos.
- Slack por `chat.postMessage`: **`SLACK_BOT_TOKEN` é secret do Worker**, lido só de `env`.
  Canal em `SLACK_CANAL`, sem segredo. O bot precisa de `chat:write` e estar no canal.
  Token do bot tem escopo maior que webhook dedicado; trocar fica como melhoria.
  HTTP diferente de 200, JSON inválido ou `ok:false` só gera log sem corpo/token
  (`error` apenas se curto e validado). Estado avança mesmo com falha de Slack.

**Ligar, desligar e provar**
- Comandos sempre pelo wrapper `orquestracao/scripts/wrangler-frila`, na pasta
  `vigia-cloudflare/`. Nada de login/logout global. Deploy só pelo líder após autorização.
- **Ligar:** conferir Workers Free; `wrangler-frila kv namespace create ESTADO_VIGIA`,
  preencher o ID retornado no `wrangler.jsonc` (o marcador não é um namespace real),
  cadastrar o secret com `wrangler-frila secret put SLACK_BOT_TOKEN` sem imprimir o
  valor e executar `wrangler-frila deploy`. O roteiro detalhado está no LEIAME.
- **Provar:** preencher `AVISO_TESTE` com etiqueta nova e publicar. Uma tentativa de
  aviso `TESTE: ` é registrada no KV e não repete para a mesma etiqueta atual.
  Confirmar o aviso no Slack e execuções **agendadas** com `wrangler-frila tail`
  (o plano pede duas), depois esvaziar a variável e publicar de novo. Disparo manual
  sozinho não prova o agendamento. O cron pode levar
  [até 15 min para propagar](https://developers.cloudflare.com/workers/configuration/cron-triggers/).
- **Suspender:** deixar `triggers.crons: []` e publicar. **Religar:** restaurar o cron
  e publicar. **Remover o Worker:** `wrangler-frila delete`. Preservar o namespace KV;
  ao religar, o aviso de atraso é esperado.

**Actions: segundo olhar, NÃO é confiável.** O agendador do GitHub atrasa horas:
**medido em 23/11/2026: 0 execuções agendadas em 5 h** (fonte: brief B-098,
`orquestracao/briefs/B-098-vigia-cloudflare.md`). O `.github/workflows/vigia-saude.yml`
permanece com `scripts/vigia_saude.py` (aviso de atraso `"Vigia da saúde ficou sem rodar"`
após **480 min / 8 h**, aceitando o custo de uma parada total do agendador do GitHub só
aparecer depois de 8 h), seus secrets e a variável de repositório `FRILA_PROD_URL_SAUDE`,
como observação adicional. Não substitui o Worker nem é prova de pontualidade.
`mantem-prod-vivo.yml` continua sendo apenas o GET diário.

**Limites conhecidos**
- **Não detecta o próprio sumiço total.** O atraso só é percebido quando uma execução
  volta a rodar. Conferir os últimos eventos agendados no Worker durante a seção 3.
  O segundo olhar do Actions também pode atrasar ou deixar de executar.
- KV tem consistência eventual: leitura antiga entre regiões ou disparo concorrente
  pode repetir aviso. Manter um cron, preservar o namespace e evitar disparos manuais
  simultâneos. Falha de KV vira log fixo; pode impedir registro/aviso nessa execução.
- Falha de Slack não interrompe o cron, mas a tentativa não é reenviada até o próximo
  aviso previsto. CPU/cotas do plano gratuito são limites reais, a conferir no deploy.

**O que a `saude` já cobre (develop, #514 e #532):** idade dos jobs
`reprocessar_despacho`, `verificar_saude`, `processar_fila_email` e, com a coleta ligada,
`consumir_registro_acesso`; idade das filas de e-mail e despacho; falhas do `pg_net` e
SMTP. Responde 503 com `atrasado` ou `degradado`, sem nome de job no corpo público.
**Não cobre** slot nem disco: a conferência da seção 3 continua manual.
