-- Volta de 20261225395000 (o limite diário dos avisos por e-mail).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limite-diario-dos-emails.sql
--
-- Para só afrouxar, sem voltar nada: privado.mudar_limite_de_email com valores maiores.
-- O que esperava o dia seguinte volta para a fila e sai. Perdem-se os valores (e o histórico deles), a conta de cada dia e a lista das
-- denúncias que esperavam o e-mail junto: confira a fila antes (supabase/operacao/equipe-frila.md). A enviar-email, a equipe e a
-- excluir-conta novas servem ao banco de antes: não precisam voltar.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

select cron.unschedule(jobid) from cron.job where jobname = 'andar_emails_adiados';

select pgmq.send('email', a.mensagem) from privado.email_adiado a order by a.id;

drop function privado.mudar_limite_de_email(integer, integer, integer, integer, integer, uuid, text);
drop function privado.andar_emails_adiados();
drop function privado.juntar_denuncia(uuid);
drop function privado.avisar_denuncias_juntas();
drop function privado.limite_do_email_da_denuncia(uuid);
drop function privado.adiar_email(bigint);
drop function privado.reservar_email(bigint, text);
drop function privado.recibo_vencido(jsonb, timestamptz);
drop function privado.email_sem_lugar(text);
drop function privado.contar_email(text);
drop table privado.email_junto, privado.email_adiado, privado.email_gasto, privado.email_limite_historico, privado.email_limite;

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
