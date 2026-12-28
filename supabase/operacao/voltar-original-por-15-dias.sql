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
                    and privado.vence_o_original(c.decisao, c.decidido_em) > privado.agora()) then
    raise exception 'há original guardado dentro do prazo de contestar: a volta o perderia';
  end if;
  -- Todos os trechos de uma função saem juntos, e ela é gravada uma vez só.
  for v_fn in select unnest(array['privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', 'privado.foto_guardada_por_decisao(uuid)',
                                  'privado.apagar_conteudo_retirado_vencido()', 'privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
                                  'privado.conteudo_ja_apagado(uuid)', 'privado.apagar_original_validado(uuid)',
                                  'privado.vigiar_contestacoes()']) loop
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
      ('privado.apagar_conteudo_retirado_vencido()',
       'if privado.nome_devolvido_segurado(e.id) then',
       $b$-- O validado como crime não espera o prazo; a violação confirmada depois leva os 6 meses, com aviso.
    continue when not privado.original_validado(e.id)
      and not (privado.vence_o_original(e.decisao, e.decidido_em) <= privado.agora()
               and (e.decisao = 'manter' or coalesce(e.aviso_de_apagamento_em <= privado.agora() - interval '7 days', false)));
    if privado.nome_devolvido_segurado(e.id) then$b$),
      ('privado.apagar_conteudo_retirado_vencido()',
       'return v_n;',
       $b$for e in select * from privado.conteudo_escondido c
            where c.nao_voltou is not null
              and (privado.original_validado(c.id)
                   or privado.vence_o_original(c.decisao, c.decidido_em) <= privado.agora()
                      and (c.decisao = 'manter' or c.aviso_de_apagamento_em <= privado.agora() - interval '7 days'))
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
     and not privado.original_existe(p_escondido)$b$),
    -- Validado como crime, o que está guardado de um conteúdo mantido sai na hora.
    ('privado.apagar_original_validado(uuid)',
     $a$return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');$a$,
     $b$if not privado.original_validado(p_escondido)
       or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
      return jsonb_build_object('apaga', false, 'porque', 'nao_retirado');
    end if;
    -- A validação dispensa o prazo, não quem segura: outro caso ou pedido de autoridade continuam valendo.
    if v_e.conteudo = 'nome' and privado.nome_devolvido_segurado(v_e.id)
       or v_e.conteudo not in ('nome', 'foto_perfil') and privado.nao_voltou_segurado(v_e.id) then
      return jsonb_build_object('apaga', false, 'porque', 'outro_caso_ou_ordem');
    end if;
    perform privado.apagar_conteudo_retirado_vencido();
    perform privado.soltar_fotos_guardadas_pelo_caso();
    return jsonb_build_object('apaga', true, 'o_que', case when v_e.conteudo = 'foto_perfil' then 'foto' else 'texto' end);$b$),
    -- O aviso de 7 dias antes, para o que passou a ser violação.
    ('privado.vigiar_contestacoes()',
     'return v_total;',
     $b$for v_c in
    select e.id, 'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo
      from privado.conteudo_escondido e
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = e.id order by o.criada_em, o.id limit 1) p on true
     where e.decisao = 'retirar' and e.devolvido_em is not null and e.aviso_de_apagamento_em is null
       and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')
       and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'
     for no key update of e skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;$b$)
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
drop function privado.operacao_aceitar_contestacao(uuid, text, text, uuid);
drop function privado.apagar_nao_voltou(uuid);
drop function privado.original_validado(uuid);
drop function privado.vence_o_original(text, timestamptz);
drop function privado.devolver_e_guardar(uuid);
drop function privado.nao_voltou_segurado(uuid);
drop function privado.prazo_do_original();
-- O que já foi anotado fica: a lista de ações segue aceitando `ver_original` e `contestacao_aceita`.
alter table privado.conteudo_escondido drop column nao_voltou;
commit;
