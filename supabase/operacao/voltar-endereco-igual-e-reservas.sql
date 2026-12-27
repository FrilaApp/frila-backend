-- Volta de 20261225385000_endereco_igual_e_reservas_da_guarda.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-endereco-igual-e-reservas.sql
-- Recusa enquanto houver endereço ou ponto guardado sozinho: sem as funções novas ninguém os devolveria nem apagaria.

begin;
select set_config('lock_timeout', '2s', true);

do $recusa$
begin
  if exists (select 1 from privado.endereco_da_vaga_ocultado) then
    raise exception 'ha_endereco_fora_do_ar';
  end if;
end $recusa$;

drop trigger vaga_ponto_segue_a_origem on public.vaga;

create or replace function privado.enderecos_do_arquivo(p_arquivo jsonb)
returns jsonb language sql stable security definer set search_path to '' as $$
  with guardado as (
    select g.vaga_id, g.local from privado.texto_da_vaga_ocultado g
     where g.local is not null
       and exists (select 1 from privado.conteudo_escondido e
                    where e.conteudo = 'texto_vaga' and e.devolvido_em is null and e.decisao is null
                      and (e.referencia = g.vaga_id or coalesce(e.original -> 'copias', '[]') ? g.vaga_id::text))
  )
  select p_arquivo || jsonb_object_agg(k.chave, (
           select coalesce(jsonb_agg(case when (x.o #>> '{vaga,local}' = 'Texto não disponível'
                                                or x.o #>> '{vaga,local}' = 'Endereço após a confirmação' and exists (select 1 from public.vaga w
                                                     where w.id = g.vaga_id and privado.casa_mostra_endereco(w.estabelecimento_id)))
                                               and g.local is not null
                                          then jsonb_set(x.o, '{vaga,local}', to_jsonb(g.local)) else x.o end order by x.n), '[]')
             from jsonb_array_elements(p_arquivo -> k.chave) with ordinality x (o, n)
             left join guardado g on g.vaga_id = (x.o #>> '{vaga,id}')::uuid))
    from (values ('turnos'), ('candidaturas')) k (chave)
$$;
revoke execute on function privado.enderecos_do_arquivo(jsonb) from public, anon, authenticated, service_role;

-- Os trechos, na ordem inversa da ida.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select y.funcao, y.antes, y.depois from (select row_number() over () as n, x.* from (values
    -- As vagas só com o endereço igual entram nas travas e no registro.
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     'where v.id = any (v_vagas) order by v.id for no key update;',
     'where v.id = any (v_vagas || array(select privado.vagas_so_do_mesmo_endereco(p_vaga))) order by v.id for no key update;'),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$  v_locais  jsonb := '[]'::jsonb;$a$,
     $b$  v_locais  jsonb := '[]'::jsonb;
  v_enderecos jsonb := '[]'::jsonb;$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$  for v_ev in select e.id, e.nome, e.local from public.evento e$a$,
     $b$  perform privado.juntar_endereco_ao_texto(v_vagas);
  v_enderecos := privado.esconder_enderecos(p_vaga);

  for v_ev in select e.id, e.nome, e.local from public.evento e$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$'locais', nullif(v_locais, '[]'),$a$,
     $b$'locais', nullif(v_locais, '[]'),
           'enderecos', nullif(v_enderecos, '[]'),$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$if v_novo ? 'locais' and not v_novo$a$,
     $b$if v_novo ?| array['locais', 'enderecos'] and not v_novo$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$v_novo - array['copias', 'locais', 'eventos', 'ja_escondido'])$a$,
     $b$v_novo - array['copias', 'locais', 'enderecos', 'eventos', 'ja_escondido'])$b$),
    ('privado.esconder_texto_das_vagas(uuid,uuid)',
     $a$'locais', nullif(coalesce(e.original -> 'locais', '[]') || v_locais, '[]'),$a$,
     $b$'locais', nullif(coalesce(e.original -> 'locais', '[]') || v_locais, '[]'),
                'enderecos', nullif(coalesce(e.original -> 'enderecos', '[]') || v_enderecos, '[]'),$b$),
    -- A primeira trava de quem esconde, decide ou devolve texto de vaga pega as do mesmo evento ou origem, em ordem de id.
    ('privado.esconder_conteudo(uuid)',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_do_mesmo_texto(v_ref)) order by v.id for no key update;',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_da_mesma_origem(v_ref)) order by v.id for no key update;'),
    ('privado.travar_conteudo(text,uuid)',
     'perform 1 from public.vaga v where v.id = p_referencia for no key update;',
     'perform 1 from public.vaga v where v.id in (select privado.vagas_da_mesma_origem(p_referencia)) order by v.id for no key update;'),
    ('privado.travar_vagas_da_denuncia(uuid)',
     'cross join lateral privado.vagas_da_denuncia(x.oc) g (vaga))',
     'cross join lateral privado.vagas_da_denuncia(x.oc) d (vaga) cross join lateral privado.vagas_da_mesma_origem(d.vaga) g (vaga))'),
    -- Devolver: o apagado recusa; o endereço sozinho volta se ninguém mais o segura.
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     $a$  v_vagas := array(select p_vaga where p_original ? 'texto'$a$,
     $b$  if exists (select 1 from jsonb_array_elements(coalesce(p_original -> 'eventos', '[]')) x where not x ? 'nome')
     or not p_original ? 'eventos' and p_original ? 'evento_id' and not p_original ? 'evento_nome' then
    perform public.erro(409, 'conteudo_apagado');
  end if;
  v_vagas := array(select p_vaga where p_original ? 'texto'$b$),
    ('privado.devolver_texto_das_vagas(uuid,uuid,jsonb)',
     'for v_ev in',
     E'perform privado.devolver_enderecos(p_id, p_original, v_vagas);\n\n  for v_ev in'),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     $a$or coalesce(e.original -> 'copias', '[]') ? v_vaga_id::text)) then$a$,
     $b$or v_vaga_id = any (privado.vagas_listadas(e.original)))) then$b$),
    ('privado.textos_do_arquivo(uuid,jsonb)',
     'privado.enderecos_do_arquivo(v_arquivo)',
     'privado.enderecos_do_arquivo(p_usuario, v_arquivo)'),
    ('privado.impressao_do_escondido(uuid)',
     $a$array['ja_oculta', 'copias', 'locais', 'eventos']$a$,
     $b$array['ja_oculta', 'copias', 'locais', 'enderecos', 'eventos']$b$),
    -- O que segura é o fim de cada caso, e não ele estar separado. A foto segue pela regra dela.
    ('privado.retirada_ainda_presa(uuid)',
     'select privado.conteudo_segurado(e.id)',
     E'select privado.pendencia_no_registro(e.id)\n      or e.conteudo = ''foto_perfil'' and privado.foto_presa_a_caso(e.referencia)'),
    ('privado.conteudo_validado(uuid)',
     'where d.escondido_id = p_escondido and o.resolvido_em is null)',
     E'where d.escondido_id = p_escondido and o.resolvido_em is null)\n     and not privado.pendencia_no_registro(p_escondido)'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'where t.vaga_id in (select privado.vagas_do_registro(e.id)) and t.local is not null',
     'where t.vaga_id in (select privado.vagas_do_registro(e.id)) and t.local is not null and not privado.dado_segurado_por_outro(t.vaga_id, e.id, false)'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) then t.local end',
     'local = case when v_fica and privado.turno_no_prazo(t.vaga_id) or privado.dado_segurado_por_outro(t.vaga_id, e.id, false) then t.local end'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'ponto = case when v_fica then t.ponto end',
     'ponto = case when v_fica or privado.dado_segurado_por_outro(t.vaga_id, e.id, false) then t.ponto end'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'set responsavel_local = c_texto, traje = null, observacoes = null,',
     E'set responsavel_local = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.responsavel_local else c_texto end,\n           traje = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.traje end,\n           observacoes = case when privado.dado_segurado_por_outro(t.vaga_id, e.id, true) then t.observacoes end,'),
    ('privado.apagar_conteudo_retirado_vencido()',
     E'where t.vaga_id in (select privado.vagas_do_registro(e.id))\n       and (t.responsavel_local',
     E'where t.vaga_id in (select privado.vagas_do_texto(e.id))\n       and not (privado.dado_segurado_por_outro(t.vaga_id, e.id, true) and privado.dado_segurado_por_outro(t.vaga_id, e.id, false))\n       and (t.responsavel_local'),
    ('privado.apagar_conteudo_retirado_vencido()',
     'get diagnostics v_linhas = row_count;',
     E'get diagnostics v_linhas = row_count;\n    v_saiu := v_saiu + privado.apagar_enderecos(e.id, v_fica);'),
    -- Do evento que outro registro ainda guarda não saem o nome nem o local.
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$'motivo', 'evento_nome'];$a$,
     $b$'motivo']
      - case when privado.evento_segurado_por_outro((e.original ->> 'evento_id')::uuid, e.id) then '{}'::text[] else array['evento_nome'] end;$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$where x ? 'local' and not (v_fica$a$,
     $b$where x ? 'local' and not privado.evento_segurado_por_outro((x ->> 'id')::uuid, e.id) and not (v_fica$b$),
    -- A abertura e o fecho do case vão juntos: cada troca tem de deixar a função válida.
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x -> 'id', 'local',
                   case when v_fica and exists (select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))
                        then x -> 'local' end))), '[]')$a$,
     $b$select coalesce(jsonb_agg(case when privado.evento_segurado_por_outro((x ->> 'id')::uuid, e.id) then x else jsonb_strip_nulls(jsonb_build_object('id', x -> 'id', 'local',
                   case when v_fica and exists (select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))
                        then x -> 'local' end)) end), '[]')$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])',
     $a$delete from privado.texto_da_vaga_ocultado
   where vaga_id = any(v_vagas);$a$,
     $b$delete from privado.texto_da_vaga_ocultado
   where vaga_id = any(v_vagas);

  delete from privado.endereco_da_vaga_ocultado
   where vaga_id = any(v_vagas);$b$)
  ) x (funcao, antes, depois)) y order by y.n desc loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho da ida não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

-- Os corpos de antes.
create or replace function privado.texto_escrito_na_vaga(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_array(
           case when g.vaga_id is null then v.responsavel_local else g.responsavel_local end,
           case when g.vaga_id is null then v.traje else g.traje end,
           case when g.vaga_id is null then v.observacoes else g.observacoes end,
           coalesce(g.local, v.local))
    from public.vaga v
    left join privado.texto_da_vaga_ocultado g on g.vaga_id = v.id
   where v.id = p_vaga
$$;

create or replace function privado.outras_vagas_com_o_texto(p_vaga uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with sobrou as (
    select v.id
      from public.vaga alvo
      join public.vaga v on v.estabelecimento_id = alvo.estabelecimento_id and v.id <> alvo.id
     where alvo.id = p_vaga
       and not exists (select 1 from privado.texto_da_vaga_ocultado g where g.vaga_id = v.id)
       and privado.texto_escrito_na_vaga(v.id) = privado.texto_escrito_na_vaga(alvo.id)
  )
  select case when count(*) = 0 then '{}'::jsonb else jsonb_build_object('outras_vagas_com_o_mesmo_texto', jsonb_build_object(
           'quantas', count(*), 'vagas', (select jsonb_agg(left(s.id::text, 8)) from (select id from sobrou order by id limit 20) s),
           'o_que_fazer', 'Estas não foram escondidas: confira e aja à mão com ocultar-texto.')) end
    from sobrou
$$;

create or replace function privado.vagas_do_registro(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select e.referencia from privado.conteudo_escondido e where e.id = p_escondido and e.conteudo = 'texto_vaga'
  union
  select x::uuid from privado.conteudo_escondido e
   cross join lateral jsonb_array_elements_text(coalesce(e.original -> 'copias', '[]') || coalesce(e.original -> 'locais', '[]')) x
   where e.id = p_escondido and e.conteudo = 'texto_vaga'
$$;

create or replace function privado.ponto_reservado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.conteudo = 'texto_vaga' and e.devolvido_em is null and e.decisao is null
       and e.regra::text in ('conteudo_intimo', 'violencia_mulher')
       and (e.referencia = p_vaga or coalesce(e.original -> 'copias', '[]') ? p_vaga::text
            or coalesce(e.original -> 'locais', '[]') ? p_vaga::text))
$$;

create or replace function privado.acompanhar_ponto_da_vaga()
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

drop function privado.enderecos_do_arquivo(uuid, jsonb), privado.ponto_segue_a_origem(), privado.pendencia_no_registro(uuid),
  privado.apagar_enderecos(uuid, boolean), privado.evento_segurado_por_outro(uuid, uuid), privado.devolver_enderecos(uuid, jsonb, uuid[]),
  privado.juntar_endereco_ao_texto(uuid[]), privado.esconder_enderecos(uuid), privado.vagas_so_do_mesmo_endereco(uuid),
  privado.registros_que_alcancam(uuid[]), privado.endereco_comparavel(text), privado.vagas_derivadas(uuid[]),
  privado.vagas_de_origem(uuid), privado.vagas_listadas(jsonb), privado.vagas_do_texto(uuid), privado.retirada_vencida(uuid),
  privado.dado_segurado_por_outro(uuid, uuid, boolean);
drop table privado.endereco_da_vaga_ocultado;

-- O ponto volta a seguir a regra de antes.
update privado.conteudo_escondido set original = original where conteudo = 'texto_vaga' and devolvido_em is null;
commit;
