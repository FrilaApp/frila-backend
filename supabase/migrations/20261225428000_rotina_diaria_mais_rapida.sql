-- A rotina diária fica mais rápida quando há muitas retiradas vencidas, muitas denúncias acumuladas ou muitas decisões
-- sobre o mesmo conteúdo. As respostas das funções não mudam.
-- Volta: supabase/operacao/voltar-rotina-diaria-mais-rapida.sql.

set local lock_timeout = '2s';

-- As vagas que a denúncia aponta, sem as de mesmo texto.
create function privado.vagas_diretas_da_denuncia(p_oc uuid)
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
  )
  select vaga from direta where vaga is not null
$$;

create or replace function privado.vagas_da_denuncia(p_oc uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with direta (vaga) as materialized (select x.id from privado.vagas_diretas_da_denuncia(p_oc) x (id))
  select vaga from direta
  union
  select m.id from direta d cross join lateral privado.vagas_do_mesmo_texto(d.vaga) m (id)
$$;

-- Mesma resposta de antes, com três contas a menos: a situação da denúncia sai antes de qualquer conta de vaga; as vagas
-- do registro e as de mesmo texto são calculadas uma vez por chamada; e de cada denúncia só se olham as vagas diretas.
-- Olhar só as diretas basta porque "mesma origem e mesmo texto" vale nos dois sentidos.
create or replace function privado.pendencia_no_registro(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  with registro as materialized (
    select privado.vagas_derivadas(array(select privado.vagas_do_registro(p_escondido))) as vagas),
  pendente as materialized (
    select o.id, o.chamada_id, o.turno_id, o.usuario_id, d.escondido_id, d.conteudo
      from public.ocorrencia o
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.guarda_menor g on g.ocorrencia_id = o.id
     where o.tipo = 'denuncia'
       and (o.resolvido_em is null
            or d.separada_em is not null and case when g.marca is null then true
                                                  when g.marca = 'indicio' then g.validado_em is null
                                                  when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                  else false end)),
  alcance as materialized (
    select array(select u.id from registro r cross join lateral unnest(r.vagas) u (id)
                 union
                 select m.id from registro r cross join lateral unnest(r.vagas) u (id)
                  cross join lateral privado.vagas_do_mesmo_texto(u.id) m (id)) as vagas)
  -- Ordem de autoridade sobre qualquer vaga que o expurgo alcança, também as derivadas.
  select exists (select 1 from registro r cross join lateral unnest(r.vagas) v (id)
                  where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
    or exists (
    select 1
      from privado.conteudo_escondido e
      cross join pendente p
     where e.id = p_escondido
       and (p.escondido_id = e.id
            or e.conteudo = 'texto_vaga' and exists (select 1 from privado.vagas_diretas_da_denuncia(p.id) x (id)
                                                       join alcance a on x.id = any (a.vagas))
            or e.conteudo = 'recado_chamada' and p.chamada_id = e.referencia
            or e.conteudo = 'motivo_cancelamento' and p.turno_id in (
                 select u.id from public.ocorrencia c join public.turno u on u.posicao_id = c.posicao_id where c.id = e.referencia)
            or e.conteudo = 'texto_perfil' and p.conteudo = 'texto_perfil'
               and p.usuario_id = (select f.usuario_id from public.profissional f where f.id = e.referencia)))
$$;

-- A que registros do mesmo conteúdo vale perguntar pela ordem. Sem ordem aberta, a nenhum. Com ordem aberta sobre uma
-- denúncia, a resposta muda de registro para registro: a todos. Nos outros casos ela só depende das vagas que o registro
-- lista e da cópia que ele leva: um registro por combinação. Quem fizer a pergunta da ordem depender de outro campo do
-- registro acrescenta o campo aqui.
create function privado.registros_a_perguntar_pela_ordem(p_escondido uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  with mesmo as (
    select r.id, r.original, r.copia_sob_ordem
      from privado.conteudo_escondido e
      join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia
     where e.id = p_escondido),
  aberta as materialized (select o.alvo from privado.ordem_de_autoridade o where o.encerrada_em is null)
  select m.id from mesmo m
   where exists (select 1 from aberta a where a.alvo = 'ocorrencia')
  union all
  (select distinct on (privado.vagas_listadas(m.original), m.copia_sob_ordem) m.id from mesmo m
    where exists (select 1 from aberta) and not exists (select 1 from aberta a where a.alvo = 'ocorrencia')
    order by privado.vagas_listadas(m.original), m.copia_sob_ordem, m.id)
$$;

do $ajuste$
declare
  c_antes  constant text := 'from mesmo m where privado.ordem_sobre_a_copia(m.id)';
  c_depois constant text := 'from privado.registros_a_perguntar_pela_ordem(p_escondido) m (id) where privado.ordem_sobre_a_copia(m.id)';
  v_def    text := pg_get_functiondef('privado.o_que_segura_a_decisao(uuid)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'rotina_mais_rapida: trecho esperado não encontrado uma vez em o_que_segura_a_decisao';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;

revoke all on function privado.vagas_diretas_da_denuncia(uuid), privado.registros_a_perguntar_pela_ordem(uuid)
  from public, anon, authenticated;
