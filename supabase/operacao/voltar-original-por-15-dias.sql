-- Volta da 20261225395000. Recusa enquanto houver original guardado depois de "não violou as regras": sem a migração, o prazo
-- de contestar se perde. Espere o prazo, o que ainda o segura e a rotina diária passar.
begin;
set local lock_timeout = '5s';
-- Espera a decisão que ainda não confirmou e segura as novas até o fim. Não decida casos durante a volta.
lock table privado.conteudo_escondido in share mode;
do $volta$
declare
  r     record;
  v_def text;
  v_fn  text;
  v_antes text;
begin
  if exists (select 1 from privado.conteudo_escondido c
              where c.nao_voltou is not null
                 or c.conteudo = 'nome' and c.devolvido_em is not null and c.original ? 'nome'
                    and c.decidido_em > privado.agora() - privado.prazo_do_original()) then
    raise exception 'há original guardado dentro do prazo de contestar: a volta o perderia';
  end if;
  -- Todos os trechos de uma função saem juntos, e ela é gravada uma vez só.
  for v_fn in select unnest(array['privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 'privado.foto_guardada_por_decisao(uuid)',
                                  'privado.apagar_conteudo_retirado_vencido()', 'privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
                                  'privado.conteudo_ja_apagado(uuid)']) loop
    v_def := pg_get_functiondef(v_fn::regprocedure);
    v_antes := v_def;
    for r in select * from (values
      ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
       'perform privado.devolver_conteudo(v_e.id);',
       'perform privado.devolver_e_guardar(v_e.id);'),
      ('privado.foto_guardada_por_decisao(uuid)',
       'and not privado.conteudo_validado(e.id))',
       $b$and not privado.conteudo_validado(e.id))
      or exists (select 1 from privado.conteudo_escondido g
                  where g.conteudo = 'foto_perfil' and g.referencia = p_midia and g.nao_voltou is not null)
         and not exists (select 1 from privado.conteudo_escondido v
                          where v.conteudo = 'foto_perfil' and v.referencia = p_midia and privado.conteudo_validado(v.id))$b$),
      ('privado.apagar_conteudo_retirado_vencido()',
       'if privado.nome_devolvido_segurado(e.id) then',
       $b$continue when e.decidido_em > privado.agora() - privado.prazo_do_original();
    if privado.nome_devolvido_segurado(e.id) then$b$),
      ('privado.apagar_conteudo_retirado_vencido()',
       'return v_n;',
       $b$for e in select * from privado.conteudo_escondido c
            where c.nao_voltou is not null and c.decidido_em <= privado.agora() - privado.prazo_do_original()
            order by c.id for no key update skip locked loop
    if privado.nao_voltou_segurado(e.id) then
      -- A primeira passagem fica anotada no que se guarda: depois dela não se abre contestação nova.
      update privado.conteudo_escondido c set nao_voltou = c.nao_voltou || jsonb_build_object('passou_em', privado.agora())
       where c.id = e.id and not c.nao_voltou ? 'passou_em';
      continue;
    end if;
    update privado.conteudo_escondido c set nao_voltou = null, apagado_em = coalesce(c.apagado_em, privado.agora())
     where c.id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;$b$),
      ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
       $a$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then$a$,
       $b$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome')
     and not (v_e.decisao = 'manter' and v_e.nao_voltou is not null) then$b$),
      ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
       $a$if v_e.original ? 'passou_em' and not exists ($a$,
       $b$if (v_e.original ? 'passou_em' or coalesce(v_e.nao_voltou ? 'passou_em', false)) and not exists ($b$),
      ('privado.conteudo_ja_apagado(uuid)',
       'select not privado.original_existe(p_escondido)',
       $b$select not exists (select 1 from privado.conteudo_escondido g where g.id = p_escondido and g.nao_voltou is not null)
     and not privado.original_existe(p_escondido)$b$)
    ) x (funcao, antes, depois) where x.funcao = v_fn loop
      if position(r.depois in v_def) = 0 then
        raise exception 'voltar original_por_15_dias: trecho não encontrado em %', v_fn;
      end if;
      v_def := replace(v_def, r.depois, r.antes);
    end loop;
    if v_def = v_antes then
      raise exception 'voltar original_por_15_dias: nada a trocar em %', v_fn;
    end if;
    execute v_def;
  end loop;
end $volta$;
drop function privado.operacao_ler_original(uuid, text, uuid);
drop function privado.devolver_e_guardar(uuid);
drop function privado.nao_voltou_segurado(uuid);
drop function privado.prazo_do_original();
-- As leituras já anotadas ficam: a lista de ações segue aceitando `ver_original`.
alter table privado.conteudo_escondido drop column nao_voltou;
commit;
