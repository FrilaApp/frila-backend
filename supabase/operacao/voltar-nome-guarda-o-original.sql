-- Volta da 20261225389100. Recusa enquanto houver original guardado de nome devolvido: sem a migração, a limpeza não o alcança.
-- Espere o que o segura acabar e a rotina diária passar.
begin;
set local lock_timeout = '5s';
-- Espera a devolução que ainda não confirmou e segura as novas até o fim. Não rode comandos de nome durante a volta.
lock table privado.conteudo_escondido in share mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.conteudo_escondido where conteudo = 'nome' and devolvido_em is not null and original ? 'nome') then
    raise exception 'há original guardado de nome devolvido: a volta o deixaria sem prazo';
  end if;
  for r in select * from (values
    -- Sem repor na tela, o original fica para a rotina decidir.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$original = e.original - 'nome', decisao = 'manter'$a$,
     $b$original = case when v_vai is null then e.original else e.original - 'nome' end, decisao = 'manter'$b$),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     '|| case when v_sem_original',
     $b$|| case when p_acao = 'devolver' and v_vai is null
                 then jsonb_build_object('nome_nao_voltou', true, 'original_guardado', true,
                                         'segurado', privado.nome_devolvido_segurado(v_e.id)) else '{}'::jsonb end
         || case when v_sem_original$b$),
    -- A linha devolvida não entra no laço da limpeza, que só olha retirada em aberto.
    ('privado.apagar_conteudo_retirado_vencido()',
     'return v_n;',
     $b$for e in select * from privado.conteudo_escondido c
            where c.conteudo = 'nome' and c.devolvido_em is not null and c.original ? 'nome'
            order by c.id for no key update skip locked loop
    -- Com a linha travada, a pergunta é feita de novo: a contestação que entrou antes já é vista.
    if privado.nome_devolvido_segurado(e.id) then
      -- A primeira passagem fica anotada no que se guarda.
      update privado.conteudo_escondido c set original = c.original || jsonb_build_object('passou_em', privado.agora())
       where c.id = e.id and not c.original ? 'passou_em';
      continue;
    end if;
    update privado.conteudo_escondido c set original = c.original - 'nome', apagado_em = coalesce(c.apagado_em, privado.agora())
     where c.id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;$b$),
    -- Quem denunciou contesta o "não se confirmou": a marca vale para o original ainda guardado, e não há retirada a apagar.
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     $a$if not found or v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then$a$,
     $b$if not found or (v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null)
     and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then$b$)
    ,
    -- A retirada de 6 meses: o separado sem marca também segura.
    ('privado.retirada_ainda_presa(uuid)',
     $a$d.separada_em is not null and exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))$a$,
     $b$d.separada_em is not null and not exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and not (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))$b$)
    ,
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'if privado.conteudo_ja_apagado(v_e.id) then',
     $b$if v_e.original ? 'passou_em' and not exists (
          select 1 from privado.contestacao_da_retirada c where c.escondido_id = v_e.id and c.respondida_em is null) then
      perform public.erro(409, 'prazo_de_contestar_encerrado');
    end if;
    if privado.conteudo_ja_apagado(v_e.id) then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if position(r.depois in v_def) = 0 then
      raise exception 'voltar nome_guarda_o_original: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
drop function privado.nome_devolvido_segurado(uuid);
commit;
