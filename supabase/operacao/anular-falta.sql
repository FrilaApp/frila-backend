-- supabase/operacao/anular-falta.sql
--
-- Anula uma falta registrada via procedimento operacional da Equipe Frila (RN12).
-- Atualiza posicao.falta para false, preenche auditoria em privado.anulacao_falta,
-- recalcula taxa de comparecimento do profissional e grava ocorrência de auditoria.
--
-- operador_id é a conta (public.usuario) do membro da Equipe Frila que executa: ele assina a
-- ocorrência, nunca o alvo. Quem tem relação com a vaga (casa, turno, candidatura, chamada ou denúncia) é recusado.
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v posicao_id="<uuid>" -v motivo="<motivo>" -v operador_id="<uuid-do-operador>" [-v ocorrencia_origem_id="<uuid>"] -f supabase/operacao/anular-falta.sql
--
-- Exemplo:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v posicao_id="c7000000-0000-4000-8000-000000000001" -v motivo="Contestação de atraso acolhida por comprovante médico." -v operador_id="<uuid-do-operador>" -f supabase/operacao/anular-falta.sql

\set ON_ERROR_STOP on
\if :{?posicao_id}
\else
  do $recusa$ begin raise exception 'variável posicao_id ausente. Uso: -v posicao_id="<uuid>"'; end $recusa$;
\endif

\if :{?motivo}
\else
  do $recusa$ begin raise exception 'variável motivo ausente. Uso: -v motivo="<motivo>"'; end $recusa$;
\endif

\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'; end $recusa$;
\endif

begin;
\if :{?ocorrencia_origem_id}
  select privado.anular_falta(:'posicao_id'::uuid, :'motivo', :'operador_id'::uuid, :'ocorrencia_origem_id'::uuid);
\else
  select privado.anular_falta(:'posicao_id'::uuid, :'motivo', :'operador_id'::uuid);
\endif
commit;
\if :{?ocorrencia_origem_id}
-- Se quem denunciou ainda espera resposta, o prazo aparece aqui (moderar.sh a-responder).
\pset tuples_only on
select format('FALTA RESPONDER a quem denunciou (%s), até %s.', ocorrencia_id, to_char(responder_ate, 'DD/MM'))
  from privado.denuncias_a_responder() where ocorrencia_id = :'ocorrencia_origem_id'::uuid;
\pset tuples_only off
\endif
