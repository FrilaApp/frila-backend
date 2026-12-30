-- Volta de 20261225428000_rotina_diaria_mais_rapida.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';

do $ajuste$
declare
  c_antes  constant text := 'from privado.registros_a_perguntar_pela_ordem(p_escondido) m (id) where privado.ordem_sobre_a_copia(m.id)';
  c_depois constant text := 'from mesmo m where privado.ordem_sobre_a_copia(m.id)';
  v_def    text := pg_get_functiondef('privado.o_que_segura_a_decisao(uuid)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'volta: trecho esperado não encontrado uma vez em o_que_segura_a_decisao';
  end if;
  execute replace(v_def, c_antes, c_depois);
end $ajuste$;

create or replace function privado.pendencia_no_registro(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  -- Ordem de autoridade sobre qualquer vaga que o expurgo alcança, também as derivadas.
  select exists (select 1 from unnest(privado.vagas_derivadas(array(select privado.vagas_do_registro(p_escondido)))) v (id)
                  where cardinality(privado.ordens_que_prendem('vaga', v.id)) > 0)
    or exists (
    select 1
      from privado.conteudo_escondido e
      join public.ocorrencia o on o.tipo = 'denuncia'
      left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
      left join privado.guarda_menor g on g.ocorrencia_id = o.id
     where e.id = p_escondido
       and (o.resolvido_em is null
            or d.separada_em is not null and case when g.marca is null then true
                                                  when g.marca = 'indicio' then g.validado_em is null
                                                  when g.marca = 'sem_indicio' then g.aviso_decisao is null
                                                  else false end)
       and (d.escondido_id = e.id
            or e.conteudo = 'texto_vaga' and exists (select 1 from privado.vagas_da_denuncia(o.id) x (id)
                                                      where x.id = any (privado.vagas_derivadas(array(select privado.vagas_do_registro(e.id)))))
            or e.conteudo = 'recado_chamada' and o.chamada_id = e.referencia
            or e.conteudo = 'motivo_cancelamento' and o.turno_id in (
                 select u.id from public.ocorrencia c join public.turno u on u.posicao_id = c.posicao_id where c.id = e.referencia)
            or e.conteudo = 'texto_perfil' and d.conteudo = 'texto_perfil'
               and o.usuario_id = (select p.usuario_id from public.profissional p where p.id = e.referencia)))
$$;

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
  )
  select vaga from direta where vaga is not null
  union
  select m.id from direta d cross join lateral privado.vagas_do_mesmo_texto(d.vaga) m (id) where d.vaga is not null
$$;

drop function privado.registros_a_perguntar_pela_ordem(uuid);
drop function privado.vagas_diretas_da_denuncia(uuid);
