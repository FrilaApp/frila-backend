-- Contrato 0.2.122 (issue #396, Fase 2): o Frila não troca contato entre as partes.
--
-- Decisão de produto de 04/11/2026 (Fabrício e Cauê), anunciada na 0.2.49. A partir daqui nenhuma resposta
-- traz o contato da outra parte:
--
--   contato_do_turno                  410 contato_descontinuado, sem ler turno nem a outra conta
--                                     (sem token, conta encerrada ou anonimizada: 401)
--   candidatar, escolher_candidato    'contato' = null (a chave fica)
--   privado.turno_em_json             'contato_visivel_ate' = null (a chave fica); vale para meus_turnos
--                                     e para a exportação dos próprios dados
--
-- Os corpos partem da última definição de cada função (20261107300000, 20261015150000 e 20261127072000) e
-- mudam só as linhas do contato. `privado.contato_do_estabelecimento` e `privado.contato_do_profissional`
-- ficam no banco, sem quem as chame. Nada se apaga: nenhum dado é alterado.

-- ── 1. contato_do_turno ───────────────────────────────────────────────────────
--
-- `default null`: sem ele, a chamada sem `turno_id` parava no PostgREST (404 PGRST202) em vez de receber o 410.

create or replace function public.contato_do_turno(turno_id uuid default null)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- Só a própria conta é lida, e só para o 401 de conta encerrada ou anonimizada (RF25). Não usa
  -- `privado.exigir_conta_ativa()`: ela daria 403 à conta suspensa, e aqui a suspensa recebe o mesmo 410.
  if not exists (select 1 from public.usuario u
                  where u.id = v_uid and u.estado <> 'anonimizada') then
    perform public.erro(401, 'nao_autenticado');
  end if;

  -- Nem o turno nem a outra conta são lidos: a resposta é a mesma para qualquer `turno_id`, que é ignorado. O
  -- `perform` só o referencia, para o lint do plpgsql não acusar parâmetro sem uso.
  perform contato_do_turno.turno_id;
  perform public.erro(410, 'contato_descontinuado');
  return null;
end $$;

comment on function public.contato_do_turno(uuid) is
  'DESATIVADA na 0.2.122 (decisão de produto de 04/11/2026, issue #396): o Frila não troca contato entre as partes. Toda chamada autenticada, de conta ativa ou suspensa, recebe 410 contato_descontinuado, sem ler o turno nem a outra conta. Sem token, conta encerrada ou anonimizada: 401 nao_autenticado. Fica publicada para os apps já instalados.';

revoke execute on function public.contato_do_turno(uuid) from public, anon;
grant execute on function public.contato_do_turno(uuid) to authenticated;

-- ── 2. candidatar ─────────────────────────────────────────────────────────────

create or replace function public.candidatar(vaga_id uuid)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid   uuid := (select auth.uid());
  v_prof  uuid;
  v_agora timestamptz;
  v       public.vaga%rowtype;
  v_pos   uuid;
  v_turno uuid;
  v_cand  uuid;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('profissional');

  if candidatar.vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;

  -- RN13. A conta suspensa continua enxergando a lista, e é recusada aqui: a recusa
  -- tem motivo em `details` para a tela poder explicar em vez de só negar.
  if exists (select 1 from public.usuario u
              where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(422, 'inelegivel', 'perfil_suspenso');
  end if;

  select p.id into v_prof from public.profissional p where p.usuario_id = v_uid;
  if v_prof is null then
    -- Sem perfil não há função cadastrada, e sem função nenhuma vaga serve. O código é
    -- o mesmo da função incompatível de propósito: para o profissional, os dois casos
    -- terminam na mesma tela — a de completar o perfil.
    perform public.erro(422, 'inelegivel', 'funcao_incompativel');
  end if;

  perform privado.travar_candidatura(candidatar.vaga_id, v_prof);

  select * into v from public.vaga g where g.id = candidatar.vaga_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Vaga direta (0.2.55): ninguém se candidata, nem o profissional chamado; o aceite é só
  -- por responder_chamada (RN28). O mesmo 404 de vaga inexistente.
  if v.origem = 'chamada_direta' then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- O mesmo 404 das leituras, e pelo mesmo motivo: um 403 confirmaria que a vaga
  -- existe a quem bloqueou a casa ou a quem está do outro lado da demonstração.
  if privado.bloqueado_com_estabelecimento(v_uid, v.estabelecimento_id)
     or not exists (select 1 from public.usuario u
                     where u.id = v.publicado_por
                       and u.demonstracao = privado.conta_de_demonstracao()) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Idempotência pela chave natural (vaga, profissional). A rede cai depois do commit
  -- e o app reenvia: a segunda chamada devolve o mesmo turno em vez de tomar uma
  -- segunda posição. Vem **antes** da conferência de estado da vaga, senão o reenvio
  -- que chega depois de a vaga encher receberia `vaga_encerrada` em vez do próprio
  -- resultado.
  select p.id into v_pos
    from public.posicao p
   where p.vaga_id = candidatar.vaga_id
     and p.profissional_id = v_prof
     and p.estado in ('confirmada', 'cumprida');
  if found then
    select t.id into v_turno from public.turno t where t.posicao_id = v_pos;
    select c.id into v_cand from public.candidatura c
     where c.posicao_id = v_pos and c.profissional_id = v_prof;
    return jsonb_build_object(
      'estado',         'confirmada',
      'candidatura_id', v_cand,
      'posicao_id',     v_pos,
      'turno_id',       v_turno,
      'contato',        null);
  end if;

  -- Ocultada pela Equipe Frila: o mesmo 404 das leituras. Depois da idempotência, para o
  -- reenvio de quem já confirmou devolver o próprio turno.
  if privado.vaga_oculta(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  v_agora := privado.agora();

  -- Dois 409 diferentes, e a diferença importa para a tela. `vaga_encerrada` é "esta
  -- vaga não existe mais"; `posicao_ja_preenchida` é "alguém chegou antes", que o
  -- produto trata como funcionamento normal — "que pena, foi rápido". Vaga
  -- **preenchida** é o segundo caso, e não o primeiro: ela fechou porque encheu.
  if v.estado = 'preenchida' then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;

  if v.estado <> 'publicada' then
    perform public.erro(409, 'vaga_encerrada');
  end if;

  -- Início já passado conta como encerrada: candidatar-se a um turno que começou não é
  -- corrida perdida, é vaga que não existe mais. A exceção da 0.2.19 é da **posição**: a
  -- reaberta por atraso aceita candidato até 1 h antes do fim (8zLfn0mt, item 5). Sem
  -- nenhuma dessas dentro do prazo, a vaga está encerrada; havendo, perder a corrida por
  -- ela é `posicao_ja_preenchida`, lá embaixo, como antes do início.
  if v.inicio_em <= v_agora
     and not exists (select 1 from public.posicao x
                      where x.vaga_id = candidatar.vaga_id
                        and privado.posicao_candidatavel(x.*, v_agora)) then
    perform public.erro(409, 'vaga_encerrada');
  end if;

  -- RN05: a função é o primeiro critério de elegibilidade, e o único que o profissional
  -- controla. Distância e disponibilidade valem para a **notificação** (B07), não para
  -- a candidatura: quem viu a vaga e quer o turno pode aceitá-lo.
  if not exists (select 1 from public.profissional_funcao pf
                  where pf.profissional_id = v_prof and pf.funcao_id = v.funcao_id) then
    perform public.erro(422, 'inelegivel', 'funcao_incompativel');
  end if;

  -- Modo seleção (contrato 0.2.24): a candidatura fica pendente até a casa escolher, e a
  -- posição só é decidida na escolha. Nada de RN19 aqui — é `escolher_candidato` quem
  -- confirma, com a mesma escrita condicional.
  if v.modo = 'selecao' then
    return privado.candidatar_na_selecao(v, v_prof, v_agora);
  end if;

  -- ── RN19: a confirmação ─────────────────────────────────────────────────────
  --
  -- `SKIP LOCKED` é o que separa vinte candidatos disputando a mesma linha de vinte
  -- candidatos pegando linhas diferentes. Sem ele, dezenove esperariam o commit do
  -- primeiro para só então descobrir que perderam.
  begin
    update public.posicao p
       set estado = 'confirmada',
           profissional_id = v_prof,
           confirmado_em = v_agora
     where p.id = (select x.id from public.posicao x
                    where x.vaga_id = candidatar.vaga_id
                      and privado.posicao_candidatavel(x.*, v_agora)
                    order by x.id
                    for update skip locked
                    limit 1)
    returning p.id into v_pos;
  exception
    when exclusion_violation then
      -- RN21, pelo `EXCLUDE USING gist` de `posicao`. A recusa sai com o código do
      -- contrato em vez do 23P01 cru, que o app não sabe ler.
      perform public.erro(422, 'inelegivel', 'turno_sobreposto');
  end;

  if v_pos is null then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;

  insert into public.candidatura (posicao_id, profissional_id, estado)
  values (v_pos, v_prof, 'aceita')
  on conflict (posicao_id, profissional_id)
    do update set estado = 'aceita'
  returning id into v_cand;

  -- RN11: o valor viaja para o turno. Se a casa republicar com outro valor, o turno
  -- executado continua dizendo quanto foi combinado — registro que muda sozinho não
  -- vale nada.
  insert into public.turno (posicao_id, valor_acordado_centavos)
  values (v_pos, v.valor_centavos)
  returning id into v_turno;

  -- A vaga fecha quando não sobra posição aberta. O `for update` na linha da vaga não é
  -- zelo: sem ele, as duas últimas confirmações simultâneas contam as posições abertas
  -- cada uma no próprio snapshot, nenhuma enxerga a escrita da outra, e a vaga fica
  -- `publicada` com zero posições livres. Medido na CI em 24/09, com vinte conexões —
  -- a máquina de desenvolvimento não reproduzia, porque o intervalo entre os dois
  -- commits era grande demais.
  --
  -- A ordem de aquisição é sempre posição e depois vaga, em todas as transações, o que
  -- mantém o caminho livre de impasse. O `skip locked` continua fazendo o seu trabalho
  -- antes disto: a serialização é só do fechamento, não da disputa.
  perform 1 from public.vaga g where g.id = candidatar.vaga_id for update;

  if not exists (select 1 from public.posicao p
                  where p.vaga_id = candidatar.vaga_id and p.estado = 'aberta') then
    update public.vaga g set estado = 'preenchida'
     where g.id = candidatar.vaga_id and g.estado = 'publicada';
  end if;

  -- RF10: a confirmação avisa o profissional e cada membro da casa. Só chega aqui a
  -- candidatura que de fato confirmou: o reenvio devolveu o turno lá em cima, antes de
  -- qualquer escrita, e por isso não enfileira aviso de novo.
  perform privado.notificar(v_uid, 'confirmacao', v_turno,
    jsonb_build_object('turno_id', v_turno, 'vaga_id', candidatar.vaga_id));
  perform privado.notificar_membros(v.estabelecimento_id, 'confirmacao', v_turno,
    jsonb_build_object('turno_id', v_turno, 'vaga_id', candidatar.vaga_id));

  return jsonb_build_object(
    'estado',         'confirmada',
    'candidatura_id', v_cand,
    'posicao_id',     v_pos,
    'turno_id',       v_turno,
    'contato',        null);
end $$;

revoke execute on function public.candidatar(uuid) from public, anon;
grant execute on function public.candidatar(uuid) to authenticated;

-- ── 3. escolher_candidato ─────────────────────────────────────────────────────

create or replace function public.escolher_candidato(candidatura_id uuid)
returns jsonb
language plpgsql
security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid     uuid := (select auth.uid());
  v_vaga_id uuid;
  v_agora   timestamptz;
  v         public.vaga%rowtype;
  c         public.candidatura%rowtype;
  v_pos     uuid;
  v_turno   uuid;
  v_outra   record;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('contratante');

  if exists (select 1 from public.usuario u
              where u.id = v_uid and u.estado = 'suspensa') then
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  if escolher_candidato.candidatura_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'candidatura_id');
  end if;

  -- Candidatura que não existe e candidatura de outra casa respondem igual, como em
  -- `publicar_vaga`: um código diferente confirmaria a quem não é da casa que o id existe.
  -- Bloqueio mútuo responde com o mesmo código sem revelar o bloqueio (achado 1, RF26, RN10).
  select x.vaga_id into v_vaga_id
    from public.candidatura k
    join public.posicao x on x.id = k.posicao_id
   where k.id = escolher_candidato.candidatura_id;

  if v_vaga_id is null
     or not privado.eh_membro(privado.estabelecimento_da_vaga(v_vaga_id)) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- A vaga antes de qualquer posição (CPD2c74A). É esta trava que serializa duas
  -- escolhas para a mesma vaga: a segunda espera o commit da primeira e relê tudo.
  select * into v from public.vaga g where g.id = v_vaga_id for update;
  select * into c from public.candidatura k
   where k.id = escolher_candidato.candidatura_id for update;

  if c.id is null
     or privado.bloqueado_com_estabelecimento(
          privado.usuario_do_profissional(c.profissional_id),
          v.estabelecimento_id) then
    perform public.erro(403, 'sem_permissao');
  end if;

  -- A ordem das recusas é a da tela. A escolhida é `candidatura_indisponivel`. Com a vaga
  -- cheia, `posicao_ja_preenchida` vem antes do estado da candidatura: na corrida de duas
  -- escolhas, a que perde encontra a própria candidatura já recusada pela que ganhou, e o
  -- que a casa precisa ouvir é que a posição foi preenchida (RN19).
  if v.modo <> 'selecao' or c.estado = 'aceita' then
    perform public.erro(409, 'candidatura_indisponivel');
  end if;

  -- Ocultada pela moderação da Equipe Frila (contrato 0.2.23): a escolha é recusada e a
  -- candidatura segue pendente; volta a valer se a Equipe reexibir a vaga.
  if privado.vaga_oculta(v.id) then
    perform public.erro(422, 'vaga_oculta');
  end if;

  v_agora := privado.agora();

  if v.estado = 'preenchida' then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;
  if v.estado <> 'publicada' or v_agora >= v.inicio_em - interval '24 hours' then
    perform public.erro(409, 'vaga_encerrada');
  end if;
  if c.estado <> 'pendente' then
    perform public.erro(409, 'candidatura_indisponivel');
  end if;

  -- RN13: suspenso depois de se candidatar não assume turno, como em `candidatar`.
  if exists (select 1 from public.profissional p
               join public.usuario u on u.id = p.usuario_id
              where p.id = c.profissional_id and u.estado <> 'ativa') then
    perform public.erro(422, 'inelegivel', 'perfil_suspenso');
  end if;

  -- RN19: a mesma escrita condicional do modo urgência. RN21 pelo `EXCLUDE` de `posicao`.
  begin
    update public.posicao p
       set estado = 'confirmada',
           profissional_id = c.profissional_id,
           confirmado_em = v_agora
     where p.id = (select x.id from public.posicao x
                    where x.vaga_id = v.id and x.estado = 'aberta'
                    order by x.id
                    for update
                    limit 1)
    returning p.id into v_pos;
  exception
    when exclusion_violation then
      perform public.erro(422, 'inelegivel', 'turno_sobreposto');
  end;

  if v_pos is null then
    perform public.erro(409, 'posicao_ja_preenchida');
  end if;

  -- A candidatura vai para a posição que de fato confirmou.
  update public.candidatura k
     set estado = 'aceita', posicao_id = v_pos
   where k.id = c.id;

  insert into public.turno (posicao_id, valor_acordado_centavos)
  values (v_pos, v.valor_centavos)
  returning id into v_turno;

  -- A última posição escolhida fecha a vaga e libera quem sobrou, com aviso.
  if not exists (select 1 from public.posicao p
                  where p.vaga_id = v.id and p.estado = 'aberta') then
    update public.vaga g set estado = 'preenchida' where g.id = v.id;

    for v_outra in
      select k.id, pr.usuario_id
        from public.candidatura k
        join public.posicao x      on x.id = k.posicao_id
        join public.profissional pr on pr.id = k.profissional_id
       where x.vaga_id = v.id and k.estado = 'pendente'
    loop
      update public.candidatura k set estado = 'recusada' where k.id = v_outra.id;
      perform privado.notificar(v_outra.usuario_id, 'candidatura_recusada', v.id,
        jsonb_build_object('vaga_id', v.id));
    end loop;
  end if;

  -- RF10: o escolhido é avisado. A casa não: foi ela quem escolheu.
  perform privado.notificar(privado.usuario_do_profissional(c.profissional_id),
    'confirmacao', v_turno, jsonb_build_object('turno_id', v_turno, 'vaga_id', v.id));

  return jsonb_build_object(
    'estado',     'confirmada',
    'posicao_id', v_pos,
    'turno_id',   v_turno,
    'contato',    null);
end $$;

revoke execute on function public.escolher_candidato(uuid) from public, anon;
grant  execute on function public.escolher_candidato(uuid) to authenticated;

-- ── 4. privado.turno_em_json ──────────────────────────────────────────────────

create or replace function privado.turno_em_json(turno uuid, autor uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id',         t.id,
    'posicao_id', t.posicao_id,
    'confirmado_em', p.confirmado_em,
    'vaga', jsonb_build_object(
      'id',                    v.id,
      'origem',                v.origem,
      'funcao',                f.nome,
      'local',                 v.local,
      'regiao_administrativa', v.regiao_administrativa,
      'ponto',                 case
                                 -- 1. Membro do estabelecimento da vaga: lê coordenadas da própria casa
                                 when exists (
                                   select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v.estabelecimento_id
                                      and m.usuario_id = autor
                                 )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 2. Profissional alocado no turno:
                                 --    - Visível enquanto confirmado (futuro / em andamento, LGPD art. 7º, V)
                                 --    - Visível se cumprido e presença verificada (LGPD art. 7º, VI)
                                 when privado.usuario_do_profissional(p.profissional_id) = autor
                                   and (
                                     p.estado = 'confirmada'
                                     or (p.estado = 'cumprida' and t.verificacao = 'verificado')
                                   )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 3. Nos demais casos (cancelado, não verificado, ou terceiros): nulo (LGPD art. 6º, III)
                                 else null
                               end,
      'inicio_em',             v.inicio_em,
      'fim_em',                v.fim_em,
      'valor_centavos',        v.valor_centavos),
    'contraparte', case
      when privado.usuario_do_profissional(p.profissional_id) = autor
        then privado.estabelecimento_publico(v.estabelecimento_id)
        -- 0.2.89: o nome segue o leitor (`autor`), não `auth.uid()`. A exportação (`privado.meus_dados`) roda pelo
        -- service_role, sem JWT; sem isto o nome saía curto ("Maria L.") para o contratante com turno (#519).
        else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object('nome', privado.nome_do_profissional_para(p.profissional_id, autor)) end,
    'contato_visivel_ate',     null,
    'a_caminho_em',            t.a_caminho_em,
    'checkin_em',              t.checkin_em,
    'checkin_tipo',            t.checkin_tipo,
    'checkin_distancia_m',     t.checkin_distancia_m,
    'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkout_em',             t.checkout_em,
    'checkout_distancia_m',    t.checkout_distancia_m,
    'verificacao',             t.verificacao,
    'valor_acordado_centavos', t.valor_acordado_centavos,
    'pode_avaliar',            privado.pode_avaliar(t.id, autor),
    'estado',                  p.estado,
    'avaliacao',               (
      select jsonb_build_object(
        'turno_id',  a.turno_id,
        'resposta',  a.resposta,
        'criada_em', a.criada_em
      )
      from public.avaliacao a
      where a.turno_id = t.id
        and a.alvo_tipo = case
          when privado.usuario_do_profissional(p.profissional_id) = autor then 'estabelecimento'
          else 'profissional'
        end
    ),
    'cancelamento',            case
                                 when p.estado = 'cancelada'
                                   then privado.cancelamento_do_turno(p.id)
                                 else null
                               end)
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where t.id = turno
$$;

revoke execute on function privado.turno_em_json(uuid, uuid) from public, anon, authenticated;
grant execute on function privado.turno_em_json(uuid, uuid) to service_role;

-- ── 5. Comentários de catálogo ────────────────────────────────────────────────

comment on function public.meus_turnos(timestamptz, timestamptz, uuid) is
  'Turnos do chamador como profissional, ou da casa quando vem estabelecimento_id (RF13, UC13, Cartão 72, contrato 0.2.47). vaga.ponto exposto sob regras de visibilidade. Sem telefone e sem contato de ninguém: contato_visivel_ate vem null (0.2.122).';

comment on function privado.contato_do_estabelecimento(uuid) is
  'Sem uso desde a 0.2.122: o Frila não troca contato entre as partes e nenhuma resposta chama esta função. Montava o contato da casa (RN10).';

comment on function privado.contato_do_profissional(uuid) is
  'Sem uso desde a 0.2.122: o Frila não troca contato entre as partes e nenhuma resposta chama esta função. Montava o contato do profissional confirmado (RN10).';
