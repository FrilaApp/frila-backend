# Procedimento Operacional: Equipe Frila

Este documento padroniza a rotina operacional da Equipe Frila no atendimento a suporte, denúncias, contestações de suspensão, revisão de despacho e solicitações de direitos dos titulares (LGPD).

Requisitos e diretrizes: **D01 a D16, RN13, RN15, RF23, RF25, RF26, RF27, UC14, UC15, UC17, contrato 0.2.40 e Diretriz 1.2 da App Store**.

---

## 1. Rotina Diária e Prazos de Atendimento

A caixa oficial (`suporte@frilabr.com`) e a fila de ocorrências do banco de dados são monitoradas diariamente por membros designados da Equipe Frila.

| Tipo de Demanda | Prazo Máximo de Tratamento | SLA / Fundamento |
|---|---|---|
| **Denúncia de conteúdo (vagas)** | **Até 24 horas** | Diretriz 1.2 da App Store |
| **Denúncia entre partes com foto (`midia_id`) ou de motivo `risco_seguranca`, `assedio` ou `discriminacao`** | **Até 24 horas** | Regra do Cauê, 24/11/2026 (alerta `moderacao_vencida`) |
| **Foto de perfil denunciada por qualquer motivo, com o esconder ligado** | **Até 24 horas** | A foto some na 1ª denúncia e volta se ela não se confirmar (Cauê, 24/12/2026) |
| **Denúncia de motivo `conteudo_intimo` ou `violencia_mulher`** | **2 ou 6 horas com o conteúdo no ar; 24 horas depois de escondido** | Decreto 12.976/2026, arts. 7º e 12 (`privado.denuncia_decidir_ate`, contrato 0.2.139) |
| **Denúncia entre partes de motivo `outro` sem foto** | **Até 5 dias úteis** | RN13 / RF26 / UC17 |
| **Contestação de suspensão** | **Até 5 dias úteis** | RN13 / UC15 |
| **Revisão de despacho ("Por que recebo vagas")** | **Até 5 dias úteis** | RF27 / LGPD art. 20 |
| **Solicitação de dados do titular (LGPD)** | **Até 5 dias úteis** | LGPD art. 18 / RF25 |
| **Suporte a partir do turno (via e-mail `suporte@frilabr.com`)** | **Até 5 dias úteis** | RF23 / UC14 / D1=C / Contrato 0.2.40 |
| **Suporte geral e dúvidas** | **Até 5 dias úteis** | UC14 |

---

## 2. Triagem e Consulta de Chamados Pendentes

Os operadores devem executar o script `consultar-ocorrencias.sql` via console ou executar a query no painel seguro do Supabase:

```bash
psql -f supabase/operacao/consultar-ocorrencias.sql
```

A consulta classifica por prioridade, destacando chamados com prazo crítico de 24h (Diretriz 1.2 e denúncia com foto ou de motivo `risco_seguranca`, `assedio` ou `discriminacao`) antes dos demais prazos regulamentares de 5 dias úteis (suporte, LGPD e denúncia de motivo `outro` sem foto). O `prioridade_sla` de denúncia usa a mesma regra do alerta `moderacao_vencida` e de `privado.moderacao_pendente` (`privado.denuncia_decidir_ate`).

Campos retornados na consulta:
- `ocorrencia_id`: identificador UUID único da ocorrência no banco.
- `protocolo_curto`: 8 primeiros caracteres hexadecimais em maiúsculas gerados a partir do UUID (`protocoloCurto(id)`), correspondente ao assunto do e-mail.
- `tipo`: tipo da ocorrência (`suporte`, `denuncia`, `contestacao_suspensao`, `revisao_despacho`, `cancelamento`).
- `origem`: canal de abertura (`app` para chamados abertos pelo aplicativo via RPC `abrir_suporte`, `operacao` para procedimentos internos da equipe, ou nulo para legadas).
- `motivo`: motivo ou categoria do chamado (para suporte: `endereco`, `atraso`, `conduta`, `seguranca`, `outro`).
- `turno_id`: UUID do turno vinculado ao chamado de suporte ou denúncia.
- `chamada_id`: UUID da chamada direta em que a denúncia foi feita (CD-S13); nulo quando ela não veio de uma chamada. Só a referência: o recado da chamada não entra na fila (RN15).
- `criada_em` e `prazo_limite`: data de abertura e SLA limite em dias úteis calculado por `privado.prazo_de_resposta`.
- `prioridade_sla`: classificação visual de prazo.
- `autor_nome`, `autor_perfil`: dados cadastrais do autor obtidos por join interno (`usuario`).
- `relato`: texto livre da ocorrência (nulo para chamados de suporte, garantindo privacidade e LGPD).

**Do protocolo curto ao `ocorrencia_id`.** O assunto do e-mail traz só os 8 primeiros caracteres, e os comandos pedem o `ocorrencia_id` inteiro (é o que eles chamam de `<protocolo>`). No e-mail de denúncia à equipe, o corpo já traz o id inteiro. Nos outros, ache por aqui:

```sql
select o.id as ocorrencia_id, o.tipo, o.motivo, to_char(o.criada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as aberta,
       u.nome as quem_abriu, o.turno_id, o.resolvido_em is not null as resolvida
  from public.ocorrencia o
  join public.usuario u on u.id = o.autor_id
 where upper(left(replace(o.id::text, '-', ''), 8)) = upper('<protocolo curto>')
 order by o.criada_em;
```

**Se vierem duas linhas** (dois casos com os mesmos 8 caracteres), não rode comando nenhum antes de saber qual é: compare o tipo, a data de abertura e quem abriu com o e-mail que chegou.

**Só a fila de suporte aberta pelo app:**

```sql
select o.id as ocorrencia_id, upper(left(replace(o.id::text, '-', ''), 8)) as protocolo_curto, o.motivo, o.turno_id,
       to_char(o.criada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as aberta
  from public.ocorrencia o
 where o.tipo = 'suporte' and o.origem = 'app' and o.resolvido_em is null
 order by o.criada_em;
```

> 🔒 **Sigilo e LGPD (RN15):** Os relatos dos usuários contêm dados pessoais e confidenciais. É expressamente vedado compartilhar prints ou textos de relatos fora do ambiente operacional seguro.

### Decidir uma denúncia de imagem íntima, de violência contra a mulher ou de foto de perfil

Uma pessoa da equipe, sem relação com o caso, decide em até 24 horas: `retirar` ou `manter`. Com o esconder ligado, vale também para a foto de perfil denunciada por qualquer motivo.

```bash
./scripts/moderar.sh retirar <protocolo> <operador> "<motivo concreto>"
./scripts/moderar.sh manter  <protocolo> <operador> "<motivo concreto>"
```

- **Leia antes de confirmar.** O comando mostra os e-mails dos dois lados como vão sair e só decide depois que você digita `CONFIRMO`.
- **O motivo vai por e-mail aos dois lados.** Diga o que o conteúdo mostra ou diz, em uma frase ("A foto mostra nudez"). O servidor recusa motivo que fale da denúncia, do relato, de um contato ou do nome de alguém do caso.
- **Ao retirar, escolha a regra.** O comando mostra os itens da seção 1 das Regras da Comunidade e pede o número. Quem publicou lê essa regra no e-mail e no arquivo dos dados. Escolha pelo que o conteúdo mostra, e nunca pelo motivo marcado na denúncia.
- **A regra de crianças e adolescentes** é para a foto comum que alguém já olhou. Rode `separar` e depois `liberar`, mesmo que o caso não esteja separado; sem isso, o servidor recusa (`falta_liberar_o_caso`). Motivo: "aparece na foto uma criança ou um adolescente", sem falar em crime. Na dúvida, o caso fica separado. Se é a própria pessoa da conta que parece ter menos de 18 anos, não use esta regra: a regra é a dos 18 anos.
- **Outras denúncias do mesmo conteúdo:** a recusa `outras_denuncias_abertas` lista os protocolos. Leia cada uma e repita com todos, separados por vírgula.
- **Encerrar não decide.** Com o conteúdo escondido, `encerrar` é recusado (`conteudo_sem_decisao`).
- **Já analisado:** a denúncia que repete a de um conteúdo mantido, sem fato novo, não esconde nada e fica na fila por 24 horas. O e-mail da equipe diz se quem denunciou já recebeu o motivo da decisão anterior. **Recebeu:** leia; se houver fato novo, decida, e o motivo novo vai por e-mail; se não houver, encerre. **Não recebeu:** decida, para a pessoa ter resposta.
- **O motivo pode ser reaproveitado?** Ao manter, o comando pergunta se ele cita alguém, ou algo que só aquela denúncia contou. Na dúvida, responda `s`: quem repetir recebe só o recebimento.
- **Quem publicou apagou ou trocou antes:** `manter` vale do mesmo jeito. Cada lado recebe o texto próprio para esse caso, sem dizer quem apagou.
- **Não está no Frila:** `./scripts/moderar.sh fora <protocolo> <operador> "<justificativa>"`. Quem denunciou recebe o caminho a seguir. O servidor recusa se houver conteúdo para esconder, e na foto denunciada por motivo comum: se ela já saiu do perfil, use `encerrar`.
- **O aviso a quem publicou pode estar segurado.** Ele só sai na hora quando quem denunciou disse que a pessoa do conteúdo não parece ter menos de 18 anos. Nos outros casos, olhe o conteúdo e decida, ou rode `./scripts/moderar.sh liberar <protocolo> <operador> sem-retirada "<justificativa>"`.
- **Alertas `denuncia_20_horas_<protocolo>` e `denuncia_23_horas_<protocolo>`:** faltam 4 horas e 1 hora para o fim do prazo.
- **Alerta `caso_separado_<protocolo>`:** o caso segue o roteiro próprio, em `frila-docs`, `operacao/`. Os comandos são `moderar.sh separar`, com protocolo, operador e justificativa, e `moderar.sh liberar`, que pede também a escolha antes da justificativa: a classificação do que foi retirado, ou `sem-retirada`. Se a resposta trouxer `ATENCAO`, nada foi escondido: tire à mão com `ocultar` ou `ocultar-texto`. A denúncia separada continua aberta e na fila (coluna `separada`) até alguém rodar `liberar`; antes disso, `encerrar` é recusado (`caso_separado`). Enquanto uma denúncia está separada, a retirada ligada a ela fica fora do arquivo dos dados e não se classifica.
- **A foto que ficou no ar.** Cada conta esconde até 5 conteúdos por dia, no horário de Brasília. Passou disso, a foto denunciada por motivo comum não some sozinha, o e-mail da denúncia diz por quê, e o alerta `denuncias_de_foto_em_volume` sai no máximo uma vez por hora. Veja a foto e decida. Imagem íntima e violência contra a mulher continuam sumindo, com o alerta `denuncias_urgentes_em_volume`. `./scripts/moderar.sh volume` mostra de que contas vem. O alerta `denuncias_em_massa` diz que muitos conteúdos saíram do ar no mesmo dia, mesmo sem nenhuma conta passar do limite.
- **Má-fé.** Só uma pessoa da equipe a reconhece, depois de analisar, e com o motivo: `./scripts/moderar.sh ma-fe <protocolo> <operador> "<motivo>"`. Denúncia que não se confirmou, ou que se repetiu, não é má-fé por isso. O motivo vai por e-mail a quem denunciou, que pode contestar em até 5 dias úteis: escreva para essa pessoa, sem citar quem foi denunciado. O comando mostra o e-mail e só registra depois de `CONFIRMO`. O servidor recusa a denúncia que levou a equipe a agir: retirar, ocultar a vaga ou o texto, ou anular a falta. Também recusa com o esconder desligado. Com duas em 90 dias, a foto denunciada por aquela conta por motivo comum deixa de sumir sozinha, até 90 dias depois da mais antiga das duas; nos dois motivos com prazo em lei, nada muda. Contestação aceita: `desfazer-ma-fe`, que também avisa a pessoa e, com a chave ligada, diz se as fotos que ela denuncia voltam a sair do ar na hora. Suspender é outra decisão, com `suspender-conta.sql`: a pessoa é avisada e pode contestar.
- **Publicação.** A migração `20261224290000` não entra no servidor sem a `20261224321000`, na mesma publicação. A condição `decisao` se cumpre quando a função `enviar-email` desta versão roda. Se for preciso voltar a uma versão anterior dela, desligue antes a chave da denúncia urgente.

---

## 3. Suporte por E-mail a partir do Turno (`suporte@frilabr.com`)

O atendimento de suporte a partir de um turno opera segundo o modelo da **Opção C** (v1.1, D1 a D16, contrato 0.2.40): sem ingestão direta de e-mails pelo backend. O fluxo conecta o aplicativo móvel, o banco de dados e a caixa postal oficial.

### 3.1. Endereço Oficial
O endereço único e oficial de suporte da plataforma Frila é:
```
suporte@frilabr.com
```
(D2: unifica e substitui qualquer endereço anterior ou legado).

### 3.2. Fluxo do Usuário no Aplicativo (UC14, RF23)
1. No turno em andamento ou já realizado, o usuário toca em "Ajuda no turno" e seleciona uma categoria (`endereco`, `atraso`, `conduta`, `seguranca`, `outro`).
2. Se a categoria for `seguranca`, o aplicativo apresenta imediatamente os atalhos para discagem de emergência (190 e 180) antes de qualquer outra ação.
3. O app chama a RPC `public.abrir_suporte(turno_id, categoria, chave)`:
   - Exige sessão autenticada (`401`) e conta ativa (`403 conta_suspensa` se suspensa).
   - Valida que o chamador é parte legítima do turno (profissional confirmado ou membro do estabelecimento da vaga, devolvendo `404` idêntico para turno inexistente ou alheio).
   - Aplica teto de segurança de **5 chamados novos por conta por dia** no fuso de Brasília (`429 limite_excedido`).
   - Aplica idempotência estrita pela `chave`: reenvios com a mesma chave devolvem o protocolo já gerado sem consumir novo teto diário.
4. A RPC grava em `public.ocorrencia`: `tipo = 'suporte'`, `origem = 'app'`, `turno_id`, `motivo = categoria` e `relato = null`. **Nenhum texto livre é gravado no banco nem enfileirado na fila `email`** (RN15, SU-RN03, SU-RN08).
5. O app exibe o prazo regulamentar calculado (`prazo_resposta_ate`, até 5 dias úteis) e aciona o cliente de e-mail padrão do aparelho:
   - **Destinatário:** `suporte@frilabr.com`
   - **Assunto pré-preenchido:** `[Frila Suporte #<protocolo curto>]` (ex.: `[Frila Suporte #A1B2C3D4]`)
   - **Corpo pré-preenchido:** identificação do turno para contexto.
6. O usuário redige seu relato e envia o e-mail diretamente por seu provedor.

### 3.3. Rotina da Equipe Frila ao Tratar o Chamado
1. O operador monitora a caixa `suporte@frilabr.com` e executa periodicamente `consultar-ocorrencias.sql`.
2. Ao receber um e-mail com assunto `[Frila Suporte #<protocolo curto>]`, o operador busca a ocorrência na fila pelo `protocolo_curto`.
3. Em caso de eventual colisão teórica dos 8 hexadecimais, o operador utiliza o `turno_id` e os dados do usuário para desambiguação.
4. O operador analisa o caso consultando os dados do turno e da vaga no banco, redige a orientação e responde ao usuário pelo próprio e-mail corporativo.
5. Concluído o atendimento, o operador fecha a ocorrência no banco atualizando `resolvido_em` e `resultado`:
   ```sql
   update public.ocorrencia
      set resolvido_em = now(),
          resultado = 'Esclarecidas orientações de conduta e repasse de turno.'
    where id = '<ocorrencia_id>'
      and resolvido_em is null;
   ```

### 3.4. Chamado sem E-mail Recebido (D16, SU-RN10)
Se um usuário acionar "Ajuda no turno" no aplicativo (abrindo o chamado na fila), mas **nunca enviar o e-mail** (ou o e-mail não chegar) dentro do prazo regulamentar de 5 dias úteis (`prazo_limite` vencido em `consultar-ocorrencias.sql`):
- A Equipe Frila fecha o chamado manualmente executando o script dedicado `fechar-chamado-sem-email.sql` (seção 5.4).
- O encerramento grava formalmente `resultado = 'sem_email_recebido'` e `resolvido_em = now()`.

### 3.5. Pedido de revisão de foto e decisão por uma pessoa

Vão para uma pessoa da equipe: a nova análise que falhou ou passou de 7 dias; a revisão pedida ao suporte até 24 horas depois da recusa; e, quando o arquivo já tinha sido apagado no registro, a próxima foto da conta, por até 7 dias da resposta, sem a conferência automática.

Quem decide é da equipe, com a conta em `privado.conta_equipe`, e não é o dono nem membro da casa. **A foto vem sempre pelo app, nunca por e-mail. A equipe nunca pede foto com nudez.**

**Leia o e-mail de suporte ao menos uma vez por dia, também em fim de semana e feriado.** O prazo para registrar um pedido corre a partir da chegada do e-mail, e o arquivo não espera. Não baixe, não copie e não encaminhe a foto, o link ou o id.

**O pedido chegou por e-mail.** Ache a conta pelo remetente (`select id from public.usuario where email = '<remetente>';`) e registre com a hora em que o e-mail **chegou**, no horário de Brasília. Se for a foto de uma casa, informe também o id dela.

```bash
./scripts/moderar.sh foto-pedido <usuario_id> "AAAA-MM-DD HH:MM" <operador> [casa]
```

| Resposta | O que fazer |
| --- | --- |
| `na_fila_da_equipe` | O arquivo está guardado. Decida (abaixo) e responda ao e-mail. |
| `pedido_ja_aberto` | Outra pessoa da casa já pediu a revisão desta foto. O pedido continua dela, e a foto está na fila: decida (abaixo). A quem escreveu, sem dizer quem pediu: "Recebemos a sua mensagem. Essa foto já está em análise. Uma pessoa da equipe vai decidir e responder." Depois da decisão, responda também a ela (abaixo). |
| `arquivo_ja_apagado` | O comando imprime a resposta. Envie **exatamente** esse texto e registre a hora da resposta com `foto-respondida`: os 7 dias contam da primeira resposta, e registrar de novo devolve `false` sem mudar o prazo. Se o pedido for registrado outra vez depois da resposta, o texto impresso já traz a data e a hora do prazo: envie esse, sem registrar hora nova. |
| `reenvio_ja_concedido` | Essa recusa já deu a foto de volta uma vez, ou a foto recusada entrou por essa concessão. O comando imprime a resposta: envie esse texto. Antes, leia a exceção abaixo. |
| `sem_recusa_no_prazo` | Antes de responder, olhe o registro do reenvio (abaixo): se já houve um, use o texto da situação dele. Se não houve, não há recusa nas 24 horas antes da chegada do e-mail. |
| `decisao_de_denuncia` | A foto saiu por uma denúncia: a contestação é pelo app. |
| `ja_decidida_por_pessoa` | Uma pessoa já decidiu essa foto. A decisão é final. Se era a foto mandada de novo, use o texto da recusada, abaixo. |
| `foto_trocada` | A conta já mandou outra foto: vale a nova. Se a outra é a reenviada, há texto pronto abaixo, um para cada situação. |
| `barrada_sem_arquivo` | A foto barrada já tinha saído. O comando imprime a resposta: envie **exatamente** esse texto, nunca o convite para mandar de novo, e **guarde o e-mail e a resposta por 5 anos** (este pedido não cria registro). |

**Quem escreveu depois (`pedido_ja_aberto`) também recebe a decisão.** Antes de responder, confira se a pessoa ainda está na equipe da casa.

```sql
select papel, criado_em from public.membro_estabelecimento where estabelecimento_id = '<uuid da casa>' and usuario_id = '<uuid de quem escreveu>';
```

**Se a consulta não trouxer linha**, quem escreveu depois não recebe o resultado. Quando a análise terminar, mande:

> A análise dessa foto terminou. A sua conta não está mais na equipe do estabelecimento, e por isso não informamos o resultado a você. Se você acha que isso é um engano, fale com quem administra o estabelecimento.

Quem tem o pedido no próprio nome (não foi `pedido_ja_aberto`) recebe o resultado mesmo depois de sair da casa: o registro já vai no arquivo dessa pessoa.

**Quando responder.** Anote o `pedido_id` que o `foto-pedido` devolveu e olhe o pedido ao menos uma vez por dia, até ele sair de "em análise". A consulta é interna e não diz de quem é o pedido:

```sql
select r.decisao, r.motivo, r.nota,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as publicada_em,
       to_char(r.encerrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as encerrada_em
  from privado.revisao_de_foto r
 where r.id = '<pedido_id>';
```

| O que a consulta mostra | O que fazer |
| --- | --- |
| `decisao` e `encerrada_em` vazios | Ainda em análise: não responda o resultado. |
| `recusada` | Mande o texto de recusada. |
| `aprovada` com `publicada_em` | Mande o texto de aprovada. |
| `aprovada` sem `publicada_em` e sem `encerrada_em` | Ainda não foi publicada: espere. |
| `encerrada_em` preenchida e sem `publicada_em` | Pedido encerrado sem valer: não diga que houve decisão. |

- **Aprovada**, só depois de publicada: "Uma pessoa da equipe olhou a foto do estabelecimento e a aprovou. Ela já foi publicada."
- **Recusada:** "Uma pessoa da equipe olhou a foto do estabelecimento e manteve a recusa. Motivo: [motivo]. Essa decisão é final para esta foto."
- O [motivo] de foto de estabelecimento é este, e vale para qualquer pessoa da casa que receba o resultado por e-mail. A casa pode usar foto ou logotipo.

| Motivo da recusa | [motivo] |
| --- | --- |
| `foto_inadequada` | a foto não é adequada para o perfil do estabelecimento, porque [complemento] |
| `texto_ou_dado_pessoal` | a foto tem telefone, e-mail, link, Pix, QR code, documento ou outro texto que não é do logotipo nem da fachada |
| `nao_e_pessoa_ou_servico` | a foto não mostra o estabelecimento, o logotipo nem o serviço dele |

- O [complemento] é um destes, e só: "mostra nudez, conteúdo sexual ou violência"; "tem conteúdo ofensivo ou discriminatório"; "não dá para ver bem a imagem". Quem recusa a foto de uma casa por `foto_inadequada` escreve na nota o complemento que vale: é a nota da consulta acima.
- Não cite denúncia, caso nem semelhança com outra foto. Suspeita de conteúdo sexual com criança ou adolescente não recebe este e-mail: segue o caminho do caso.

- **Nunca diga quem pediu primeiro.** Pedido encerrado sem decisão (a foto foi trocada, por exemplo): não diga que houve decisão.

**Textos do reenvio (Jurídico).** Olhe o registro antes, e use cada texto só na situação dele. As horas saem no horário de Brasília.

```sql
select to_char(r.registrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as registrada_em,
       to_char(r.respondida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as respondida_em,
       to_char(r.vale_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vale_ate,
       to_char(r.encerrada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as encerrada_em,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as publicada_em,
       m.estado as foto_reenviada
  from privado.revisao_de_foto r
  left join privado.midia m on m.id = r.midia_id
 where r.usuario_id = '<uuid de quem escreveu>' and r.origem = 'suporte_sem_arquivo'
 order by r.registrada_em;
```

- **A foto reenviada está em análise** (`foto_reenviada` = `em_analise`, sem decisão): "Recebemos a sua mensagem. A foto que você mandou de novo está em análise. Uma pessoa da equipe vai decidir e responder. Não mande outra agora: ela troca a que está em análise e passa pela conferência automática."
- **A foto reenviada foi recusada por uma pessoa** (`decisao` = `recusada`): "Recebemos a sua mensagem. Uma pessoa da equipe já olhou a foto que você mandou de novo e manteve a recusa. Essa revisão vale uma vez para cada recusa. Você pode mandar outra foto pelo app quando quiser."
- **A foto reenviada foi aprovada e já publicada** (`publicada_em` preenchida): "Recebemos a sua mensagem. Uma pessoa da equipe aprovou a foto que você mandou de novo, e ela já foi publicada."
- **Exceção: o convite não saiu por falha nossa** (há a concessão, sem `respondida_em`, e o e-mail com o convite não foi enviado). Não diga que o prazo acabou, mesmo que o comando imprima isso: explique a falha e oriente a mandar uma foto nova.

**Decidir.**

```bash
./scripts/moderar.sh fotos                                  # o que espera
./scripts/moderar.sh foto-ver <midia> <operador>            # assume por 30 minutos; o link vale 10
./scripts/moderar.sh foto-aprovar <midia> <operador> [nota]
./scripts/moderar.sh foto-recusar <midia> <operador> <motivo> [nota]
```

- Só abra a foto se for decidir. Cada abertura fica registrada.
- Motivos da recusa: `foto_inadequada`, `texto_ou_dado_pessoal` e `nao_e_pessoa_ou_servico`. A recusa é final, e o arquivo é apagado 24 horas depois.
- A nota é curta (até 200 caracteres), não cita pessoa, caso nem protocolo e não traz motivo diferente do escolhido.
- `conta_excluida`: a conta foi excluída (ou a casa ficou sem membros). O pedido já se encerrou e a foto sai; não há o que decidir nem responder.
- `resolva_o_caso`: há denúncia aberta ou caso separado sobre a foto. Resolva o caso primeiro. Não diga nada disso a quem pediu.
- `O arquivo já tinha sido apagado quando a denúncia chegou.`: não há o que ver; siga o caso.
- Aprovada, a foto entra no perfil quando a fila roda, em alguns minutos.
- Aberta ou pedida ao suporte, a foto é de uma pessoa: a conferência automática não a aprova, não a recusa e não a encerra mais.
- O link mostra o arquivo sem localização e outros metadados. Se o arquivo não dá para ler, ele não abre, e a fila da pessoa o encerra como formato inválido: não conta como decisão, e quem tinha a concessão de reenvio pode mandar outra foto no prazo que resta.

O registro (quando, quem, origem, decisão, motivo e nota) fica 5 anos, sem a foto, também depois de a conta ser excluída.

**Se a pessoa perguntar.**

- Pelo pedido: "O seu pedido continua em análise. Uma pessoa da equipe vai decidir e responder."
- Se houve denúncia: não confirme nem negue, e nunca diga que o arquivo exportado está completo.

**Se a pessoa pedir o registro.** "Exportar meus dados" o traz (`revisoes_de_foto`), no arquivo de **quem pediu**: quem tocou em pedir a nova análise, ou quem escreveu ao suporte, e não quem enviou a foto. A quem pedir pelo suporte, a equipe entrega em até 15 dias corridos, com a consulta abaixo, que dá só o que sai: decisão concluída, e a aprovação só depois de a foto ser publicada. Pedido aberto ou encerrado sem decisão não aparece, nem quem decidiu ou abriu a foto. **Pedido sem pessoa** não vai em arquivo nenhum: é o de casa cujo autor excluiu a conta, ou feito pelo app antes de o servidor guardar quem pede.

**Entregue o pedido sem pessoa só se as três valerem:** o contato vem do e-mail da própria conta; a pessoa estava na equipe da casa na data do pedido; e ela informa a data aproximada, com algo da época, como um print. A consulta da equipe (acima) só mostra quem está na casa **hoje**, e desde quando (`criado_em`). Quem foi removido sai dela sem deixar histórico: consulta vazia não prova que a pessoa não estava lá na data. Para quem já saiu, aceite outra prova: uma vaga publicada pela conta dela naquela casa perto da data (consulta abaixo), ou um print que mostre a casa na conta dela. **Não pergunte à casa:** isso revelaria o pedido. O prazo continua em até 15 dias corridos. Sem as três, ou em dúvida, não entregue, e responda:

> O registro desse pedido não diz quem o fez. Para proteger as outras pessoas do estabelecimento, só o entregamos a quem mostrar que pediu. Se foi você, responda com a data aproximada e o que tiver do pedido, como um print da tela.

```sql
select to_char(v.publicado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as vaga_publicada_em
  from public.vaga v
 where v.estabelecimento_id = '<uuid da casa>' and v.publicado_por = '<uuid de quem escreveu>'
 order by v.publicado_em;
```

**1º passo, interno: achar o pedido.** Esta lista é da equipe e **nunca vai para a pessoa**: ela pode trazer pedidos de outras pessoas. Compare a data e a hora de cada linha com a prova. Se a prova não distinguir um só pedido (dois no mesmo dia, sem hora, por exemplo), é dúvida: não entregue.

```sql
select r.id,
       to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as pedido,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.decisao = 'recusada' or r.publicada_em is not null then 'sim' else 'não' end as pode_entregar
  from privado.revisao_de_foto r
 where r.estabelecimento_id = '<uuid da casa>' and r.usuario_id is null
 order by r.pedida_em;
```

**2º passo: entregar um pedido só**, o comprovado, pelo `id` dele. Nunca pela casa. Sem linha na resposta, não há o que entregar (o pedido ainda não foi concluído).

```sql
select to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as pedido,
       to_char(r.decidida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as decisao_em,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end as foto,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as publicacao_da_aprovada,
       case r.motivo when 'foto_inadequada' then 'foto inadequada para o perfil'
                     when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                     when 'nao_e_pessoa_ou_servico' then case when r.estabelecimento_id is null then 'a foto não mostra uma pessoa nem um serviço'
                                                              else 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele' end end as motivo
  from privado.revisao_de_foto r
 where r.id = '<uuid do pedido comprovado>' and r.usuario_id is null and r.decisao is not null
   and (r.decisao = 'recusada' or r.publicada_em is not null);
```

**Pedido com pessoa** (o caso comum), pelo id de quem pediu:

```sql
select to_char(r.pedida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as pedido,
       to_char(r.decidida_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as decisao_em,
       case r.origem when 'nova_analise' then 'nova análise no app' else 'pedido ao suporte' end as origem,
       case when r.estabelecimento_id is null then 'perfil profissional' else 'estabelecimento' end as foto,
       r.decisao,
       to_char(r.publicada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') as publicacao_da_aprovada,
       case r.motivo when 'foto_inadequada' then 'foto inadequada para o perfil'
                     when 'texto_ou_dado_pessoal' then 'texto ou dado pessoal na foto'
                     when 'nao_e_pessoa_ou_servico' then case when r.estabelecimento_id is null then 'a foto não mostra uma pessoa nem um serviço'
                                                              else 'a foto não mostra o estabelecimento, o logotipo nem o serviço dele' end end as motivo
  from privado.revisao_de_foto r
 where r.usuario_id = '<uuid de quem pediu>' and r.decisao is not null
   and (r.decisao = 'recusada' or r.publicada_em is not null)
 order by r.decidida_em;
```

**A nota** fica fora dessa resposta, mas não se nega que ela existe. Se a pessoa a pedir ao suporte, a equipe confere se a nota não expõe terceiro e entrega. A nota não pode trazer motivo diferente do informado.

### 3.6. Foto igual a uma já retirada

Com a chave da denúncia urgente ligada, a foto que a equipe retirou, ou a de um caso separado, não entra de novo, por qualquer conta. A que chega igual ou muito parecida é recusada. O arquivo fica guardado, escondido e com acesso restrito, por até 72 horas da recusa, e a limpeza termina dentro desse prazo. A recusa comum continua com 24 horas.

O pedido de revisão continua valendo só para o e-mail que **chegou nas primeiras 24 horas**; o resto do prazo é para a equipe registrar. Quando o arquivo já saiu, a resposta é esta, e só esta:

> Recebemos o seu pedido de revisão dentro do prazo, mas o arquivo da foto já tinha sido apagado quando o registramos. Por isso, uma pessoa da equipe não consegue mais olhar essa foto. O atraso foi nosso, não seu. Você pode continuar a usar o app sem foto ou pôr outra foto no perfil quando quiser.

O pedido de revisão dela, pelo app ou pelo suporte, entra na mesma fila da seção 3.5, com a origem `barrada`. **Confira em até 24 horas.** Não diga à pessoa que houve denúncia nem com o que a foto se parece.

- `foto-aprovar`: foi engano. Aquela foto é publicada; o código continua valendo para as outras.
- `foto-recusar`: é a última palavra nela. O motivo é sempre `foto_inadequada`, e o arquivo sai 24 horas depois.
- O pedido da barrada vai sempre a uma pessoa, também com a chave desligada: a conferência automática não a publica.
- Na resposta à pessoa e no registro que ela pedir, nada diz que a foto foi barrada: vale "nova análise no app" ou "pedido ao suporte", conforme por onde ela pediu, e "foto inadequada para o perfil".
- A barrada igual à foto de um caso separado não é apagada: segue o prazo do caso. A revisão dela se decide como as outras. `foto-ver` mostra o aviso `parecida com conteúdo de um caso separado`, que é só para quem decide. Mantida a recusa, o arquivo fica até o caso sair; aprovada, ela sai do caso e é publicada.

Ao aprovar qualquer outra foto, o servidor confere de novo: `foto_nao_conferida` quer dizer que a fila ainda não leu o arquivo (espere alguns minutos); a resposta `barrada` quer dizer que uma igual foi retirada no meio, e a foto foi barrada.

| Alerta | O que fazer |
| --- | --- |
| `reenvio_sem_codigo` | Um caso de foto ficou sem código por mais de 30 minutos, ou o arquivo não pôde ser lido. Confira o caso: sem código, a mesma foto entra de novo. |
| `foto_barrada_sem_apagar` | O arquivo de uma foto barrada passou de 72 horas. Veja a rotina de expurgo e a fila `expurgo_midia`. |
| `texto_retirado_em_outra_conta` | Um texto marcado é usado também por outra conta ou casa. Confira os outros usos (seção 3.7). |
| `codigos_de_reenvio_para_rever` | Há código com 11 meses sem revisão. Faça a revisão anual (seção 3.8). |
| `codigos_de_reenvio_revisao_atrasada` | Há código com mais de 12 meses sem revisão: a revisão está **atrasada**. Nada é apagado; faça a revisão (seção 3.8). |

---

### 3.7. Texto igual a um já retirado

Com a chave da denúncia urgente ligada, o texto que a equipe marcar não é escrito de novo, por qualquer conta: perfil, serviços, vaga, escala, recado da chamada e motivo de cancelamento. A recusa que a pessoa recebe é a mesma do filtro de texto, e nada nela diz que houve denúncia.

- **Marque só o que descumpre a regra.** Ao rodar `retirar`, o comando pergunta os campos e mostra, antes do `CONFIRMO`, o que ganha código. Campo sem marca volta a poder ser escrito. Campo curto não gera código, mesmo marcado, e o comando avisa.
- **Depois.** `./scripts/moderar.sh textos-para-marcar` lista as retiradas sem marcação (também as antigas e as feitas com a chave desligada). `./scripts/moderar.sh marcar-texto <retirada> <operador> [campo,campo]` marca; sem campos, registra que ninguém vai ser marcado e tira da lista. Caso separado se marca antes da decisão.
- **Outra conta ou casa usa o texto**, no ar ou escondido em análise. O código vale só para quem publicou e sai com o caso. A equipe recebe o alerta `texto_retirado_em_outra_conta`, e a resposta do comando diz onde estão os outros usos. Confira: se o outro também descumprir as Regras, retire e **marque**: com duas retiradas marcadas, de autores diferentes, o texto passa a ser recusado a todos, mesmo que um terceiro uso continue no ar. Retirada sem marca não muda o alcance. Conteúdo devolvido volta a poder ser escrito por quem o publicou.
- **Revisão pedida por e-mail.** Responda com o texto abaixo, para todo texto recusado, inclusive pelo filtro comum:

> Recebemos o seu pedido de revisão. O nosso servidor não guarda o texto recusado. Para uma pessoa da equipe conferir, responda a este e-mail com o texto, do jeito que você escreveu, e diga em que parte do app tentou usar: perfil, vaga, recado da chamada ou motivo do cancelamento. Mande só o texto, sem foto, print, vídeo, link ou arquivo. Se ele tiver conteúdo sexual com criança ou adolescente, não mande: diga só em que parte do app tentou usar. Depois de receber o texto, uma pessoa da equipe confere e responde em até 5 dias úteis.

- Se o primeiro e-mail já trouxer o texto e o lugar, não peça de novo.
- Com o texto em mãos, `./scripts/moderar.sh revisar-texto <operador>` diz com que retirada ele casa; com `liberar` no fim, apaga o código. Cole o texto só na entrada do comando: não o ponha na linha de comando, em chamado, planilha ou mensagem, e não encaminhe o e-mail. Não há lista de contas liberadas.
- Se algum código que casa for de **caso separado**, `liberar` recusa (`caso_separado`) e não apaga nenhum, nem os outros: decida o caso e tire a separação antes de liberar. Sem `liberar`, a consulta continua mostrando.
- Se chegar conteúdo sexual com criança ou adolescente, mesmo sendo só texto: não peça mais nada, não abra anexo, não encaminhe, e trate como caso separado.
- Se a pessoa não mandar o texto, não escreva "recusa mantida": ninguém revisou. Se o texto não casar com nenhum código, não cite denúncia na explicação.

### 3.8. Revisão anual dos códigos

> Uma vez por ano, revise os códigos que impedem o reenvio, por lote: foto ou texto, e mês de criação. Não tente descobrir de que caso, conta ou pessoa era um código. Mantenha o lote se a função está em uso e os códigos ainda servem para a comparação. Se o caso ainda está guardado, mantenha e escolha "caso ainda guardado". Apague só se a função acabou de vez, se o modo de calcular mudou e os códigos não servem mais, se o lote nasceu de erro ou se houver ordem de autoridade, da Justiça ou mudança na lei. Em caso de ordem ou lei, fale antes com o Jurídico. Escolha o motivo na lista. Na dúvida, mantenha e pergunte ao Jurídico. Se a revisão atrasar, nada é apagado: o alerta continua todo dia até alguém revisar.

1. `./scripts/moderar.sh codigos-para-rever` lista os lotes para rever: tipo, mês de criação, quantos códigos, a última revisão e quantos ainda têm caso guardado.
2. Para manter: `./scripts/moderar.sh manter-codigos <operador> <foto|texto> <MM/AAAA> <motivo>`.
3. Para apagar: `./scripts/moderar.sh apagar-codigos <operador> <foto|texto> <MM/AAAA> <motivo>`, e `CONFIRMO`. **Não se desfaz:** o conteúdo volta a poder ser publicado.

| Motivo na lista | No comando | Serve para |
| --- | --- | --- |
| função em uso e código útil | `em_uso` | manter |
| caso ainda guardado | `caso_guardado` | manter |
| função encerrada | `funcao_encerrada` | apagar |
| modo de calcular mudou | `calculo_mudou` | apagar |
| lote criado por erro | `criado_por_erro` | apagar |
| ordem ou mudança na lei | `ordem_ou_lei` | apagar |

- O código com caso guardado **fica nos dois comandos** e é registrado como "caso ainda guardado": `apagar-codigos` não o toca. Num lote em que todos têm caso, mantenha com `caso_guardado`; num lote misto, com `em_uso`.
- Fica registrado quem reviu, quando, o lote, o que fez, o motivo e quantos, sem os códigos. O registro sai 5 anos depois, na rotina diária.

## 4. Critérios de Classificação de Denúncias

Toda denúncia registrada deve ser avaliada sob três critérios objetivos:

### 4.1. Denúncia Grave (Suspensão Imediata - RN13)
- **Hipóteses:**
  - Assédio moral, sexual ou discriminação (raça, gênero, orientação, religião).
  - Agressão física ou ameaça à integridade física no turno.
  - Fraude financeira, extorsão ou cobrança indevida por fora da plataforma.
  - Documentação falsa ou falsidade ideológica cadastral.
- **Ação:**
  - Confirmada a veracidade preliminar com as partes ou mediante comprovantes (mensagens, fotos, áudios), executar `suspender-conta.sql`.
  - O script suspende o usuário (`estado = 'suspensa'`), cancela turnos futuros e grava a ocorrência.

### 4.2. Denúncia de Conteúdo (Moderação em 24h - Diretriz 1.2)
- **Hipóteses:**
  - Vaga contendo termo ofensivo que escapou ao filtro, dados de contato explícitos na descrição, ou exigências discriminatórias.
- **Ação:**
  - Executar `moderar-conteudo.sql` com ação `ocultar`.
  - A vaga **não é cancelada** (decisão de 29/09, contrato 0.2.23): sai da vitrine, do despacho e dos avisos de vaga, não recebe candidatura nova, a casa não escolhe candidato nem a republica (`422 vaga_oculta`) e vê a vaga como "oculta pela Equipe" no painel. Confirmados seguem confirmados e candidaturas pendentes seguem pendentes. O autor é orientado por e-mail. **Não suspender sumariamente** se for a primeira infração leve de texto (RN13).
  - Corrigido o conteúdo, executar `moderar-conteudo.sql` com ação `reexibir`. Reexibir **só vale para a vaga que a Equipe ocultou** (senão `422 campo_invalido`, `details: vaga_nao_ocultada`) e não muda o estado: vaga que a casa cancelou continua cancelada.

### 4.3. Denúncia Improcedente ou Desentendimento Leve
- **Hipóteses:**
  - Divergência simples sobre execução de tarefa no turno, reclamação de atraso isolado (já tratado pelo motor de avaliação e comparecimento).
- **Ação:**
  - Registrar arquivamento na ocorrência e responder às partes orientando o uso das avaliações e suporte mútuo.

---

## 5. Execução dos Scripts Operacionais

Todos os scripts operacionais utilizam transações atômicas e gravam ocorrências auditáveis em `public.ocorrencia`. **Nunca altere diretamente as tabelas por UPDATE sem registro de ocorrência.**

### 5.0. Quem é da equipe

Todo comando que pede `<operador>` (`operador_id` nos `.sql`) quer o id em `public.usuario` da conta de quem executa. A conta precisa estar **ativa**, estar na **lista da equipe** (`privado.conta_equipe`) e não ser a do alvo. Fora da lista, o servidor recusa (`403 sem_permissao`, `operador_id`) e nada muda. Quem executa é o autor da ocorrência, nunca o alvo. Assim o motivo de uma suspensão não some quando a conta suspensa é excluída (a retenção apaga o relato das ocorrências de autoria da conta excluída), e a exportação de dados do alvo não lhe atribui o texto interno da equipe.

**O seu id de operador**, pelo e-mail da sua conta no Frila:

```sql
select id, estado from public.usuario where email = '<o e-mail da sua conta>';
```

**Entrar na lista e sair dela só com a autorização de um sócio.** Quem está na lista também fica fora das métricas do produto.

```sql
-- entrar (só conta ativa); a segunda consulta confirma
insert into privado.conta_equipe (usuario_id)
select u.id from public.usuario u where u.id = '<uuid>' and u.estado = 'ativa'
on conflict do nothing;
select usuario_id, criado_em from privado.conta_equipe where usuario_id = '<uuid>';
```

```sql
-- sair: devolve o id de quem saiu; o que a pessoa já fez continua registrado
delete from privado.conta_equipe where usuario_id = '<uuid>' returning usuario_id;
```

### 5.1. Suspender Conta
```bash
psql -v usuario_id="<uuid-do-usuario>" \
     -v motivo="Assédio verbal no turno, contra a seção 8 dos Termos de Uso." \
     -v operador_id="<uuid-do-operador>" \
     -f supabase/operacao/suspender-conta.sql
```
Assim, o comando só mostra o texto que a pessoa vai ler e não muda nada. Leia, e repita com `-v confirmo="sim"` para suspender.

**O motivo é lido pela pessoa suspensa**, no app e no arquivo de "Exportar meus dados". Escreva a regra descumprida, sem citar denúncia nem outra pessoa. O banco só reconhece a palavra: recusa todo motivo com "denúncia", "denunciou" e parecidas, com o detalhe `motivo_cita_denuncia`. Ele não reconhece nome de gente nem "queixa" ou "reclamação": isso é com quem confirma. Se a falta foi acusar alguém sem verdade, escreva "Acusação falsa contra outra pessoa".

### 5.2. Reativar Conta (Após Julgamento de Contestação)
```bash
psql -v usuario_id="<uuid-do-usuario>" \
     -v justificativa="Contestação aceita: comprovado que o profissional esteve no local e não houve recusa dolosa." \
     -v operador_id="<uuid-do-operador>" \
     -f supabase/operacao/reativar-conta.sql
```

### 5.3. Moderação de Conteúdo (Ocultar / Reexibir)
```bash
# Ocultar vaga denunciada
psql -v vaga_id="<uuid-da-vaga>" \
     -v acao="ocultar" \
     -v motivo="Observações contêm texto desrespeitoso aos candidatos." \
     -v operador_id="<uuid-do-operador>" \
     -f supabase/operacao/moderar-conteudo.sql

# Reexibir vaga corrigida
psql -v vaga_id="<uuid-da-vaga>" \
     -v acao="reexibir" \
     -v motivo="Vaga revisada e conteúdo regularizado pelo contratante." \
     -v operador_id="<uuid-do-operador>" \
     -f supabase/operacao/moderar-conteudo.sql
```

As decisões sobre a vaga e o texto dela saem no arquivo de "Exportar meus dados" de quem publicou, em frases prontas e só com o dia. O `motivo` que a equipe escreve não sai.

**Classifique toda retirada, na própria decisão.** Toda retirada nasce `pendente` e só entra no arquivo de quem publicou depois de classificada: com a regra aplicada, ou tirada do arquivo. A classificação é **de cada retirada**, e não da denúncia nem da foto: duas retiradas da mesma foto têm cada uma a sua. Retirada é o que estava no ar e saiu: foto recusada na conferência do envio não é. A decisão de `retirar` já grava a regra. Quem publicou lê a regra, e nunca o motivo marcado por quem denunciou:
```bash
./scripts/moderar.sh regra <ocorrencia devolvida pelo comando> <operador> <regra>
```
| `regra` | As Regras da Comunidade... |
|---|---|
| `conteudo_intimo` | proíbem nudez, conteúdo sexual e imagem de outra pessoa sem autorização |
| `ofensa` | proíbem ofender, ameaçar, assediar ou perseguir qualquer pessoa |
| `discriminacao` | proíbem discriminar |
| `violencia` | proíbem publicar atos de violência |
| `contato` | proíbem inserir dados de contato direto em textos livres |
| `golpe` | proíbem pedir adiantamentos, códigos, senhas ou dados bancários, ou divulgar vagas falsas |
| `dado_de_terceiro` | proíbem divulgar fotos, documentos ou dados de terceiros sem autorização |
| `termos` | (a frase da seção 8 dos Termos de Uso, quando nenhuma regra acima serve) |

`./scripts/moderar.sh retiradas` mostra o que espera: o número de cada retirada, do que se trata (texto da vaga ou vaga inteira, com função e dia; foto de perfil ou da casa) e o motivo gravado pela equipe ou pela conferência. Nada ali vem de quem denunciou, e o número é da equipe: não vai para a pessoa. `regra`, `classificar`, `corrigir-classificacao` e `tirar-do-arquivo` respondem como ficou: a retirada, a classificação e se ela entra no arquivo dos dados. Sem denúncia, ou quando há mais de uma retirada, classifique pelo número: `./scripts/moderar.sh classificar <retirada> <operador> <regra|termos|fora>`. A que retirada uma denúncia se liga fica gravado quando é certo (ao separar ou liberar, quando nasce a retirada de um caso separado, ou no primeiro comando sobre a denúncia) e não muda depois. Na denúncia de vaga que chega com mais de uma retirada no episódio, não se sabe qual é: `tirar-do-arquivo`, `regra` e `liberar` com regra recusam (`retirada_incerta`) e listam os números; `liberar` com `sem-retirada` vale e lista os que ficaram sem classificação.

**Nenhum comando fica calado.** Repetir o que já está feito responde e avisa que nada mudou. `tirar-do-arquivo` em ocorrência que não entra no arquivo é recusado (`sem_efeito`): confira o número.

**Classificação gravada não se troca** por `regra`, `classificar` nem `retirar`: o servidor recusa (`so_por_correcao`). `liberar` um caso que está separado é a exceção: a escolha vale para a retirada ligada àquela denúncia, e a anterior fica registrada, menos `crianca`. Se estiver errada: `./scripts/moderar.sh corrigir-classificacao <retirada> <operador> <regra> "<motivo>"`, que fica registrado.

**`crianca` e `termos` na mesma foto:** com `crianca` numa retirada, `termos` é recusado nas outras (`foto_com_crianca`), e o que já estava gravado como `termos` volta a `pendente`, com registro. Classifique de novo com a regra que serve.

**Denúncia e retirada** se ligam pela decisão dela ou, sem decisão, pelo episódio: a retirada entre a volta anterior e a seguinte. Na vaga, a retirada que a equipe fez entre a devolução anterior e a seguinte; se houver duas no mesmo episódio, não se sabe qual é: nenhuma se liga, e cada uma se classifica pelo número.

**"Tirar do arquivo" antes de haver retirada** deixa uma marca, que aparece em `retiradas` e vale só para a próxima retirada daquele conteúdo.

**Liberar** só vale para caso separado, ou para soltar o aviso segurado com `sem-retirada`. Nos outros, o servidor recusa (`caso_nao_separado`) e nada muda.

`termos` é uma escolha, e não o padrão: a seção 8 não fala de nudez, de dado de contato nem de crianças. O alerta `retirada_sem_classificar`, uma vez por dia, diz quantas retiradas esperam. Retirada antiga se classifica uma a uma, depois de olhar o motivo guardado no registro, nunca em lote; se ele não disser, responda a quem perguntar que não há esse detalhe, sem deduzir.

**O motivo não diz a regra?** Não deduza. Rode `./scripts/moderar.sh classificar <retirada> <operador> fora`. **`fora` não tem volta:** a retirada sai do arquivo dos dados de quem publicou, e nenhum comando a põe de volta, nem `corrigir-classificacao`.

**Prazo para classificar.** As retiradas antigas se classificam antes de ligar a função. Se sobrar alguma, em até 5 dias úteis do primeiro alerta, e **nunca depois de 15 dias corridos do pedido da pessoa** (na dúvida, conte do clique em "Exportar meus dados"). Caso separado fica fora desse prazo até ser liberado. Linha que entra tarde pode sair sem "Você pode contestar": se a pessoa não foi avisada da retirada na época, aceite a contestação.

**Quem escreve perguntando** recebe resposta em até 15 dias, com o texto geral do aviso do arquivo. O suporte não confirma denúncia nem retirada e não diz que o arquivo está completo: repete o aviso e passa o pedido à equipe.

**A regra de crianças e adolescentes** (`crianca`: "proíbem publicar qualquer conteúdo envolvendo crianças e adolescentes") tem caminho próprio. Nesse caso o arquivo nunca pode citar a seção 8.
- **Foto denunciada, com a chave ligada:** a regra entra por `retirar`, depois de `separar` e `liberar`.
- **Foto denunciada que já saiu do ar sem essa decisão:**
  1. Olhe a foto. Se há qualquer sinal de crime, ou se você ficou na dúvida, rode `separar` e pare: enquanto o caso está separado, nada vai ao arquivo. Nesse caso, quem libera depois é outra pessoa.
  2. É foto comum? Rode `./scripts/moderar.sh separar <denúncia> <operador> "<o que você viu>"` e, em seguida, `./scripts/moderar.sh liberar <denúncia> <operador> crianca "Olhei: é foto comum, sem sinal de crime"`. Liberar sem escolher é recusado (`falta_a_regra`).
  3. Se é a própria pessoa da conta que parece ter menos de 18 anos, não é esta regra: é a dos 18 anos.
- **Vaga ou texto, sem denúncia:** o servidor recusa `crianca`.
  1. Oculte com `ocultar` ou `ocultar-texto` e anote a `ocorrencia_id` da resposta. Enquanto não for classificada, a retirada não aparece no arquivo.
  2. Tire a decisão do arquivo de uma vez: `./scripts/moderar.sh tirar-do-arquivo <ocorrencia_id> <operador>`. Não há volta por aqui.
  3. Se a pessoa perguntar, quem responde é uma pessoa da equipe.

Há decisão que só uma pessoa responde. O roteiro está no documento interno.

### 5.4. Fechar Chamado Manual sem E-mail Recebido (D16, SU-RN10)
Quando o prazo de 5 dias úteis do chamado de suporte expirar e nenhum e-mail tiver sido recebido na caixa postal:
```bash
# Pelo UUID da ocorrência:
psql -v ocorrencia_id="<uuid-da-ocorrencia>" \
     -f supabase/operacao/fechar-chamado-sem-email.sql

# Ou pelo protocolo curto (8 hexadecimais):
psql -v protocolo_curto="A1B2C3D4" \
     -f supabase/operacao/fechar-chamado-sem-email.sql

# Opcionalmente, especificando outro resultado:
psql -v ocorrencia_id="<uuid-da-ocorrencia>" \
     -v resultado="atendido_por_outro_canal" \
     -f supabase/operacao/fechar-chamado-sem-email.sql
```

---

### 5.5. Suporte que fica 5 anos

O pedido de suporte feito pelo app sai 12 meses depois da resposta. Ele fica 5 anos quando está ligado a uma denúncia ou a um pedido da pessoa sobre os dados dela. O que é do mesmo turno de uma denúncia, o servidor reconhece sozinho. Os outros, marque ao responder:
```bash
psql -v ocorrencia_id="<uuid-da-ocorrencia>" -v motivo="pedido_de_dados" -v operador_id="<uuid-do-operador>" <<'SQL'
select privado.operacao_marcar_suporte(:'ocorrencia_id'::uuid, :'motivo', :'operador_id'::uuid);
select ocorrencia_id, motivo, to_char(marcada_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI') as marcada_em
  from privado.suporte_guarda_longa where ocorrencia_id = :'ocorrencia_id'::uuid;
SQL
```
O `motivo` é `denuncia` ou `pedido_de_dados`.

**Pedido aberto de quem excluiu a conta.** O texto sai 15 dias depois da exclusão. Até lá, o pedido aparece em `privado.suporte_de_conta_excluida()`, na checagem diária e num alerta por dia (`suporte_de_conta_excluida`). Pode ser relato de risco ou pedido sobre os dados: leia, responda e marque enquanto há texto. Quando o texto sai, a rotina encerra o pedido com o resultado "Encerrado sem resposta: conta excluída", e o prazo conta daí. O que está preso por apuração ou ordem continua aberto. Denúncia e contestação nunca se encerram sozinhas.

**Esse pedido não foi respondido.** Quem contar atendimentos deixa de fora as linhas com esse resultado (`privado.resultado_sem_resposta()`).

### 5.6. Ver o que a rotina diária vai apagar

A lista é a mesma que a rotina usa. Só lê:
```sql
select classe, presa_por, count(*), min(vence_em) as vence_desde from privado.ocorrencias_vencidas() group by 1, 2 order by 1, 2;
```
Sai o que tem `presa_por` vazio ou `sai_com_a_suspensao` (a reativação, que sai na mesma rodada da suspensão dela). O resto está vencido e fica: `apuracao`, `ordem`, `sem_guarda`, `citada` (outro registro ainda aponta para ela, como a vaga oculta) ou `suspensao_guardada`. A linha `citada` pode sair no mesmo dia: a limpeza das vagas roda antes, e, quando a vaga dela é limpa, nada mais aponta para o registro. Uma ordem sobre a casa ou a vaga também aparece como `ordem` nos registros do turno e da chamada, mesmo depois que eles saem.

Se `ligacoes_das_ocorrencias` aparecer em `falhas`, as limpezas de chamadas, turnos e vagas não rodaram naquele dia e também aparecem ali. Elas voltam sozinhas quando o passo passar.

**Antes de publicar a rotina no real:** na mesma transação da migração e antes do commit, essa lista tem de vir vazia. Se vier uma linha, volte atrás e leia.

Pedido sem resposta de conta aberta, suspensão em vigor e denúncia aberta não têm data e nunca saem: responder e encerrar é o que faz o prazo correr. O registro que não se encaixa em nenhum tipo também nunca sai; a rotina conta esses em `sem_prazo`.

## 6. Retenção de Dados e Prática de Apagar E-mails (LGPD)

O Frila opera sob o princípio da necessidade e minimização de dados (LGPD art. 6º, III; art. 18; RN15, RF25, D9, SU-RN11):

1. **Privacidade por Desenho (Privacy by Design):**
   - O banco de dados do Frila **não armazena o corpo dos e-mails de suporte, nem textos livres ou anexos**.
   - Na tabela `public.ocorrencia`, residem exclusivamente dados estruturados: categoria (`motivo`), identificador do turno (`turno_id`), autor (`autor_id`), origem (`app`), datas de SLA e resultado objetivo. O campo `relato` é mantido nulo.
2. **Prática Obrigatória de Expulgo na Caixa de E-mail (D9, SU-RN11):**
   - O texto livre e eventuais anexos (comprovantes, mensagens, fotos) permanecem estritamente na caixa `suporte@frilabr.com`.
   - **Ao concluir e fechar o chamado no banco:** O operador responsável deve **apagar o e-mail e o histórico da conversa da caixa postal**, esvaziando inclusive a pasta de Itens Excluídos / Lixeira. O histórico auditável da tratativa permanece preservado no banco através do registro da ocorrência com `resolvido_em` e `resultado`.
   - É expressamente vedado manter acervo de e-mails antigos arquivados na caixa de entrada sem justificativa legal ativa.
3. **Direito do Titular à Exclusão de Conta (RF25, LGPD art. 18, VI):**
   - Quando um usuário solicita exclusão de conta via app (`excluir_conta`), o banco executa a anonimização cadastral imediata e aplica a rotina de retenção de até 15 dias.
   - Como a caixa de e-mail é externa ao banco de dados, a Equipe Frila deve verificar periodicamente e purgar em definitivo da caixa `suporte@frilabr.com` qualquer mensagem ou histórico vinculado à conta excluída ou aos seus protocolos.
4. **Segurança Operacional:**
   - O acesso à caixa `suporte@frilabr.com` é restrito a operadores autorizados, com autenticação em dois fatores (2FA/MFA) habilitada obrigatoriamente.
   - É terminantemente proibido encaminhar mensagens de suporte contendo relatos ou dados de usuários para e-mails pessoais.

### 6.1. Guarda da apuração: quem opera

- **Declare as suas contas pessoais.** Quem opera a guarda informa aos sócios todas as contas que tem no Frila, além da conta de equipe, e as casas de que participa. O banco compara só o código do operador: caso ou ordem que alcance uma conta pessoal sua fica com outra pessoa da equipe, desde o início.
- Quem tem relação com o caso ou com a ordem não lê a guarda, não diz de que vaga a denúncia trata, não marca nem encerra a ordem, e não vê o caso na lista.
- **Quem aplicou uma suspensão não marca nem encerra ordem sobre ela.** Marca outra pessoa da equipe, ou a ordem vai sobre a conta (`conta`), e aí ela segura TODOS os registros da pessoa, e não só a suspensão.
- **A conferência semanal é feita por duas pessoas, cada uma com a sua conta de equipe**, e sem falhar semana: o vigia avisa (`conferencia_da_guarda_atrasada`) quando há caso aberto e passam mais de 10 dias desde a última conferência (ou desde a chegada do caso aberto mais antigo, se ela for mais recente). Cada uma confere só o que pode ver.
- **Os alertas da guarda vão para quem não confere sozinho.** O alerta `caso_guarda_sem_conferencia` é, por natureza, o aviso de que existe um caso escondido de quem conferiu; se a única pessoa que confere também lê a caixa dos alertas, ela deduz que o caso é dela. Por isso a conferência é de duas pessoas e os alertas da guarda (`caso_guarda_sem_conferencia`, `conferencia_da_guarda_atrasada`, `guarda_pendente_antiga`) são lidos por alguém que não seja o único conferente.
- `pendentes_antigas` maior que zero: há texto esperando cópia há mais de 3 dias. Siga o alerta `guarda_pendente_antiga` em `docs/RUNBOOK-INCIDENTES.md`. Nada se apaga sozinho.

---

## 7. Modelos Oficiais de Resposta por E-mail

Ao responder às partes, use exclusivamente os modelos abaixo adaptando os campos entre colchetes. Mantenha tom formal, transparente e acolhedor.

### Modelo A: Suspensão de Conta (Notificação ao Usuário Suspenso)
```
Assunto: [Frila] Notificação importante sobre sua conta

Olá, [Nome do Usuário].

Informamos que sua conta na plataforma Frila foi suspensa temporariamente com base nos Termos de Uso e nas Diretrizes da Comunidade (RN13).

Motivo do registro: [Descrição objetiva e sem termos acusatórios da ocorrência].

Turnos futuros que estavam confirmados foram cancelados para resguardar as partes envolvidas.

Caso você discorde desta decisão, é possível apresentar contestação formal em até 5 dias úteis respondendo a este e-mail ou diretamente pela tela do aplicativo, anexando eventuais esclarecimentos ou comprovantes.

Atenciosamente,
Equipe Frila
```

### Modelo B: Contestação Acolhida (Reativação de Conta)
```
Assunto: [Frila] Decisão sobre sua contestação: conta reativada

Olá, [Nome do Usuário].

A Equipe Frila analisou os esclarecimentos e comprovantes enviados referentes à contestação do protocolo [Protocolo/ID].

Concluímos pela reativação imediata da sua conta. Você já pode acessar o aplicativo e participar das oportunidades normalmente.

Agradecemos a colaboração e contamos com você para manter nossa comunidade segura.

Atenciosamente,
Equipe Frila
```

### Modelo C: Moderação de Vaga (Diretriz 1.2)
```
Assunto: [Frila] Aviso sobre vaga publicada

Olá, [Nome do Contratante].

Identificamos que a vaga "[Função] - [Local]" publicada recentemente continha termos ou instruções em desacordo com as Diretrizes da Comunidade (Diretriz 1.2 da App Store).

Para manter a conformidade do ambiente, a vaga foi cancelada e os candidatos notificados.

Você pode cadastrar uma nova vaga a qualquer momento observando o padrão de comunicação e as orientações do aplicativo.

Atenciosamente,
Equipe Frila
```

### Modelo D: Atendimento a Solicitação de Dados Pessoais (LGPD art. 18 / RF25)

Passo a passo do atendimento: [`canal-do-titular.md`](canal-do-titular.md).

Responda na mesma conversa do pedido (o assunto começa com "Re:" e repete o do pedido). **Como enviar a resposta:** só pelo Gmail na web da caixa do `suporte@` (o "Enviar como" usa o Resend) ou direto pelo SMTP do Resend. Nunca por script no SMTP do próprio Gmail: a mensagem sai pelos servidores do Google, sem a assinatura do frilabr.com, e chega com `dmarc=fail` (medido em 17/11/2026; com o DMARC em quarantine, vai para o spam).

```
Assunto: Re: [ASSUNTO DO PEDIDO] · protocolo [PROTOCOLO]

Olá, [primeiro nome].

Recebemos em [DATA DO PEDIDO] o seu pedido de [acesso / correção / exclusão / informação] dos seus dados pessoais no Frila (LGPD, art. 18). [UMA DAS RESPOSTAS ABAIXO]

— Acesso: segue em anexo o arquivo com os dados ligados à sua conta, no mesmo formato da opção "Perfil → Exportar meus dados" do app. Ele mostra o que guardamos, para que usamos cada dado e por quanto tempo, como está na nossa Política de Privacidade (frilabr.com/privacidade).
— Mais do que o arquivo traz: as decisões que atingiram a sua conta ou o seu conteúdo são estas: [LISTA, OU "nenhuma"]. Para proteger outras pessoas, não informamos, em nenhum caso, se houve denúncia nem quem denunciou. Se não concordar com uma decisão, você pode contestar por aqui. Você também pode reclamar à ANPD.
— Correção: corrigimos [DADO] para [VALOR NOVO]. A mudança já aparece no app.
— Exclusão: encerramos a sua conta em [DATA]. O acesso acabou na hora; o seu nome e e-mail foram apagados, e o restante sai depois de 15 dias, na limpeza diária seguinte, menos o que a lei manda guardar, como explica a seção 6 da Política. As avaliações e os turnos ficam sem o seu nome, para não prejudicar a outra parte.
— Informação: [RESPOSTA OBJETIVA].

Para proteger os seus dados, só respondemos ao e-mail cadastrado na conta. Se você não fez este pedido, responda a este e-mail.

Se tiver qualquer outra dúvida sobre os seus dados, é só responder. Você também pode peticionar à Autoridade Nacional de Proteção de Dados (ANPD).

Atenciosamente,
Equipe Frila
suporte@frilabr.com
```

### Modelo E: Resposta a Suporte de Turno (`suporte@frilabr.com`)
```
Assunto: Re: [Frila Suporte #[Protocolo Curto]]

Olá, [Nome do Usuário].

Recebemos seu pedido de suporte referente ao turno [Data/Função] sob o protocolo #[Protocolo Curto].

[Esclarecimento objetivo ou providência adotada pela Equipe Frila em relação à categoria reportada: endereço, atraso, conduta, segurança ou dúvidas gerais].

Ressaltamos que os registros operacionais do turno foram atualizados conforme as diretrizes da plataforma. Se precisar de novos esclarecimentos, basta responder a este e-mail mantendo o protocolo no assunto.

Atenciosamente,
Equipe Frila
suporte@frilabr.com
```
