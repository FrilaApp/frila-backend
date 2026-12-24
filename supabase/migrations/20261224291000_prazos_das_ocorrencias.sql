-- Prazo para cada tipo de ocorrência: suporte, revisão, suspensão, contestação, denúncia, cancelamento e decisão sobre conteúdo.
--
-- Parecer do Jurídico de 24/12/2026 (G1 e G2; LGPD, arts. 7º, 15 e 16). Hoje só a denúncia e o cancelamento têm rotina, e ela
-- apaga o texto aos 5 anos e deixa a linha para sempre. Agora a linha inteira sai, no prazo do tipo dela:
--   * suporte pedido pelo app: 12 meses depois da resposta, ou 5 anos se ligado a uma denúncia ou a um pedido sobre os dados;
--   * revisão de despacho: 5 anos depois da resposta, ou da exclusão da conta, o que vier antes;
--   * suspensão e contestação: 5 anos depois do fim da suspensão (e da resposta), ou da exclusão da conta, o que vier antes;
--   * denúncia, cancelamento e decisão sobre conteúdo: 5 anos do registro, ou do fim do turno ligado a eles, o que vier depois.
-- Nunca sai: pedido sem resposta, suspensão em vigor, denúncia aberta, o que está ligado a caso aberto ou a ordem de autoridade, e
-- todo registro que não se encaixa em nenhum tipo desta lista. O texto de quem exclui a conta continua saindo em 15 dias.
--
-- A trava do caso aberto e da ordem é a da guarda da apuração (20261224243000: privado.casos_que_prendem e ordens_que_prendem). Sem
-- ela no banco, esta rotina não apaga nada: tudo o que venceu aparece como preso por 'sem_guarda'.
--
-- Para ver o que a rotina vai apagar, sem apagar: select * from privado.ocorrencias_vencidas(). A rotina usa essa mesma lista.
--
-- Volta: devolver o passo 'anonimizacao_ocorrencias_antigas' a privado.executar_retencao_diaria e recriar
-- privado.anonimizar_ocorrencias_antigas (20261108100000). O que já foi apagado não volta.

select set_config('lock_timeout', '2s', true);

-- ── 1. O suporte que fica 5 anos ──────────────────────────────────────────────
-- O suporte sobre um turno denunciado é reconhecido sozinho. Os outros, a equipe marca.

create table privado.suporte_guarda_longa (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  motivo        text not null constraint suporte_guarda_longa_motivo check (motivo in ('denuncia', 'pedido_de_dados')),
  marcada_por   uuid not null references public.usuario (id),
  marcada_em    timestamptz not null default privado.agora()
);
comment on table privado.suporte_guarda_longa is
  'Pedidos de suporte que ficam 5 anos, e não 12 meses, por estarem ligados a uma denúncia ou a um pedido da pessoa sobre os dados dela. Só privado.operacao_marcar_suporte escreve aqui.';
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

-- ── 3. O prazo de cada uma ────────────────────────────────────────────────────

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
      if o.resolvido_em is null then
        espera := 'sem_resposta';
      elsif exists (select 1 from privado.suporte_guarda_longa g where g.ocorrencia_id = o.id)
            or exists (select 1 from public.ocorrencia d where d.tipo = 'denuncia' and d.turno_id = o.turno_id) then
        classe := 'suporte_ligado';
        vence_em := o.resolvido_em + interval '5 years';
      else
        vence_em := o.resolvido_em + interval '12 months';
      end if;

    when o.tipo = 'revisao_despacho' then
      classe := 'revisao_despacho';
      if o.resolvido_em is null then
        espera := 'sem_resposta';
      else
        select u.anonimizado_em into v_excluiu from public.usuario u where u.id = o.autor_id;
        vence_em := least(o.resolvido_em, v_excluiu) + interval '5 years';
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
      elsif classe = 'conta_reativada' and exists (select 1 from public.ocorrencia s
                                                    where s.tipo = 'suspensao' and s.usuario_id = o.usuario_id and s.criada_em <= o.criada_em) then
        -- Ela diz quando a suspensão acabou: sai depois dela.
        espera := 'suspensao_guardada';
      else
        vence_em := greatest(o.criada_em, v_turno) + interval '5 years';
      end if;

    else
      espera := 'sem_classe';
  end case;
  return next;
end $$;
comment on function privado.prazo_da_ocorrencia(uuid) is
  'A classe da ocorrência, o dia em que ela vence e, sem data, o que ela espera: sem_resposta, suspensao_sem_fim, suspensao_guardada ou sem_classe. O que não tem classe nunca sai. Fonte única dos prazos de G1 e G2 (Jurídico, 24/12/2026).';

-- ── 4. O que prende ───────────────────────────────────────────────────────────

-- O que a guarda da apuração já sabe da própria ocorrência, e mais as que estão no mesmo turno ou na mesma chamada de um caso aberto,
-- e as da pessoa que tem contestação aberta: é delas que a contestação trata.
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
  execute format('select cardinality(%s(''ocorrencia'', $1)) > 0, cardinality(%s(''ocorrencia'', $1)) > 0', v_ordens::oid::regproc, v_casos::oid::regproc)
    into v_ordem, v_caso using p_ocorrencia;
  if v_ordem then
    return 'ordem';
  end if;
  if v_caso
     or exists (
       select 1
         from public.ocorrencia o
         join public.ocorrencia a on a.id <> o.id and a.tipo in ('denuncia', 'contestacao') and a.resolvido_em is null
        where o.id = p_ocorrencia
          and (a.turno_id = o.turno_id
               or a.chamada_id = o.chamada_id
               or o.posicao_id in (a.posicao_id, (select t.posicao_id from public.turno t where t.id = a.turno_id))
               or (a.tipo = 'contestacao' and a.usuario_id in (o.usuario_id, o.autor_id)))) then
    return 'apuracao';
  end if;
  return null;
end $$;

-- ── 5. A lista e a rotina ─────────────────────────────────────────────────────

create function privado.ocorrencias_vencidas(p_ocorrencia uuid default null)
returns table (ocorrencia_id uuid, tipo public.tipo_ocorrencia, classe text, criada_em timestamptz, vence_em timestamptz, presa_por text)
language sql stable security definer set search_path to '' as $$
  select o.id, o.tipo, p.classe, o.criada_em, p.vence_em, privado.o_que_prende_a_ocorrencia(o.id)
    from public.ocorrencia o
   cross join lateral privado.prazo_da_ocorrencia(o.id) p
   where (p_ocorrencia is null or o.id = p_ocorrencia)
     -- Nenhum prazo é menor que 12 meses. O piso vale mesmo que a conta de cima mude.
     and o.criada_em <= privado.agora() - interval '12 months'
     and p.vence_em <= privado.agora()
   order by o.criada_em, o.id
$$;
comment on function privado.ocorrencias_vencidas(uuid) is
  'O que a rotina diária vai apagar, linha por linha, e o que está vencido mas preso (presa_por: apuracao, ordem ou sem_guarda). Só lê. privado.apagar_ocorrencias_vencidas usa esta mesma lista.';

create function privado.apagar_ocorrencias_vencidas(p_limite integer default 500)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_limite   integer := least(greatest(coalesce(p_limite, 500), 1), 5000);
  v_apagadas jsonb := '{}'::jsonb;
  v_total    integer := 0;
  v_citadas  integer := 0;
  r          record;
begin
  perform set_config('privado.retencao', 'on', true);
  -- Duas voltas: a reativação só vence depois que a suspensão dela saiu.
  for i in 1 .. 2 loop
    v_citadas := 0;
    for r in select v.ocorrencia_id as id, v.classe from privado.ocorrencias_vencidas() v where v.presa_por is null limit v_limite - v_total loop
      perform 1 from public.ocorrencia o where o.id = r.id for update skip locked;
      -- Com a linha travada, confere de novo: um caso pode ter aberto enquanto a lista era feita.
      continue when not found or not exists (select 1 from privado.ocorrencias_vencidas(r.id) v where v.presa_por is null);
      begin
        delete from privado.auditoria_ciclo a where a.entidade = 'ocorrencia' and a.entidade_id = r.id;
        delete from public.ocorrencia o where o.id = r.id;
        v_total := v_total + 1;
        v_apagadas := v_apagadas || jsonb_build_object(r.classe, coalesce((v_apagadas ->> r.classe)::int, 0) + 1);
      exception when foreign_key_violation then
        -- Outro registro ainda aponta para ela (a vaga oculta, a falta anulada): sai depois dele.
        v_citadas := v_citadas + 1;
      end;
    end loop;
    exit when v_total >= v_limite;
  end loop;
  perform set_config('privado.retencao', 'off', true);

  return jsonb_build_object(
    'apagadas',   v_total,
    'por_classe', v_apagadas,
    'citadas',    v_citadas,
    'presas',     (select count(*) from privado.ocorrencias_vencidas() v where v.presa_por is not null),
    'sem_prazo',  (select count(*) from public.ocorrencia o cross join lateral privado.prazo_da_ocorrencia(o.id) p where p.espera = 'sem_classe'));
end $$;
comment on function privado.apagar_ocorrencias_vencidas(integer) is
  'Apaga as ocorrências de privado.ocorrencias_vencidas() que nada prende, com a trilha delas. Devolve só contagens: por classe, as que outro registro ainda cita, as presas e as que não têm classe (essas nunca saem). Passo da rotina diária.';

-- ── 6. Na rotina diária, no lugar do passo antigo ─────────────────────────────

do $passo$
declare
  c_antes constant text := '[''anonimizacao_ocorrencias_antigas'', ''privado.anonimizar_ocorrencias_antigas(5, 500)'']';
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'executar_retencao_diaria mudou: confira onde entra o passo das ocorrências';
  end if;
  execute replace(v_def, c_antes, '[''ocorrencias_vencidas'',             ''privado.apagar_ocorrencias_vencidas(500)'']');
end $passo$;

drop function privado.anonimizar_ocorrencias_antigas(integer, integer);

revoke all on function privado.operacao_marcar_suporte(uuid, text, uuid), privado.fim_da_suspensao(uuid), privado.prazo_da_ocorrencia(uuid),
  privado.o_que_prende_a_ocorrencia(uuid), privado.ocorrencias_vencidas(uuid), privado.apagar_ocorrencias_vencidas(integer)
  from public, anon, authenticated, service_role;
grant execute on function privado.operacao_marcar_suporte(uuid, text, uuid), privado.ocorrencias_vencidas(uuid),
  privado.apagar_ocorrencias_vencidas(integer) to service_role;
