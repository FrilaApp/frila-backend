-- Volta da 20261225404000. Recusa enquanto houver vaga com texto ou endereço já apagado (sem a migração, ela poderia ser
-- reexibida) ou contestação aberta (a marca se perderia).
begin;
set local lock_timeout = '5s';
-- As duas antes de conferir, na ordem de quem marca: a marca que está entrando termina e é vista.
lock table privado.vaga_ocultada in exclusive mode;
lock table privado.contestacao_da_vaga_escondida in exclusive mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  if exists (select 1 from privado.vaga_ocultada o where o.apagado_em is not null or o.endereco_apagado_em is not null) then
    raise exception 'há vaga escondida já apagada: sem a migração ela poderia ser reexibida';
  end if;
  if exists (select 1 from privado.contestacao_da_vaga_escondida c where c.respondida_em is null) then
    raise exception 'há contestação aberta de vaga escondida: responda antes';
  end if;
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
    -- O expurgo de 5 anos respeita o mesmo que segura e o mesmo aviso.
    ('privado.anonimizar_contexto_das_vagas(uuid[])', 1,
     'and privado.vaga_expirada(v.id, v_limite_data);',
     'and privado.vaga_expirada(v.id, v_limite_data) and not privado.vaga_escondida_segura_o_expurgo(v.id);'),
    -- Contestação em análise conta como apuração: o texto que a exclusão da conta tira na hora vai para a guarda, e fica.
    ('privado.guardar_peca(text,uuid,uuid,jsonb,timestamp with time zone)', 1,
     'privado.casos_que_prendem(p_origem, p_id);',
     $b$privado.casos_que_prendem(p_origem, p_id)
    || case when p_origem = 'vaga' then privado.contestacoes_abertas_da_vaga(p_id) else '{}'::uuid[] end;$b$),
    ('privado.limpar_guarda_da_apuracao()', 1,
     'and cardinality(privado.casos_que_prendem(g.origem, g.origem_id)) = 0',
     $b$and cardinality(privado.casos_que_prendem(g.origem, g.origem_id)) = 0
     and not (g.origem = 'vaga' and cardinality(privado.contestacoes_abertas_da_vaga(g.origem_id)) > 0)$b$),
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
drop function privado.operacao_marcar_endereco_da_vaga(uuid, text, uuid, boolean);
drop function privado.marcar_contestacao_da_vaga(uuid, text, text, uuid);
drop function privado.vaga_escondida_do_protocolo(uuid);
drop function privado.confirmar_aviso_de_apagamento(text);
drop function privado.avisar_vaga_escondida();
drop function privado.apagar_vaga_escondida_vencida();
drop function privado.vaga_escondida_segura_o_expurgo(uuid);
drop function privado.vaga_escondida_presa(uuid);
drop function privado.contestacoes_abertas_da_vaga(uuid);
drop function privado.vaga_escondida_vence_em(uuid);
drop function privado.vaga_avisada_em(uuid);
drop function privado.vaga_confirmada_em(uuid);
drop table privado.contestacao_da_vaga_escondida;
alter table privado.vaga_ocultada
  drop column aviso_de_apagamento_em,
  drop column apagado_em,
  drop column endereco_apagado_em,
  drop column endereco_no_problema;
commit;
