-- Volta de 20261225403000 (os e-mails à equipe juntados por conta).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-emails-a-equipe-juntos.sql
--
-- Para só soltar o que se junta, sem voltar nada: privado.mudar_email_junto_da_equipe com um número maior na hora.
-- Nada pendente se perde: cada denúncia que esperava volta à fila de e-mail, uma a uma. Perdem-se o valor e o histórico dele. A
-- enviar-email nova serve ao banco de antes: não precisa voltar. Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).
-- Se a enviar-email voltar à versão anterior, rodar esta volta também: a versão antiga não manda o e-mail junto.

set local lock_timeout = '2s';

-- A mesma trava da rotina: nenhuma rodada dela pede e-mail junto enquanto a volta corre.
select pg_advisory_xact_lock(hashtextextended('denuncias no junto', 0));

do $agendar$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule('pedir_emails_juntos') where exists (select 1 from cron.job where jobname = 'pedir_emails_juntos');
  end if;
end $agendar$;

lock table privado.denuncia_no_junto in exclusive mode;

select count(*)
  from privado.denuncia_no_junto j
 cross join lateral pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', j.ocorrencia_id)) m
 where j.enviado_em is null;
select count(pgmq.archive('email', q.msg_id)) from pgmq.q_email q where q.message ->> 'tipo' = 'denuncias_juntas';

drop function privado.mudar_email_junto_da_equipe(integer, integer, uuid, text);
drop function privado.deixar_para_o_junto(uuid);
drop function privado.pedir_emails_juntos();
drop function privado.lista_do_junto(uuid);
drop function privado.junto_enviado(uuid[]);
drop table privado.denuncia_no_junto, privado.equipe_junto_historico, privado.equipe_junto;
