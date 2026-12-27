-- O prazo do conteúdo retirado, o nome e o local do evento e o endereço.
--   * Toda retirada decidida vence aos 6 meses, com as mesmas proteções: o aviso há pelo menos 7 dias, a contestação e a
--     denúncia aberta. A foto retirada por outro motivo fica guardada enquanto a contestação estiver aberta.
--   * Denúncia aberta, contestação sem resposta (também de motivo de cancelamento ou de recado), caso separado sem fim e pedido
--     de autoridade em aberto sobre qualquer vaga do evento, ou outro registro que ainda guarda alguma, seguram o nome e o local
--     do evento. Turno no prazo não segura o nome.
--   * O turno no prazo segura o endereço só quando nenhum registro do mesmo evento ou origem apontou problema nele.
--   * A contestação é aceita enquanto sobrar algo do original, também quando é só o endereço guardado.
--
-- Volta: supabase/operacao/voltar-guarda-do-evento-e-retirada-comum.sql.

select set_config('lock_timeout', '2s', true);

create function privado.endereco_apontado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido r
                  where r.conteudo = 'texto_vaga' and r.devolvido_em is null and r.decisao = 'retirar' and r.endereco_no_problema is not false
                    and exists (select 1 from privado.vagas_da_mesma_origem(p_vaga) g (id)
                                 where g.id = r.referencia or g.id = any (privado.vagas_listadas(r.original))))
$$;

create function privado.fica_pelo_turno(p_vaga uuid, p_fica boolean)
returns boolean language sql stable security definer set search_path to '' as $$
  select p_fica and not privado.endereco_apontado(p_vaga) and privado.turno_no_prazo(p_vaga)
$$;

create function privado.evento_apontado(p_evento uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.vaga v where v.evento_id = p_evento and privado.endereco_apontado(v.id))
$$;

create function privado.evento_com_pendencia(p_evento uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.vaga v where v.evento_id = p_evento and cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
      or exists (select 1
                   from public.ocorrencia o
                   left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                   left join privado.guarda_menor g on g.ocorrencia_id = o.id
                  where o.tipo = 'denuncia'
                    and (o.resolvido_em is null
                         or privado.contestacao_pendente(d.escondido_id)
                         or d.separada_em is not null and case when g.marca is null then true
                                                               when g.marca = 'indicio' then g.validado_em is null
                                                               when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                               else false end)
                    and exists (select 1 from privado.vagas_da_denuncia(o.id) x (id)
                                  join public.vaga v on v.id = x.id where v.evento_id = p_evento))
$$;

create or replace function privado.evento_segurado_por_outro(p_evento uuid, p_id uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.evento_com_pendencia(p_evento)
      or exists (select 1 from privado.conteudo_escondido r
                  where r.id <> p_id and r.conteudo = 'texto_vaga' and r.devolvido_em is null and r.decisao is distinct from 'manter'
                    and not privado.retirada_vencida(r.id)
                    and exists (select 1 from public.vaga v
                                 where v.evento_id = p_evento
                                   and (v.id in (select privado.vagas_do_texto(r.id))
                                        or exists (select 1 from privado.vagas_de_origem(v.id) o (id)
                                                    where o.id = r.referencia or o.id = any (privado.vagas_listadas(r.original))))))
$$;

create or replace function privado.conteudo_ja_apagado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select not privado.original_existe(p_escondido)
     and not exists (select 1 from privado.conteudo_escondido e
                      cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos', '[]')
                                                              || coalesce(e.original -> 'eventos_retidos', '[]')) x
                     where e.id = p_escondido and x ? 'nome')
     and not exists (select 1 from privado.texto_da_vaga_ocultado t
                      where t.local is not null and t.vaga_id in (select privado.vagas_do_registro(p_escondido)))
     and not exists (select 1 from privado.endereco_da_vaga_ocultado a
                      where a.local is not null and a.vaga_id in (select privado.vagas_do_registro(p_escondido)))
$$;

revoke execute on function privado.endereco_apontado(uuid), privado.fica_pelo_turno(uuid, boolean), privado.evento_apontado(uuid),
  privado.evento_com_pendencia(uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- Toda retirada decidida vence, e não só a dos motivos com prazo em lei.
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     'continue when not (privado.retirada_urgente(e.id) or privado.conteudo_validado(e.id)) or privado.retirada_ainda_presa(e.id)',
     'continue when privado.retirada_ainda_presa(e.id)'),
    ('privado.retirada_vencida(uuid)', 1,
     'privado.retirada_urgente(e.id) and e.decidido_em', 'e.decidido_em'),
    ('privado.vigiar_contestacoes()', 1,
     'and privado.retirada_urgente(e.id)',
     $b$and (privado.retirada_urgente(e.id) or e.conteudo <> 'foto_perfil' or privado.original_existe(e.id))$b$),
    ('privado.foto_guardada_por_decisao(uuid)', 1,
     'and privado.retirada_urgente(e.id) and not privado.conteudo_validado(e.id)',
     'and (privado.retirada_urgente(e.id) or privado.contestacao_pendente(e.id)) and not privado.conteudo_validado(e.id)'),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     $a$case when v_acao = 'respondida' and privado.retirada_urgente(v_e.id)$a$,
     $b$case when v_acao = 'respondida' and v_e.decisao = 'retirar'$b$),
    ('privado.aviso_do_original(uuid)', 1,
     'and privado.retirada_urgente(e.id) and privado.original_existe(e.id)', 'and privado.original_existe(e.id)'),
    -- O turno segura o endereço só sem ninguém ter apontado problema nele.
    ('privado.apagar_conteudo_retirado_vencido()', 3,
     'v_fica and privado.turno_no_prazo(t.vaga_id)', 'privado.fica_pelo_turno(t.vaga_id, v_fica)'),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     'ponto = case when v_fica or', 'ponto = case when v_fica and not privado.endereco_apontado(t.vaga_id) or'),
    ('privado.apagar_conteudo_retirado_vencido()', 2,
     'v_fica and exists (', $b$v_fica and not privado.evento_apontado((x ->> 'id')::uuid) and exists ($b$),
    ('privado.apagar_enderecos(uuid,boolean)', 2,
     'p_fica and privado.turno_no_prazo(a.vaga_id)', 'privado.fica_pelo_turno(a.vaga_id, p_fica)'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'ponto = case when p_fica then a.ponto end', 'ponto = case when p_fica and not privado.endereco_apontado(a.vaga_id) then a.ponto end'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'ponto = case when p_fica then t.ponto end', 'ponto = case when p_fica and not privado.endereco_apontado(t.vaga_id) then t.ponto end'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'p_fica and privado.turno_no_prazo(t.vaga_id)', 'privado.fica_pelo_turno(t.vaga_id, p_fica)'),
    ('privado.dado_segurado_por_outro(uuid,uuid,boolean)', 1,
     'not p_texto and r.endereco_no_problema is false and privado.turno_no_prazo(p_vaga)',
     'not p_texto and r.endereco_no_problema is false and privado.fica_pelo_turno(p_vaga, true)')
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> r.vezes * length(r.antes) then
      raise exception '%: o trecho esperado não está % vez(es)', r.funcao, r.vezes;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
