-- Ao ocultar uma vaga ou o texto dela, a equipe é avisada das faltas que voltam a contar.
--
-- Ocultar encerra as denúncias abertas dos turnos da vaga, e a falta que uma delas suspendia (20261224160000) volta a contar
-- para quem denunciou. A resposta da operação passa a dizer quais são, com o protocolo de cada denúncia, e quem opera decide se
-- anula cada uma (privado.anular_falta). Nada é anulado sozinho. Sem falta suspensa, a resposta é a de antes.

select set_config('lock_timeout', '2s', true);

create function privado.faltas_suspensas_da_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('posicao_id', p.id, 'ocorrencia_id', d.ocorrencia_id) order by p.id), '[]'::jsonb)
    from public.posicao p
   cross join lateral privado.denuncia_que_suspende_falta(p.id) d
   where p.vaga_id = p_vaga and p.falta and d.resolvido_em is null
$$;

create function privado.aviso_de_faltas(p_faltas jsonb)
returns jsonb language sql immutable set search_path to '' as $$
  select case when jsonb_array_length(p_faltas) = 0 then '{}'::jsonb
              else jsonb_build_object(
                'faltas_que_voltam_a_contar', p_faltas,
                'aviso', 'Estas faltas estavam suspensas por denúncia da própria pessoa e voltaram a contar. Decida se anula cada uma com privado.anular_falta (supabase/operacao/anular-falta.sql).') end
$$;
revoke all on function privado.faltas_suspensas_da_vaga(uuid), privado.aviso_de_faltas(jsonb) from public, anon, authenticated;

do $troca$
declare
  v_funcao regprocedure;
  v_def    text;
  v_par    text[];
begin
  foreach v_funcao in array array['privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 'privado.operacao_moderar_texto(uuid,text,text,uuid)']::regprocedure[] loop
    v_def := pg_get_functiondef(v_funcao);
    foreach v_par slice 1 in array array[
      -- a variável, a leitura antes de encerrar as denúncias, e o aviso na resposta de `ocultar`
      [E'\n  v_oc_id +uuid;\n',                                  E'\\&  v_faltas   jsonb;\n'],
      [E'\n    update public\\.ocorrencia o\n',                   E'\n    v_faltas := privado.faltas_suspensas_da_vaga(v_vaga_id);\\&'],
      [E'(\n      ''moderado_em'', +v_agora\n    \\));(?=\n  else)', E'\\1 || privado.aviso_de_faltas(v_faltas);']]
    loop
      if regexp_count(v_def, v_par[1]) <> 1 then
        raise exception '% mudou: não achei uma vez só %', v_funcao, v_par[1];
      end if;
      v_def := regexp_replace(v_def, v_par[1], v_par[2]);
    end loop;
    execute v_def;
  end loop;
end $troca$;
