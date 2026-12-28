-- O conteúdo retirado por denúncia de imagem íntima ou de violência contra a mulher fica guardado por 6 meses depois da
-- decisão, fora do app, e depois é apagado.
--   * Foto: fica presa como a de um caso, mesmo que a pessoa a troque ou exclua a conta. Vencido o prazo, sai, trocada ou não.
--   * Texto: depois do prazo sai o original guardado, da vaga e das cópias. Ficam o registro, a decisão (quem, quando e por
--     quê) e as marcas que seguram a volta do conteúdo.
--   * Endereço da vaga: ao retirar texto de vaga a equipe diz se o problema está nele (na dúvida, sim), e sem resposta a
--     retirada é recusada. Sim: sai com o texto aos 6 meses, mesmo com turno. Não: havendo turno, é a prova de onde ele foi e
--     fica 5 anos depois do fim do turno; sem turno, sai com o texto. Retirada anterior, ou pela marca de menor, vale sim.
--   * O registro diz quando o endereço saiu e o protocolo, junto de quem decidiu, sem copiar o endereço.
--   * Manter e denúncia de outro motivo ficam como são.
--
-- Volta: supabase/operacao/voltar-guarda-de-6-meses.sql. O texto já apagado não volta.

select set_config('lock_timeout', '2s', true);

alter table privado.conteudo_escondido
  add column if not exists endereco_no_problema      boolean,
  add column if not exists endereco_apagado_em       timestamptz,
  add column if not exists endereco_apagado_protocolo uuid;
comment on column privado.conteudo_escondido.endereco_no_problema is
  'Na retirada de texto de vaga: o problema está no endereço. Nulo numa retirada anterior à pergunta, que vale como sim.';

-- A resposta chega na própria transação da decisão, por quem a manda. A retirada que a marca de menor sem indício faz por
-- dentro não tem a quem perguntar: na dúvida, sim.
create function privado.resposta_do_endereco()
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v text := current_setting('frila.problema_no_endereco', true);
begin
  if current_setting('privado.guarda_menor', true) = 'on' then
    return true;
  end if;
  if v is distinct from 'sim' and v is distinct from 'nao' then
    perform public.erro(422, 'campo_obrigatorio', 'problema_no_endereco');
  end if;
  return v = 'sim';
end $$;

-- ── 1. Quais retiradas têm o prazo, e o que ainda as segura ───────────────────

create function privado.retirada_urgente(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.id = p_escondido and e.decisao = 'retirar'
       and (e.regra::text in ('conteudo_intimo', 'violencia_mulher')
            or exists (select 1 from privado.denuncia_detalhe d
                        where d.escondido_id = e.id
                          and privado.motivo_do_caso(d.ocorrencia_id) in ('conteudo_intimo', 'violencia_mulher'))))
$$;

-- As vagas cujo texto ou endereço o registro tirou do ar.
create function privado.vagas_do_registro(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select e.referencia from privado.conteudo_escondido e where e.id = p_escondido and e.conteudo = 'texto_vaga'
  union
  select x::uuid from privado.conteudo_escondido e
   cross join lateral jsonb_array_elements_text(coalesce(e.original -> 'copias', '[]') || coalesce(e.original -> 'locais', '[]')) x
   where e.id = p_escondido and e.conteudo = 'texto_vaga'
$$;

-- Houve turno e ele ainda está no prazo dele: 5 anos depois do fim.
create function privado.turno_no_prazo(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.posicao p join public.turno t on t.posicao_id = p.id
                  where p.vaga_id = p_vaga and p.fim_em > privado.agora() - interval '5 years')
$$;

-- O texto que não se apaga mesmo vencido o prazo: caso separado, denúncia sem decisão ou ordem de autoridade. A contestação
-- de conteúdo é por e-mail e cabe no prazo; quando existir no banco, entra aqui.
create function privado.retirada_ainda_presa(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.conteudo_separado(e.id)
      or exists (select 1 from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                  where d.escondido_id = e.id and o.resolvido_em is null)
      or case e.conteudo
           when 'texto_vaga' then exists (select 1 from privado.vagas_do_registro(e.id) v (id)
                                           where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
           when 'recado_chamada' then cardinality(privado.ordens_que_prendem('chamada', e.referencia)) > 0
           when 'motivo_cancelamento' then cardinality(privado.ordens_que_prendem('ocorrencia', e.referencia)) > 0
           -- O texto do perfil não é uma peça das ordens: qualquer ordem aberta sobre a conta o segura.
           when 'texto_perfil' then exists (
             select 1 from public.profissional p
               join privado.ordem_de_autoridade m on m.alvo = 'conta' and m.alvo_id = p.usuario_id
              where p.id = e.referencia and m.encerrada_em is null
                and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
           else false
         end
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

-- ── 2. A foto presa pela decisão ──────────────────────────────────────────────

-- As denúncias abertas, o caso separado e a ordem de autoridade já prendem a foto por outros caminhos.
create function privado.foto_guardada_por_decisao(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.referencia = p_midia and e.decidido_em > privado.agora() - interval '6 months'
       and privado.retirada_urgente(e.id))
$$;

-- ── 3. O passo da rotina diária ───────────────────────────────────────────────

create function privado.apagar_conteudo_retirado_vencido()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  c_texto constant text := 'Texto não disponível';
  e       privado.conteudo_escondido%rowtype;
  v_novo  jsonb;
  v_chave text;
  v_n     integer := 0;
  v_linhas integer;
  v_fica   boolean;
  v_saiu   integer;
begin
  for e in select * from privado.conteudo_escondido c
            where c.decisao = 'retirar' and c.devolvido_em is null and c.decidido_em <= privado.agora() - interval '6 months'
            order by c.id for no key update skip locked loop
    continue when not privado.retirada_urgente(e.id) or privado.retirada_ainda_presa(e.id);

    if e.conteudo = 'foto_perfil' then
      -- Sem troca, a foto ficou ocultada: sai agora como qualquer outra removida.
      update privado.midia m set estado = 'removida', atualizado_em = privado.agora()
       where m.id = e.referencia and m.estado = 'ocultada';
      if found then
        perform privado.pedir_expurgo_da_foto(e.referencia);
        v_n := v_n + 1;
      end if;
      continue;
    end if;

    -- Só com a resposta "não" o endereço pode ficar, e então pelo prazo do turno.
    v_fica := e.endereco_no_problema is false;
    select count(*) into v_saiu from privado.texto_da_vaga_ocultado t
     where t.vaga_id in (select privado.vagas_do_registro(e.id)) and t.local is not null
       and not (v_fica and privado.turno_no_prazo(t.vaga_id));
    update privado.texto_da_vaga_ocultado t
       set responsavel_local = c_texto, traje = null, observacoes = null,
           local = case when v_fica and privado.turno_no_prazo(t.vaga_id) then t.local end
     where t.vaga_id in (select privado.vagas_do_registro(e.id))
       and (t.responsavel_local <> c_texto or t.traje is not null or t.observacoes is not null
            or t.local is not null and not (v_fica and privado.turno_no_prazo(t.vaga_id)));
    get diagnostics v_linhas = row_count;

    v_novo := e.original - array['apresentacao', 'onde_trabalhei', 'cursos', 'servicos', 'recado', 'motivo', 'evento_nome'];
    -- Do evento sai o nome; o endereço dele segue a mesma regra do endereço da vaga.
    foreach v_chave in array array['eventos', 'eventos_retidos'] loop
      if v_novo ? v_chave then
        v_saiu := v_saiu + (select count(*) from jsonb_array_elements(v_novo -> v_chave) x
          where x ? 'local' and not (v_fica and exists (
                  select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))));
        v_novo := jsonb_set(v_novo, array[v_chave], (
          select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x -> 'id', 'local',
                   case when v_fica and exists (select 1 from public.vaga v where v.evento_id = (x ->> 'id')::uuid and privado.turno_no_prazo(v.id))
                        then x -> 'local' end))), '[]')
            from jsonb_array_elements(v_novo -> v_chave) x));
      end if;
    end loop;
    update privado.conteudo_escondido c set original = v_novo where c.id = e.id and c.original <> v_novo;
    if found or v_linhas > 0 then
      v_n := v_n + 1;
    end if;
    if v_saiu > 0 then
      update privado.conteudo_escondido c
         set endereco_apagado_em = privado.agora(),
             endereco_apagado_protocolo = (select d.ocorrencia_id from privado.denuncia_detalhe d
                                             join public.ocorrencia o on o.id = d.ocorrencia_id
                                            where d.escondido_id = c.id order by o.criada_em, o.id limit 1)
       where c.id = e.id;
    end if;
  end loop;
  return v_n;
end $$;

revoke execute on function privado.resposta_do_endereco(), privado.retirada_urgente(uuid), privado.vagas_do_registro(uuid), privado.turno_no_prazo(uuid),
  privado.retirada_ainda_presa(uuid), privado.foto_guardada_por_decisao(uuid), privado.apagar_conteudo_retirado_vencido()
  from public, anon, authenticated;

-- ── 4. Os pontos que já existem ──────────────────────────────────────────

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     'decidido_em = privado.agora(), decidido_por = v_op,',
     E'decidido_em = privado.agora(), decidido_por = v_op,\n           endereco_no_problema = case when v_decisao = ''retirar'' and e.conteudo = ''texto_vaga'' then privado.resposta_do_endereco() end,'),
    ('privado.foto_presa_a_caso(uuid)',
     'or privado.copia_de_caso_separado(p_midia)',
     E'or privado.copia_de_caso_separado(p_midia)\n      or privado.foto_guardada_por_decisao(p_midia)'),
    ('privado.executar_retencao_diaria()',
     $a$'privado.expurgar_midias_recusadas()'],$a$,
     $b$'privado.expurgar_midias_recusadas()'],
    ['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
