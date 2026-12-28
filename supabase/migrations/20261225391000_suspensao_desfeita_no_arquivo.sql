-- "Exportar meus dados" diz quando a suspensão foi desfeita (contrato 0.2.158).
-- · O arquivo mostrava a suspensão e o motivo mesmo depois de a conta ser reativada, sem dizer que ela deixou de valer.
-- · Entra `desfecho` só na suspensão que atingiu a conta do titular e já foi desfeita: a frase e o dia, no fuso de Brasília.
--   Nada de quem desfez nem do motivo dado pela equipe.
-- · Desfaz a suspensão o primeiro registro de reativação depois dela (o que `operacao_reativar_conta` grava).
-- Rollback: recriar privado.ocorrencias_do_arquivo como está em 20261225290000_responder_a_quem_denunciou.sql.

select set_config('lock_timeout', '2s', true);

create or replace function privado.ocorrencias_do_arquivo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'id',           o.id,
           'tipo',         o.tipo,
           'papel',        case when o.autor_id = p_usuario then 'autor' else 'alvo' end,
           'criada_em',    o.criada_em,
           'resolvido_em', o.resolvido_em,
           'motivo',       case when o.autor_id = p_usuario then o.motivo when o.tipo = 'suspensao' then privado.motivo_da_suspensao(o.motivo) end)
         -- Só para quem denunciou, e só as datas: quando foi respondido, e quando se pediu mais informação.
         || coalesce((select jsonb_strip_nulls(jsonb_build_object('respondida_em', d.respondida_em, 'informacao_pedida_em', d.informacao_pedida_em))
                        from privado.denuncia_detalhe d
                       where d.ocorrencia_id = o.id and o.autor_id = p_usuario and o.tipo = 'denuncia'), '{}'::jsonb)
         -- Só na suspensão de quem exporta, e só o dia em que ela deixou de valer.
         || coalesce((select jsonb_build_object('desfecho',
                               'Suspensão desfeita em ' || to_char(min(r.criada_em) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY') || '.')
                        from public.ocorrencia r
                       where o.tipo = 'suspensao' and o.usuario_id = p_usuario
                         and r.usuario_id = o.usuario_id and r.tipo = 'suporte' and r.autor_id <> o.usuario_id
                         and privado.ato_da_equipe(r.motivo, r.resultado) = 'conta_reativada'
                         and r.criada_em >= o.criada_em
                      having count(*) > 0), '{}'::jsonb)
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   -- O que a pessoa abriu. O que ela gravou como equipe (suspensão e atos de tipo suporte) é sobre outras pessoas, e não entra.
   where (o.autor_id = p_usuario
          and (o.tipo in ('denuncia', 'contestacao', 'revisao_despacho', 'cancelamento') or (o.tipo = 'suporte' and o.origem = 'app')))
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$$;
