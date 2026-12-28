-- E-mails à equipe juntados por conta.
--
--   * Saem na hora, um a um, como antes: as primeiras denúncias do dia (UTC) de cada conta, todo caso urgente (motivo urgente, risco à
--     segurança, possível menor, o que o servidor já tratou sozinho, a foto denunciada por mais de uma conta e o separado), a que teve o
--     motivo trocado pela exclusão da conta e o aviso de quem não tem conta.
--   * As seguintes da mesma conta vão num e-mail só, de tempos em tempos, com o protocolo curto, o tipo e o prazo de cada uma. Elas
--     entram na fila da equipe na hora, com ou sem e-mail, e o prazo conta da denúncia.
--   * Na dúvida o e-mail sai na hora. O e-mail junto que falha é pedido de novo: a denúncia só deixa de estar pendente depois de o
--     envio ser aceito. Pendente há mais de três intervalos faz as próximas saírem uma a uma e dispara o alerta da equipe.
--   * Quantas saem uma a uma e de quanto em quanto tempo é gravado na operação (privado.mudar_email_junto_da_equipe), com histórico.
--     Sem valor gravado, tudo sai como antes.
--
-- Volta: supabase/operacao/voltar-emails-a-equipe-juntos.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O valor ────────────────────────────────────────────────────────────────

create table privado.equipe_junto (
  unica          boolean primary key default true,
  na_hora        integer not null,
  a_cada_minutos integer not null,
  operador_id    uuid not null references public.usuario (id),
  motivo         text not null,
  mudado_em      timestamptz not null default privado.agora(),
  constraint equipe_junto_uma_linha check (unica),
  constraint equipe_junto_na_hora   check (na_hora >= 0),
  constraint equipe_junto_intervalo check (a_cada_minutos between 5 and 240)
);
comment on column privado.equipe_junto.na_hora is 'Quantas denúncias de cada conta, por dia UTC, saem uma a uma.';
comment on column privado.equipe_junto.a_cada_minutos is 'De quantos em quantos minutos sai o e-mail junto de uma conta.';

create table privado.equipe_junto_historico (
  id        bigint generated always as identity primary key,
  valores   jsonb not null,
  gravado_em timestamptz not null default privado.agora()
);

-- ── 2. O que espera o e-mail junto ────────────────────────────────────────────

create table privado.denuncia_no_junto (
  ocorrencia_id uuid primary key references public.ocorrencia (id) on delete cascade,
  conta_id      uuid not null,
  incluida_em   timestamptz not null default privado.agora(),
  pedido_em     timestamptz,
  enviado_em    timestamptz
);
create index denuncia_no_junto_pendente on privado.denuncia_no_junto (conta_id) where enviado_em is null;
comment on table privado.denuncia_no_junto is
  'Denúncia cujo e-mail à equipe vai no junto da conta. Pendente enquanto enviado_em for nulo; a linha enviada sai depois de 35 dias.';

alter table privado.equipe_junto enable row level security;
alter table privado.equipe_junto_historico enable row level security;
alter table privado.denuncia_no_junto enable row level security;
revoke all on privado.equipe_junto, privado.equipe_junto_historico, privado.denuncia_no_junto
  from public, anon, authenticated, service_role;

create function privado.mudar_email_junto_da_equipe(p_na_hora integer, p_a_cada_minutos integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.equipe_junto%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if p_na_hora is null or p_a_cada_minutos is null then
    perform public.erro(422, 'campo_obrigatorio', 'limite');
  end if;
  insert into privado.equipe_junto as e (na_hora, a_cada_minutos, operador_id, motivo, mudado_em)
  values (p_na_hora, p_a_cada_minutos, p_operador, btrim(p_motivo), privado.agora())
  on conflict (unica) do update
     set na_hora = excluded.na_hora, a_cada_minutos = excluded.a_cada_minutos, operador_id = excluded.operador_id,
         motivo = excluded.motivo, mudado_em = excluded.mudado_em
  returning e.* into v_linha;
  insert into privado.equipe_junto_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;

-- ── 3. Se o e-mail desta denúncia espera o junto ──────────────────────────────
-- A posição no dia vem das próprias denúncias, não de um contador: duas rodadas respondem o mesmo.

create function privado.deixar_para_o_junto(p_ocorrencia uuid)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_o public.ocorrencia%rowtype;
  v_l privado.equipe_junto%rowtype;
begin
  -- Já anotada, continua no junto, mesmo que o valor mude: senão ela sairia duas vezes.
  if exists (select 1 from privado.denuncia_no_junto j where j.ocorrencia_id = p_ocorrencia) then
    return true;
  end if;
  select * into v_l from privado.equipe_junto;
  if not found then
    return false;
  end if;
  select * into v_o from public.ocorrencia o
   where o.id = p_ocorrencia and o.tipo = 'denuncia' and o.autor_id is not null and o.email_equipe_em is null;
  if not found
     or privado.motivo_urgente(v_o.motivo)
     -- Trocado pela exclusão da conta, já não se sabe qual era.
     or v_o.motivo in ('risco_seguranca', '[removido por exclusão de conta]')
     or privado.denuncia_separada(v_o.id)
     or exists (select 1 from privado.denuncia_detalhe d
                 where d.ocorrencia_id = v_o.id and (d.automatico is not null or d.parece_menor = 'nao_sei'))
     -- Foto denunciada por mais de uma conta: a soma a tira do ar.
     or exists (select 1 from privado.midia f where f.id = v_o.midia_id and f.denuncias_distintas >= 2) then
    return false;
  end if;
  if (select count(*) from public.ocorrencia x
       where x.tipo = 'denuncia' and x.autor_id = v_o.autor_id
         and x.criada_em >= (date_trunc('day', v_o.criada_em at time zone 'UTC') at time zone 'UTC')
         and (x.criada_em, x.id) < (v_o.criada_em, v_o.id)) < v_l.na_hora then
    return false;
  end if;
  -- Há pendente velho demais: o e-mail junto não está saindo.
  if exists (select 1 from privado.denuncia_no_junto j
              where j.enviado_em is null and j.incluida_em < privado.agora() - make_interval(mins => 3 * v_l.a_cada_minutos)) then
    return false;
  end if;
  insert into privado.denuncia_no_junto (ocorrencia_id, conta_id) values (v_o.id, v_o.autor_id) on conflict do nothing;
  return true;
end $$;

-- ── 4. A rotina que pede o e-mail junto ───────────────────────────────────────
-- Uma por vez. Um pedido por conta na fila; o que falhou é pedido de novo depois do intervalo.

create function privado.pedir_emails_juntos()
returns integer language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
declare
  v_desde timestamptz := privado.agora() - make_interval(mins => coalesce((select e.a_cada_minutos from privado.equipe_junto e), 0));
  v_conta  uuid;
  v_n      integer := 0;
  v_velhas integer;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('denuncias no junto', 0)) then
    return 0;
  end if;
  delete from privado.denuncia_no_junto j where j.enviado_em < privado.agora() - interval '35 days';
  -- Pendente velho: o e-mail junto não está saindo. Quem avisa é o alerta da equipe, um por hora.
  select count(*) into v_velhas from privado.denuncia_no_junto j, privado.equipe_junto e
   where j.enviado_em is null and j.incluida_em < privado.agora() - make_interval(mins => 3 * e.a_cada_minutos);
  if v_velhas > 0 then
    perform privado.emitir_alerta('email_junto_parado', v_velhas::numeric);
  end if;
  for v_conta in
    select j.conta_id from privado.denuncia_no_junto j
     where j.enviado_em is null
     group by j.conta_id
    having coalesce(max(j.pedido_em), min(j.incluida_em)) <= v_desde
  loop
    if not exists (select 1 from pgmq.q_email q
                    where q.message ->> 'tipo' = 'denuncias_juntas' and q.message ->> 'conta_id' = v_conta::text) then
      perform pgmq.send('email', jsonb_build_object('tipo', 'denuncias_juntas', 'conta_id', v_conta));
      update privado.denuncia_no_junto j set pedido_em = privado.agora() where j.conta_id = v_conta and j.enviado_em is null;
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

-- O que vai no e-mail: lido na hora de mandar. O prazo é o mesmo do alerta e da fila.
create function privado.lista_do_junto(p_conta uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('ocorrencia_id', o.id, 'motivo', o.motivo,
                                               'prazo_ate', privado.denuncia_prazo_ate(o.motivo, o.midia_id, o.criada_em))
                            -- Separada depois de anotada: o e-mail leva a marca do roteiro próprio.
                            || case when privado.denuncia_separada(o.id) then '{"separada": true}'::jsonb else '{}'::jsonb end
                            order by privado.denuncia_prazo_ate(o.motivo, o.midia_id, o.criada_em), o.criada_em, o.id), '[]'::jsonb)
    from privado.denuncia_no_junto j
    join public.ocorrencia o on o.id = j.ocorrencia_id
   where j.conta_id = p_conta and j.enviado_em is null
$$;

-- Depois de o envio ser aceito. Só o que foi na lista é marcado.
create function privado.junto_enviado(p_ocorrencias uuid[])
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_agora timestamptz := privado.agora();
begin
  update public.ocorrencia o
     set email_equipe_em = coalesce(o.email_equipe_em, v_agora),
         email_prazo_ate = coalesce(o.email_prazo_ate, privado.prazo_de_resposta(o.criada_em))
   where o.id = any (p_ocorrencias)
     and exists (select 1 from privado.denuncia_no_junto j where j.ocorrencia_id = o.id and j.enviado_em is null);
  update privado.denuncia_no_junto j set enviado_em = v_agora where j.ocorrencia_id = any (p_ocorrencias) and j.enviado_em is null;
end $$;

revoke all on function privado.mudar_email_junto_da_equipe(integer, integer, uuid, text), privado.deixar_para_o_junto(uuid),
  privado.pedir_emails_juntos(), privado.lista_do_junto(uuid), privado.junto_enviado(uuid[])
  from public, anon, authenticated, service_role;
grant execute on function privado.mudar_email_junto_da_equipe(integer, integer, uuid, text), privado.deixar_para_o_junto(uuid),
  privado.lista_do_junto(uuid), privado.junto_enviado(uuid[]) to service_role;

do $agendar$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('pedir_emails_juntos') where exists (select 1 from cron.job where jobname = 'pedir_emails_juntos');
    perform cron.schedule('pedir_emails_juntos', '* * * * *', 'select privado.pedir_emails_juntos()');
  end if;
end $agendar$;
