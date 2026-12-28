-- O turno com a presença confirmada, ou com a saída registrada, não se cancela mais.
--
-- cancelar_posicao decidia só pelo estado da posição, que fica `confirmada` até o fim do turno. Quem foi, teve a presença
-- confirmada pela casa e cancelou recebia falta, e o turno feito virava cancelado. Agora a resposta é o 409 que já existe,
-- `posicao_nao_cancelavel`, com `details: presenca_confirmada`, para qualquer das partes.
--
-- A chegada que a casa ainda não confirmou não impede: quem tocou em "Cheguei" por engano continua podendo avisar que não vai.
-- cancelar_vaga, a exclusão e a suspensão da conta não mudam. O turno é lido com trava, depois da posição, na ordem de sempre:
-- a confirmação da casa que chega junto espera ou é vista.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_antes constant text := E'  v_eh_prof := v_pos.profissional_id is not null\n               and privado.usuario_do_profissional(v_pos.profissional_id) = autor;\n';
  c_novo  constant text := $novo$  -- `reabrir` fora da exclusão de conta é o cancelamento pedido por uma das partes (cancelar_posicao).
  if reabrir and coalesce(current_setting('frila.exclusao_de_conta', true), 'off') <> 'on' then
    perform 1 from public.turno t where t.posicao_id = posicao for update;
    if exists (select 1 from public.turno t
                where t.posicao_id = posicao and (t.verificacao = 'verificado' or t.checkout_em is not null)) then
      perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
    end if;
  end if;

$novo$;
  v_def text := pg_get_functiondef('privado.cancelar_uma_posicao(uuid,uuid,text,boolean)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'cancelar_uma_posicao mudou: confira onde entra a conferência da presença';
  end if;
  execute replace(v_def, c_antes, c_novo || c_antes);
end $troca$;
