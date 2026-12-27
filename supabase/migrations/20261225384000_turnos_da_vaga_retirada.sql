-- O que acontece com os turnos quando o texto de uma vaga é retirado.
-- · Problema no endereço: o turno que ainda não começou, na vaga e nas cópias, é cancelado, sem reabrir a posição e sem
--   falta para ninguém. O motivo gravado é próprio e aparece aos dois lados como "outro".
-- · Turno em andamento continua, e o de quem já marcou a chegada também. Sem problema no endereço, ou em caso separado, nada é cancelado. A resposta da decisão
--   diz à equipe quantos turnos há.
-- · Na fila, o caso com turno que começa antes do prazo mostra o horário.
-- Rollback: recriar os três remendos de aplicar_decisao, dados_do_email_da_decisao e das listas de motivo sem as linhas novas;
-- apagar privado.turnos_da_vaga_retirada, privado.turno_antes_da_decisao e a coluna turnos_cancelados.

alter table privado.conteudo_escondido add column turnos_cancelados integer;
comment on column privado.conteudo_escondido.turnos_cancelados is
  'Quantos turnos a retirada do texto da vaga cancelou. O e-mail da decisão a quem publicou diz que houve cancelamento.';

-- ── 1. Os turnos da vaga retirada ──────────────────────────────────────────
-- Devolve o que a decisão fez com os turnos, ou {} quando não há turno a dizer. Roda dentro da decisão, e por isso também
-- dentro da prévia, que desfaz tudo: quem decide lê as contagens antes de confirmar.
create function privado.turnos_da_vaga_retirada(p_escondido uuid, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  c_motivo     constant text := 'vaga retirada pela equipe';
  v_e          privado.conteudo_escondido%rowtype;
  v_agora      timestamptz := privado.agora();
  v_vagas      uuid[];
  v_recolhidas uuid[];
  v_fechadas   uuid[];
  v_chegaram   uuid[];
  v_pos        record;
  v_cand       record;
  v_casa       record;
  v_a_comecar  integer;
  v_andamento  integer;
  v_canceladas uuid[] := array[]::uuid[];
  v_cancelados integer;
  v_separado   boolean;
  v_cancela    boolean;
  v_o_que      text[] := array[]::text[];
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if v_e.conteudo is distinct from 'texto_vaga' or v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then
    return '{}'::jsonb;
  end if;
  v_vagas := array(select x.v from privado.vagas_do_registro(p_escondido) x (v));
  -- Em caso separado ninguém é avisado sem a equipe decidir: um cancelamento contaria o caso antes da hora.
  v_separado := coalesce(current_setting('privado.guarda_menor', true), '') = 'on' or privado.conteudo_separado(p_escondido);
  v_cancela := not v_separado and v_e.endereco_no_problema is not false;

  -- A vaga, a posição e o turno, nesta ordem e por id. A chegada é lida com o turno travado: a que está sendo marcada
  -- agora espera ou é vista.
  perform 1 from public.vaga g where g.id = any (v_vagas) order by g.id for no key update;
  perform 1 from public.posicao p
    where p.vaga_id = any (v_vagas) and p.estado = 'confirmada' and p.fim_em > v_agora order by p.id for no key update;
  perform 1 from public.turno t
    where t.posicao_id in (select p.id from public.posicao p
                            where p.vaga_id = any (v_vagas) and p.estado = 'confirmada' and p.fim_em > v_agora)
    order by t.id for update;

  -- Quem já chegou antes da hora conta como turno em andamento.
  v_chegaram := array(
    select p.id from public.posicao p join public.turno t on t.posicao_id = p.id
     where p.vaga_id = any (v_vagas) and p.estado = 'confirmada' and p.inicio_em > v_agora
       and (t.checkin_em is not null or t.checkout_em is not null or t.verificacao = 'verificado'));

  select count(*) filter (where p.inicio_em > v_agora and p.id <> all (v_chegaram)),
         count(*) filter (where p.fim_em > v_agora and (p.inicio_em <= v_agora or p.id = any (v_chegaram)))
    into v_a_comecar, v_andamento
    from public.posicao p
   where p.vaga_id = any (v_vagas) and p.estado = 'confirmada';

  if v_cancela then
    perform set_config('frila.autor_da_exclusao', p_operador::text, true);
    -- Vagas que ainda não começaram: fecham os lugares vazios e as candidaturas. Sai a que não tem ninguém que já chegou.
    v_fechadas := array(select g.id from public.vaga g
                         where g.id = any (v_vagas) and g.inicio_em > v_agora and g.estado in ('publicada', 'preenchida')
                         order by g.id);
    v_recolhidas := array(select x from unnest(v_fechadas) x
                           where not exists (select 1 from public.posicao p where p.vaga_id = x and p.id = any (v_chegaram)));

    for v_pos in
      select p.id from public.posicao p
       where p.vaga_id = any (v_vagas) and p.estado = 'confirmada' and p.inicio_em > v_agora and p.id <> all (v_chegaram)
       order by p.id
    loop
      -- Avisa o profissional. Sem reabrir, e sem falta: quem cancela não é ele.
      if privado.cancelar_uma_posicao(v_pos.id, p_operador, c_motivo, false) is not null then
        v_canceladas := v_canceladas || v_pos.id;
      end if;
    end loop;

    -- A casa recebe um aviso por horário: duas posições do mesmo horário não viram dois avisos iguais.
    for v_casa in
      select distinct on (g.estabelecimento_id, p.inicio_em) g.estabelecimento_id, p.id as posicao_id, p.vaga_id
        from public.posicao p
        join public.vaga g on g.id = p.vaga_id
       where p.id = any (v_canceladas)
       order by g.estabelecimento_id, p.inicio_em, p.id
    loop
      perform privado.notificar_membros(v_casa.estabelecimento_id, 'cancelamento', v_casa.posicao_id,
        jsonb_build_object('posicao_id', v_casa.posicao_id, 'vaga_id', v_casa.vaga_id, 'reaberta', false));
    end loop;

    for v_cand in
      select c.id, c.profissional_id, p.vaga_id
        from public.candidatura c
        join public.posicao p on p.id = c.posicao_id
       where p.vaga_id = any (v_fechadas) and c.estado = 'pendente'
       order by c.id
    loop
      update public.candidatura set estado = 'retirada' where id = v_cand.id;
      perform privado.notificar(privado.usuario_do_profissional(v_cand.profissional_id), 'cancelamento', v_cand.vaga_id,
        jsonb_build_object('vaga_id', v_cand.vaga_id, 'reaberta', false));
    end loop;

    update public.posicao p set estado = 'cancelada' where p.vaga_id = any (v_fechadas) and p.estado = 'aberta';
    update public.vaga g set estado = 'cancelada' where g.id = any (v_recolhidas);
    update public.vaga g set estado = 'preenchida'
     where g.id = any (v_fechadas) and g.id <> all (v_recolhidas) and g.estado = 'publicada';
    perform set_config('frila.autor_da_exclusao', '', true);

    update privado.conteudo_escondido e set turnos_cancelados = cardinality(v_canceladas)
     where e.id = p_escondido and cardinality(v_canceladas) > 0;
    v_a_comecar := 0;
  end if;

  v_cancelados := cardinality(v_canceladas);
  if v_cancelados + v_a_comecar + v_andamento = 0 then
    return '{}'::jsonb;
  end if;
  if v_separado then
    -- Primeiro o roteiro do caso, e só depois o contato.
    v_o_que := array_append(v_o_que, 'Caso separado: nada foi cancelado e ninguém foi avisado. Primeiro siga o roteiro do caso separado. Só depois fale com o profissional e com a casa, sem dizer o motivo.');
  else
    if v_andamento > 0 then
      v_o_que := array_append(v_o_que, 'Turno em andamento, ou com a chegada já marcada, não é cancelado: fale agora com o profissional e com a casa e, se houver risco, diga para não ir ou sair do local. Depois do turno, confira se ficou falta e anule à mão.');
    end if;
    if v_a_comecar > 0 then
      v_o_que := array_append(v_o_que, 'O problema não está no endereço: os turnos continuam confirmados. Se houver risco, fale com os dois lados.');
    end if;
  end if;
  return jsonb_build_object('turnos_da_vaga', jsonb_strip_nulls(jsonb_build_object(
    'cancelados', v_cancelados, 'a_comecar', v_a_comecar, 'em_andamento', v_andamento,
    'o_que_fazer', nullif(array_to_string(v_o_que, ' '), ''))));
end $$;

-- ── 2. O horário que passa o caso à frente ───────────────────────────────────
-- O primeiro turno confirmado, da vaga denunciada ou de uma cópia, que começa antes do prazo de decidir.
create function privado.turno_antes_da_decisao(p_ocorrencia uuid, p_ate timestamptz)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select min(p.inicio_em)
    from privado.denuncia_detalhe d
    join public.ocorrencia o on o.id = d.ocorrencia_id and o.resolvido_em is null
   cross join lateral privado.vagas_da_denuncia(d.ocorrencia_id) g (v)
    join public.posicao p on p.vaga_id = g.v and p.estado = 'confirmada'
   where d.ocorrencia_id = p_ocorrencia and d.conteudo = 'texto_vaga'
     and p.inicio_em > privado.agora() and p.inicio_em < p_ate
$$;

revoke execute on function privado.turnos_da_vaga_retirada(uuid, uuid), privado.turno_antes_da_decisao(uuid, timestamptz)
  from public, anon, authenticated, service_role;

-- ── 3. Os pontos que já existem ──────────────────────────────────────────────
do $troca$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- A decisão cuida dos turnos antes de montar os e-mails.
    (1, 'privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 1,
     E'  v_alvo    uuid;\nbegin\n',
     E'  v_alvo    uuid;\n  v_turnos  jsonb := ''{}''::jsonb;\nbegin\n'),
    (2, 'privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 1,
     $a$    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e.id));$a$,
     $b$    if v_decisao = 'retirar' then
      v_turnos := privado.turnos_da_vaga_retirada(v_e.id, v_op);
    end if;
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_conteudo', 'escondido_id', v_e.id));$b$),
    (3, 'privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 1,
     $a$'emails', privado.emails_da_decisao(v_e.id, v_todas))
    ||$a$,
     $b$'emails', privado.emails_da_decisao(v_e.id, v_todas)) || v_turnos
    ||$b$),
    (4, 'privado.dados_do_email_da_decisao(text,uuid)', 1,
     $a$|| case when v_modelo = 'retirado' then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end$a$,
     $b$|| case when v_modelo = 'retirado' then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end
         || case when v_modelo = 'retirado' and v_e.turnos_cancelados > 0 then '{"turnos_cancelados": true}'::jsonb else '{}'::jsonb end$b$),
    -- O motivo novo aparece como "outro", e o texto dele não vai à tela.
    (5, 'privado.cancelamento_da_posicao(uuid)', 1,
     $a$'suspensão de conta', '[removido por exclusão de conta]')$a$,
     $b$'suspensão de conta', 'vaga retirada pela equipe', '[removido por exclusão de conta]')$b$),
    (6, 'public.painel_estabelecimento(uuid,timestamptz,timestamptz)', 1,
     $a$'exclusão de conta', 'suspensão de conta') then 'outro'$a$,
     $b$'exclusão de conta', 'suspensão de conta', 'vaga retirada pela equipe') then 'outro'$b$),
    (7, 'public.painel_estabelecimento(uuid,timestamptz,timestamptz)', 1,
     $a$'suspensão de conta', 'vaga_cancelada')$a$,
     $b$'suspensão de conta', 'vaga_cancelada', 'vaga retirada pela equipe')$b$),
    -- Código do servidor não é texto de ninguém: não é o que uma denúncia de motivo de cancelamento esconde.
    (8, 'privado.esconder_conteudo(uuid)', 1,
     $a$'suspensão de conta', 'vaga_cancelada')$a$,
     $b$'suspensão de conta', 'vaga_cancelada', 'vaga retirada pela equipe')$b$)
  ) v (n, funcao, vezes, antes, depois) order by v.n
  loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> r.vezes * length(r.antes) then
      raise exception 'o trecho % de % não está como se esperava', r.n, r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $troca$;
