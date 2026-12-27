-- Reexibir confere todos os casos da vaga.
--
-- Havendo caso separado ligado à vaga (pela vaga, pelo turno, pela chamada ou pelo conteúdo), `reexibir` e
-- `reexibir-texto` recusam com `409 conteudo_em_denuncia`, sem dizer qual caso. Separar trava as vagas da denúncia antes da
-- ocorrência, na ordem de sempre (docs/OrdemCanonicaDeTravas.md): quem separa e quem reexibe se esperam.
--
-- Volta: supabase/operacao/voltar-reexibir-confere-os-casos-da-vaga.sql.

-- Todas as vagas a que uma denúncia está ligada: a que ela diz, a do turno, a da chamada e a do conteúdo.
create function privado.vagas_da_denuncia(p_oc uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select distinct x.vaga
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
   where o.id = p_oc and o.tipo = 'denuncia' and x.vaga is not null
$$;

create function privado.vaga_com_caso_separado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.denuncia_detalhe d
     where (d.separada_em is not null or d.escondido_id is not null)
       and privado.denuncia_separada(d.ocorrencia_id)
       and p_vaga in (select privado.vagas_da_denuncia(d.ocorrencia_id)))
$$;

create function privado.travar_vagas_da_denuncia(p_oc uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform 1 from public.vaga v where v.id in (select privado.vagas_da_denuncia(p_oc)) order by v.id for no key update;
end $$;

revoke execute on function privado.vagas_da_denuncia(uuid), privado.vaga_com_caso_separado(uuid),
  privado.travar_vagas_da_denuncia(uuid) from public, anon, authenticated, service_role;

-- Trechos acrescentados às funções em vigor. Cada ponto tem de estar uma vez só.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     E'  -- Quem encerra ao mesmo tempo espera aqui, e depois lê a separação.\n',
     E'  -- Quem encerra ao mesmo tempo espera aqui, e depois lê a separação.\n  perform privado.travar_vagas_da_denuncia(v_id);\n'),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     E'    if not privado.vaga_oculta(v_vaga_id) then\n',
     E'    if privado.vaga_com_caso_separado(v_vaga_id) then\n      perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n    end if;\n    if not privado.vaga_oculta(v_vaga_id) then\n'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     E'    select * into v_guardado\n',
     E'    if privado.vaga_com_caso_separado(v_vaga_id) then\n      perform public.erro(409, \'conteudo_em_denuncia\', \'vaga_id\');\n    end if;\n    select * into v_guardado\n')
  ) x (funcao, ponto, novo) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.ponto, ''))) <> length(r.ponto) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.ponto, r.novo);
  end loop;
end $ajustes$;
