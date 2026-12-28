-- Volta de 20261225395000 (o limite diário do recibo por e-mail).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limite-diario-dos-emails.sql
--
-- Para só afrouxar, sem voltar nada: privado.mudar_limite_de_recibo_com_conta com um valor maior.
-- Perdem-se o valor e o histórico dele. O recibo de quem não tem conta volta a parar no limite diário do aviso. A enviar-email nova
-- serve ao banco de antes: não precisa voltar.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

-- Os mesmos trechos da migração, ao contrário.
do $volta$
declare
  c_funcao constant regprocedure := 'privado.notificar_conteudo(jsonb,text)';
  c_depois constant text := E'      update privado.aviso_sem_conta s\n'
    || E'         set recibo = privado.gastar_email_do_aviso(1, (select l.emails_recibo from privado.aviso_sem_conta_limite l))\n'
    || E'       where s.ocorrencia_id = v_id;';
  c_antes constant text := E'      perform privado.gastar_email_do_aviso(1, (select l.emails_recibo from privado.aviso_sem_conta_limite l));\n'
    || E'      update privado.aviso_sem_conta s set recibo = true where s.ocorrencia_id = v_id;';
  v_def text := pg_get_functiondef(c_funcao);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception '% não está como se esperava', c_funcao;
  end if;
  execute replace(v_def, c_antes, c_depois);
end $volta$;

comment on column privado.aviso_sem_conta_limite.emails_recibo is 'O recibo sai enquanto o gasto do dia, com ele, não passar daqui.';

drop function privado.mudar_limite_de_recibo_com_conta(integer, uuid, text);
drop function privado.recibo_pode_sair(uuid);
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
