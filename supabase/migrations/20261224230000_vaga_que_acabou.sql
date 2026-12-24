-- A vaga encerrada ou cancelada só abre para quem tem ligação com ela (contrato 0.2.135).
--
-- detalhe_vaga responde 200 à vaga que acabou só para quem se candidatou, em qualquer estado da candidatura, ou ocupa ou
-- ocupou posição nela. Aos outros, o mesmo 404 de vaga inexistente. A vaga publicada ou preenchida não muda.
-- A conferência entra logo antes de a função montar a resposta, sobre a definição em vigor; a migração para se o trecho
-- não estiver lá exatamente uma vez.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  c_antes constant text := '  select * into v_f from public.funcao f where f.id = v.funcao_id;';
  c_novo  constant text := $novo$  -- 0.2.135: a vaga que acabou só abre para quem tem ligação com ela.
  if v.estado in ('encerrada', 'cancelada')
     and not privado.eh_membro(v.estabelecimento_id)
     and not privado.ocupa_posicao_na_vaga(v.id)
     and not privado.candidatou_na_vaga(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

$novo$;
  v_def text := pg_get_functiondef('public.detalhe_vaga(uuid)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'detalhe_vaga mudou: confira onde entra a conferência da vaga que acabou';
  end if;
  execute replace(v_def, c_antes, c_novo || c_antes);
end $troca$;
