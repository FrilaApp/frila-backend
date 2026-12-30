-- Salvar o perfil mantém o que estava guardado: só conta como mudança da pessoa o que ela mudou em relação ao que o perfil mostra.
-- A função e as duas trocas são as da 20261225431000; onde já estão, nada é feito. Volta: supabase/operacao/voltar-perfil-mantem-o-guardado.sql.

set local lock_timeout = '2s';

do $mudanca$
declare
  c_funcao constant regprocedure := 'public.atualizar_apresentacao_profissional(jsonb)';
  c_velho  constant text := $a$perform privado.marcar_texto_apagado(v_prof.id, campos.vazios)
    from (select array_agg(k) as vazios from jsonb_each(v_c) c (k, v)
           where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v in ('null', '""', '[]')) campos
   where campos.vazios is not null and not exists (select 1 from jsonb_each(v_c) c (k, v) where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v not in ('null', '""', '[]'));
 return privado.perfil_com_servicos$a$;
  c_sem    constant text := $b$return privado.perfil_com_servicos$b$;
  c_antes  constant text := $a$ begin
  update public.profissional p set$a$;
  c_depois constant text := $b$ perform privado.marcar_texto_refeito(v_prof.id, v_c);
 begin
  update public.profissional p set$b$;
  v_def    text := pg_get_functiondef(c_funcao);
  v_tem    boolean := to_regprocedure('privado.marcar_texto_refeito(uuid,jsonb)') is not null;
  v_chama  integer := (length(v_def) - length(replace(v_def, c_depois, ''))) / length(c_depois);
  v_resta  boolean := position('privado.marcar_texto_apagado(' in v_def) > 0;
  v_par    text[];
begin
  if v_tem and v_chama = 1 and not v_resta then
    return;
  end if;
  if v_tem or v_chama > 0 or not v_resta then
    raise exception 'perfil_mantem_o_guardado: a mudança está pela metade. Nada foi feito.';
  end if;

  execute $f$create function privado.marcar_texto_refeito(p_profissional uuid, p_pedido jsonb)
returns void language sql security definer set search_path to '' as $$
  select privado.marcar_texto_apagado(p_profissional, x.campos)
    from (select array_agg(k) as campos
            from jsonb_each(p_pedido) c (k, v)
            join public.profissional p on p.id = p_profissional
           where k in ('apresentacao', 'onde_trabalhei')
             and nullif(nullif(nullif(v, 'null'), '""'), '[]')
                 is distinct from nullif(nullif(nullif(coalesce(to_jsonb(p) -> k, 'null'), 'null'), '""'), '[]')
          union all
          -- Dos cursos, só o que a tela mostrava e a pessoa tirou.
          select array_agg('curso:' || c)
            from public.profissional p cross join unnest(p.cursos) c
           where p.id = p_profissional and p_pedido ? 'cursos'
             and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(p_pedido -> 'cursos') = 'array'
                                                                          then p_pedido -> 'cursos' else '[]' end) q where q = c)) x
   where x.campos is not null
$$;$f$;
  revoke all on function privado.marcar_texto_refeito(uuid, jsonb) from public, anon, authenticated, service_role;

  foreach v_par slice 1 in array array[[c_velho, c_sem], [c_antes, c_depois]] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception '%: o trecho esperado não está uma vez só', c_funcao;
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $mudanca$;
