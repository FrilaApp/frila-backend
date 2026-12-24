-- Uma vaga nova precisa de um endereço e de quem receba de verdade.
--
-- Republicar copia o endereço e o responsável da vaga antiga. Quando eles já saíram, pela exclusão da conta ou pelos 5 anos, a cópia
-- passa a ser recusada como campo que falta: 422 campo_obrigatorio, com details `local` ou `responsavel_local`. A conferência fica na
-- validação da vaga nova e vale também para publicar_vaga e publicar_escala.

select set_config('lock_timeout', '2s', true);

create function privado.sem_marca_de_removido(p_texto text)
returns text language sql immutable set search_path to '' as $$
  select case when btrim(p_texto) in ('[removido por exclusão de conta]', 'Expurgado (LGPD)') then null else p_texto end
$$;
comment on function privado.sem_marca_de_removido(text) is
  'O texto, ou nulo quando ele é só a marca de um dado que já saiu (exclusão de conta ou fim do prazo).';
revoke all on function privado.sem_marca_de_removido(text) from public, anon, authenticated, service_role;

do $troca$
declare
  v_par text[];
  v_def text := pg_get_functiondef((select p.oid from pg_proc p where p.pronamespace = 'privado'::regnamespace and p.proname = 'validar_nova_vaga'));
begin
  foreach v_par slice 1 in array array[
    ['btrim(p_local)', 'btrim(privado.sem_marca_de_removido(p_local))'],
    ['btrim(p_responsavel_local)', 'btrim(privado.sem_marca_de_removido(p_responsavel_local))']
  ] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'validar_nova_vaga mudou: confira onde entra o endereço';
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $troca$;
