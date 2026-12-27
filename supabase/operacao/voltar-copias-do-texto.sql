-- Volta de 20261225374000_copias_do_motivo_e_manter_confere_tudo.sql e de 20261225373000_copias_do_texto_somem_junto.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-copias-do-texto.sql
-- Recusa enquanto houver cópia, endereço ou nome de evento fora do ar: sem as funções novas ninguém os devolveria. Decida
-- essas denúncias antes.

begin;
set local lock_timeout = '2s';

do $trava$
begin
  if exists (select 1 from privado.texto_da_vaga_ocultado t where t.local is not null)
     or exists (select 1 from privado.conteudo_escondido e
                 where (e.devolvido_em is null and e.original ?| array['copias', 'locais', 'eventos']) or e.original ? 'eventos_retidos') then
    raise exception 'ha_copia_fora_do_ar';
  end if;
end $trava$;

-- ── A 374000 ─────────────────────────────────────────────────────────────────
-- Cada bloco desfaz na ordem inversa da ida: um trecho reposto pode usar a declaração que outro tirou.
do $volta374$
declare
  r     record;
  v_def text;
begin
  for r in select x.funcao, x.antes, x.depois from (values
    ('privado.devolver_conteudo(uuid)',
$a$  if v_e.conteudo = 'texto_vaga' and privado.vaga_com_caso_separado(v_e.referencia) then$a$,
$b$  if privado.conteudo_com_caso_separado(v_e.conteudo, v_e.referencia) then$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
$a$  if v_decisao = 'manter' and v_e.conteudo = 'texto_vaga' and privado.vaga_com_caso_separado(v_e.referencia) then$a$,
$b$  if v_decisao = 'manter' and privado.conteudo_com_caso_separado(v_e.conteudo, v_e.referencia) then$b$),
    ('privado.equipe_conteudo(uuid)',
$a$(4, 'Nome do evento', coalesce(v_orig ->> 'evento_nome', ev.nome))) t (n, rotulo, texto)$a$,
$b$(4, 'Nome do evento', coalesce(v_orig ->> 'evento_nome', ev.nome)),
        (5, 'Endereço escrito', g.local)) t (n, rotulo, texto)$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
$a$'emails', privado.emails_da_decisao(v_e.id, v_todas));$a$,
$b$'emails', privado.emails_da_decisao(v_e.id, v_todas))
    || case when v_decisao = 'retirar' and v_e.conteudo = 'texto_vaga' then privado.outras_vagas_com_o_texto(v_e.referencia) else '{}'::jsonb end;$b$),
    ('privado.devolver_conteudo(uuid)',
$a$      update public.ocorrencia o set motivo = v_e.original ->> 'motivo' where o.id = v_e.referencia and o.motivo = 'Texto não disponível';
$a$,
$b$      update public.ocorrencia o set motivo = v_e.original ->> 'motivo'
       where (o.id = v_e.referencia or coalesce(v_e.original -> 'copias', '[]') ? o.id::text) and o.motivo = 'Texto não disponível';
$b$),
    ('privado.esconder_conteudo(uuid)',
$a$      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
$a$,
$b$      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
      v_original := v_original || privado.esconder_copias_do_motivo(v_ref, v_original ->> 'motivo');
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho a tirar não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta374$;

create or replace function privado.vaga_com_caso_separado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.denuncia_detalhe d
     where (d.separada_em is not null or d.escondido_id is not null)
       and privado.denuncia_separada(d.ocorrencia_id)
       and p_vaga in (select privado.vagas_da_denuncia(d.ocorrencia_id)))
$$;

drop function privado.conteudo_com_caso_separado(text, uuid);
drop function privado.esconder_copias_do_motivo(uuid, text);
drop function privado.outras_vagas_com_o_texto(uuid);
update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = 'copias';

-- ── A 373000 ─────────────────────────────────────────────────────────────────
do $volta373$
declare
  r     record;
  v_def text;
begin
  for r in select x.funcao, x.antes, x.depois from (values
    ('privado.peca_agora(text,uuid,uuid,uuid,uuid)',
$a$                    where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.devolvido_em is null and e.identidade is not null
$a$,
$b$                    where e.conteudo = 'texto_vaga' and (e.referencia = p_vaga or coalesce(e.original -> 'copias', '[]') ? p_vaga::text)
                      and e.devolvido_em is null and e.identidade is not null
$b$),
    -- A cópia que o automático escondeu também não volta pelo comando enquanto a denúncia não se resolve.
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
$a$where e.conteudo = 'texto_vaga' and e.referencia = v_vaga_id and e.devolvido_em is null and e.original ? 'texto') then$a$,
$b$where e.conteudo = 'texto_vaga' and e.devolvido_em is null
                  and (e.referencia = v_vaga_id and e.original ? 'texto' or coalesce(e.original -> 'copias', '[]') ? v_vaga_id::text)) then$b$),
    -- A marca do conteúdo é o texto: as cópias que existirem não a mudam.
    ('privado.impressao_do_escondido(uuid)',
$a$e.original - 'ja_oculta',$a$,
$b$e.original - array['ja_oculta', 'copias', 'locais', 'eventos'],$b$),
    ('privado.devolver_conteudo(uuid)',
$a$set devolvido_em = privado.agora(), original = '{}' where e.id = v_e.id;$a$,
$b$set devolvido_em = privado.agora(),
    original = case when e.original ? 'eventos_retidos' then jsonb_build_object('eventos_retidos', e.original -> 'eventos_retidos') else '{}' end
  where e.id = v_e.id;$b$),
    ('privado.devolver_conteudo(uuid)',
$a$      if v_e.original ? 'texto' then
        with guardado as (delete from privado.texto_da_vaga_ocultado t where t.vaga_id = v_e.referencia returning t.*)
        update public.vaga v
           set responsavel_local = g.responsavel_local, traje = g.traje, observacoes = g.observacoes
          from guardado g where v.id = g.vaga_id and v.responsavel_local = 'Texto não disponível';
      end if;
      update public.evento e set nome = v_e.original ->> 'evento_nome'
       where e.id = (v_e.original ->> 'evento_id')::uuid and e.nome = 'Nome do evento não disponível';
$a$,
$b$      perform privado.devolver_texto_das_vagas(v_e.id, v_e.referencia, v_e.original);
$b$),
    -- Reexibir à mão repõe também o endereço que a denúncia tirou.
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
$a$           observacoes       = v_guardado.observacoes
     where g.id = v_vaga_id;$a$,
$b$           observacoes       = v_guardado.observacoes,
           local             = case when g.local = 'Texto não disponível' and v_guardado.local is not null then v_guardado.local else g.local end
     where g.id = v_vaga_id;$b$),
    ('privado.textos_do_arquivo(uuid,jsonb)',
$a$  return v_arquivo || jsonb_build_object('ocorrencias', ($a$,
$b$  v_arquivo := privado.enderecos_do_arquivo(v_arquivo);
  return v_arquivo || jsonb_build_object('ocorrencias', ($b$),
    ('privado.esconder_conteudo(uuid)',
$a$  v_evento   jsonb;
  v_id       uuid;
  v_identidade text;
  v_vaga     public.vaga%rowtype;
$a$,
$b$  v_id       uuid;
  v_identidade text;
$b$),
    ('privado.esconder_conteudo(uuid)',
$a$  c_vaga     constant text := 'Texto não disponível';
  c_evento   constant text := 'Nome do evento não disponível';
  c_motivo   constant$a$,
$b$  c_motivo   constant$b$),
    -- A denúncia de uma cópia entra no registro que já guarda o mesmo conteúdo.
    ('privado.esconder_conteudo(uuid)',
$a$     where e.conteudo = v_d.conteudo and e.referencia = v_ref and e.devolvido_em is null
$a$,
$b$     where e.conteudo = v_d.conteudo and e.devolvido_em is null
       and (e.referencia = v_ref or coalesce(e.original -> 'copias', '[]') ? v_ref::text)
$b$),
    ('privado.esconder_conteudo(uuid)',
$a$    select * into v_vaga from public.vaga v where v.id = v_ref for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
    values (v_ref, p_ocorrencia, privado.agora(), v_vaga.responsavel_local, v_vaga.traje, v_vaga.observacoes)
    on conflict (vaga_id) do nothing;
    if found then
      update public.vaga v set responsavel_local = c_vaga, traje = null, observacoes = null where v.id = v_ref;
      v_original := jsonb_build_object('texto', true);
    end if;
    if v_vaga.evento_id is not null then
      select jsonb_build_object('evento_id', e.id, 'evento_nome', e.nome) into v_evento
        from public.evento e where e.id = v_vaga.evento_id and e.nome <> c_evento for no key update;
      if found then
        update public.evento e set nome = c_evento where e.id = v_vaga.evento_id;
        v_original := coalesce(v_original, '{}') || v_evento;
      end if;
    end if;
$a$,
$b$    -- Todas as cópias presas em ordem de id, e só então a identidade do que vai sair.
    perform 1 from public.vaga v where v.id in (select privado.vagas_do_mesmo_texto(v_ref)) order by v.id for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    v_original := privado.esconder_texto_das_vagas(p_ocorrencia, v_ref);
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception '%: o trecho a tirar não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta373$;

create or replace function privado.vagas_da_denuncia(p_oc uuid)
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

drop function privado.enderecos_do_arquivo(jsonb);
drop function privado.devolver_texto_das_vagas(uuid, uuid, jsonb);
drop function privado.esconder_texto_das_vagas(uuid, uuid);
drop function privado.vagas_do_mesmo_texto(uuid);
drop function privado.texto_escrito_na_vaga(uuid);
drop function privado.vagas_da_mesma_origem(uuid);
alter table privado.texto_da_vaga_ocultado drop column local;

commit;
