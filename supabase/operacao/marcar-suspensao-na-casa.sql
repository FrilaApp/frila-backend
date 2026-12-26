-- supabase/operacao/marcar-suspensao-na-casa.sql
--
-- Para o estabelecimento que já estava sem ninguém e não tem a marca de saída: a conferência achou que uma conta que era da equipe
-- tinha suspensão. Este roteiro grava a marca, e o documento não passa a um cadastro novo por 5 anos da suspensão. Use no lugar de
-- conferir-casa. Se o estabelecimento já tinha sido conferido, a conferência se desfaz.
--
-- A lista (moderar.sh <banco> casas-sem-ninguem) mostra onde há conta suspensa entre quem publicou vaga ou chamou por lá.
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v casa_id="<uuid>" -v usuario_id="<uuid da conta suspensa>" -v justificativa="<como se sabe que era da equipe>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/marcar-suspensao-na-casa.sql

\set ON_ERROR_STOP on
\if :{?casa_id}
\else
  do $recusa$ begin raise exception 'variável casa_id ausente. Uso: -v casa_id="<uuid>"'; end $recusa$;
\endif

\if :{?usuario_id}
\else
  do $recusa$ begin raise exception 'variável usuario_id ausente. Uso: -v usuario_id="<uuid>"'; end $recusa$;
\endif

\if :{?justificativa}
\else
  do $recusa$ begin raise exception 'variável justificativa ausente. Uso: -v justificativa="<como se sabe que era da equipe>"'; end $recusa$;
\endif

\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'; end $recusa$;
\endif

begin;
select privado.operacao_marcar_suspensao_na_casa(:'casa_id'::uuid, :'usuario_id'::uuid, :'justificativa', :'operador_id'::uuid);
commit;
