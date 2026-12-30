-- A leitura do perfil traz a versão dos serviços e a das regiões. Quem grava pode mandar a versão que leu: se o conjunto mudou depois
-- dela e a gravação mudaria o que está guardado, nada é gravado. Sem a versão, a gravação é a de sempre.
-- Volta: supabase/operacao/voltar-versao-dos-servicos-e-regioes.sql.

set local lock_timeout = '2s';

-- Cobre tudo o que definir_servicos troca.
create function privado.versao_dos_servicos(p_profissional uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(coalesce((
           select jsonb_agg(to_jsonb(s) - array['profissional_id', 'atualizado_em'] || jsonb_build_object('especialidades',
                    coalesce((select jsonb_agg(e.especialidade_id order by e.especialidade_id) from public.profissional_servico_especialidade e
                               where e.profissional_id = s.profissional_id and e.funcao_id = s.funcao_id), '[]'::jsonb))
                    order by s.funcao_id)
             from public.profissional_servico s where s.profissional_id = p_profissional), '[]'::jsonb)::text, 'UTF8')), 'hex')
$$;

create function privado.versao_das_regioes(p_profissional uuid)
returns text language sql stable security definer set search_path to '' as $$
  select encode(sha256(convert_to(jsonb_build_object(
           'atende_todo_df', (select p.atende_todo_df from public.profissional p where p.id = p_profissional),
           'regioes', coalesce((select jsonb_agg(r.regiao_id order by r.regiao_id) from public.profissional_regiao r
                                 where r.profissional_id = p_profissional), '[]'::jsonb))::text, 'UTF8')), 'hex')
$$;

-- Vai junto o atende_todo_df, lido no mesmo comando das versões: a versão nunca fica mais nova que o que se mostra.
create function privado.versoes_do_perfil(p_profissional uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('versao_dos_servicos', privado.versao_dos_servicos(p_profissional),
                            'versao_das_regioes', privado.versao_das_regioes(p_profissional),
                            'atende_todo_df', (select p.atende_todo_df from public.profissional p where p.id = p_profissional))
$$;

revoke all on function privado.versao_dos_servicos(uuid), privado.versao_das_regioes(uuid), privado.versoes_do_perfil(uuid)
  from public, anon, authenticated, service_role;

do $ajuste$
declare
  c_antes  constant text := 'return privado.perfil_com_servicos(v_prof);';
  c_depois constant text := 'return privado.perfil_com_servicos(v_prof) || privado.versoes_do_perfil(v_prof.id);';
  v_def    text := pg_get_functiondef('public.meu_perfil_detalhado()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'meu_perfil_detalhado: o trecho esperado não está uma vez só';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;

-- Segunda forma de cada gravação. A de hoje faz as conferências e grava; a recusa por versão desfaz o que ela gravou.
create function public.definir_servicos(servicos jsonb, versao_vista text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_prof  uuid;
  v_antes text;
  v_res   jsonb;
  v_detalhe text;
begin
  select p.id into v_prof from public.profissional p where p.usuario_id = (select auth.uid()) for update;
  v_antes := privado.versao_dos_servicos(v_prof);
  begin
    v_res := public.definir_servicos(definir_servicos.servicos);
  exception when sqlstate 'PGRST' then
    -- Versão velha e pedido que já não vale (função tirada, por exemplo): o app relê, em vez de ver o 422.
    get stacked diagnostics v_detalhe = pg_exception_detail;
    if v_prof is not null and versao_vista <> v_antes and v_detalhe::jsonb ->> 'status' = '422' then
      perform public.erro(409, 'perfil_mudou', 'servicos');
    end if;
    raise;
  end;
  if versao_vista <> v_antes and privado.versao_dos_servicos(v_prof) <> v_antes then
    perform public.erro(409, 'perfil_mudou', 'servicos');
  end if;
  return v_res || privado.versoes_do_perfil(v_prof);
end $$;

create function public.definir_regioes_atendidas(regioes integer[], atende_todo_df boolean, versao_vista text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_prof  uuid;
  v_antes text;
  v_res   jsonb;
begin
  select p.id into v_prof from public.profissional p where p.usuario_id = (select auth.uid()) for update;
  v_antes := privado.versao_das_regioes(v_prof);
  v_res := public.definir_regioes_atendidas(definir_regioes_atendidas.regioes, definir_regioes_atendidas.atende_todo_df);
  if versao_vista <> v_antes and privado.versao_das_regioes(v_prof) <> v_antes then
    perform public.erro(409, 'perfil_mudou', 'regioes');
  end if;
  return v_res || privado.versoes_do_perfil(v_prof);
end $$;

revoke all on function public.definir_servicos(jsonb, text), public.definir_regioes_atendidas(integer[], boolean, text) from public, anon;
grant execute on function public.definir_servicos(jsonb, text), public.definir_regioes_atendidas(integer[], boolean, text) to authenticated;
