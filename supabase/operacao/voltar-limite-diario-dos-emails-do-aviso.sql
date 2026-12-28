-- Volta de 20261225388600 (o limite diário dos e-mails do aviso sem conta). Rode antes de voltar a 20261225388000 ou o alerta que toca.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-limite-diario-dos-emails-do-aviso.sql
--
-- Para só afrouxar, sem voltar nada: privado.mudar_limite_dos_emails_do_aviso com valores maiores.
-- Desliga a denúncia urgente antes. Perdem-se os quatro valores (ficam no histórico) e a conta de cada dia. Nenhum aviso muda.
-- As versões novas da enviar-email e da tocar-alerta servem ao banco de antes: não precisam voltar.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

select privado.mudar_denuncia_urgente(false, 'volta do limite diário dos e-mails') from privado.denuncia_urgente_chave where ligada;

-- Os mesmos trechos da migração, ao contrário.
do $volta$
declare
  f     record;
  t     record;
  v_def text;
begin
  for f in select * from (values
    ('privado.alertar_aviso(uuid)', array[
      ['< coalesce(v_l.vitimas_por_hora, 20) then' || E'\n        v_proprio := true;\n        v_dela := true;',
       '< coalesce(v_l.vitimas_por_hora, 20) then' || E'\n        -- Dois e-mails: o do caso e o do alerta. Sem lugar no dia, vai no junto.\n'
         || E'        v_proprio := privado.gastar_email_do_aviso(case when v_s.conteudo = ''nenhum'' then 1 else 2 end, v_l.emails_vitima);\n'
         || E'        v_dela := v_proprio;\n        v_passou := not v_proprio;'],
      ['< coalesce(v_l.proprios_por_hora, 5) then' || E'\n      v_proprio := true;',
       '< coalesce(v_l.proprios_por_hora, 5) then' || E'\n      v_proprio := privado.gastar_email_do_aviso(case when v_s.conteudo = ''nenhum'' then 1 else 2 end,\n'
         || E'                     case when v_vitima or v_d.parece_menor is not distinct from ''sim'' then v_l.emails_vitima else v_l.emails_comum end);'],
      ['perform privado.emitir_alerta(''avisos_de_vitimas'', jsonb_build_object(',
       'perform privado.alertar_no_limite(''avisos_de_vitimas'', jsonb_build_object(''protocolos'', v_quais, '],
      ['''DD/MM HH24:MI'')));' || E'\n    exception', '''DD/MM HH24:MI'')), v_l.emails_vitima);' || E'\n    exception'],
      ['(select min(privado.denuncia_decidir_ate(a.id)) from abertas a where a.ordem <= 20)' || E'\n      into v_n, v_criancas, v_ate;',
       '(select min(privado.denuncia_decidir_ate(a.id)) from abertas a where a.ordem <= 20),' || E'\n'
         || E'           (select jsonb_agg(left(replace(a.id::text, ''-'', ''''), 8) order by a.criada_em) from abertas a)\n      into v_n, v_criancas, v_ate, v_quais;'],
      ['  v_criancas integer;' || E'\nbegin', '  v_criancas integer;' || E'\n  v_quais    jsonb;\nbegin']]),
    ('privado.vigiar_avisos_sem_conta()', array[
      ['privado.emitir_alerta(''avisos_sem_conta'', jsonb_build_object(', 'privado.alertar_da_reserva(''avisos_sem_conta'', jsonb_build_object(''protocolos'', v_quais, '],
      ['count(*) filter (where not c.recibo)' || E'\n    into v_total, v_no_ar, v_delas, v_novos, v_ate, v_criancas, v_sem_recibo',
       'count(*) filter (where not c.recibo),' || E'\n         jsonb_agg(left(replace(c.id::text, ''-'', ''''), 8) order by c.criada_em) filter (where c.vitima or c.crianca)'
         || E'\n    into v_total, v_no_ar, v_delas, v_novos, v_ate, v_criancas, v_sem_recibo, v_quais'],
      ['from (select o.criada_em,', 'from (select o.id, o.criada_em,'],
      ['  v_ate    timestamptz;' || E'\nbegin', '  v_ate    timestamptz;' || E'\n  v_quais  jsonb;\nbegin']]),
    ('privado.avisar_teto_de_recibos()', array[
      ['privado.emitir_alerta(''aviso_recibos_no_teto'', v_n)',
       'privado.alertar_no_limite(''aviso_recibos_no_teto'', jsonb_build_object(''valor'', v_n), (select l.emails_comum from privado.aviso_sem_conta_limite l))']]),
    ('privado.notificar_conteudo(jsonb,text)', array[
      ['privado.emitir_alerta(''aviso_possivel_defeito_na_pagina'', v_seguidos)',
       'privado.alertar_no_limite(''aviso_possivel_defeito_na_pagina'', jsonb_build_object(''valor'', v_seguidos), (select l.emails_comum from privado.aviso_sem_conta_limite l))'],
      ['privado.emitir_alerta(''denuncias_urgentes_em_volume'', v_hoje)',
       'privado.alertar_no_limite(''denuncias_urgentes_em_volume'', jsonb_build_object(''valor'', v_hoje), (select l.emails_comum from privado.aviso_sem_conta_limite l))'],
      -- O e-mail a quem publicou sai sempre, e entra na conta: só o aviso que escondeu o manda.
      ['  perform privado.alertar_aviso(v_id);' || E'\n',
       '  perform privado.alertar_aviso(v_id);' || E'\n  if exists (select 1 from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id\n'
         || E'              where d.ocorrencia_id = v_id and not e.original ? ''ja_escondido''\n'
         || E'                and not exists (select 1 from privado.denuncia_detalhe x where x.escondido_id = e.id and x.ocorrencia_id <> v_id)) then\n'
         || E'    perform privado.gastar_email_do_aviso(1, null);\n  end if;\n'],
      ['    update privado.aviso_sem_conta s set recibo = privado.cabe_o_recibo(v_id) where s.ocorrencia_id = v_id;',
       '    if privado.cabe_o_recibo(v_id) then' || E'\n      update privado.aviso_sem_conta s\n'
         || E'         set recibo = privado.gastar_email_do_aviso(1, (select l.emails_recibo from privado.aviso_sem_conta_limite l))\n       where s.ocorrencia_id = v_id;\n    end if;']]),
    ('privado.tocar()', array[
      ['update privado.toque t set pedido = null, resultado = ''bloqueado'' where t.unico;',
       'update privado.toque t set pedido = null, resultado = ''bloqueado'' where t.unico;' || E'\n        perform privado.avisar_toque_parado(v_est.falhas, ''chave'');'],
      ['perform privado.emitir_alerta(''toque_falhou'', v_est.falhas::numeric);', 'perform privado.avisar_toque_parado(v_est.falhas, null);'],
      ['update privado.toque t set tocado_em = v_agora, resultado = ''bloqueado'' where t.unico;',
       'update privado.toque t set tocado_em = v_agora, resultado = ''bloqueado'' where t.unico;' || E'\n    perform privado.avisar_toque_parado(v_est.falhas,\n'
         || E'      case when v_est.canal is null then ''canal'' when not exists (select 1 from privado.toque_destino) then ''destinatario'' else ''endereco'' end);']]),
    ('privado.condicoes_da_denuncia_urgente()', array[
      ['             ''rode privado.mudar_limite_do_recibo com os valores combinados'', false' || E'\n      union all\n',
       '             ''rode privado.mudar_limite_do_recibo com os valores combinados'', false' || E'\n      union all\n'
         || E'      select ''sem_conta'', exists (select 1 from privado.aviso_sem_conta_limite l\n'
         || E'                                   where num_nulls(l.emails_recibo, l.emails_comum, l.emails_vitima, l.emails_horas) = 0),\n'
         || E'             ''o limite diário dos e-mails do aviso de quem não tem conta não está gravado'',\n'
         || E'             ''rode privado.mudar_limite_dos_emails_do_aviso com os valores combinados'', false\n      union all\n'
         || E'      select ''toque'', exists (select 1 from privado.toque t where t.canal is not null),\n'
         || E'             ''o alerta que toca está sem canal'', ''grave privado.toque.canal (supabase/operacao/equipe-frila.md)'', false\n      union all\n'
         || E'      select ''toque'', exists (select 1 from privado.toque_destino),\n'
         || E'             ''o alerta que toca está sem destinatário'', ''grave privado.toque_destino (supabase/operacao/equipe-frila.md)'', false\n      union all\n'
         || E'      select ''toque'', (select d.cumprida_em > privado.agora() - interval ''24 hours'' from privado.denuncia_urgente_condicao d where d.codigo = ''toque''),\n'
         || E'             ''a função tocar-alerta não confirmou a chave do Slack nas últimas 24 horas'',\n'
         || E'             ''publique a tocar-alerta, rode select privado.conferir_toque(); e espere 1 minuto'', true\n      union all\n']])
  ) v (funcao, trechos)
  loop
    v_def := pg_get_functiondef(f.funcao::regprocedure);
    for t in select f.trechos[i][1] as antes, f.trechos[i][2] as depois from generate_subscripts(f.trechos, 1) i loop
      if length(v_def) - length(replace(v_def, t.depois, '')) <> length(t.depois) then
        raise exception '% mudou: confira o que tirar: "%"', f.funcao, left(t.depois, 80);
      end if;
      v_def := replace(v_def, t.depois, t.antes);
    end loop;
    execute v_def;
  end loop;
end $volta$;

delete from privado.denuncia_urgente_condicao where codigo = 'toque';
drop function privado.avisar_toque_parado(integer, text), privado.conferir_toque(), privado.confirmar_toque(), privado.alertar_da_reserva(text, jsonb),
  privado.alertar_no_limite(text, jsonb, integer), privado.gastar_email_do_aviso(integer, integer),
  privado.mudar_limite_dos_emails_do_aviso(integer, integer, integer, integer, uuid, text);
drop table privado.aviso_sem_conta_gasto;
alter table privado.aviso_sem_conta_limite drop constraint aviso_limite_emails, drop column emails_recibo, drop column emails_comum, drop column emails_vitima,
  drop column emails_horas;
