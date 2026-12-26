-- Uma vaga nova precisa de um endereço e de quem receba de verdade.
--
-- Republicar copia o endereço e o responsável da vaga antiga. Quando eles já saíram, pela exclusão da conta, pelos 5 anos ou pela
-- moderação, a cópia passa a ser recusada como campo que falta: 422 campo_obrigatorio, com details `local` ou `responsavel_local`.
-- A conferência fica na validação da vaga nova e vale também para publicar_vaga e publicar_escala. As duas operações da chamada direta
-- que criam vaga têm a validação delas, e recebem a mesma conferência.

select set_config('lock_timeout', '2s', true);

create function privado.sem_marca_de_removido(p_texto text)
returns text language sql immutable set search_path to '' as $$
  select case when btrim(p_texto) in ('[removido por exclusão de conta]', 'Expurgado (LGPD)', '[removido pela moderação]') then null else p_texto end
$$;
comment on function privado.sem_marca_de_removido(text) is
  'O texto, ou nulo quando ele é só a marca de um dado que já saiu (exclusão de conta, fim do prazo ou moderação).';
revoke all on function privado.sem_marca_de_removido(text) from public, anon, authenticated, service_role;

do $troca$
declare
  v_par text[];
  v_oid regprocedure;
  v_def text;
begin
  foreach v_par slice 1 in array array[
    ['privado.validar_nova_vaga', 'btrim(p_local)', 'btrim(privado.sem_marca_de_removido(p_local))'],
    ['privado.validar_nova_vaga', 'btrim(p_responsavel_local)', 'btrim(privado.sem_marca_de_removido(p_responsavel_local))'],
    ['public.chamar_profissional', $a$'local', nullif(btrim(chamar_profissional.local), '')$a$,
                                   $b$'local', nullif(btrim(privado.sem_marca_de_removido(chamar_profissional.local)), '')$b$],
    ['public.chamar_profissional', $a$'responsavel_local', nullif(btrim(chamar_profissional.responsavel_local), '')$a$,
                                   $b$'responsavel_local', nullif(btrim(privado.sem_marca_de_removido(chamar_profissional.responsavel_local)), '')$b$],
    ['public.publicar_a_partir_da_chamada', $a$  -- Cria vaga normal pública apontando para a vaga direta original
$a$, $b$  if privado.sem_marca_de_removido(v_orig.local) is null then
    perform public.erro(422, 'campo_obrigatorio', 'local');
  end if;
  if privado.sem_marca_de_removido(v_orig.responsavel_local) is null then
    perform public.erro(422, 'campo_obrigatorio', 'responsavel_local');
  end if;

  -- Cria vaga normal pública apontando para a vaga direta original
$b$]
  ] loop
    v_oid := v_par[1]::regproc::oid::regprocedure;
    v_def := pg_get_functiondef(v_oid);
    if length(v_def) - length(replace(v_def, v_par[2], '')) <> length(v_par[2]) then
      raise exception '% mudou: confira onde entra o endereço', v_oid;
    end if;
    execute replace(v_def, v_par[2], v_par[3]);
  end loop;
end $troca$;
