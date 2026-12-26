-- supabase/operacao/encerrar-denuncia.sql
--
-- Encerra uma denúncia analisada pela Equipe Frila, sem anular falta nem ocultar conteúdo. Não avisa ninguém. A falta que a
-- denúncia suspendia volta a contar; para tirá-la de vez, use anular-falta.sql com ocorrencia_origem_id, que também encerra.
--
-- operador_id é a conta (public.usuario) do membro da Equipe Frila que executa. Não pode ser quem denunciou, quem foi
-- denunciado nem alguém das casas envolvidas, inclusive a que denunciou (privado.tem_relacao_com_a_denuncia).
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v ocorrencia_id="<protocolo>" -v justificativa="<por que se encerra>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/encerrar-denuncia.sql

\set ON_ERROR_STOP on
\if :{?ocorrencia_id}
\else
  do $recusa$ begin raise exception 'variável ocorrencia_id ausente. Uso: -v ocorrencia_id="<protocolo>"'; end $recusa$;
\endif

\if :{?justificativa}
\else
  do $recusa$ begin raise exception 'variável justificativa ausente. Uso: -v justificativa="<por que se encerra>"'; end $recusa$;
\endif

\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'; end $recusa$;
\endif

begin;
select privado.operacao_encerrar_denuncia(:'ocorrencia_id'::uuid, :'justificativa', :'operador_id'::uuid);
commit;
-- Se quem denunciou ainda espera resposta, o prazo aparece aqui (moderar.sh a-responder).
\pset tuples_only on
select format('FALTA RESPONDER a quem denunciou (%s), até %s.', ocorrencia_id, to_char(responder_ate, 'DD/MM'))
  from privado.denuncias_a_responder() where ocorrencia_id = :'ocorrencia_id'::uuid;
\pset tuples_only off
