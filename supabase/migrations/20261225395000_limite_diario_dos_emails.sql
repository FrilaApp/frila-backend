-- Limite diário do recibo por e-mail.
--
--   * Só o segundo recibo em diante, no mesmo dia (UTC), de quem denuncia com a conta, tem limite. Passou do limite do dia, ele não
--     sai: o pedido se conclui, e a ocorrência fica anotada com `recibo_fora_do_limite`, sem dado pessoal.
--   * Saem sempre a primeira confirmação do dia de cada conta, o recibo de caso urgente, o de quem não tem conta, a decisão, a resposta
--     pronta, o pedido de dado, o aviso de segurança da conta, os alertas e os e-mails à equipe.
--   * O valor é gravado na operação (privado.mudar_limite_de_recibo_com_conta), com histórico. Sem ele, tudo sai como antes.
--   * O recibo de quem não tem conta não para no limite diário do aviso: valem os limites por endereço, por origem e por hora.
--
-- Volta: supabase/operacao/voltar-limite-diario-dos-emails.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O valor ────────────────────────────────────────────────────────────────

create table privado.recibo_limite (
  unica       boolean primary key default true,
  por_dia     integer not null,
  operador_id uuid not null references public.usuario (id),
  motivo      text not null,
  mudado_em   timestamptz not null default privado.agora(),
  constraint recibo_limite_uma_linha check (unica),
  constraint recibo_limite_por_dia   check (por_dia >= 0)
);
comment on column privado.recibo_limite.por_dia is
  'Quantos recibos a mais, além da primeira confirmação de cada conta, saem num dia UTC, somando todas as contas.';

create table privado.recibo_limite_historico (
  id        bigint generated always as identity primary key,
  valores   jsonb not null,
  criado_em timestamptz not null default privado.agora()
);

alter table privado.recibo_limite enable row level security;
alter table privado.recibo_limite_historico enable row level security;
revoke all on privado.recibo_limite, privado.recibo_limite_historico from public, anon, authenticated, service_role;

create function privado.mudar_limite_de_recibo_com_conta(p_por_dia integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.recibo_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if p_por_dia is null then
    perform public.erro(422, 'campo_obrigatorio', 'limite');
  end if;
  insert into privado.recibo_limite as l (por_dia, operador_id, motivo, mudado_em)
  values (p_por_dia, p_operador, btrim(p_motivo), privado.agora())
  on conflict (unica) do update
     set por_dia = excluded.por_dia, operador_id = excluded.operador_id, motivo = excluded.motivo, mudado_em = excluded.mudado_em
  returning l.* into v_linha;
  insert into privado.recibo_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;

-- ── 2. Se o recibo sai ────────────────────────────────────────────────────────
-- Conta os recibos que já saíram hoje e tinham limite: os de denúncia comum que não era a primeira do dia da conta. Sem trava: um a
-- mais ou a menos, quando duas rodadas perguntam juntas, não importa. Na dúvida, sai.
create function privado.recibo_pode_sair(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with hoje as (select date_trunc('day', privado.agora() at time zone 'UTC') at time zone 'UTC' as inicio),
  denuncias as (
    select o.id, o.email_autor_em,
           not privado.motivo_urgente(o.motivo) and d.automatico is null and not privado.denuncia_separada(o.id) as comum,
           exists (select 1 from public.ocorrencia x
                    where x.autor_id = o.autor_id and x.criada_em >= (date_trunc('day', o.criada_em at time zone 'UTC') at time zone 'UTC')
                      and (x.criada_em, x.id) < (o.criada_em, o.id)) as tem_anterior
      from public.ocorrencia o left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id, hoje h
     where o.tipo = 'denuncia' and o.autor_id is not null and (o.id = p_ocorrencia or o.email_autor_em >= h.inicio)
  )
  select coalesce((
    select not a.comum or not a.tem_anterior
        or (select count(*) from denuncias b where b.id <> a.id and b.comum and b.tem_anterior) < l.por_dia
      from denuncias a, privado.recibo_limite l
     where a.id = p_ocorrencia), true)
$$;

revoke all on function privado.mudar_limite_de_recibo_com_conta(integer, uuid, text), privado.recibo_pode_sair(uuid)
  from public, anon, authenticated, service_role;
grant execute on function privado.mudar_limite_de_recibo_com_conta(integer, uuid, text), privado.recibo_pode_sair(uuid) to service_role;

-- ── 3. O recibo de quem não tem conta ─────────────────────────────────────────
-- Deixa de parar no limite diário do aviso. É contado como antes, enquanto cabe no limite dele; passando disso sai do mesmo jeito,
-- sem contar, para o lugar dos alertas à equipe não mudar. A troca é conferida: texto diferente para a migração.

comment on column privado.aviso_sem_conta_limite.emails_recibo is 'Até onde o recibo entra na conta do dia. Passando disso, ele sai sem contar.';

do $troca$
declare
  c_funcao constant regprocedure := 'privado.notificar_conteudo(jsonb,text)';
  c_antes constant text := E'      update privado.aviso_sem_conta s\n'
    || E'         set recibo = privado.gastar_email_do_aviso(1, (select l.emails_recibo from privado.aviso_sem_conta_limite l))\n'
    || E'       where s.ocorrencia_id = v_id;';
  c_depois constant text := E'      perform privado.gastar_email_do_aviso(1, (select l.emails_recibo from privado.aviso_sem_conta_limite l));\n'
    || E'      update privado.aviso_sem_conta s set recibo = true where s.ocorrencia_id = v_id;';
  v_def text := pg_get_functiondef(c_funcao);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception '% não está como se esperava', c_funcao;
  end if;
  execute replace(v_def, c_antes, c_depois);
end $troca$;

-- ── 4. O aviso sem conta conta todo e-mail ────────────────────────────────────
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
  delete from privado.aviso_sem_conta_gasto_a_parte p where p.dia < v_dias[1] - 35;
  return true;
exception when lock_not_available then
  raise warning 'aviso sem conta: e-mail sem a fila';
  if p_ate is null then
    insert into privado.aviso_sem_conta_gasto_a_parte (dia, emails) select distinct d, p_quantos from unnest(v_dias) d;
  end if;
  return false;
end $$;
