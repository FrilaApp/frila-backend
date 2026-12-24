-- cancelar_vaga recusa quando alguém já tem a presença confirmada, e depois que a vaga começou.
--
-- Depois da presença confirmada ninguém cancela o turno, nem a casa (20261224240000): com a presença confirmada ou a saída
-- registrada em qualquer turno dela, a vaga inteira responde 409 posicao_nao_cancelavel, details presenca_confirmada, e nada muda.
-- Depois do início, 409 vaga_encerrada, como o contrato já diz (0.2.35). Quem não veio segue pelo caminho do atraso.
--
-- A vaga, as posições confirmadas e os turnos são travados antes, nesta ordem, a de sempre: a confirmação que chega junto espera ou é
-- vista. O reenvio de um cancelamento já feito continua 200, também depois do início. A exclusão e a suspensão da conta não mudam:
-- não passam por aqui.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_antes constant text := E'  -- As confirmadas passam pelo mesmo caminho do cancelamento avulso, e **sem** reabrir:\n';
  c_novo  constant text := $novo$  if v.inicio_em <= privado.agora() then
    perform public.erro(409, 'vaga_encerrada');
  end if;

  -- Presença confirmada ou saída registrada em qualquer turno: a vaga não se cancela.
  perform 1 from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;
  perform 1 from public.posicao p where p.vaga_id = cancelar_vaga.vaga_id and p.estado = 'confirmada' order by p.id for no key update;
  perform 1 from public.turno t join public.posicao p on p.id = t.posicao_id
    where p.vaga_id = cancelar_vaga.vaga_id and p.estado = 'confirmada' order by t.id for update of t;
  if exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id
              where p.vaga_id = cancelar_vaga.vaga_id and p.estado = 'confirmada'
                and (t.verificacao = 'verificado' or t.checkout_em is not null)) then
    perform public.erro(409, 'posicao_nao_cancelavel', 'presenca_confirmada');
  end if;

$novo$;
  v_def text := pg_get_functiondef('public.cancelar_vaga(uuid,text)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'cancelar_vaga mudou: confira onde entra a recusa';
  end if;
  execute replace(v_def, c_antes, c_novo || c_antes);
end $troca$;
