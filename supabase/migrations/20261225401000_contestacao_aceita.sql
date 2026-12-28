-- 20261225401000_contestacao_aceita.sql
--
-- A reanálise da contestação concluiu que houve violação. A decisão passa a ser retirar; o guardado fica 6 meses contados
-- dela, com alerta à equipe 7 dias antes; quem publicou recebe a decisão nova por e-mail, que tem marca de envio própria; e
-- quem decide lê o e-mail e confirma, porque não há comando para desfazer.
--
-- Publique a função enviar-email antes de usar o comando. Volta: supabase/operacao/voltar-contestacao-aceita.sql.

alter table privado.conteudo_escondido
  add column reanalise_em                timestamptz,
  add column email_reanalise_em          timestamptz,
  add column email_reanalise_reservado_ate timestamptz;

comment on column privado.conteudo_escondido.email_reanalise_em is
  'Envio do e-mail da decisão da reanálise. Separado de email_decisao_em: a confirmação de um envio anterior ainda em curso não a marca.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita'));

-- A violação confirmada na reanálise leva o prazo das retiradas.
create function privado.vence_o_original(p_decisao text, p_decidido_em timestamptz)
returns timestamptz language sql stable set search_path to '' as $$
  select p_decidido_em + case when p_decisao = 'retirar' then interval '6 months' else privado.prazo_do_original() end
$$;

-- Devolvido e depois validado como crime: o caso separado não segura mais o arquivo, tenha a decisão ficado "manter" ou virado
-- "retirar" na reanálise. A retirada comum, sem devolução, segue a regra dela.
create or replace function privado.mantido_validado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.original_validado(p_escondido) and not privado.pendencia_no_registro(p_escondido)
     and exists (select 1 from privado.conteudo_escondido e where e.id = p_escondido and e.devolvido_em is not null)
$$;

create function privado.dados_do_email_da_reanalise(p_escondido uuid)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_e     privado.conteudo_escondido%rowtype;
  v_email text;
begin
  select * into v_e from privado.conteudo_escondido e where e.id = p_escondido;
  -- O e-mail do nome vai à mão, como em toda decisão sobre ele.
  if not found or v_e.reanalise_em is null or v_e.email_reanalise_em is not null or v_e.decisao is distinct from 'retirar'
     or v_e.conteudo = 'nome' or privado.conteudo_separado(v_e.id) then
    return null;
  end if;
  select u.email::text into v_email from public.usuario u where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia);
  if v_email is null then
    return null;
  end if;
  return jsonb_build_object('modelo', 'retirado', 'para', v_email, 'conteudo', v_e.conteudo, 'regra', v_e.regra_aplicada,
    'motivo', v_e.decisao_motivo,
    'inicio_em', (select v.inicio_em from public.vaga v where v_e.conteudo = 'texto_vaga' and v.id = v_e.referencia));
end $$;

-- Quem vai mandar reserva o pedido: enquanto a reserva vale, outra leitura espera. Dura menos que a invisibilidade da fila,
-- para a tentativa seguinte de um envio que falhou encontrar o pedido livre.
create function privado.reservar_email_da_reanalise(p_escondido uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_dados     jsonb;
  v_reservado timestamptz;
begin
  select e.email_reanalise_reservado_ate into v_reservado from privado.conteudo_escondido e where e.id = p_escondido for no key update;
  v_dados := privado.dados_do_email_da_reanalise(p_escondido);
  if v_dados is null then
    return null;
  end if;
  if v_reservado > privado.agora() then
    return jsonb_build_object('aguardar', true);
  end if;
  update privado.conteudo_escondido e set email_reanalise_reservado_ate = privado.agora() + interval '50 seconds' where e.id = p_escondido;
  return v_dados;
end $$;

create function privado.aceitar_contestacao(p_ocorrencia uuid, p_regra text, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_regra  text := btrim(p_regra);
  v_motivo text;
  v_e      privado.conteudo_escondido%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
  if v_regra is null or v_regra not in ('ofensa', 'discriminacao', 'conteudo_intimo', 'violencia', 'contato', 'golpe', 'dado_de_terceiro') then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array[p_ocorrencia]);
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  if v_e.id is null or v_e.decisao is distinct from 'manter'
     or v_e.nao_voltou is null and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then
    perform public.erro(409, 'sem_retirada_para_contestar');
  end if;
  if privado.conteudo_separado(v_e.id)
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  if not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  -- A decisão anterior não tem mais o que mandar: um pedido dela ainda na fila se arquiva.
  update privado.conteudo_escondido c
     set decisao = 'retirar', regra_aplicada = v_regra, decisao_motivo = v_motivo, decidido_em = privado.agora(), decidido_por = p_operador,
         motivo_publico = false, email_decisao_em = coalesce(c.email_decisao_em, privado.agora()), aviso_de_apagamento_em = null,
         reanalise_em = privado.agora(), email_reanalise_em = null, email_reanalise_reservado_ate = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  update privado.contestacao_da_retirada c set respondida_em = privado.agora(), respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  if v_e.conteudo <> 'nome' then
    perform pgmq.send('email', jsonb_build_object('tipo', 'decisao_reanalise', 'escondido_id', v_e.id));
  end if;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'contestacao_aceita', v_motivo);
  return jsonb_build_object('ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'decisao', 'retirar', 'regra', v_regra,
           'guardado_ate_pelo_menos', privado.agora() + interval '6 months', 'email_a_mao', v_e.conteudo = 'nome');
end $$;

-- Sem o código da prévia, faz, mostra o que sairia e desfaz.
create function privado.operacao_aceitar_contestacao(ocorrencia_id uuid, regra text, motivo text, operador_id uuid, confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.aceitar_contestacao(operacao_aceitar_contestacao.ocorrencia_id, operacao_aceitar_contestacao.regra,
                                       operacao_aceitar_contestacao.motivo, operacao_aceitar_contestacao.operador_id);
    v_r := v_r || jsonb_build_object('emails', coalesce(
      (select jsonb_build_array(d.dados || jsonb_build_object('lado', 'quem_publicou'))
         from (select privado.dados_do_email_da_reanalise((v_r ->> 'escondido_id')::uuid) as dados) d where d.dados is not null), '[]'));
    v_codigo := left(md5((v_r - 'guardado_ate_pelo_menos')::text), 8);
    if operacao_aceitar_contestacao.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

revoke all on function privado.vence_o_original(text, timestamptz), privado.dados_do_email_da_reanalise(uuid),
  privado.reservar_email_da_reanalise(uuid), privado.aceitar_contestacao(uuid, text, text, uuid),
  privado.operacao_aceitar_contestacao(uuid, text, text, uuid, text) from public, anon, authenticated;
grant execute on function privado.operacao_aceitar_contestacao(uuid, text, text, uuid, text) to service_role;

-- A função do e-mail agora pode reservar, e reservar grava.
alter function privado.dados_do_email_da_decisao(text, uuid) volatile;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$if p_tipo = 'ma_fe' then$a$,
     $b$if p_tipo = 'decisao_reanalise' then
    return privado.reservar_email_da_reanalise(p_id);
  end if;
  if p_tipo = 'ma_fe' then$b$),
    ('privado.registrar_email_da_decisao(text,uuid)',
     $a$when 'pedido_de_dado' then null;$a$,
     $b$when 'pedido_de_dado' then null;
    when 'decisao_reanalise' then update privado.conteudo_escondido e set email_reanalise_em = coalesce(e.email_reanalise_em, privado.agora()) where e.id = p_id;$b$),
    -- O prazo passa a depender da decisão, e a retirada espera o alerta de 7 dias.
    ('privado.apagar_conteudo_retirado_vencido()',
     'continue when not privado.original_validado(e.id) and e.decidido_em > privado.agora() - privado.prazo_do_original();',
     $b$continue when not privado.original_validado(e.id)
      and not (privado.vence_o_original(e.decisao, e.decidido_em) <= privado.agora()
               and (e.decisao = 'manter' or coalesce(e.aviso_de_apagamento_em <= privado.agora() - interval '7 days', false)));$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     'and (privado.original_validado(c.id) or c.decidido_em <= privado.agora() - privado.prazo_do_original())',
     $b$and (privado.original_validado(c.id)
                   or privado.vence_o_original(c.decisao, c.decidido_em) <= privado.agora()
                      and (c.decisao = 'manter' or c.aviso_de_apagamento_em <= privado.agora() - interval '7 days'))$b$),
    ('privado.operacao_ler_original(uuid,text,uuid)',
     'v_e.decidido_em + privado.prazo_do_original(),',
     'privado.vence_o_original(v_e.decisao, v_e.decidido_em),'),
    -- A foto de motivo urgente aceita na reanálise, e depois validada, não fica presa.
    ('privado.foto_guardada_por_decisao(uuid)',
     'and not privado.conteudo_validado(e.id))',
     'and not privado.conteudo_validado(e.id) and not privado.mantido_validado(e.id))'),
    ('privado.vigiar_contestacoes()',
     'return v_total;',
     $b$for v_c in
    select e.id, 'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo
      from privado.conteudo_escondido e
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = e.id order by o.criada_em, o.id limit 1) p on true
     where e.decisao = 'retirar' and e.devolvido_em is not null and e.aviso_de_apagamento_em is null
       and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')
       and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'
     for no key update of e skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'contestacao_aceita: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
