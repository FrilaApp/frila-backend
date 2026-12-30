-- supabase/operacao/suspender-conta.sql
--
-- Suspende uma conta com segurança via procedimento operacional da Equipe Frila (RN13).
-- Atualiza estado da conta para 'suspensa', cancela turnos futuros e grava ocorrência.
--
-- O motivo é lido pela pessoa suspensa, no app e no arquivo dos dados dela. Escreva a regra descumprida. O banco recusa o motivo que
-- cita denúncia (motivo_cita_denuncia), e quem escreve também não cita outra pessoa.
--
-- São dois passos: sem `confirmo`, o comando só mostra o texto que a pessoa vai ler. Com -v confirmo="sim", suspende.
--
-- operador_id é a conta (public.usuario) do membro da Equipe Frila que executa: ele assina a
-- ocorrência, nunca o alvo.
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v usuario_id="<uuid>" -v motivo="<motivo>" -v operador_id="<uuid-do-operador>" -f supabase/operacao/suspender-conta.sql
--
-- Exemplo:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v usuario_id="c7000000-0000-4000-8000-000000000001" -v motivo="Assédio verbal no turno, contra a seção 8 dos Termos de Uso." -v operador_id="<uuid-do-operador>" -f supabase/operacao/suspender-conta.sql

\set ON_ERROR_STOP on
\if :{?usuario_id}
\else
  do $recusa$ begin raise exception 'variável usuario_id ausente. Uso: -v usuario_id="<uuid>"'; end $recusa$;
\endif

\if :{?motivo}
\else
  do $recusa$ begin raise exception 'variável motivo ausente. Uso: -v motivo="<motivo>"'; end $recusa$;
\endif

\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'variável operador_id ausente (uuid da conta do membro da Equipe Frila que executa). Uso: -v operador_id="<uuid>"'; end $recusa$;
\endif

\echo 'A pessoa vai ler, no app e no arquivo dos dados dela:'
select :'motivo' as motivo_que_a_pessoa_le, privado.motivo_cita_denuncia(:'motivo') as o_banco_vai_recusar;

\if :{?confirmo}
\else
  \set confirmo ''
\endif
select :'confirmo' = 'sim' as confirmado \gset
\if :confirmado
\else
  \echo 'Nada mudou. Se o texto diz a regra e não cita ninguém, confirme: no moderar.sh, digite CONFIRMO; no psql, repita com -v confirmo="sim".'
  \q
\endif

begin;
select privado.suspender(:'usuario_id'::uuid, :'motivo', :'operador_id'::uuid);
commit;
