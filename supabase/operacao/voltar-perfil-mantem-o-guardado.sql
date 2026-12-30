-- Volta de 20261225434000_perfil_mantem_o_guardado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Com a 20261225431000 aplicada, a função é dela: rode antes a volta dela. No pacote da 431, este arquivo roda na mesma transação,
-- logo antes dela. Depois de uma volta à mão, apague a linha da migração em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

do $volta$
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
  v_par    text[];
begin
  if to_regprocedure('privado.sem_o_apagado(jsonb,text[])') is not null then
    raise exception 'voltar_perfil_mantem_o_guardado: a 20261225431000 está aplicada. Nada foi desfeito.';
  end if;
  foreach v_par slice 1 in array array[[c_depois, c_antes], [c_sem, c_velho]] loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'voltar_perfil_mantem_o_guardado: % não está como a 20261225434000 deixou. Nada foi desfeito.', c_funcao;
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
  drop function privado.marcar_texto_refeito(uuid, jsonb);
end $volta$;
