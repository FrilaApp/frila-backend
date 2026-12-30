-- Limite diário dos e-mails do aviso sem conta, com reserva para falha do alerta.
--   * Recibo, alerta próprio e alerta das vítimas só saem enquanto couberem no limite do dia, que vira à meia-noite UTC. Conta cada
--     destinatário. O recibo para primeiro, depois o alerta comum, e por último o da vítima e o do caso
--     de criança.
--   * O que não coube vai no e-mail junto, que traz o protocolo de cada vítima e de cada caso de criança. Ele e o "alerta parado" ficam fora
--     do limite: saem no máximo uma vez por intervalo. O alerta que toca não muda.
--   * O alerta que toca sem canal, sem destinatário ou sem chave passa a avisar por e-mail, e vira condição para ligar a denúncia urgente.
--   * Os valores são gravados na operação (privado.mudar_limite_dos_emails_do_aviso), com histórico. Sem eles, os e-mails saem como antes, e a
--     denúncia urgente não liga.
-- Volta: supabase/operacao/voltar-limite-diario-dos-emails-do-aviso.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O limite e o gasto ─────────────────────────────────────────────────────

alter table privado.aviso_sem_conta_limite
  add column emails_recibo integer,
  add column emails_comum  integer,
  add column emails_vitima integer,
  add column emails_horas  integer,
  add constraint aviso_limite_emails check (emails_recibo > 0 and emails_comum >= emails_recibo and emails_vitima >= emails_comum
                                            and emails_horas between 1 and 24);
comment on column privado.aviso_sem_conta_limite.emails_recibo is 'O recibo sai enquanto o gasto do dia, com ele, não passar daqui.';
comment on column privado.aviso_sem_conta_limite.emails_comum is 'O mesmo, para o alerta próprio dos outros avisos.';
comment on column privado.aviso_sem_conta_limite.emails_vitima is 'O mesmo, para o alerta da vítima, de quem a representa e do caso de criança, avise quem avisar.';
comment on column privado.aviso_sem_conta_limite.emails_horas is 'De quantas em quantas horas saem, no máximo, o e-mail junto e o do alerta parado.';

create table privado.aviso_sem_conta_gasto (
  dia    date primary key,
  emails integer not null
);
alter table privado.aviso_sem_conta_gasto enable row level security;
revoke all on privado.aviso_sem_conta_gasto from public, anon, authenticated, service_role;
comment on table privado.aviso_sem_conta_gasto is
  'Quantos e-mails o aviso sem conta pôs na fila em cada dia UTC, um por destinatário. Só privado.gastar_email_do_aviso grava.';

create function privado.mudar_limite_dos_emails_do_aviso(p_recibo integer, p_comum integer, p_vitima integer, p_horas integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.aviso_sem_conta_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if num_nulls(p_recibo, p_comum, p_vitima, p_horas) > 0 then
    perform public.erro(422, 'campo_obrigatorio', 'limite');
  end if;
  update privado.aviso_sem_conta_limite
     set emails_recibo = p_recibo, emails_comum = p_comum, emails_vitima = p_vitima, emails_horas = p_horas,
         operador_id = p_operador, motivo = btrim(p_motivo), mudado_em = privado.agora()
   returning * into v_linha;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'limite');
  end if;
  insert into privado.aviso_sem_conta_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;

-- Põe na conta e diz se coube. Um por vez, na mesma fila do recibo, que é sempre a última trava de quem avisa: dois no último lugar não
-- passam os dois. Se a fila demorar, não coube. Perto da virada o e-mail pode sair no dia seguinte, e conta nos dois.
create function privado.gastar_email_do_aviso(p_quantos integer, p_ate integer)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '1s' as $$
declare
  v_dias date[] := array[(privado.agora() at time zone 'UTC')::date, ((privado.agora() + interval '10 minutes') at time zone 'UTC')::date];
begin
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
  if p_quantos + coalesce((select max(g.emails) from privado.aviso_sem_conta_gasto g where g.dia = any (v_dias)), 0) > p_ate then
    return false;
  end if;
  insert into privado.aviso_sem_conta_gasto as g (dia, emails)
  select distinct d, p_quantos from unnest(v_dias) d
  on conflict (dia) do update set emails = g.emails + excluded.emails;
  return true;
exception when lock_not_available then
  raise warning 'aviso sem conta: e-mail sem a fila';
  return false;
end $$;

-- Um alerta do aviso, dentro do limite. O que já saiu nesta hora não gasta.
create function privado.alertar_no_limite(p_codigo text, p_detalhes jsonb, p_ate integer)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '1s' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
  if exists (select 1 from privado.alerta_emitido a where a.codigo = p_codigo and a.ultimo_em > privado.agora() - interval '1 hour')
     or privado.gastar_email_do_aviso(1, p_ate) then
    return privado.emitir_alerta(p_codigo, p_detalhes);
  end if;
  return false;
exception when lock_not_available then
  return false;
end $$;

-- O e-mail junto e o do alerta parado: fora do limite, no máximo um de cada por intervalo. Entram na conta do dia.
create function privado.alertar_da_reserva(p_codigo text, p_detalhes jsonb)
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '1s' as $$
declare
  v_desde timestamptz := privado.agora() - make_interval(hours => coalesce((select l.emails_horas from privado.aviso_sem_conta_limite l), 1));
begin
  -- Quase sempre ainda não é hora. Olha antes de entrar na fila: quem chama é a rotina, que só a largaria no fim, e um aviso que chegasse
  -- nesse meio perderia o lugar que tinha. Na fila, olha de novo: outra rodada pode ter mandado.
  if exists (select 1 from privado.alerta_emitido a where a.codigo = p_codigo and a.ultimo_em > v_desde) then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: recibo', 0));
  if exists (select 1 from privado.alerta_emitido a where a.codigo = p_codigo and a.ultimo_em > v_desde) then
    return false;
  end if;
  perform privado.gastar_email_do_aviso(1, null);
  return privado.emitir_alerta(p_codigo, p_detalhes);
exception when lock_not_available then
  return false;
end $$;

-- ── 2. O alerta que toca ──────────────────────────────────────────────────────

insert into privado.denuncia_urgente_condicao (codigo, o_que) values
  ('toque', 'A função tocar-alerta tem a chave, e o Slack a aceita');

-- A tocar-alerta a chama depois de o Slack aceitar a chave. A prova vale 24 horas para ligar, e cai quando o alerta para.
create function privado.confirmar_toque()
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora() where c.codigo = 'toque'
$$;

create function privado.conferir_toque()
returns bigint language plpgsql security definer set search_path to '' as $$
declare
  v_endereco text := coalesce(
    (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'toque_function_url' limit 1),
    nullif(current_setting('frila.toque_function_url', true), ''),
    (select replace(s.decrypted_secret, '/despachar', '/tocar-alerta') from vault.decrypted_secrets s
      where s.name = 'edge_function_url' and s.decrypted_secret like '%/despachar' limit 1));
  v_segredo  text := coalesce(
    (select s.decrypted_secret from vault.decrypted_secrets s where s.name = 'agendador_secret' limit 1),
    nullif(current_setting('frila.agendador_secret', true), ''));
begin
  if v_endereco is null or v_segredo is null then
    return null;
  end if;
  return net.http_post(url => v_endereco, body => jsonb_build_object('conferir', true),
                       headers => jsonb_build_object('Content-Type', 'application/json', 'x-agendador-secret', v_segredo), timeout_milliseconds => 10000);
end $$;
comment on function privado.conferir_toque() is
  'Antes de ligar a denúncia urgente: a tocar-alerta confere a chave com o Slack, sem postar nada. Nulo: falta o endereço ou o segredo do agendador.';

-- O alerta que toca não está chegando: por e-mail, com o que falta e o protocolo de cada caso à espera.
create function privado.avisar_toque_parado(p_falhas integer, p_falta text)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  update privado.denuncia_urgente_condicao c set cumprida_em = null where c.codigo = 'toque' and c.cumprida_em is not null;
  return privado.alertar_da_reserva('toque_falhou', jsonb_build_object('valor', p_falhas, 'falta', p_falta, 'protocolos',
           (select jsonb_agg(left(replace(c.ocorrencia_id::text, '-', ''), 8) order by c.decidir_ate nulls last, c.ocorrencia_id)
              from privado.toque_casos() c where c.cala_ate is null or c.cala_ate <= privado.agora())));
end $$;

-- ── 3. Trocas pontuais ────────────────────────────────────────────────────────
-- Cada uma conferida: se o texto não for o esperado, a migração para. Os trechos de uma função entram de uma vez.

do $troca$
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
      if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
        raise exception '% não está como se esperava: "%"', f.funcao, left(t.antes, 80);
      end if;
      v_def := replace(v_def, t.antes, t.depois);
    end loop;
    execute v_def;
  end loop;
end $troca$;

revoke all on function privado.mudar_limite_dos_emails_do_aviso(integer, integer, integer, integer, uuid, text), privado.gastar_email_do_aviso(integer, integer),
  privado.alertar_no_limite(text, jsonb, integer), privado.alertar_da_reserva(text, jsonb), privado.confirmar_toque(), privado.conferir_toque(),
  privado.avisar_toque_parado(integer, text) from public, anon, authenticated, service_role;
grant execute on function privado.mudar_limite_dos_emails_do_aviso(integer, integer, integer, integer, uuid, text), privado.confirmar_toque(), privado.conferir_toque()
  to service_role;
