-- Contas de demonstração só enxergam contas de demonstração: a regra de privado.mesma_populacao passa a valer também no
-- perfil, no aceite de convite de membro e na denúncia. Um estabelecimento é de demonstração só quando todos os membros são; com um membro de fora, ou sem
-- membro nenhum, não é.
--
-- Volta: supabase/operacao/voltar-demonstracao-so-enxerga-demonstracao.sql.

select set_config('lock_timeout', '2s', true);

create function privado.casa_da_mesma_populacao(p_estabelecimento uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select bool_and(u.demonstracao) from public.membro_estabelecimento m join public.usuario u on u.id = m.usuario_id
                    where m.estabelecimento_id = p_estabelecimento), false)
       = privado.conta_de_demonstracao()
$$;
revoke execute on function privado.casa_da_mesma_populacao(uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('public.perfil_publico(uuid)',
     'v_perfil := privado.perfil_publico_profissional(perfil_publico.id)',
     E'if not privado.mesma_populacao(v_prof_user) then\n      perform public.erro(404, ''nao_encontrado'');\n    end if;\n\n    v_perfil := privado.perfil_publico_profissional(perfil_publico.id)'),
    ('public.perfil_publico(uuid)',
     'v_perfil := privado.estabelecimento_publico(perfil_publico.id)',
     E'if not privado.casa_da_mesma_populacao(perfil_publico.id) then\n      perform public.erro(404, ''nao_encontrado'');\n    end if;\n\n    v_perfil := privado.estabelecimento_publico(perfil_publico.id)'),
    -- A recusa desfaz a marcação de uso: o convite não é gasto.
    ('public.aceitar_convite_membro(text)',
     'select * into v_membro',
     E'if not privado.casa_da_mesma_populacao(v_convite.estabelecimento_id) then\n    perform public.erro(422, ''convite_invalido'');\n  end if;\n\n  select * into v_membro'),
    ('public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text,text)',
     'if v_estab is null then',
     'if v_estab is null or not privado.casa_da_mesma_populacao(v_estab) then'),
    ('public.denunciar(text,uuid,text,text,uuid,uuid,uuid,uuid,text,uuid,text,text,text)',
     'if v_usuario is null then',
     'if v_usuario is null or not privado.mesma_populacao(v_usuario) then')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
