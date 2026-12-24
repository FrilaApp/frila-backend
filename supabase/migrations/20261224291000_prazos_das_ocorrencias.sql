-- Prazo para cada tipo de ocorrência: suporte, revisão, suspensão, contestação, denúncia, cancelamento e decisão sobre conteúdo.
--
-- Pareceres do Jurídico de 24/12/2026 (G1, G2, D3 e D4; LGPD, arts. 7º, 15 e 16). Hoje só a denúncia e o cancelamento têm rotina, e ela
-- apaga o texto aos 5 anos e deixa a linha para sempre. Agora a linha inteira sai, no prazo do tipo dela:
--   * suporte pedido pelo app: 12 meses depois da resposta, ou 5 anos se ligado a uma denúncia ou a um pedido sobre os dados;
--   * suporte sem resposta de quem excluiu a conta: é encerrado no dia em que o texto sai, e os mesmos prazos contam daí;
--   * revisão de despacho: 5 anos depois da resposta, ou da exclusão da conta, o que vier antes;
--   * suspensão e contestação: 5 anos depois do fim da suspensão (e da resposta), ou da exclusão da conta, o que vier antes;
--   * denúncia, cancelamento e decisão sobre conteúdo: 5 anos do registro, ou do fim do turno ligado a eles, o que vier depois.
-- Nunca sai: pedido sem resposta de conta aberta, suspensão em vigor, denúncia aberta, o que está ligado a caso aberto ou a ordem de autoridade, e
-- todo registro que não se encaixa em nenhum tipo desta lista. O texto de quem exclui a conta continua saindo em 15 dias.
--
-- A trava do caso aberto e da ordem é a da guarda da apuração (20261224254000: privado.casos_que_prendem e ordens_que_prendem). Sem
-- ela no banco, esta rotina não apaga nada: tudo o que venceu aparece como preso por 'sem_guarda'.
--
-- Para ver o que a rotina vai apagar, sem apagar: select * from privado.ocorrencias_vencidas(). A rotina usa essa mesma lista. Na
-- publicação, dentro da mesma transação e antes do commit, essa lista tem de vir vazia; se vier uma linha, volte atrás e leia.
--
-- A falta anulada e a verificação de identidade citavam a ocorrência e a seguravam sem data. Agora a citação se solta quando ela sai: a
-- falta continua anulada e a reputação não muda.
--
-- Volta: devolver o passo 'anonimizacao_ocorrencias_antigas' a privado.executar_retencao_diaria e recriar
-- privado.anonimizar_ocorrencias_antigas (20261108100000); tirar o passo 'suporte_de_conta_excluida'; apagar os gatilhos *_ligacao_se_solta. O que já foi apagado não volta.

select set_config('lock_timeout', '2s', true);

-- ── 1. O suporte que fica 5 anos ──────────────────────────────────────────────
-- O suporte sobre um turno denunciado, o servidor marca. Os outros, a equipe marca.

create table privado.suporte_guarda_longa (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  motivo        text not null constraint suporte_guarda_longa_motivo check (motivo in ('denuncia', 'pedido_de_dados')),
  marcada_por   uuid references public.usuario (id),  -- nulo: o servidor, por privado.guardar_ligacoes_das_ocorrencias
  marcada_em    timestamptz not null default privado.agora()
);
comment on table privado.suporte_guarda_longa is
  'Pedidos de suporte que ficam 5 anos, e não 12 meses, por estarem ligados a uma denúncia ou a um pedido da pessoa sobre os dados dela. Escrevem aqui a equipe, por privado.operacao_marcar_suporte, e a rotina diária.';
alter table privado.suporte_guarda_longa enable row level security;
revoke all on privado.suporte_guarda_longa from public, anon, authenticated, service_role;

create function privado.operacao_marcar_suporte(ocorrencia_id uuid, motivo text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o public.ocorrencia%rowtype;
begin
  select * into v_o from public.ocorrencia o
   where o.id = operacao_marcar_suporte.ocorrencia_id and o.tipo = 'suporte' and o.origem = 'app';
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_marcar_suporte.operador_id, v_o.autor_id);
  if operacao_marcar_suporte.motivo is null or operacao_marcar_suporte.motivo not in ('denuncia', 'pedido_de_dados') then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  insert into privado.suporte_guarda_longa (ocorrencia_id, motivo, marcada_por)
  values (v_o.id, operacao_marcar_suporte.motivo, operacao_marcar_suporte.operador_id)
  on conflict do nothing;
  return true;
end $$;
comment on function privado.operacao_marcar_suporte(uuid, text, uuid) is
  'Marca um pedido de suporte para ficar 5 anos: motivo ''denuncia'' ou ''pedido_de_dados''. Repetir não muda nada. Só o service_role executa.';

-- As ligações de uma ocorrência passam pelo turno, pela posição e pela chamada, que saem antes dela (o turno aos 5 anos, a chamada não
-- aceita aos 90 dias). A ligação em si fica gravada no instante em que eles se soltam, por gatilho, seja qual for a rotina que os apaga.
-- E todo dia, antes dessas limpezas, a rotina grava as dos casos abertos; se ela falhar, as limpezas esperam o dia seguinte.
create table privado.ocorrencia_ligada (
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  caso_id       uuid not null references public.ocorrencia (id) on delete cascade,
  primary key (ocorrencia_id, caso_id)
);
create index ocorrencia_ligada_caso on privado.ocorrencia_ligada (caso_id);
comment on table privado.ocorrencia_ligada is
  'Que ocorrência está ligada a que caso (denúncia ou contestação), pelo turno, pela posição ou pela chamada. Continua valendo depois que eles saem. Enquanto o caso está aberto, ela não sai.';
alter table privado.ocorrencia_ligada enable row level security;
revoke all on privado.ocorrencia_ligada from public, anon, authenticated, service_role;

-- De que vaga e de que casa era o turno, a chamada ou o conteúdo oculto da ocorrência. Uma ordem sobre a vaga, a casa ou a chamada alcança daqui.
create table privado.ocorrencia_lugar (
  ocorrencia_id      uuid not null references public.ocorrencia (id) on delete cascade,
  vaga_id            uuid not null,
  estabelecimento_id uuid,
  chamada_id         uuid,  -- quando a ligação é por uma chamada
  primary key (ocorrencia_id, vaga_id)
);
comment on table privado.ocorrencia_lugar is
  'A vaga, a casa e a chamada do turno, da chamada ou do conteúdo oculto de uma ocorrência, gravadas quando a ligação se solta. Sai com a ocorrência.';
alter table privado.ocorrencia_lugar enable row level security;
revoke all on privado.ocorrencia_lugar from public, anon, authenticated, service_role;

-- Cada ligação que se solta procura as outras do mesmo turno.
create index ocorrencia_turno_id on public.ocorrencia (turno_id) where turno_id is not null;

create function privado.lugares_da_ocorrencia(p_ocorrencia uuid)
returns table (vaga_id uuid, estabelecimento_id uuid, chamada_id uuid)
language sql stable security definer set search_path to '' as $$
  select l.vaga_id, l.estabelecimento_id, l.chamada_id from privado.ocorrencia_lugar l where l.ocorrencia_id = p_ocorrencia
  union
  select p.vaga_id, v.estabelecimento_id, null::uuid
    from public.ocorrencia o
    left join public.turno t on t.id = o.turno_id
    join public.posicao p on p.id in (o.posicao_id, t.posicao_id)
    left join public.vaga v on v.id = p.vaga_id
   where o.id = p_ocorrencia
  union
  select c.vaga_id, c.estabelecimento_id, c.id from public.ocorrencia o join public.chamada c on c.id = o.chamada_id where o.id = p_ocorrencia
  union
  select x.vaga_id, v.estabelecimento_id, null::uuid
    from (select a.vaga_id from privado.vaga_ocultada a where a.ocorrencia_id = p_ocorrencia
          union all select b.vaga_id from privado.texto_da_vaga_ocultado b where b.ocorrencia_id = p_ocorrencia) x
    left join public.vaga v on v.id = x.vaga_id
$$;

create function privado.ligacoes_das_ocorrencias()
returns table (ocorrencia_id uuid, caso_id uuid)
language sql stable security definer set search_path to '' as $$
  with caso as (
    select a.id, a.chamada_id, coalesce(a.posicao_id, t.posicao_id) as posicao_id
      from public.ocorrencia a left join public.turno t on t.id = a.turno_id
     where a.tipo in ('denuncia', 'contestacao') and a.resolvido_em is null
  ), alvo as (
    select o.id, o.chamada_id, coalesce(o.posicao_id, t.posicao_id) as posicao_id
      from public.ocorrencia o left join public.turno t on t.id = o.turno_id
  )
  -- O mesmo turno é a mesma posição: cada turno tem a sua.
  select o.id, a.id from alvo o join caso a on a.posicao_id = o.posicao_id where a.id <> o.id
  union select o.id, a.id from alvo o join caso a on a.chamada_id = o.chamada_id where a.id <> o.id
$$;

create function privado.guardar_ligacoes_das_ocorrencias()
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_ligadas  integer;
  v_suportes integer;
begin
  insert into privado.ocorrencia_ligada (ocorrencia_id, caso_id)
  select l.ocorrencia_id, l.caso_id from privado.ligacoes_das_ocorrencias() l
  on conflict do nothing;
  get diagnostics v_ligadas = row_count;

  insert into privado.suporte_guarda_longa (ocorrencia_id, motivo)
  select s.id, 'denuncia' from public.ocorrencia s
   where s.tipo = 'suporte' and s.origem = 'app'
     and exists (select 1 from public.ocorrencia d where d.tipo = 'denuncia' and d.turno_id = s.turno_id)
  on conflict do nothing;
  get diagnostics v_suportes = row_count;
  return jsonb_build_object('ligadas', v_ligadas, 'suportes', v_suportes);
end $$;
comment on function privado.guardar_ligacoes_das_ocorrencias() is
  'Grava, antes que o turno e a chamada saiam, o que está ligado a cada caso aberto e o suporte do turno de uma denúncia, que fica 5 anos. Passo da rotina diária, antes das limpezas de chamadas, turnos e vagas, que não rodam se ele falhar.';

-- As ligações de uma ocorrência só, dos dois lados: ela pode ser o caso ou o que está ligado a ele.
create function privado.guardar_ligacoes_da_ocorrencia(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_posicao uuid;
  v_chamada uuid;
  v_turno   uuid;
begin
  select coalesce(o.posicao_id, t.posicao_id), o.chamada_id into v_posicao, v_chamada
    from public.ocorrencia o left join public.turno t on t.id = o.turno_id where o.id = p_ocorrencia;
  -- Cada turno tem a sua posição: o mesmo turno é a mesma posição.
  select t.id into v_turno from public.turno t where t.posicao_id = v_posicao;

  -- Uma linha por vaga. O turno pode se soltar antes da chamada: quando ela vem, completa a linha.
  insert into privado.ocorrencia_lugar as x (ocorrencia_id, vaga_id, estabelecimento_id, chamada_id)
  select p_ocorrencia, l.vaga_id, (array_agg(l.estabelecimento_id) filter (where l.estabelecimento_id is not null))[1],
         (array_agg(l.chamada_id) filter (where l.chamada_id is not null))[1]
    from privado.lugares_da_ocorrencia(p_ocorrencia) l group by l.vaga_id
  on conflict on constraint ocorrencia_lugar_pkey do update set chamada_id = excluded.chamada_id where x.chamada_id is null and excluded.chamada_id is not null;

  with grupo as (
    select o.id, o.tipo, o.origem, o.resolvido_em, o.turno_id
      from public.ocorrencia o where o.posicao_id = v_posicao or o.turno_id = v_turno or o.chamada_id = v_chamada
  ), ligada as (
    insert into privado.ocorrencia_ligada (ocorrencia_id, caso_id)
    select g.id, a.id from grupo g join grupo a on a.id <> g.id and a.tipo in ('denuncia', 'contestacao') and a.resolvido_em is null
     where p_ocorrencia in (g.id, a.id)
    on conflict do nothing
  )
  insert into privado.suporte_guarda_longa (ocorrencia_id, motivo)
  select g.id, 'denuncia' from grupo g
   where g.tipo = 'suporte' and g.origem = 'app' and exists (select 1 from grupo d where d.tipo = 'denuncia' and d.turno_id = g.turno_id)
  on conflict do nothing;
end $$;

create function privado.ligacao_se_solta()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if tg_table_name = 'chamada' then
    perform privado.guardar_ligacoes_da_ocorrencia(o.id) from public.ocorrencia o where o.chamada_id = old.id;
  elsif tg_table_name = 'ocorrencia' then
    perform privado.guardar_ligacoes_da_ocorrencia(old.id);
    return new;
  else
    perform privado.guardar_ligacoes_da_ocorrencia(old.ocorrencia_id);
  end if;
  return old;
end $$;
comment on function privado.ligacao_se_solta() is
  'Grava as ligações da ocorrência antes que o turno, a posição, a chamada ou a marca de oculta se solte dela. Se gravar falhar, o que ia sair não sai.';
create trigger ocorrencia_ligacao_se_solta before update of turno_id, posicao_id, chamada_id on public.ocorrencia
  for each row when ((old.turno_id is not null and new.turno_id is distinct from old.turno_id) or (old.posicao_id is not null and new.posicao_id is distinct from old.posicao_id))
  execute function privado.ligacao_se_solta();
create trigger chamada_ligacao_se_solta before delete on public.chamada for each row execute function privado.ligacao_se_solta();
create trigger vaga_ocultada_ligacao_se_solta before delete on privado.vaga_ocultada for each row execute function privado.ligacao_se_solta();
create trigger texto_da_vaga_ocultado_ligacao_se_solta before delete on privado.texto_da_vaga_ocultado for each row execute function privado.ligacao_se_solta();

-- ── 2. Os atos da equipe ──────────────────────────────────────────────────────
-- Os dois de 20261224290000 e mais três, todos pelos textos fixos que as operações gravam.

create or replace function privado.ato_da_equipe(p_motivo text, p_resultado text)
returns text language sql immutable set search_path to '' as $$
  select case
           when p_motivo like 'Moderação Diretriz 1.2%' or p_resultado like 'Vaga ocultada em até 24h%' or p_resultado like 'Texto livre da vaga ocultado%' then 'conteudo_retirado'
           when p_motivo like 'Moderação Reexibir%' or p_resultado like 'Vaga reexibida%' or p_resultado like 'Texto livre da vaga reexibido%' then 'conteudo_devolvido'
           when p_motivo like 'Reativação de conta:%' or p_resultado like 'Conta reativada pela Equipe Frila%' then 'conta_reativada'
           when p_motivo like 'Anulação de falta operacional:%' or p_resultado like 'Falta anulada pela Equipe Frila%' then 'falta_anulada'
           when p_motivo like 'Encerramento da denúncia %' or p_resultado like 'Denúncia encerrada pela Equipe Frila%' then 'denuncia_encerrada'
         end
$$;

-- ── 3. O suporte de quem excluiu a conta ──────────────────────────────────────

create function privado.resultado_sem_resposta()
returns text language sql immutable set search_path to '' as $$ select 'Encerrado sem resposta: conta excluída'::text $$;
comment on function privado.resultado_sem_resposta() is
  'O resultado do suporte que ninguém respondeu e que a rotina encerrou porque a conta foi excluída. Não é atendimento: quem contar pedidos respondidos deixa de fora as linhas com este resultado.';

-- Quando o texto que a pessoa escreveu saiu. A data nasce no instante em que a rotina dos 15 dias o apaga.
create table privado.texto_do_suporte_saiu (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  saiu_em       timestamptz not null
);
comment on table privado.texto_do_suporte_saiu is
  'O dia em que saiu o texto do pedido de suporte de quem excluiu a conta. O prazo do pedido encerrado sem resposta conta daqui. Enquanto uma apuração ou uma ordem prende o pedido, a data anda com ela.';
alter table privado.texto_do_suporte_saiu enable row level security;
revoke all on privado.texto_do_suporte_saiu from public, anon, authenticated, service_role;

create function privado.anotar_saida_do_texto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.texto_do_suporte_saiu (ocorrencia_id, saiu_em) values (new.id, privado.agora()) on conflict do nothing;
  return null;
end $$;
create trigger ocorrencia_texto_do_suporte_saiu
  after update of motivo on public.ocorrencia
  for each row when (new.tipo = 'suporte' and new.origem = 'app' and new.motivo = '[removido por exclusão de conta]' and old.motivo <> new.motivo)
  execute function privado.anotar_saida_do_texto();

-- O que a equipe precisa ver enquanto ainda há texto: pode ser relato de risco ou pedido sobre os dados.
create function privado.suporte_de_conta_excluida()
returns table (ocorrencia_id uuid, categoria text, turno_id uuid, aberto_em timestamptz, conta_excluida_em timestamptz, texto_sai_a_partir_de timestamptz)
language sql stable security definer set search_path to '' as $$
  select o.id, o.motivo, o.turno_id, o.criada_em, u.anonimizado_em, u.anonimizado_em + interval '15 days'
    from public.ocorrencia o
    join public.usuario u on u.id = o.autor_id
   where o.tipo = 'suporte' and o.origem = 'app' and o.resolvido_em is null and u.estado = 'anonimizada'
     and o.motivo <> '[removido por exclusão de conta]'
   order by u.anonimizado_em, o.criada_em, o.id
$$;
comment on function privado.suporte_de_conta_excluida() is
  'Pedidos de suporte abertos de quem excluiu a conta e ainda têm texto. Leia, responda e, se for ligado a denúncia ou a pedido sobre os dados, marque com privado.operacao_marcar_suporte antes de texto_sai_a_partir_de.';

-- ── 4. O prazo de cada uma ────────────────────────────────────────────────────

-- O fim da suspensão: a primeira reativação depois dela, ou a exclusão da conta, o que vier antes. Nulo: em vigor, ou não se sabe.
create function privado.fim_da_suspensao(p_ocorrencia uuid)
returns timestamptz language sql stable security definer set search_path to '' as $$
  select least((select min(r.criada_em) from public.ocorrencia r
                 where r.usuario_id = s.usuario_id and r.tipo = 'suporte' and r.criada_em >= s.criada_em
                   and privado.ato_da_equipe(r.motivo, r.resultado) = 'conta_reativada'),
               (select u.anonimizado_em from public.usuario u where u.id = s.usuario_id))
    from public.ocorrencia s
   where s.id = p_ocorrencia and s.tipo = 'suspensao'
$$;

-- Em que classe a ocorrência cai, quando ela vence e, se não tem data, o que ela espera. Cada linha do `case` é um tipo que sai; o que
-- não está aqui fica.
create function privado.prazo_da_ocorrencia(p_ocorrencia uuid)
returns table (classe text, vence_em timestamptz, espera text)
language plpgsql stable security definer set search_path to '' as $$
declare
  o         public.ocorrencia%rowtype;
  v_turno   timestamptz;
  v_excluiu timestamptz;
  v_susp    uuid;
  v_fim     timestamptz;
begin
  select * into o from public.ocorrencia x where x.id = p_ocorrencia;
  if not found then
    return;
  end if;
  select max(p.fim_em) into v_turno
    from public.posicao p
   where p.id = o.posicao_id or p.id = (select t.posicao_id from public.turno t where t.id = o.turno_id);

  case
    when o.tipo in ('denuncia', 'cancelamento') then
      classe := o.tipo::text;
      if o.tipo = 'denuncia' and o.resolvido_em is null then
        espera := 'sem_resposta';
      else
        vence_em := greatest(o.criada_em, v_turno) + interval '5 years';
      end if;

    when o.tipo = 'suporte' and o.origem = 'app' then
      classe := 'suporte';
      v_fim := o.resolvido_em;
      if o.resultado = privado.resultado_sem_resposta() then
        -- Ninguém respondeu: o prazo conta do dia em que o texto saiu e, sem essa data, do dia do encerramento.
        classe := 'suporte_sem_resposta';
        v_fim := coalesce((select x.saiu_em from privado.texto_do_suporte_saiu x where x.ocorrencia_id = o.id), o.resolvido_em);
      end if;
      if o.resolvido_em is null then
        espera := 'sem_resposta';
      elsif exists (select 1 from privado.suporte_guarda_longa g where g.ocorrencia_id = o.id)
            or exists (select 1 from public.ocorrencia d where d.tipo = 'denuncia' and d.turno_id = o.turno_id) then
        classe := 'suporte_ligado';
        vence_em := v_fim + interval '5 years';
      else
        vence_em := v_fim + interval '12 months';
      end if;

    when o.tipo = 'revisao_despacho' then
      classe := 'revisao_despacho';
      select u.anonimizado_em into v_excluiu from public.usuario u where u.id = o.autor_id;
      -- `least` ignora o nulo: sem resposta, conta da exclusão da conta.
      vence_em := least(o.resolvido_em, v_excluiu) + interval '5 years';
      if vence_em is null then
        espera := 'sem_resposta';
      end if;

    when o.tipo = 'suspensao' then
      classe := 'suspensao';
      vence_em := privado.fim_da_suspensao(o.id) + interval '5 years';
      if vence_em is null then
        espera := 'suspensao_sem_fim';
      end if;

    when o.tipo = 'contestacao' then
      classe := 'contestacao';
      select s.id into v_susp from public.ocorrencia s
       where s.tipo = 'suspensao' and s.usuario_id = o.usuario_id and s.criada_em <= o.criada_em
       order by s.criada_em desc limit 1;
      v_fim := privado.fim_da_suspensao(v_susp);
      if o.resolvido_em is null then
        espera := 'sem_resposta';
      elsif v_susp is not null and v_fim is null then
        espera := 'suspensao_sem_fim';
      else
        select u.anonimizado_em into v_excluiu from public.usuario u where u.id = o.usuario_id;
        vence_em := least(greatest(o.resolvido_em, v_fim), v_excluiu) + interval '5 years';
      end if;

    when o.tipo = 'suporte' and o.origem is distinct from 'app' then
      classe := privado.ato_da_equipe(o.motivo, o.resultado);
      if classe is null then
        espera := 'sem_classe';
      else
        vence_em := greatest(o.criada_em, v_turno) + interval '5 years';
      end if;

    else
      espera := 'sem_classe';
  end case;
  return next;
end $$;
comment on function privado.prazo_da_ocorrencia(uuid) is
  'A classe da ocorrência, o dia em que ela vence e, sem data, o que ela espera: sem_resposta, suspensao_sem_fim ou sem_classe. O que não tem classe nunca sai. Fonte única dos prazos de G1 e G2 (Jurídico, 24/12/2026).';

-- ── 5. O que prende ───────────────────────────────────────────────────────────

-- Uma ordem sobre a vaga, a casa ou a chamada do turno, da chamada ou do conteúdo oculto prende também, mesmo depois que eles saem. Quanto ao caso:
-- o que a guarda da apuração já sabe da própria ocorrência, e mais as que estão no mesmo turno, na mesma posição ou na mesma chamada de
-- um caso aberto, e as da pessoa que tem contestação aberta: é delas que a contestação trata. Na dúvida, prende.
create function privado.o_que_prende_a_ocorrencia(p_ocorrencia uuid)
returns text language plpgsql stable security definer set search_path to '' as $$
declare
  -- As duas funções podem chegar ao banco depois desta: por isso o nome é procurado na hora.
  v_casos  regprocedure := to_regprocedure('privado.casos_que_prendem(text,uuid)');
  v_ordens regprocedure := to_regprocedure('privado.ordens_que_prendem(text,uuid)');
  v_ordem  boolean;
  v_caso   boolean;
begin
  if v_casos is null or v_ordens is null then
    return 'sem_guarda';
  end if;
  -- Resposta nula não é "nada prende": é não saber.
  execute format('select coalesce(cardinality(%s(''ocorrencia'', $1)) > 0, true), coalesce(cardinality(%s(''ocorrencia'', $1)) > 0, true)', v_ordens::oid::regproc, v_casos::oid::regproc)
    into v_ordem, v_caso using p_ocorrencia;
  if v_ordem
     or exists (
       select 1
         from privado.ordem_de_autoridade m
         join privado.lugares_da_ocorrencia(p_ocorrencia) l
           on (m.alvo = 'vaga' and m.alvo_id = l.vaga_id) or (m.alvo = 'estabelecimento' and m.alvo_id = l.estabelecimento_id)
              or (m.alvo = 'chamada' and m.alvo_id = l.chamada_id)
        where 'ocorrencia' = any (m.pecas) and m.encerrada_em is null
          and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)) then
    return 'ordem';
  end if;
  if v_caso
     or exists (select 1 from privado.ocorrencia_ligada l join public.ocorrencia a on a.id = l.caso_id
                 where l.ocorrencia_id = p_ocorrencia and a.resolvido_em is null)
     or exists (
       select 1
         from public.ocorrencia o
         left join public.turno t on t.id = o.turno_id
         join public.ocorrencia a on a.id <> o.id and a.tipo in ('denuncia', 'contestacao') and a.resolvido_em is null
         left join public.turno ta on ta.id = a.turno_id
        where o.id = p_ocorrencia
          -- O mesmo turno é a mesma posição: cada turno tem a sua.
          and (coalesce(a.posicao_id, ta.posicao_id) = coalesce(o.posicao_id, t.posicao_id)
               or a.chamada_id = o.chamada_id
               or (a.tipo = 'contestacao' and a.usuario_id in (o.usuario_id, o.autor_id)))) then
    return 'apuracao';
  end if;
  return null;
end $$;

-- Se outro registro ainda cita a ocorrência por uma chave que impede apagar, como a vaga que continua oculta.
create function privado.ocorrencia_citada(p_ocorrencia uuid)
returns boolean language plpgsql stable security definer set search_path to '' as $$
declare
  v      record;
  v_cita boolean;
begin
  for v in
    select c.conrelid::regclass as tabela, a.attname as coluna
      from pg_catalog.pg_constraint c
      join pg_catalog.pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'public.ocorrencia'::regclass and c.confdeltype in ('a', 'r')
  loop
    execute format('select exists (select 1 from %s x where x.%I = $1)', v.tabela, v.coluna) into v_cita using p_ocorrencia;
    if v_cita then
      return true;
    end if;
  end loop;
  return false;
end $$;

-- Por que a ocorrência vencida fica, ou nulo. A reativação diz quando a suspensão acabou: ela sai logo depois das suspensões da pessoa
-- que vieram antes dela, na mesma rodada (`sai_com_a_suspensao`), ou espera por elas (`suspensao_guardada`).
create function privado.por_que_fica(p_ocorrencia uuid)
returns text language plpgsql stable security definer set search_path to '' as $$
declare
  o        public.ocorrencia%rowtype;
  v_motivo text := privado.o_que_prende_a_ocorrencia(p_ocorrencia);
  v_todas  integer;
  v_saem   integer;
begin
  if v_motivo is not null then
    return v_motivo;
  end if;
  if privado.ocorrencia_citada(p_ocorrencia) then
    return 'citada';
  end if;
  select * into o from public.ocorrencia x where x.id = p_ocorrencia;
  if o.tipo = 'suporte' and o.origem is distinct from 'app' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conta_reativada' then
    select count(*), count(*) filter (where p.vence_em <= privado.agora() and privado.por_que_fica(s.id) is null)
      into v_todas, v_saem
      from public.ocorrencia s cross join lateral privado.prazo_da_ocorrencia(s.id) p
     where s.tipo = 'suspensao' and s.usuario_id = o.usuario_id and s.criada_em <= o.criada_em;
    if v_todas > 0 then
      return case when v_saem = v_todas then 'sai_com_a_suspensao' else 'suspensao_guardada' end;
    end if;
  end if;
  return null;
end $$;

-- ── 6. Encerrar o suporte sem resposta ────────────────────────────────────────

-- Só o suporte, e só depois que o texto saiu de fato. Preso por apuração ou ordem, ou com cópia na guarda, continua aberto, e a data
-- anda até o dia em que nada mais o prende. Denúncia e contestação não se encerram aqui: a equipe decide.
create function privado.encerrar_suporte_de_conta_excluida()
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_encerrados integer := 0;
  v_presos     integer := 0;
  v_a_ler      integer;
  v_preso      text;
  v_copia      boolean;
  r            record;
begin
  for r in
    select o.id
      from public.ocorrencia o
      join public.usuario u on u.id = o.autor_id
     where o.tipo = 'suporte' and o.origem = 'app' and o.resolvido_em is null and u.estado = 'anonimizada'
       and o.motivo = '[removido por exclusão de conta]'
     order by o.criada_em, o.id
     limit 500
       for update of o skip locked
  loop
    v_preso := privado.o_que_prende_a_ocorrencia(r.id);
    v_copia := false;
    if to_regclass('privado.guarda_da_apuracao') is not null then
      execute format('select exists (select 1 from %s g where g.origem = ''ocorrencia'' and g.origem_id = $1)', to_regclass('privado.guarda_da_apuracao'))
        into v_copia using r.id;
    end if;
    if v_preso is null and not v_copia then
      update public.ocorrencia o set resolvido_em = privado.agora(), resultado = privado.resultado_sem_resposta() where o.id = r.id;
      v_encerrados := v_encerrados + 1;
    else
      v_presos := v_presos + 1;
      if v_copia or v_preso in ('apuracao', 'ordem') then
        insert into privado.texto_do_suporte_saiu as x (ocorrencia_id, saiu_em) values (r.id, privado.agora())
        on conflict on constraint texto_do_suporte_saiu_pkey do update set saiu_em = excluded.saiu_em;
      end if;
    end if;
  end loop;

  -- Um e-mail por dia à equipe enquanto houver pedido por ler.
  select count(*) into v_a_ler from privado.suporte_de_conta_excluida();
  if v_a_ler > 0 then
    perform privado.emitir_alerta('suporte_de_conta_excluida', v_a_ler::numeric);
  end if;
  return jsonb_build_object('encerrados', v_encerrados, 'presos', v_presos, 'a_ler', v_a_ler);
end $$;
comment on function privado.encerrar_suporte_de_conta_excluida() is
  'Encerra, com privado.resultado_sem_resposta(), o suporte aberto de conta excluída cujo texto já saiu e que nada prende, e avisa a equipe dos que ainda têm texto. Devolve só contagens. Passo da rotina diária, antes de privado.apagar_ocorrencias_vencidas.';

-- ── 7. Quem cita a ocorrência solta a citação ─────────────────────────────────
-- A falta anulada (`posicao.falta`) e a reputação não dependem da citação. A vaga e o texto ocultados continuam segurando a deles: a
-- marca de oculta sai quando a vaga é limpa, aos 5 anos.

do $citacoes$
declare
  v record;
begin
  for v in
    select c.conrelid::regclass as tabela, c.conname, a.attname as coluna
      from pg_catalog.pg_constraint c
      join pg_catalog.pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and c.confrelid = 'public.ocorrencia'::regclass and c.confdeltype = 'a' and not a.attnotnull
       and c.conrelid in (to_regclass('privado.anulacao_falta'), to_regclass('privado.verificacao_identidade'))
  loop
    execute format('alter table %s drop constraint %I, add constraint %I foreign key (%I) references public.ocorrencia (id) on delete set null',
                   v.tabela, v.conname, v.conname, v.coluna);
  end loop;
end $citacoes$;

-- ── 8. A lista e a rotina ─────────────────────────────────────────────────────

create function privado.ocorrencias_vencidas(p_ocorrencia uuid default null)
returns table (ocorrencia_id uuid, tipo public.tipo_ocorrencia, classe text, criada_em timestamptz, vence_em timestamptz, presa_por text)
language sql stable security definer set search_path to '' as $$
  select o.id, o.tipo, p.classe, o.criada_em, p.vence_em, privado.por_que_fica(o.id)
    from public.ocorrencia o
   cross join lateral privado.prazo_da_ocorrencia(o.id) p
   where (p_ocorrencia is null or o.id = p_ocorrencia)
     -- Nenhum prazo é menor que 12 meses. O piso vale mesmo que a conta de cima mude.
     and o.criada_em <= privado.agora() - interval '12 months'
     and p.vence_em <= privado.agora()
   order by o.criada_em, (p.classe = 'conta_reativada'), o.id
$$;
comment on function privado.ocorrencias_vencidas(uuid) is
  'O que a rotina diária vai apagar, linha por linha: o que tem presa_por nulo ou sai_com_a_suspensao. O resto está vencido, mas fica: ordem, apuracao, sem_guarda, citada ou suspensao_guardada. Só lê. privado.apagar_ocorrencias_vencidas usa esta mesma lista.';

create function privado.apagar_ocorrencias_vencidas(p_limite integer default 500)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_limite   integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_apagadas jsonb := '{}'::jsonb;
  v_total    integer := 0;
  r          record;
begin
  perform set_config('privado.retencao', 'on', true);
  -- O limite conta só o que sai: o que fica não ocupa a vez.
  for r in
    select v.ocorrencia_id as id, v.classe from privado.ocorrencias_vencidas() v
     where v.presa_por is null or v.presa_por = 'sai_com_a_suspensao'
     limit v_limite
  loop
    perform 1 from public.ocorrencia o where o.id = r.id for update skip locked;
    -- Com a linha travada, confere de novo: um caso pode ter aberto enquanto a lista era feita. A reativação já não tem suspensão.
    continue when not found or not exists (select 1 from privado.ocorrencias_vencidas(r.id) v where v.presa_por is null);
    begin
      delete from privado.auditoria_ciclo a where a.entidade = 'ocorrencia' and a.entidade_id = r.id;
      delete from public.ocorrencia o where o.id = r.id;
      v_total := v_total + 1;
      v_apagadas := v_apagadas || jsonb_build_object(r.classe, coalesce((v_apagadas ->> r.classe)::int, 0) + 1);
    exception when foreign_key_violation then
      -- Citada entre a conferência e agora: fica para a próxima rodada.
      null;
    end;
  end loop;
  perform set_config('privado.retencao', 'off', true);

  return jsonb_build_object(
    'apagadas',   v_total,
    'por_classe', v_apagadas,
    'presas',     (select coalesce(jsonb_object_agg(x.presa_por, x.n), '{}') from (select v.presa_por, count(*) as n from privado.ocorrencias_vencidas() v where v.presa_por is not null group by 1) x),
    'sem_prazo',  (select count(*) from public.ocorrencia o cross join lateral privado.prazo_da_ocorrencia(o.id) p where p.espera = 'sem_classe'));
end $$;
comment on function privado.apagar_ocorrencias_vencidas(integer) is
  'Apaga as ocorrências que privado.ocorrencias_vencidas() diz que saem, com a trilha delas. Devolve só contagens: por classe, as que ficam e por quê, e as que não têm classe (essas nunca saem). Passo da rotina diária.';

-- O dia das decisões sobre a foto (20261224290000) sai no prazo das decisões sobre conteúdo.
create function privado.apagar_decisoes_da_foto_vencidas(p_limite integer default 1000)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  with alvo as (
    select f.id from privado.decisao_da_foto f
     where f.em <= privado.agora() - interval '5 years'
       and not exists (select 1 from public.ocorrencia d where d.midia_id = f.midia_id and d.tipo = 'denuncia' and (d.resolvido_em is null or privado.o_que_prende_a_ocorrencia(d.id) is not null))
     order by f.em limit least(greatest(coalesce(p_limite, 1000), 1), 5000) for update of f skip locked
  )
  delete from privado.decisao_da_foto f using alvo a where f.id = a.id;
  get diagnostics v_total = row_count;
  return v_total;
end $$;
comment on function privado.apagar_decisoes_da_foto_vencidas(integer) is
  'Apaga o registro do dia de uma decisão sobre foto 5 anos depois dela, menos o da foto que tem denúncia aberta ou presa. Passo da rotina diária.';

-- ── 9. Na rotina diária, no lugar do passo antigo ─────────────────────────────

do $passo$
declare
  c_ocorrencias constant text := '[''anonimizacao_ocorrencias_antigas'', ''privado.anonimizar_ocorrencias_antigas(5, 500)'']';
  -- O primeiro passo que desfaz ligação: o das chamadas. O dos turnos vem depois dele.
  c_ligacoes    constant text := '[''expurgo_chamadas_nao_aceitas'',';
  c_executa     constant text := '      execute format(''select to_jsonb(%s)'', c_passos[i][2]) into v_valor;';
  v_def         text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_ocorrencias, '')) <> length(c_ocorrencias)
     or length(v_def) - length(replace(v_def, c_ligacoes, '')) <> length(c_ligacoes)
     or length(v_def) - length(replace(v_def, c_executa, '')) <> length(c_executa)
     or position(c_ligacoes in v_def) > position('[''expurgo_turnos_antigos'',' in v_def) or position('[''expurgo_turnos_antigos'',' in v_def) = 0 then
    raise exception 'executar_retencao_diaria mudou: confira onde entram os passos das ocorrências';
  end if;
  v_def := replace(v_def, c_ligacoes, '[''ligacoes_das_ocorrencias'',         ''privado.guardar_ligacoes_das_ocorrencias()''],
    ' || c_ligacoes);
  -- Sem as ligações gravadas, o que as solta espera o dia seguinte, e conta como falha.
  v_def := replace(v_def, c_executa, '      if c_passos[i][1] in (''expurgo_chamadas_nao_aceitas'', ''expurgo_turnos_antigos'', ''expurgo_vagas_antigas'')
         and v_falhas @> ''[{"passo": "ligacoes_das_ocorrencias"}]'' then
        raise exception ''o passo ligacoes_das_ocorrencias falhou'' using errcode = ''object_not_in_prerequisite_state'';
      end if;
' || c_executa);
  execute replace(v_def, c_ocorrencias, '[''suporte_de_conta_excluida'',        ''privado.encerrar_suporte_de_conta_excluida()''],
    [''ocorrencias_vencidas'',             ''privado.apagar_ocorrencias_vencidas(500)''],
    [''decisoes_da_foto_vencidas'',        ''privado.apagar_decisoes_da_foto_vencidas(1000)'']');
end $passo$;

drop function privado.anonimizar_ocorrencias_antigas(integer, integer);

revoke all on function privado.operacao_marcar_suporte(uuid, text, uuid), privado.fim_da_suspensao(uuid), privado.prazo_da_ocorrencia(uuid),
  privado.resultado_sem_resposta(), privado.anotar_saida_do_texto(), privado.suporte_de_conta_excluida(), privado.encerrar_suporte_de_conta_excluida(),
  privado.ligacoes_das_ocorrencias(), privado.guardar_ligacoes_das_ocorrencias(), privado.lugares_da_ocorrencia(uuid), privado.guardar_ligacoes_da_ocorrencia(uuid), privado.ligacao_se_solta(), privado.ocorrencia_citada(uuid), privado.por_que_fica(uuid),
  privado.apagar_decisoes_da_foto_vencidas(integer), privado.o_que_prende_a_ocorrencia(uuid), privado.ocorrencias_vencidas(uuid), privado.apagar_ocorrencias_vencidas(integer)
  from public, anon, authenticated, service_role;
grant execute on function privado.operacao_marcar_suporte(uuid, text, uuid), privado.ocorrencias_vencidas(uuid),
  privado.apagar_ocorrencias_vencidas(integer), privado.suporte_de_conta_excluida() to service_role;
