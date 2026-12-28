-- `vagas_abertas` recusa deslocamento acima de 10.000 (contrato 0.2.134).
--
-- A lista soma `limite` e `deslocamento` para cortar cada grupo de vagas. Perto do maior inteiro a soma estourava e a
-- resposta era 500. Nenhuma lista chega perto disso: 10.000 são cem páginas de cem vagas. A recusa é a do deslocamento
-- negativo: `422 campo_invalido`, `details: deslocamento`.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_funcao constant regprocedure := 'public.vagas_abertas(numeric,numeric,uuid,date,numeric,integer,integer)'::regprocedure;
  v_trecho constant text := 'if vagas_abertas.deslocamento is null or vagas_abertas.deslocamento < 0 then';
  v_antes  text := pg_get_functiondef(v_funcao);
begin
  if (length(v_antes) - length(replace(v_antes, v_trecho, ''))) <> length(v_trecho) then
    raise exception 'public.vagas_abertas: a conferência do deslocamento não está como esperado';
  end if;
  execute replace(v_antes, v_trecho,
    'if vagas_abertas.deslocamento is null or vagas_abertas.deslocamento < 0 or vagas_abertas.deslocamento > 10000 then');
end $troca$;
