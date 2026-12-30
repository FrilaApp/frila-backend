-- Volta de 20261225432000_texto_do_perfil_mantido.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes de voltar-texto-do-perfil-se-decide.sql. O que já foi decidido e as anotações ficam. Depois, apague a linha da
-- migração em supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

-- A resposta que depende desta migração sai antes.
do $confere$
declare
  v_n integer;
begin
  select count(*) into v_n from pgmq.q_email m
    join privado.denuncia_detalhe d on d.ocorrencia_id = (m.message ->> 'ocorrencia_id')::uuid
   where m.message ->> 'tipo' = 'decisao_denuncia' and d.texto_na_decisao = 'sem_texto' and d.email_decisao_em is null;
  if v_n > 0 then
    raise exception 'voltar_texto_do_perfil_mantido: há % e-mail(s) ainda na fila. Nada foi desfeito.', v_n;
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.devolver_conteudo(uuid)',
     $a$perform privado.copiar_antes_de_devolver(v_e.id);
      perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);$a$,
     $b$perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);$b$),
    ('privado.ordem_sobre_a_copia(uuid)',
     $a$select privado.ordem_sobre_o_registro(e.id)
      or e.conteudo = 'texto_perfil' and exists (select 1 from privado.ordens_das_denuncias_do_texto(e.id))
$a$,
     $b$select privado.ordem_sobre_o_registro(e.id)
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  perform set_config('frila.operador_da_decisao', v_op::text, true);
  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
  perform privado.anotar_texto_na_decisao(v_todas, v_decisao);
$a$,
     $b$  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  if v_decisao = 'manter' and exists (select 1 from privado.denuncia_detalhe d
                                       where d.ocorrencia_id = v_id and d.texto_na_decisao = 'sem_texto' and d.escondido_id is null) then
    if cardinality(v_todas) > 1 then
      perform public.erro(422, 'campo_invalido', 'outras_ids');
    end if;
    if (privado.operacao_encerrar_denuncia(v_id, aplicar_decisao.motivo, v_op) ->> 'ja_estava_encerrada')::boolean then
      perform public.erro(409, 'denuncia_ja_decidida');
    end if;
    update privado.denuncia_detalhe d set email_decisao_em = null where d.ocorrencia_id = v_id;
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_denuncia', 'ocorrencia_id', v_id));
    return jsonb_build_object('ocorrencia_id', v_id, 'ja_estava_decidida', false, 'decisao', v_decisao, 'decidida_em', privado.agora(),
                              'denuncias_encerradas', to_jsonb(v_todas), 'conteudo_no_ar', false, 'emails', privado.emails_da_decisao(null, v_todas));
  end if;

  -- Com o conteúdo no ar, decidir é esconder primeiro: uma coisa só, com o mesmo registro.
$a$,
     $b$  -- Com o conteúdo no ar, decidir é esconder primeiro: uma coisa só, com o mesmo registro.
$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$    if v_d.texto_na_decisao = 'sem_texto' and v_d.escondido_id is null then
      return jsonb_build_object('modelo', 'denuncia_sem_texto', 'para', v_email, 'protocolo', p_id);
    end if;
    if v_d.fora_do_frila_em is not null then
      return jsonb_build_object('modelo', 'denuncia_fora', 'para', v_email, 'protocolo', p_id);
    end if;
$a$,
     $b$    if v_d.fora_do_frila_em is not null then
      return jsonb_build_object('modelo', 'denuncia_fora', 'para', v_email, 'protocolo', p_id);
    end if;
$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$when v_e.decisao = 'retirar' then 'denuncia_retirado'
                                       when v_d.texto_na_decisao in ('mudou', 'talvez') then 'denuncia_texto_' || v_d.texto_na_decisao
                                       when v_e.voltou then$a$,
     $b$when v_e.decisao = 'retirar' then 'denuncia_retirado' when v_e.voltou then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

create or replace function privado.conferir_decisao_do_texto(p_ocorrencia uuid, p_decisao text)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if not privado.decide_por_pedaco(p_ocorrencia) then
    return;
  end if;
  if exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and d.parece_menor in ('sim', 'nao_sei'))
     and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = p_ocorrencia and g.marca is not null) then
    perform public.erro(409, 'caso_separado');
  end if;
  if p_decisao <> 'retirar' then
    perform public.erro(422, 'campo_invalido', 'decisao');
  end if;
  -- Retirar pede os pedaços, também no texto que já está fora do ar e ainda espera a decisão.
  if privado.pode_escolher_pedaco(p_ocorrencia) then
    if nullif(current_setting('frila.pedacos_do_perfil', true), '') is null then
      perform public.erro(422, 'campo_obrigatorio', 'pedacos');
    end if;
    perform set_config('frila.pedacos_de', p_ocorrencia::text, true);
  end if;
end $$;

create or replace function privado.operacao_ver_texto_do_perfil(ocorrencia_id uuid, operador_id uuid)
returns table (n integer, chave text, linha text) language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := ocorrencia_id;
  v_texto jsonb;
begin
  -- O texto no ar ou, se já saiu e ainda espera a decisão, o que saiu.
  select coalesce(e.original, privado.texto_do_perfil(p.id)) into v_texto
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.profissional p on p.usuario_id = o.usuario_id
    left join privado.conteudo_escondido e on e.id = d.escondido_id
   where o.id = v_id and o.tipo = 'denuncia' and o.resolvido_em is null and privado.pode_escolher_pedaco(o.id)
     and not (coalesce(d.parece_menor, 'nao') in ('sim', 'nao_sei')
              and not exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id and g.marca is not null));
  if not found then
    return;
  end if;
  perform privado.exigir_equipe_sem_relacao(operador_id, v_id);
  return query select q.n, q.chave, q.n || '. ' || q.nome || ': ' || privado.texto_visivel(q.texto)
                 from privado.pedacos_do_perfil(v_texto) q order by q.n;
end $$;

drop function privado.resumo_do_texto(uuid, uuid, jsonb), privado.versao_do_texto_do_perfil(uuid), privado.ordens_das_denuncias_do_texto(uuid), privado.copiar_antes_de_devolver(uuid);
drop function privado.comparacao_com_a_denuncia(uuid, jsonb), privado.anotar_texto_na_decisao(uuid[], text);
