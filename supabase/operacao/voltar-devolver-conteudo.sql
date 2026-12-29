-- Volta de 20261225414000_devolver_conteudo_contestado.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Recusa enquanto houver cópia guardada por ordem ou aviso de devolução por enviar. O que já voltou ao ar continua no ar.
-- Rode antes das voltas de 20261225415000 e 20261225405000.
-- Depois, apague a linha da migração em supabase_migrations.schema_migrations.

set local lock_timeout = '5s';

-- A trava que a devolução não divide vem antes das conferências e vale até o fim: uma devolução em curso termina primeiro, e
-- nenhuma começa enquanto a volta roda.
lock table privado.ordem_de_autoridade in exclusive mode;

do $confere$
begin
  if exists (select 1 from privado.conteudo_escondido c where c.copia_sob_ordem is not null) then
    raise exception 'há cópia guardada por ordem de autoridade: a volta a apagaria';
  end if;
  if exists (select 1 from privado.aviso_da_reanalise_desfeita a where a.devolvido is not null and a.enviado_em is null) then
    raise exception 'há aviso de devolução por enviar: espere a fila';
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)',
     E'\n  if privado.relacao_com_a_vaga(v_vaga_id, v_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;', ''),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     E'\n  if privado.relacao_com_a_vaga(v_vaga_id, v_operador) then\n    perform public.erro(403, \'sem_permissao\', \'operador_id\');\n  end if;', ''),
    ('privado.operacao_marcar_endereco_da_vaga(uuid,text,uuid,boolean)',
     'privado.equipe_impedida(c.id, v_op)', 'privado.tem_relacao_com_a_denuncia(c.id, v_op)'),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
     'privado.equipe_impedida(c.id, p_op)', 'privado.tem_relacao_com_a_denuncia(c.id, p_op)'),
    ('privado.marcar_contestacao_do_texto(uuid,text,text,uuid)',
     'privado.equipe_impedida(c.id, p_op)', 'privado.tem_relacao_com_a_denuncia(c.id, p_op)'),
    ('privado.marcar_contestacao_do_texto(uuid,text,text,uuid)',
     $b$do update set ate = excluded.ate, respondida_em = null,
      chegou_em = case when contestacao_do_texto_escondido.respondida_em is null
                       then coalesce(contestacao_do_texto_escondido.chegou_em, contestacao_do_texto_escondido.ate - interval '30 days') end;$b$,
     'do update set ate = excluded.ate, respondida_em = null;'),
    ('privado.marcar_contestacao_da_vaga(uuid,text,text,uuid)',
     $b$do update set ate = excluded.ate, respondida_em = null,
      chegou_em = case when contestacao_da_vaga_escondida.respondida_em is null
                       then coalesce(contestacao_da_vaga_escondida.chegou_em, contestacao_da_vaga_escondida.ate - interval '30 days') end;$b$,
     'do update set ate = excluded.ate, respondida_em = null;'),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     ' chegou_em = case when c.respondida_em is null then coalesce(c.chegou_em, c.marcada_em) end,', ''),
    ('privado.operacao_ler_guarda(uuid,text,uuid)',
     ' or privado.relacao_com_a_ordem(p_caso, p_operador) or privado.equipe_impedida(p_caso, p_operador)', ''),
    ('privado.operacao_marcar_ordem_judicial(uuid,uuid)',
     E'if privado.relacao_com_a_ordem(p_ordem, p_operador) then\n    perform public.erro(404, \'nao_encontrado\', \'ordem_id\');\n  end if;\n  ', ''),
    ('privado.operacao_ler_original(uuid,text,uuid)',
     'v_e.nao_voltou is null and v_e.copia_sob_ordem is null and not', 'v_e.nao_voltou is null and not'),
    ('privado.operacao_ler_original(uuid,text,uuid)',
     $b$|| case when v_e.copia_sob_ordem is not null then jsonb_build_object('copia', v_e.copia_sob_ordem) else '{}'::jsonb end
    $b$, ''),
    ('privado.travar_ordens_para_apagar()',
     E'\n     or exists (select 1 from privado.conteudo_escondido c where c.copia_sob_ordem is not null)', ''),
    ('privado.limpar_guarda_da_apuracao()',
     E'update privado.conteudo_escondido c set copia_sob_ordem = null\n   where c.copia_sob_ordem is not null and not privado.ordem_sobre_a_copia(c.id);\n  ', '')
    ,
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $b$v_modelo := case when privado.voltou_a_tela(p_id) then 'voltou' else 'apagado' end;$b$,
     $a$v_modelo := case when v_e.voltou then 'voltou' else 'apagado' end;$a$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $b$elsif privado.voltou_a_tela(p_id) and v_e.escondido_em < v_e.decidido_em then$b$,
     $a$elsif v_e.voltou and v_e.escondido_em < v_e.decidido_em then$a$)
    ,
    ('privado.o_que_segura_a_decisao(uuid)', 'privado.ordem_sobre_a_copia(m.id)', 'privado.ordem_sobre_o_registro(m.id)')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

create or replace function privado.dados_do_aviso_desfeito(p_aviso uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_a     privado.aviso_da_reanalise_desfeita%rowtype;
  v_e     privado.conteudo_escondido%rowtype;
  v_email text;
begin
  select * into v_a from privado.aviso_da_reanalise_desfeita a where a.id = p_aviso;
  if not found or v_a.enviado_em is not null then
    return null;
  end if;
  select * into v_e from privado.conteudo_escondido e where e.id = v_a.escondido_id;
  if v_e.decisao is distinct from 'manter' or v_e.decidido_em is distinct from v_a.decidido_em or privado.conteudo_separado(v_e.id) then
    return null;
  end if;
  if v_a.lado = 'publicou' then
    -- quem_publicou não devolve conta excluída nem sem endereço.
    select u.email::text into v_email from public.usuario u where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia);
    if v_email is null then
      return null;
    end if;
    return jsonb_build_object('modelo', 'desfeita_publicou', 'para', v_email, 'conteudo', v_e.conteudo, 'motivo', v_e.decisao_motivo,
      'outro_bloqueio', v_a.outro_bloqueio,
      'inicio_em', (select v.inicio_em from public.vaga v where v_e.conteudo = 'texto_vaga' and v.id = v_e.referencia));
  end if;
  if privado.denuncia_separada(v_a.ocorrencia_id) then
    return null;
  end if;
  select u.email::text into v_email from public.ocorrencia o join public.usuario u on u.id = o.autor_id
   where o.id = v_a.ocorrencia_id and u.estado <> 'anonimizada';
  if v_email is null then
    select s.email into v_email from privado.aviso_sem_conta s where s.ocorrencia_id = v_a.ocorrencia_id;
  end if;
  if v_email is null then
    return null;
  end if;
  return jsonb_build_object('modelo', 'desfeita_denunciou', 'para', v_email, 'protocolo', v_a.ocorrencia_id, 'motivo', v_e.decisao_motivo,
    'outro_bloqueio', v_a.outro_bloqueio);
end $$;

drop function privado.operacao_devolver_conteudo(uuid, text, uuid, text, text), privado.devolver_retirado(uuid, text, uuid, text),
  privado.avisar_devolucao(uuid, uuid, timestamptz, text, boolean), privado.operacao_listar_contestacoes(uuid),
  privado.operacao_registrar_chegada_da_contestacao(uuid, timestamptz, uuid), privado.contestacoes_abertas(),
  privado.prazo_da_contestacao(uuid[], timestamptz), privado.impedido_na_contestacao(uuid, uuid, uuid, uuid),
  privado.denuncias_da_contestacao(uuid, uuid, uuid), privado.relacao_com_a_vaga(uuid, uuid), privado.ordem_sobre_a_copia(uuid),
  privado.pecas_do_registro(uuid), privado.peca_no_ar(jsonb),
  privado.fora_do_ar_por_outro_motivo(uuid), privado.voltou_a_tela(uuid);

alter table privado.conteudo_escondido drop column copia_sob_ordem;
alter table privado.aviso_da_reanalise_desfeita drop column devolvido;
-- A coluna `chegou_em` das contestações fica: a chegada já corrigida não se perde, e a migração a reaproveita.
-- A lista de ações da equipe fica com a nova: o registro do que já foi devolvido não se apaga.
