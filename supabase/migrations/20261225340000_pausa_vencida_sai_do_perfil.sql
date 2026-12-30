-- A pausa das chamadas que já venceu volta como `null` na leitura do próprio perfil.
--
-- O app relê o perfil, marca a pausa quando vem uma data e a manda de volta ao salvar; com a data vencida, o servidor recusa.
-- `privado.perfil_com_servicos` monta o perfil de `meu_perfil_detalhado` e o que `atualizar_apresentacao_profissional`,
-- `definir_servicos` e `definir_regioes_atendidas` devolvem. A linha não é apagada nem alterada, e o arquivo de
-- "Exportar meus dados" continua com a data gravada (LGPD, art. 18). Função de `privado`: a superfície pública não muda.

select set_config('lock_timeout', '2s', true);

-- ── 1. O perfil que as telas leem ─────────────────────────────────────────────
-- Corpo de 20261127080000; só `pausado_ate` muda.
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
      -- Pausa vencida vale como sem pausa; "até hoje" vale pelo dia de Brasília.
      'pausado_ate', case when pref.pausado_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date then pref.pausado_ate end,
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

-- ── 2. O arquivo dos dados continua com a data gravada ────────────────────────
create function privado.perfil_do_arquivo(prof public.profissional) returns jsonb
language sql stable set search_path = '' as $$
  -- `create_missing` falso: sem linha de preferência o objeto não existe, e nada é acrescentado.
  select jsonb_set(privado.perfil_com_servicos(prof), '{preferencia_chamadas,pausado_ate}',
    coalesce((select to_jsonb(pref.pausado_ate) from public.profissional_preferencia_chamada pref where pref.profissional_id = prof.id),
             'null'::jsonb), false)
$$;
revoke all on function privado.perfil_do_arquivo(public.profissional) from public, anon, authenticated, service_role;

-- A montagem está numa das funções `privado.meus_dados*`: as migrações seguintes guardaram a anterior com outro nome e a
-- embrulharam, e o nome depende de quais já foram aplicadas. Por isso se procura pelo trecho, e tem de haver um só.
do $migracao$
declare
  v_velho constant text := 'privado.perfil_com_servicos(p)';
  v_funcao oid;
  v_def    text;
begin
  select p.oid into strict v_funcao from pg_proc p
   where p.pronamespace = 'privado'::regnamespace and p.proname like 'meus\_dados%' and strpos(p.prosrc, v_velho) > 0;
  v_def := pg_get_functiondef(v_funcao);
  if (length(v_def) - length(replace(v_def, v_velho, ''))) / length(v_velho) <> 1 then
    raise exception 'o arquivo dos dados monta o perfil mais de uma vez: confira a função %', v_funcao::regprocedure;
  end if;
  execute replace(v_def, v_velho, 'privado.perfil_do_arquivo(p)');
end
$migracao$;
