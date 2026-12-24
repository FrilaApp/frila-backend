-- Tira o que a prova escreveu e a rotina ainda não apagou (a recente).
\set ON_ERROR_STOP on
delete from auth.flow_state
 where id in ('f1c71c10-0000-4000-8000-000000000001', 'f1c71c10-0000-4000-8000-000000000002');
