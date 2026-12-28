-- Limite diário dos avisos por e-mail. O provedor tem um teto por dia, e o mesmo teto serve o código de entrada.
--
--   * O recibo e o aviso comum pedem lugar antes de sair. Sem lugar, saem da fila e esperam o dia seguinte (UTC, como o teto do
--     provedor), um por minuto e na ordem. O recibo que já não serve vence sem sair.
--   * O alerta do servidor, o caso urgente, o aviso com prazo e o código da área da equipe saem sempre, e são contados depois.
--   * A denúncia entra sempre. De conta logada que passou do limite, a equipe a lê num e-mail junto, por intervalo; o primeiro caso
--     urgente de um conteúdo sai sozinho e na hora.
--   * Os valores são gravados na operação (privado.mudar_limite_de_email), com histórico. Sem eles, os e-mails saem como antes.
--
-- Isto limita o lado dos avisos. Os pedidos de código ao Auth não passam pelo banco.
-- Volta: supabase/operacao/voltar-limite-diario-dos-emails.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. Os valores e a conta ───────────────────────────────────────────────────

create table privado.email_limite (
  unica              boolean primary key default true,
  avisos_por_dia     integer not null,
  recibos_por_dia    integer not null,
  denuncia_por_conta integer not null,
  denuncia_no_dia    integer not null,
  junto_horas        integer not null,
  operador_id        uuid not null references public.usuario (id),
  motivo             text not null,
  mudado_em          timestamptz not null default privado.agora(),
  constraint email_limite_uma_linha check (unica),
  constraint email_limite_avisos    check (recibos_por_dia >= 0 and avisos_por_dia >= recibos_por_dia),
  constraint email_limite_denuncias check (denuncia_por_conta > 0 and denuncia_no_dia > 0),
  constraint email_limite_junto     check (junto_horas between 1 and 24)
);
comment on column privado.email_limite.avisos_por_dia is 'O aviso comum sai enquanto o gasto do dia, com ele, não passar daqui.';
comment on column privado.email_limite.recibos_por_dia is 'O mesmo, para o recibo, que para primeiro.';
comment on column privado.email_limite.denuncia_por_conta is 'Denúncias de uma conta, por dia, com e-mail próprio.';
comment on column privado.email_limite.denuncia_no_dia is 'O mesmo, somando todas as contas.';
comment on column privado.email_limite.junto_horas is 'De quantas em quantas horas sai, no máximo, o e-mail junto da equipe.';

create table privado.email_limite_historico (
  id        bigint generated always as identity primary key,
  valores   jsonb not null,
  criado_em timestamptz not null default privado.agora()
);

-- Uma linha por destinatário, só de inserção: contar nunca espera a gravação de outra conta.
create table privado.email_gasto (
  id        bigint generated always as identity primary key,
  dia       date not null,
  classe    text not null,
  criado_em timestamptz not null default privado.agora(),
  constraint email_gasto_classe check (classe in ('critico', 'prazo', 'codigo', 'comum', 'recibo'))
);
create index email_gasto_por_dia on privado.email_gasto (dia);
comment on table privado.email_gasto is 'Quantos e-mails saíram em cada dia UTC, e de que classe. Sem destinatário nem conteúdo.';

-- O pedido que espera o dia seguinte, fora da fila: a fila parada continua sendo sinal de defeito.
create table privado.email_adiado (
  id       bigint generated always as identity primary key,
  mensagem jsonb not null,
  sair_em  timestamptz not null
);
comment on table privado.email_adiado is 'Pedidos de e-mail que não couberam no dia: o mesmo corpo da fila (só identificadores) e a hora do pedido original.';

create table privado.email_junto (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  criado_em     timestamptz not null default privado.agora(),
  avisado_em    timestamptz
);
comment on table privado.email_junto is 'Denúncias que passaram do limite de e-mails próprios, à espera do e-mail junto da equipe.';

alter table privado.email_limite enable row level security;
alter table privado.email_limite_historico enable row level security;
alter table privado.email_gasto enable row level security;
alter table privado.email_adiado enable row level security;
alter table privado.email_junto enable row level security;
revoke all on privado.email_limite, privado.email_limite_historico, privado.email_gasto, privado.email_adiado, privado.email_junto
  from public, anon, authenticated, service_role;

create function privado.mudar_limite_de_email(p_avisos integer, p_recibos integer, p_por_conta integer, p_no_dia integer, p_junto_horas integer,
                                              p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.email_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if num_nulls(p_avisos, p_recibos, p_por_conta, p_no_dia, p_junto_horas) > 0 then
    perform public.erro(422, 'campo_obrigatorio', 'limite');
  end if;
  insert into privado.email_limite as l (avisos_por_dia, recibos_por_dia, denuncia_por_conta, denuncia_no_dia, junto_horas, operador_id, motivo, mudado_em)
  values (p_avisos, p_recibos, p_por_conta, p_no_dia, p_junto_horas, p_operador, btrim(p_motivo), privado.agora())
  on conflict (unica) do update
     set avisos_por_dia = excluded.avisos_por_dia, recibos_por_dia = excluded.recibos_por_dia, denuncia_por_conta = excluded.denuncia_por_conta,
         denuncia_no_dia = excluded.denuncia_no_dia, junto_horas = excluded.junto_horas, operador_id = excluded.operador_id,
         motivo = excluded.motivo, mudado_em = excluded.mudado_em
  returning l.* into v_linha;
  insert into privado.email_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;

-- ── 2. Contar e pedir lugar ───────────────────────────────────────────────────

create function privado.contar_email(p_classe text)
returns void language sql security definer set search_path to '' as $$
  insert into privado.email_gasto (dia, classe) values ((privado.agora() at time zone 'UTC')::date, p_classe)
$$;

create function privado.email_sem_lugar(p_classe text)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select (select count(*) from privado.email_gasto g where g.dia = (privado.agora() at time zone 'UTC')::date)
                          >= case p_classe when 'recibo' then l.recibos_por_dia else l.avisos_por_dia end
                     from privado.email_limite l), false)
$$;

-- Passou de 48 horas, ou o prazo em horas que o recibo da denúncia promete já passou.
create function privado.recibo_vencido(p_mensagem jsonb, p_pedido_em timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select p_pedido_em < privado.agora() - interval '48 hours'
      or (p_mensagem ->> 'tipo' = 'denuncia'
          and exists (select 1 from public.ocorrencia o left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                       where o.id = (p_mensagem ->> 'ocorrencia_id')::uuid
                         and (privado.motivo_urgente(o.motivo) or d.automatico is not null)
                         and privado.denuncia_decidir_ate(o.id) < privado.agora()))
$$;

-- Só para o que pode esperar. Um por vez: dois no último lugar não passam os dois.
create function privado.reservar_email(p_msg_id bigint, p_classe text)
returns text language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_mensagem jsonb;
  v_pedido   timestamptz;
begin
  if p_classe is null or p_classe not in ('comum', 'recibo') then
    raise exception 'classe_sem_lugar_a_pedir' using errcode = '22023';
  end if;
  -- Sem valor gravado nada muda, e uma conta que falha não segura o e-mail.
  if not exists (select 1 from privado.email_limite) then
    begin
      perform privado.contar_email(p_classe);
    exception when others then
      raise warning 'email: saiu sem contar (%)', sqlstate;
    end;
    return 'envia';
  end if;
  select q.message, coalesce((q.message ->> 'pedido_em')::timestamptz, q.enqueued_at) into v_mensagem, v_pedido
    from pgmq.q_email q where q.msg_id = p_msg_id;
  if p_classe = 'recibo' and privado.recibo_vencido(v_mensagem, v_pedido) then
    return 'vencido';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('email: lugar no dia', 0));
  if privado.email_sem_lugar(p_classe) then
    return 'sem_lugar';
  end if;
  perform privado.contar_email(p_classe);
  return 'envia';
end $$;

-- ── 3. O que espera o dia seguinte ────────────────────────────────────────────

create function privado.adiar_email(p_msg_id bigint)
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.email_adiado (mensagem, sair_em)
  select q.message || jsonb_build_object('pedido_em', coalesce((q.message ->> 'pedido_em')::timestamptz, q.enqueued_at)),
         (((privado.agora() at time zone 'UTC')::date + 1)::timestamp at time zone 'UTC')
    from pgmq.q_email q where q.msg_id = p_msg_id;
  if found then
    perform pgmq.archive('email', p_msg_id);
  end if;
end $$;

-- ── 4. A denúncia de conta logada ─────────────────────────────────────────────

create function privado.limite_do_email_da_denuncia(p_ocorrencia uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_l        privado.email_limite%rowtype;
  v_inicio   timestamptz;
  v_urgente  boolean;
  v_repetida boolean := false;
  v_acima    boolean := false;
  v_ja       boolean := false;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia and o.tipo = 'denuncia';
  if not found then
    return jsonb_build_object('urgente', false, 'repetida', false, 'acima', false, 'ja_respondida', false);
  end if;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;
  v_urgente := privado.motivo_urgente(v_o.motivo) or v_d.automatico is not null or privado.denuncia_separada(v_o.id);

  -- Repetição é o mesmo alvo com um caso urgente ainda aberto. Fato novo (a vítima avisa, ou fala de criança) não é repetição.
  if v_urgente and not privado.denuncia_separada(v_o.id) and v_d.papel is distinct from 'vitima' and v_d.papel is distinct from 'representante'
     and v_d.parece_menor is distinct from 'sim' then
    v_repetida := exists (
      select 1 from public.ocorrencia x left join privado.denuncia_detalhe y on y.ocorrencia_id = x.id
       where x.tipo = 'denuncia' and x.resolvido_em is null and (x.criada_em, x.id) < (v_o.criada_em, v_o.id)
         and (privado.motivo_urgente(x.motivo) or y.automatico is not null)
         and (y.escondido_id = v_d.escondido_id
              or (x.usuario_id, x.estabelecimento_id, x.midia_id, x.chamada_id, x.turno_id, y.vaga_id, y.conteudo)
                 is not distinct from (v_o.usuario_id, v_o.estabelecimento_id, v_o.midia_id, v_o.chamada_id, v_o.turno_id, v_d.vaga_id, v_d.conteudo)));
  end if;

  select * into v_l from privado.email_limite l;
  if found and v_o.autor_id is not null then
    v_inicio := date_trunc('day', v_o.criada_em at time zone 'UTC') at time zone 'UTC';
    v_acima := (select count(*) from public.ocorrencia x
                 where x.tipo = 'denuncia' and x.autor_id = v_o.autor_id and x.criada_em >= v_inicio
                   and (x.criada_em, x.id) < (v_o.criada_em, v_o.id)) >= v_l.denuncia_por_conta
            or (select count(*) from public.ocorrencia x
                 where x.tipo = 'denuncia' and x.autor_id is not null and x.criada_em >= v_inicio
                   and (x.criada_em, x.id) < (v_o.criada_em, v_o.id)) >= v_l.denuncia_no_dia;
    v_ja := exists (select 1 from public.ocorrencia x
                     where x.tipo = 'denuncia' and x.autor_id = v_o.autor_id and x.criada_em >= v_inicio and x.id <> v_o.id
                       and x.email_autor_em is not null
                       and (x.usuario_id, x.estabelecimento_id, x.midia_id, x.chamada_id, x.turno_id)
                           is not distinct from (v_o.usuario_id, v_o.estabelecimento_id, v_o.midia_id, v_o.chamada_id, v_o.turno_id));
  end if;
  return jsonb_build_object('urgente', v_urgente, 'repetida', v_repetida, 'acima', v_acima, 'ja_respondida', v_ja);
end $$;

-- Um e-mail por intervalo, com os protocolos. O que a equipe já encerrou não entra.
create function privado.avisar_denuncias_juntas()
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_horas  integer := coalesce((select l.junto_horas from privado.email_limite l), 1);
  v_ids    uuid[];
  v_quais  jsonb;
  v_quantas integer;
  v_ate    timestamptz;
begin
  perform pg_advisory_xact_lock(hashtextextended('email: junto', 0));
  if exists (select 1 from privado.alerta_emitido a
              where a.codigo = 'denuncias_juntas' and a.ultimo_em > privado.agora() - make_interval(hours => v_horas)) then
    return false;
  end if;
  update privado.email_junto j set avisado_em = privado.agora()
    from public.ocorrencia o
   where o.id = j.ocorrencia_id and j.avisado_em is null and o.resolvido_em is not null;

  select array_agg(x.id order by x.criada_em, x.id), jsonb_agg(left(replace(x.id::text, '-', ''), 8) order by x.criada_em, x.id),
         count(*), min(privado.denuncia_decidir_ate(x.id))
    into v_ids, v_quais, v_quantas, v_ate
    from (select o.id, o.criada_em from privado.email_junto j join public.ocorrencia o on o.id = j.ocorrencia_id
           where j.avisado_em is null order by o.criada_em, o.id limit 50) x;
  if v_ids is null
     or not privado.emitir_alerta('denuncias_juntas', jsonb_build_object('quantas', v_quantas, 'protocolos', v_quais,
                                  'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))) then
    return false;
  end if;
  update privado.email_junto j set avisado_em = privado.agora() where j.ocorrencia_id = any (v_ids);
  return true;
end $$;

create function privado.juntar_denuncia(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.email_junto (ocorrencia_id) values (p_ocorrencia) on conflict (ocorrencia_id) do nothing;
  perform privado.avisar_denuncias_juntas();
end $$;

-- ── 5. A rotina ───────────────────────────────────────────────────────────────

create function privado.andar_emails_adiados()
returns void language plpgsql security definer set search_path to '' as $$
declare
  v privado.email_adiado%rowtype;
  v_classe text;
begin
  -- O recibo que passou de 48 horas não sai. O aviso de segurança da conta não vence.
  delete from privado.email_adiado a
   where a.mensagem ->> 'tipo' <> 'identidade_social_vinculada'
     and (a.mensagem ->> 'pedido_em')::timestamptz < privado.agora() - interval '48 hours';

  -- Um por rodada, o mais antigo primeiro: sem rajada e na ordem.
  select * into v from privado.email_adiado a where a.sair_em <= privado.agora() order by a.id limit 1 for update skip locked;
  if found then
    v_classe := case v.mensagem ->> 'tipo' when 'identidade_social_vinculada' then 'comum' else 'recibo' end;
    if not privado.email_sem_lugar(v_classe) then
      delete from privado.email_adiado a where a.id = v.id;
      perform pgmq.send('email', v.mensagem);
    end if;
  end if;

  perform privado.avisar_denuncias_juntas();
  delete from privado.email_gasto g where g.dia < (privado.agora() at time zone 'UTC')::date - 35;
  delete from privado.email_junto j where j.avisado_em < privado.agora() - interval '35 days';
end $$;

select cron.schedule('andar_emails_adiados', '* * * * *', 'select privado.andar_emails_adiados()');

-- ── 6. O aviso sem conta conta também quando a fila dele demora ───────────────
-- O e-mail que sai de qualquer jeito (o junto, o de quem publicou) não pode ficar de fora da conta porque outra gravação segurou a
-- linha do dia: vai numa conta à parte, só de inserção, que a conferência soma.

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

revoke all on function privado.mudar_limite_de_email(integer, integer, integer, integer, integer, uuid, text), privado.contar_email(text),
  privado.email_sem_lugar(text), privado.recibo_vencido(jsonb, timestamptz), privado.reservar_email(bigint, text), privado.adiar_email(bigint),
  privado.limite_do_email_da_denuncia(uuid), privado.avisar_denuncias_juntas(), privado.juntar_denuncia(uuid), privado.andar_emails_adiados()
  from public, anon, authenticated, service_role;
grant execute on function privado.mudar_limite_de_email(integer, integer, integer, integer, integer, uuid, text), privado.contar_email(text),
  privado.reservar_email(bigint, text), privado.adiar_email(bigint), privado.limite_do_email_da_denuncia(uuid), privado.juntar_denuncia(uuid)
  to service_role;
