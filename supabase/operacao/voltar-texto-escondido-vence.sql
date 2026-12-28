-- Volta da 20261225405000. Recusa enquanto houver texto guardado já apagado (sem a migração, a reexibição o daria por
-- devolvido) ou contestação aberta (a marca se perderia).
begin;
set local lock_timeout = '5s';
lock table privado.texto_da_vaga_ocultado in share mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.texto_da_vaga_ocultado t where t.apagado_em is not null) then
    raise exception 'há texto escondido já apagado: sem a migração ele poderia ser reexibido';
  end if;
  if exists (select 1 from privado.contestacao_do_texto_escondido c where c.respondida_em is null) then
    raise exception 'há contestação aberta de texto escondido: responda antes';
  end if;
  for r in select * from (values
    ('privado.vigiar_contestacoes()',
     'v_total := v_total + privado.avisar_vaga_escondida();',
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  v_total := v_total + privado.avisar_texto_escondido();$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- O texto escondido à mão também.
  if privado.texto_escondido_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_do_texto(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.operacao_moderar_texto(uuid,text,text,uuid)',
     $a$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;$a$,
     $b$perform public.erro(422, 'campo_invalido', 'texto_nao_ocultado');
    end if;
    if exists (select 1 from privado.texto_da_vaga_ocultado t where t.vaga_id = v_vaga_id and t.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;$b$),
    ('privado.anonimizar_contexto_das_vagas(uuid[])',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id);',
     'and not privado.vaga_escondida_segura_o_expurgo(v.id) and not privado.texto_escondido_segura_o_expurgo(v.id);'),
    ('privado.executar_retencao_diaria()',
     $a$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$a$,
     $b$['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],
    ['texto_escondido_vencido',          'privado.apagar_texto_escondido_vencido()'],$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception 'voltar texto_escondido_vence: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
create or replace function privado.confirmar_aviso_de_apagamento(p_codigo text)
returns void language sql security definer set search_path to '' as $$
  update privado.vaga_ocultada o set aviso_de_apagamento_em = privado.agora()
   where privado.vaga_avisada_em(o.vaga_id) is null and p_codigo ~ '^apagamento_em_7_dias_(turno_)?[0-9a-f]{8}$'
     and left(replace(o.ocorrencia_id::text, '-', ''), 8) = right(p_codigo, 8)
$$;
drop function privado.marcar_contestacao_do_texto(uuid, text, text, uuid);
drop function privado.texto_escondido_do_protocolo(uuid);
drop function privado.avisar_texto_escondido();
drop function privado.apagar_texto_escondido_vencido();
drop function privado.quem_publicou_a_vaga_saiu(uuid);
drop function privado.texto_escondido_segura_o_expurgo(uuid);
drop function privado.texto_escondido_preso(uuid);
drop function privado.contestacoes_abertas_do_texto(uuid);
drop function privado.texto_avisado_em(uuid);
drop function privado.texto_escondido_vence_em(uuid);
drop function privado.textos_escondidos_a_mao();
drop table privado.contestacao_do_texto_escondido;
alter table privado.texto_da_vaga_ocultado
  drop column aviso_de_apagamento_em,
  drop column apagado_em;
commit;
