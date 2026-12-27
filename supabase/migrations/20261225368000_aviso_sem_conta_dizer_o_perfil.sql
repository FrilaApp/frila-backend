-- Aviso de quem não tem conta, parte 4.
--   * Quando o aviso não diz de quem é o conteúdo, a equipe diz o perfil depois que a pessoa responde. Sem o perfil no caso não há
--     o que retirar. O comando não esconde e não manda e-mail.
--   * A decisão de vários avisos só se junta quando o conteúdo foi achado: o mesmo nome digitado pode ser outro caso.
--   * O pedido do dado não sai no caso separado, nem duas vezes no dia.
--   * A equipe é avisada quando o teto de recibos por hora enche.

alter table privado.aviso_sem_conta
  add column perfil_dito_em     timestamptz,
  add column perfil_dito_por    uuid,
  add column perfil_dito_motivo text;
comment on column privado.aviso_sem_conta.perfil_dito_por is 'Quem da equipe disse o perfil do caso, depois do aviso. Com quando e por quê.';

create function privado.operacao_dizer_o_perfil(ocorrencia_id uuid, usuario_id uuid, estabelecimento_id uuid, operador_id uuid, motivo text,
                                                conteudo text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id       uuid := ocorrencia_id;
  v_usuario  uuid := usuario_id;
  v_casa     uuid := estabelecimento_id;
  v_op       uuid := operador_id;
  v_motivo   text := nullif(btrim(motivo), '');
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_conteudo text;
  v_antes    text := coalesce(current_setting('privado.retencao', true), '');
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_motivo is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  if num_nonnulls(v_usuario, v_casa) <> 1 then
    perform public.erro(422, 'campo_invalido', 'usuario_id');
  end if;
  -- Presa: duas pessoas da equipe ao mesmo tempo não dizem dois perfis.
  select * into v_o from public.ocorrencia o where o.id = v_id for no key update;
  if not exists (select 1 from privado.aviso_sem_conta s where s.ocorrencia_id = v_id) then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if v_o.resolvido_em is not null then
    perform public.erro(409, 'denuncia_encerrada');
  end if;
  if privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_separado');
  end if;
  if v_o.usuario_id is not null or v_o.estabelecimento_id is not null then
    perform public.erro(409, 'caso_ja_tem_perfil');
  end if;
  if v_usuario is not null and not exists (select 1 from public.profissional p where p.usuario_id = v_usuario) then
    perform public.erro(404, 'nao_encontrado', 'usuario_id');
  end if;
  if v_casa is not null and not exists (select 1 from public.estabelecimento e where e.id = v_casa) then
    perform public.erro(404, 'nao_encontrado', 'estabelecimento_id');
  end if;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  if v_d.vaga_id is not null and not exists (select 1 from public.vaga v where v.id = v_d.vaga_id and v.estabelecimento_id = v_casa) then
    perform public.erro(422, 'campo_invalido', 'estabelecimento_id');
  end if;
  -- Quem avisou nem sempre diz o que é: aí a equipe diz junto, e só aí.
  v_conteudo := nullif(v_d.conteudo, 'nenhum');
  if v_conteudo is null then
    v_conteudo := operacao_dizer_o_perfil.conteudo;
    if v_conteudo is null or v_conteudo not in ('foto_perfil', 'texto_perfil') then
      perform public.erro(422, 'campo_invalido', 'conteudo');
    end if;
  elsif operacao_dizer_o_perfil.conteudo is not null then
    perform public.erro(422, 'campo_invalido', 'conteudo');
  end if;
  if v_conteudo = 'texto_perfil' and v_usuario is null then
    perform public.erro(422, 'campo_invalido', 'estabelecimento_id');
  end if;

  perform set_config('privado.retencao', 'on', true);
  update public.ocorrencia o set usuario_id = v_usuario, estabelecimento_id = v_casa where o.id = v_id;
  perform set_config('privado.retencao', v_antes, true);
  -- De novo, agora contra o perfil dito: quem tem relação com ele não mexe no caso, e nada fica gravado.
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  update privado.denuncia_detalhe d set conteudo = v_conteudo where d.ocorrencia_id = v_id;
  update privado.aviso_sem_conta s
     set identidade = coalesce(privado.identidade_da_peca(v_conteudo, v_usuario, v_casa, v_d.vaga_id, null),
                               '?|' || coalesce(v_usuario, v_casa)::text || '|' || v_conteudo),
         perfil_dito_em = privado.agora(), perfil_dito_por = v_op, perfil_dito_motivo = v_motivo
   where s.ocorrencia_id = v_id;
  return jsonb_build_object('ocorrencia_id', v_id, 'conteudo', v_conteudo);
end $$;
revoke execute on function privado.operacao_dizer_o_perfil(uuid, uuid, uuid, uuid, text, text) from public, anon, authenticated;
grant  execute on function privado.operacao_dizer_o_perfil(uuid, uuid, uuid, uuid, text, text) to service_role;

-- O pedido do dado: nunca no caso separado, e um por dia.
create or replace function privado.operacao_pedir_dado_do_aviso(ocorrencia_id uuid, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id   uuid := ocorrencia_id;
  v_op   uuid := operador_id;
  v_hoje date := (privado.agora() at time zone 'America/Sao_Paulo')::date;
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if privado.denuncia_separada(v_id) then
    perform public.erro(409, 'caso_separado');
  end if;
  update privado.aviso_sem_conta s set dado_pedido_em = privado.agora(), dado_pedido_por = v_op
   where s.ocorrencia_id = v_id and s.email is not null
     and (s.dado_pedido_em is null or (s.dado_pedido_em at time zone 'America/Sao_Paulo')::date < v_hoje)
     and exists (select 1 from public.ocorrencia o where o.id = v_id and o.resolvido_em is null);
  if not found then
    if exists (select 1 from privado.aviso_sem_conta s
                where s.ocorrencia_id = v_id and (s.dado_pedido_em at time zone 'America/Sao_Paulo')::date = v_hoje) then
      perform public.erro(409, 'dado_ja_pedido_hoje');
    end if;
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  update privado.denuncia_detalhe d set informacao_pedida_em = coalesce(d.informacao_pedida_em, privado.agora())
   where d.ocorrencia_id = v_id;
  perform pgmq.send('email', jsonb_build_object('tipo', 'pedido_de_dado', 'ocorrencia_id', v_id));
  return jsonb_build_object('ocorrencia_id', v_id, 'pedido', true);
end $$;

create function privado.avisar_teto_de_recibos()
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_n    integer;
  v_teto integer;
begin
  select coalesce((select l.recibos_por_hora from privado.aviso_sem_conta_limite l), 30) into v_teto;
  select count(*) into v_n from privado.aviso_sem_conta s where s.recibo and s.criado_em > privado.agora() - interval '1 hour';
  if v_teto > 0 and v_n >= v_teto then
    perform privado.emitir_alerta('aviso_recibos_no_teto', v_n);
  end if;
end $$;
revoke execute on function privado.avisar_teto_de_recibos() from public, anon, authenticated;

-- Três trocas pontuais nas funções que estão no ar, cada uma conferida: se o texto não for o esperado, a migração para.
do $troca$
declare
  t record;
  v_def text;
begin
  for t in select * from (values
    ('privado.notificar_conteudo(jsonb,text)', E'perform set_config(''lock_timeout'', v_espera, true);\n\n  return privado.recibo_do_aviso(v_id);',
     E'perform set_config(''lock_timeout'', v_espera, true);\n  perform privado.avisar_teto_de_recibos();\n\n  return privado.recibo_do_aviso(v_id);'),
    ('privado.dados_do_email_da_decisao(text,uuid)', 'on s.identidade = eu.identidade and ',
     'on s.identidade = eu.identidade and eu.identidade not like ''?|%'' and '),
    ('privado.expurgar_avisos_sem_conta(integer)', 'set nome = null,', 'set perfil_dito_motivo = null, nome = null,')
  ) v (funcao, antes, depois)
  loop
    v_def := pg_get_functiondef(t.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, t.antes, '')) <> length(t.antes) then
      raise exception '% não está como se esperava', t.funcao;
    end if;
    execute replace(v_def, t.antes, t.depois);
  end loop;
end $troca$;
