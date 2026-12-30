-- O aviso à casa de que a pessoa saiu com o turno em andamento vale até o fim do turno.
--
-- O aviso de cancelamento perde a validade no início da vaga, e o da troca por atraso já vale até o fim. Quem sai depois do
-- início deixa a casa no meio do turno: o aviso passa a seguir o mesmo prazo. O cancelamento antes do início não muda.
-- Acrescenta a condição à definição em vigor (20261113100000); a migração para se o trecho não estiver lá uma vez só.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_antes constant text := '                      and o.motivo = ''reabertura_por_atraso'');';
  c_novo  constant text := $novo$                      and (o.motivo = 'reabertura_por_atraso'
                           -- A própria pessoa saiu depois do início.
                           or (o.criada_em >= p.inicio_em and o.autor_id = privado.usuario_do_profissional(p.profissional_id))));$novo$;
  v_def text := pg_get_functiondef('privado.notificacao_expirada_pelo_relogio(uuid)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'notificacao_expirada_pelo_relogio mudou: confira o prazo do aviso de cancelamento';
  end if;
  execute replace(v_def, c_antes, c_novo);
end $troca$;
