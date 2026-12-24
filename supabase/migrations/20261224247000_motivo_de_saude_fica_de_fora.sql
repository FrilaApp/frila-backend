-- O motivo de um cancelamento não leva dado de saúde: "Problema de saúde", com ou sem detalhe, vale "Imprevisto pessoal".
--
-- cancelar_posicao troca antes de gravar, e o painel da casa troca ao mostrar o que já está gravado. Nenhum texto gravado muda aqui.

select set_config('lock_timeout', '2s', true);

create function privado.motivo_sem_saude(p_motivo text)
returns text language sql immutable set search_path to '' as $$
  -- normalize: o "ú" pode vir como uma letra só ou como "u" mais o acento.
  select case when normalize(p_motivo, nfc) ~* '^\s*problemas?\s+de\s+sa(u|ú|Ú)de\M' then 'Imprevisto pessoal' else p_motivo end
$$;
comment on function privado.motivo_sem_saude(text) is
  'O motivo que começa com "Problema de saúde" vale "Imprevisto pessoal", sem o detalhe. Os outros voltam como vieram.';
revoke all on function privado.motivo_sem_saude(text) from public, anon, authenticated, service_role;

do $troca$
declare
  v_par text[];
  v_def text;
begin
  foreach v_par slice 1 in array array[
    ['public.cancelar_posicao(uuid,text)', 'btrim(cancelar_posicao.motivo)', 'privado.motivo_sem_saude(btrim(cancelar_posicao.motivo))'],
    ['public.painel_estabelecimento(uuid,timestamptz,timestamptz)', 'else o.motivo', 'else privado.motivo_sem_saude(o.motivo)']
  ] loop
    v_def := pg_get_functiondef(v_par[1]::regprocedure);
    if length(v_def) - length(replace(v_def, v_par[2], '')) <> length(v_par[2]) then
      raise exception '% mudou: confira onde entra o motivo', v_par[1];
    end if;
    execute replace(v_def, v_par[2], v_par[3]);
  end loop;
end $troca$;
