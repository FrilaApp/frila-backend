-- Tira o CPF ou CNPJ informado numa conta (documento-da-conta.md). A pessoa continua entrando com o e-mail.
--
-- Uso:  psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v usuario_id="<uuid>" -v motivo="correcao" -v operador_id="<uuid de quem executa>" \
--            -f supabase/operacao/retirar-documento-da-conta.sql
--   motivo: pedido_do_titular, correcao ou contestado. Quem executa tem de estar na Equipe Frila (privado.conta_equipe).
\set ON_ERROR_STOP on
\if :{?usuario_id}
\else
  do $recusa$ begin raise exception 'Falta -v usuario_id="<uuid>"'; end $recusa$;
\endif
\if :{?motivo}
\else
  do $recusa$ begin raise exception 'Falta -v motivo="pedido_do_titular | correcao | contestado"'; end $recusa$;
\endif
\if :{?operador_id}
\else
  do $recusa$ begin raise exception 'Falta -v operador_id="<uuid de quem executa>"'; end $recusa$;
\endif
begin;
select privado.retirar_documento_da_conta(:'usuario_id'::uuid, :'motivo', :'operador_id'::uuid) as registro;
commit;
