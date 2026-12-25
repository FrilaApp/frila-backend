-- Tira o CPF ou CNPJ informado numa conta (documento-da-conta.md). A pessoa continua entrando com o e-mail.
--
-- Uso:  psql -v usuario_id="<uuid>" -v motivo="correcao" -v operador_id="<uuid de quem executa>" \
--            -f supabase/operacao/retirar-documento-da-conta.sql
--   motivo: pedido_do_titular, correcao ou contestado. Quem executa tem de estar na Equipe Frila (privado.conta_equipe).
\set ON_ERROR_STOP on
\if :{?usuario_id}
\else
  \echo 'Falta -v usuario_id="<uuid>"'
  \q
\endif
\if :{?motivo}
\else
  \echo 'Falta -v motivo="pedido_do_titular | correcao | contestado"'
  \q
\endif
\if :{?operador_id}
\else
  \echo 'Falta -v operador_id="<uuid de quem executa>"'
  \q
\endif
begin;
select privado.retirar_documento_da_conta(:'usuario_id'::uuid, :'motivo', :'operador_id'::uuid) as registro;
commit;
