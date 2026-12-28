-- Limite diário dos e-mails de aviso.
--
--   * O recibo e o aviso comum pedem lugar antes de sair. Sem lugar, esperam na própria fila até a virada do dia (UTC), na ordem.
--     O recibo com mais de 48 horas não sai.
--   * O lugar é do pedido e do destinatário: repetir a leitura ou a tentativa não ocupa outro, e não manda duas vezes.
--   * Saem sempre, e são contados depois de registrada a entrega: o alerta do servidor, a decisão, o aviso à equipe, o recibo de caso
--     urgente e a primeira confirmação do dia de cada conta.
--   * Os valores são gravados na operação (privado.mudar_limite_de_email), com histórico. Sem eles, os e-mails saem como antes.
--
-- Volta: supabase/operacao/voltar-limite-diario-dos-emails.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. Os valores e a conta ───────────────────────────────────────────────────

create table privado.email_limite (
  unica           boolean primary key default true,
  avisos_por_dia  integer not null,
  recibos_por_dia integer not null,
  operador_id     uuid not null references public.usuario (id),
  motivo          text not null,
  mudado_em       timestamptz not null default privado.agora(),
  constraint email_limite_uma_linha check (unica),
  constraint email_limite_avisos    check (recibos_por_dia >= 0 and avisos_por_dia >= recibos_por_dia)
);
comment on column privado.email_limite.avisos_por_dia is 'O aviso comum sai enquanto o gasto do dia, com ele, não passar daqui.';
comment on column privado.email_limite.recibos_por_dia is 'O mesmo, para o recibo, que para primeiro.';

create table privado.email_limite_historico (
  id        bigint generated always as identity primary key,
  valores   jsonb not null,
  criado_em timestamptz not null default privado.agora()
);

-- Uma linha por e-mail contado. O que pediu lugar leva o pedido e o destino; o que saiu sem pedir, não.
create table privado.email_gasto (
  id           bigint generated always as identity primary key,
  dia          date not null,
  classe       text not null,
  msg_id       bigint,
  destino      text,
  em_curso_ate timestamptz,
  criado_em    timestamptz not null default privado.agora(),
  constraint email_gasto_classe check (classe in ('critico', 'prazo', 'equipe', 'comum', 'recibo'))
);
create index email_gasto_por_dia on privado.email_gasto (dia);
create unique index email_gasto_do_pedido on privado.email_gasto (msg_id, destino, dia) where msg_id is not null;
comment on table privado.email_gasto is 'Quantos e-mails saíram em cada dia UTC, e de que classe. Sem destinatário nem conteúdo.';
comment on column privado.email_gasto.em_curso_ate is 'Até quando outra leitura do mesmo pedido espera. Nulo: a tentativa não saiu, e o lugar fica para a próxima.';

-- A mensagem que espera de propósito. O monitor de fila parada só a ignora enquanto a espera está no prazo.
create table privado.email_espera (
  msg_id   bigint primary key,
  volta_em timestamptz not null
);
comment on table privado.email_espera is 'Pedidos de e-mail que esperam lugar no dia, e quando voltam a ser lidos.';

alter table privado.email_limite enable row level security;
alter table privado.email_limite_historico enable row level security;
alter table privado.email_gasto enable row level security;
alter table privado.email_espera enable row level security;
revoke all on privado.email_limite, privado.email_limite_historico, privado.email_gasto, privado.email_espera
  from public, anon, authenticated, service_role;

create function privado.mudar_limite_de_email(p_avisos integer, p_recibos integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.email_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if num_nulls(p_avisos, p_recibos) > 0 then
    perform public.erro(422, 'campo_obrigatorio', 'limite');
  end if;
  insert into privado.email_limite as l (avisos_por_dia, recibos_por_dia, operador_id, motivo, mudado_em)
  values (p_avisos, p_recibos, p_operador, btrim(p_motivo), privado.agora())
  on conflict (unica) do update
     set avisos_por_dia = excluded.avisos_por_dia, recibos_por_dia = excluded.recibos_por_dia,
         operador_id = excluded.operador_id, motivo = excluded.motivo, mudado_em = excluded.mudado_em
  returning l.* into v_linha;
  insert into privado.email_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;

-- ── 2. Contar e pedir lugar ───────────────────────────────────────────────────

-- Depois de sair. Prazo curto: uma conta presa não segura quem chama.
create function privado.contar_email(p_classe text)
returns void language sql security definer set search_path to '' set lock_timeout to '1s' as $$
  insert into privado.email_gasto (dia, classe) values ((privado.agora() at time zone 'UTC')::date, p_classe)
$$;

-- Perto da virada o e-mail pode sair no dia seguinte: o lugar vale nos dois.
create function privado.dias_do_email()
returns date[] language sql stable security definer set search_path to '' as $$
  select array(select distinct d from unnest(array[(privado.agora() at time zone 'UTC')::date,
                                                    ((privado.agora() + interval '5 minutes') at time zone 'UTC')::date]) d order by d)
$$;

create function privado.email_sem_lugar(p_classe text, p_dia date)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select (select count(*) from privado.email_gasto g where g.dia = p_dia)
                          >= case p_classe when 'recibo' then l.recibos_por_dia else l.avisos_por_dia end
                     from privado.email_limite l), false)
$$;

-- Só para o que pode esperar. Um por vez: dois no último lugar não passam os dois.
create function privado.reservar_email(p_msg_id bigint, p_destino text, p_classe text)
returns text language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_pedido timestamptz;
  v_dias   date[] := privado.dias_do_email();
  v_dia    date;
begin
  if p_classe is null or p_classe not in ('comum', 'recibo') or p_msg_id is null or p_destino is null then
    raise exception 'pedido_de_lugar_invalido' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('email: lugar no dia', 0));
  -- Outra leitura do mesmo pedido ainda está mandando.
  if exists (select 1 from privado.email_gasto g
              where g.msg_id = p_msg_id and g.destino = p_destino and g.em_curso_ate > privado.agora()) then
    return 'ocupado';
  end if;
  -- Sem valor gravado nada vence e todos têm lugar.
  if exists (select 1 from privado.email_limite) then
    select q.enqueued_at into v_pedido from pgmq.q_email q where q.msg_id = p_msg_id;
    if p_classe = 'recibo' and v_pedido < privado.agora() - interval '48 hours' then
      return 'vencido';
    end if;
    foreach v_dia in array v_dias loop
      if not exists (select 1 from privado.email_gasto g where g.msg_id = p_msg_id and g.destino = p_destino and g.dia = v_dia)
         and privado.email_sem_lugar(p_classe, v_dia) then
        return 'sem_lugar';
      end if;
    end loop;
  end if;
  insert into privado.email_gasto as g (dia, classe, msg_id, destino, em_curso_ate)
  select d, p_classe, p_msg_id, p_destino, privado.agora() + interval '5 minutes' from unnest(v_dias) d
  on conflict (msg_id, destino, dia) where msg_id is not null do update set em_curso_ate = excluded.em_curso_ate;
  delete from privado.email_gasto g where g.dia < v_dias[1] - 35;
  delete from privado.aviso_sem_conta_gasto_a_parte p where p.dia < v_dias[1] - 35;
  return 'envia';
end $$;

-- A tentativa não saiu: a próxima usa o mesmo lugar.
create function privado.devolver_lugar(p_msg_id bigint, p_destino text)
returns void language sql security definer set search_path to '' as $$
  update privado.email_gasto g set em_curso_ate = null where g.msg_id = p_msg_id and g.destino = p_destino
$$;

-- ── 3. O que espera o dia seguinte ────────────────────────────────────────────

-- A mensagem fica onde está e só deixa de ser lida até a virada. A ordem é a da fila, e cada uma à frente atrasa um minuto a volta.
create function privado.adiar_email(p_msg_id bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_volta timestamptz;
begin
  select (((privado.agora() at time zone 'UTC')::date + 1)::timestamp at time zone 'UTC')
         + least((select count(*) from pgmq.q_email a where a.msg_id < p_msg_id), 120) * interval '1 minute'
    into v_volta;
  if not exists (select 1 from pgmq.q_email q where q.msg_id = p_msg_id) then
    return;
  end if;
  perform pgmq.set_vt('email', p_msg_id, greatest(extract(epoch from v_volta - privado.agora())::integer, 0));
  insert into privado.email_espera (msg_id, volta_em) values (p_msg_id, v_volta)
  on conflict (msg_id) do update set volta_em = excluded.volta_em;
  delete from privado.email_espera e where e.volta_em < privado.agora() - interval '1 day';
end $$;

-- Espera marcada e no prazo: até 15 minutos depois da volta, o tempo que o monitor dá a qualquer mensagem.
create function privado.email_em_espera(p_msg_id bigint, p_agora timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.email_espera e where e.msg_id = p_msg_id and p_agora < e.volta_em + interval '15 minutes')
$$;

-- O monitor de fila parada não conta a que espera de propósito. Cada troca conferida: texto diferente para a migração.
do $troca$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.verificar_saude()',
     $a$select v_agora - min(enqueued_at) into v_idade_email from pgmq.q_email;$a$,
     $b$select v_agora - min(enqueued_at) into v_idade_email from pgmq.q_email q where not privado.email_em_espera(q.msg_id, v_agora);$b$),
    ('privado.consultar_saude_operacional(numeric,numeric,numeric,numeric,integer,integer,integer,integer)',
     $a$execute 'select extract(epoch from ($1 - min(enqueued_at)))::numeric from pgmq.q_email'$a$,
     $b$execute 'select extract(epoch from ($1 - min(enqueued_at)))::numeric from pgmq.q_email q where not privado.email_em_espera(q.msg_id, $1)'$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $troca$;

-- ── 4. O recibo que sai sempre ────────────────────────────────────────────────

-- Caso urgente, com ou sem conta, e a primeira confirmação do dia (UTC) de cada conta. Na dúvida, sai.
create function privado.recibo_sai_sempre(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((
    select privado.motivo_urgente(o.motivo) or d.automatico is not null or privado.denuncia_separada(o.id)
        or (o.autor_id is not null and not exists (
              select 1 from public.ocorrencia x
               where x.autor_id = o.autor_id and x.criada_em >= (date_trunc('day', o.criada_em at time zone 'UTC') at time zone 'UTC')
                 and (x.criada_em, x.id) < (o.criada_em, o.id)))
      from public.ocorrencia o left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.id = p_ocorrencia), true)
$$;

-- ── 5. O aviso sem conta conta todo e-mail ────────────────────────────────────
-- O e-mail que sai de qualquer jeito sempre entra na conta: com a linha do dia presa em outra gravação, vai numa conta à parte,
-- só de inserção, que a conferência soma.

create table privado.aviso_sem_conta_gasto_a_parte (
  id     bigint generated always as identity primary key,
  dia    date not null,
  emails integer not null
);
alter table privado.aviso_sem_conta_gasto_a_parte enable row level security;
revoke all on privado.aviso_sem_conta_gasto_a_parte from public, anon, authenticated, service_role;

create or replace function privado.gastar_email_do_aviso(p_quantos integer, p_ate integer)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '1s' as $$
declare
  v_dias date[] := array[(privado.agora() at time zone 'UTC')::date, ((privado.agora() + interval '10 minutes') at time zone 'UTC')::date];
begin
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
  if p_quantos + coalesce((select max(coalesce((select g.emails from privado.aviso_sem_conta_gasto g where g.dia = d), 0)
                                      + coalesce((select sum(p.emails) from privado.aviso_sem_conta_gasto_a_parte p where p.dia = d), 0))
                             from unnest(v_dias) d), 0) > p_ate then
    return false;
  end if;
  insert into privado.aviso_sem_conta_gasto as g (dia, emails)
  select distinct d, p_quantos from unnest(v_dias) d
  on conflict (dia) do update set emails = g.emails + excluded.emails;
  return true;
exception when lock_not_available then
  raise warning 'aviso sem conta: e-mail sem a fila';
  if p_ate is null then
    insert into privado.aviso_sem_conta_gasto_a_parte (dia, emails) select distinct d, p_quantos from unnest(v_dias) d;
  end if;
  return false;
end $$;

revoke all on function privado.mudar_limite_de_email(integer, integer, uuid, text), privado.contar_email(text), privado.dias_do_email(),
  privado.email_sem_lugar(text, date), privado.reservar_email(bigint, text, text), privado.devolver_lugar(bigint, text),
  privado.adiar_email(bigint), privado.email_em_espera(bigint, timestamptz), privado.recibo_sai_sempre(uuid)
  from public, anon, authenticated, service_role;
grant execute on function privado.mudar_limite_de_email(integer, integer, uuid, text), privado.contar_email(text),
  privado.reservar_email(bigint, text, text), privado.devolver_lugar(bigint, text), privado.adiar_email(bigint),
  privado.recibo_sai_sempre(uuid)
  to service_role;
