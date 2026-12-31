-- supabase/operacao/confirmar-presenca.sql
--
-- A Equipe Frila confirma a presença de um turno fechado como não verificado, em casa sem ninguém na equipe
-- (equipe-frila.md, 5.7.1). Grava quem confirmou e por quê, e refaz a taxa de comparecimento e os turnos realizados.
--
-- operador_id é a conta (public.usuario) do membro da Equipe Frila que executa, sem relação com a vaga. O motivo é
-- entregue ao profissional se ele pedir ao suporte: sem o nome de ninguém, nem o de quem trabalhou, e sem endereço, contato
-- nem documento.
--
-- Uso:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v posicao_id="<uuid>" -v motivo="<motivo>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/confirmar-presenca.sql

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
select privado.operacao_confirmar_presenca(:'posicao_id'::uuid, :'motivo', :'operador_id'::uuid);
commit;
