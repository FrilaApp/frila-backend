-- 20261225404000_reanalise_desfeita.sql
--
-- A equipe volta atrás na decisão da reanálise, quando quem publicou a contestou e tinha razão. A decisão volta a ser manter:
-- a classificação sai, o bloqueio de republicar cai pelos gatilhos, o arquivo dos dados deixa de mostrar a retirada e o prazo do
-- guardado deixa de ser o de 6 meses. O que foi decidido antes fica no registro. Nada volta à tela e o comando não manda e-mail.
--
-- Volta: supabase/operacao/voltar-reanalise-desfeita.sql.

alter table privado.conteudo_escondido add column if not exists reanalises_desfeitas jsonb not null default '[]';
comment on column privado.conteudo_escondido.reanalises_desfeitas is
  'Cada decisão de reanálise desfeita: o que valia (regra, motivo, quem, quando) e quem desfez, quando e por quê.';

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro add constraint equipe_registro_acao
  check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto', 'contestacao', 'contestacao_respondida', 'ver_original', 'contestacao_aceita',
                  'reanalise_desfeita'));

-- ── Os três pontos que podem mudar sozinhos ──────────────────────────────────

-- Quem pode julgar a contestação de uma reanálise: pessoa da equipe sem relação com o caso, como no comando da reanálise.
create function privado.exigir_quem_julga_a_reanalise(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
end $$;

-- O que acontece com o guardado depois de desfeita: segue a regra das decisões "manter", contada desta. Devolve a partir de quando sai.
create function privado.original_apos_desfazer(p_escondido uuid)
returns timestamptz language plpgsql security definer set search_path to '' as $$
begin
  if privado.conteudo_ja_apagado(p_escondido) then
    return null;
  end if;
  return (select privado.vence_o_original(e.decisao, e.decidido_em) from privado.conteudo_escondido e where e.id = p_escondido);
end $$;

-- Os e-mails que o comando manda. Nenhum: a equipe avisa à mão.
create function privado.avisar_reanalise_desfeita(p_escondido uuid)
returns jsonb language sql security definer set search_path to '' as $$
  select '[]'::jsonb
$$;

-- ── O comando ────────────────────────────────────────────────────────────────

create function privado.desfazer_reanalise(p_ocorrencia uuid, p_motivo text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_motivo text;
  v_e      privado.conteudo_escondido%rowtype;
  v_agora  timestamptz := privado.agora();
  v_tem    boolean;
begin
  perform privado.exigir_quem_julga_a_reanalise(p_operador, p_ocorrencia);
  v_motivo := privado.conferir_motivo_da_decisao(p_motivo, array[p_ocorrencia]);
  -- A linha fica presa: dois ao mesmo tempo, o segundo lê o que o primeiro gravou.
  select e.* into v_e from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
   where d.ocorrencia_id = p_ocorrencia for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = p_ocorrencia::text
     order by e.escondido_em desc limit 1 for no key update;
  end if;
  if v_e.id is null or v_e.reanalise_em is null or v_e.decisao is distinct from 'retirar' then
    perform public.erro(409, 'sem_reanalise_para_desfazer');
  end if;
  if privado.conteudo_separado(v_e.id) or v_e.classificacao = 'crianca'
     or exists (select 1 from privado.denuncia_detalhe d join privado.guarda_menor g on g.ocorrencia_id = d.ocorrencia_id
                 where d.escondido_id = v_e.id and g.marca in ('indicio', 'sem_indicio')) then
    perform public.erro(409, 'caso_separado');
  end if;
  if privado.conteudo_validado(v_e.id) or privado.original_validado(v_e.id) then
    perform public.erro(409, 'conteudo_validado');
  end if;
  -- Sem o original não há como marcar a contestação: aí ela não é pedida.
  v_tem := not privado.conteudo_ja_apagado(v_e.id);
  if v_tem and not privado.contestacao_pendente(v_e.id) then
    perform public.erro(409, 'sem_contestacao_aberta');
  end if;
  -- O e-mail da reanálise está saindo agora: depois dele, para os dois avisos não se cruzarem.
  if v_e.email_reanalise_em is null and v_e.email_reanalise_reservado_ate > v_agora then
    perform public.erro(409, 'aguarde_o_envio');
  end if;

  -- A classificação gravada só se troca como correção.
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  update privado.conteudo_escondido c
     set reanalises_desfeitas = c.reanalises_desfeitas || jsonb_build_object(
           'regra', c.regra_aplicada, 'motivo', c.decisao_motivo, 'decidido_em', c.decidido_em, 'decidido_por', c.decidido_por,
           'classificacao', c.classificacao, 'classificada_por', c.classificada_por, 'reanalise_em', c.reanalise_em,
           'email_reanalise_em', c.email_reanalise_em, 'desfeita_em', v_agora, 'desfeita_por', p_operador, 'porque', v_motivo),
         decisao = 'manter', regra_aplicada = null, decisao_motivo = v_motivo, decidido_em = v_agora, decidido_por = p_operador,
         classificacao = null, classificada_por = null, motivo_publico = false, aviso_de_apagamento_em = null,
         reanalise_em = null, email_reanalise_em = null, email_reanalise_reservado_ate = null,
         nao_voltou = c.nao_voltou - 'passou_em', original = c.original - 'passou_em'
   where c.id = v_e.id;
  perform set_config('frila.troca_de_classificacao', '', true);
  update privado.contestacao_da_retirada c set respondida_em = v_agora, respondida_por = p_operador
   where c.escondido_id = v_e.id and c.respondida_em is null;
  perform privado.equipe_registrar(p_ocorrencia, p_operador, 'reanalise_desfeita', v_motivo);

  return jsonb_build_object(
    'ocorrencia_id', p_ocorrencia, 'escondido_id', v_e.id, 'decisao', 'manter',
    'antes', jsonb_build_object('decisao', 'retirar', 'regra', v_e.regra_aplicada, 'motivo', v_e.decisao_motivo, 'decidido_em', v_e.decidido_em),
    'original_guardado', v_tem,
    'original_sai_a_partir_de', privado.original_apos_desfazer(v_e.id),
    -- Outro caso que confirmou violação no mesmo conteúdo continua valendo, com o bloqueio dele.
    'outros_casos_com_violacao', coalesce((
       select jsonb_agg(d.ocorrencia_id order by d.ocorrencia_id)
         from privado.conteudo_escondido x join privado.denuncia_detalhe d on d.escondido_id = x.id
        where x.conteudo = v_e.conteudo and x.referencia = v_e.referencia and x.id <> v_e.id and x.decisao = 'retirar'
          and not privado.conteudo_separado(x.id)), '[]'),
    'conta_suspensa', exists (select 1 from public.usuario u
                               where u.id = privado.quem_publicou(v_e.conteudo, v_e.referencia) and u.estado = 'suspensa'),
    'email_a_mao', true,
    'emails', privado.avisar_reanalise_desfeita(v_e.id));
end $$;

-- Sem o código da prévia, faz, mostra o que mudaria e desfaz.
create function privado.operacao_desfazer_reanalise(ocorrencia_id uuid, motivo text, operador_id uuid, confirmacao text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_r      jsonb;
  v_codigo text;
begin
  begin
    v_r := privado.desfazer_reanalise(operacao_desfazer_reanalise.ocorrencia_id, operacao_desfazer_reanalise.motivo,
                                      operacao_desfazer_reanalise.operador_id);
    v_codigo := left(md5((v_r - 'original_sai_a_partir_de')::text), 8);
    if operacao_desfazer_reanalise.confirmacao is distinct from v_codigo then
      raise exception 'falta_confirmar' using errcode = 'FR002';
    end if;
  exception when sqlstate 'FR002' then
    return v_r || jsonb_build_object('confirmada', false, 'confirmacao', v_codigo);
  end;
  return (v_r - 'emails') || jsonb_build_object('confirmada', true);
end $$;

revoke all on function privado.exigir_quem_julga_a_reanalise(uuid, uuid), privado.original_apos_desfazer(uuid),
  privado.avisar_reanalise_desfeita(uuid), privado.desfazer_reanalise(uuid, text, uuid),
  privado.operacao_desfazer_reanalise(uuid, text, uuid, text) from public, anon, authenticated;
grant execute on function privado.operacao_desfazer_reanalise(uuid, text, uuid, text) to service_role;
