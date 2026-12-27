-- Nome em análise: devolver sem repor o nome na tela (conta excluída no meio, ou nome novo já gravado) guarda o original enquanto
-- algo o segura, e a resposta do comando diz que ele não voltou. Solto, sai 6 meses depois da decisão, na limpeza de sempre.
--
-- Volta: supabase/operacao/voltar-nome-guarda-o-original.sql.

select set_config('lock_timeout', '2s', true);

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     'v_sem_original boolean := false;',
     E'v_sem_original boolean := false;\n  v_guardado boolean := false;'),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$original = e.original - 'nome', decisao = 'manter'$a$,
     $b$original = case when v_guardado then e.original else e.original - 'nome' end, decisao = 'manter'$b$),
    -- Decide antes de mexer na linha.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     E'v_vai := v_e.original ->> ''nome'';\n      end if;',
     E'v_vai := v_e.original ->> ''nome'';\n      end if;\n      v_guardado := v_vai is null and privado.retirada_ainda_presa(v_e.id);'),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     '|| case when v_sem_original',
     $b$|| case when p_acao = 'devolver' and v_vai is null
                 then jsonb_build_object('nome_nao_voltou', true, 'original_guardado', v_guardado) else '{}'::jsonb end
         || case when v_sem_original$b$),
    -- A linha devolvida não entra no laço da limpeza, que só olha retirada em aberto.
    ('privado.apagar_conteudo_retirado_vencido()',
     'return v_n;',
     $b$update privado.conteudo_escondido c set original = c.original - 'nome', apagado_em = coalesce(c.apagado_em, privado.agora())
   where c.conteudo = 'nome' and c.devolvido_em is not null and c.original ? 'nome'
     and c.decidido_em <= privado.agora() - interval '6 months' and not privado.retirada_ainda_presa(c.id);
  get diagnostics v_linhas = row_count;
  return v_n + v_linhas;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'nome_guarda_o_original: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
