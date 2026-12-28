-- Volta da 20261225399000. O que já foi apagado não volta; as marcas de contestação e de endereço se perdem, e sem a
-- migração nada apaga a vaga escondida antes dos 5 anos.
begin;
set local lock_timeout = '5s';
lock table privado.vaga_ocultada in share mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.vigiar_contestacoes()', 1,
     $a$for v_c in
    select 'contestacao_vencida_'$a$,
     $b$v_total := v_total + privado.avisar_vaga_escondida();
  for v_c in
    select 'contestacao_vencida_'$b$),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     'perform privado.exigir_equipe_sem_relacao(v_op, v_id);',
     $b$-- A vaga inteira escondida tem a marca própria.
  if privado.vaga_escondida_do_protocolo(v_id) is not null then
    return privado.marcar_contestacao_da_vaga(v_id, v_acao, v_motivo, v_op);
  end if;
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);$b$),
    ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)', 1,
     'delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;',
     $b$if exists (select 1 from privado.vaga_ocultada o where o.vaga_id = v_vaga_id and o.apagado_em is not null) then
      perform public.erro(409, 'conteudo_apagado');
    end if;
    delete from privado.vaga_ocultada where vaga_id = v_vaga_id returning ocorrencia_id into v_retirada;$b$),
    -- Conta excluída: os 15 dias da exclusão valem, com as mesmas guardas. A trava e a limpeza leem as mesmas vagas.
    ('privado.limpar_contas_anonimizadas(integer)', 2,
     'where g.publicado_por = v_candidato.id',
     $b$where g.publicado_por = v_candidato.id
       and not privado.vaga_escondida_presa(g.id)$b$),
    ('privado.limpar_vagas_de_casa_sem_ninguem(integer)', 1,
     'where not s.em_uso',
     'where not s.em_uso and not privado.vaga_escondida_presa(g.id)'),
    ('privado.executar_retencao_diaria()', 1,
     $a$['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],$a$,
     $b$['conteudo_retirado_vencido',        'privado.apagar_conteudo_retirado_vencido()'],
    ['vaga_escondida_vencida',           'privado.apagar_vaga_escondida_vencida()'],$b$)
  ) x (funcao, vezes, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> r.vezes * length(r.depois) then
      raise exception 'voltar vaga_escondida_vence: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
drop function privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid);
drop function privado.marcar_contestacao_da_vaga(uuid, text, text, uuid);
drop function privado.vaga_escondida_do_protocolo(uuid);
drop function privado.avisar_vaga_escondida();
drop function privado.apagar_vaga_escondida_vencida();
drop function privado.vaga_escondida_presa(uuid);
drop function privado.vaga_escondida_vence_em(uuid);
drop function privado.vaga_escondida_por_denuncia(uuid);
alter table privado.vaga_ocultada
  drop column aviso_de_apagamento_em,
  drop column apagado_em,
  drop column endereco_apagado_em,
  drop column endereco_no_problema,
  drop column contestada_ate,
  drop column contestacao_respondida_em;
commit;
