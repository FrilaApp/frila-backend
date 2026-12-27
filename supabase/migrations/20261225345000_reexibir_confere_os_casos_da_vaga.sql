-- Devolver e reexibir conferem todos os casos da vaga.
--
-- Havendo caso separado ligado à vaga, o texto e a vaga não voltam: `reexibir`, `reexibir-texto` e `manter` recusam com
-- `409 conteudo_em_denuncia`, sem dizer qual caso, e desfazer outra separação não devolve o texto. Liga o caso à vaga: a vaga
-- que ele diz, a do turno, a da chamada, a do conteúdo, a da retirada ligada a ele, e as vagas do mesmo evento com o mesmo
-- texto. Separar, liberar e decidir travam essas vagas, em ordem de id, antes de chamada, conteúdo e ocorrência, na ordem de
-- sempre (docs/OrdemCanonicaDeTravas.md).
--
-- Volta: supabase/operacao/voltar-reexibir-confere-os-casos-da-vaga.sql.

-- As vagas ligadas a uma denúncia.
create function privado.vagas_da_denuncia(p_oc uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with direta (vaga) as (
    select x.vaga
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
      left join lateral privado.conteudo_da_denuncia(o.id) c on true
     cross join lateral (values
        (d.vaga_id),
        ((select p.vaga_id from public.turno t join public.posicao p on p.id = t.posicao_id where t.id = o.turno_id)),
        ((select ch.vaga_id from public.chamada ch where ch.id = o.chamada_id)),
        (case when c.conteudo = 'texto_vaga' then c.referencia end),
        (case when e.conteudo = 'texto_vaga' then e.referencia end),
        ((select ch.vaga_id from public.chamada ch where c.conteudo = 'recado_chamada' and ch.id = c.referencia))
      ) x (vaga)
     where o.id = p_oc and o.tipo = 'denuncia'
    union
    select case r.conteudo
             when 'texto_vaga' then r.referencia
             when 'recado_chamada' then (select ch.vaga_id from public.chamada ch where ch.id = r.referencia)
             else privado.vaga_da_retirada(l.retirada)
           end
      from privado.retirada_ligada_a_denuncia l
      left join privado.conteudo_escondido r on r.id = l.retirada
     where l.ocorrencia_id = p_oc
  ),
  -- O texto como foi escrito, esteja ele no ar ou guardado.
  irmas (vaga, evento, texto) as (
    select v.id, v.evento_id, jsonb_build_array(
             case when g.vaga_id is null then v.responsavel_local else g.responsavel_local end,
             case when g.vaga_id is null then v.traje else g.traje end,
             case when g.vaga_id is null then v.observacoes else g.observacoes end,
             v.local)
      from public.vaga v
      left join privado.texto_da_vaga_ocultado g on g.vaga_id = v.id
     where v.evento_id in (select w.evento_id from public.vaga w join direta y on y.vaga = w.id)
  )
  select vaga from direta where vaga is not null
  union
  select i.vaga from irmas o join irmas i on i.evento = o.evento and i.texto = o.texto where o.vaga in (select vaga from direta)
$$;

create function privado.vaga_com_caso_separado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.denuncia_detalhe d
     where (d.separada_em is not null or d.escondido_id is not null)
       and privado.denuncia_separada(d.ocorrencia_id)
       and p_vaga in (select privado.vagas_da_denuncia(d.ocorrencia_id)))
$$;

-- As vagas da denúncia e as das que dividem o conteúdo com ela: separar ou decidir uma mexe nas outras.
create function privado.travar_vagas_da_denuncia(p_oc uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform 1 from public.vaga v
   where v.id in (
     select g.vaga
       from (select p_oc as oc
             union
             select outra.ocorrencia_id from privado.denuncia_detalhe d
               join privado.denuncia_detalhe outra on outra.escondido_id = d.escondido_id
              where d.ocorrencia_id = p_oc
             union
             select d.ocorrencia_id from privado.conteudo_da_denuncia(p_oc) c
               join privado.conteudo_escondido e on e.conteudo = c.conteudo and e.referencia = c.referencia
               join privado.denuncia_detalhe d on d.escondido_id = e.id) x
      cross join lateral privado.vagas_da_denuncia(x.oc) g (vaga))
   order by v.id
     for no key update;
end $$;

revoke execute on function privado.vagas_da_denuncia(uuid), privado.vaga_com_caso_separado(uuid),
  privado.travar_vagas_da_denuncia(uuid) from public, anon, authenticated, service_role;

-- Trechos acrescentados às funções em vigor. Cada ponto tem de estar uma vez só.
do $ajustes$
declare
  c_travar constant text := E'  perform privado.travar_vagas_da_denuncia(v_id);\n';
  c_conteudo constant text := E'  perform privado.travar_conteudo_de(v_id);\n';
  c_recusa constant text := E'    if privado.vaga_com_caso_separado(v_vaga_id) then\n      perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n    end if;\n';
  -- A recusa vem depois do "não está oculta": quem não ocultou nada não aprende que há um caso.
  c_sem_vaga constant text := E'      perform public.erro(422, \'campo_invalido\', \'vaga_nao_ocultada\');\n    end if;\n';
  c_sem_texto constant text := E'      perform public.erro(422, \'campo_invalido\', \'texto_nao_ocultado\');\n    end if;\n';
  c_volta constant text := E'  v_e.original := v_e.original - v_e.apagado;\n';
  c_decide constant text := E'  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);\n';
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)', c_conteudo, c_travar || c_conteudo),
    ('privado.operacao_liberar_com_regra(uuid,text,uuid,text)', c_conteudo, c_travar || c_conteudo),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', c_conteudo, c_travar || c_conteudo),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)', c_decide,
     E'  if v_decisao = \'manter\' and v_e.conteudo = \'texto_vaga\' and privado.vaga_com_caso_separado(v_e.referencia) then\n    perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n  end if;\n' || c_decide),
    ('privado.devolver_conteudo(uuid)', c_volta,
     E'  if v_e.conteudo = \'texto_vaga\' and privado.vaga_com_caso_separado(v_e.referencia) then\n    return false;\n  end if;\n' || c_volta),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)', c_sem_vaga, c_sem_vaga || c_recusa),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)', c_sem_texto, c_sem_texto || c_recusa)
  ) x (funcao, ponto, novo) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.ponto, ''))) <> length(r.ponto) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.ponto, r.novo);
  end loop;
end $ajustes$;
