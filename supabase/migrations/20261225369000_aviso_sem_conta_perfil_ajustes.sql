-- Aviso de quem não tem conta: ajustes do "dizer o perfil".
--   * Vale também no caso separado: sem o perfil, o aviso com criança ou adolescente não tem o que esconder. Continua sem esconder e
--     sem mandar e-mail; quem esconde é o "separar".
--   * Perfil dito errado se troca ou se limpa, com histórico, enquanto o caso está aberto e nada foi escondido.
--   * O conteúdo do aviso acompanha o que a equipe disse.

alter table privado.aviso_sem_conta add column perfil_dito_historico jsonb not null default '[]';
comment on column privado.aviso_sem_conta.perfil_dito_historico is
  'Cada vez que a equipe disse, trocou ou limpou o perfil: quando, quem, por quê e como o aviso estava antes.';

create or replace function privado.operacao_dizer_o_perfil(ocorrencia_id uuid, usuario_id uuid, estabelecimento_id uuid, operador_id uuid, motivo text,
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
  v_s        privado.aviso_sem_conta%rowtype;
  v_limpa    boolean := num_nonnulls(usuario_id, estabelecimento_id) = 0;
  v_original text;
  v_ident    text;
  v_conteudo text;
  v_antes    text := coalesce(current_setting('privado.retencao', true), '');
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_motivo is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  -- Nenhum dos dois limpa o que a equipe disse.
  if num_nonnulls(v_usuario, v_casa) > 1 then
    perform public.erro(422, 'campo_invalido', 'usuario_id');
  end if;
  -- Presa: duas pessoas da equipe ao mesmo tempo não dizem dois perfis.
  select * into v_o from public.ocorrencia o where o.id = v_id for no key update;
  select * into v_s from privado.aviso_sem_conta s where s.ocorrencia_id = v_id;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  if v_o.resolvido_em is not null then
    perform public.erro(409, 'denuncia_encerrada');
  end if;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = v_id;
  -- Só o que a equipe disse se troca ou se limpa, e só enquanto nada foi escondido. O perfil achado pelo servidor não.
  if num_nonnulls(v_o.usuario_id, v_o.estabelecimento_id) > 0 and v_s.perfil_dito_em is null then
    perform public.erro(409, 'caso_ja_tem_perfil');
  end if;
  if v_d.escondido_id is not null then
    perform public.erro(409, 'conteudo_ja_escondido');
  end if;
  if v_limpa and num_nonnulls(v_o.usuario_id, v_o.estabelecimento_id) = 0 then
    perform public.erro(422, 'campo_invalido', 'usuario_id');
  end if;
  if v_usuario is not null and not exists (select 1 from public.profissional p where p.usuario_id = v_usuario) then
    perform public.erro(404, 'nao_encontrado', 'usuario_id');
  end if;
  if v_casa is not null and not exists (select 1 from public.estabelecimento e where e.id = v_casa) then
    perform public.erro(404, 'nao_encontrado', 'estabelecimento_id');
  end if;
  if not v_limpa and v_d.vaga_id is not null
     and not exists (select 1 from public.vaga v where v.id = v_d.vaga_id and v.estabelecimento_id = v_casa) then
    perform public.erro(422, 'campo_invalido', 'estabelecimento_id');
  end if;
  -- O que o aviso dizia, antes de a equipe mexer.
  v_original := case when v_s.perfil_dito_historico = '[]' then v_s.conteudo else v_s.perfil_dito_historico #>> '{0,antes,conteudo}' end;
  if v_limpa then
    if operacao_dizer_o_perfil.conteudo is not null then
      perform public.erro(422, 'campo_invalido', 'conteudo');
    end if;
    v_conteudo := v_original;
    v_ident    := v_s.perfil_dito_historico #>> '{0,antes,identidade}';
  else
    -- Quem avisou nem sempre diz o que é: aí a equipe diz junto, e só aí.
    v_conteudo := nullif(nullif(v_original, 'nenhum'), 'nao_sei');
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
    v_ident := coalesce(privado.identidade_da_peca(v_conteudo, v_usuario, v_casa, v_d.vaga_id, null),
                        '?|' || coalesce(v_usuario, v_casa)::text || '|' || v_conteudo);
  end if;

  perform set_config('privado.retencao', 'on', true);
  update public.ocorrencia o set usuario_id = v_usuario, estabelecimento_id = v_casa where o.id = v_id;
  perform set_config('privado.retencao', v_antes, true);
  -- De novo, agora contra o perfil dito: quem tem relação com ele não mexe no caso, e nada fica gravado.
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  update privado.denuncia_detalhe d set conteudo = nullif(v_conteudo, 'nao_sei') where d.ocorrencia_id = v_id;
  -- O conteúdo do aviso acompanha: é por ele que o alerta junto sabe se ainda está no ar.
  update privado.aviso_sem_conta s
     set conteudo = v_conteudo, identidade = v_ident, perfil_dito_em = privado.agora(), perfil_dito_por = v_op, perfil_dito_motivo = v_motivo,
         perfil_dito_historico = s.perfil_dito_historico || jsonb_build_object(
           'em', privado.agora(), 'por', v_op, 'motivo', v_motivo, 'usuario_id', v_usuario, 'estabelecimento_id', v_casa, 'conteudo', v_conteudo,
           'antes', jsonb_build_object('conteudo', v_s.conteudo, 'identidade', v_s.identidade))
   where s.ocorrencia_id = v_id;
  return jsonb_build_object('ocorrencia_id', v_id, 'conteudo', v_conteudo);
end $$;

-- O que a equipe escreveu sai com os outros dados do aviso, também no histórico.
do $troca$
declare
  c_antes constant text := 'set perfil_dito_motivo = null, ';
  v_def text := pg_get_functiondef('privado.expurgar_avisos_sem_conta(integer)'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'expurgar_avisos_sem_conta não está como se esperava';
  end if;
  execute replace(v_def, c_antes, c_antes || 'perfil_dito_historico = ''[]'', ');
end $troca$;
