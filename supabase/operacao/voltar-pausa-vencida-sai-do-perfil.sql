-- Volta de 20261225340000: o perfil volta a devolver a data gravada. Numa transação só; rode com `psql -1`.
select set_config('lock_timeout', '2s', true);

do $volta$
declare
  v_funcao oid;
begin
  select p.oid into strict v_funcao from pg_proc p
   where p.pronamespace = 'privado'::regnamespace and p.proname like 'meus\_dados%' and strpos(p.prosrc, 'privado.perfil_do_arquivo(p)') > 0;
  execute replace(pg_get_functiondef(v_funcao), 'privado.perfil_do_arquivo(p)', 'privado.perfil_com_servicos(p)');
end
$volta$;

drop function privado.perfil_do_arquivo(public.profissional);

create or replace function privado.perfil_com_servicos(prof public.profissional) returns jsonb
language sql stable set search_path = '' as $$
 select public.perfil_profissional_em_json(prof) || jsonb_build_object(
  'apresentacao', prof.apresentacao, 'onde_trabalhei', prof.onde_trabalhei, 'experiencia_faixa', prof.experiencia_faixa,
  'cursos', to_jsonb(coalesce(prof.cursos, '{}'::text[])), 'idiomas', to_jsonb(coalesce(prof.idiomas, '{}'::text[])),
  'atende_todo_df', prof.atende_todo_df,
  'regioes', coalesce((select jsonb_agg(to_jsonb(r) order by r.id) from public.profissional_regiao pr
    join public.regiao_administrativa r on r.id = pr.regiao_id where pr.profissional_id = prof.id), '[]'::jsonb),
  'servicos', coalesce((select jsonb_agg(jsonb_strip_nulls(to_jsonb(s) - array['profissional_id','funcao_id','extras','atualizado_em']) ||
    jsonb_build_object('funcao', to_jsonb(f) - 'ativo', 'especialidades', coalesce((select jsonb_agg(to_jsonb(e) order by e.nome)
      from public.profissional_servico_especialidade se join public.especialidade e on e.id = se.especialidade_id
      where se.profissional_id = s.profissional_id and se.funcao_id = s.funcao_id), '[]'::jsonb)) order by f.nome)
    from public.profissional_servico s join public.funcao f on f.id = s.funcao_id
    where s.profissional_id = prof.id), '[]'::jsonb))
  || coalesce(
    (select jsonb_build_object('preferencia_chamadas', jsonb_build_object(
      'aceita_de_quem_ja_trabalhou', pref.aceita_de_quem_ja_trabalhou,
      'pausado_ate', pref.pausado_ate,
      'antecedencia_minima_h', pref.antecedencia_minima_h,
      'aceita_de', pref.aceita_de,
      -- "Aceito chamadas diretas" (0.2.88): a tela lê o que o `definir_preferencia_chamadas` gravou; ausente valeria false.
      'aceita_chamadas', coalesce(pref.aceita_chamadas, false)
    )
    -- `pendencias_para_busca` só vem com `aceita_chamadas` true: a mesma regra de `definir_preferencia_chamadas`.
    || case when coalesce(pref.aceita_chamadas, false)
         then jsonb_build_object('pendencias_para_busca', privado.pendencias_para_busca(pref.profissional_id))
         else '{}'::jsonb end)
    from public.profissional_preferencia_chamada pref
    where pref.profissional_id = prof.id),
    '{}'::jsonb
  )
$$;
