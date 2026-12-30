-- O ponto no mapa da vaga segue a denúncia urgente do texto dela.
--   * Texto de vaga fora do ar por denúncia urgente, sem decisão: quem não tem turno confirmado vê só o centro da região,
--     como nas casas sem CNPJ.
--   * Retirado com o problema no endereço (ou sem resposta): o ponto da vaga e das cópias vira o centro da região, para todos.
--     O exato fica guardado à parte e sai aos 6 meses, com o endereço.
--   * Retirado sem problema no endereço, mantido, devolvido ou com a resposta corrigida: o exato volta.
--   * Região sem centro no catálogo: vale o do Plano Piloto, e o ponto exato sai do mesmo jeito.
--
-- Volta: supabase/operacao/voltar-ponto-do-endereco-denunciado.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.texto_da_vaga_ocultado add column if not exists ponto extensions.geography(point, 4326);
comment on column privado.texto_da_vaga_ocultado.ponto is 'O ponto exato, quando a retirada com o problema no endereço o tirou.';

create function privado.centro_para_a_vaga(p_regiao text)
returns extensions.geography language sql stable security definer set search_path to '' as $$
  select c.ponto from privado.centro_da_regiao c join public.regiao_administrativa r on r.id = c.regiao_id
   where r.nome in (p_regiao, 'Plano Piloto') order by (r.nome = p_regiao) desc nulls last limit 1
$$;

create function privado.ponto_reservado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.conteudo = 'texto_vaga' and e.devolvido_em is null and e.decisao is null
       and e.regra::text in ('conteudo_intimo', 'violencia_mulher')
       and (e.referencia = p_vaga or coalesce(e.original -> 'copias', '[]') ? p_vaga::text
            or coalesce(e.original -> 'locais', '[]') ? p_vaga::text))
$$;

-- Toda mudança no registro reflete nas vagas dele, as de antes e as de agora.
create function privado.acompanhar_ponto_da_vaga()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_vagas uuid[];
begin
  if new.conteudo <> 'texto_vaga' then
    return null;
  end if;
  v_vagas := array[new.referencia] || array(select x::uuid from jsonb_array_elements_text(
    coalesce(new.original -> 'copias', '[]') || coalesce(new.original -> 'locais', '[]')
    || case when tg_op = 'UPDATE' then coalesce(old.original -> 'copias', '[]') || coalesce(old.original -> 'locais', '[]') else '[]' end) x);
  if new.decisao = 'retirar' and new.endereco_no_problema is not false and new.devolvido_em is null then
    -- Só guarda o que ainda não é o centro: o gatilho roda de novo quando o prazo apaga o registro.
    update privado.texto_da_vaga_ocultado t set ponto = v.ponto
      from public.vaga v
     where v.id = t.vaga_id and v.id = any (v_vagas) and t.ponto is null
       and not extensions.st_equals(v.ponto::extensions.geometry, privado.centro_para_a_vaga(v.regiao_administrativa)::extensions.geometry);
    update public.vaga v set ponto = privado.centro_para_a_vaga(v.regiao_administrativa) where v.id = any (v_vagas);
  else
    -- Deixou de ser "sim": o exato volta. O gatilho vaga_ponto_publico recalcula o que quem não confirmou vê.
    update public.vaga v set ponto = t.ponto from privado.texto_da_vaga_ocultado t
     where t.vaga_id = v.id and v.id = any (v_vagas) and t.ponto is not null;
    update privado.texto_da_vaga_ocultado t set ponto = null where t.vaga_id = any (v_vagas) and t.ponto is not null;
    update public.vaga v set mostra_endereco = v.mostra_endereco where v.id = any (v_vagas);
  end if;
  return null;
end $$;
create trigger conteudo_escondido_ponto_da_vaga
  after insert or update of decisao, endereco_no_problema, devolvido_em, original on privado.conteudo_escondido
  for each row execute function privado.acompanhar_ponto_da_vaga();

revoke execute on function privado.centro_para_a_vaga(text), privado.ponto_reservado(uuid), privado.acompanhar_ponto_da_vaga() from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.definir_ponto_publico_da_vaga()',
     'new.mostra_endereco := privado.casa_mostra_endereco(new.estabelecimento_id);',
     'new.mostra_endereco := privado.casa_mostra_endereco(new.estabelecimento_id) and not privado.ponto_reservado(new.id);'),
    ('privado.definir_ponto_publico_da_vaga()',
     'new.ponto_publico := privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto);',
     'new.ponto_publico := case when new.mostra_endereco then new.ponto when privado.ponto_reservado(new.id) then privado.centro_para_a_vaga(new.regiao_administrativa) else privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto) end;'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) then t.local end',
     E'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) then t.local end,\n           ponto = case when v_fica then t.ponto end'),
    -- Sem decisão, o arquivo traz o endereço como era, também para quem deixou de vê-lo na vaga.
    ('privado.enderecos_do_arquivo(jsonb)',
     $a$when x.o #>> '{vaga,local}' = 'Texto não disponível' and g.local is not null$a$,
     $b$when (x.o #>> '{vaga,local}' = 'Texto não disponível'
                                                or x.o #>> '{vaga,local}' = 'Endereço após a confirmação' and exists (select 1 from public.vaga w
                                                     where w.id = g.vaga_id and privado.casa_mostra_endereco(w.estabelecimento_id)))
                                               and g.local is not null$b$),
    -- Quem repõe o endereço repõe também o ponto, antes que a linha guardada saia.
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     E'else v.local end\n    from guardado g',
     E'else v.local end,\n         ponto             = coalesce(g.ponto, v.ponto)\n    from guardado g'),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     E'update public.vaga v set local = g.local\n',
     E'update public.vaga v set local = g.local, ponto = coalesce(g.ponto, v.ponto)\n'),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     'set local = null where coalesce',
     'set local = null, ponto = null where coalesce'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     'then v_guardado.local else g.local end',
     E'then v_guardado.local else g.local end,\n           ponto             = coalesce(v_guardado.ponto, g.ponto)')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- O que já estava fora do ar passa a valer agora.
update privado.conteudo_escondido set original = original where conteudo = 'texto_vaga' and devolvido_em is null;
