-- Volta de 20261225290000 (responder a quem denunciou). Volte junto o `scripts/moderar.sh` e os roteiros `anular-falta.sql` e
-- `encerrar-denuncia.sql`.
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-responder-a-quem-denunciou.sql
--
-- RECUSA, sem mudar nada, se a função da exportação ou a que registra o envio não estiverem como a ida as deixou. As colunas só saem se nada foi registrado;
-- com registro, ficam, com os dados, e só a exportação e as funções voltam.
begin;
do $guarda$
declare f record;
begin
  for f in select * from (values
    ('privado.ocorrencias_do_arquivo(uuid)', '5699ccadc02e35156c979fe7f5e8ccf4'),
    ('privado.registrar_email_da_decisao(text,uuid)', '0d5d514a55aea4ff692139893c451052')
  ) as v(funcao, marca) loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = f.funcao::regprocedure) is distinct from f.marca then
      raise exception 'voltar_responder: % não está como a ida deixou', f.funcao;
    end if;
  end loop;
end $guarda$;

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
         order by o.criada_em desc, o.id), '[]'::jsonb)
    from public.ocorrencia o
   -- O que a pessoa abriu. O que ela gravou como equipe (suspensão e atos de tipo suporte) é sobre outras pessoas, e não entra.
   where (o.autor_id = p_usuario
          and (o.tipo in ('denuncia', 'contestacao', 'revisao_despacho', 'cancelamento') or (o.tipo = 'suporte' and o.origem = 'app')))
      or (o.usuario_id = p_usuario
          and o.tipo in ('suspensao', 'cancelamento')
          and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id))
$function$;

CREATE OR REPLACE FUNCTION privado.registrar_email_da_decisao(p_tipo text, p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  case p_tipo
    when 'ma_fe' then update privado.denuncia_detalhe d set ma_fe_avisada = case when d.ma_fe_em is null then 'desfeita' else 'reconhecida' end where d.ocorrencia_id = p_id;
    when 'conteudo_escondido' then update privado.conteudo_escondido e set email_escondido_em = coalesce(e.email_escondido_em, privado.agora()) where e.id = p_id;
    when 'decisao_conteudo'   then update privado.conteudo_escondido e set email_decisao_em = coalesce(e.email_decisao_em, privado.agora()) where e.id = p_id;
    when 'decisao_denuncia'   then update privado.denuncia_detalhe d set email_decisao_em = coalesce(d.email_decisao_em, privado.agora()) where d.ocorrencia_id = p_id;
  end case;
end $function$;

drop function privado.operacao_registrar_resposta_de_denuncia(uuid, text, uuid);
drop function privado.denuncias_a_responder();
drop function privado.email_que_nao_saiu(uuid);
drop function privado.denuncia_automatico_nao_saiu(uuid);
drop function privado.denuncia_avisada_por_email(uuid);

do $colunas$
begin
  lock table privado.denuncia_detalhe in share row exclusive mode;
  if exists (select 1 from privado.denuncia_detalhe d where d.modelo_da_resposta is not null or d.informacao_pedida_em is not null or d.ma_fe_avisada_em is not null) then
    raise notice 'voltar_responder: há respostas registradas; as colunas ficam, com os dados';
  else
    alter table privado.denuncia_detalhe
      drop column respondida_em, drop column modelo_da_resposta, drop column respondida_por, drop column informacao_pedida_em, drop column ma_fe_avisada_em;
  end if;
end $colunas$;
commit;
