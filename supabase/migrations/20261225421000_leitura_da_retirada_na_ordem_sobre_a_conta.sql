-- Na ordem sobre a conta, a equipe lê o texto de uma retirada confirmada que essa ordem segura, para responder à autoridade.
--
-- 1. Só leitura: o texto vai para a tela. A leitura fica anotada antes de o texto sair, com o nome de quem leu e o motivo, nos
--    prazos dos registros de leitura (20261225419000).
-- 2. Só com ordem sobre a conta em vigor, só o que ela segura conforme as peças dela, e só o que é da própria conta.
-- 3. Quem tem relação com a conta recebe a resposta de ordem inexistente. A retirada ligada a uma denúncia com que a pessoa tem
--    relação, e a de caso separado, não aparecem.
--
-- Volta: supabase/operacao/voltar-leitura-da-retirada-na-ordem.sql.

select set_config('lock_timeout', '2s', true);

comment on table privado.leitura_do_escondido is
  'Quem da Equipe Frila leu um texto que saiu do ar, por qual ordem, quando e por quê. Sem o conteúdo.';

-- Se esta ordem segura o registro, e o registro é da conta dela.
create function privado.ordem_segura_a_retirada(p_ordem uuid, p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case e.conteudo
           when 'texto_perfil' then exists (select 1 from public.profissional p where p.id = e.referencia and p.usuario_id = m.alvo_id)
           when 'nome' then e.referencia = m.alvo_id
           when 'texto_vaga' then exists (
                  select 1 from unnest(privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id)))) x (id)
                    join public.vaga v on v.id = x.id and v.publicado_por = m.alvo_id
                   where p_ordem = any (privado.ordens_que_prendem('vaga', x.id)))
           when 'recado_chamada' then p_ordem = any (privado.ordens_que_prendem('chamada', e.referencia))
                  and exists (select 1 from public.chamada c where c.id = e.referencia and c.criada_por = m.alvo_id)
           when 'motivo_cancelamento' then p_ordem = any (privado.ordens_que_prendem('ocorrencia', e.referencia))
                  and exists (select 1 from public.ocorrencia o where o.id = e.referencia and o.autor_id = m.alvo_id)
           else false
         end
    from privado.ordem_de_autoridade m, privado.conteudo_escondido e
   where m.id = p_ordem and m.alvo = 'conta' and e.id = p_escondido
$$;

-- As linhas do texto de uma retirada, sem o nome do responsável pelo local nem o endereço da vaga.
create function privado.linhas_da_retirada(p_escondido uuid)
returns table (n integer, campo text, texto text) language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
  t (ordem, campo, texto) as (
    select 1, case x.caminho[1] when 'apresentacao' then 'Apresentação' when 'onde_trabalhei' then 'Onde trabalhei' when 'cursos' then 'Curso'
                else 'Serviço ' || coalesce((select f.nome from public.funcao f where f.id::text = x.caminho[2]), '')
                     || case x.caminho[3] when 'inclui' then ', o que inclui' else ', descrição' end end, x.texto
      from e cross join lateral privado.trechos_do_texto(e.original) x where e.conteudo = 'texto_perfil'
    union all
    select 2, v.campo, v.texto
      from e join privado.texto_da_vaga_ocultado o on o.vaga_id in (select privado.vagas_do_registro(e.id))
     cross join lateral (values ('Traje', o.traje), ('Observações', o.observacoes)) v (campo, texto)
     where e.conteudo = 'texto_vaga'
    union all
    select 3, case e.conteudo when 'recado_chamada' then 'Recado da chamada' when 'nome' then 'Nome' else 'Motivo do cancelamento' end,
           e.original ->> case e.conteudo when 'recado_chamada' then 'recado' when 'nome' then 'nome' else 'motivo' end
      from e where e.conteudo in ('recado_chamada', 'motivo_cancelamento', 'nome'))
  select (row_number() over (order by t.ordem, t.campo, t.texto))::integer, t.campo, t.texto
    from (select distinct * from t where t.texto is not null) t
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
    where e.decisao = 'retirar' and e.devolvido_em is null and privado.ordem_segura_a_retirada(p_ordem, e.id)
    order by e.id for share;

  -- O que a pessoa pode ver e o que vai ver, na mesma consulta: o que se anota e se mostra é o que foi conferido. Denúncia com
  -- que ela tem relação e caso separado não entram.
  select coalesce(jsonb_agg(jsonb_build_object(
           'protocolo', coalesce((select o.id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                                   where d.escondido_id = e.id order by o.criada_em, o.id limit 1), e.id),
           'retirado_em', e.decidido_em, 'vence_em', privado.vence_o_original(e.decisao::text, e.decidido_em),
           'versao', privado.versao_do_escondido(e.id), 'linhas', x.linhas) order by e.decidido_em, e.id), '[]')
    into v_lista
    from privado.conteudo_escondido e
   cross join lateral (select jsonb_agg(l.campo || ': ' || privado.texto_visivel(l.texto) order by l.n) as linhas
                         from privado.linhas_da_retirada(e.id) l) x
   where e.decisao = 'retirar' and e.devolvido_em is null and privado.ordem_segura_a_retirada(p_ordem, e.id)
     and x.linhas is not null and not privado.relacao_com_a_ordem(p_ordem, p_operador) and not privado.conteudo_separado(e.id)
     and not exists (select 1 from privado.denuncias_do_mesmo_conteudo(e.id) d (id)
                      where privado.equipe_impedida(d.id, p_operador) or privado.denuncia_separada(d.id));
  if v_lista = '[]' then
    perform public.erro(409, 'nada_a_ler');
  end if;

  for v_r in select value from jsonb_array_elements(v_lista) loop
    insert into privado.leitura_do_escondido (ordem_id, denuncia_id, operador_id, quem, motivo, versao, chave)
    values (p_ordem, (v_r ->> 'protocolo')::uuid, p_operador, v_nome, btrim(p_motivo), v_r ->> 'versao', gen_random_uuid());
    return next '';
    return next 'Protocolo ' || (v_r ->> 'protocolo') || ', retirado em '
                || to_char((v_r ->> 'retirado_em')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') || '.';
    return next 'Pode ser apagado a partir de ' || to_char((v_r ->> 'vence_em')::timestamptz at time zone 'America/Sao_Paulo', 'DD/MM/YYYY')
                || ', quando nenhuma ordem o pedir.';
    return query select '  ' || l from jsonb_array_elements_text(v_r -> 'linhas') with ordinality t (l, n) order by t.n;
  end loop;
end $$;

revoke all on function privado.ordem_segura_a_retirada(uuid, uuid), privado.linhas_da_retirada(uuid),
  privado.operacao_ler_retiradas_da_ordem(uuid, text, uuid)
  from public, anon, authenticated;
