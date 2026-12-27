-- Fecha as cópias (20261225373000): o motivo de cancelamento repetido nos turnos, o aviso do que sobrou na casa e, no
-- `manter`, a conferência dos casos separados em qualquer conteúdo.
--
-- `manter` e desfazer separação não devolvem o conteúdo havendo caso separado sobre o mesmo conteúdo ou a mesma peça do
-- perfil: o texto da vaga (com as ligações de sempre), o recado da chamada, o motivo do cancelamento, o texto do perfil e a
-- foto. A recusa é a mesma, `409 conteudo_em_denuncia`.
--
-- Volta: supabase/operacao/voltar-copias-do-texto.sql (desfaz as duas).

-- ── 1. Há caso separado sobre este conteúdo? ──────────────────────────────────
create function privado.conteudo_com_caso_separado(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  -- Foto: havendo outra no ar, nada volta, e a antiga só é guardada.
  select not (p_conteudo = 'foto_perfil' and exists (
           select 1 from privado.midia m
             join privado.midia n on n.id <> m.id and n.tipo = 'foto_perfil' and n.estado = 'aprovada' and n.dono_tipo = m.dono_tipo
              and coalesce(n.estabelecimento_id, n.dono_usuario_id) = coalesce(m.estabelecimento_id, m.dono_usuario_id)
            where m.id = p_referencia))
     and exists (
    select 1
      from privado.denuncia_detalhe d
      join public.ocorrencia o on o.id = d.ocorrencia_id
      left join privado.conteudo_escondido e on e.id = d.escondido_id
     where (d.separada_em is not null or d.escondido_id is not null)
       and privado.denuncia_separada(d.ocorrencia_id)
       and case when p_conteudo = 'texto_vaga' then p_referencia in (select privado.vagas_da_denuncia(d.ocorrencia_id))
           else e.conteudo = p_conteudo and (e.referencia = p_referencia or coalesce(e.original -> 'copias', '[]') ? p_referencia::text)
             or case p_conteudo
                  when 'recado_chamada' then o.chamada_id = p_referencia and coalesce(d.conteudo, 'nenhum') in ('nenhum', 'recado_chamada')
                  when 'motivo_cancelamento' then d.conteudo = 'motivo_cancelamento' and exists (
                    select 1 from public.turno t join public.ocorrencia c on c.posicao_id = t.posicao_id
                     where t.id = o.turno_id and c.id = p_referencia)
                  when 'texto_perfil' then d.conteudo = 'texto_perfil'
                    and o.usuario_id = (select p.usuario_id from public.profissional p where p.id = p_referencia)
                  when 'foto_perfil' then o.midia_id = p_referencia or d.conteudo = 'foto_perfil' and exists (
                    select 1 from privado.midia m where m.id = p_referencia
                       and (m.estabelecimento_id = o.estabelecimento_id or m.estabelecimento_id is null and m.dono_usuario_id = o.usuario_id))
                end
           end)
$$;

-- A das vagas passa a ser a mesma conferência.
create or replace function privado.vaga_com_caso_separado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.conteudo_com_caso_separado('texto_vaga', p_vaga)
$$;

-- ── 2. As cópias do motivo ────────────────────────────────────────────────────
-- As cópias do motivo de um cancelamento: mesmo autor e mesmo texto, nos turnos das vagas da mesma origem. A chamada já vem
-- com a passagem da retenção aberta, porque a ocorrência é imutável.
create function privado.esconder_copias_do_motivo(p_ocorrencia uuid, p_motivo text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_copias uuid[];
begin
  v_copias := array(
    select c.id
      from public.ocorrencia o
      join public.posicao po on po.id = o.posicao_id
     cross join lateral privado.vagas_da_mesma_origem(po.vaga_id) m (id)
      join public.posicao pc on pc.vaga_id = m.id
      join public.ocorrencia c on c.posicao_id = pc.id
     where o.id = p_ocorrencia and c.id <> o.id and c.tipo = 'cancelamento' and c.autor_id = o.autor_id and c.motivo = p_motivo);
  perform 1 from public.ocorrencia c where c.id = any (v_copias) order by c.id for no key update;
  update public.ocorrencia c set motivo = 'Texto não disponível' where c.id = any (v_copias);
  return jsonb_strip_nulls(jsonb_build_object('copias', nullif(to_jsonb(v_copias), '[]')));
end $$;

-- ── 3. O que sobrou, para quem decide ─────────────────────────────────────────

-- Outras vagas da casa com o mesmo texto, fora das ligadas: só quantas e o começo do id, para a equipe conferir.
create function privado.outras_vagas_com_o_texto(p_vaga uuid)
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

revoke execute on function privado.conteudo_com_caso_separado(text, uuid), privado.esconder_copias_do_motivo(uuid, text),
  privado.outras_vagas_com_o_texto(uuid) from public, anon, authenticated, service_role;

-- ── 4. Os pontos das funções em vigor. Cada um tem de estar uma vez só. ──────
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.esconder_conteudo(uuid)',
$a$      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
$a$,
$b$      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
      v_original := v_original || privado.esconder_copias_do_motivo(v_ref, v_original ->> 'motivo');
$b$),
    ('privado.devolver_conteudo(uuid)',
$a$      update public.ocorrencia o set motivo = v_e.original ->> 'motivo' where o.id = v_e.referencia and o.motivo = 'Texto não disponível';
$a$,
$b$      update public.ocorrencia o set motivo = v_e.original ->> 'motivo'
       where (o.id = v_e.referencia or coalesce(v_e.original -> 'copias', '[]') ? o.id::text) and o.motivo = 'Texto não disponível';
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
$a$'emails', privado.emails_da_decisao(v_e.id, v_todas));$a$,
$b$'emails', privado.emails_da_decisao(v_e.id, v_todas))
    || case when v_decisao = 'retirar' and v_e.conteudo = 'texto_vaga' then privado.outras_vagas_com_o_texto(v_e.referencia) else '{}'::jsonb end;$b$),
    ('privado.equipe_conteudo(uuid)',
$a$(4, 'Nome do evento', coalesce(v_orig ->> 'evento_nome', ev.nome))) t (n, rotulo, texto)$a$,
$b$(4, 'Nome do evento', coalesce(v_orig ->> 'evento_nome', ev.nome)),
        (5, 'Endereço escrito', g.local)) t (n, rotulo, texto)$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
$a$  if v_decisao = 'manter' and v_e.conteudo = 'texto_vaga' and privado.vaga_com_caso_separado(v_e.referencia) then$a$,
$b$  if v_decisao = 'manter' and privado.conteudo_com_caso_separado(v_e.conteudo, v_e.referencia) then$b$),
    ('privado.devolver_conteudo(uuid)',
$a$  if v_e.conteudo = 'texto_vaga' and privado.vaga_com_caso_separado(v_e.referencia) then$a$,
$b$  if privado.conteudo_com_caso_separado(v_e.conteudo, v_e.referencia) then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- ── 5. A condição para ligar ──────────────────────────────────────────────────
update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() where codigo = 'copias';
