-- Volta de 20261225395000 (o limite diário do recibo por e-mail).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limite-diario-dos-emails.sql
--
-- Para só afrouxar, sem voltar nada: privado.mudar_limite_de_recibo_com_conta com um valor maior.
-- Perdem-se o valor e o histórico dele. A enviar-email nova serve ao banco de antes: não precisa voltar. Se a fila da conta do dia
-- estiver ocupada, a volta para sem mudar nada: rodar de novo.
-- Rodar num momento calmo: o aviso que chegar no mesmo instante da volta pode receber erro e ter de ser enviado de novo.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

-- Quem grava a conta do dia passa primeiro por esta fila. A volta entra nela e só depois fecha a conta à parte para escrita, na mesma
-- ordem, e segura as duas até o fim: nada é gravado à parte entre a soma e a remoção.
select pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
lock table privado.aviso_sem_conta_gasto_a_parte in exclusive mode;

drop function privado.mudar_limite_de_recibo_com_conta(integer, uuid, text);
drop function privado.recibo_pode_sair(uuid);
drop function privado.anotar_recibo_fora_do_limite(uuid);
drop table privado.recibo_limite_historico, privado.recibo_limite;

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
