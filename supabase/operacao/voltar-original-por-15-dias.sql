-- Volta da 20261225398000. Recusa enquanto houver original guardado depois de "não violou as regras": sem a migração, o prazo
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
  for v_fn in select unnest(array['privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 'privado.foto_presa_a_denuncia(uuid)', 'privado.foto_guardada_por_decisao(uuid)',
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
                  where g.conteudo = 'foto_perfil' and g.referencia = p_midia and g.nao_voltou is not null and not privado.original_validado(g.id))$b$),
    -- A foto mantida e depois validada como crime não fica presa ao próprio caso separado.
    ('privado.foto_presa_a_denuncia(uuid)',
     'privado.conteudo_validado(v.escondido_id)',
     '(privado.conteudo_validado(v.escondido_id) or privado.mantido_validado(v.escondido_id))'),
      ('privado.apagar_conteudo_retirado_vencido()',
       'if privado.nome_devolvido_segurado(e.id) then',
       $b$-- O validado como crime não espera o prazo.
    continue when not privado.original_validado(e.id) and e.decidido_em > privado.agora() - privado.prazo_do_original();
    if privado.nome_devolvido_segurado(e.id) then$b$),
      ('privado.apagar_conteudo_retirado_vencido()',
       'return v_n;',
       $b$for e in select * from privado.conteudo_escondido c
            where c.nao_voltou is not null
              and (privado.original_validado(c.id) or c.decidido_em <= privado.agora() - privado.prazo_do_original())
            order by c.id for no key update skip locked loop
    v_n := v_n + privado.apagar_nao_voltou(e.id)::integer;
  end loop;
  return v_n;$b$),
      ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
       $a$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then$a$,
       $b$and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome')
     and v_e.nao_voltou is null then$b$),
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
drop function privado.apagar_nao_voltou(uuid);
CREATE OR REPLACE FUNCTION privado.apagar_original_validado(p_escondido uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_e  privado.conteudo_escondido%rowtype;
  v_id uuid;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  if not found then
    return jsonb_build_object('apaga', false);
  end if;
  if v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then
    return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');
  end if;
  if not privado.conteudo_validado(p_escondido) then
    return jsonb_build_object('apaga', false);
  end if;
  -- Outro caso, comum ou separado, ou uma ordem de autoridade que ainda precisa: não sai.
  if (v_e.conteudo = 'foto_perfil' and (privado.foto_presa_a_caso(v_e.referencia)
                                        or cardinality(privado.ordens_que_prendem('foto', v_e.referencia)) > 0))
     or (v_e.conteudo <> 'foto_perfil' and privado.retirada_ainda_presa(v_e.id)) then
    return jsonb_build_object('apaga', false, 'porque', 'outro_caso_ou_ordem');
  end if;
  perform privado.apagar_conteudo_retirado_vencido();
  perform privado.soltar_fotos_guardadas_pelo_caso();
  for v_id in select b.midia_id from privado.foto_barrada b join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
               where k.escondido_id = p_escondido and b.identica and not privado.foto_presa_a_caso(b.midia_id) loop
    perform privado.pedir_expurgo_da_foto(v_id);
  end loop;
  return jsonb_build_object('apaga', true, 'o_que', case when v_e.conteudo = 'foto_perfil' then 'foto' else 'texto' end,
    'copias_depois', exists (select 1 from privado.copias_identicas(p_escondido) c where c.esperando));
end $function$;
drop function privado.sobrou_do_validado(uuid);
drop function privado.mantido_validado(uuid);
drop function privado.original_validado(uuid);
drop function privado.devolver_e_guardar(uuid);
drop function privado.nao_voltou_segurado(uuid);
drop function privado.prazo_do_original();
-- O que já foi anotado fica: a lista de ações segue aceitando `ver_original`.
alter table privado.conteudo_escondido drop column nao_voltou;
commit;
