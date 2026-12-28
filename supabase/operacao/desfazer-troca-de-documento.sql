-- supabase/operacao/desfazer-troca-de-documento.sql
--
-- O documento de um estabelecimento sem ninguém passou para um cadastro novo que não é do dono (quem prova que o número é seu pede
-- pelo suporte). Este roteiro tira a equipe e o número do estabelecimento NOVO, e o dono cadastra. O antigo não muda, e nada dele
-- passa para ninguém.
--
-- Antes, suspenda cada conta da equipe do novo (moderar.sh <banco> suspender). A suspensão só cancela vagas e turnos quando a
-- conta é a única da equipe: com duas ou mais, o roteiro recusa enquanto houver vaga publicada ou preenchida, ou turno
-- confirmado, que ainda não terminou, e diz quantos e até quando. Recusa também o estabelecimento que não recebeu o número por
-- uma troca.
--
-- Feito o roteiro, o dono cadastra NA HORA, antes que quem estava na equipe volte com outra conta.
-- O número do CNPJ que saiu fica no registro fechado só quando há turno feito. A justificativa não leva o documento.
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v casa_id="<uuid>" -v justificativa="<como se conferiu>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/desfazer-troca-de-documento.sql

\set ON_ERROR_STOP on
\if :{?casa_id}
\else
  do $recusa$ begin raise exception 'variável casa_id ausente. Uso: -v casa_id="<uuid>"'; end $recusa$;
\endif

\if :{?justificativa}
\else
  do $recusa$ begin raise exception 'variável justificativa ausente. Uso: -v justificativa="<como se conferiu>"'; end $recusa$;
\endif

\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'; end $recusa$;
\endif

begin;
select privado.operacao_desfazer_troca_de_documento(:'casa_id'::uuid, :'justificativa', :'operador_id'::uuid);
commit;
