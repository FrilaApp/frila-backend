-- Qual conta informou este documento? Só leitura, e só para documento contestado (documento-da-conta.md).
-- O número é digitado na hora: não vai na linha de comando, no comando registrado nem em arquivo.
--
-- Uso (psql 16 ou mais novo):  psql -v perfil=profissional -f supabase/operacao/conta-do-documento.sql
--   perfil: o tipo da conta de quem reclama (profissional ou contratante).
\if :{?perfil}
\else
  \echo 'Falta -v perfil=profissional ou -v perfil=contratante'
  \q
\endif
\prompt 'Documento contestado: ' documento
begin read only;
select privado.conta_do_documento($1, $2::public.perfil_conta) as conta \bind :'documento' :'perfil' \g
rollback;
\unset documento
