-- Volta de 20261225436000_prazo_da_resposta_sobre_a_vaga.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- Roda antes da volta da 20261225429000. A rotina que apaga sai sempre. Sem nenhuma anotação ligada, desfaz tudo. Com
-- alguma, a ligação, a classe e o prazo ficam, para o que já foi anotado continuar saindo no prazo. O que a rotina já
-- apagou não volta. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';

do $volta$
declare
  r        record;
  v_funcao text;
  v_def    text;
  v_guarda boolean := exists (select 1 from privado.ocorrencia_de_resposta);
begin
  for r in select * from (values
    ('privado.operacao_responder_sobre_a_vaga',
     $b$returning id into v_oc;
  insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id) values (v_oc, p_vaga);$b$,
     $a$returning id into v_oc;$a$),
    ('privado.operacao_marcar_endereco_da_vaga',
     $b$returning id into v_oc;
  insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id) values (v_oc, v_id);$b$,
     $a$returning id into v_oc;$a$),
    ('privado.prazo_da_ocorrencia',
     $b$classe := case when o.resultado = 'Endereço conferido pela Equipe Frila na vaga escondida.'
                       or exists (select 1 from privado.ocorrencia_de_resposta x where x.ocorrencia_id = o.id)
                     then 'resposta_sobre_a_vaga' else privado.ato_da_equipe(o.motivo, o.resultado) end;$b$,
     $a$classe := privado.ato_da_equipe(o.motivo, o.resultado);$a$),
    ('privado.prazo_da_ocorrencia',
     $b$if greatest(o.criada_em, v_turno) + interval '5 years' <= privado.agora()
         and exists (select 1 from privado.ocorrencia_de_resposta x
                      where x.ocorrencia_id = o.id and privado.vaga_com_resposta_presa(x.vaga_id)) then
        espera := 'vaga_presa';
      elsif exists (select 1 from privado.ocorrencia_de_resposta x
                     where x.ocorrencia_id = o.id and privado.vaga_com_endereco_ou_nome(x.vaga_id)) then
        espera := 'dado_na_vaga';
      elsif classe is null then$b$,
     $a$if classe is null then$a$),
    ('privado.vagas_sem_resposta',
     $b$and privado.vaga_com_dado_guardado(v.id)
     and privado.vaga_com_endereco_ou_nome(v.id)$b$,
     $a$and privado.vaga_com_dado_guardado(v.id)$a$),
    ('privado.executar_retencao_diaria',
     $b$'privado.apagar_ocorrencias_vencidas(500)'],
    ['respostas_sobre_a_vaga_vencidas',  'privado.apagar_respostas_sobre_a_vaga_vencidas()'],$b$,
     $a$'privado.apagar_ocorrencias_vencidas(500)'],$a$)
  ) x (funcao, antes, depois) loop
    continue when v_guarda and r.funcao not in ('privado.vagas_sem_resposta', 'privado.executar_retencao_diaria');
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regproc::oid);
    end if;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'prazo_da_resposta: o trecho esperado não está como se esperava em %', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;

  drop function privado.apagar_respostas_sobre_a_vaga_vencidas();
  if v_guarda then
    raise notice 'Há anotação ligada a vaga: a ligação, a classe e o prazo ficaram.';
  else
    drop function privado.vaga_com_endereco_ou_nome(uuid), privado.vaga_com_resposta_presa(uuid);
    drop table privado.ocorrencia_de_resposta;
  end if;
end $volta$;
