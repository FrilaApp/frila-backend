-- O código que impede a foto retirada de voltar é tirado por um agendamento próprio.
--   * Até aqui a fila `codigo_de_foto` só andava pelo agendamento da moderação automática. Com ele pausado, a foto escondida ficava
--     sem código. O agendamento da moderação não muda: nem o comando, nem se está ativo.
--   * `calcular_codigo_da_foto`, a cada minuto: com a chave da denúncia urgente desligada ou a fila vazia, duas leituras e mais nada.
--   * A chamada leva `{"acao": "codigo"}`. Com ela, a moderar-midia lê só esta fila e responde: não abre a fila da moderação nem a da
--     pessoa, e não chama provedor. Vale também com a moderação ligada.
--   * O que falha volta sozinho em 2 minutos, pela visibilidade da fila. Passados 15 sem código, a equipe é avisada, também no caso que
--     ainda não tem decisão. O agendamento parado é uma das condições que o vigia confere (20261225388000).
--   * É ele também que faz a limpeza de quem desligou a chave.
--
-- Publicação: a moderar-midia que conhece a ação `codigo` antes de ligar a chave. A versão anterior ignora a ação, e a condição
-- `codigo_da_foto` não se cumpre com ela.
-- Volta: supabase/operacao/voltar-agendamento-do-codigo-da-foto.sql.

select set_config('lock_timeout', '2s', true);

-- A moderar-midia a chama na ação `codigo`: prova que a versão publicada a conhece, e lê a chave.
create function privado.chave_do_codigo()
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  if not exists (select 1 from privado.reenvio_confirmacao r where r.parte = 'foto') then
    perform privado.confirmar_reenvio('foto');
  end if;
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora()
   where c.codigo = 'codigo_da_foto' and (c.cumprida_em is null or c.cumprida_em < privado.agora() - interval '10 minutes'
                                          or c.cumprida_em < (select k.mudada_em from privado.denuncia_urgente_chave k where k.unica));
  return privado.reenvio_ligado();
end $$;
comment on function privado.chave_do_codigo() is
  'A moderar-midia a chama na ação codigo: registra que respondeu e devolve se a denúncia urgente está ligada. Só o service_role executa.';

create function privado.disparar_codigo_da_foto()
returns bigint language plpgsql security definer set search_path to '' as $$
begin
  perform privado.limpar_depois_de_desligar();
  -- clock_timestamp(): o pgmq grava a visibilidade com o relógio corrente.
  if privado.reenvio_ligado() is not true or not exists (select 1 from pgmq.q_codigo_de_foto q where q.vt <= clock_timestamp()) then
    return null;
  end if;
  return privado.chamar_moderar_midia(jsonb_build_object('acao', 'codigo'), 5000);
end $$;
comment on function privado.disparar_codigo_da_foto() is
  'Chama a moderar-midia só para tirar o código das fotos escondidas, com a denúncia urgente ligada e pedido na fila. Não depende da chave da moderação automática nem mexe nela.';

create function privado.conferir_codigo_da_foto()
returns bigint language sql security definer set search_path to '' as $$
  select privado.chamar_moderar_midia(jsonb_build_object('acao', 'codigo'), 30000)
$$;
comment on function privado.conferir_codigo_da_foto() is
  'Antes de ligar a denúncia urgente: chama a moderar-midia uma vez, para ela provar que conhece a ação codigo. Com a chave desligada, não lê fila nem foto. Nulo: falta o segredo do agendador. Só o service_role executa.';

create function privado.vigiar_codigo_da_foto()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_desde timestamptz;
  v_n     integer;
begin
  select coalesce(c.mudada_em, '-infinity') into v_desde from privado.denuncia_urgente_chave c where c.unica and c.ligada;
  if not found then
    return 0;
  end if;
  select count(*) into v_n from privado.conteudo_escondido e
   where e.conteudo = 'foto_perfil' and e.devolvido_em is null and e.codigo_em is null
     and greatest(e.escondido_em, v_desde) <= privado.agora() - interval '15 minutes';
  return case when v_n > 0 and privado.emitir_alerta('codigo_da_foto_atrasado', v_n) then 1 else 0 end;
end $$;

revoke all on function privado.chave_do_codigo(), privado.disparar_codigo_da_foto(), privado.conferir_codigo_da_foto(), privado.vigiar_codigo_da_foto()
  from public, anon, authenticated, service_role;
grant execute on function privado.chave_do_codigo(), privado.conferir_codigo_da_foto() to service_role;

-- O vigia. Uma falha aqui não para o resto, e aparece como falha de execução.
do $vigia$
declare
  c_vez constant text := 'v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();';
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_vez, '')) <> length(c_vez) then
    raise exception 'verificar_saude mudou: confira onde entra o código da foto';
  end if;
  execute replace(v_def, c_vez, c_vez
    || E'\n  begin\n    v_alertas := v_alertas + privado.vigiar_codigo_da_foto();\n  exception when others then\n    perform privado.registrar_falha_execucao(''codigo_da_foto'', ''erro'');\n  end;');
end $vigia$;

select cron.schedule('calcular_codigo_da_foto', '* * * * *', 'select privado.disparar_codigo_da_foto()');
