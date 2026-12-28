-- Volta de 20261225391000 (suspensão desfeita no arquivo) e 20261225392000 (o convite se cancela).
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-convite-cancelado-e-suspensao-desfeita.sql
--
-- RECUSA, sem mudar nada, se a função da exportação não estiver como a ida a deixou. Nenhum dado é apagado nem recriado:
-- o convite cancelado antes da volta continua cancelado (é preciso convidar de novo). Para religar, rode de novo as duas
-- migrações, na ordem, com `psql -X -1 -v ON_ERROR_STOP=1 -f`.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

do $guarda$
begin
  if (select md5(p.prosrc) from pg_proc p where p.oid = 'privado.ocorrencias_do_arquivo(uuid)'::regprocedure)
     is distinct from '5416f73dd2ea40476bdba0c1a60fc17d' then
    raise exception 'voltar_convite: privado.ocorrencias_do_arquivo não está como a ida deixou';
  end if;
end $guarda$;

drop function public.cancelar_convite_membro(uuid);
drop function public.convites_do_estabelecimento(uuid);

-- O corpo de 20261225290000, sem mudar uma letra.
CREATE OR REPLACE FUNCTION privado.ocorrencias_do_arquivo(p_usuario uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   -- O que a pessoa abriu. O que ela gravou como equipe (suspensão e atos de tipo suporte) é sobre outras pessoas, e não entra.
   where (o.autor_id = p_usuario
          and (o.tipo in ('denuncia', 'contestacao', 'revisao_despacho', 'cancelamento') or (o.tipo = 'suporte' and o.origem = 'app')))
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$function$;
