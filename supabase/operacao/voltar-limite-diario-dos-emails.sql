-- Volta de 20261225395000 (o limite diário dos e-mails de aviso).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limite-diario-dos-emails.sql
--
-- Para só afrouxar, sem voltar nada: privado.mudar_limite_de_email com valores maiores.
-- Nada sai da fila: a mensagem que esperava o dia seguinte é lida na virada e sai como sempre. Perdem-se os valores (e o histórico
-- deles) e a conta de cada dia. A enviar-email, a equipe e a excluir-conta novas servem ao banco de antes: não precisam voltar.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

-- O monitor de fila volta a olhar todas.
do $volta$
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
  ) x (funcao, depois, antes) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception '% não está como se esperava', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $volta$;

drop function privado.mudar_limite_de_email(integer, integer, uuid, text);
drop function privado.recibo_sai_sempre(uuid);
drop function privado.email_em_espera(bigint, timestamptz);
drop function privado.adiar_email(bigint);
drop function privado.devolver_lugar(bigint, text);
drop function privado.reservar_email(bigint, text, text);
drop function privado.email_sem_lugar(text, date);
drop function privado.dias_do_email();
drop function privado.contar_email(text);
drop table privado.email_espera, privado.email_gasto, privado.email_limite_historico, privado.email_limite;

-- O que foi contado à parte volta para a conta do dia.
insert into privado.aviso_sem_conta_gasto as g (dia, emails)
select p.dia, sum(p.emails) from privado.aviso_sem_conta_gasto_a_parte p group by p.dia
on conflict (dia) do update set emails = g.emails + excluded.emails;

create or replace function privado.gastar_email_do_aviso(p_quantos integer, p_ate integer)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '1s' as $$
declare
  v_dias date[] := array[(privado.agora() at time zone 'UTC')::date, ((privado.agora() + interval '10 minutes') at time zone 'UTC')::date];
begin
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
  if p_quantos + coalesce((select max(g.emails) from privado.aviso_sem_conta_gasto g where g.dia = any (v_dias)), 0) > p_ate then
    return false;
  end if;
  insert into privado.aviso_sem_conta_gasto as g (dia, emails)
  select distinct d, p_quantos from unnest(v_dias) d
  on conflict (dia) do update set emails = g.emails + excluded.emails;
  return true;
exception when lock_not_available then
  raise warning 'aviso sem conta: e-mail sem a fila';
  return false;
end $$;

drop table privado.aviso_sem_conta_gasto_a_parte;
