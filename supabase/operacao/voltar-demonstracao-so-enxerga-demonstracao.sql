-- Volta de 20261225393000_demonstracao_so_enxerga_demonstracao.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-demonstracao-so-enxerga-demonstracao.sql
-- Nenhuma linha muda.

begin;
select set_config('lock_timeout', '2s', true);

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select y.funcao, y.antes, y.depois from (select row_number() over () as n, x.* from (values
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
  ) x (funcao, antes, depois)) y order by y.n desc loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho da ida não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

drop function privado.casa_da_mesma_populacao(uuid);

commit;
