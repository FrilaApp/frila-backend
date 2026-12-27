-- Volta da 20261225389100. Recusa enquanto houver original guardado de nome devolvido: sem a migração, a limpeza não o alcança.
begin;
set local lock_timeout = '5s';
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.conteudo_escondido where conteudo = 'nome' and devolvido_em is not null and original ? 'nome') then
    raise exception 'há original guardado de nome devolvido: a volta o deixaria sem prazo';
  end if;
  for r in select * from (values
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
  return v_n + v_linhas;$b$),
    -- A declaração sai por último, depois de quem a usa.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     'v_sem_original boolean := false;',
     E'v_sem_original boolean := false;\n  v_guardado boolean := false;')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if position(r.depois in v_def) = 0 then
      raise exception 'voltar nome_guarda_o_original: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
commit;
