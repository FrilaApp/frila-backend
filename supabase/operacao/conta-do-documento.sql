-- Qual conta informou este documento? Só leitura. Quando usar: frila-docs, operacao/documento-contestado.md.
-- O número é digitado na hora: não vai na linha de comando, no comando registrado nem em arquivo.
--
-- Uso (psql 16 ou mais novo):  psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v perfil=profissional -f supabase/operacao/conta-do-documento.sql
--   perfil: o tipo da conta de quem reclama (profissional ou contratante).
\set ON_ERROR_STOP on
\if :{?perfil}
\else
  do $recusa$ begin raise exception 'Falta -v perfil=profissional ou -v perfil=contratante'; end $recusa$;
\endif
\prompt 'Documento contestado: ' documento
begin read only;
select privado.conta_do_documento($1, $2::public.perfil_conta) as conta \bind :documento :perfil \g
rollback;
\unset documento
