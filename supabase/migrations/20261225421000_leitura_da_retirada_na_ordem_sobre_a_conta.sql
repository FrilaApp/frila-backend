-- Na ordem sobre a conta, a equipe lê o texto de uma retirada confirmada que a ordem pede, para responder à autoridade.
--
-- 1. Só leitura: o texto vai para a tela. A leitura fica anotada antes de o texto sair, com o nome de quem leu e o motivo, nos
--    prazos dos registros de leitura (20261225419000).
-- 2. Só com ordem sobre a conta em vigor, só o que as peças dela pedem, e só o que a própria pessoa publicou ou escreveu:
--    texto do perfil (peça perfil), nome (nome), traje e observações da vaga (vaga), recado (chamada) e motivo de cancelamento
--    (ocorrencia). Recado e motivo, só na ordem judicial.
-- 3. Quem tem relação com a conta não lê. A retirada ligada a uma denúncia com que a pessoa tem
--    relação, e a de caso separado, não entram na lista, que sempre pede a leitura de outra pessoa. Na vaga, a conferência é vaga
--    por vaga, também nas cópias.
-- 4. A peça perfil vale só na ordem sobre a conta e não muda o que a ordem guarda. A ordem sobre a conta exige as peças.
-- 5. Cada leitura anota o resumo criptográfico do que foi mostrado. A rodada sem nada a mostrar também é anotada, sem protocolo.
--
-- Volta: supabase/operacao/voltar-leitura-da-retirada-na-ordem.sql.

select set_config('lock_timeout', '2s', true);

comment on table privado.leitura_do_escondido is
  'Quem da Equipe Frila leu um texto que saiu do ar, por qual ordem, quando e por quê. Sem o conteúdo.';

-- ── A peça do perfil ─────────────────────────────────────────────────────────

alter table privado.ordem_de_autoridade drop constraint ordem_de_autoridade_pecas_check;
alter table privado.ordem_de_autoridade add constraint ordem_de_autoridade_pecas_check
  check (cardinality(pecas) > 0 and pecas <@ array['vaga', 'chamada', 'ocorrencia', 'estabelecimento', 'nome', 'email', 'foto', 'perfil']);

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$'nome', 'email', 'foto']$a$,
     $b$'nome', 'email', 'foto', 'perfil']$b$),
    ('privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])',
     $a$(p_alvo <> 'conta' and p_pecas && array['nome', 'email'])$a$,
     $b$(p_alvo <> 'conta' and p_pecas && array['nome', 'email', 'perfil'])$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- A função de seis argumentos passa a exigir as peças ditas, em qualquer alvo. Tirar o valor de fábrica pede criar de novo.
do $sem_fabrica$
declare
  v_funcao constant text := 'privado.operacao_marcar_ordem(text,uuid,text,date,uuid,text[])';
  v_antes  constant text := $a$ DEFAULT ARRAY['vaga'::text, 'chamada'::text, 'ocorrencia'::text, 'estabelecimento'::text]$a$;
  v_def    text := pg_get_functiondef(v_funcao::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, v_antes, ''))) <> length(v_antes) then
    raise exception '%: o trecho esperado não está uma vez só', v_funcao;
  end if;
  execute 'drop function ' || v_funcao;
  execute replace(v_def, v_antes, '');
end $sem_fabrica$;

-- Sem peças ditas: nos outros alvos valem as quatro de sempre; na conta, a de seis argumentos recusa.
create function privado.operacao_marcar_ordem(p_alvo text, p_alvo_id uuid, p_referencia text, p_vale_ate date, p_operador uuid)
returns uuid language sql security definer set search_path to '' as $$
  select privado.operacao_marcar_ordem(p_alvo, p_alvo_id, p_referencia, p_vale_ate, p_operador,
    case when p_alvo <> 'conta' then array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'] end)
$$;

revoke all on function privado.operacao_marcar_ordem(text, uuid, text, date, uuid, text[]),
  privado.operacao_marcar_ordem(text, uuid, text, date, uuid) from public, anon, authenticated, service_role;

-- A tentativa sem nada a mostrar não tem protocolo, e esta leitura não tem chave.
alter table privado.leitura_do_escondido alter column denuncia_id drop not null;
alter table privado.leitura_do_escondido alter column chave_resumo drop not null;

-- Sem protocolo, é o número do registro que diz o que foi lido. Fica depois que o motivo e o resumo saem.
alter table privado.leitura_do_escondido add column if not exists registro uuid;
comment on column privado.leitura_do_escondido.registro is 'O registro lido, quando a leitura não tem protocolo.';

-- ── O que a ordem pede ───────────────────────────────────────────────────────

-- Se a ordem pede o texto deste registro, e ele é da conta dela.
create function privado.ordem_pede_a_retirada(p_ordem uuid, p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case e.conteudo
           when 'texto_perfil' then 'perfil' = any (m.pecas)
                  and exists (select 1 from public.profissional p where p.id = e.referencia and p.usuario_id = m.alvo_id)
           when 'nome' then 'nome' = any (m.pecas) and e.referencia = m.alvo_id
           when 'texto_vaga' then exists (
                  select 1 from unnest(array(select privado.vagas_do_registro(e.id))) x (id)
                    join public.vaga v on v.id = x.id and v.publicado_por = m.alvo_id
                   where p_ordem = any (privado.ordens_que_prendem('vaga', x.id)))
           when 'recado_chamada' then m.judicial and p_ordem = any (privado.ordens_que_prendem('chamada', e.referencia))
                  and exists (select 1 from public.chamada c where c.id = e.referencia and c.criada_por = m.alvo_id)
           when 'motivo_cancelamento' then m.judicial and p_ordem = any (privado.ordens_que_prendem('ocorrencia', e.referencia))
                  and exists (select 1 from public.ocorrencia o where o.id = e.referencia and o.autor_id = m.alvo_id)
           else false
         end
    from privado.ordem_de_autoridade m, privado.conteudo_escondido e
   where m.id = p_ordem and m.alvo = 'conta' and e.id = p_escondido
$$;

-- As vagas do registro que a conta publicou e a ordem pede, uma por uma: a de outra pessoa da casa não entra, nem a de caso
-- separado, nem a que tem relação com quem lê.
create function privado.vagas_pedidas(p_ordem uuid, p_escondido uuid, p_operador uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select v.id
    from privado.ordem_de_autoridade m
    join public.vaga v on v.publicado_por = m.alvo_id and v.id in (select privado.vagas_do_registro(p_escondido))
   where m.id = p_ordem and p_ordem = any (privado.ordens_que_prendem('vaga', v.id))
     and not privado.vaga_com_caso_separado(v.id) and not privado.relacao_com_a_vaga(v.id, p_operador)
$$;

-- As linhas do texto, sem o nome do responsável pelo local, o endereço e o nome do evento.
create function privado.linhas_da_retirada(p_ordem uuid, p_escondido uuid, p_operador uuid)
returns table (n integer, campo text, texto text) language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
  t (ordem, campo, texto) as (
    select 1, case x.caminho[1] when 'apresentacao' then 'Apresentação' when 'onde_trabalhei' then 'Onde trabalhei' when 'cursos' then 'Curso'
                else 'Serviço ' || coalesce((select f.nome from public.funcao f where f.id::text = x.caminho[2]), '')
                     || case x.caminho[3] when 'inclui' then ', o que inclui' else ', descrição' end end, x.texto
      from e cross join lateral privado.trechos_do_texto(e.original) x where e.conteudo = 'texto_perfil'
    union all
    select 2, v.campo, v.texto
      from e join privado.texto_da_vaga_ocultado o on o.vaga_id in (select privado.vagas_pedidas(p_ordem, p_escondido, p_operador))
     cross join lateral (values ('Traje', o.traje), ('Observações', o.observacoes)) v (campo, texto)
     where e.conteudo = 'texto_vaga'
    union all
    select 3, case e.conteudo when 'recado_chamada' then 'Recado da chamada' when 'nome' then 'Nome' else 'Motivo do cancelamento' end,
           e.original ->> case e.conteudo when 'recado_chamada' then 'recado' when 'nome' then 'nome' else 'motivo' end
      from e where e.conteudo in ('recado_chamada', 'motivo_cancelamento', 'nome'))
  select (row_number() over (order by t.ordem, t.campo, t.texto))::integer, t.campo, t.texto
    from (select distinct * from t where t.texto is not null) t
$$;

-- Se o registro da vaga guarda responsável, endereço ou nome de evento, que a lista não mostra.
create function privado.retirada_guarda_outro_dado(p_ordem uuid, p_escondido uuid, p_operador uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select e.conteudo = 'texto_vaga' and (
           exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id in (select privado.vagas_pedidas(p_ordem, p_escondido, p_operador))
                    and (t.local is not null or coalesce(t.responsavel_local, 'Texto não disponível') <> 'Texto não disponível'))
        or exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id in (select privado.vagas_pedidas(p_ordem, p_escondido, p_operador)))
        or e.original ?| array['eventos', 'evento_nome']
             and exists (select 1 from privado.vagas_pedidas(p_ordem, p_escondido, p_operador)))
    from privado.conteudo_escondido e where e.id = p_escondido
$$;

create function privado.operacao_ler_retiradas_da_ordem(p_ordem uuid, p_motivo text, p_operador uuid)
returns setof text language plpgsql security definer set search_path to '' as $$
declare
  v_o     privado.ordem_de_autoridade%rowtype;
  v_nome  text;
  v_lista jsonb;
  v_r     jsonb;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe q where q.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  -- A linha da ordem em vigor fica presa até o fim, antes de qualquer outra conferência.
  select * into v_o from privado.ordem_de_autoridade m
   where m.id = p_ordem and m.alvo = 'conta' and m.encerrada_em is null
     and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)
     for share;
  if not found or v_o.alvo_id = p_operador or privado.relacao_com_a_ordem(p_ordem, p_operador) then
    perform public.erro(404, 'nao_encontrado', 'ordem_id');
  end if;
  if p_motivo is null or length(btrim(p_motivo)) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  select coalesce(u.nome, 'sem nome') into v_nome from public.usuario u where u.id = p_operador;

  -- Os registros ficam presos antes da conferência.
  perform 1 from privado.conteudo_escondido e
    where e.decisao = 'retirar' and e.devolvido_em is null and privado.ordem_pede_a_retirada(p_ordem, e.id)
    order by e.id for share;

  -- O que a pessoa pode ver e o que vai ver, na mesma consulta: o que se anota e se mostra é o que foi conferido. Denúncia com
  -- que ela tem relação e caso separado não entram.
  select coalesce(jsonb_agg(jsonb_build_object(
           -- O protocolo vem da denúncia ligada ao registro, do que o registro guarda no texto (nome), da ligação da retirada ou,
           -- na vaga, da ocorrência que escondeu o texto. Sem nenhum, não há protocolo, e o número do registro não passa por um.
           'protocolo', coalesce((select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                                   where d.escondido_id = e.id order by o.criada_em, o.id limit 1),
                                 (e.original ->> 'ocorrencia_id')::uuid,
                                 (select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = e.id
                                   order by l.ocorrencia_id limit 1),
                                 (select t.ocorrencia_id from privado.texto_da_vaga_ocultado t
                                   where e.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_pedidas(p_ordem, e.id, p_operador))
                                   order by t.oculto_em, t.vaga_id limit 1)),
           'registro', e.id, 'retirado_em', e.decidido_em, 'vence_em', privado.vence_o_original(e.decisao::text, e.decidido_em),
           'linhas', coalesce(x.linhas, '[]'), 'outro_dado', x.outro,
           'contestada', privado.contestacao_pendente(e.id) or privado.retirada_com_vaga_contestada(e.id))
         order by e.decidido_em, e.id), '[]')
    into v_lista
    from privado.conteudo_escondido e
   cross join lateral (
     select (select jsonb_agg(l.campo || ': ' || privado.texto_visivel(l.texto) order by l.n)
               from privado.linhas_da_retirada(p_ordem, e.id, p_operador) l) as linhas,
            privado.retirada_guarda_outro_dado(p_ordem, e.id, p_operador) as outro) x
   where e.decisao = 'retirar' and e.devolvido_em is null and privado.ordem_pede_a_retirada(p_ordem, e.id)
     and (x.linhas is not null or x.outro) and not privado.relacao_com_a_ordem(p_ordem, p_operador) and not privado.conteudo_separado(e.id)
     and not exists (select 1 from (select privado.denuncias_do_mesmo_conteudo(e.id)
                                    union select l.ocorrencia_id from privado.retirada_ligada_a_denuncia l where l.retirada = e.id) d (id)
                      where privado.equipe_impedida(d.id, p_operador) or privado.denuncia_separada(d.id));

  if v_lista = '[]' then
    -- A rodada fica anotada, sem protocolo e sem dizer por quê.
    insert into privado.leitura_do_escondido (ordem_id, operador_id, quem, motivo)
    values (p_ordem, p_operador, v_nome, btrim(p_motivo));
    return next 'Nada a ler.';
  end if;
  for v_r in select value from jsonb_array_elements(v_lista) loop
    -- O resumo é do registro e das linhas mostradas: o texto da vaga vem de outra tabela.
    insert into privado.leitura_do_escondido (ordem_id, denuncia_id, registro, operador_id, quem, motivo, versao)
    values (p_ordem, (v_r ->> 'protocolo')::uuid, case when v_r ->> 'protocolo' is null then (v_r ->> 'registro')::uuid end,
            p_operador, v_nome, btrim(p_motivo), privado.versao_da_lista((v_r ->> 'registro')::uuid, v_r -> 'linhas', null));
    return next '';
    return next coalesce('Protocolo ' || (v_r ->> 'protocolo'), 'Retirada sem protocolo (registro interno ' || (v_r ->> 'registro') || ')') || ', retirado em '
                || to_char((v_r ->> 'retirado_em')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') || '.';
    return next 'Pode ser apagado a partir de ' || to_char((v_r ->> 'vence_em')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY')
                || ', quando nada mais o segurar (ordem de autoridade, contestação ou outro caso em análise).';
    if (v_r ->> 'contestada')::boolean then
      return next 'Há contestação em análise: esta retirada ainda pode ser desfeita. Se o texto for entregue, diga isso na resposta.';
    end if;
    return query select '  ' || l from jsonb_array_elements_text(v_r -> 'linhas') with ordinality t (l, n) order by t.n;
    if (v_r ->> 'outro_dado')::boolean then
      return next 'Esta retirada também guarda dado que não aparece aqui (responsável, endereço ou nome do evento). Se o ofício pedir, chame o Jurídico.';
    end if;
  end loop;
  -- Sempre, com ou sem o que ler: não diz por que algo ficou de fora.
  return next '';
  return next 'Esta lista pode não mostrar tudo. Antes de responder, outra pessoa da equipe, sem relação com o caso, também roda este comando. Se o ofício citar um texto que não apareceu, chame o Jurídico.';
end $$;

revoke all on function privado.ordem_pede_a_retirada(uuid, uuid), privado.vagas_pedidas(uuid, uuid, uuid), privado.linhas_da_retirada(uuid, uuid, uuid),
  privado.retirada_guarda_outro_dado(uuid, uuid, uuid), privado.operacao_ler_retiradas_da_ordem(uuid, text, uuid)
  from public, anon, authenticated;
