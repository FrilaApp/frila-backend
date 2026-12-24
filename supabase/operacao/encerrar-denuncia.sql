-- supabase/operacao/encerrar-denuncia.sql
--
-- Encerra uma denúncia analisada pela Equipe Frila, sem anular falta nem ocultar conteúdo. Não avisa ninguém. A falta que a
-- denúncia suspendia volta a contar; para tirá-la de vez, use anular-falta.sql com ocorrencia_origem_id, que também encerra.
--
-- operador_id é a conta (public.usuario) do membro da Equipe Frila que executa. Não pode ser quem denunciou, quem foi
-- denunciado nem alguém das casas envolvidas, inclusive a que denunciou (privado.tem_relacao_com_a_denuncia).
--
-- Uso no psql:
--   psql -v ocorrencia_id="<protocolo>" -v justificativa="<por que se encerra>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/encerrar-denuncia.sql

\if :{?ocorrencia_id}
\else
  \echo 'Erro: variável ocorrencia_id ausente. Uso: -v ocorrencia_id="<protocolo>"'
  \q
\endif

\if :{?justificativa}
\else
  \echo 'Erro: variável justificativa ausente. Uso: -v justificativa="<por que se encerra>"'
  \q
\endif

\if :{?operador_id}
\else
  \echo 'Erro: variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'
  \q
\endif

begin;
select privado.operacao_encerrar_denuncia(:'ocorrencia_id'::uuid, :'justificativa', :'operador_id'::uuid);
commit;
